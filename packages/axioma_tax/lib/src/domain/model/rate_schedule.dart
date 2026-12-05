/// An immutable bracket; upper boundaries are derived by the storage decoder.
final class Bracket {
  /// Creates a literal or parameterized lower boundary.
  const Bracket({
    required this.id,
    required this.seq,
    required this.rateNano,
    this.fromMinor,
    this.toMinor,
    this.lowerParamRef,
    this.fixedMinor,
    this.minMinor,
    this.maxMinor,
  });

  /// Persisted version identity for traces.
  final String id;

  /// Ordering within the schedule.
  final int seq;

  /// Inclusive materialized lower bound, or null before parameter resolution.
  final int? fromMinor;

  /// Exclusive upper bound; null denotes the unbounded final interval.
  final int? toMinor;

  /// Content parameter for the lower bound.
  final String? lowerParamRef;

  /// Integer rate in nano units.
  final int rateNano;

  /// Optional fixed contribution.
  final int? fixedMinor;

  /// Optional minimum result.
  final int? minMinor;

  /// Optional maximum result.
  final int? maxMinor;

  /// Canonical content representation, including source parameter provenance.
  Map<String, Object?> toJson() => {
    'id': id,
    'seq': seq,
    'from_minor': fromMinor,
    'to_minor': toMinor,
    'lower_param_ref': lowerParamRef,
    'rate_nano': rateNano,
    'fixed_minor': fixedMinor,
    'min_minor': minMinor,
    'max_minor': maxMinor,
  };
}

/// Content-driven specification for a 2D windowed schedule (`MONTH x YEAR`)
/// combining a minor-window floor (referenced via [minMonthlyFloorParamRef])
/// and a major-window cumulative annual cap ([annualCapParamRef]).
///
/// Zero statutory amounts or rates are hardcoded in the engine.
final class WindowedSliceSpec {
  /// Declares the minor/major window composition and rate parameters.
  const WindowedSliceSpec({
    required this.belowFloorRateNano,
    required this.aboveFloorWithinCapRateNano,
    required this.aboveCapRateNano,
    this.minorWindow = 'MONTH',
    this.majorWindow = 'YEAR',
    this.minorBaseRef,
    this.minMonthlyFloorParamRef,
    this.minMonthlyFloorMinor,
    this.floorMultiplierNum = 1,
    this.floorMultiplierDen = 1,
    this.annualCapParamRef,
    this.annualCapMinor,
  });

  /// Decodes a canonical JSON specification from `window_slice_spec_json`.
  factory WindowedSliceSpec.fromJson(Map<String, Object?> json) =>
      WindowedSliceSpec(
        minorWindow: json['minor_window'] as String? ?? 'MONTH',
        majorWindow: json['major_window'] as String? ?? 'YEAR',
        minorBaseRef: json['minor_base_ref'] as String?,
        minMonthlyFloorParamRef: json['min_monthly_floor_param_ref'] as String?,
        minMonthlyFloorMinor: json['min_monthly_floor_minor'] as int?,
        floorMultiplierNum: json['floor_multiplier_num'] as int? ?? 1,
        floorMultiplierDen: json['floor_multiplier_den'] as int? ?? 1,
        annualCapParamRef: json['annual_cap_param_ref'] as String?,
        annualCapMinor: json['annual_cap_minor'] as int?,
        belowFloorRateNano: json['below_floor_rate_nano']! as int,
        aboveFloorWithinCapRateNano:
            json['above_floor_within_cap_rate_nano']! as int,
        aboveCapRateNano: json['above_cap_rate_nano']! as int,
      );

  /// Minor window grain (e.g. `'MONTH'`).
  final String minorWindow;

  /// Major cumulative window grain (e.g. `'YEAR'`).
  final String majorWindow;

  /// Optional explicit accumulator key holding prior base accrued within the
  /// current minor window (`MONTH`). When omitted, `calculate()` requires
  /// `'<baseRef>.month'` in facts (including explicit `0` at start of month)
  /// and throws `MissingAccumulatorError` if absent.
  final String? minorBaseRef;

  /// Optional content parameter key supplying the minor-window floor base.
  final String? minMonthlyFloorParamRef;

  /// Materialized minor-window floor base in minor units.
  final int? minMonthlyFloorMinor;

  /// Exact rational numerator applied to the floor base (e.g. `3` for `1.5x`).
  final int floorMultiplierNum;

  /// Exact positive rational denominator applied to the floor base (e.g. `2`).
  final int floorMultiplierDen;

  /// Optional content parameter key supplying the annual cumulative cap.
  final String? annualCapParamRef;

