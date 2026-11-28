@Tags(['sqlite'])
library;

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../axioma_data/test/tax_content/support.dart' show insertSeed;
import 'support/fixture.dart';

void main() {
  test(
    'FX uses exact-date source and exponents, refuses missing policy/reference',
    () async {
      final fixture = await FinanceFixture.open(postgres: false);
      addTearDown(fixture.close);
      const date = BusinessDate(2026, 1, 5);
      const policy = FxPolicy(
        rateType: 'reference',
        source: 'test',
        rounding: RoundingMode.halfEven,
      );
      Future<FxConversion> convert(
        Money amount,
        String to, {
        FxPolicy? selected = policy,
        BusinessDate at = date,
      }) => fixture.storage.transaction(
        () => FxConverter(fixture.storage, selected).convert(amount, to, at),
      );
      expect(
        (await convert(
          const Money(100, 'RUB'),
          'RUB',
          selected: null,
        )).baseAmountMinor,
        100,
      );
      await expectLater(
        convert(const Money(0, 'RUB'), 'RUB'),
        throwsArgumentError,
      );
      await expectLater(
        convert(const Money(100, 'JPY'), 'RUB', selected: null),
        throwsArgumentError,
      );
      await expectLater(
        convert(const Money(100, 'JPY'), 'RUB'),
        throwsArgumentError,
      );
      await insertSeed(
        fixture.raw,
        SchemaSeed('ref_currency', {
          'id': fixture.ids.next().toString(),
          'created_at': 0,
          'code': 'JPY',
          'numeric_code': '392',
          'minor_exponent': 0,
          'rounding_mode_amount': 'halfEven',
          'rounding_mode_price': 'halfEven',
          'override_source': null,
        }),
      );
      final rateId = fixture.ids.next().toString();
      await insertSeed(
        fixture.raw,
        SchemaSeed('ref_exchange_rate', {
          'id': rateId,
          'created_at': 0,
          'currency_from': 'JPY',
          'currency_to': 'RUB',
          'rate_type': 'reference',
          'rate_date': DateTime.utc(2026, 1, 5).millisecondsSinceEpoch,
          'source': 'test',
          'rate_nano': 500000000,
          'method': 'direct',
        }),
      );
      final result = await convert(const Money(3, 'JPY'), 'RUB');
      expect(result.baseAmountMinor, 150);
      expect(result.rateId, rateId);
      await expectLater(
        convert(
          const Money(3, 'JPY'),
          'RUB',
          at: const BusinessDate(2026, 1, 6),
        ),
        throwsArgumentError,
      );
      await expectLater(
        convert(
          const Money(3, 'JPY'),
          'RUB',
          selected: const FxPolicy(
            rateType: '',
            source: 'test',
            rounding: RoundingMode.halfEven,
          ),
        ),
        throwsArgumentError,
      );
      expect(
        (await const FxRevaluation().revalue()).failureOrNull?.code,
        'unsupported.fx_revaluation',
      );
    },
  );
}
