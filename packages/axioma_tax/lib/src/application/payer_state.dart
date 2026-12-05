import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// One content-classified contribution from a committed posting.
/// Raw tax amounts remain exact strings; bases and emissions are integer minor.
final class PayerMetricDelta {
  /// Records an integer base or an emitted tax amount, including reversals.
  PayerMetricDelta({
    required this.metricKey,
    required int this.valueMinor,
    this.partyId,
  }) : rawDecimal = null {
    _validate();
  }

  /// Decodes a contribution without silently discarding unknown fields.
  factory PayerMetricDelta.fromJson(Map<String, Object?> json) {
    _keys(json, {'metricKey', 'partyId', 'valueMinor', 'rawDecimal'});
    final raw = json['rawDecimal'];
    if ((raw == null) == (json['valueMinor'] == null)) {
      throw const FormatException(
        'Expected exactly one accumulator denomination',
      );
    }
    return raw == null
        ? PayerMetricDelta(
            metricKey: json['metricKey']! as String,
            partyId: json['partyId'] as String?,
            valueMinor: json['valueMinor']! as int,
          )
        : PayerMetricDelta.raw(
            metricKey: json['metricKey']! as String,
            partyId: json['partyId'] as String?,
            rawDecimal: raw as String,
          );
  }

  /// Records exact unrounded minor units without limiting decimal precision.
  PayerMetricDelta.raw({
    required this.metricKey,
    required String rawDecimal,
    this.partyId,
  }) : valueMinor = null,
       rawDecimal = Decimal.parse(rawDecimal).toString() {
    _validate();
  }

  /// Content metric identity, independent of any tax jurisdiction or rate.
  final String metricKey;

  /// Optional person whose base is affected.
  final String? partyId;

  /// Signed base or emission; absent for raw metrics.
  final int? valueMinor;

  /// Canonical exact signed raw amount; absent for integer metrics.
  final String? rawDecimal;

  void _validate() {
    if (metricKey.isEmpty ||
        metricKey.contains('::') ||
        partyId == '' ||
        metricKey.endsWith('.raw_ytd') != (rawDecimal != null)) {
      throw ArgumentError('Invalid accumulator metric or denomination');
    }
  }

  /// Portable payload consumed by the host journal adapter.
  Map<String, Object?> toJson() => {
    'metricKey': metricKey,
    'partyId': partyId,
    'valueMinor': valueMinor,
    'rawDecimal': rawDecimal,
  };
}

/// A single atomic source event. Its journal position is its idempotency key.
/// All raw/emitted changes of an emission must belong to the same event.
final class PayerPosting {
  /// Freezes contributions; effective time may precede previous postings.
  PayerPosting({
    required this.position,
    required this.orgId,
    required this.effectiveDate,
    required Iterable<PayerMetricDelta> deltas,
  }) : deltas = List.unmodifiable(deltas) {
    if (position <= 0 || orgId.isEmpty) {
      throw ArgumentError('Invalid journal identity');
    }
  }

  /// Decodes the classified payload at its authoritative source position.
  factory PayerPosting.fromJson(int position, Map<String, Object?> json) {
    _keys(json, {'orgId', 'effectiveDate', 'deltas'});
    return PayerPosting(
      position: position,
      orgId: json['orgId']! as String,
      effectiveDate: BusinessDate.parse(json['effectiveDate']! as String),
      deltas: (json['deltas']! as List).map(
        (d) => PayerMetricDelta.fromJson((d as Map).cast<String, Object?>()),
      ),
    );
  }

  /// Authoritative journal position, never an effective-date ordering key.
  final int position;

  /// Organization checked against the repository's immutable scope.
  final String orgId;

  /// Business date used to select the affected calendar-year bucket.
  final BusinessDate effectiveDate;

  /// Atomic contribution group; empty groups advance only processing coverage.
  final List<PayerMetricDelta> deltas;

  /// Journal payload; position is supplied by ProjectionEvent, not by payload.
  Map<String, Object?> toJson() => {
    'orgId': orgId,
    'effectiveDate': effectiveDate.toString(),
    'deltas': deltas.map((d) => d.toJson()).toList(),
  };
}

