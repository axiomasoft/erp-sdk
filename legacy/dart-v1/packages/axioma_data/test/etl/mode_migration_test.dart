import 'dart:convert';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import '../../../axioma_finance/test/support/fixture.dart';
import '../../../axioma_tax/test/support/domain.dart' show TestClock, TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;
import '../support/harness.dart' as data;
import '../tax_content/support.dart';

List<SchemaModule> schema() => [
  RefTaxSchemaModule(
    seeds: [
      ...data.modules().first.seeds.where((s) => s.table != 'ref_jurisdiction'),
      ...tax.schema().first.seeds,
    ],
  ),
  CoreSchemaModule(),
  DocSchemaModule(),
  SysSchemaModule(),
  tax.RegContentHost(),
  tax.schema().last,
  FinSchemaModule(),
  const ModeMigrationSchemaModule(),
];
Future<AxiomaDatabase> open(data.Fixture f) =>
    f.connection is PostgresConnection ? _pg(f) : f.open(schema: schema());
Future<AxiomaDatabase> _pg(data.Fixture f) async {
  await f.db?.close();
  final c = f.connection as PostgresConnection;
  return f.db = await AxiomaDatabase.compose(
    connection: PostgresConnection(
      host: c.host,
      database: c.database,
      username: c.username,
      password: c.password,
      port: c.port,
      requireTls: false,
      manageSchema: true,
    ),
    modules: schema(),
  );
}

Future<FinanceFixture> source(data.Fixture raw) async {
  final db = await open(raw);
  final f = FinanceFixture(raw, db);
  final content = tax.TaxFixture(raw, db);
  (content.repositories.ids as TestIds).counter = 1000000;
  final j = await content.jurisdiction('RU');
  for (final seed in data.modules()[1].seeds) {
    await insertSeed(
      raw,
      SchemaSeed(seed.table, {...seed.values, 'country_jurisdiction_id': j.id}),
    );
  }
  final rule = await content.taxRule(j.id, value: 104000000);
  final calc = VatCalculator(
    readPort: TaxRuleReadRepository(content.repositories),
    clock: f.clock,
    engineVersion: 'test',
    selector: (req, doc, rows) => TaxSelection(
      facts: TaxFacts(
        orgId: data.orgA.value.toString(),
        dates: FactDates(docDate: req.occurredOn),
        payerKind: 'ip',
        jurisdictionId: j.id,
        minorPerMajor: 100,
        lines: [LineFacts(lineId: 'l', amount: req.legs.first.amount)],
      ),
      bases: [
        const BaseClassification(
          metricKey: 'turnover',
          dateBasis: DateBasis.accrual,
        ),
      ],
    ),
  );
  final a = await f.account('100');
  final b = await f.account('200');
  await Ledger(
    context: f.context,
    tax: calc,
  ).post(f.request(a, b, 'first', amount: 101));
  await content.taxRule(j.id, value: 200000000, supersedes: [rule.id]);
  await f.balance.rebuild();
  await insertSeed(
    raw,
    SchemaSeed('core_user', {
      'id': 'other-user',
      'created_at': 0,
      'email': 'other@example.invalid',
      'password_hash': 'foreign-credential',
      'name': 'Other',
      'status': 'active',
    }),
  );
  await insertSeed(
    raw,
    SchemaSeed('core_membership', {
      'id': 'other-member',
      'created_at': 0,
      'org_id': data.orgB.value.toString(),
      'user_id': 'other-user',
      'role': 'member',
      'direction_scope': null,
    }),
  );
  // Another tenant must never cross the export boundary.
  await insertSeed(
    raw,
    SchemaSeed('sys_audit_record', {
      'id': 'other-audit',
      'created_at': 0,
      'org_id': data.orgB.value.toString(),
      'actor_kind': 'test',
      'actor_id': 'test',
      'initiator_user_id': null,
      'action': 'other',
      'object_type': 'test',
      'object_id': 'test',
      'old_json': null,
      'new_json': null,
      'reason': null,
      'correlation_id': 'test',
    }),
  );
  return f;
}

