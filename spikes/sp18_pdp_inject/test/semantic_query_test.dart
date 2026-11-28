import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:drift/drift.dart';
import 'package:semantic_perf/perf.dart';
import 'package:semantic_perf/fixture.dart';
import 'package:sp18_pdp_inject/semantic_query.dart';
import 'package:test/test.dart';

const request = {
  'metric': 'turnover',
  'from': '2025-01-01',
  'to': '2026-01-01',
};
Actor actor({
  String org = '1',
  String id = 'alice',
  AuthzContext context = const AuthzContext(),
}) => Actor(Subject(id, org, []), context);
Map<String, Grant> grants({
  RowScope? scope = const RowScope.all(),
  List<AxfExpr> conditions = const [],
  Set<String> obligations = const {},
  bool mask = false,
}) => {
  for (final key in requiredAbilities.keys)
    key: Grant(
      scope: scope,
      conditions: conditions,
      obligations: obligations,
      maskAmounts: mask,
    ),
};
SemanticQuery service(
  PerfDb db,
  Map<String, Grant> g, {
  Actor? who,
  List<Compilation>? log,
}) {
  final a = who ?? actor();
  return SemanticQuery(
    db,
    FixtureAuthz({(a.subject.orgId, a.subject.id): g}),
    auditCompilation: log?.add,
  );
}