/// One immutable metric/year/person accumulator.
final class PayerMetricState {
  PayerMetricState._({
    required this.metricKey,
    required this.partyId,
    required this.periodYear,
    required this.asOf,
    required this.valueMinor,
    required this.rawDecimal,
    required this.sourceWatermark,
  });

  /// Content metric identity.
  final String metricKey;

  /// Optional person scope.
  final String? partyId;

  /// Effective calendar year, independent of journal arrival order.
  final int periodYear;

  /// Latest contributing effective date; retro inserts do not move it
  /// backwards.
  final BusinessDate asOf;

  /// Signed integer base or emission.
  final int? valueMinor;

  /// Exact canonical raw amount, without rounding or a fixed scale.
  final String? rawDecimal;

  /// Last journal position contributing to this bucket.
  final int sourceWatermark;

  /// Collision-free identity within one organization.
  String get key => _bucket(periodYear, partyId, metricKey);

  /// Canonical portable state, excluding disposable storage IDs and timestamps.
  Map<String, Object?> toJson() => {
    'metricKey': metricKey,
    'partyId': partyId,
    'periodYear': periodYear,
    'asOf': asOf.toString(),
    'valueMinor': valueMinor,
    'rawDecimal': rawDecimal,
    'sourceWatermark': sourceWatermark,
  };
}

/// Immutable exact fold of a completely consumed journal prefix.
final class PayerState {
  /// Restores a checkpoint, rejecting malformed or noncanonical
  /// representations.
  factory PayerState.fromJson(Map<String, Object?> json) {
    _keys(json, {'orgId', 'watermark', 'metrics'});
    final org = json['orgId']! as String;
    final watermark = json['watermark']! as int;
    if (org.isEmpty || watermark < 0) {
      throw const FormatException('Invalid checkpoint');
    }
    final rows = <String, PayerMetricState>{};
    for (final value in json['metrics']! as List) {
      final row = (value as Map).cast<String, Object?>();
      _keys(row, {
        'metricKey',
        'partyId',
        'periodYear',
        'asOf',
        'valueMinor',
        'rawDecimal',
        'sourceWatermark',
      });
      final delta = PayerMetricDelta.fromJson({
        'metricKey': row['metricKey'],
        'partyId': row['partyId'],
        'valueMinor': row['valueMinor'],
        'rawDecimal': row['rawDecimal'],
      });
      final date = BusinessDate.parse(row['asOf']! as String);
      final metric = PayerMetricState._(
        metricKey: delta.metricKey,
        partyId: delta.partyId,
        periodYear: row['periodYear']! as int,
        asOf: date,
        valueMinor: delta.valueMinor,
        rawDecimal: delta.rawDecimal,
        sourceWatermark: row['sourceWatermark']! as int,
      );
      if (metric.periodYear != date.year ||
          metric.sourceWatermark <= 0 ||
          metric.sourceWatermark > watermark ||
          rows.containsKey(metric.key)) {
        throw const FormatException('Invalid metric checkpoint');
      }
      rows[metric.key] = metric;
    }
    final state = PayerState._(org, watermark, rows);
    if (CanonicalJson.canonicalize(state.toJson()) !=
        CanonicalJson.canonicalize(json)) {
      throw const FormatException('Noncanonical payer state');
    }
    return state;
  }
  PayerState._(
    this.orgId,
    this.watermark,
    Map<String, PayerMetricState> metrics,
  ) : metrics = Map.unmodifiable(metrics);

  /// A rebuild always starts here, never at the persisted snapshot.
  factory PayerState.empty(String orgId) {
    if (orgId.isEmpty) throw ArgumentError('Missing organization');
    return PayerState._(orgId, 0, {});
  }

  /// Fixed organization.
  final String orgId;

  /// Processing coverage, including postings with no contributions.
  final int watermark;

  /// Buckets keyed by their canonical [PayerMetricState.key].
  final Map<String, PayerMetricState> metrics;

