// Keep independently inspectable setup and mutation steps in security tests.
// ignore_for_file: cascade_invocations
import 'dart:convert';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:test/test.dart';
import 'support/refs.dart';

void main() {
  test('P7 M11 missing obligation attribute attaches dualControl', () {
    final p = Pdp(
      [const Ability('x.read', 'x')],
      clock: () => 100,
      newRef: newRef,
    );
    final s = Subject('u', 'o', const ['reader']);
    p.putRole(Role('reader', {'x.read': []}));
    p.putSubject(s);
    p.putPolicy(
      Policy(
        'approval',
        'ability',
        'x.read',
        const Binary('gt', Attr('resource.amount_minor'), Lit(100)),
        obligation: 'dualControl',
      ),
    );
    final d = p.can(s, 'x.read', ResourceRef('x', 'r', 'o'), AuthzContext());
    expect(d.effect, Effect.allow);
    expect(d.obligations.map((o) => o.kind), contains('dualControl'));
    expect(d.trace.warnings, isNotEmpty);
  });
  test('P5 delegation chain never forwards delegated-only rights', () {
    final p = Pdp(
      [const Ability('x.read', 'x')],
      clock: () => 100,
      newRef: newRef,
    );
    final a = Subject('a', 'o', const ['reader']);
    final b = Subject('b', 'o', const []);
    final c = Subject('c', 'o', const []);
    p.putRole(Role('reader', {'x.read': []}));
    [a, b, c].forEach(p.putSubject);
    p.putDelegation(
      Delegation('ab', keyOf(a), keyOf(b), 200, action: 'x.read'),
    );
    p.putDelegation(
      Delegation('bc', keyOf(b), keyOf(c), 200, action: 'x.read'),
    );
    final r = ResourceRef('x', 'r', 'o');
    expect(p.can(b, 'x.read', r, AuthzContext()).effect, Effect.allow);
    expect(p.can(c, 'x.read', r, AuthzContext()).effect, Effect.deny);
    p.putSubject(Subject('a', 'o', const []));
    expect(p.can(b, 'x.read', r, AuthzContext()).effect, Effect.deny);
    expect(p.can(c, 'x.read', r, AuthzContext()).effect, Effect.deny);
  });
  test('P9 separate version counters and immutable decision inputs', () {
    final p = Pdp(
      [const Ability('x.read', 'x')],
      clock: () => 100,
      newRef: newRef,
    );
    final attrs = <String, Object?>{'cost_center': 'a'};
    final s = Subject('u', 'o', const ['r'], attrs);
    attrs['cost_center'] = 'changed';
    expect(s.attrs['cost_center'], 'a');
    p.putSubject(s);
    p.putRole(Role('r', {'x.read': []}));
    for (var i = 0; i < 20; i++) {
      p.putSubject(s);
    }
    final r = ResourceRef('x', 'r', 'o');
    expect(p.can(s, 'x.read', r, AuthzContext()).effect, Effect.allow);
    p.putPolicy(
      Policy('org', 'ability', 'x.read', const Lit(false), orgId: 'o'),
    );
    expect(p.can(s, 'x.read', r, AuthzContext()).effect, Effect.deny);
    expect(p.explain('unknown'), isA<ExplanationNotFound>());
  });
  test('P9 high org version cannot hide a subject revocation', () {
    final p = Pdp(
      [const Ability('x.read', 'x')],
      clock: () => 100,
      newRef: newRef,
    );
    final s = Subject('u', 'o', const ['r']);
    p.putSubject(s);
    p.putRole(Role('r', {'x.read': []}));
    for (var i = 0; i < 20; i++) {
      p.bumpOrg('o');
    }
    final r = ResourceRef('x', 'r', 'o');
    expect(p.can(s, 'x.read', r, AuthzContext()).effect, Effect.allow);
    p.putSubject(Subject('u', 'o', const []));
    expect(p.can(s, 'x.read', r, AuthzContext()).effect, Effect.deny);
  });
  test(
    'declared extension attributes bind and unknown paths reject on save',
    () {
      const expr = Binary('eq', Attr('resource.ext.region'), Lit('north'));
      expect(() => Policy('x', 'ability', 'x.read', expr), throwsArgumentError);
      final policy = Policy(
        'x',
        'ability',
        'x.read',
        expr,
        declaredAttributes: {'resource.ext.region'},
      );
      final p = Pdp(
        [const Ability('x.read', 'x')],
        clock: () => 100,
        newRef: newRef,
      );
      final s = Subject('u', 'o', const ['r']);
      p.putSubject(s);
      p.putRole(Role('r', {'x.read': []}));
      p.putPolicy(policy);
      expect(
        p
            .can(
              s,
              'x.read',
              ResourceRef('x', 'r', 'o', const {
                'ext': {'region': 'north'},
              }),
              AuthzContext(),
            )
            .effect,
        Effect.allow,
      );
    },
  );
  test('builtin accountant numeric, unlimited and missing limits', () {
    const catalog = [Ability('fin.entry.post', 'fin.entry')];
    final p = Pdp(catalog, clock: () => 100, newRef: newRef);
    builtinRoleTemplates(catalog).forEach(p.putRole);
    for (final limit in <Object?>[10, 'unlimited', null]) {
      final s = Subject(
        'u',
        'o',
        const ['builtin.accountant'],
        {'post_limit_minor': limit, 'post_limit_currency': 'RUB'},
      );
      p.putSubject(s);
      final r = ResourceRef('fin.entry', 'r', 'o', const {
        'currency': 'RUB',
        'amount_minor': 5,
      });
      expect(
        p.can(s, 'fin.entry.post', r, AuthzContext()).effect,
        limit == null ? Effect.deny : Effect.allow,
      );
    }
  });
  test('shared AXF JSON roundtrip, strict schema and missing NOT', () {
    const tree = Ternary(
      Binary('eq', Attr('resource.state'), Lit('draft')),
      Not(Attr('context.confirmation_present')),
      Lit(false),
    );
    final copy = AxfExpr.fromJson(
      jsonDecode(jsonEncode(tree.toJson())) as Map<String, Object?>,
    );
    expect(copy.toJson(), tree.toJson());
    final outcome = copy.compile()(AttrBag({'resource.state': 'draft'}));
    expect(outcome.value, isFalse);
    expect(outcome.warnings, isNotEmpty);
    expect(
      () => AxfExpr.fromJson({'op': 'lit', 'value': true, 'code': 'evil'}),
      throwsArgumentError,
    );
  });
}
