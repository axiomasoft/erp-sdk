import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// All supported event dates; missing derived dates fall back to docDate.
final class FactDates {
  /// Supplies independent valid-time dates for each rule basis.
  ///
  /// When [taxPointDateOverride] is supplied (e.g. a corrective document or
  /// return referencing a prior-period shipment), [byBasis] resolves rules as
  /// of [taxPointDateOverride] so historical statutory rates apply.
  const FactDates({
    required this.docDate,
    this.shipmentDate,
    this.paymentDate,
    this.paymentDueDate,
    this.registrationDate,
    this.taxPointDateOverride,
    this.overrideReason,
  });

  /// Document calendar date.
  final BusinessDate docDate;

  /// Accrual or shipment date.
  final BusinessDate? shipmentDate;

  /// Cash receipt date.
  final BusinessDate? paymentDate;

  /// Due date of the obligation, when supplied.
  final BusinessDate? paymentDueDate;

  /// Payer registration date.
  final BusinessDate? registrationDate;

  /// Optional historical tax-point override date (e.g. original shipment date
  /// on a corrective document).
  final BusinessDate? taxPointDateOverride;

  /// Optional provenance reason explaining why [taxPointDateOverride] was set.
  final String? overrideReason;

  /// Rule-specific date, never an ambient clock.
  BusinessDate byBasis(DateBasis basis) {
    if (taxPointDateOverride != null) return taxPointDateOverride!;
    return switch (basis) {
      DateBasis.accrual => shipmentDate ?? docDate,
      DateBasis.cash => paymentDate ?? docDate,
      DateBasis.paymentDue => paymentDueDate ?? docDate,
      DateBasis.registration => registrationDate ?? docDate,
    };
  }

  /// Selection fingerprint input.
  List<String> get basisDates =>
      DateBasis.values.map((b) => byBasis(b).toString()).toList();
}

/// Exact share of income, compared by cross multiplication.
final class IncomeShare {
  /// Requires a nonnegative part and positive total.
  IncomeShare({required this.partMinor, required this.totalMinor}) {
    if (partMinor < 0 || totalMinor <= 0 || partMinor > totalMinor) {
      throw ArgumentError('Invalid income share');
    }
  }

  /// Income belonging to the selected activity set.
  final int partMinor;

  /// Total income measured on the same basis.
  final int totalMinor;

  /// Exact integer percentage comparison.
  bool atLeast(int percent) =>
      BigInt.from(partMinor) * BigInt.from(100) >=
      BigInt.from(totalMinor) * BigInt.from(percent);
}

/// Immutable scalar accumulator fact; never read from a live projection here.
final class AccumulatorFact {
  /// Captures the accumulator and its source freshness.
  const AccumulatorFact({
    required this.metricKey,
    required this.valueMinor,
    required this.sourceWatermark,
    this.partyId,
    this.rawDecimal,
  });

  /// Exact unrounded minor-unit value for raw-ytd metrics (D54).
  final String? rawDecimal;

  /// Content metric identity.
  final String metricKey;

  /// Optional per-person identity.
  final String? partyId;

  /// Integer value before this operation.
  final int valueMinor;

  /// Journal position covered by the fact.
  final int sourceWatermark;
}

/// Immutable document line; order in TaxFacts is semantically significant.
final class LineFacts {
  /// Captures an amount, optional measured quantity and person attribution.
  const LineFacts({
    required this.lineId,
    required this.amount,
    this.quantity,
    this.objectKind,
    this.partyId,
  });

  /// Stable document line identity.
  final String lineId;

  /// Functional-currency amount in minor units.
  final Money amount;

  /// Exact measured quantity for fixed-per-unit formulas.
  final Decimal? quantity;

  /// Content object selector.
  final String? objectKind;

  /// Person owning a split-base line.
  final String? partyId;
}

/// Explicit immutable inputs; calculation requires minorPerMajor.
final class TaxFacts {
  /// Copies every caller-owned collection.
  TaxFacts({
    required this.orgId,
    required this.dates,
    required this.payerKind,
    required this.jurisdictionId,
    this.minorPerMajor,
    Iterable<LineFacts> lines = const [],
    this.regimeCode,
    this.objectKind,
    Iterable<String> statuses = const [],
    Iterable<IndustryCode> activityCodes = const [],
    Map<String, AccumulatorFact> accumulators = const {},
    Map<String, ActivitySet> activitySets = const {},
    Map<String, IncomeShare> incomeShares = const {},
    this.firstRegisteredPeriods,
    Map<String, int> registeredYears = const {},
    this.requiredWatermark = 0,
    Iterable<String> specialZoneIds = const [],
  }) : lines = List.unmodifiable(lines),
       statuses = Set.unmodifiable(statuses),
       activityCodes = List.unmodifiable(activityCodes),
       accumulators = Map.unmodifiable(accumulators),
       activitySets = Map.unmodifiable(activitySets),
       incomeShares = Map.unmodifiable(incomeShares),
       registeredYears = Map.unmodifiable(registeredYears),
       specialZoneIds = Set.unmodifiable(specialZoneIds);

  /// Required by calculate; resolver-only contexts may omit it.
  final int? minorPerMajor;

  /// Immutable lines in document order.
  final List<LineFacts> lines;

  /// Trusted organization identity.
  final String orgId;

  /// Operation dates.
  final FactDates dates;

  /// Content-defined taxpayer kind.
  final String payerKind;

  /// Most specific jurisdiction version.
  final String jurisdictionId;

  /// Selected regime, or absent.
  final String? regimeCode;

  /// Kind of the particular object/line being resolved.
  final String? objectKind;

  /// Current status facts.
  final Set<String> statuses;

  /// Scheme-qualified activity facts.
  final List<IndustryCode> activityCodes;

  /// Scalar facts keyed by metric, or metric::partyId for person metrics.
  final Map<String, AccumulatorFact> accumulators;

  /// Independently selected activity-set versions.
  final Map<String, ActivitySet> activitySets;

  /// Exact shares keyed by activity-set business key.
  final Map<String, IncomeShare> incomeShares;

  /// Number of elapsed registration periods, supplied by the fact collector.
  /// Period calendar semantics belong to content, not calendar-year guessing.
  final int? firstRegisteredPeriods;

  /// Completed registration years per jurisdiction supplied by the collector.
  final Map<String, int> registeredYears;

  /// Required journal freshness for threshold facts.
  final int requiredWatermark;

  /// Explicit organization special-zone memberships.
  final Set<String> specialZoneIds;

  /// Rebinds the selected temporal facts for a rule without mutating input.
  TaxFacts forResolution({
    required FactDates dates,
    required String jurisdictionId,
    required String? regimeCode,
    required Map<String, ActivitySet> activitySets,
  }) => TaxFacts(
    orgId: orgId,
    minorPerMajor: minorPerMajor,
    lines: lines,
    dates: dates,
    payerKind: payerKind,
    jurisdictionId: jurisdictionId,
    regimeCode: regimeCode,
    objectKind: objectKind,
    statuses: statuses,
    activityCodes: activityCodes,
    accumulators: accumulators,
    activitySets: activitySets,
    incomeShares: incomeShares,
    firstRegisteredPeriods: firstRegisteredPeriods,
    registeredYears: registeredYears,
    requiredWatermark: requiredWatermark,
    specialZoneIds: specialZoneIds,
  );
}

/// Resolver and pure applicability share the same explicit fact contract.
typedef ResolveContext = TaxFacts;