  /// Materialized annual cumulative cap in minor units (null = unbounded).
  final int? annualCapMinor;

  /// Rate in nano units for the minor-window slice up to the floor (within
  /// annual cap).
  final int belowFloorRateNano;

  /// Rate in nano units for the minor-window slice above the floor and within
  /// the annual cap.
  final int aboveFloorWithinCapRateNano;

  /// Rate in nano units for cumulative base exceeding the annual cap.
  final int aboveCapRateNano;

  /// Returns a copy with materialized floor and/or annual cap values.
  WindowedSliceSpec materialize({
    int? minMonthlyFloorMinor,
    int? annualCapMinor,
  }) => WindowedSliceSpec(
    minorWindow: minorWindow,
    majorWindow: majorWindow,
    minorBaseRef: minorBaseRef,
    minMonthlyFloorParamRef: minMonthlyFloorParamRef,
    minMonthlyFloorMinor: minMonthlyFloorMinor ?? this.minMonthlyFloorMinor,
    floorMultiplierNum: floorMultiplierNum,
    floorMultiplierDen: floorMultiplierDen,
    annualCapParamRef: annualCapParamRef,
    annualCapMinor: annualCapMinor ?? this.annualCapMinor,
    belowFloorRateNano: belowFloorRateNano,
    aboveFloorWithinCapRateNano: aboveFloorWithinCapRateNano,
    aboveCapRateNano: aboveCapRateNano,
  );

  /// Canonical JSON representation.
  Map<String, Object?> toJson() => {
    'minor_window': minorWindow,
    'major_window': majorWindow,
    if (minorBaseRef != null) 'minor_base_ref': minorBaseRef,
    'min_monthly_floor_param_ref': minMonthlyFloorParamRef,
    'min_monthly_floor_minor': minMonthlyFloorMinor,
    'floor_multiplier_num': floorMultiplierNum,
    'floor_multiplier_den': floorMultiplierDen,
    'annual_cap_param_ref': annualCapParamRef,
    'annual_cap_minor': annualCapMinor,
    'below_floor_rate_nano': belowFloorRateNano,
    'above_floor_within_cap_rate_nano': aboveFloorWithinCapRateNano,
    'above_cap_rate_nano': aboveCapRateNano,
  };
}

/// Content-driven, immutable schedule; no arithmetic is performed here.
sealed class RateSchedule {
  /// Freezes the bracket collection.
  RateSchedule({
    required this.id,
    required this.baseRef,
    required Iterable<Bracket> brackets,
  }) : brackets = List.unmodifiable(brackets);

  /// Schedule version identity.
  final String id;

  /// Accumulator providing the schedule base.
  final String baseRef;

  /// Ordered, contiguous brackets.
  final List<Bracket> brackets;

  /// Content discriminator.
  String get application => switch (this) {
    MarginalSchedule() => 'marginal',
    SwitchSchedule() => 'switch',
    SplitBaseSchedule() => 'split_base',
    WindowedSliceSchedule() => 'windowed_slice',
  };

  /// Replaces materialized brackets without changing schedule semantics.
  RateSchedule withBrackets(Iterable<Bracket> values) => switch (this) {
    MarginalSchedule() => MarginalSchedule(
      id: id,
      baseRef: baseRef,
      brackets: values,
    ),
    SwitchSchedule() => SwitchSchedule(
      id: id,
      baseRef: baseRef,
      brackets: values,
    ),
    SplitBaseSchedule() => SplitBaseSchedule(
      id: id,
      baseRef: baseRef,
      brackets: values,
    ),
    WindowedSliceSchedule(:final spec) => WindowedSliceSchedule(
      id: id,
      baseRef: baseRef,
      spec: spec,
      brackets: values,
    ),
  };

  /// Stable representation for ruleset provenance.
  Map<String, Object?> toJson() => {
    'id': id,
    'application': application,
    'base_ref': baseRef,
    'brackets': brackets.map((b) => b.toJson()).toList(),
    if (this case WindowedSliceSchedule(:final spec))
      'window_slice_spec': spec.toJson(),
  };
}

/// Rate applied to the excess in each interval.
final class MarginalSchedule extends RateSchedule {
  /// Creates a marginal schedule.
  MarginalSchedule({
    required super.id,
    required super.baseRef,
    required super.brackets,
  });
}

/// Rate of the selected interval applied to the entire base.
final class SwitchSchedule extends RateSchedule {
  /// Creates a switch schedule.
  SwitchSchedule({
    required super.id,
    required super.baseRef,
    required super.brackets,
  });
}