void main() {
  for (final (fromPg, toPg) in [(false, false), (false, true), (true, false)]) {
    test(
      '${fromPg ? 'PG' : 'SQLite'} -> ${toPg ? 'PG' : 'SQLite'} '
      'preserves history, crash/restart, hashes, exact raw, '
      'replay, rebuild and cutover',
      () async {
        final from = await (fromPg
            ? data.Fixture.postgres()
            : data.Fixture.sqlite());
        final to = await (toPg
            ? data.Fixture.postgres()
            : data.Fixture.sqlite());
        addTearDown(from.close);
        addTearDown(to.close);
        final src = await source(from);
        var target = await open(to);
        final sourceJournal = await src.storage.journal();
        final snapshot = await src.db.modeMigration.export(
          migrationId: 'fixture-run',
          orgId: data.orgA,
          sourceInstallation: 'synthetic-source',
          sdkVersion: '0.1.0',
          clock: src.clock,
        );
        final detached = snapshot.toJson();
        expect(jsonEncode(detached), isNot(contains('other-audit')));
        expect(jsonEncode(detached), isNot(contains('other-user')));
        expect(jsonEncode(detached), isNot(contains('foreign-credential')));
        expect(
          (detached['tables']! as Map).containsKey('fin_balance_projection'),
          isFalse,
        );
        expect(
          snapshot.digest,
          (await src.db.modeMigration.export(
            migrationId: 'fixture-run',
            orgId: data.orgA,
            sourceInstallation: 'synthetic-source',
            sdkVersion: '0.1.0',
            clock: src.clock,
          )).digest,
        );
        await expectLater(
          from.raw(
            'INSERT INTO ref_currency SELECT '
            "'new',created_at,'NEW','001',minor_exponent,"
            'rounding_mode_amount,rounding_mode_price,'
            'override_source FROM ref_currency LIMIT 1',
            null,
          ),
          throwsA(anything),
        );
        await target.modeMigration.stage(
          snapshot,
          orgId: data.orgA,
          sdkVersion: '0.1.0',
        );
        await expectLater(
          target.modeMigration.copy(
            snapshot,
            progress: (table) async {
              if (table == 'fin_journal_entry') throw StateError('power loss');
            },
          ),
          throwsStateError,
        );
        expect(await to.raw('SELECT * FROM fin_journal_entry', null), isEmpty);
        // Persistent staging survives process/connection replacement.
        target = await open(to);
        await expectLater(
          target.modeMigration.cutover(snapshot, authorize: () async {}),
          throwsStateError,
        );
        await target.modeMigration.copy(snapshot);
        await target.modeMigration.copy(snapshot); // no duplicate audit/effects
        await expectLater(
          to.raw("UPDATE core_organization SET name='changed'", null),
          throwsA(anything),
        );
        final fixture = FinanceFixture(to, target);
        expect(
          (await fixture.storage.journal())
              .map(
                (r) => CanonicalJson.canonicalize({
                  'header': r.header,
                  'lines': r.lines,
                  'groups': r.groups,
                }),
              )
              .toList(),
          sourceJournal
              .map(
                (r) => CanonicalJson.canonicalize({
                  'header': r.header,
                  'lines': r.lines,
                  'groups': r.groups,
                }),
              )
              .toList(),
        );
        final rawEmissions =
            jsonDecode(
                  sourceJournal.single.header['exact_emissions']! as String,
                )
                as List;
        expect(rawEmissions, isNotEmpty);
        expect(jsonEncode(rawEmissions), contains('10.504'));
        final calcId =
            sourceJournal.single.lines.firstWhere(
                  (l) => l['tax_calculation_id'] != null,
                )['tax_calculation_id']!
                as String;
        final repository = TaxCalculationRepository(
          storage: target.forOrganization(data.orgA).taxCalculations,
          clock: fixture.clock,
          ids: fixture.ids,
        );
        final persisted = (await repository.read(calcId))!;
        final resolver = tax.TaxFixture(to, target).resolver();
        final rules = await resolver.resolve(
          dates: persisted.facts.dates,
          jurisdictionId: persisted.facts.jurisdictionId,
          context: persisted.facts,
          knowledgeAt: persisted.result.trace.rulesetKnowledgeAt,
        );
        final replay = calculate(ruleset: rules, facts: persisted.facts);
        expect(replay.amountsPerTax, persisted.result.amountsPerTax);
        await expectLater(
          target.modeMigration.verify(
            snapshot,
            rebuild: (_) async {
              throw StateError('rebuild failed');
            },
          ),
          throwsStateError,
        );
        await expectLater(
          target.modeMigration.cutover(snapshot, authorize: () async {}),
          throwsStateError,
        );
        await target.modeMigration.verify(
          snapshot,
          rebuild: (_) async {
            await fixture.balance.rebuild();
          },
        );
        expect(await fixture.balance.read(), isNotEmpty);
        await expectLater(
          target.modeMigration.cutover(
            snapshot,
            authorize: () async {
              throw StateError('authority revoked');
            },
          ),
          throwsStateError,
        );
        expect(
          (await target.modeMigration.cutover(
            snapshot,
            authorize: () async {},
          )).state,
          'ready',
        );
        expect(
          (await target.modeMigration.cutover(
            snapshot,
            authorize: () async {},
          )).state,
          'ready',
        );
        await to.raw("UPDATE core_organization SET name='target writer'", null);
        await open(from);
        await expectLater(
          from.raw("UPDATE core_organization SET name='source writer'", null),
          throwsA(anything),
        );
        expect(
          await target.forOrganization(data.orgB).finance.journal(),
          isEmpty,
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
  test(
    'bad manifests/schema/tenant and failed comparison cannot cut over',
    () async {
      final from = await data.Fixture.sqlite();
      final to = await data.Fixture.sqlite();
      addTearDown(from.close);
      addTearDown(to.close);
      final src = await source(from);
      final target = await open(to);
      final snapshot = await src.db.modeMigration.export(
        migrationId: 'negative',
        orgId: data.orgA,
        sourceInstallation: 'source',
        sdkVersion: '0.1.0',
        clock: TestClock(),
      );
      final bad = snapshot.toJson();
      ((bad['manifest']! as Map).values.first as Map)['count'] = 999;
      expect(() => MigrationSnapshot.fromJson(bad), throwsFormatException);
      await expectLater(
        target.modeMigration.stage(
          snapshot,
          orgId: data.orgB,
          sdkVersion: '0.1.0',
        ),
        throwsStateError,
      );
      await expectLater(
        target.modeMigration.stage(
          snapshot,
          orgId: data.orgA,
          sdkVersion: '9.0.0',
        ),
        throwsStateError,
      );
      await target.modeMigration.stage(
        snapshot,
        orgId: data.orgA,
        sdkVersion: '0.1.0',
      );
      await target.modeMigration.copy(snapshot);
      // Explicit local operator tamper bypasses the fence to test comparison.
      await to.raw('DROP TRIGGER core_organization_mode_update', null);
      await to.raw("UPDATE core_organization SET name='corrupt'", null);
      await expectLater(
        target.modeMigration.verify(snapshot, rebuild: (_) async {}),
        throwsStateError,
      );
      await expectLater(
        target.modeMigration.cutover(snapshot, authorize: () async {}),
        throwsStateError,
      );
      expect(
        (await to.raw(
          'SELECT state FROM mode_migration_run',
          null,
        )).single['state'],
        'copied',
      );
    },
  );
}
