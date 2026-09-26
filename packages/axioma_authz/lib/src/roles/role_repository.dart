import 'dart:convert';

import 'package:axioma_authz/src/pdp/pdp.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Trusted control-plane repository; callers authorize management commands at
/// PEP.
/// Each mutation commits its affected version stamps atomically.
final class RoleRepository {
  /// Binds storage, clocks and trusted subject/profile loaders.
  RoleRepository(
    this.storage, {
    required this.pdp,
    required this.clock,
    required this.ids,
    required this.loadSubject,
    required this.loadOrgAttributes,
    this.declaredAttributes = const {},
  });

  /// Organization-bound storage port, never given to plugins.
  final AuthzStorage storage;

  /// Live process decision engine.
  final Pdp pdp;

  /// Trusted monotonic anchor, hydrated from installation settings.
  final int Function() clock;

  /// Fresh record identities.
  final UlidGenerator ids;

  /// Authenticated profile attributes for the decision subject and delegants.
  final Future<Subject> Function(String id) loadSubject;

  /// Reads declared org attributes inside the same storage transaction.
  final Future<Map<String, Object?>> Function() loadOrgAttributes;
  int _anchor = 0;
  int _now() {
    final observed = clock();
    if (observed > _anchor) _anchor = observed;
    return _anchor;
  }

  /// Declared custom profile and resource extension paths from the registry.
  final Set<String> declaredAttributes;

  String get _org => storage.orgId.value.toString();
  Map<String, Object?> _row(String id) => {
    'id': id,
    'org_id': _org,
    'created_at': _now(),
    'version': 1,
  };
  List<AxfExpr> _conditions(Object? json) => json == null
      ? []
      : (jsonDecode(json as String) as List)
            .map((v) => AxfExpr.fromJson(Map<String, Object?>.from(v as Map)))
            .toList();

  /// Loads one coherent read transaction, then publishes after COMMIT only.
  Future<void> prepare(Subject subject) async {
    if (subject.orgId != _org) throw ArgumentError('Foreign subject');
    final loaded = await storage.transaction(() async {
      _anchor = await storage.advanceAnchor(_now(), ids.next().toString());
      return _readWorld(subject);
    });
    pdp.adopt(loaded.$1, loaded.$2, loaded.$3);
  }

