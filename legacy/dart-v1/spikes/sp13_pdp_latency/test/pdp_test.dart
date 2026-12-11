import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:sp13_pdp_latency/pdp.dart';
import 'package:sp13_pdp_latency/fixtures.dart';
import 'package:test/test.dart';

void main() {
  final vectors =
      jsonDecode(File('golden_vectors.json').readAsStringSync()) as List;
  for (final raw in vectors) {
    final v = raw as Map<String, dynamic>;
    test('${v['id']} golden ${v['action']}', () {
      final p = goldenPdp(() => 100);
      final s = v['subject'] as Map<String, dynamic>,
          r = v['resource'] as Map<String, dynamic>,
          c = v['context'] as Map<String, dynamic>;
      final subject = Subject(
        s['id'] as String,
        s['orgId'] as String,
        List<String>.from(s['roleIds'] as List),
        Map<String, Object?>.from(s['attrs'] as Map),
      );
      p.putSubject(subject);
      if (v['setup'] != null) {
        final parent = Subject('parent', 'o', ['accountant']);
        p.putSubject(parent);
        p.putDelegation(
          Delegation(
            'd',
            keyOf(parent),
            keyOf(subject),
            v['setup'] == 'expired' ? 100 : 200,
            action: Keys.documentRead,
          ),
        );
        if (v['setup'] == 'revoked_parent') {
          p.putSubject(Subject('parent', 'o', []));
        }
      }
      final decision = p.can(
        subject,
        v['action'] as String,
        ResourceRef(
          r['type'] as String,
          r['id'] as String?,
          r['orgId'] as String?,
          Map<String, Object?>.from(r['attrs'] as Map),
        ),
        AuthzContext(
          actorKind: c['actor_kind'] as String? ?? 'user',
          aiTier: c['ai_tier'] as int? ?? 0,
          attrs: Map<String, Object?>.from(c),
        ),
      );
      final expected = v['expected'] as Map;
      expect(decision.effect.name, expected['effect']);
      expect(decision.reason, expected['reason']);
      expect(
        decision.obligations.map((o) => o.kind).toList(),
        expected['obligations'],
      );
      if (decision.effect == Effect.allow) {
        expect(
          decision.trace.entries.any(
            (e) =>
                e.startsWith('role:') ||
                e.startsWith('delegation:') ||
                e.startsWith('grant:'),
          ),
          isTrue,
        );
      }
    });
  }
  test(
    'P1/P2/P3/P4/P6/P7/P8 generated determinism, permutation, revocation and totality',
    () {
      final seeds = [
        0xA210,
        240924,
        int.tryParse(Platform.environment['SP13_RANDOM_SEED'] ?? '') ??
            Random.secure().nextInt(1 << 30),
      ];
      for (final seed in seeds) {
        print('seed=$seed');
        final rng = Random(seed);
        for (var i = 0; i < 150; i++) {
          final p = Pdp(goldenAbilities, clock: () => 100),
              q = Pdp(goldenAbilities, clock: () => 100);
          final roles = builtinRoles()..shuffle(rng),
              policies = goldenPolicies()..shuffle(rng);
          for (final r in roles) {
            p.putRole(r);
          }
          for (final r in roles.reversed) {
            q.putRole(r);
          }
          for (final r in policies) {
            p.putPolicy(r);
          }
          for (final r in policies.reversed) {
            q.putPolicy(r);
          }
          final ids = ['accountant', 'employee', 'auditor']..shuffle(rng);
          final values = <Object?>[null, 'bad', false, rng.nextInt(200000)];
          final subject = Subject('u', 'o', ids, {
            'post_limit_minor': values[rng.nextInt(values.length)],
            'post_limit_currency': 'RUB',
          });
          p.putSubject(subject);
          q.putSubject(Subject('u', 'o', ids.reversed.toList(), subject.attrs));
          final a = goldenAbilities[rng.nextInt(goldenAbilities.length)];
          final row =
              ResourceRef(a.type, 'r', rng.nextInt(4) == 0 ? 'other' : 'o', {
                'state': 'draft',
                'created_by': rng.nextBool() ? 'u' : 'other',
                'amount_minor': values[rng.nextInt(values.length)],
                'currency': 'RUB',
              });
          const ctx = AuthzContext();
          final first = p.can(subject, a.key, row, ctx),
              again = p.can(subject, a.key, row, ctx),
              permuted = q.can(subject, a.key, row, ctx);
          expect(again.trace.hash, first.trace.hash);
          expect(permuted.trace.hash, first.trace.hash);
          expect(permuted.effect, first.effect);
          if (row.orgId != 'o') expect(first.reason, 'deny.cross_org');
          final missing = p.can(
            subject,
            'unknown',
            ResourceRef(a.type, 'r', 'o'),
            ctx,
          );
          expect(missing.reason, 'deny.no_such_ability');
          p.putSubject(Subject('u', 'o', ids.skip(1).toList(), subject.attrs));
          if (first.effect == Effect.deny) {
            expect(p.can(subject, a.key, row, ctx).effect, Effect.deny);
          }
        }
      }
    },
  );
  test(
    'P5 live delegation expiry/revoke, parent recheck, role composition and monotone clock',
    () {
      var time = 100;
      final p = goldenPdp(() => time);
      final from = Subject('from', 'o', ['accountant']),
          to = Subject('to', 'o', []);
      p.putSubject(from);
      p.putSubject(to);
      const row = ResourceRef('doc.document', 'r', 'o');
      const ctx = AuthzContext();
      Effect effect() => p.can(to, Keys.documentRead, row, ctx).effect;
      p.putDelegation(
        Delegation('d', keyOf(from), keyOf(to), 200, roleId: 'accountant'),
      );
      expect(effect(), Effect.allow);
      p.putRole(Role('accountant', {}));
      expect(effect(), Effect.deny);
      p.putRole(Role('accountant', {Keys.documentRead: []}));
      expect(effect(), Effect.allow);
      time = 200;
      expect(effect(), Effect.deny);
      time = 50;
      expect(effect(), Effect.deny);
      p.putDelegation(
        Delegation('d', keyOf(from), keyOf(to), 400, roleId: 'accountant'),
      );
      expect(effect(), Effect.allow);
      p.putDelegation(
        Delegation(
          'd',
          keyOf(from),
          keyOf(to),
          400,
          roleId: 'accountant',
          revoked: true,
        ),
      );
      expect(effect(), Effect.deny);
      p.putDelegation(
        Delegation('d', keyOf(from), keyOf(to), 400, roleId: 'accountant'),
      );
      expect(effect(), Effect.allow);
      p.putSubject(Subject('from', 'o', []));
      expect(effect(), Effect.deny);
    },
  );
  test(
    'P9 address invalidation, org separation and one lookup in canBatch',
    () {
      final p = goldenPdp(() => 100);
      final a = Subject('same', 'a', ['accountant']),
          b = Subject('same', 'b', ['employee']),
          c = Subject('c', 'a', ['employee']);
      for (final s in [a, b, c]) {
        p.putSubject(s);
        p.snapshot(s);
      }
      final before = Map.of(p.compilations),
          sa = p.snapshot(a),
          sb = p.snapshot(b),
          sc = p.snapshot(c);
      p.putRole(Role('accountant', {Keys.taxRead: []}));
      expect(identical(p.snapshot(b), sb), isTrue);
      expect(identical(p.snapshot(c), sc), isTrue);
      expect(identical(p.snapshot(a), sa), isFalse);
      expect(p.compilations[keyOf(b)], before[keyOf(b)]);
      final after = p.snapshot(a);
      p.putPolicy(
        Policy('org', 'ability', Keys.taxRead, const Lit(false), orgId: 'a'),
      );
      expect(identical(p.snapshot(b), sb), isTrue);
      expect(identical(p.snapshot(a), after), isFalse);
      final lookups = p.lookups;
      final decisions = p.canBatch(
        b,
        List.generate(
          200,
          (_) => (Keys.taxRead, const ResourceRef('tax.rule', 'r', null)),
        ),
        const AuthzContext(),
      );
      expect(p.lookups - lookups, 1);
      expect(decisions.every((d) => d.effect == Effect.allow), isTrue);
      expect(
        p
            .can(
              a,
              Keys.taxRead,
              const ResourceRef('tax.rule', 'r', null),
              const AuthzContext(),
            )
            .effect,
        Effect.deny,
      );
    },
  );
  test(
    'time bounds, subject attributes, resource grants and foreign roles',
    () {
      var time = 99;
      final p = goldenPdp(() => time);
      final s = Subject('u', 'o', []);
      p.putSubject(
        s,
        assignments: [const Assignment('employee', from: 100, to: 200)],
      );
      const tax = ResourceRef('tax.rule', 'r', null);
      const ctx = AuthzContext();
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
      time = 100;
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.allow);
      time = 200;
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
      p.putGrant(
        ResourceGrant('g', keyOf(s), Keys.taxRead, 'r', expiresAt: 300),
      );
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.allow);
      expect(
        p
            .can(
              s,
              Keys.taxRead,
              const ResourceRef('tax.rule', 'other', null),
              ctx,
            )
            .effect,
        Effect.deny,
      );
      p.removeGrant('g');
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
      p.putRole(Role('foreign', {Keys.taxRead: []}, orgId: 'foreign'));
      p.putSubject(Subject('u', 'o', ['foreign']));
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
    },
  );
  test(
    'resource_type policy gates all actions and missing NOT never authorizes',
    () {
      final p = goldenPdp(() => 100), s = Subject('u', 'o', ['owner']);
      p.putSubject(s);
      p.putPolicy(Policy('state', 'resource_type', 'doc.draft', draft));
      for (final a in [Keys.draftRead, Keys.draftCreate]) {
        expect(
          p
              .can(
                s,
                a,
                const ResourceRef('doc.draft', 'r', 'o', {'state': 'posted'}),
                const AuthzContext(),
              )
              .effect,
          Effect.deny,
        );
      }
      expect(
        () => p.putPolicy(
          Policy('bad', 'ability', Keys.taxRead, const Attr('env.deploy')),
        ),
        throwsArgumentError,
      );
      p.putPolicy(
        Policy(
          'missing',
          'ability',
          Keys.taxRead,
          const Not(Attr('context.confirmation_present')),
        ),
      );
      final d = p.can(
        s,
        Keys.taxRead,
        const ResourceRef('tax.rule', 'r', null),
        const AuthzContext(),
      );
      expect(d.effect, Effect.deny);
      expect(d.trace.entries.any((e) => e.startsWith('missing:')), isTrue);
    },
  );
  test('moving a policy invalidates its old and new org; grants expire', () {
    var time = 100;
    final p = goldenPdp(() => time);
    final a = Subject('u', 'a', ['employee']),
        b = Subject('u', 'b', ['employee']);
    p.putSubject(a);
    p.putSubject(b);
    const row = ResourceRef('tax.rule', 'r', null);
    const ctx = AuthzContext();
    p.putPolicy(
      Policy('move', 'ability', Keys.taxRead, const Lit(false), orgId: 'a'),
    );
    expect(p.can(a, Keys.taxRead, row, ctx).effect, Effect.deny);
    expect(p.can(b, Keys.taxRead, row, ctx).effect, Effect.allow);
    p.putPolicy(
      Policy('move', 'ability', Keys.taxRead, const Lit(false), orgId: 'b'),
    );
    expect(p.can(a, Keys.taxRead, row, ctx).effect, Effect.allow);
    expect(p.can(b, Keys.taxRead, row, ctx).effect, Effect.deny);
    final g = Subject('g', 'a', []);
    p.putSubject(g);
    p.putGrant(ResourceGrant('g', keyOf(g), Keys.taxRead, 'r', expiresAt: 200));
    expect(p.can(g, Keys.taxRead, row, ctx).effect, Effect.allow);
    time = 200;
    expect(p.can(g, Keys.taxRead, row, ctx).effect, Effect.deny);
  });
  test(
    'role policy invalidates its holders without an org-wide cache storm',
    () {
      final p = goldenPdp(() => 100);
      final a = Subject('a', 'o', ['accountant']),
          b = Subject('b', 'o', ['employee']);
      p.putSubject(a);
      p.putSubject(b);
      final beforeA = p.snapshot(a), beforeB = p.snapshot(b);
      p.putPolicy(
        Policy('role-gate', 'role', 'accountant', const Lit(false), orgId: 'o'),
      );
      expect(identical(p.snapshot(a), beforeA), isFalse);
      expect(identical(p.snapshot(b), beforeB), isTrue);
      expect(
        p
            .can(
              a,
              Keys.documentRead,
              const ResourceRef('doc.document', 'r', 'o'),
              const AuthzContext(),
            )
            .effect,
        Effect.deny,
      );
    },
  );
}
