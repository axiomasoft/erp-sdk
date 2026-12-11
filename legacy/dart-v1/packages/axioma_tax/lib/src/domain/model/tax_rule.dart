import 'package:axioma_tax/src/domain/model/applicability.dart';
import 'package:axioma_tax/src/domain/model/formula.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/rounding.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Neutral instruction kinds; tax identities and values remain content.
enum RuleKind {
  /// Rate instruction.
  rate,

  /// Threshold instruction.
  threshold,

  /// Exemption instruction.
  exemption,

  /// Minimum-tax instruction.
  minTax,

  /// Coefficient instruction.
  coefficient,

  /// Deduction instruction.
  deduction,

  /// Base selection instruction.
  baseRule,

  /// Deadline instruction.
  deadline,
}

/// Each rule independently chooses its valid-time date.
enum DateBasis {
  /// Accrual/shipment.
  accrual,

  /// Cash receipt.
  cash,

  /// Obligation due date.
  paymentDue,

  /// Payer registration.
  registration,
}

/// Immutable rule version; lineage and surrogate identity are distinct.
final class TaxRule {
  /// Rejects absent legal provenance and invalid validity boundaries.
  TaxRule({
    required this.id,
    required this.ruleKey,
    required this.taxCode,
    required this.kind,
    required this.jurisdictionId,
    required this.applicability,
    required this.dateBasis,
    required this.rounding,
    required this.priority,
    required this.legalSourceId,
    required this.validFrom,
    required DateTime recordedAt,
    this.regimeCode,
    this.valueNano,
    this.schedule,
    Formula? formula,
    this.freezeUntil,
    this.contentPackageId,
    this.validTo,
    this.supersededById,
    DateTime? supersededAt,
  }) : recordedAt = recordedAt.toUtc(),
       supersededAt = supersededAt?.toUtc(),
       formula = formula == null ? null : List.unmodifiable(formula) {
    for (final value in [id, ruleKey, taxCode, jurisdictionId, legalSourceId]) {
      if (value.trim().isEmpty) {
        throw ArgumentError('Rule identity/legal source required');
      }
    }
    BusinessDate.parse(validFrom.toString());
    if (validTo != null) {
      BusinessDate.parse(validTo.toString());
      if (validFrom.compareTo(validTo!) >= 0) {
        throw ArgumentError('Empty valid interval');
      }
    }
    if ((supersededById == null) != (supersededAt == null) ||
        (supersededAt != null && !supersededAt.isAfter(recordedAt))) {
      throw ArgumentError('Invalid knowledge interval');
    }
  }

  /// Surrogate version identity.
  final String id;

  /// Stable business key.
  final String ruleKey;

  /// Content tax identity.
  final String taxCode;

  /// Optional content regime identity.
  final String? regimeCode;

  /// Neutral instruction kind.
  final RuleKind kind;

  /// Jurisdiction version reference.
  final String jurisdictionId;

  /// Typed content predicate.
  final Applicability applicability;

  /// Date to use for this rule's valid interval.
  final DateBasis dateBasis;

  /// Optional integer scalar in nano units.
  final int? valueNano;

  /// Optional immutable schedule version.
  final RateSchedule? schedule;

  /// Optional linear instruction sequence.
  final Formula? formula;

  /// Per-rule rounding metadata.
  final Rounding rounding;

  /// Priority among equally specific candidates.
  final int priority;

  /// Required legal anchor.
  final String legalSourceId;

  /// Content guarantee, not a calculation branch.
  final BusinessDate? freezeUntil;

  /// Delivery provenance.
  final String? contentPackageId;

  /// Inclusive valid boundary.
  final BusinessDate validFrom;

  /// Exclusive valid boundary, or unbounded.
  final BusinessDate? validTo;

  /// Knowledge recording instant.
  final DateTime recordedAt;

  /// Replacing version, when retired.
  final String? supersededById;

  /// Replacing version's recording instant.
  final DateTime? supersededAt;

  /// Tests both half-open time dimensions.
  bool visible(BusinessDate date, DateTime? knowledgeAt) =>
      date.compareTo(validFrom) >= 0 &&
      (validTo == null || date.compareTo(validTo!) < 0) &&
      (knowledgeAt == null
          ? supersededById == null
          : !recordedAt.isAfter(knowledgeAt) &&
                (supersededAt == null || supersededAt!.isAfter(knowledgeAt)));

  /// Returns the same version with its schedule parameters materialized.
  TaxRule withSchedule(RateSchedule? value) => TaxRule(
    id: id,
    ruleKey: ruleKey,
    taxCode: taxCode,
    regimeCode: regimeCode,
    kind: kind,
    jurisdictionId: jurisdictionId,
    applicability: applicability,
    dateBasis: dateBasis,
    valueNano: valueNano,
    schedule: value,
    formula: formula,
    rounding: rounding,
    priority: priority,
    legalSourceId: legalSourceId,
    freezeUntil: freezeUntil,
    contentPackageId: contentPackageId,
    validFrom: validFrom,
    validTo: validTo,
    recordedAt: recordedAt,
    supersededById: supersededById,
    supersededAt: supersededAt,
  );

  /// Canonical content and temporal provenance; only surrogate id may be
  /// omitted.
  Map<String, Object?> toJson({bool includeId = true}) => {
    if (includeId) 'id': id,
    'rule_key': ruleKey,
    'tax_code': taxCode,
    'regime_code': regimeCode,
    'rule_kind': kind.name,
    'jurisdiction_id': jurisdictionId,
    'applicability': applicability.toJson(),
    'date_basis': dateBasis.name,
    'value_nano': valueNano,
    'schedule': schedule?.toJson(),
    'formula': formula?.map((s) => s.toJson()).toList(),
    'rounding': rounding.toJson(),
    'priority': priority,
    'legal_source_id': legalSourceId,
    'freeze_until': freezeUntil?.toString(),
    'content_package_id': contentPackageId,
    'valid_from': validFrom.toString(),
    'valid_to': validTo?.toString(),
    'recorded_at': recordedAt.microsecondsSinceEpoch,
    'superseded_by_id': supersededById,
    'superseded_at': supersededAt?.microsecondsSinceEpoch,
  };
}