  /// Pure atomic reducer. Replay of an already consumed position is a no-op.
  /// Callers must supply the complete ascending tail; storage validates it.
  PayerState applyPosting(PayerPosting event) {
    if (event.orgId != orgId) {
      throw ArgumentError('Foreign posting organization');
    }
    if (event.position <= watermark) return this;
    final next = Map<String, PayerMetricState>.of(metrics);
    for (final delta in event.deltas) {
      final year = event.effectiveDate.year;
      final key = _bucket(year, delta.partyId, delta.metricKey);
      final previous = next[key];
      final int? amount;
      final String? raw;
      if (delta.rawDecimal != null) {
        raw =
            (Decimal.parse(previous?.rawDecimal ?? '0') +
                    Decimal.parse(delta.rawDecimal!))
                .toString();
        amount = null;
      } else {
        amount = checkedToInt(
          BigInt.from(previous?.valueMinor ?? 0) +
              BigInt.from(delta.valueMinor!),
        );
        raw = null;
      }
      next[key] = PayerMetricState._(
        metricKey: delta.metricKey,
        partyId: delta.partyId,
        periodYear: year,
        asOf:
            previous != null && previous.asOf.compareTo(event.effectiveDate) > 0
            ? previous.asOf
            : event.effectiveDate,
        valueMinor: amount,
        rawDecimal: raw,
        sourceWatermark: event.position,
      );
    }
    return PayerState._(orgId, event.position, next);
  }

  /// Full rebuild, using exactly the same reducer as incremental catch-up.
  static PayerState rebuild(String orgId, Iterable<PayerPosting> journal) {
    var state = PayerState.empty(orgId);
    for (final event in journal) {
      if (event.position <= state.watermark) {
        throw StateError(
          'Rebuild requires strictly ascending journal positions',
        );
      }
      state = state.applyPosting(event);
    }
    return state;
  }

  /// Stable serialization independent of map insertion order.
  Map<String, Object?> toJson() => {
    'orgId': orgId,
    'watermark': watermark,
    'metrics': (metrics.keys.toList()..sort())
        .map((k) => metrics[k]!.toJson())
        .toList(),
  };

  /// Last contributing position among the selected year/fact keys only.
  int requiredWatermark({required int periodYear, required Set<String> keys}) {
    var required = 0;
    for (final metric in metrics.values) {
      if (metric.periodYear == periodYear && keys.contains(_factKey(metric))) {
        if (metric.sourceWatermark > required) {
          required = metric.sourceWatermark;
        }
      }
    }
    return required;
  }

  /// Certifies EVERY selected fact through this completely scanned prefix.
  /// This includes no-op events, unlike a metric's last contribution position.
  /// Missing buckets remain absent; callers must explicitly initialize zeros.
  Map<String, AccumulatorFact> facts({
    required int periodYear,
    required Set<String> keys,
  }) => Map.unmodifiable({
    for (final metric in metrics.values)
      if (metric.periodYear == periodYear && keys.contains(_factKey(metric)))
        _factKey(metric): AccumulatorFact(
          metricKey: metric.metricKey,
          partyId: metric.partyId,
          valueMinor: metric.valueMinor ?? 0,
          rawDecimal: metric.rawDecimal,
          sourceWatermark: watermark,
        ),
  });
}

String _factKey(PayerMetricState metric) => metric.partyId == null
    ? metric.metricKey
    : '${metric.metricKey}::${metric.partyId}';
String _bucket(int year, String? party, String metric) =>
    CanonicalJson.canonicalize([year, party, metric]);
void _keys(Map<String, Object?> json, Set<String> expected) {
  if (json.length != expected.length || !json.keys.every(expected.contains)) {
    throw const FormatException('Unknown or missing payer-state fields');
  }
}

/// Result of applying a signed delta against a monotonic annual cap.
final class MonotonicCapDeltaResult {
  /// Captures pre/post cumulative values and the exact capped/excess slices.
  const MonotonicCapDeltaResult({
    required this.priorCumulativeMinor,
    required this.newCumulativeMinor,
    required this.cappedDeltaMinor,
    required this.excessDeltaMinor,
    required this.remainingCapMinor,
  });

  /// Unclamped cumulative base before this delta.
  final int priorCumulativeMinor;

  /// Unclamped cumulative base after this delta.
  final int newCumulativeMinor;

  /// Signed portion of the delta falling inside `[0, annualCapMinor]`.
  final int cappedDeltaMinor;

