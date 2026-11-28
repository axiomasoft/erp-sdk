import 'package:axioma_tax/src/domain/facts.dart';

/// An explicit missing fact, never silently treated as zero or inapplicable.
final class MissingTaxFact implements Exception {
  /// Identifies the required fact.
  const MissingTaxFact(this.key);

  /// Missing or stale fact key.
  final String key;
  @override
  String toString() => 'MissingTaxFact($key)';
}

/// Applicability result and reproducible explanation.
final class ApplicabilityMatch {
  /// Constructs the result.
  const ApplicabilityMatch({required this.applies, required this.note});

  /// Whether all selector predicates hold.
  final bool applies;

  /// Deterministic branch name for trace.
  final String note;
}

/// Required exact share within a content activity set.
final class ShareOfIncomeCond {
  /// Validates a whole percentage from content.
  ShareOfIncomeCond({required this.activitySet, required this.gtePct}) {
    if (activitySet.isEmpty || gtePct < 0 || gtePct > 100) {
      throw ArgumentError('Invalid share condition');
    }
  }

  /// Activity-set business key.
  final String activitySet;

  /// Inclusive minimum whole percent.
  final int gtePct;
}

/// Number of registration periods in the fact collector's content calendar.
final class FirstRegisteredCond {
  /// Creates an exclusive upper bound on elapsed periods.
  FirstRegisteredCond({required this.withinPeriods}) {
    if (withinPeriods <= 0) throw ArgumentError('Invalid registration periods');
  }

  /// Allowed elapsed period count is [0, withinPeriods).
  final int withinPeriods;
}

/// Minimum completed registration tenure.
final class RegisteredInCond {
  /// Creates a jurisdiction-specific tenure condition.
  RegisteredInCond({required this.jurisdiction, required this.minYears}) {
    if (jurisdiction.isEmpty || minYears < 0) {
      throw ArgumentError('Invalid tenure');
    }
  }

  /// Content jurisdiction identity/path supplied by the collector.
  final String jurisdiction;

  /// Inclusive minimum completed years.
  final int minYears;
}

/// A half-open threshold interval over an explicit accumulator fact.
final class ThresholdCond {
  /// Requires at least one boundary and a nonempty interval.
  ThresholdCond({required this.metric, this.ltMinor, this.gteMinor}) {
    if (metric.isEmpty ||
        (ltMinor == null && gteMinor == null) ||
        (ltMinor != null && gteMinor != null && ltMinor! <= gteMinor!)) {
      throw ArgumentError('Invalid threshold');
    }
  }

  /// Metric key, including person identity when needed.
  final String metric;

  /// Exclusive upper boundary.
  final int? ltMinor;

  /// Inclusive lower boundary.
  final int? gteMinor;
}

/// A conjunction of typed content predicates; scripts are not supported.
final class Applicability {
  /// Empty collection selectors mean any value.
  Applicability({
    Iterable<String>? payerKind,
    Iterable<String>? regime,
    this.activityInSet,
    Iterable<String>? statusRequired,
    Iterable<String>? statusAbsent,
    this.shareOfIncome,
    this.firstRegistered,
    this.registeredIn,
    this.threshold,
    this.objectKind,
  }) : payerKind = payerKind == null ? null : List.unmodifiable(payerKind),
       regime = regime == null ? null : List.unmodifiable(regime),
       statusRequired = statusRequired == null
           ? null
           : List.unmodifiable(statusRequired),
       statusAbsent = statusAbsent == null
           ? null
           : List.unmodifiable(statusAbsent) {
    if ([activityInSet, objectKind].any((v) => v != null && v.trim().isEmpty) ||
        [
          this.payerKind,
          this.regime,
          this.statusRequired,
          this.statusAbsent,
        ].expand((v) => v ?? const <String>[]).any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Selector values must be nonempty');
    }
  }

  /// Allowed payer kinds.
  final List<String>? payerKind;

  /// Allowed regimes.
  final List<String>? regime;

  /// Required activity-set match.
  final String? activityInSet;

  /// At least one listed status is required; empty means unrestricted.
  final List<String>? statusRequired;

  /// Every listed status must be absent.
  final List<String>? statusAbsent;

  /// Required share of income.
  final ShareOfIncomeCond? shareOfIncome;

