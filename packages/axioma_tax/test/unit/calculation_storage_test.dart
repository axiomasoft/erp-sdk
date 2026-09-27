import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart';
import '../support/calculation.dart';
import '../support/domain.dart' show TestIds;
import '../support/storage.dart';

void main() {
  for (final pg in [false, true]) {
    group('calculation storage ${pg ? 'postgres' : 'sqlite'}', () {
      test(
        'atomic save, complete replay, tenant isolation and rollback',
        () async {
          final f = await TaxFixture.open(postgres: pg);
          addTearDown(f.close);
          final j = await f.jurisdiction('xx');
          await insertSeed(
            f.storage,
            SchemaSeed('ref_currency', {
              'id': 'currency',
              'created_at': 0,
              'code': 'RUB',
              'numeric_code': '643',
              'minor_exponent': 2,
              'rounding_mode_amount': 'halfEven',
              'rounding_mode_price': 'halfEven',
              'override_source': null,
            }),
          );
          for (final org in [data.orgA, data.orgB]) {
            await insertSeed(
              f.storage,
              SchemaSeed('core_organization', {
                'id': org.value.toString(),
                'created_at': 0,
                'name': 'Org',
                'country_jurisdiction_id': j.id,
                'functional_currency': 'RUB',
                'self_party_id': null,
                'settings': '{}',
                'period_locked_until': null,
                'deleted_at': null,
              }),
            );
          }
          await f.taxRule(j.id, value: 120000000);
          final facts = TaxFacts(
            orgId: data.orgA.value.toString(),
            dates: const FactDates(docDate: BusinessDate(2026, 1, 5)),
            payerKind: 'person',
            jurisdictionId: j.id,
            minorPerMajor: 100,
            lines: [line(100)],
            incomeShares: {
              'extra': IncomeShare(partMinor: 80, totalMinor: 100),
            },
          );
          final rs = await f.resolver().resolve(
            dates: facts.dates,
            jurisdictionId: j.id,
            context: facts,
          );
          final result = calculate(ruleset: rs, facts: facts);
          final store = f.db.forOrganization(data.orgA).taxCalculations;
          final ids = TestIds()..counter = 100;
          final repo = TaxCalculationRepository(
            storage: store,
            clock: f.clock,
            ids: ids,
          );
          final id = await repo.save(facts: facts, result: result);
          final saved = (await repo.read(id))!;
          expect(saved.result.trace.traceHash, result.trace.traceHash);
          expect(saved.result.amountsPerTax, result.amountsPerTax);
          expect(saved.facts.incomeShares['extra']!.partMinor, 80);
          expect(
            calculate(ruleset: rs, facts: saved.facts).trace.traceHash,
            result.trace.traceHash,
          );
          final stored = (await store.read(id))!;
          expect(stored.header['total_tax_minor'], 12);
          expect(stored.steps.map((s) => s['seq']), [0, 1]);
          expect(
            stored.steps.map((s) => s['rule_version_id']),
            everyElement(rs.rules.single.id),
          );
          final foreignStore = f.db.forOrganization(data.orgB).taxCalculations;
          expect(await foreignStore.read(id), isNull);
          await expectLater(
            foreignStore.append(stored.header, stored.steps),
            throwsArgumentError,
          );
          await expectLater(
            repo.save(facts: input([line(100)]), result: result),
            throwsArgumentError,
          );
          final badId = ids.next().toString();
          final broken = [
            for (final row in stored.steps)
              {...row, 'id': ids.next().toString(), 'calculation_id': badId},
          ];
          broken.last['rule_version_id'] = 'missing-rule';
          await expectLater(
            store.append({...stored.header, 'id': badId}, broken),
            throwsA(anything),
          );
          expect(await store.read(badId), isNull);
          expect(
            (await repo.read(id))!.result.trace.traceHash,
            result.trace.traceHash,
          );
          final foreignDoc = data.id(99);
          final created = await f.db
              .forOrganization(data.orgB)
              .documents
              .createDraft(
                id: foreignDoc,
                number: 'foreign',
                date: const BusinessDate(2026, 1, 5),
                currency: 'RUB',
                totalMinor: 100,
                totalTaxMinor: 12,
                createdAtEpoch: 0,
              );
          expect(created.valueOrNull, isNotNull);
          await expectLater(
            repo.save(
              facts: facts,
              result: result,
              documentId: foreignDoc.toString(),
            ),
            throwsA(anything),
          );
          // Content changes cannot rewrite a stored result.
          f.clock.now = DateTime.utc(2026, 7);
          await f.taxRule(
            j.id,
            value: 210000000,
            supersedes: [rs.rules.single.id],
          );
          final replayRules = await f.resolver().resolve(
            dates: saved.facts.dates,
            jurisdictionId: j.id,
            context: saved.facts,
            knowledgeAt: saved.result.trace.rulesetKnowledgeAt,
          );
          expect(
            calculate(ruleset: replayRules, facts: saved.facts).trace.traceHash,
            result.trace.traceHash,
          );
        },
      );
    }, tags: [if (pg) 'pg' else 'sqlite']);
  }
}
