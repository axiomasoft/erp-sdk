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

/// Exact breakdown of a 2D `MONTH x YEAR` [WindowedSliceSchedule] evaluation.
final class WindowedSliceResult {
  /// Captures every slice component and exact unrounded/rounded totals.
  const WindowedSliceResult({
    required this.effectiveMonthlyFloorMinor,
    required this.floorWithinCapBaseMinor,
    required this.excessWithinCapBaseMinor,
    required this.aboveCapBaseMinor,
    required this.exactTaxDecimal,
    required this.roundedTaxMinor,
  });

  /// Effective monthly floor after rational multiplier (`floor * num / den`).
  final int effectiveMonthlyFloorMinor;

  /// Portion of the month's base `<= floor` and within the cumulative annual
  /// cap.
  final int floorWithinCapBaseMinor;

  /// Portion of the month's base `> floor` and within the cumulative annual
  /// cap.
  final int excessWithinCapBaseMinor;

  /// Portion of the month's base exceeding the cumulative annual cap.
  final int aboveCapBaseMinor;

  /// Exact unrounded tax amount in minor units.
  final Decimal exactTaxDecimal;

  /// Rounded integer tax amount in minor units (`RoundingMode.halfUp`).
  final int roundedTaxMinor;
}

/// Evaluates a [WindowedSliceSchedule] for one `MONTH` slice
/// ([monthlyBaseMinor]) starting at cumulative annual base
/// ([ytdPriorBaseMinor]).
///
/// Strictly conserves `floorWithinCapBaseMinor + excessWithinCapBaseMinor +
/// aboveCapBaseMinor == monthlyBaseMinor` using `BigInt` / `Decimal`.
WindowedSliceResult evalWindowedSlice(
  WindowedSliceSchedule schedule, {
  required int monthlyBaseMinor,
  required int ytdPriorBaseMinor,
  RoundingMode rounding = RoundingMode.halfUp,
}) {
  validateSchedule(schedule);
  if (monthlyBaseMinor < 0) {
    throw ScheduleDomainError(schedule.id, monthlyBaseMinor);
  }
  if (ytdPriorBaseMinor < 0) {
    throw ScheduleDomainError(schedule.id, ytdPriorBaseMinor);
  }
  final spec = schedule.spec;
  final effectiveFloor = checkedToInt(
    divRounded(
      BigInt.from(spec.minMonthlyFloorMinor!) *
          BigInt.from(spec.floorMultiplierNum),
      BigInt.from(spec.floorMultiplierDen),
      rounding,
    ),
  );
  final monthFloorSlice = monthlyBaseMinor < effectiveFloor
      ? monthlyBaseMinor
      : effectiveFloor;
  final monthExcessSlice = monthlyBaseMinor - monthFloorSlice;

  final int remCap;
  if (spec.annualCapMinor == null) {
    remCap = monthlyBaseMinor;
  } else if (ytdPriorBaseMinor >= spec.annualCapMinor!) {
    remCap = 0;
  } else {
    final avail = spec.annualCapMinor! - ytdPriorBaseMinor;
    remCap = avail < monthlyBaseMinor ? avail : monthlyBaseMinor;
  }

  final floorWithinCap = monthFloorSlice < remCap ? monthFloorSlice : remCap;
  final floorAboveCap = monthFloorSlice - floorWithinCap;
  final remAfterFloor = remCap - floorWithinCap;
  final excessWithinCap = monthExcessSlice < remAfterFloor
      ? monthExcessSlice
      : remAfterFloor;
  final excessAboveCap = monthExcessSlice - excessWithinCap;
  final aboveCapTotal = floorAboveCap + excessAboveCap;

  final exact =
      Decimal.fromInt(floorWithinCap) * rateFromNano(spec.belowFloorRateNano) +
      Decimal.fromInt(excessWithinCap) *
          rateFromNano(spec.aboveFloorWithinCapRateNano) +
      Decimal.fromInt(aboveCapTotal) * rateFromNano(spec.aboveCapRateNano);

  final rational = exact.toRational();
  final rounded = checkedToInt(
    divRounded(rational.numerator, rational.denominator, rounding),
  );

  return WindowedSliceResult(
    effectiveMonthlyFloorMinor: effectiveFloor,
    floorWithinCapBaseMinor: floorWithinCap,
    excessWithinCapBaseMinor: excessWithinCap,
    aboveCapBaseMinor: aboveCapTotal,
    exactTaxDecimal: exact,
    roundedTaxMinor: rounded,
  );
}

/// Exact cumulative F(base); operation emissions are F(y+a) - F(y).
///
/// For 2D [WindowedSliceSchedule], callers must supply [ytdPriorBase] (or call
/// [evalWindowedSlice] directly); omitting [ytdPriorBase] fails closed so the
/// engine never silently fabricates `ytdPriorBaseMinor: 0`.
Decimal evalSchedule(
  RateSchedule schedule,
  Decimal base, {
  Decimal? ytdPriorBase,
}) {
  validateSchedule(schedule);
  if (base < Decimal.zero) throw ScheduleDomainError(schedule.id, base);
  if (schedule is WindowedSliceSchedule) {
    if (ytdPriorBase == null) {
      throw ArgumentError(
        'WindowedSliceSchedule ${schedule.id} requires explicit ytdPriorBase; '
        'use evalWindowedSlice()',
      );
    }
    if (ytdPriorBase < Decimal.zero) {
      throw ScheduleDomainError(schedule.id, ytdPriorBase);
    }
    final rational = base.toRational();
    final baseInt = checkedToInt(
      divRounded(rational.numerator, rational.denominator, RoundingMode.floor),
    );
    final ytdRational = ytdPriorBase.toRational();
    final ytdInt = checkedToInt(
      divRounded(
        ytdRational.numerator,
        ytdRational.denominator,
        RoundingMode.floor,
      ),
    );
    return evalWindowedSlice(
      schedule,
      monthlyBaseMinor: baseInt,
      ytdPriorBaseMinor: ytdInt,
    ).exactTaxDecimal;
  }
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