  /// Signed portion of the delta outside `[0, annualCapMinor]`.
  final int excessDeltaMinor;

  /// Remaining non-negative room under `annualCapMinor` after this delta.
  final int remainingCapMinor;
}

/// Monotonic annual-cap distributor over signed integer deltas (including
/// negative reversals).
///
/// Guarantees telescoping path independence:
/// `sum(cappedDeltaMinor) == clamp(sum(deltaBaseMinor), 0, annualCapMinor)`.
MonotonicCapDeltaResult applyMonotonicCapDelta({
  required int priorCumulativeMinor,
  required int deltaBaseMinor,
  required int annualCapMinor,
}) {
  if (annualCapMinor < 0) {
    throw ArgumentError.value(
      annualCapMinor,
      'annualCapMinor',
      'Annual cap must be non-negative',
    );
  }
  final capBig = BigInt.from(annualCapMinor);
  final priorBig = BigInt.from(priorCumulativeMinor);
  final deltaBig = BigInt.from(deltaBaseMinor);
  final afterBig = priorBig + deltaBig;

  BigInt clamp(BigInt v) {
    if (v <= BigInt.zero) return BigInt.zero;
    if (v >= capBig) return capBig;
    return v;
  }

  final clampedBefore = clamp(priorBig);
  final clampedAfter = clamp(afterBig);
  final cappedDelta = clampedAfter - clampedBefore;
  final excessDelta = deltaBig - cappedDelta;
  final remaining = capBig - clampedAfter;

  return MonotonicCapDeltaResult(
    priorCumulativeMinor: priorCumulativeMinor,
    newCumulativeMinor: checkedToInt(afterBig),
    cappedDeltaMinor: checkedToInt(cappedDelta),
    excessDeltaMinor: checkedToInt(excessDelta),
    remainingCapMinor: checkedToInt(remaining),
  );
}

/// Result of splitting accrued tax buckets on an actual cash payout event.
final class CashBasisSplitResult {
  /// Freezes per-bucket incremental deltas and new cumulative recognized map.
  CashBasisSplitResult({
    required this.eventId,
    required this.effectiveDate,
    required this.cumulativePaidAfterMinor,
    required Map<String, int> recognizedDeltaByBucket,
    required Map<String, int> cumulativeRecognizedByBucket,
  }) : recognizedDeltaByBucket = Map.unmodifiable(recognizedDeltaByBucket),
       cumulativeRecognizedByBucket = Map.unmodifiable(
         cumulativeRecognizedByBucket,
       );

  /// Source split event identifier.
  final String eventId;

  /// Cash payout business date.
  final BusinessDate effectiveDate;

  /// Cumulative actual payout applied against `plannedPayoutMinor`.
  final int cumulativePaidAfterMinor;

  /// Incremental tax minor units recognized on this payout per bucket key.
  final Map<String, int> recognizedDeltaByBucket;

  /// Cumulative tax minor units recognized across all payouts up to this event.
  final Map<String, int> cumulativeRecognizedByBucket;

  /// Total incremental tax recognized in this payout event.
  int get totalDeltaMinor => checkedToInt(
    recognizedDeltaByBucket.values.fold<BigInt>(
      BigInt.zero,
      (s, v) => s + BigInt.from(v),
    ),
  );
}

/// Cash-basis proportional split event allocating accrued tax buckets by the
/// actual payout fraction `P_actual / P_planned` through
/// `MoneyAllocation.allocateKeyed` without floating-point drift.
final class CashBasisSplitEvent {
  /// Declares a cash payout event against accrued tax buckets.
  CashBasisSplitEvent({
    required this.eventId,
    required this.effectiveDate,
    required this.currencyCode,
    required this.plannedPayoutMinor,
    required this.actualPayoutMinor,
    required Map<String, int> accruedTaxByBucket,
    this.cumulativePaidBeforeMinor = 0,
    Map<String, int> alreadyRecognizedByBucket = const {},
    this.rounding = RoundingMode.halfUp,
  }) : accruedTaxByBucket = Map.unmodifiable(accruedTaxByBucket),
       alreadyRecognizedByBucket = Map.unmodifiable(alreadyRecognizedByBucket) {
    if (eventId.isEmpty ||
        currencyCode.isEmpty ||
        plannedPayoutMinor <= 0 ||
        actualPayoutMinor < 0 ||
        cumulativePaidBeforeMinor < 0) {
      throw ArgumentError('Invalid CashBasisSplitEvent parameters');
    }
    if (accruedTaxByBucket.values.any((v) => v < 0)) {
      throw ArgumentError('Accrued tax buckets must be non-negative');
    }
  }

