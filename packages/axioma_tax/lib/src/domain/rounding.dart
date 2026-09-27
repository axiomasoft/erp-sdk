import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Denomination requested explicitly by rule content.
enum RoundingUnit {
  /// Currency major unit.
  major,

  /// Currency minor unit.
  minor,
}

/// Jurisdiction-neutral rounding mode metadata.
enum TaxRoundingMode {
  /// Ties away from zero.
  halfUp,

  /// Ties to the even neighbor.
  halfEven,
}

/// Granule at which rounding is applied.
enum RoundingScope {
  /// Once per document.
  perDocument,

  /// Once per line.
  perLine,

  /// Cumulatively per payer and period.
  perPayerPeriod,
}

/// Immutable per-rule rounding contract over exact minor-unit arithmetic.
final class Rounding {
  /// Requires every policy component explicitly.
  const Rounding({required this.unit, required this.mode, required this.scope});

  /// Unit of the rounded output.
  final RoundingUnit unit;

  /// Tie-breaking policy.
  final TaxRoundingMode mode;

  /// Aggregation granule.
  final RoundingScope scope;

  /// Rounds exact minor units using only this rule's explicit contract.
  Money apply(
    Decimal raw, {
    required int minorPerMajor,
    required String currencyCode,
  }) {
    if (minorPerMajor <= 0) throw ArgumentError.value(minorPerMajor);
    final factor = unit == RoundingUnit.major ? minorPerMajor : 1;
    final r = raw.toRational();
    final rounded = divRounded(
      r.numerator,
      r.denominator * BigInt.from(factor),
      mode == TaxRoundingMode.halfUp
          ? RoundingMode.halfUp
          : RoundingMode.halfEven,
    );
    return Money(checkedToInt(rounded * BigInt.from(factor)), currencyCode);
  }

  /// Restores the cumulative invariant, including an unsynchronized retro pair.
  Money applyCumulative(
    Decimal raw, {
    required Decimal rawYtdPrev,
    required Money emittedYtdPrev,
    required int minorPerMajor,
    required String currencyCode,
  }) =>
      apply(
        rawYtdPrev + raw,
        minorPerMajor: minorPerMajor,
        currencyCode: currencyCode,
      ) -
      emittedYtdPrev;

  /// Content wire encoding.
  Map<String, Object?> toJson() => {
    'unit': unit.name,
    'mode': mode == TaxRoundingMode.halfUp ? 'half_up' : 'half_even',
    'scope': switch (scope) {
      RoundingScope.perDocument => 'per_document',
      RoundingScope.perLine => 'per_line',
      RoundingScope.perPayerPeriod => 'per_payer_period',
    },
  };
}