Future<List<Map<String, Object?>>> oracle(
  PerfDb db,
  int org,
  Set<int> branches,
) async {
  // Independent row-by-row reducer: no aggregate SQL or compiled WHERE reused.
  final rows = await db.rows(
    '''SELECT e.org_id,e.branch_id,l.account_id,l.side,l.base_amount_minor
    FROM fin_journal_entry e JOIN fin_journal_line l ON e.id=l.entry_id''',
  );
  final totals = <int, List<int>>{};
  for (final r in rows) {
    if (r['org_id'] != org || !branches.contains(r['branch_id'])) continue;
    final sum = totals.putIfAbsent(r['account_id'] as int, () => [0, 0]);
    sum[r['side'] == 'D' ? 0 : 1] += r['base_amount_minor'] as int;
  }
  final ids = totals.keys.toList()..sort();
  const labels = ['assets', 'liabilities', 'income', 'expense', 'equity'];
  return [
    for (final id in ids)
      {
        'account_id': id,
        'label': labels[(id - 1) ~/ 40],
        'debit_minor': totals[id]![0],
        'credit_minor': totals[id]![1],
      },
  ];
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  for (final pg in [false, true]) {
    group(pg ? 'PG' : 'SQLite', () {
      late PerfFixture f;
      setUpAll(() async {
        f = pg
            ? await PerfFixture.pgFixture()
            : PerfFixture(PerfDb.memory(), () async {});
        await generate(f.db, const GenConfig(rows: 1000, seed: 240918));
      });
      tearDownAll(() async {
        await f.close();
      });
      test(
        'tenant aliases and unsupported runtime resource conditions fail closed',
        () async {
          for (final org in ['01', ' 1', '+1']) {
            final a = actor(org: org),
                q = service(f.db, grants(), who: actor(org: org));
            expect(
              (await q.run(request, a)).toJson()['reason'],
              'deny.identity',
            );
            expect(q.executedQueries, 0);
          }
          final q = service(
            f.db,
            grants(
              conditions: [
                const Binary(
                  'eq',
                  Attr('resource.created_by'),
                  Attr('subject.id'),
                ),
              ],
            ),
          );
          expect(
            (await q.run(request, actor())).toJson()['reason'],
            'deny.condition',
          );
          expect(q.executedQueries, 0);
        },
      );
      test(
        'same subject AND context: same decision, predicate, bindings and rows',
        () async {
          final log = <Compilation>[], a = actor();
          final q = service(
            f.db,
            grants(scope: RowScope.branches([1, 2])),
            log: log,
          );
          final human = await HumanDrill(q, a).call(request);
          final mcp = await McpMetricTool(q, a).call(request);
          expect(mcp.toJson(), human.toJson());
          expect(log[0].sql, log[1].sql);
          expect(log[0].parameters, log[1].parameters);
          expect(log[0].predicate, log[1].predicate);
          expect((human as MetricResult).rows, await oracle(f.db, 1, {1, 2}));
          expect(human.rows, isNotEmpty);
          expect(log[0].sql, contains('WHERE e.org_id='));
          expect(log[0].sql, contains('e.branch_id IN'));
        },
      );
      test(
        'no ability / any missing union ability / no row predicate deny before SQL',
        () async {
          for (final key in requiredAbilities.keys) {
            final g = grants()..remove(key), q = service(f.db, g);
            expect((await q.run(request, actor())) is Reject, isTrue);
            expect(q.executedQueries, 0);
          }
          final q = service(f.db, grants(scope: null));
          final human = await HumanDrill(q, actor()).call(request),
              mcp = await McpMetricTool(q, actor()).call(request);
          expect(human.toJson(), {
            'kind': 'reject',
            'reason': 'deny.missing_predicate',
          });
          expect(mcp.toJson(), human.toJson());
          expect(q.executedQueries, 0);
          final absent = service(f.db, {});
          expect((await absent.run(request, actor())) is Reject, isTrue);
        },
      );
      test(
        'context restrictions execute at runtime; AI cannot widen initiator rights',
        () async {
          final q = service(
            f.db,
            grants(
              scope: RowScope.branches([1]),
              conditions: [
                const Binary('eq', Attr('context.channel'), Lit('ui')),
                const Binary('le', Attr('context.ai_tier'), Lit(1)),
              ],
            ),
          );
          expect(
            await HumanDrill(q, actor()).call(request),
            isA<MetricResult>(),
          );
          final ai = actor(
            context: const AuthzContext(
              channel: 'mcp',
              actorKind: 'ai',
              aiTier: 2,
            ),
          );
          final deny = await McpMetricTool(q, ai).call(request);
          expect(deny, isA<Reject>());
          expect(q.executedQueries, 1);
          expect(
            (await HumanDrill(q, ai).call(request)).toJson(),
            deny.toJson(),
          );
        },
      );
      test(
        'identity and SQL cannot be supplied through transport payload',
        () async {
          final q = service(f.db, grants());
          for (final key in [
            'subject',
            'org_id',
            'context',
            'sql',
            'predicate',
          ]) {
            expect(
              await McpMetricTool(
                q,
                actor(),
              ).call({...request, key: '2 OR 1=1'}),
              isA<Reject>(),
            );
          }
          expect(
            await q.run({...request, 'from': "2025-01-01' OR 1=1 --"}, actor()),
            isA<Reject>(),
          );
          expect(
            await q.run({
              ...request,
              'metric': 'turnover; DROP TABLE fin_journal_line',
            }, actor()),
            isA<Reject>(),
          );
          expect(
            await q.run({...request, 'from': '2025-02-31'}, actor()),
            isA<Reject>(),
          );
          expect(await q.run(request, actor(org: '2')), isA<Reject>());
          expect(await q.run(request, actor(org: '1 OR 1=1')), isA<Reject>());
          expect(q.executedQueries, 0);
        },
      );
      test(
        'org-wide partial aggregate rejects; opt-in marks filtered; empty is not deny',
        () async {
          final q = service(f.db, grants(scope: RowScope.branches([1])));
          expect(
            await q.run({...request, 'metric': 'org_turnover'}, actor()),
            isA<Reject>(),
          );
          expect(q.executedQueries, 0);
          final filtered =
              await q.run({...request, 'metric': 'visible_turnover'}, actor())
                  as MetricResult;
          expect(filtered.filtered, isTrue);
          expect(filtered.rows, await oracle(f.db, 1, {1}));
          final empty =
              await q.run({
                    ...request,
                    'from': '2027-01-01',
                    'to': '2028-01-01',
                  }, actor())
                  as MetricResult;
          expect(empty.rows, isEmpty);
          expect(empty.toJson()['kind'], 'result');
          final full = service(f.db, grants());
          expect(
            (await full.run({...request, 'metric': 'org_turnover'}, actor())
                    as MetricResult)
                .filtered,
            isFalse,
          );
        },
      );
      test(
        'intersect every relation scope, including empty intersection',
        () async {
          final g = grants(scope: RowScope.branches([1, 2]));
          g['account.read'] = Grant(scope: RowScope.branches([2, 3]));
          final q = service(f.db, g);
          expect(
            (await q.run(request, actor()) as MetricResult).rows,
            await oracle(f.db, 1, {2}),
          );
          g['account_group.read'] = Grant(scope: RowScope.branches([1]));
          expect(
            (await service(f.db, g).run(request, actor()) as MetricResult).rows,
            isEmpty,
          );
        },
      );
      test(
        'auditRead enforced before delivery; failed or absent handler rejects',
        () async {
          final q = service(f.db, grants(obligations: {'auditRead'}));
          expect(
            (await q.run(request, actor())).toJson()['reason'],
            'deny.obligation_unhandled',
          );
          expect(q.executedQueries, 0);
          final events = <String>[];
          final result = await McpMetricTool(
            q,
            actor(),
            fulfill: (o) async {
              expect(o, ['auditRead']);
              events.add('audit-durable');
            },
          ).call(request);
          events.add('delivered');
          expect(result, isA<MetricResult>());
          expect(events, ['audit-durable', 'delivered']);
          expect(
            (await HumanDrill(
              q,
              actor(),
              fulfill: (_) async {
                throw StateError('sink down');
              },
            ).call(request)).toJson()['reason'],
            'deny.obligation_failed',
          );
        },
      );
      test(
        'mask applied in SELECT; explanation has no SQL/table names',
        () async {
          final log = <Compilation>[],
              q = service(f.db, grants(mask: true), log: log);
          final r = await q.run(request, actor()) as MetricResult;
          expect(r.masked, isTrue);
          expect(r.rows, isNotEmpty);
          expect(
            r.rows.every(
              (row) =>
                  row['debit_minor'] == null && row['credit_minor'] == null,
            ),
            isTrue,
          );
          expect(log.single.sql, contains('CAST(NULL AS BIGINT)'));
          final payload = jsonEncode(r.toJson());
          for (final token in [
            'SELECT',
            'fin_journal',
            'ref_account',
            'compiled_sql',
          ]) {
            expect(payload, isNot(contains(token)));
          }
        },
      );
      test(
        'seeded corpus: both transports match independent tenant/branch oracle',
        () async {
          final rng = Random(240918);
          for (var i = 0; i < 60; i++) {
            final org = 1 + rng.nextInt(2),
                branches = {
                  for (var b = 1; b <= 3; b++)
                    if (rng.nextBool()) b,
                };
            final a = actor(
              org: '$org',
              id: 's$i',
              context: AuthzContext(
                channel: i.isEven ? 'ui' : 'mcp',
                actorKind: i.isEven ? 'user' : 'ai',
                aiTier: i % 4,
              ),
            );
            final log = <Compilation>[];
            final q = service(
              f.db,
              grants(scope: RowScope.branches(branches)),
              who: a,
              log: log,
            );
            final human = await HumanDrill(q, a).call(request) as MetricResult;
            final mcp = await McpMetricTool(q, a).call(request) as MetricResult;
            expect(mcp.toJson(), human.toJson(), reason: 'case $i');
            expect(
              human.rows,
              await oracle(f.db, org, branches),
              reason: 'oracle $i',
            );
            expect(log[0].predicate, log[1].predicate);
            expect(log[0].parameters, log[1].parameters);
          }
        },
      );
    });
  }
  test(
    'cross-dialect response parity, including mask and explicit rejections',
    () async {
      final pg = await PerfFixture.pgFixture(), sq = PerfDb.memory();
      final results = <Map<String, Object?>>[];
      try {
        for (final db in [sq, pg.db]) {
          await generate(db, const GenConfig(rows: 1000, seed: 240918));
          final q = service(db, grants(scope: RowScope.branches([1, 2])));
          results.add((await q.run(request, actor())).toJson());
          results.add(
            (await q.run({
              ...request,
              'metric': 'org_turnover',
            }, actor())).toJson(),
          );
          results.add(
            (await service(
              db,
              grants(mask: true),
            ).run(request, actor())).toJson(),
          );
        }
        expect(
          jsonEncode(results.sublist(0, 3)),
          jsonEncode(results.sublist(3)),
        );
        final file = File('artifacts/parity.json');
        await file.parent.create(recursive: true);
        await file.writeAsString(
          '${const JsonEncoder.withIndent('  ').convert({'seed': 240918, 'corpus_per_engine': 60, 'parity': true, 'responses': results.sublist(0, 3)})}\n',
        );
      } finally {
        await sq.close();
        await pg.close();
      }
    },
  );
}
