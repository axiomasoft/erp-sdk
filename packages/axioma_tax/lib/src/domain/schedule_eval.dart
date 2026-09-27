import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Invalid content/facts outside a schedule's nonnegative domain.
final class ScheduleDomainError extends Error {
  /// Identifies the schedule and offending input.
  ScheduleDomainError(this.scheduleId, this.base);

  /// Schedule or formula operand identity.
  final String scheduleId;

  /// Offending base, or description of the missing attribution/quantity.
  final Object base;
  @override
  String toString() => 'ScheduleDomainError($scheduleId, $base)';
}

/// Exact cumulative F(base); operation emissions are F(y+a) - F(y).
Decimal evalSchedule(RateSchedule schedule, Decimal base) {
  validateSchedule(schedule);
  if (base < Decimal.zero) throw ScheduleDomainError(schedule.id, base);
  if (schedule is SwitchSchedule) {
    final b = schedule.brackets.lastWhere(
      (b) => base >= Decimal.fromInt(b.fromMinor!),
    );
    return _clamp(
      base * rateFromNano(b.rateNano) + Decimal.fromInt(b.fixedMinor ?? 0),
      b,
    );
  }
  return schedule.brackets.fold(
    Decimal.zero,
    (total, bracket) => total + marginalContribution(bracket, base),
  );
}

/// Cumulative contribution of one validated marginal bracket, including caps.
/// Used by both F and diagnostic decomposition; no second schedule algorithm.
Decimal marginalContribution(Bracket bracket, Decimal base) {
  final lower = Decimal.fromInt(bracket.fromMinor!);
  if (base <= lower) return Decimal.zero;
  final upper = bracket.toMinor == null
      ? base
      : _min(base, Decimal.fromInt(bracket.toMinor!));
  return _clamp((upper - lower) * rateFromNano(bracket.rateNano), bracket);
}

Decimal _min(Decimal a, Decimal b) => a < b ? a : b;
Decimal _clamp(Decimal input, Bracket bracket) {
  var value = input;
  if (bracket.minMinor != null && value < Decimal.fromInt(bracket.minMinor!)) {
    value = Decimal.fromInt(bracket.minMinor!);
  }
  if (bracket.maxMinor != null && value > Decimal.fromInt(bracket.maxMinor!)) {
    value = Decimal.fromInt(bracket.maxMinor!);
  }
  return value;
}
