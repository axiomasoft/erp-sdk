/// Denomination requested by content; actual conversion is P6.3.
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

/// Immutable per-rule content contract; no rounding arithmetic in P6.1.
final class Rounding {
  /// Requires every policy component explicitly.
  const Rounding({required this.unit, required this.mode, required this.scope});

  /// Unit of the rounded output.
  final RoundingUnit unit;

  /// Tie-breaking policy.
  final TaxRoundingMode mode;

  /// Aggregation granule.
  final RoundingScope scope;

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
