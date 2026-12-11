// Keep independently inspectable setup and mutation steps in security tests.
// ignore_for_file: cascade_invocations
import 'package:axioma_authz/axioma_authz.dart';
import 'package:test/test.dart';

void main() {
  test(
    'exact residual matches row can across null, NOT, mixed context and OR',
    () {
      var ref = 0;
      final p = Pdp(
        [const Ability('x.read', 'x')],
        clock: () => 100,
        newRef: () => '${ref++}',
      );
      final s = Subject(
        'alice',
        'org',
        const ['reader'],
        const {'cost_center': 'north'},
      );
      p.putSubject(s);
      const own = Binary('eq', Attr('resource.created_by'), Attr('subject.id'));
      const predicates = <AxfExpr>[
        own,
        Not(own),
        Binary('or', own, Binary('eq', Attr('resource.state'), Lit('posted'))),
        Binary('and', own, Binary('eq', Attr('context.channel'), Lit('ui'))),
        Binary('gt', Attr('resource.amount_minor'), Lit(10)),
        Ternary(
          Binary('eq', Attr('resource.state'), Lit('posted')),
          own,
          Not(own),
        ),
        Binary('eq', Attr('resource.cost_center'), Attr('subject.cost_center')),
        Binary('or', Binary('eq', Attr('resource.state'), Lit(null)), own),
      ];
      var comparisons = 0;
      for (final expr in predicates) {
        p.putRole(
          Role('reader', {
            'x.read': [expr],
          }),
        );
        for (final channel in ['ui', 'mcp']) {
          final context = AuthzContext(channel: channel);
          final authorization = p.authorizeQuery(s, [
            ('x.read', ResourceRef('x', null, 'org')),
          ], context);
          for (final creator in [null, 'alice', 'bob']) {
            for (final state in [null, 'posted', 'draft']) {
              for (final amount in [null, 0, 10, 11, 999]) {
                final attrs = <String, Object?>{
                  'created_by': creator,
                  'state': state,
                  'amount_minor': amount,
                  'cost_center': 'north',
                };
                final row = ResourceRef('x', 'row', 'org', attrs);
                final allowed =
                    p.can(s, 'x.read', row, context).effect == Effect.allow;
                final viaQuery =
                    authorization is QueryPermit &&
                    AxfExpr.fromJson(authorization.scopes.single.predicate)
                        .compile()(
                          AttrBag({
                            for (final e in attrs.entries)
                              'resource.${e.key}': e.value,
                            'resource.id': 'row',
                          }),
                        )
                        .value;
                expect(
                  viaQuery,
                  allowed,
                  reason: '$channel ${expr.toJson()} $attrs',
                );
                comparisons++;
              }
            }
          }
        }
      }
      expect(comparisons, 720);
    },
  );
  test(
    'delegated predicate uses delegant identity, resource scope and expiry',
    () {
      var now = 100;
      var ref = 0;
      final p = Pdp(
        [const Ability('x.read', 'x')],
        clock: () => now,
        newRef: () => '${ref++}',
      );
      final a = Subject('alice', 'org', const ['reader']);
      final b = Subject('bob', 'org', const []);
      p.putRole(
        Role('reader', {
          'x.read': [
            const Binary('eq', Attr('resource.created_by'), Attr('subject.id')),
          ],
        }),
      );
      p.putSubject(a);
      p.putSubject(b);
      p.putDelegation(
        Delegation(
          'edge',
          keyOf(a),
          keyOf(b),
          200,
          action: 'x.read',
          resourceId: 'one',
        ),
      );
      final context = AuthzContext();
      final permit =
          p.authorizeQuery(b, [
                ('x.read', ResourceRef('x', null, 'org')),
              ], context)
              as QueryPermit;
      final expr = AxfExpr.fromJson(permit.scopes.single.predicate).compile();
      for (final id in ['one', 'two']) {
        for (final creator in ['alice', 'bob']) {
          expect(
            expr(
              AttrBag({'resource.id': id, 'resource.created_by': creator}),
            ).value,
            p
                    .can(
                      b,
                      'x.read',
                      ResourceRef('x', id, 'org', {'created_by': creator}),
                      context,
                    )
                    .effect ==
                Effect.allow,
          );
        }
      }
      expect(p.isQueryCurrent(permit), isTrue);
      expect(
        p.isQueryCurrent(
          QueryPermit(
            permit.subject,
            permit.context,
            permit.scopes,
            permit.decision,
          ),
        ),
        isFalse,
      );
      now = 200;
      expect(p.isQueryCurrent(permit), isFalse);
      expect(
        p.authorizeQuery(b, [
          ('x.read', ResourceRef('x', null, 'org')),
        ], context),
        isA<QueryDenied>(),
      );
    },
  );
  test(
    'missing runtime obligation attributes stay fail-closed even with false',
    () {
      var refs = 0;
      final p = Pdp(
        [const Ability('x.read', 'x')],
        clock: () => 100,
        newRef: () => '${refs++}',
      );
      final s = Subject('alice', 'org', const ['reader']);
      p.putSubject(s);
      p.putRole(Role('reader', {'x.read': []}));
      p.putPolicy(
        Policy(
          'obligation',
          'ability',
          'x.read',
          const Binary('and', Attr('context.confirmation_present'), Lit(false)),
          obligation: 'confirm',
        ),
      );
      final ordinary = p.can(
        s,
        'x.read',
        ResourceRef('x', 'one', 'org'),
        AuthzContext(),
      );
      final query =
          p.authorizeQuery(s, [
                ('x.read', ResourceRef('x', null, 'org')),
              ], AuthzContext())
              as QueryPermit;
      expect(ordinary.obligations.map((o) => o.kind), contains('confirm'));
      expect(query.decision.obligations, ordinary.obligations);
      expect(
        (p.authorizeQuery(s, [
                  ('x.read', ResourceRef('x', null, 'other')),
                ], AuthzContext())
                as QueryDenied)
            .decision
            .reason,
        'deny.cross_org',
      );
    },
  );
  test(
    'policy mutation invalidates permits and obligations remain mandatory',
    () {
      var ref = 0;
      final p = Pdp(
        [const Ability('x.read', 'x')],
        clock: () => 100,
        newRef: () => '${ref++}',
      );
      final s = Subject('alice', 'org', const ['reader']);
      p.putSubject(s);
      p.putRole(Role('reader', {'x.read': []}));
      p.putPolicy(
        Policy(
          'audit',
          'ability',
          'x.read',
          const Binary('gt', Attr('resource.amount_minor'), Lit(10)),
          obligation: 'auditRead',
        ),
      );
      final permit =
          p.authorizeQuery(s, [
                ('x.read', ResourceRef('x', null, 'org')),
              ], AuthzContext())
              as QueryPermit;
      expect(
        permit.decision.obligations.map((o) => o.kind),
        contains('auditRead'),
      );
      expect(permit.scopes.single.orgWide, isTrue);
      p.putRole(
        Role('reader', {
          'x.read': [const Lit(false)],
        }),
      );
      expect(p.isQueryCurrent(permit), isFalse);
      expect(
        p.authorizeQuery(s, [
          ('x.read', ResourceRef('x', null, 'org')),
        ], AuthzContext()),
        isA<QueryDenied>(),
      );
    },
  );
}
