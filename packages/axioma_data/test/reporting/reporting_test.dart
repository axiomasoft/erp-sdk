// Keep independently inspectable setup and mutation steps in security tests.
// ignore_for_file: cascade_invocations
import 'dart:convert';

import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../projections/projection_test.dart' show Journal;
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;
import 'support.dart';

void main() {
  for (final pg in [false, true]) {
    group('reporting ${pg ? 'PG' : 'SQLite'}', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late Pdp authz;
      late SemanticQuery query;
      late FactSchema facts;
      late TestIds ids;
      setUp(() async {
        fixture = await (pg ? h.Fixture.postgres() : h.Fixture.sqlite());
        facts = FactSchema();
        db = await fixture.open(
          schema: h.modules(extra: [facts, RptSchemaModule()]),
        );
        authz = pdp();
        ids = TestIds();
        query = db.reporting(authz: authz, clock: TestClock(), ids: ids);
        await db.metrics.register(bundle());
      });
      tearDown(() => fixture.close());
      test(
        'drill == MCP bytes; independent exact row oracle, tenant and joins',
        () async {
          final r = request(
            metrics: ['total', 'count', 'average', 'doubled'],
            group: ['category'],
          );
          final drill = (await query.run(r, actor())).toJson();
          final mcp = (await query.run(
            SemanticRequest.fromJson(r.toJson()),
            actor(channel: 'mcp'),
          )).toJson();
          expect(
            utf8.encode(CanonicalJson.canonicalize(drill)),
            utf8.encode(CanonicalJson.canonicalize(mcp)),
          );
          expect(drill['kind'], 'result');
          final visible = facts.facts.where(
            (f) =>
                f['org_id'] == orgA &&
                f['created_by'] == 'alice' &&
                (f['posted']! as int) <= 100,
          );
          final total = visible.fold<int>(
            0,
            (sum, f) => sum + (f['amount']! as int),
          );
          final row = (drill['rows']! as List).single as Map;
          expect(row['total'], total);
          expect(row['count'], visible.length);
          expect(row['doubled'], total * 2);
          final foreign = (await query.run(r, actor(org: orgB))).toJson();
          expect(foreign['rows'], isNot(drill['rows']));
          expect(jsonEncode(drill), isNot(contains('fact_entry')));
          expect(jsonEncode(drill), isNot(contains('SELECT ')));
        },
      );
      test(
        'explicit denials before fact reads; no partial organization total',
        () async {
          expect(
            (await query.run(
              request(metrics: ['missing']),
              actor(),
            )).toJson()['kind'],
            'reject',
          );
          expect(
            (await query.run(
              request(metrics: ['org_total']),
              actor(),
            )).toJson()['reason'],
            'deny.partial_org_aggregate',
          );
          expect(
            (await query.run(
              request(metrics: ['opt_total']),
              actor(),
            )).toJson()['kind'],
            'result',
          );
          expect(
            (await query.run(
              request(),
              actor(user: 'unknown'),
            )).toJson()['kind'],
            'reject',
          );
          expect(
            (await query.run(
              request(
                metrics: ['transaction_total'],
                currencyRole: 'transaction',
              ),
              actor(),
            )).toJson()['reason'],
            'invalid.mixed_currency',
          );
          expect(
            (await query.validate(
              request(
                metrics: ['transaction_total'],
                group: ['currency'],
                currencyRole: 'transaction',
              ),
              actor(),
            )).allowed,
            isTrue,
          );
          final empty = (await query.run(
            request(
              group: ['creator'],
              filters: [
                {'dimension': 'creator', 'op': 'eq', 'value': 'nobody'},
              ],
            ),
            actor(),
          )).toJson();
          expect(empty['kind'], 'result');
          expect(empty['rows'], isEmpty);
          final runs = await fixture.raw(
            'SELECT COUNT(*) AS n FROM rpt_run',
            h.orgA,
          );
          expect(runs.single['n'], 2);
        },
      );
      test(
        'mask in SELECT; audit and revocation gates',
        () async {
          final result = (await query.run(
            request(metrics: ['masked']),
            actor(),
          )).toJson();
          expect((result['rows']! as List).single, {'masked': null});
          expect(
            (result['columns']! as List).single,
            containsPair('masked', true),
          );
          final snapshots = await fixture.raw(
            'SELECT compiled_sql FROM rpt_run',
            h.orgA,
          );
          final sql =
              (jsonDecode(snapshots.single['compiled_sql']! as String)
                      as Map)['sql']!
                  as String;
          // Output-only masking would still read the protected amount.
          // Assert the executed SELECT itself never touches that column.
          expect(sql.split(' FROM ').first, isNot(contains('"amount"')));
          authz.putPolicy(
            Policy(
              'audit',
              'ability',
              'entry.read',
              const Lit(true),
              obligation: 'auditRead',
            ),
          );
          expect(
            (await query.run(request(), actor())).toJson()['reason'],
            'deny.obligation_unhandled',
          );
          var calls = 0;
          final audited = db.reporting(
            authz: authz,
            clock: TestClock(),
            ids: ids,
            fulfill: (a, r, d, o) async {
              calls++;
              expect(o.map((o) => o.kind), contains('auditRead'));
              return true;
            },
          );
          expect(
            (await audited.run(request(), actor())).toJson()['kind'],
            'result',
          );
          expect(calls, 1);
          final revoked = db.reporting(
            authz: authz,
            clock: TestClock(),
            ids: ids,
            fulfill: (a, r, d, o) async {
              authz.putSubject(Subject('alice', orgA, const []));
              return true;
            },
          );
          expect(
            (await revoked.run(request(), actor())).toJson()['reason'],
            'deny.stale_policy',
          );
        },
      );
      test(
        'default currency grouping precedes mixed-currency validation',
        () async {
          final explicit = request(
            metrics: ['transaction_total'],
            group: ['currency'],
            currencyRole: 'transaction',
          );
          final json = explicit.toJson()..remove('groupBy');
          expect(
            (await query.run(SemanticRequest.fromJson(json), actor())).toJson(),
            (await query.run(explicit, actor())).toJson(),
          );
          final ungrouped = SemanticRequest.fromJson({...json, 'groupBy': []});
          expect(
            (await query.run(ungrouped, actor())).toJson()['reason'],
            'invalid.mixed_currency',
          );
        },
      );
      test(
        'definition pinning, as-of and immutable content/run records',
        () async {
          final original = (await query.run(
            request(),
            actor(user: 'boss'),
          )).toJson();
          await db.metrics.register({
            'metrics': [
              metric(
                'total',
                3010,
                expression: {'op': 'count'},
                extra: {'version': 2},
              ),
            ],
          });
          final pinned = (await query.run(
            request(versions: {'total': totalId}),
            actor(user: 'boss'),
          )).toJson();
          expect(pinned, original);
          expect(
            (await query.run(request(), actor(user: 'boss'))).toJson()['rows'],
            isNot(original['rows']),
          );
          final late = (await query.run(
            request(asOf: 300, versions: {'total': totalId}),
            actor(user: 'boss'),
          )).toJson();
          expect(late['rows'], isNot(original['rows']));
          await expectLater(
            fixture.raw("UPDATE rpt_metric SET owner='evil'", null),
            throwsA(isA<Exception>()),
          );
          await expectLater(
            fixture.raw('DELETE FROM rpt_run', h.orgA),
            throwsA(isA<Exception>()),
          );
        },
      );
      test(
        'cumulative values and rollup == direct, rebuild and watermark',
        () async {
          final r = request(metrics: ['running', 'total'], group: ['bucket']);
          final direct = (await query.run(r, actor())).toJson();
          var sum = 0;
          for (final row
              in (direct['rows']! as List).cast<Map<String, Object?>>()) {
            sum += row['total']! as int;
            expect(row['running'], sum);
          }
          final journal = Journal()
            ..events[h.orgA] = [
              for (var n = 1; n <= 30; n++) ProjectionEvent(n, n),
            ];
          final rollup = db.reportingRollup(
            query: query,
            request: r,
            actor: actor(),
            source: journal,
          );
          final built = await rollup.ensureReady();
          expect(built.watermark, 30);
          expect(built.result.toJson(), direct);
          expect((await rollup.rebuild()).result.toJson(), direct);
          expect((await rollup.ensureReady()).watermark, 30);
        },
      );
      test(
        'SQL residual matches PDP oracle with nullable predicates',
        () async {
          const conditions = <AxfExpr>[
            Binary('eq', Attr('resource.created_by'), Attr('subject.id')),
            Not(Binary('eq', Attr('resource.state'), Lit('posted'))),
            Binary(
              'or',
              Binary('eq', Attr('resource.state'), Lit('posted')),
              Binary('lt', Attr('resource.amount_minor'), Lit(30000)),
            ),
            Ternary(
              Binary('eq', Attr('context.channel'), Lit('mcp')),
              Binary('gt', Attr('resource.amount_minor'), Lit(70000)),
              Binary('eq', Attr('resource.created_by'), Attr('subject.id')),
            ),
            Binary(
              'or',
              Binary('eq', Attr('resource.amount_minor'), Lit('wrong-type')),
              Binary('eq', Attr('resource.created_by'), Attr('subject.id')),
            ),
          ];
          for (final predicate in conditions) {
            authz.putRole(
              Role('employee', {
                'entry.read': [predicate],
                'category.read': [],
              }),
            );
            for (final channel in ['ui', 'mcp']) {
              for (final org in [orgA, orgB]) {
                final a = actor(org: org, channel: channel);
                final permitted = facts.facts
                    .where(
                      (f) =>
                          f['org_id'] == org &&
                          (f['posted']! as int) <= 100 &&
                          authz
                                  .can(
                                    a.subject,
                                    'entry.read',
                                    ResourceRef(
                                      'entry',
                                      f['id']! as String,
                                      org,
                                      {
                                        'created_by': f['created_by'],
                                        'state': f['state'],
                                        'amount_minor': f['amount'],
                                      },
                                    ),
                                    a.context,
                                  )
                                  .effect ==
                              Effect.allow,
                    )
                    .toList();
                final result = (await query.run(
                  request(metrics: ['total', 'count']),
                  a,
                )).toJson();
                expect(result['kind'], 'result', reason: '$predicate $result');
                expect((result['rows']! as List).single, {
                  'total': permitted.fold<int>(
                    0,
                    (n, f) => n + (f['amount']! as int),
                  ),
                  'count': permitted.length,
                });
              }
            }
          }
          authz.putRole(
            Role('employee', {
              'entry.read': [
                const Binary('eq', Attr('resource.cost_center'), Lit('north')),
              ],
            }),
          );
          expect(
            (await query.run(request(), actor())).toJson()['reason'],
            'deny.unmapped_predicate',
          );
        },
      );
      test(
        'rollup hits only at matching watermark, definitions and authorization',
        () async {
          final r = request();
          final journal = Journal()..events[h.orgA] = [ProjectionEvent(1, 1)];
          final builder = db.reportingRollup(
            query: query,
            request: r,
            actor: actor(),
            source: journal,
          );
          final direct = (await builder.rebuild()).result.toJson();
          expect((await query.run(r, actor())).toJson(), direct);
          Future<String> lastSource() async {
            final rows = await fixture.raw(
              'SELECT compiled_sql FROM rpt_run ORDER BY id DESC LIMIT 1',
              h.orgA,
            );
            return (jsonDecode(rows.single['compiled_sql']! as String)
                    as Map)['source']!
                as String;
          }

          expect(await lastSource(), 'rollup');
          journal.events[h.orgA]!.add(ProjectionEvent(2, 2));
          await query.run(r, actor());
          expect(await lastSource(), 'direct');
          await builder.ensureReady();
          await query.run(r, actor());
          expect(await lastSource(), 'rollup');
          authz.putRole(Role('employee', {'entry.read': []}));
          final broader = (await query.run(r, actor())).toJson();
          expect(await lastSource(), 'direct');
          expect(broader['rows'], isNot(direct['rows']));
          authz.putSubject(Subject('alice', orgA, const []));
          expect((await query.run(r, actor())).toJson()['kind'], 'reject');
        },
      );
      test(
        'dimension access, version pins and failed PEP are enforced',
        () async {
          await db.metrics.register({
            'dimensions': [
              {
                'id': uid(2100),
                'key': 'amount',
                'owner': 'core',
                'version': 1,
                'modelId': modelId,
                'column': 'amount',
                'kind': 'categorical',
                'dataType': 'int64',
                'valueAbility': 'entry.amount.read',
              },
            ],
          });
          expect(
            (await query.run(
              request(group: ['amount']),
              actor(),
            )).toJson()['kind'],
            'reject',
          );
          expect(
            (await query.run(
              request(group: ['amount']),
              actor(user: 'boss'),
            )).toJson()['kind'],
            'result',
          );
          final old = request(group: ['creator']);
          final result = (await query.run(old, actor())).toJson();
          await db.metrics.register({
            'dimensions': [
              {
                'id': uid(2101),
                'key': 'creator',
                'owner': 'core',
                'version': 2,
                'modelId': modelId,
                'column': 'currency',
                'kind': 'categorical',
                'dataType': 'text',
              },
            ],
          });
          expect(
            (await query.run(old, actor())).toJson()['rows'],
            isNot(result['rows']),
          );
          final pinned = SemanticRequest.fromJson({
            ...old.toJson(),
            'dimensionVersions': {'creator': uid(2003)},
          });
          expect((await query.run(pinned, actor())).toJson(), result);
          authz.putPolicy(
            Policy(
              'audit',
              'ability',
              'entry.read',
              const Lit(true),
              obligation: 'auditRead',
            ),
          );
          final failed = db.reporting(
            authz: authz,
            clock: TestClock(),
            ids: ids,
            fulfill: (a, r, d, o) async => throw Exception('audit unavailable'),
          );
          expect(
            (await failed.run(request(), actor())).toJson()['reason'],
            'deny.obligation_unhandled',
          );
        },
      );
      test(
        'compensating append invalidates rollup and rebuild matches oracle',
        () async {
          final journal = Journal()..events[h.orgA] = [ProjectionEvent(1, 1)];
          final builder = db.reportingRollup(
            query: query,
            request: request(),
            actor: actor(),
            source: journal,
          );
          final prior = (await builder.ensureReady()).result.toJson();
          await fixture.raw(
            'INSERT INTO fact_entry '
            '(id,org_id,created_by,amount,occurred,posted,bucket,sequence,'
            'currency,category_id,state) '
            "VALUES ('${uid(999999)}','$orgA','alice',-100,5,50,0,31, "
            "'RUB','${uid(9000)}','posted')",
            h.orgA,
          );
          journal.events[h.orgA]!.add(ProjectionEvent(2, 2));
          final direct = (await query.run(request(), actor())).toJson();
          final before =
              ((prior['rows']! as List).single as Map)['total']! as int;
          expect(
            ((direct['rows']! as List).single as Map)['total'],
            before - 100,
          );
          expect((await builder.ensureReady()).result.toJson(), direct);
          expect((await builder.rebuild()).result.toJson(), direct);
        },
      );
      test(
        'configured multi-hop path requires every relation ability',
        () async {
          final content = bundle();
          final models = (content['models']! as List)
              .cast<Map<String, Object?>>();
          await db.metrics.register({
            'models': [
              {
                ...models[0],
                'id': uid(1100),
                'version': 2,
                'joins': [
                  {
                    'targetModel': uid(1101),
                    'localColumn': 'category_id',
                    'targetColumn': 'id',
                  },
                ],
              },
              {
                ...models[1],
                'id': uid(1101),
                'version': 2,
                'joins': [
                  {
                    'targetModel': uid(1102),
                    'localColumn': 'id',
                    'targetColumn': 'id',
                  },
                ],
              },
              {
                ...models[1],
                'id': uid(1102),
                'key': 'category_detail',
                'readAbility': 'category.detail.read',
              },
            ],
            'dimensions': [
              {
                'id': uid(2200),
                'key': 'detail',
                'owner': 'core',
                'version': 1,
                'modelId': uid(1102),
                'column': 'label',
                'kind': 'categorical',
                'dataType': 'text',
              },
            ],
            'metrics': [
              metric('multi_hop', 3200, extra: {'modelId': uid(1100)}),
            ],
          });
          var refs = 0;
          final p = Pdp(
            [
              const Ability('entry.read', 'entry'),
              const Ability('category.read', 'category'),
              const Ability('category.detail.read', 'category'),
            ],
            clock: () => 100,
            newRef: () => '${refs++}',
          );
          p.putSubject(Subject('alice', orgA, const ['reader']));
          p.putRole(Role('reader', {'entry.read': [], 'category.read': []}));
          final q = db.reporting(authz: p, clock: TestClock(), ids: ids);
          final r = request(metrics: ['multi_hop'], group: ['detail']);
          expect((await q.run(r, actor())).toJson()['kind'], 'reject');
          p.putRole(
            Role('reader', {
              'entry.read': [],
              'category.read': [],
              'category.detail.read': [],
            }),
          );
          final result = (await q.run(r, actor())).toJson();
          expect(result['kind'], 'result');
          final total = (result['rows']! as List)
              .cast<Map<String, Object?>>()
              .fold<int>(0, (n, r) => n + (r['multi_hop']! as int));
          expect(
            total,
            facts.facts
                .where(
                  (f) => f['org_id'] == orgA && (f['posted']! as int) <= 100,
                )
                .fold<int>(0, (n, f) => n + (f['amount']! as int)),
          );
        },
      );
      if (pg) {
        test(
          'two restricted PostgreSQL roles, FORCE RLS and tenant isolation',
          () async {
            final connection = fixture.connection as PostgresConnection;
            final role = '${connection.database}_second';
            await fixture.raw(
              'CREATE ROLE "$role" NOLOGIN NOSUPERUSER NOBYPASSRLS',
              null,
            );
            AxiomaDatabase? other;
            try {
              await fixture.raw(
                'GRANT USAGE ON SCHEMA public TO "$role"',
                null,
              );
              await fixture.raw(
                'GRANT SELECT, INSERT, UPDATE, DELETE '
                'ON ALL TABLES IN SCHEMA public TO "$role"',
                null,
              );
              await fixture.raw(
                'GRANT "axioma_app" TO "$role"',
                null,
              );
              other = await AxiomaDatabase.compose(
                connection: PostgresConnection(
                  host: connection.host,
                  port: connection.port,
                  database: connection.database,
                  username: connection.username,
                  password: connection.password,
                  requireTls: false,
                  runtimeRole: role,
                ),
                modules: h.modules(extra: [facts, RptSchemaModule()]),
              );
              final second = other.reporting(
                authz: authz,
                clock: TestClock(),
                ids: ids,
              );
              final a = (await query.run(request(), actor())).toJson();
              final b = (await second.run(
                request(),
                actor(org: orgB),
              )).toJson();
              expect(a['kind'], 'result');
              expect(b['kind'], 'result');
              expect(a['rows'], isNot(b['rows']));
              final roles = await fixture.raw(
                'SELECT rolsuper, rolbypassrls FROM pg_roles '
                "WHERE rolname IN ('$role','${connection.runtimeRole}')",
                null,
              );
              expect(roles.length, 2);
              expect(
                roles.every(
                  (r) => r['rolsuper'] == false && r['rolbypassrls'] == false,
                ),
                isTrue,
              );
              final flags = await fixture.raw(
                'SELECT relrowsecurity, relforcerowsecurity FROM pg_class '
                "WHERE relname='fact_entry'",
                null,
              );
              expect(flags.single, {
                'relrowsecurity': true,
                'relforcerowsecurity': true,
              });
              final tenants = await fixture.raw(
                'SELECT DISTINCT org_id FROM fact_entry',
                h.orgA,
              );
              expect(tenants.single['org_id'], orgA);
            } finally {
              await other?.close();
              await fixture.raw('DROP OWNED BY "$role"', null);
              await fixture.raw('DROP ROLE "$role"', null);
            }
          },
        );
      }
      test(
        'strict content and request reject injection, cycles, invalid joins',
        () async {
          expect(
            () => SemanticRequest.fromJson({
              ...request().toJson(),
              'sql': 'evil',
            }),
            throwsArgumentError,
          );
          await expectLater(
            db.metrics.register({
              'metrics': [
                metric(
                  'bad',
                  3100,
                  expression: {'op': 'sum', 'column': 'amount; DROP TABLE x'},
                ),
              ],
            }),
            throwsArgumentError,
          );
          await expectLater(
            db.metrics.register({
              'metrics': [
                metric(
                  'cycle',
                  3101,
                  type: 'derived',
                  expression: {
                    'op': 'add',
                    'left': uid(3101),
                    'right': totalId,
                  },
                ),
              ],
            }),
            throwsArgumentError,
          );
          await expectLater(
            db.metrics.register({
              'metrics': [
                metric('bad', 3102, extra: {'code': 'evil'}),
              ],
            }),
            throwsArgumentError,
          );
          expect((await query.describe())['metrics'], isNotEmpty);
        },
      );
    });
  }
}
