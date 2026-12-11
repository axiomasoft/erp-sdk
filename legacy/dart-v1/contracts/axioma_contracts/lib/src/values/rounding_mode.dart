/// Mechanical rounding; callers must explicitly choose the domain policy.
enum RoundingMode {
  /// Nearest, with ties away from zero.
  halfUp,

  /// Nearest, with ties to the even integer.
  halfEven,

  /// Toward zero.
  down,

  /// Away from zero.
  up,

  /// Toward negative infinity.
  floor,

  /// Toward positive infinity.
  ceiling;

  /// Alias for [halfUp] (nearest integer, ties away from zero).
  static const RoundingMode halfAwayFromZero = halfUp;
}