  Future<(Pdp, Map<SubjectKey, int>, Map<String, int>)> _readWorld(
    Subject subject,
  ) async {
    final tables = <String, List<Map<String, Object?>>>{};
    for (final name in [
      'ability',
      'role',
      'role_ability',
      'user_role',
      'policy',
      'delegation',
      'resource_grant',
      'rules_version',
    ]) {
      tables[name] = await storage.rows('authz_$name');
    }
    final next = Pdp(
      tables['ability']!.map(
        (r) => Ability(
          r['key']! as String,
          r['resource_type']! as String,
          orphaned: r['status'] == 'orphaned',
          aiForbidden: r['ai_forbidden'] == true,
        ),
      ),
      clock: _now,
      newRef: () => ids.next().toString(),
      traceStore: pdp.traceStore,
    );
    final abilityKeys = {
      for (final r in tables['ability']!) r['id']: r['key']! as String,
    };
    for (final role in tables['role']!) {
      next.putRole(
        Role(
          role['id']! as String,
          {
            if (role['status'] == 'active')
              for (final link in tables['role_ability']!.where(
                (l) => l['role_id'] == role['id'],
              ))
                if (abilityKeys.containsKey(link['ability_id']))
                  abilityKeys[link['ability_id']]!: _conditions(
                    link['condition_axf'],
                  ),
          },
          orgId: role['org_id'] as String?,
          version: role['version']! as int,
          declaredAttributes: declaredAttributes,
        ),
      );
    }
    final users = {
      subject.id,
      for (final r in tables['user_role']!) r['user_id']! as String,
      for (final r in tables['delegation']!) ...[
        r['from_user_id']! as String,
        r['to_user_id']! as String,
      ],
    };
    for (final id in users) {
      final profile = await loadSubject(id);
      if (profile.orgId != _org || profile.id != id) {
        throw StateError('Untrusted subject loader');
      }
      final assignments = tables['user_role']!
          .where((r) => r['user_id'] == id)
          .map(
            (r) => Assignment(
              r['role_id']! as String,
              from: r['valid_from']! as int,
              to: r['valid_to'] as int?,
            ),
          )
          .toList();
      next.putSubject(
        Subject(
          id,
          _org,
          assignments.map((a) => a.roleId).toList(),
          profile.attrs,
        ),
        assignments: assignments,
      );
    }
    next.putOrgAttributes(_org, await loadOrgAttributes());
    for (final p in tables['policy']!) {
      final obligations = p['obligations'] == null
          ? <String>[]
          : List<String>.from(
              jsonDecode(p['obligations']! as String) as List,
            );
      final expr = AxfExpr.fromJson(
        Map<String, Object?>.from(
          jsonDecode(p['condition_axf']! as String) as Map,
        ),
      );
      if (obligations.isEmpty) {
        next.putPolicy(
          Policy(
            p['id']! as String,
            p['target_kind']! as String,
            p['target_key']! as String,
            expr,
            orgId: p['org_id'] as String?,
            priority: p['priority']! as int,
            version: p['version']! as int,
            declaredAttributes: declaredAttributes,
          ),
        );
      }
      for (final kind in obligations) {
        next.putPolicy(
          Policy(
            '${p['id']}/$kind',
            p['target_kind']! as String,
            p['target_key']! as String,
            expr,
            obligation: kind,
            orgId: p['org_id'] as String?,
            priority: p['priority']! as int,
            version: p['version']! as int,
            declaredAttributes: declaredAttributes,
          ),
        );
      }
    }
    for (final d in tables['delegation']!) {
      next.putDelegation(
        Delegation(
          d['id']! as String,
          (_org, d['from_user_id']! as String),
          (_org, d['to_user_id']! as String),
          d['expires_at']! as int,
          action: abilityKeys[d['ability_id']],
          roleId: d['role_id'] as String?,
          revoked: d['revoked_at'] != null,
          resourceId: d['resource_ref'] as String?,
        ),
      );
    }
    for (final g in tables['resource_grant']!) {
      final key = abilityKeys[g['ability_id']];
      if (key != null) {
        next.putGrant(
          ResourceGrant(
            g['id']! as String,
            (_org, g['subject_user_id']! as String),
            key,
            g['resource_id']! as String,
            expiresAt: g['valid_to'] as int?,
          ),
        );
      }
    }
    next.now;
    return (
      next,
      {
        for (final r in tables['rules_version']!)
          if (r['subject_user_id'] != null)
            (_org, r['subject_user_id']! as String): r['version']! as int,
      },
      {
        _org: tables['rules_version']!
            .where((r) => r['subject_user_id'] == null)
            .map((r) => r['version']! as int)
            .fold(0, (a, b) => a > b ? a : b),
      },
    );
  }

