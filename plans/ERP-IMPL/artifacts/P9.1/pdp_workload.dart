// SP-13 workload adapted to the current SDK, not the PoC PDP.
import 'dart:math';
import 'package:axioma_authz/axioma_authz.dart';
import '../../../../packages/axioma_authz/test/support/fixtures.dart';
import '../../../../packages/axioma_authz/test/support/refs.dart';

const seed = 0xA210;

class Workload {
  Workload() {
    final rng = Random(seed);
    final catalog = [
      ...goldenAbilities,
      for (var i = 0; i < 400 - goldenAbilities.length; i++)
        Ability(
          '${['fin', 'doc', 'party', 'plg_demo'][i % 4]}.item$i.read',
          '${['fin', 'doc', 'party', 'plg_demo'][i % 4]}.item$i',
        ),
    ];
    pdp = Pdp(catalog, clock: () => 1000, newRef: newRef);
    final roles = [...builtinRoles()];
    final library = <AxfExpr>[
      draft,
      limit,
      center,
      ownership,
      const Binary('le', Attr('context.ai_tier'), Lit(2)),
      const Binary('ne', Attr('context.channel'), Lit('api')),
    ];
    for (var i = 8; i < 50; i++) {
      final count = 5 + rng.nextInt(36),
          choices = catalog.toList()..shuffle(rng);
      roles.add(
        Role('role$i', {
          for (var j = 0; j < count; j++)
            choices[j].key: j % 10 < 3
                ? [library[rng.nextInt(library.length)]]
                : [],
        }),
      );
    }
    for (final r in roles) {
      pdp.putRole(r);
    }
    for (var i = 0; i < 100; i++) {
      final choices = roles.toList()..shuffle(rng);
      final s = Subject(
        'u$i',
        'org',
        choices.take(1 + rng.nextInt(4)).map((r) => r.id).toList(),
        {
          'cost_center': 'c${i % 4}',
          'post_limit_minor': 100000,
          'post_limit_currency': 'RUB',
        },
      );
      pdp.putSubject(s);
      subjects.add(s);
    }
    for (var i = 0; i < 500; i++) {
      final kind = i < 300
          ? 'ability'
          : i < 425
          ? 'role'
          : 'resource_type';
      final key = kind == 'role'
          ? roles[rng.nextInt(50)].id
          : kind == 'ability'
          ? catalog[rng.nextInt(400)].key
          : catalog[rng.nextInt(400)].type;
      pdp.putPolicy(
        Policy(
          'policy$i',
          kind,
          key,
          library[rng.nextInt(library.length)],
          obligation: i % 10 < 7
              ? null
              : ['confirm', 'auditRead', 'reasonRequired'][i % 3],
          priority: i % 7,
        ),
      );
    }
    // Exactly 10% subjects receive a live depth-one delegation; 5% a grant.
    for (var i = 0; i < 10; i++) {
      pdp.putDelegation(
        Delegation(
          'd$i',
          keyOf(subjects[i]),
          keyOf(subjects[90 + i]),
          2000,
          roleId: subjects[i].roleIds.first,
        ),
      );
    }
    for (var i = 0; i < 5; i++) {
      pdp.putGrant(
        ResourceGrant('g$i', keyOf(subjects[i]), catalog[9 + i].key, 'grant$i'),
      );
    }
  }
  late final Pdp pdp;
  final subjects = <Subject>[];
  List<Call> cases() {
    final rng = Random(seed),
        catalog = pdp.abilities.toList(),
        allow = <Call>[],
        deny = <Call>[];
    var attempts = 0;
    while (allow.length < 5000 || deny.length < 5000) {
      if (++attempts > 1000000) {
        throw StateError('Cannot construct balanced corpus');
      }
      final s = subjects[rng.nextInt(subjects.length)],
          snapshot = pdp.snapshot(s);
      final accessible = snapshot.sources.keys.toList();
      final key = accessible.isNotEmpty && rng.nextInt(5) != 0
          ? accessible[rng.nextInt(accessible.length)]
          : catalog[rng.nextInt(catalog.length)].key;
      final a = catalog.firstWhere((a) => a.key == key);
      final row = ResourceRef(
        a.type,
        'r${rng.nextInt(1000)}',
        rng.nextInt(10) == 0 ? 'other' : 'org',
        {
          'created_by': rng.nextInt(4) == 0 ? 'other' : s.id,
          'cost_center': s.attrs['cost_center'],
          'state': rng.nextInt(4) == 0 ? 'posted' : 'draft',
          'currency': 'RUB',
          'amount_minor': rng.nextInt(200000),
        },
      );
      final isAi = rng.nextBool();
      final ctx = AuthzContext(
        actorKind: isAi ? 'ai' : 'user',
        aiTier: isAi ? 1 : 0,
        attrs: {'confirmation_present': rng.nextBool()},
      );
      final c = Call(s, key, row, ctx), decision = pdp.can(s, key, row, ctx);
      final bucket = decision.effect == Effect.allow ? allow : deny;
      if (bucket.length < 5000) bucket.add(c);
    }
    final mixed = [...allow, ...deny]..shuffle(rng);
    return mixed;
  }
}

class Call {
  const Call(this.subject, this.action, this.resource, this.context);
  final Subject subject;
  final String action;
  final ResourceRef resource;
  final AuthzContext context;
  Map<String, Object?> toJson() => {
    'subject': [subject.orgId, subject.id, subject.roleIds, subject.attrs],
    'action': action,
    'resource': [resource.type, resource.id, resource.orgId, resource.attrs],
    'context': [
      context.actorKind,
      context.aiTier,
      context.channel,
      context.attrs,
    ],
  };
}
