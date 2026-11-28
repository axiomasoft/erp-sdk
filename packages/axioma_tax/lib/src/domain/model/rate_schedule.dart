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
  };

  /// Stable representation for ruleset provenance.
  Map<String, Object?> toJson() => {
    'id': id,
    'application': application,
    'base_ref': baseRef,
    'brackets': brackets.map((b) => b.toJson()).toList(),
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

/// Validates the materialized schedule before it enters a ruleset.
/// Nonzero fixed contributions/minima in marginal schedules would break
/// continuity at the point where a new bracket starts contributing.
void validateSchedule(RateSchedule schedule) {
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
