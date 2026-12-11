import 'dart:convert';
import 'dart:io';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/bindings.g.dart';
import 'package:axioma_fiscal/src/adapters/ru_ffd/drivers/atol/money_ffi.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart' show insertSeed;
import '../../../axioma_tax/test/support/domain.dart' show TestIds;
import '../../../axioma_tax/test/support/storage.dart' as tax;

// Illustrative content only: these fixtures are neither installed RU law nor
// expert approval. Both SQL dialects must produce the same frozen wire payload.
void main() {
  for (final pg in [false, true]) {
    for (final scenario in [
      'G1',
      'G2-old',
      'G2-new',
      'G3',
      'G4',
      'G5-advance',
      'G5-offset',
      'G6',
      'G7',
      'G8',
      'G9-exempt',
      'G9-zero',
      'G10',
    ]) {
      test(
        '$scenario resolver → persisted trace → ATOL ${pg ? 'PG' : 'SQLite'}',
        () async {
          final f = await tax.TaxFixture.open(postgres: pg);
          addTearDown(f.close);
          final jurisdiction = (await f.jurisdiction('xx')).id;
          for (final seed in [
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
            SchemaSeed('core_organization', {
              'id': data.orgA.value.toString(),
              'created_at': 0,
              'name': 'Dev fixture',
              'country_jurisdiction_id': jurisdiction,
              'functional_currency': 'RUB',
              'self_party_id': null,
              'settings': '{}',
              'period_locked_until': null,
              'deleted_at': null,
            }),
          ]) {
            await insertSeed(f.storage, seed);
          }
          final exempt = scenario == 'G9-exempt';
          final rate = switch (scenario) {
            'G2-old' => 200000000,
            'G2-new' => 220000000,
            'G3' => 50000000,
            'G9-exempt' || 'G9-zero' => 0,
            _ => 100000000,
          };
          if (scenario.startsWith('G2')) {
            await f.taxRule(
              jurisdiction,
              key: 'old',
              value: 200000000,
              to: '2026-01-01',
            );
            await f.taxRule(
              jurisdiction,
              key: 'new',
              value: 220000000,
              from: '2026-01-01',
            );
          } else if (exempt) {
            await f.insert('tax_rule', {
              'rule_key': 'exempt',
              'tax_code': 'test',
              'regime_code': null,
              'rule_kind': 'exemption',
              'jurisdiction_id': jurisdiction,
              'applicability': '{}',
              'date_basis': 'accrual',
              'value_nano': 0,
              'schedule_id': null,
              'formula': null,
              'rounding':
                  '{"unit":"minor","mode":"half_even","scope":"per_document"}',
              'priority': 0,
              'legal_source_id': 'law',
              'freeze_until': null,
              'content_package_id': null,
            });
          } else {
            await f.taxRule(jurisdiction, value: rate);
          }
          final gross = 100 + rate ~/ 10000000;
          final split = scenario == 'G4';
          final kind = switch (scenario) {
            'G6' => ReceiptKind.incomeReturn,
            'G7' => ReceiptKind.correction,
            _ => ReceiptKind.income,
          };
          final receipt = NormalizedReceipt(
            orgId: data.orgA.value.toString(),
            kind: kind,
            businessDate: scenario == 'G2-old'
                ? const BusinessDate(2025, 12, 31)
                : const BusinessDate(2026, 1, 1),
            items: [
              for (var index = 0; index < (split ? 2 : 1); index++)
                ChargeItem(
                  title: 'Dev seed $scenario',
                  unitPrice: Money(
                    scenario == 'G10' ? gross * 2 : gross,
                    'RUB',
                  ),
                  qty: Quantity(
                    scenario == 'G10' ? 500000000 : 1000000000,
                    scenario == 'G10' ? 'kg' : 'piece',
                  ),
                  markingCode: scenario == 'G8'
                      ? 'fixture-mark\u001dserial'
                      : null,
                  caseFields: {
                    'payment.method': scenario == 'G5-advance' ? 2 : 4,
                  },
                ),
            ],
            payments: split
                ? [
                    const PayItem(PayKind.cash, Money(1, 'RUB')),
                    PayItem(PayKind.electronic, Money(gross * 2 - 1, 'RUB')),
                  ]
                : [
                    PayItem(
                      scenario == 'G5-offset'
                          ? PayKind.prepaid
                          : PayKind.electronic,
                      Money(gross, 'RUB'),
                    ),
                  ],
            correction: scenario == 'G7'
                ? {
                    'type': 'self',
                    'baseName': 'Dev correction',
                    'baseNumber': 'fixture-1',
                    'baseDate': '2026-01-01',
                  }
                : const {},
          );
          final calculations = TaxCalculationRepository(
            storage: f.db.forOrganization(data.orgA).taxCalculations,
            clock: f.clock,
            ids: TestIds()..counter = 10000,
          );
          final preparer = RuFfdPreparer(
            resolver: f.resolver(),
            calculations: calculations,
            taxCode: 'test',
            mapping: RuFfdMapping(
              version: 'dev-seed/10.10.9.0',
              regimes: {
                'OSN': libfptr_taxation_type.LIBFPTR_TT_OSN.value,
                'USN': libfptr_taxation_type.LIBFPTR_TT_USN_INCOME.value,
              },
              measures: {
                'piece': libfptr_item_units.LIBFPTR_IU_PIECE.value,
                'kg': libfptr_item_units.LIBFPTR_IU_KILOGRAM.value,
              },
              rateCodes: {
                0: libfptr_tax_type.LIBFPTR_TAX_VAT0.value,
                50000000: libfptr_tax_type.LIBFPTR_TAX_VAT5.value,
                100000000: libfptr_tax_type.LIBFPTR_TAX_VAT10.value,
                200000000: libfptr_tax_type.LIBFPTR_TAX_VAT20.value,
                220000000: libfptr_tax_type.LIBFPTR_TAX_VAT22.value,
              },
              noTaxCode: libfptr_tax_type.LIBFPTR_TAX_NO.value,
              defaultSubject: 1,
              defaultMethod: 4,
              subjects: [1],
              methods: [2, 4],
            ),
            collectFacts: (receipt, item, index) async => TaxFacts(
              orgId: receipt.orgId,
              dates: FactDates(docDate: receipt.businessDate),
              payerKind: 'person',
              jurisdictionId: jurisdiction,
              regimeCode: (split && index == 1) || scenario == 'G3'
                  ? 'USN'
                  : 'OSN',
              minorPerMajor: 100,
              lines: [
                LineFacts(lineId: '$index', amount: const Money(100, 'RUB')),
              ],
            ),
          );
          final parts = await preparer.prepare(receipt);
          expect(parts.length, split ? 2 : 1);
          final frozen = <Object?>[];
          for (final (index, part) in parts.indexed) {
            final driverReceipt = DriverReceipt(
              FiscalReceiptIdentity(
                operationKey: '$scenario/$index',
                hash: sha256Hex(CanonicalJson.canonicalBytes(part.toJson())),
                kind: kind,
                totalMinor: part.totalMinor,
                currency: 'RUB',
              ),
              part,
            );
            final wire = atolReceiptJson(
              driverReceipt,
              operatorName: 'Dev operator',
              electronically: true,
            );
            expect(atolResponseMinor(wire['total']), gross);
            final item = (wire['items']! as List).single as Map;
            expect(
              atolResponseMinor((item['tax']! as Map)['sum']),
              gross - 100,
            );
            if (exempt) {
              expect(
                (item['tax']! as Map)['type'],
                libfptr_tax_type.LIBFPTR_TAX_NO.value.toString(),
              );
            }
            if (scenario == 'G9-zero') {
              expect(
                (item['tax']! as Map)['type'],
                libfptr_tax_type.LIBFPTR_TAX_VAT0.value.toString(),
              );
            }
            expect(item['quantity'], scenario == 'G10' ? 0.5 : 1);
            final saved = (await calculations.read(
              part.calculationIds.single,
            ))!;
            expect(saved.result.trace.steps, isNotEmpty);
            expect(saved.facts.dates.docDate, receipt.businessDate);
            frozen.add({
              'part': part.toJson(),
              'wireJson': jsonEncode(wire),
              'traceHash': saved.result.trace.traceHash,
              'markingRequest': scenario == 'G8'
                  ? jsonEncode(atolMarkingJson(driverReceipt))
                  : null,
            });
          }
          final actual = CanonicalJson.canonicalize({
            'input': receipt.toJson(),
            'parts': frozen,
          });
          final golden = File('test/golden/fixtures/$scenario.json');
          if (!pg && Platform.environment['UPDATE_FISCAL_GOLDENS'] == '1') {
            await golden.parent.create(recursive: true);
            await golden.writeAsString('$actual\n');
          }
          expect(actual, (await golden.readAsString()).trim());
        },
      );
    }
  }
}
