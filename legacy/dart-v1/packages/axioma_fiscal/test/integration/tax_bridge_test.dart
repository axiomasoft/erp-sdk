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

      test(
        'FFD 1.2 tag 1199 codes 7..12 map all 6 rates and reject unmapped '
        'rates fail-closed',
        () async {
          final ffd12Mapping = RuFfdMapping.withFfd12Tag1199(
            version: 'ru-ffd-1.2-425fz/2026',
            regimes: {'A': 1},
            measures: {'piece': 0},
            baseRateCodes: {100000000: 2, 0: 5},
            noTaxCode: 6,
            defaultSubject: 1,
            defaultMethod: 4,
            subjects: [1],
            methods: [4],
          );

          final cases =
              <
                ({
                  int nanoRate,
                  String? calculatedKey,
                  int expectedTag1199,
                  int grossMinor,
                })
              >[
                (
                  nanoRate: 50000000,
                  calculatedKey: null,
                  expectedTag1199: RuFfd12Tag1199.code5Pct,
                  grossMinor: 1050,
                ),
                (
                  nanoRate: 70000000,
                  calculatedKey: null,
                  expectedTag1199: RuFfd12Tag1199.code7Pct,
                  grossMinor: 1070,
                ),
                (
                  nanoRate: 47619048,
                  calculatedKey: '5/105',
                  expectedTag1199: RuFfd12Tag1199.code5Over105,
                  grossMinor: 1050,
                ),
                (
                  nanoRate: 65420561,
                  calculatedKey: '7/107',
                  expectedTag1199: RuFfd12Tag1199.code7Over107,
                  grossMinor: 1070,
                ),
                (
                  nanoRate: 220000000,
                  calculatedKey: null,
                  expectedTag1199: RuFfd12Tag1199.code22Pct,
                  grossMinor: 1220,
                ),
                (
                  nanoRate: 180327869,
                  calculatedKey: '22/122',
                  expectedTag1199: RuFfd12Tag1199.code22Over122,
                  grossMinor: 1220,
                ),
              ];

          String? prevRuleId;
          var tick = 1;
          for (final c in cases) {
            f.clock.now = DateTime.utc(2026, 2, tick++);
            final inserted = await f.taxRule(
              jurisdiction,
              value: c.nanoRate,
              supersedes: prevRuleId == null ? const [] : [prevRuleId],
            );
            prevRuleId = inserted.id;

            final p = RuFfdPreparer(
              resolver: f.resolver(),
              calculations: calculations,
              taxCode: 'test',
              mapping: ffd12Mapping,
              collectFacts: (receipt, item, index) async => TaxFacts(
                orgId: receipt.orgId,
                dates: FactDates(docDate: receipt.businessDate),
                payerKind: 'person',
                jurisdictionId: jurisdiction,
                regimeCode: 'A',
                minorPerMajor: 100,
                lines: [
                  LineFacts(
                    lineId: '$index',
                    amount: const Money(1000, 'RUB'),
                  ),
                ],
              ),
            );

            final r = NormalizedReceipt(
              orgId: data.orgA.value.toString(),
              kind: ReceiptKind.income,
              businessDate: const BusinessDate(2026, 2, 15),
              items: [
                ChargeItem(
                  title: 'item-${c.expectedTag1199}',
                  unitPrice: Money(c.grossMinor, 'RUB'),
                  qty: const Quantity(1000000000, 'piece'),
                  caseFields: {
                    if (c.calculatedKey != null)
                      'tax.calculated_rate': c.calculatedKey,
                  },
                ),
              ],
              payments: [
                PayItem(PayKind.electronic, Money(c.grossMinor, 'RUB')),
              ],
            );

            final parts = await p.prepare(r);
            final line = (parts.single.payload['items']! as List).single as Map;
            expect(line['taxCode'], c.expectedTag1199);
          }

          // Negative case: unmapped rate (e.g. 13%) fails closed without
          // fallback.
          f.clock.now = DateTime.utc(2026, 2, tick++);
          final rule13 = await f.taxRule(
            jurisdiction,
            value: 130000000,
            supersedes: [prevRuleId!],
          );
          final badPrep = RuFfdPreparer(
            resolver: f.resolver(),
            calculations: calculations,
            taxCode: 'test',
            mapping: ffd12Mapping,
            collectFacts: (receipt, item, index) async => TaxFacts(
              orgId: receipt.orgId,
              dates: FactDates(docDate: receipt.businessDate),
              payerKind: 'person',
              jurisdictionId: jurisdiction,
              regimeCode: 'A',
              minorPerMajor: 100,
              lines: [
                LineFacts(lineId: '$index', amount: const Money(1000, 'RUB')),
              ],
            ),
          );
          await expectLater(
            badPrep.prepare(receipt(amounts: [1130])),
            throwsStateError,
          );

          // Major #11 regression: item caseField `tax.calculated_rate` must
          // never override the authoritative tax rate proven by `calculate()`.
          // 5% proven rate paired with `22/122` must fail closed.
          f.clock.now = DateTime.utc(2026, 2, tick++);
          final rule5Pct = await f.taxRule(
            jurisdiction,
            value: 50000000,
            supersedes: [rule13.id],
          );
          final mismatchPrep = RuFfdPreparer(
            resolver: f.resolver(),
            calculations: calculations,
            taxCode: 'test',
            mapping: ffd12Mapping,
            collectFacts: (receipt, item, index) async => TaxFacts(
              orgId: receipt.orgId,
              dates: FactDates(docDate: receipt.businessDate),
              payerKind: 'person',
              jurisdictionId: jurisdiction,
              regimeCode: 'A',
              minorPerMajor: 100,
              lines: [
                LineFacts(lineId: '$index', amount: const Money(1000, 'RUB')),
              ],
            ),
          );
          final mismatchedReceipt = NormalizedReceipt(
            orgId: data.orgA.value.toString(),
            kind: ReceiptKind.income,
            businessDate: const BusinessDate(2026, 2, 15),
            items: [
              ChargeItem(
                title: 'spoofed-22-122',
                unitPrice: const Money(1050, 'RUB'),
                qty: const Quantity(1000000000, 'piece'),
                caseFields: const {'tax.calculated_rate': '22/122'},
              ),
            ],
            payments: [
              const PayItem(PayKind.electronic, Money(1050, 'RUB')),
            ],
          );
          await expectLater(
            mismatchPrep.prepare(mismatchedReceipt),
            throwsStateError,
          );

          // Exempt item paired with `tax.calculated_rate: '5/105'` must also
          // fail closed.
          f.clock.now = DateTime.utc(2026, 2, tick++);
          await f.insert('tax_rule', {
            'rule_key': 'rate',
            'tax_code': 'test',
            'regime_code': null,
            'rule_kind': 'exemption',
            'jurisdiction_id': jurisdiction,
            'applicability': '{}',
            'date_basis': 'accrual',
            'value_nano': null,
            'schedule_id': null,
            'formula': null,
            'rounding':
                '{"unit":"minor","mode":"half_even","scope":"per_document"}',
            'priority': 0,
            'legal_source_id': 'law',
            'freeze_until': null,
            'content_package_id': null,
            'valid_from': '2025-01-01',
            'valid_to': null,
          }, supersedes: [rule5Pct.id]);
          final exemptSpoof = NormalizedReceipt(
            orgId: data.orgA.value.toString(),
            kind: ReceiptKind.income,
            businessDate: const BusinessDate(2026, 2, 15),
            items: [
              ChargeItem(
                title: 'spoofed-exempt',
                unitPrice: const Money(1000, 'RUB'),
                qty: const Quantity(1000000000, 'piece'),
                caseFields: const {'tax.calculated_rate': '5/105'},
              ),
            ],
            payments: [
              const PayItem(PayKind.electronic, Money(1000, 'RUB')),
            ],
          );
          await expectLater(
            mismatchPrep.prepare(exemptSpoof),
            throwsStateError,
          );
        },
      );
    });
  }
}