  /// Mutates a custom role and its current ability links atomically.
  Future<void> saveRole(
    Role role, {
    required String title,
    required String actor,
    String? reason,
    String? clonedFrom,
  }) => _mutation(() async {
    if (role.orgId != _org) {
      throw ArgumentError('Only own custom roles are mutable');
    }
    final existing = (await storage.rows(
      'authz_role',
    )).where((r) => r['id'] == role.id).firstOrNull;
    if (clonedFrom != null &&
        (existing != null ||
            !(await storage.rows(
              'authz_role',
            )).any((r) => r['id'] == clonedFrom && r['status'] == 'active'))) {
      throw ArgumentError('Clone needs a new identity and an active source');
    }
    if (existing?['kind'] == 'builtin') {
      throw StateError('Builtin roles are read-only');
    }
    final abilities = await storage.rows('authz_ability');
    final byKey = {for (final a in abilities) a['key']! as String: a};
    if (!role.abilities.keys.every((k) => byKey[k]?['status'] == 'active')) {
      throw ArgumentError('Unknown or orphaned ability');
    }
    await _sod(role.abilities.keys.toSet(), 'same-role', reason: reason);
    await storage.save('authz_role', {
      ..._row(role.id),
      ...?existing,
      'key': 'custom.$_org.${role.id}',
      'kind': 'custom',
      'title': jsonEncode({'und': title}),
      'cloned_from_role_id': clonedFrom ?? existing?['cloned_from_role_id'],
      'status': 'active',
      'version': (existing?['version'] as int? ?? 0) + 1,
    });
    // Remove obsolete links; historical assignments remain intact.
    final links = await storage.rows('authz_role_ability');
    for (final link in links.where((l) => l['role_id'] == role.id)) {
      if (!role.abilities.containsKey(
        abilities.firstWhere((a) => a['id'] == link['ability_id'])['key'],
      )) {
        await storage.removeRoleAbility(link['id']! as String);
      }
    }
    for (final entry in role.abilities.entries) {
      final ability = byKey[entry.key]!;
      final old = links
          .where(
            (l) => l['role_id'] == role.id && l['ability_id'] == ability['id'],
          )
          .firstOrNull;
      await storage.save('authz_role_ability', {
        ..._row(old?['id'] as String? ?? ids.next().toString()),
        ...?old,
        'role_id': role.id,
        'ability_id': ability['id'],
        'condition_axf': jsonEncode(
          entry.value.map((c) => c.toJson()).toList(),
        ),
        'version': (old?['version'] as int? ?? 0) + 1,
      });
    }
    final users = (await storage.rows('authz_user_role'))
        .where(
          (r) =>
              r['role_id'] == role.id &&
              (r['valid_to'] == null || (r['valid_to']! as int) > _now()),
        )
        .map((r) => r['user_id']! as String)
        .toSet();
    for (final user in users) {
      await _sod(
        await _userKeys(user, _now(), null),
        'same-user',
        owner: await _hasOwner(user),
        reason: reason,
      );
    }
    await _bump(users, 'role');
  });

  /// Assigns a role, checking same-user SoD across future co-active
  /// assignments.
  Future<void> assign(
    String user,
    String role, {
    required String actor,
    required String reason,
    int? from,
    int? to,
  }) => _mutation(() async {
    final profile = await loadSubject(user);
    if (profile.id != user || profile.orgId != _org) {
      throw ArgumentError('Foreign assignment subject');
    }
    final start = from ?? _now();
    if (to != null && to <= start) {
      throw ArgumentError('Empty assignment interval');
    }
    final roles = await storage.rows('authz_role');
    final selected = roles
        .where((r) => r['id'] == role && r['status'] == 'active')
        .firstOrNull;
    if (selected == null) throw ArgumentError('Unknown role');
    final roleIds = {
      role,
      for (final a in await storage.rows('authz_user_role'))
        if (a['user_id'] == user &&
            (to == null || (a['valid_from']! as int) < to) &&
            (a['valid_to'] == null || start < (a['valid_to']! as int)))
          a['role_id']! as String,
    };
    final keys = {
      ...await _roleKeys(roleIds),
      ...await _userKeys(user, start, to),
    };
    await _sod(
      keys,
      'same-user',
      owner: roles.any(
        (r) => roleIds.contains(r['id']) && r['key'] == 'builtin.owner',
      ),
      reason: reason,
    );
    await storage.save('authz_user_role', {
      ..._row(ids.next().toString()),
      'user_id': user,
      'role_id': role,
      'valid_from': start,
      'valid_to': to,
      'granted_by': actor,
      'grant_reason': reason,
    });
    await _bump({user}, 'assignment');
  });

  /// Ends an assignment without deleting its history.
  Future<void> revokeAssignment(String id) => _mutation(() async {
    final row = (await storage.rows(
      'authz_user_role',
    )).firstWhere((r) => r['id'] == id);
    await storage.save('authz_user_role', {
      ...row,
      'valid_to':
          row['valid_from'] is int && (row['valid_from']! as int) > _now()
          ? row['valid_from']
          : _now(),
      'version': (row['version']! as int) + 1,
    });
    await _bump({row['user_id']! as String}, 'revoke-assignment');
  });

  /// Validates and saves one org policy, invalidating the org stamp.
  Future<void> savePolicy(Policy policy) => _mutation(() async {
    if (policy.orgId != _org) throw ArgumentError('Only own policy writes');
    final old = (await storage.rows(
      'authz_policy',
    )).where((p) => p['id'] == policy.id).firstOrNull;
    await storage.save('authz_policy', {
      ..._row(policy.id),
      ...?old,
      'target_kind': policy.targetKind,
      'target_key': policy.targetKey,
      'condition_axf': jsonEncode(policy.condition.toJson()),
      'effect': policy.obligation == null ? 'allow-if' : 'obligation',
      'obligations': policy.obligation == null
          ? null
          : jsonEncode([policy.obligation]),
      'priority': policy.priority,
      'source': 'org',
      'version': (old?['version'] as int? ?? 0) + 1,
    });
    await _bump({}, 'policy', orgWide: true);
  });