  /// Stable event identity.
  final String eventId;

  /// Effective cash payment date.
  final BusinessDate effectiveDate;

  /// Currency code for `MoneyAllocation.allocateKeyed`.
  final String currencyCode;

  /// Total planned payout gross/net base (`P_planned > 0`).
  final int plannedPayoutMinor;

  /// Actual cash paid in this tranche (`P_actual >= 0`).
  final int actualPayoutMinor;

  /// Cumulative cash paid before this event.
  final int cumulativePaidBeforeMinor;

  /// Total accrued tax per bucket key (e.g. tax tier / budget code).
  final Map<String, int> accruedTaxByBucket;

  /// Tax already recognized in prior payout tranches per bucket key.
  final Map<String, int> alreadyRecognizedByBucket;

  /// Exact integer rounding mode for intermediate cumulative proportions.
  final RoundingMode rounding;

  /// Computes telescopic proportional recognition using `BigInt` and
  /// `MoneyAllocation.allocateKeyed`. When cumulative payouts reach
  /// `plannedPayoutMinor`, 100% of every bucket converges to the exact minor
  /// unit (`0` residual kopecks).
  CashBasisSplitResult evaluate() {
    final cumAfterBig =
        BigInt.from(cumulativePaidBeforeMinor) + BigInt.from(actualPayoutMinor);
    final plannedBig = BigInt.from(plannedPayoutMinor);
    final effectiveCum = cumAfterBig > plannedBig ? plannedBig : cumAfterBig;

    final totalAccrued = accruedTaxByBucket.values.fold<BigInt>(
      BigInt.zero,
      (s, v) => s + BigInt.from(v),
    );
    final sortedKeys = accruedTaxByBucket.keys.toList()..sort();
    final targetByBucket = <String, int>{};

    if (totalAccrued == BigInt.zero || effectiveCum == BigInt.zero) {
      for (final key in sortedKeys) {
        targetByBucket[key] = 0;
      }
    } else if (effectiveCum == plannedBig) {
      for (final key in sortedKeys) {
        targetByBucket[key] = accruedTaxByBucket[key]!;
      }
    } else {
      final targetTotal = checkedToInt(
        divRounded(totalAccrued * effectiveCum, plannedBig, rounding),
      );
      final nonZero = <({String key, BigInt weight})>[
        for (final key in sortedKeys)
          if (accruedTaxByBucket[key]! > 0)
            (key: key, weight: BigInt.from(accruedTaxByBucket[key]!)),
      ];
      final allocated = Money(targetTotal, currencyCode).allocateKeyed(nonZero);
      for (final key in sortedKeys) {
        targetByBucket[key] = allocated[key]?.amountMinor ?? 0;
      }
    }

    final deltaByBucket = <String, int>{};
    for (final key in sortedKeys) {
      final prev = alreadyRecognizedByBucket[key] ?? 0;
      deltaByBucket[key] = checkedToInt(
        BigInt.from(targetByBucket[key]!) - BigInt.from(prev),
      );
    }

    return CashBasisSplitResult(
      eventId: eventId,
      effectiveDate: effectiveDate,
      cumulativePaidAfterMinor: checkedToInt(effectiveCum),
      recognizedDeltaByBucket: deltaByBucket,
      cumulativeRecognizedByBucket: targetByBucket,
    );
  }
}

/// Application boundary over a host-owned, committed posting journal.
abstract interface class PayerStateProjector {
  /// Consumes the full ascending tail; repeated notifications are idempotent.
  Future<PayerState> catchUp();

  /// Replays the full journal from zero and atomically replaces all buckets.
  Future<PayerState> rebuild();
}
