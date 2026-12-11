/// Closed, non-Turing-complete formula instruction set.
sealed class FormulaStep {
  /// Base constructor.
  const FormulaStep();

  /// Canonical content encoding.
  Map<String, Object?> toJson();
}

/// Linear sequence; no loops, scripts or implicit IO.
typedef Formula = List<FormulaStep>;

/// Typed percent_of_base instruction.
final class PercentOfBase extends FormulaStep {
  /// Creates a content instruction.
  const PercentOfBase({required this.rateNano});

  /// Explicit content operand.
  final int rateNano;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'percent_of_base',
    'rate_nano': rateNano,
  };
}

/// Typed fixed_per_unit instruction.
final class FixedPerUnit extends FormulaStep {
  /// Creates a content instruction.
  const FixedPerUnit({required this.amountMinor, required this.unitRef});

  /// Explicit content operand.
  final int amountMinor;

  /// Unit fact supplying the quantity.
  final String unitRef;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'fixed_per_unit',
    'amount_minor': amountMinor,
    'unit_ref': unitRef,
  };
}

/// Typed bracket_apply instruction.
final class BracketApply extends FormulaStep {
  /// Creates a content instruction.
  const BracketApply({required this.scheduleId});

  /// Explicit content operand.
  final String scheduleId;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'bracket_apply',
    'schedule_id': scheduleId,
  };
}

/// Typed subtract_deduction instruction.
final class SubtractDeduction extends FormulaStep {
  /// Creates a content instruction.
  const SubtractDeduction({required this.deductionRef});

  /// Explicit content operand.
  final String deductionRef;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'subtract_deduction',
    'deduction_ref': deductionRef,
  };
}

/// Typed min_cap instruction.
final class MinCap extends FormulaStep {
  /// Creates a content instruction.
  const MinCap({required this.paramRef});

  /// Explicit content operand.
  final String paramRef;
  @override
  Map<String, Object?> toJson() => {'kind': 'min_cap', 'param_ref': paramRef};
}

/// Typed max_cap instruction.
final class MaxCap extends FormulaStep {
  /// Creates a content instruction.
  const MaxCap({required this.paramRef});

  /// Explicit content operand.
  final String paramRef;
  @override
  Map<String, Object?> toJson() => {'kind': 'max_cap', 'param_ref': paramRef};
}

/// Typed multiply_param instruction.
final class MultiplyParam extends FormulaStep {
  /// Creates a content instruction.
  const MultiplyParam({required this.paramRef});

  /// Explicit content operand.
  final String paramRef;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'multiply_param',
    'param_ref': paramRef,
  };
}

/// Typed compound_on_previous instruction.
final class CompoundOnPrevious extends FormulaStep {
  /// Creates a content instruction.
  const CompoundOnPrevious({required this.rateNano});

  /// Explicit content operand.
  final int rateNano;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'compound_on_previous',
    'rate_nano': rateNano,
  };
}
