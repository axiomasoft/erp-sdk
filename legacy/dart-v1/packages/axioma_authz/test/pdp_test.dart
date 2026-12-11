// Keep independently inspectable setup and mutation steps in security tests.
// ignore_for_file: cascade_invocations
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:axioma_authz/axioma_authz.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';
import 'support/refs.dart';

Future<void> main() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:axioma_authz/axioma_authz.dart'),
  );
  final vectors =
      jsonDecode(
            File(
              '${File.fromUri(library!).parent.parent.path}/golden_vectors.json',
            ).readAsStringSync(),
          )
          as List;
  for (final raw in vectors) {
    final v = raw as Map<String, dynamic>;
    test('${v['id']} golden ${v['action']}', () {
      final p = goldenPdp(() => 100);
      final s = v['subject'] as Map<String, dynamic>;
      final r = v['resource'] as Map<String, dynamic>;
      final c = v['context'] as Map<String, dynamic>;
      final subject = Subject(
        s['id'] as String,
        s['orgId'] as String,
        List<String>.from(s['roleIds'] as List),
        Map<String, Object?>.from(s['attrs'] as Map),
      );
      p.putSubject(subject);
      if (v['setup'] != null) {
        final parent = Subject('parent', 'o', const ['accountant']);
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
          p.putSubject(Subject('parent', 'o', const []));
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
          decision.trace.lines.any(
            (e) =>
                e.kind == 'role' || e.kind == 'delegation' || e.kind == 'grant',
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
        stdout.writeln('seed=$seed');
        final rng = Random(seed);
        for (var i = 0; i < 150; i++) {
          final p = Pdp(goldenAbilities, newRef: newRef, clock: () => 100);
          final q = Pdp(goldenAbilities, newRef: newRef, clock: () => 100);
          final roles = builtinRoles()..shuffle(rng);
          final policies = goldenPolicies()..shuffle(rng);
          roles.forEach(p.putRole);
          roles.reversed.forEach(q.putRole);
          policies.forEach(p.putPolicy);
          policies.reversed.forEach(q.putPolicy);
          final ids = ['accountant', 'employee', 'auditor']..shuffle(rng);
          final values = <Object?>[null, 'bad', false, rng.nextInt(200000)];
          final subject = Subject('u', 'o', ids, {
            'post_limit_minor': values[rng.nextInt(values.length)],
            'post_limit_currency': 'RUB',
          });
          p.putSubject(subject);
          q.putSubject(Subject('u', 'o', ids.reversed.toList(), subject.attrs));
          final a = goldenAbilities[rng.nextInt(goldenAbilities.length)];
          final row = ResourceRef(
            a.type,
            'r',
            rng.nextInt(4) == 0 ? 'other' : 'o',
            {
              'state': 'draft',
              'created_by': rng.nextBool() ? 'u' : 'other',
              'amount_minor': values[rng.nextInt(values.length)],
              'currency': 'RUB',
            },
          );
          final ctx = AuthzContext();
          final first = p.can(subject, a.key, row, ctx);
          final again = p.can(subject, a.key, row, ctx);
          final permuted = q.can(subject, a.key, row, ctx);
          expect(again.trace.hash(), first.trace.hash());
          expect(permuted.trace.hash(), first.trace.hash());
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
      final from = Subject('from', 'o', const ['accountant']);
      final to = Subject('to', 'o', const []);
      p.putSubject(from);
      p.putSubject(to);
      final row = ResourceRef('doc.document', 'r', 'o');
      final ctx = AuthzContext();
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
      p.putSubject(Subject('from', 'o', const []));
      expect(effect(), Effect.deny);
    },
  );
  test(
    'P9 address invalidation, org separation and one lookup in canBatch',
    () {
      final p = goldenPdp(() => 100);
      final a = Subject('same', 'a', const ['accountant']);
      final b = Subject('same', 'b', const ['employee']);
      final c = Subject('c', 'a', const ['employee']);
      for (final s in [a, b, c]) {
        p.putSubject(s);
        p.snapshot(s);
      }
      final before = Map.of(p.compilations);
      final sa = p.snapshot(a);
      final sb = p.snapshot(b);
      final sc = p.snapshot(c);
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
          (_) => (Keys.taxRead, ResourceRef('tax.rule', 'r', null)),
        ),
        AuthzContext(),
      );
      expect(p.lookups - lookups, 1);
      expect(decisions.every((d) => d.effect == Effect.allow), isTrue);
      expect(
        p
            .can(
              a,
              Keys.taxRead,
              ResourceRef('tax.rule', 'r', null),
              AuthzContext(),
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
      final s = Subject('u', 'o', const []);
      p.putSubject(
        s,
        assignments: [const Assignment('employee', from: 100, to: 200)],
      );
      final tax = ResourceRef('tax.rule', 'r', null);
      final ctx = AuthzContext();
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
              ResourceRef('tax.rule', 'other', null),
              ctx,
            )
            .effect,
        Effect.deny,
      );
      p.removeGrant('g');
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
      p.putRole(Role('foreign', {Keys.taxRead: []}, orgId: 'foreign'));
      p.putSubject(Subject('u', 'o', const ['foreign']));
      expect(p.can(s, Keys.taxRead, tax, ctx).effect, Effect.deny);
    },
  );
  test(
    'resource_type policy gates all actions and missing NOT never authorizes',
    () {
      final p = goldenPdp(() => 100);
      final s = Subject('u', 'o', const ['owner']);
      p.putSubject(s);
      p.putPolicy(Policy('state', 'resource_type', 'doc.draft', draft));
      for (final a in [Keys.draftRead, Keys.draftCreate]) {
        expect(
          p
              .can(
                s,
                a,
                ResourceRef('doc.draft', 'r', 'o', const {'state': 'posted'}),
                AuthzContext(),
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
        ResourceRef('tax.rule', 'r', null),
        AuthzContext(),
      );
      expect(d.effect, Effect.deny);
      expect(
        d.trace.warnings.any((e) => e.startsWith('attr_missing:')),
        isTrue,
      );
    },
  );
  test('moving a policy invalidates its old and new org; grants expire', () {
    var time = 100;
    final p = goldenPdp(() => time);
    final a = Subject('u', 'a', const ['employee']);
    final b = Subject('u', 'b', const ['employee']);
    p.putSubject(a);
    p.putSubject(b);
    final row = ResourceRef('tax.rule', 'r', null);
    final ctx = AuthzContext();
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
    final g = Subject('g', 'a', const []);
    p.putSubject(g);
    p.putGrant(ResourceGrant('g', keyOf(g), Keys.taxRead, 'r', expiresAt: 200));
    expect(p.can(g, Keys.taxRead, row, ctx).effect, Effect.allow);
    time = 200;
    expect(p.can(g, Keys.taxRead, row, ctx).effect, Effect.deny);
  });
  test(
    'P9 org policy bumps the org even when targeting one role',
    () {
      final p = goldenPdp(() => 100);
      final a = Subject('a', 'o', const ['accountant']);
      final b = Subject('b', 'o', const ['employee']);
      p.putSubject(a);
      p.putSubject(b);
      final beforeA = p.snapshot(a);
      final beforeB = p.snapshot(b);
      p.putPolicy(
        Policy('role-gate', 'role', 'accountant', const Lit(false), orgId: 'o'),
      );
      expect(identical(p.snapshot(a), beforeA), isFalse);
      expect(identical(p.snapshot(b), beforeB), isFalse);
      expect(
        p
            .can(
              a,
              Keys.documentRead,
              ResourceRef('doc.document', 'r', 'o'),
              AuthzContext(),
            )
            .effect,
        Effect.deny,
      );
    },
  );
}
