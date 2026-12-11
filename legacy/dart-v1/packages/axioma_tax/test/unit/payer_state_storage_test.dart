import 'package:axioma_contracts/axioma_contracts.dart' show OrgId;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/payer_state_support.dart';
import '../../../axioma_data/test/tax_content/support.dart';
import '../support/calculation.dart';
import '../support/domain.dart' show TestClock, TestIds;
import '../support/payer_state.dart';

PayerPosting _posting(
  int position, {
  OrgId? org,
  String raw = '10.4',
  int emitted = 10,
  String? party,
  BusinessDate date = const BusinessDate(2026, 6, 1),
}) => PayerPosting(
  position: position,
  orgId: (org ?? data.orgA).value.toString(),
  effectiveDate: date,
  deltas: [
    PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: raw),
    PayerMetricDelta(metricKey: 'test.emitted_ytd', valueMinor: emitted),
    PayerMetricDelta(metricKey: 'income_ytd.test', valueMinor: 104),
    if (party != null)
      PayerMetricDelta(
        metricKey: 'employee_base_ytd',
        partyId: party,
        valueMinor: 104,
      ),
  ],
);

void main() {
  for (final pg in [false, true]) {
    group('payer_state storage ${pg ? 'PG' : 'SQLite'}', () {
      late data.Fixture fixture;
      late AxiomaDatabase db;
      late PayerJournal journal;
      late TestIds ids;
      final clock = TestClock();
      PayerStateRepository repository({OrgId? org, AxiomaDatabase? database}) =>
          PayerStateRepository(
            database: database ?? db,
            orgId: org ?? data.orgA,
            source: journal,
            clock: clock,
            ids: ids,
          );
      setUp(() async {
        fixture = await (pg ? data.Fixture.postgres() : data.Fixture.sqlite());
        db = await fixture.open(schema: payerSchema());
        await seedPayerOrganizations(fixture, db);
        journal = PayerJournal();
        ids = TestIds();
        clock.now = DateTime.utc(2026, 6);
      });
      tearDown(() => fixture.close());

      test(
        'exact atomic pair, duplicate catch-up, restart and T-15 rebuild',
        () async {
          journal.add(data.orgA, _posting(1));
          final repo = repository();
          await repo.catchUp();
          journal.add(data.orgA, _posting(2, emitted: 11));
          final incremental = await repo.catchUp();
          final rows = await repo.storage.read();
          expect(
            rows.singleWhere(
              (r) => r['metric_key'] == 'test.raw_ytd',
            )['raw_decimal'],
            '20.8',
          );
          expect(
            rows.singleWhere(
              (r) => r['metric_key'] == 'test.raw_ytd',
            )['value_minor'],
            isNull,
          );
          expect(
            rows.singleWhere(
              (r) => r['metric_key'] == 'test.emitted_ytd',
            )['value_minor'],
            21,
          );
          clock.now = DateTime.utc(2026, 6, 2);
          expect((await repo.catchUp()).toJson(), incremental.toJson());
          expect(await repo.storage.read(), rows);
          expect(journal.readsAfter, [0, 1, 2]);
          db = await fixture.open(schema: payerSchema());
          expect((await repository().catchUp()).toJson(), incremental.toJson());
          expect(journal.readsAfter.last, 2);
          await corruptPayerState(fixture, data.orgA);
          final corrupted = await repository().catchUp();
          expect(corrupted.toJson(), isNot(incremental.toJson()));
          final rebuilt = await repository().rebuild();
          expect(journal.readsAfter.last, 0);
          expect(rebuilt.toJson(), incremental.toJson());
          final rebuiltRows = await repository().storage.read();
          expect(
            [
              for (final row in rebuiltRows) {...row, 'rebuilt_at': 0},
            ],
            [
              for (final row in rows) {...row, 'rebuilt_at': 0},
            ],
          );
          expect((await repository().rebuild()).toJson(), rebuilt.toJson());
        },
      );

      test(
        'organizations, retro year, exact raw precision and competing builds',
        () async {
          journal
            ..add(
              data.orgA,
              _posting(1, raw: '0.000000000000000000000000001', emitted: 0),
            )
            ..add(
              data.orgB,
              _posting(1, org: data.orgB, raw: '99', emitted: 99),
            );
          final concurrent = await Future.wait([
            repository().catchUp(),
            repository().catchUp(),
          ]);
          expect(concurrent[0].toJson(), concurrent[1].toJson());
          final b = await repository(org: data.orgB).catchUp();
          journal.add(
            data.orgA,
            _posting(
              5,
              raw: '1.234567890123456789',
              emitted: 1,
              date: const BusinessDate(2025, 12, 31),
            ),
          );
          final a = await repository().catchUp();
          expect(a.watermark, 5);
          expect(a.metrics.values.map((m) => m.periodYear).toSet(), {
            2025,
            2026,
          });

          expect(
            (await repository(org: data.orgB).catchUp()).toJson(),
            b.toJson(),
          );
          final rowsA = await repository().storage.read();
          final rowsB = await repository(org: data.orgB).storage.read();
          expect(
            rowsA.map((r) => r['org_id']),
            everyElement(data.orgA.value.toString()),
          );
          expect(
            rowsB.map((r) => r['org_id']),
            everyElement(data.orgB.value.toString()),
          );
          await expectLater(
            repository(org: data.orgB).storage.replace(rowsA),
            throwsArgumentError,
          );
          expect(await repository(org: data.orgB).storage.read(), rowsB);
          expect((await repository().rebuild()).toJson(), a.toJson());
        },
      );

      test(
        'retro invalidates old facts and catches up emission',
        () async {
          journal
            ..add(data.orgA, _posting(1))
            ..add(data.orgA, _posting(2, emitted: 11));
          final repo = repository();
          const keys = {'test.raw_ytd', 'test.emitted_ytd'};
          final before = await repo.catchUp();
          final oldFacts = before.facts(periodYear: 2026, keys: keys);
          journal.add(
            data.orgA,
            PayerPosting(
              position: 3,
              orgId: data.orgA.value.toString(),
              effectiveDate: const BusinessDate(2026, 1, 1),
              deltas: [
                PayerMetricDelta.raw(
                  metricKey: 'test.raw_ytd',
                  rawDecimal: '5',
                ),
              ],
            ),
          );
          final retro = await repo.catchUp();
          final required = retro.requiredWatermark(
            periodYear: 2026,
            keys: keys,
          );
          final rs = rules([
            calcRule(rate: 100000000, scope: RoundingScope.perPayerPeriod),
          ]);
          expect(
            () => calculate(
              ruleset: rs,
              facts: input(
                [line(104)],
                org: data.orgA.value.toString(),
                accumulators: oldFacts,
                watermark: required,
              ),
            ),
            throwsA(isA<StaleAccumulatorError>()),
          );
          final result = calculate(
            ruleset: rs,
            facts: input(
              [line(104)],
              org: data.orgA.value.toString(),
              accumulators: retro.facts(periodYear: 2026, keys: keys),
              watermark: required,
            ),
          );
          expect(result.amountsPerTax['test']!.amountMinor, 15);
          journal.add(
            data.orgA,
            _posting(4, emitted: result.amountsPerTax['test']!.amountMinor),
          );
          final after = await repo.catchUp();
          final facts = after.facts(periodYear: 2026, keys: keys);
          expect(facts['test.raw_ytd']!.rawDecimal, '36.2');
          expect(facts['test.emitted_ytd']!.valueMinor, 36);
          expect((await repo.rebuild()).toJson(), after.toJson());
          expect(oldFacts['test.raw_ytd']!.rawDecimal, '20.8');
        },
      );

      test(
        'foreign-party FK failure rolls back rows AND advanced checkpoint',
        () async {
          final foreign = data.id(321);
          final party = await db
              .forOrganization(data.orgB)
              .parties
              .create(
                id: foreign,
                kind: 'person',
                name: 'foreign',
                createdAtEpoch: 0,
              );
          expect(party.valueOrNull, isNotNull);
          journal.add(data.orgA, _posting(1));
          final repo = repository();
          await repo.catchUp();
          final beforeRows = await repo.storage.read();
          final beforeCheckpoint = await payerCheckpoint(fixture, data.orgA);
          journal.add(data.orgA, _posting(2, party: foreign.toString()));
          await expectLater(repo.catchUp(), throwsA(anything));
          expect(await repo.storage.read(), beforeRows);
          expect(await payerCheckpoint(fixture, data.orgA), beforeCheckpoint);
          await expectLater(repo.rebuild(), throwsA(anything));
          expect(await repo.storage.read(), beforeRows);
          expect(await payerCheckpoint(fixture, data.orgA), beforeCheckpoint);
        },
      );

      test(
        'incomplete, reordered and foreign journal reads fail closed',
        () async {
          journal.add(data.orgA, _posting(1));
          final repo = repository();
          final original = await repo.catchUp();
          journal
            ..add(data.orgA, _posting(2))
            ..add(data.orgA, _posting(3))
            ..omitTail = true;
          await expectLater(repo.catchUp(), throwsStateError);
          expect(
            (await payerCheckpoint(fixture, data.orgA))['watermark'],
            original.watermark,
          );
          journal
            ..omitTail = false
            ..reverse = true;
          await expectLater(repo.catchUp(), throwsStateError);
          journal
            ..reverse = false
            ..add(data.orgA, _posting(4, org: data.orgB));
          await expectLater(repo.catchUp(), throwsArgumentError);
          expect(
            (await payerCheckpoint(fixture, data.orgA))['watermark'],
            original.watermark,
          );
        },
      );

      test(
        'replace validates duplicate buckets, exact denomination and fields',
        () async {
          journal.add(data.orgA, _posting(1));
          final repo = repository();
          await repo.catchUp();
          final rows = await repo.storage.read();
          final raw = rows.singleWhere(
            (r) => r['metric_key'] == 'test.raw_ytd',
          );
          for (final broken in [
            {...raw, 'raw_decimal': '10.40'},
            {...raw, 'raw_decimal': null, 'value_minor': 10},
            {...raw, 'raw_decimal': '1e10'},
            {...raw, 'extra': true},
            {...raw, 'value_nano': 1},
          ]) {
            await expectLater(
              repo.storage.replace([broken]),
              throwsArgumentError,
            );
            expect(await repo.storage.read(), rows);
          }
          await expectLater(
            repo.storage.replace([
              raw,
              {...raw, 'id': ids.next().toString()},
            ]),
            throwsArgumentError,
          );
          expect(await repo.storage.read(), rows);
        },
      );

      test(
        'combined install and raw upgrade across two schema revisions',
        () async {
          final prior = await (pg
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          addTearDown(prior.close);
          final initial = await prior.open(
            schema: [
              for (final module in payerSchema())
                if (module.key != 'tax') module,
            ],
          );
          await seedPayerOrganizations(prior, initial);
          final upgraded = await prior.open(
            schema: payerSchema(installAt: 2, rawUpgradeAt: 3),
            version: 3,
          );
          journal.add(data.orgA, _posting(1));
          final repo = repository(database: upgraded);
          final state = await repo.catchUp();
          expect(state.watermark, 1);
          final raw = (await repo.storage.read()).singleWhere(
            (row) => row['metric_key'] == 'test.raw_ytd',
          );
          expect(raw['raw_decimal'], '10.4');
          expect(raw['value_minor'], isNull);
        },
      );

      test(
        'forward raw migration preserves history and rebuilds legacy raw',
        () async {
          db = await fixture.open(schema: payerSchema());
          // Use a separate pre-D54 database; current fixture already has the
          // column.
          final legacy = await (pg
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          addTearDown(legacy.close);
          final legacyDb = await legacy.open(schema: payerSchema(legacy: true));
          await seedPayerOrganizations(legacy, legacyDb);
          await insertSeed(
            legacy,
            SchemaSeed('tax_payer_state', {
              'id': ids.next().toString(),
              'org_id': data.orgA.value.toString(),
              'created_at': 0,
              'party_id': null,
              'metric_key': 'test.raw_ytd',
              'period_year': 2026,
              'as_of': '2026-06-01',
              'value_minor': 10,
              'value_nano': null,
              'source_watermark': 1,
              'rebuilt_at': 0,
            }),
          );
          final migrated = await legacy.open(
            schema: payerSchema(rawUpgradeAt: 2),
            version: 2,
          );
          final legacyRows = await migrated
              .forOrganization(data.orgA)
              .taxPayerStates
              .read();
          expect(legacyRows.single['raw_decimal'], isNull);
          expect(legacyRows.single['value_minor'], 10);
          journal.add(data.orgA, _posting(1));
          final repo = repository(database: migrated);
          await repo.catchUp();
          final rows = await repo.storage.read();
          final raw = rows.singleWhere(
            (r) => r['metric_key'] == 'test.raw_ytd',
          );
          expect(raw['raw_decimal'], '10.4');
          expect(raw['value_minor'], isNull);
          expect((await repo.rebuild()).watermark, 1);
        },
      );

      if (pg) {
        test(
          'independent connections serialize checkpoint and materialization',
          () async {
            final connection = fixture.connection as PostgresConnection;
            final peer = await AxiomaDatabase.compose(
              connection: PostgresConnection(
                host: connection.host,
                port: connection.port,
                database: connection.database,
                username: connection.username,
                password: connection.password,
                requireTls: false,
                runtimeRole: connection.runtimeRole,
              ),
              modules: payerSchema(),
            );
            addTearDown(peer.close);
            journal
              ..add(data.orgA, _posting(1))
              ..add(data.orgA, _posting(2, emitted: 11));
            final states = await Future.wait([
              repository().catchUp(),
              repository(database: peer).catchUp(),
            ]);
            expect(states[0].toJson(), states[1].toJson());
            expect((await repository().rebuild()).toJson(), states[0].toJson());
          },
        );
      }
    }, tags: [if (pg) 'pg' else 'sqlite']);
  }
}