  /// Runs declared org-setting changes with their org stamp in one transaction.
  Future<void> changeOrgSettings(Future<void> Function() change) =>
      _mutation(() async {
        await change();
        await _bump({}, 'org-setting', orgWide: true);
      });

  /// Invalidates authoritative profile changes and live downstream delegations.
  Future<void> changeSubject(String user, Future<void> Function() change) =>
      _mutation(() async {
        await change();
        await _bump({user}, 'subject-attributes');
      });

  /// Archives a custom role and invalidates its current and future holders.
  Future<void> archiveRole(String id) => _mutation(() async {
    final row = (await storage.rows(
      'authz_role',
    )).firstWhere((r) => r['id'] == id);
    if (row['kind'] != 'custom' || row['org_id'] != _org) {
      throw StateError('Builtin roles are read-only');
    }
    await storage.save('authz_role', {
      ...row,
      'status': 'archived',
      'version': (row['version']! as int) + 1,
    });
    final users = (await storage.rows('authz_user_role'))
        .where((r) => r['role_id'] == id)
        .map((r) => r['user_id']! as String)
        .toSet();
    await _bump(users, 'role-archive');
  });

  Future<T> _mutation<T>(Future<T> Function() body) async {
    final result = await storage.transaction(body);
    final active = pdp.subjects.firstOrNull;
    if (active != null) await prepare(active);
    return result;
  }

  /// Creates an expiring delegation; issued rows are immutable except
  /// revocation.
  Future<void> delegate(
    Delegation edge, {
    required Subject issuer,
    required AuthzContext context,
    required ResourceRef target,
    required String reason,
  }) => _mutation(() async {
    if (edge.from.$1 != _org ||
        edge.to.$1 != _org ||
        issuer.orgId != _org ||
        edge.from.$2 != issuer.id ||
        reason.trim().isEmpty ||
        edge.expiresAt <= _now() ||
        edge.expiresAt > _now() + 90 * 24 * 60 * 60 * 1000) {
      throw ArgumentError('Invalid delegation');
    }
    final recipient = await loadSubject(edge.to.$2);
    if (recipient.orgId != _org ||
        recipient.id != edge.to.$2 ||
        (edge.resourceId != null && edge.resourceId != target.id)) {
      throw ArgumentError('Foreign recipient or resource scope');
    }
    final world = (await _readWorld(issuer)).$1;
    final catalog = await storage.rows('authz_ability');
    final keys = edge.action != null
        ? {edge.action!}
        : await _roleKeys({edge.roleId!});
    if (keys.isEmpty) throw StateError('Empty delegated rights');
    for (final key in keys) {
      final ability = catalog.where((a) => a['key'] == key).firstOrNull;
      if (ability == null) throw StateError('Unknown delegated ability');
      final resource = edge.action != null
          ? target
          : ResourceRef(ability['resource_type']! as String, null, _org);
      final direct = world.snapshot(issuer).sources[key] ?? [];
      if (direct.isEmpty ||
          (edge.action != null &&
              world.can(issuer, key, resource, context).effect !=
                  Effect.allow)) {
        throw StateError('Delegant lacks direct rights');
      }
      final meta =
          world.can(issuer, '$key.delegate', resource, context).effect ==
              Effect.allow ||
          world
                  .can(
                    issuer,
                    'authz.delegation.manage',
                    ResourceRef('authz.delegation', null, _org),
                    context,
                  )
                  .effect ==
              Effect.allow;
      if (!meta) throw StateError('Delegation management denied');
    }
    await _sod(
      {...await _userKeys(edge.to.$2, _now(), edge.expiresAt), ...keys},
      'same-user',
      owner: await _hasOwner(edge.to.$2),
      reason: reason,
    );
    if ((await storage.rows(
      'authz_delegation',
    )).any((d) => d['id'] == edge.id)) {
      throw StateError('Delegation id already used');
    }
    await storage.save('authz_delegation', {
      ..._row(edge.id),
      'from_user_id': edge.from.$2,
      'to_user_id': edge.to.$2,
      'scope_kind': edge.roleId != null ? 'role' : 'ability',
      'role_id': edge.roleId,
      'ability_id': edge.action == null
          ? null
          : catalog.firstWhere((a) => a['key'] == edge.action)['id'],
      'resource_ref': edge.resourceId,
      'expires_at': edge.expiresAt,
      'granted_at': _now(),
      'reason': reason,
      'revoked_at': null,
      'revoked_by': null,
    });
    await _bump({edge.from.$2, edge.to.$2}, 'delegation');
  });