  /// Registration age condition.
  final FirstRegisteredCond? firstRegistered;

  /// Registration location and tenure.
  final RegisteredInCond? registeredIn;

  /// Accumulator bounds.
  final ThresholdCond? threshold;

  /// Exact object kind, or any.
  final String? objectKind;

  /// Number of nonempty selector fields, never the number of list values.
  int get filledFieldCount => [
    payerKind?.isNotEmpty ?? false,
    regime?.isNotEmpty ?? false,
    activityInSet != null,
    statusRequired?.isNotEmpty ?? false,
    statusAbsent?.isNotEmpty ?? false,
    shareOfIncome != null,
    firstRegistered != null,
    registeredIn != null,
    threshold != null,
    objectKind != null,
  ].where((v) => v).length;

  /// Evaluates all supplied facts without IO or clocks.
  ApplicabilityMatch evaluate(TaxFacts facts) {
    const yes = ApplicabilityMatch(
      applies: true,
      note: 'all selectors matched',
    );
    ApplicabilityMatch no(String key) =>
        ApplicabilityMatch(applies: false, note: key);
    if ((payerKind?.isNotEmpty ?? false) &&
        !payerKind!.contains(facts.payerKind)) {
      return no('payer_kind');
    }
    if ((regime?.isNotEmpty ?? false) && !regime!.contains(facts.regimeCode)) {
      return no('regime');
    }
    if (activityInSet case final String key) {
      final set =
          facts.activitySets[key] ??
          (throw MissingTaxFact('activity_set:$key'));
      if (!set.matches(facts.activityCodes)) return no('activity_in_set');
    }
    if ((statusRequired?.isNotEmpty ?? false) &&
        !statusRequired!.any(facts.statuses.contains)) {
      return no('status_required');
    }
    if ((statusAbsent ?? const []).any(facts.statuses.contains)) {
      return no('status_absent');
    }
    if (shareOfIncome case final ShareOfIncomeCond c) {
      final share =
          facts.incomeShares[c.activitySet] ??
          (throw MissingTaxFact('share:${c.activitySet}'));
      if (!share.atLeast(c.gtePct)) return no('share_of_income');
    }
    if (firstRegistered case final FirstRegisteredCond c) {
      final periods =
          facts.firstRegisteredPeriods ??
          (throw const MissingTaxFact('registration_periods'));
      if (periods < 0 || periods >= c.withinPeriods) {
        return no('first_registered');
      }
    }
    if (registeredIn case final RegisteredInCond c) {
      final years =
          facts.registeredYears[c.jurisdiction] ??
          (throw MissingTaxFact('registered_in:${c.jurisdiction}'));
      if (years < c.minYears) return no('registered_in');
    }
    if (threshold case final ThresholdCond c) {
      final a =
          facts.accumulators[c.metric] ?? (throw MissingTaxFact(c.metric));
      if (a.sourceWatermark < facts.requiredWatermark) {
        throw MissingTaxFact('stale:${c.metric}');
      }
      if ((c.ltMinor != null && a.valueMinor >= c.ltMinor!) ||
          (c.gteMinor != null && a.valueMinor < c.gteMinor!)) {
        return no('threshold');
      }
    }
    if (objectKind != null && objectKind != facts.objectKind) {
      return no('object_kind');
    }
    return yes;
  }

  /// Stable, closed content representation.
  Map<String, Object?> toJson() => {
    'payer_kind': payerKind,
    'regime': regime,
    'activity_in_set': activityInSet,
    'status_required': statusRequired,
    'status_absent': statusAbsent,
    'share_of_income': shareOfIncome == null
        ? null
        : {
            'activity_set': shareOfIncome!.activitySet,
            'gte_pct': shareOfIncome!.gtePct,
          },
    'first_registered': firstRegistered == null
        ? null
        : {'within_periods': firstRegistered!.withinPeriods},
    'registered_in': registeredIn == null
        ? null
        : {
            'jurisdiction': registeredIn!.jurisdiction,
            'min_years': registeredIn!.minYears,
          },
    'threshold': threshold == null
        ? null
        : {
            'metric': threshold!.metric,
            'lt_minor': threshold!.ltMinor,
            'gte_minor': threshold!.gteMinor,
          },
    'object_kind': objectKind,
  };
}
