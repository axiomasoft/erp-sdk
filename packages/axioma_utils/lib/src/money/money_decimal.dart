// money_decimal.dart
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:decimal/decimal.dart';

/// Exact Decimal multiplication with explicit rounding.
extension MoneyDecimal on Money {
  /// amountMinor × factor с явным округлением. Промежуточно — BigInt (без
  /// потери точности).
  Money multiplyDecimal(Decimal factor, RoundingMode mode) {
    final r = factor.toRational(); // Exact rational from Decimal.
    final numerator = BigInt.from(amountMinor) * r.numerator;
    return Money(
      checkedToInt(divRounded(numerator, r.denominator, mode)),
      currencyCode,
    );
  }
}

/// Округлённое целочисленное деление numerator/denominator (denominator > 0).
/// Единственная точка округления в utils — переиспользуется multiplyDecimal
/// и applyRateNano.
BigInt divRounded(BigInt numerator, BigInt denominator, RoundingMode mode) {
  if (denominator <= BigInt.zero) {
    throw ArgumentError.value(denominator, 'denominator', 'Must be positive');
  }
  final q = numerator ~/ denominator; // Dart: трункация К НУЛЮ
  final r = numerator.remainder(denominator); // знак = знак numerator
  if (r == BigInt.zero) return q;
  final neg = numerator.isNegative;
  final twiceAbsR = r.abs() << 1;
  switch (mode) {
    case RoundingMode.down:
      return q;
    case RoundingMode.up:
      return neg ? q - BigInt.one : q + BigInt.one;
    case RoundingMode.floor:
      return neg ? q - BigInt.one : q;
    case RoundingMode.ceiling:
      return neg ? q : q + BigInt.one;
    case RoundingMode.halfUp: // .5 — от нуля
      return twiceAbsR >= denominator
          ? (neg ? q - BigInt.one : q + BigInt.one)
          : q;
    case RoundingMode.halfEven: // банковское
      final cmp = twiceAbsR.compareTo(denominator);
      if (cmp > 0 || (cmp == 0 && q.isOdd)) {
        return neg ? q - BigInt.one : q + BigInt.one;
      }
      return q;
  }
}