  /// Revokes an edge permanently; reissuing requires a fresh identity.
  Future<void> revokeDelegation(String id, {required String actor}) =>
      _mutation(() async {
        final row = (await storage.rows(
          'authz_delegation',
        )).firstWhere((r) => r['id'] == id);
        await storage.save('authz_delegation', {
          ...row,
          'revoked_at': _now(),
          'revoked_by': actor,
        });
        await _bump({
          row['from_user_id']! as String,
          row['to_user_id']! as String,
        }, 'revoke-delegation');
      });

  /// Grants one registered ability on one resource, with optional expiry.
  Future<void> grant(
    ResourceGrant grant, {
    required String resourceType,
    required String actor,
    required String reason,
  }) => _mutation(() async {
    if (grant.subject.$1 != _org ||
        (grant.expiresAt != null && grant.expiresAt! <= _now())) {
      throw ArgumentError('Invalid grant');
    }
    final ability = (await storage.rows('authz_ability'))
        .where(
          (r) =>
              r['key'] == grant.action &&
              r['status'] == 'active' &&
              r['resource_type'] == resourceType,
        )
        .firstOrNull;
    if (ability == null) throw ArgumentError('Unknown resource ability');
    await _sod(
      {
        ...await _userKeys(grant.subject.$2, _now(), grant.expiresAt),
        grant.action,
      },
      'same-user',
      owner: await _hasOwner(grant.subject.$2),
      reason: reason,
    );
    await storage.save('authz_resource_grant', {
      ..._row(grant.id),
      'subject_user_id': grant.subject.$2,
      'edge_kind': 'grant_on',
      'resource_type': resourceType,
      'resource_id': grant.resourceId,
      'ability_id': ability['id'],
      'granted_by': actor,
      'valid_to': grant.expiresAt,
    });
    await _bump({grant.subject.$2}, 'grant');
  });

  /// Retires a resource grant without erasing its attribution.
  Future<void> revokeGrant(String id) => _mutation(() async {
    final row = (await storage.rows(
      'authz_resource_grant',
    )).firstWhere((r) => r['id'] == id);
    await storage.save('authz_resource_grant', {
      ...row,
      'valid_to': _now(),
      'version': (row['version']! as int) + 1,
    });
    await _bump({row['subject_user_id']! as String}, 'revoke-grant');
  });

  Future<Set<String>> _userKeys(String user, int from, int? to) async {
    final roles = {
      for (final a in await storage.rows('authz_user_role'))
        if (a['user_id'] == user &&
            (to == null || (a['valid_from']! as int) < to) &&
            (a['valid_to'] == null || from < (a['valid_to']! as int)))
          a['role_id']! as String,
    };
    final keys = await _roleKeys(roles);
    final abilities = {
      for (final a in await storage.rows('authz_ability'))
        a['id']: a['key']! as String,
    };
    for (final g in await storage.rows('authz_resource_grant')) {
      if (g['subject_user_id'] == user &&
          (g['valid_to'] == null || from < (g['valid_to']! as int)) &&
          abilities.containsKey(g['ability_id'])) {
        keys.add(abilities[g['ability_id']]!);
      }
    }
    for (final d in await storage.rows('authz_delegation')) {
      if (d['to_user_id'] != user ||
          d['revoked_at'] != null ||
          (d['expires_at']! as int) <= from) {
        continue;
      }
      if (d['role_id'] != null) {
        keys.addAll(await _roleKeys({d['role_id']! as String}));
      }
      if (abilities.containsKey(d['ability_id'])) {
        keys.add(abilities[d['ability_id']]!);
      }
    }
    return keys;
  }

