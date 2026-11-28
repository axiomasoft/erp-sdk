import 'package:decimal/decimal.dart';
import 'package:meta/meta.dart';

/// A PoC amount: integer minor units and an explicit currency.
@immutable
final class Money {
  /// Creates an exact amount without any rounding.
  const Money(this.amountMinor, this.currencyCode);

  /// The signed number of minor units.
  final int amountMinor;

  /// The ISO currency code carried with the amount.
  final String currencyCode;

  /// Returns an exact decimal value in minor units.
  Decimal toDecimal() => Decimal.fromInt(amountMinor);

  /// Adds amounts of the same currency.
  Money operator +(Money other) {
    _sameCurrency(other);
    return Money(
      _checkedMinor(BigInt.from(amountMinor) + BigInt.from(other.amountMinor)),
      currencyCode,
    );
  }

  /// Subtracts amounts of the same currency.
  Money operator -(Money other) {
    _sameCurrency(other);
    return Money(
      _checkedMinor(BigInt.from(amountMinor) - BigInt.from(other.amountMinor)),
      currencyCode,
    );
  }

  /// Distributes every minor unit; equal remainders go to the earlier index.
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty || weights.any((weight) => weight < 0)) {
      throw ArgumentError.value(
        weights,
        'weights',
        'must be nonempty and >= 0',
      );
    }
    final totalWeight = weights.fold<BigInt>(
      BigInt.zero,
      (sum, weight) => sum + BigInt.from(weight),
    );
    if (totalWeight == BigInt.zero) {
      throw ArgumentError.value(weights, 'weights', 'sum must be positive');
    }

    final magnitude = BigInt.from(amountMinor).abs();
    final shares = <BigInt>[];
    final remainders = <BigInt>[];
    for (final weight in weights) {
      final numerator = magnitude * BigInt.from(weight);
      shares.add(numerator ~/ totalWeight);
      remainders.add(numerator.remainder(totalWeight));
    }
    final assigned = shares.fold<BigInt>(BigInt.zero, (sum, x) => sum + x);
    final extra = (magnitude - assigned).toInt();
    final order = List<int>.generate(weights.length, (index) => index)
      ..sort((a, b) {
        final byRemainder = remainders[b].compareTo(remainders[a]);
        return byRemainder != 0 ? byRemainder : a.compareTo(b);
      });
    for (var i = 0; i < extra; i++) {
      shares[order[i]] += BigInt.one;
    }
    final sign = amountMinor < 0 ? -1 : 1;
    return [
      for (final share in shares)
        Money(_checkedMinor(share * BigInt.from(sign)), currencyCode),
    ];
  }

  void _sameCurrency(Money other) {
    if (currencyCode != other.currencyCode) {
      throw ArgumentError(
        'Currency mismatch: $currencyCode != ${other.currencyCode}',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Money &&
      amountMinor == other.amountMinor &&
      currencyCode == other.currencyCode;

  @override
  int get hashCode => Object.hash(amountMinor, currencyCode);

  @override
  String toString() => '$amountMinor $currencyCode (minor)';
}

int _checkedMinor(BigInt minor) {
  final max = BigInt.parse('9223372036854775807');
  if (minor > max || minor < -max - BigInt.one) {
    throw RangeError('minor units exceed signed 64-bit storage');
  }
  return minor.toInt();
}

/// The currency unit at which a rule rounds.
enum RoundingUnit {
  /// Whole major units, using the supplied currency factor.
  major,

  /// Whole minor units.
  minor,
}

/// How an exact half-unit is resolved.
enum RoundingMode {
  /// A tie goes away from zero.
  halfUp,

  /// A tie goes to the even integer.
  halfEven,
}

/// The boundary at which the rule rounds.
enum RoundingScope {
  /// Sum exact lines before rounding.
  perDocument,

  /// Round each exact line before summing.
  perLine,

  /// Round the running period total and emit the difference.
  perPayerPeriod,
}

/// A rule's rounding policy; `raw` values are exact minor-unit decimals.
final class Rounding {
  /// Keeps the rule's unit, tie mode and aggregation scope together.
  const Rounding({required this.unit, required this.mode, required this.scope});

  /// The unit of one rounding quantum.
  final RoundingUnit unit;

  /// The tie-breaking rule.
  final RoundingMode mode;

  /// The aggregation boundary.
  final RoundingScope scope;

  /// Rounds once, using the currency factor supplied by the caller's facts.
  Money apply(
    Decimal raw, {
    required int minorPerMajor,
    required String currencyCode,
  }) {
    if (minorPerMajor <= 0) {
      throw ArgumentError.value(minorPerMajor, 'minorPerMajor');
    }
    final quantum = unit == RoundingUnit.major ? minorPerMajor : 1;
    final ratio = raw.toRational();
    final units = _divideRounded(
      ratio.numerator,
      ratio.denominator * BigInt.from(quantum),
    );
    return Money(
      _checkedMinor(units * BigInt.from(quantum)),
      currencyCode,
    );
  }

  /// Rounds at the declared line or document boundary.
  Money applyLines(
    List<Decimal> rawLines, {
    required int minorPerMajor,
    required String currencyCode,
  }) {
    if (scope == RoundingScope.perPayerPeriod) {
      throw StateError('perPayerPeriod needs cumulative state');
    }
    if (scope == RoundingScope.perDocument) {
      final total = rawLines.fold(Decimal.zero, (sum, raw) => sum + raw);
      return apply(
        total,
        minorPerMajor: minorPerMajor,
        currencyCode: currencyCode,
      );
    }
    return rawLines.fold(
      Money(0, currencyCode),
      (sum, raw) =>
          sum +
          apply(
            raw,
            minorPerMajor: minorPerMajor,
            currencyCode: currencyCode,
          ),
    );
  }

  /// Emits the rounded period-total difference after a retro insert too.
  Money applyCumulative(
    Decimal raw, {
    required Decimal rawYtdPrev,
    required Money emittedYtdPrev,
    required int minorPerMajor,
    required String currencyCode,
  }) {
    if (scope != RoundingScope.perPayerPeriod) {
      throw StateError('cumulative rounding requires perPayerPeriod');
    }
    return apply(
          rawYtdPrev + raw,
          minorPerMajor: minorPerMajor,
          currencyCode: currencyCode,
        ) -
        emittedYtdPrev;
  }

  BigInt _divideRounded(BigInt numerator, BigInt denominator) {
    final magnitude = numerator.abs();
    final quotient = magnitude ~/ denominator;
    final remainder = magnitude.remainder(denominator);
    final twice = remainder * BigInt.two;
    final increment =
        twice > denominator ||
        (twice == denominator &&
            (mode == RoundingMode.halfUp || quotient.isOdd));
    final rounded = quotient + (increment ? BigInt.one : BigInt.zero);
    return numerator.isNegative ? -rounded : rounded;
  }
}