/// Marginal semantics over a particular person's base.
final class SplitBaseSchedule extends RateSchedule {
  /// Creates a per-person schedule.
  SplitBaseSchedule({
    required super.id,
    required super.baseRef,
    required super.brackets,
  });
}

/// Two-dimensional `MONTH x YEAR` windowed slice schedule composing a
/// minor-window floor (`minMonthlyFloorParamRef`) with a cumulative major
/// annual window (`annualCapParamRef`) without hardcoded thresholds.
final class WindowedSliceSchedule extends RateSchedule {
  /// Creates a 2D windowed slice schedule.
  WindowedSliceSchedule({
    required super.id,
    required super.baseRef,
    required this.spec,
    super.brackets = const [],
  });

  /// Materialized or parameterized window slice specification.
  final WindowedSliceSpec spec;

  /// Returns a copy with updated [spec].
  WindowedSliceSchedule withSpec(WindowedSliceSpec next) =>
      WindowedSliceSchedule(
        id: id,
        baseRef: baseRef,
        spec: next,
        brackets: brackets,
      );
}

/// Validates the materialized schedule before it enters a ruleset.
/// Nonzero fixed contributions/minima in marginal schedules would break
/// continuity at the point where a new bracket starts contributing.
void validateSchedule(RateSchedule schedule) {
  if (schedule is WindowedSliceSchedule) {
    final s = schedule.spec;
    if (schedule.id.isEmpty ||
        schedule.baseRef.isEmpty ||
        s.minorWindow != 'MONTH' ||
        s.majorWindow != 'YEAR' ||
        s.floorMultiplierNum <= 0 ||
        s.floorMultiplierDen <= 0 ||
        s.minMonthlyFloorMinor == null ||
        s.minMonthlyFloorMinor! < 0 ||
        (s.annualCapMinor != null && s.annualCapMinor! < 0) ||
        s.belowFloorRateNano < 0 ||
        s.aboveFloorWithinCapRateNano < 0 ||
        s.aboveCapRateNano < 0) {
      throw ArgumentError('Invalid WindowedSliceSchedule ${schedule.id}');
    }
    return;
  }
  final bs = schedule.brackets;
  if (schedule.id.isEmpty ||
      schedule.baseRef.isEmpty ||
      bs.isEmpty ||
      bs.first.fromMinor != 0 ||
      bs.last.toMinor != null) {
    throw ArgumentError('Schedule must start at zero and end unbounded');
  }
  final ids = <String>{};
  for (var i = 0; i < bs.length; i++) {
    final b = bs[i];
    if (b.id.isEmpty ||
        !ids.add(b.id) ||
        b.seq < 0 ||
        (i > 0 && b.seq <= bs[i - 1].seq) ||
        b.fromMinor == null ||
        b.fromMinor! < 0 ||
        b.rateNano < 0 ||
        (b.fixedMinor ?? 0) < 0 ||
        (b.minMinor ?? 0) < 0 ||
        (b.maxMinor ?? 0) < 0 ||
        (b.minMinor != null &&
            b.maxMinor != null &&
            b.minMinor! > b.maxMinor!) ||
        (b.toMinor != null && b.toMinor! <= b.fromMinor!) ||
        (i < bs.length - 1 &&
            (b.toMinor == null || b.toMinor != bs[i + 1].fromMinor))) {
      throw ArgumentError('Invalid or discontinuous bracket ${b.id}');
    }
    if (schedule is! SwitchSchedule &&
        ((b.fixedMinor ?? 0) != 0 || b.minMinor != null)) {
      throw ArgumentError(
        'Marginal schedules require continuous contributions',
      );
    }
    if (schedule is SwitchSchedule && i > 0) {
      final previous = bs[i - 1];
      // Compare the exact limiting values at this boundary without floating
      // point.
      final scale = BigInt.from(1000000000);
      BigInt value(Bracket bracket) {
        var n =
            BigInt.from(b.fromMinor!) * BigInt.from(bracket.rateNano) +
            BigInt.from(bracket.fixedMinor ?? 0) * scale;
        if (bracket.minMinor != null &&
            n < BigInt.from(bracket.minMinor!) * scale) {
          n = BigInt.from(bracket.minMinor!) * scale;
        }
        if (bracket.maxMinor != null &&
            n > BigInt.from(bracket.maxMinor!) * scale) {
          n = BigInt.from(bracket.maxMinor!) * scale;
        }
        return n;
      }

      if (value(b) < value(previous)) {
        throw ArgumentError('Decreasing switch boundary');
      }
    }
  }
}
