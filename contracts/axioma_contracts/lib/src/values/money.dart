import 'package:meta/meta.dart';

/// Signed minor units and an ISO 4217 alpha-3 currency code.
@immutable
final class Money implements Comparable<Money> {
  /// Input boundaries must normalize the currency code to A–Z.
  const Money(this.amountMinor, this.currencyCode)
    : assert(currencyCode.length == 3, 'ISO 4217 alpha-3');

  /// Zero in the specified currency.
  const Money.zero(this.currencyCode)
    : amountMinor = 0,
      assert(currencyCode.length == 3, 'ISO 4217 alpha-3');

  /// Signed int64 amount in minor units.
  final int amountMinor;

  /// Canonical ISO 4217 currency code.
  final String currencyCode;

  /// Whether the amount is zero.
  bool get isZero => amountMinor == 0;

  /// Whether the amount is negative.
  bool get isNegative => amountMinor < 0;

  /// Adds amounts of the same currency, rejecting int64 overflow.
  Money operator +(Money other) {
    _guardCurrency(other, '+');
    final s = amountMinor + other.amountMinor;
    if ((amountMinor >= 0) == (other.amountMinor >= 0) &&
        (s >= 0) != (amountMinor >= 0)) {
      throw MoneyOverflowError(
        BigInt.from(amountMinor) + BigInt.from(other.amountMinor),
      );
    }
    return Money(s, currencyCode);
  }

  /// Subtracts amounts of the same currency, rejecting int64 overflow.
  Money operator -(Money other) {
    _guardCurrency(other, '-');
    final d = amountMinor - other.amountMinor;
    if ((amountMinor >= 0) != (other.amountMinor >= 0) &&
        (d >= 0) != (amountMinor >= 0)) {
      throw MoneyOverflowError(
        BigInt.from(amountMinor) - BigInt.from(other.amountMinor),
      );
    }
    return Money(d, currencyCode);
  }

  /// Reverses the sign; minInt64 has no int64 inverse.
  Money operator -() {
    if (amountMinor == -0x8000000000000000) {
      throw MoneyOverflowError(-BigInt.from(amountMinor));
    }
    return Money(-amountMinor, currencyCode);
  }

  /// Exact integer multiplication, rejecting int64 overflow.
  Money operator *(int factor) => Money(
    checkedToInt(BigInt.from(amountMinor) * BigInt.from(factor)),
    currencyCode,
  );

  /// Compares amounts within one currency.
  bool operator >(Money other) {
    _guardCurrency(other, '>');
    return amountMinor > other.amountMinor;
  }

  /// Compares amounts within one currency.
  bool operator >=(Money other) {
    _guardCurrency(other, '>=');
    return amountMinor >= other.amountMinor;
  }

  /// Compares amounts within one currency.
  bool operator <(Money other) {
    _guardCurrency(other, '<');
    return amountMinor < other.amountMinor;
  }

  /// Compares amounts within one currency.
  bool operator <=(Money other) {
    _guardCurrency(other, '<=');
    return amountMinor <= other.amountMinor;
  }

  @override
  int compareTo(Money other) {
    _guardCurrency(other, 'compareTo');
    return amountMinor.compareTo(other.amountMinor);
  }

  @override
  bool operator ==(Object other) =>
      other is Money &&
      amountMinor == other.amountMinor &&
      currencyCode == other.currencyCode;

  @override
  int get hashCode => Object.hash(amountMinor, currencyCode);

  @override
  String toString() => 'Money($amountMinor $currencyCode)';

  void _guardCurrency(Money other, String op) {
    if (currencyCode != other.currencyCode) {
      throw CurrencyMismatchError(op, currencyCode, other.currencyCode);
    }
  }
}

/// Programming error: arithmetic or ordering across currencies.
final class CurrencyMismatchError extends Error {
  /// Describes the operation and both currencies.
  CurrencyMismatchError(this.op, this.left, this.right);

  /// Operation that failed.
  final String op;

  /// Left currency code.
  final String left;

  /// Right currency code.
  final String right;

  @override
  String toString() => 'CurrencyMismatchError: Money($left) $op Money($right)';
}

/// Mathematical result outside the signed int64 range.
final class MoneyOverflowError extends Error {
  /// Preserves the exact result for diagnostics.
  MoneyOverflowError(this.value);

  /// Exact value before narrowing.
  final BigInt value;
}

/// Converts an exact integer to int64, rejecting overflow.
int checkedToInt(BigInt v) {
  if (!v.isValidInt) throw MoneyOverflowError(v);
  return v.toInt();
}
