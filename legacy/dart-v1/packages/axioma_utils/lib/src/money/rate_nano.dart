import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/src/money/money_decimal.dart';
import 'package:decimal/decimal.dart';

// rate_nano.dart
/// Common scale for persisted integer rates.
const int nanoScale = 1000000000; // 10^9 — масштаб всех *_nano ставок (I7)

/// amountMinor × (rateNano / 10^9) → minor, explicit rounding. BigInt
/// промежуточно.
int applyRateNano(int amountMinor, int rateNano, RoundingMode mode) =>
    checkedToInt(
      divRounded(
        BigInt.from(amountMinor) * BigInt.from(rateNano),
        BigInt.from(nanoScale),
        mode,
      ),
    );

/// Decimal-ставка → int nano. НЕ округляет: потеря точности = ArgumentError
/// (округлять ставку — ответственность источника/контент-пакета, не моста).
int rateNanoFromDecimal(Decimal rate) {
  final r = (rate * Decimal.fromInt(nanoScale)).toRational();
  if (r.denominator != BigInt.one) {
    throw ArgumentError.value(
      rate,
      'rate',
      'точнее 10^-9 — потеря точности запрещена',
    );
  }
  return checkedToInt(r.numerator);
}

/// Reconstructs an exact Decimal rate from signed billionths.
Decimal rateFromNano(int rateNano) =>
    (Decimal.fromInt(rateNano) / Decimal.fromInt(nanoScale))
        .toDecimal(); // точная (степень 10)