  Future<Set<String>> _roleKeys(Set<String> roles) async {
    final abilities = {
      for (final a in await storage.rows('authz_ability'))
        a['id']: a['key']! as String,
    };
    return {
      for (final link in await storage.rows('authz_role_ability'))
        if (roles.contains(link['role_id']) &&
            abilities.containsKey(link['ability_id']))
          abilities[link['ability_id']]!,
    };
  }

  Future<bool> _hasOwner(String user) async {
    final ownerIds = (await storage.rows('authz_role'))
        .where((r) => r['key'] == 'builtin.owner' && r['status'] == 'active')
        .map((r) => r['id'])
        .toSet();
    return (await storage.rows('authz_user_role')).any(
      (a) =>
          a['user_id'] == user &&
          (a['valid_from']! as int) <= _now() &&
          ownerIds.contains(a['role_id']) &&
          (a['valid_to'] == null || (a['valid_to']! as int) > _now()),
    );
  }

  /// Saves a validated SoD pair and invalidates organization policy state.
  Future<void> saveSodRule({
    required String id,
    required String abilityA,
    required String abilityB,
    required String severity,
    required String scope,
    required String rationale,
  }) => _mutation(() async {
    if (!const {'block', 'warn'}.contains(severity) ||
        !const {'same-role', 'same-user'}.contains(scope) ||
        abilityA == abilityB) {
      throw ArgumentError('Invalid SoD rule');
    }
    final abilities = {
      for (final a in await storage.rows('authz_ability')) a['key']: a['id'],
    };
    if (!abilities.containsKey(abilityA) || !abilities.containsKey(abilityB)) {
      throw ArgumentError('Unknown SoD ability');
    }
    final old = (await storage.rows(
      'authz_sod_rule',
    )).where((r) => r['id'] == id).firstOrNull;
    await storage.save('authz_sod_rule', {
      ..._row(id),
      ...?old,
      'ability_a_id': abilities[abilityA],
      'ability_b_id': abilities[abilityB],
      'severity': severity,
      'scope': scope,
      'rationale': rationale,
      'source': 'org',
      'version': (old?['version'] as int? ?? 0) + 1,
    });
    await _bump({}, 'sod-rule', orgWide: true);
  });

  Future<void> _sod(
    Set<String> keys,
    String scope, {
    bool owner = false,
    String? reason,
  }) async {
    final abilities = {
      for (final a in await storage.rows('authz_ability'))
        a['id']: a['key']! as String,
    };
    final attrs = await loadOrgAttributes();
    for (final rule in await storage.rows('authz_sod_rule')) {
      if (rule['scope'] != scope ||
          !keys.contains(abilities[rule['ability_a_id']]) ||
          !keys.contains(abilities[rule['ability_b_id']])) {
        continue;
      }
      if (rule['severity'] == 'block' &&
          !owner &&
          attrs['sod_enforcement'] != 'advisory') {
        throw StateError('SoD block: ${rule['id']}');
      }
      if (reason == null || reason.trim().isEmpty) {
        throw StateError('SoD warning requires reason');
      }
    }
  }

  Future<void> _bump(
    Set<String> users,
    String cause, {
    bool orgWide = false,
  }) async {
    final edges = await storage.rows('authz_delegation');
    final seen = <String>{};
    final pending = users.toList();
    while (pending.isNotEmpty) {
      final user = pending.removeLast();
      if (!seen.add(user)) continue;
      for (final edge in edges) {
        if (edge['from_user_id'] == user &&
            edge['revoked_at'] == null &&
            (edge['expires_at']! as int) > _now()) {
          pending.add(edge['to_user_id']! as String);
        }
      }
    }
    final versions = await storage.rows('authz_rules_version');
    for (final user in <String?>[if (orgWide) null, ...seen]) {
      final old = versions
          .where((r) => r['subject_user_id'] == user)
          .firstOrNull;
      await storage.save('authz_rules_version', {
        ..._row(old?['id'] as String? ?? ids.next().toString()),
        ...?old,
        'subject_user_id': user,
        'version': (old?['version'] as int? ?? 0) + 1,
        'bumped_at': _now(),
        'cause': cause,
      });
    }
  }
}
