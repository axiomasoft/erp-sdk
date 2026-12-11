import 'dart:convert';

import 'package:axioma_authz/src/pdp/pdp.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart' show UlidGenerator;

/// SDK role templates expanded over the active ability catalog, without
/// wildcards.
List<Role> builtinRoleTemplates(
  Iterable<Ability> catalog, {
  bool standalone = false,
}) {
  final active = catalog.where((a) => !a.orphaned).toList();
  const own = Binary('eq', Attr('resource.created_by'), Attr('subject.id'));
  const draft = Binary('eq', Attr('resource.state'), Lit('draft'));
  const limit = Binary(
    'or',
    Binary('eq', Attr('subject.post_limit_minor'), Lit('unlimited')),
    Ternary(
      Binary(
        'eq',
        Attr('resource.currency'),
        Attr('subject.post_limit_currency'),
      ),
      Binary(
        'le',
        Attr('resource.amount_minor'),
        Attr('subject.post_limit_minor'),
      ),
      Binary(
        'le',
        Attr('resource.amount_in_functional_minor'),
        Attr('subject.post_limit_minor'),
      ),
    ),
  );
  Role role(
    String key,
    bool Function(Ability) includes,
    List<AxfExpr> Function(Ability) conditions,
  ) => Role('builtin.$key', {
    for (final a in active.where(includes)) a.key: conditions(a),
  });
  bool read(Ability a) => a.key.endsWith('.read');
  bool instance(Ability a) => a.key.startsWith('sys.instance.');
  return [
    role('owner', (a) => !instance(a), (_) => []),
    role(
      'chief_accountant',
      (a) => ['fin.', 'tax.', 'rpt.'].any(a.key.startsWith),
      (_) => [],
    ),
    role(
      'accountant',
      (a) =>
          read(a) ||
          a.key.endsWith('.post') ||
          (a.key.startsWith('doc.') &&
              (a.key.endsWith('.create') || a.key.endsWith('.update'))),
      (a) => a.key.endsWith('.post')
          ? [limit]
          : read(a)
          ? [const Binary('ne', Attr('resource.sensitivity'), Lit('sensitive'))]
          : [draft],
    ),
    role(
      'employee',
      (a) => a.key.startsWith('doc.') && (read(a) || a.key.endsWith('.create')),
      (a) => [own, if (!read(a)) draft],
    ),
    role('auditor', read, (_) => []),
    role(
      'operator',
      (a) =>
          a.key.startsWith('sale.') ||
          const {'shift.open', 'shift.close'}.contains(a.key),
      (_) => [],
    ),
    role(
      'senior_operator',
      (a) =>
          a.key.startsWith('sale.') ||
          a.key.startsWith('shift.') ||
          a.key.startsWith('rpt.pos.'),
      (_) => [],
    ),
    role(
      'org_admin',
      (a) => const {
        'authz.role.manage',
        'ext.plugin.manage',
        'core.org.manage',
      }.contains(a.key),
      (_) => [],
    ),
    if (standalone) role('instance_admin', instance, (_) => []),
  ];
}

/// Obligations shipped with the builtin role templates.
List<Policy> builtinRolePolicies(Iterable<Ability> catalog) => [
  for (final ability in catalog) ...[
    Policy(
      'builtin.ai.ceiling.${ability.key}',
      'ability',
      ability.key,
      const Binary(
        'or',
        Binary('ne', Attr('context.actor_kind'), Lit('ai')),
        Binary(
          'and',
          Binary(
            'le',
            Attr('context.ai_tier'),
            Attr('context.ai_max_tier_for_action'),
          ),
          Binary(
            'or',
            Binary('ne', Attr('context.ai_tier'), Lit(3)),
            Attr('subject.org.ai_tier3_enabled'),
          ),
        ),
      ),
    ),
    Policy(
      'builtin.ai.confirm.${ability.key}',
      'ability',
      ability.key,
      const Binary(
        'and',
        Binary('eq', Attr('context.actor_kind'), Lit('ai')),
        Binary(
          'and',
          Binary('ge', Attr('context.ai_tier'), Lit(2)),
          Not(Attr('context.confirmation_present')),
        ),
      ),
      obligation: 'confirm',
    ),
  ],
  Policy(
    'builtin.auditor.audit',
    'role',
    'builtin.auditor',
    const Lit(true),
    obligation: 'auditRead',
  ),
  for (final a in catalog)
    if (a.key.endsWith('.return') || a.key.endsWith('.refund'))
      Policy(
        'builtin.return.${a.key}',
        'ability',
        a.key,
        const Lit(true),
        obligation: 'dualControl',
      ),
  Policy(
    'builtin.post_locked.reason',
    'ability',
    'fin.period.post_locked',
    const Lit(true),
    obligation: 'reasonRequired',
  ),
];

/// Materializes templates as global read-only roles and tenant ability links.
/// Include globals once per installation. Other orgs only need their links.
List<SchemaSeed> builtinRoleSeeds({
  required Iterable<Ability> catalog,
  required Map<String, String> abilityIds,
  required String orgId,
  required UlidGenerator ids,
  bool standalone = false,
  bool includeGlobals = true,
}) {
  final roles = builtinRoleTemplates(catalog, standalone: standalone);
  const keys = [
    'owner',
    'chief_accountant',
    'accountant',
    'employee',
    'auditor',
    'operator',
    'senior_operator',
    'org_admin',
    'instance_admin',
  ];
  String roleId(String key) =>
      (keys.indexOf(key.substring('builtin.'.length)) + 1).toString().padLeft(
        26,
        '0',
      );
  return [
    for (final role in roles) ...[
      if (includeGlobals)
        SchemaSeed('authz_role', {
          'id': roleId(role.id),
          'created_at': 0,
          'version': 1,
          'org_id': null,
          'key': role.id,
          'kind': 'builtin',
          'title': jsonEncode({'en': role.id}),
          'cloned_from_role_id': null,
          'status': 'active',
        }),
      for (final entry in role.abilities.entries)
        SchemaSeed('authz_role_ability', {
          'id': ids.next().toString(),
          'created_at': 0,
          'version': 1,
          'org_id': orgId,
          'role_id': roleId(role.id),
          'ability_id':
              abilityIds[entry.key] ??
              (throw ArgumentError('Missing ability identity')),
          'condition_axf': jsonEncode(
            entry.value.map((e) => e.toJson()).toList(),
          ),
        }),
    ],
    if (includeGlobals)
      for (final (index, policy) in builtinRolePolicies(catalog).indexed)
        SchemaSeed('authz_policy', {
          'id': (1000 + index).toString().padLeft(26, '0'),
          'created_at': 0,
          'version': 1,
          'org_id': null,
          'target_kind': policy.targetKind,
          'target_key': policy.targetKind == 'role'
              ? roleId(policy.targetKey)
              : policy.targetKey,
          'condition_axf': jsonEncode(policy.condition.toJson()),
          'effect': policy.obligation == null ? 'allow-if' : 'obligation',
          'obligations': policy.obligation == null
              ? null
              : jsonEncode([policy.obligation]),
          'priority': policy.priority,
          'source': 'sdk',
        }),
  ];
}
