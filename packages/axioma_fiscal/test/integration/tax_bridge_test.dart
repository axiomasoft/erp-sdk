import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart' show insertSeed;
import '../../../axioma_tax/test/support/domain.dart' show TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;

void main() {
  for (final pg in [false, true]) {
    group('FFD actual tax owner ${pg ? 'PG' : 'SQLite'}', () {
      late tax.TaxFixture f;
      late String jurisdiction;
      late TaxCalculationRepository calculations;
      setUp(() async {
        f = await tax.TaxFixture.open(postgres: pg);
        jurisdiction = (await f.jurisdiction('xx')).id;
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
        await insertSeed(
          f.storage,
          SchemaSeed('core_organization', {
            'id': data.orgA.value.toString(),
            'created_at': 0,
            'name': 'Org',
            'country_jurisdiction_id': jurisdiction,
            'functional_currency': 'RUB',
            'self_party_id': null,
            'settings': '{}',
            'period_locked_until': null,
            'deleted_at': null,
          }),
        );
        calculations = TaxCalculationRepository(
          storage: f.db.forOrganization(data.orgA).taxCalculations,
          clock: f.clock,
          ids: TestIds()..counter = 10000,
        );
      });
      tearDown(() => f.close());
      NormalizedReceipt receipt({
        List<int> amounts = const [110],
        List<int>? tenders,
      }) {
        final total = amounts.fold<int>(0, (a, b) => a + b);
        return NormalizedReceipt(
          orgId: data.orgA.value.toString(),
          kind: ReceiptKind.income,
          businessDate: const BusinessDate(2026, 1, 5),
          items: [
            for (final amount in amounts)
              ChargeItem(
                title: 'dev-seed',
                unitPrice: Money(amount, 'RUB'),
                qty: const Quantity(1000000000, 'piece'),
              ),
          ],
          payments: [
            for (final amount in tenders ?? [total])
              PayItem(PayKind.cash, Money(amount, 'RUB')),
          ],
        );
      }

      RuFfdPreparer preparer({bool split = false, int netMinor = 100}) =>
          RuFfdPreparer(
            resolver: f.resolver(),
            calculations: calculations,
            taxCode: 'test',
            mapping: RuFfdMapping(
              version: 'illustrative-test/1',
              regimes: {'A': 1, 'B': 2},
              measures: {'piece': 0},
              rateCodes: {100000000: 1, 0: 2},
              noTaxCode: 3,
              defaultSubject: 1,
              defaultMethod: 1,
              subjects: [1],
              methods: [1],
            ),
            collectFacts: (receipt, item, index) async => TaxFacts(
              orgId: receipt.orgId,
              dates: FactDates(docDate: receipt.businessDate),
              payerKind: 'person',
              jurisdictionId: jurisdiction,
              regimeCode: split && index.isOdd ? 'B' : 'A',
              minorPerMajor: 100,
              lines: [
                LineFacts(lineId: '$index', amount: Money(netMinor, 'RUB')),
              ],
            ),
          );

      test(
        'resolved content rate and persisted trace are pinned, zero is not '
        'no-tax',
        () async {
          final rule = await f.taxRule(jurisdiction, value: 100000000);
          final parts = await preparer().prepare(receipt());
          expect(parts.single.totalMinor, 110);
          final line = (parts.single.payload['items']! as List).single as Map;
          expect(line['rateNano'], 100000000);
          expect(line['taxAmountMinor'], 10);
          expect(line['taxCode'], 1);
          final saved = (await calculations.read(
            parts.single.calculationIds.single,
          ))!;
          expect(
            saved.result.trace.steps.any((s) => s.ruleVersionId == rule.id),
            true,
          );
          expect(saved.facts.minorPerMajor, 100);
          f.clock.now = DateTime.utc(2026, 7);
          await f.taxRule(jurisdiction, value: 0, supersedes: [rule.id]);
          final zero = (await preparer().prepare(receipt())).single;
          final zeroLine = (zero.payload['items']! as List).single as Map;
          expect(zeroLine['rateNano'], 0);
          expect(zeroLine['taxCode'], 2);
          expect(
            (await calculations.read(
              parts.single.calculationIds.single,
            ))!.result.trace.traceHash,
            saved.result.trace.traceHash,
          );
        },
      );

      test(
        'missing content refuses no-tax fallback; split tenders remain '
        'balanced at one minor',
        () async {
          await expectLater(preparer().prepare(receipt()), throwsStateError);
          await f.taxRule(jurisdiction, value: 0);
          final parts = await preparer(
            split: true,
            netMinor: 1,
          ).prepare(receipt(amounts: [1, 1], tenders: [1, 1]));
          expect(parts.map((p) => p.regimeCode), ['A', 'B']);
          final rows = [for (final p in parts) p.payload['payments']! as List];
          for (final (i, p) in parts.indexed) {
            expect(
              rows[i].fold<int>(
                0,
                (sum, r) => sum + ((r as Map)['amountMinor']! as int),
              ),
              p.totalMinor,
            );
            expect(
              rows[i].every((r) => ((r as Map)['amountMinor']! as int) >= 0),
              true,
            );
          }
          for (var i = 0; i < 2; i++) {
            expect(
              rows.fold<int>(
                0,
                (sum, row) => sum + ((row[i] as Map)['amountMinor']! as int),
              ),
              1,
            );
          }
        },
      );
    });
  }
}
