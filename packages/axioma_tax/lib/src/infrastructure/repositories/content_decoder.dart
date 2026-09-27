import 'dart:convert';

import 'package:axioma_tax/src/domain/model/applicability.dart';
import 'package:axioma_tax/src/domain/model/formula.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_tax/src/domain/rounding.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Invalid content is rejected before it enters a domain snapshot.
final class TaxContentError extends FormatException {
  /// Creates a controlled content diagnostic.
  const TaxContentError(super.message);
}

/// Closed JSON object reader; no coercion or unknown fields.
Map<String, Object?> contentObject(Object? input, Set<String> keys) {
  final value = input is String ? jsonDecode(input) : input;
  if (value is! Map<String, Object?> ||
      value.keys.any((k) => !keys.contains(k))) {
    throw const TaxContentError('Unexpected content object or field');
  }
  return value;
}

/// Reads a required string without accepting empty identifiers.
String contentString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! String || result.isEmpty) {
    throw TaxContentError('Expected string: $key');
  }
  return result;
}

/// Reads an exact integer; fractional JSON numbers are rejected.
int contentInt(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! int) throw TaxContentError('Expected integer: $key');
  return result;
}

/// Optional scalar, still type-checked when present.
T? optionalContent<T>(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! T) throw TaxContentError('Unexpected type: $key');
  return result as T;
}

List<String>? _strings(Map<String, Object?> value, String key) {
  final v = value[key];
  if (v == null) return null;
  if (v is! List<Object?> || v.any((x) => x is! String || x.isEmpty)) {
    throw TaxContentError('Expected strings: $key');
  }
  return v.cast<String>();
}

/// Decodes every typed selector; non-null predicate is forbidden in v1.
Applicability decodeApplicability(Object? input) {
  final v = contentObject(input, {
    'payer_kind',
    'regime',
    'activity_in_set',
    'status_required',
    'status_absent',
    'share_of_income',
    'first_registered',
    'registered_in',
    'threshold',
    'object_kind',
    'predicate',
  });
  if (v['predicate'] != null) {
    throw const TaxContentError('predicate is not supported');
  }
  final share = v['share_of_income'] == null
      ? null
      : contentObject(v['share_of_income'], {'activity_set', 'gte_pct'});
  final first = v['first_registered'] == null
      ? null
      : contentObject(v['first_registered'], {'within_periods'});
  final registered = v['registered_in'] == null
      ? null
      : contentObject(v['registered_in'], {'jurisdiction', 'min_years'});
  final threshold = v['threshold'] == null
      ? null
      : contentObject(v['threshold'], {'metric', 'lt_minor', 'gte_minor'});
  return Applicability(
    payerKind: _strings(v, 'payer_kind'),
    regime: _strings(v, 'regime'),
    activityInSet: optionalContent<String>(v, 'activity_in_set'),
    statusRequired: _strings(v, 'status_required'),
    statusAbsent: _strings(v, 'status_absent'),
    objectKind: optionalContent<String>(v, 'object_kind'),
    shareOfIncome: share == null
        ? null
        : ShareOfIncomeCond(
            activitySet: contentString(share, 'activity_set'),
            gtePct: contentInt(share, 'gte_pct'),
          ),
    firstRegistered: first == null
        ? null
        : FirstRegisteredCond(
            withinPeriods: contentInt(first, 'within_periods'),
          ),
    registeredIn: registered == null
        ? null
        : RegisteredInCond(
            jurisdiction: contentString(registered, 'jurisdiction'),
            minYears: contentInt(registered, 'min_years'),
          ),
    threshold: threshold == null
        ? null
        : ThresholdCond(
            metric: contentString(threshold, 'metric'),
            ltMinor: optionalContent<int>(threshold, 'lt_minor'),
            gteMinor: optionalContent<int>(threshold, 'gte_minor'),
          ),
  );
}

/// Decodes neutral rounding metadata without implementing arithmetic.
Rounding decodeRounding(Object? input) {
  final v = contentObject(input, {'unit', 'mode', 'scope'});
  return Rounding(
    unit: switch (v['unit']) {
      'major' => RoundingUnit.major,
      'minor' => RoundingUnit.minor,
      _ => throw const TaxContentError('Invalid rounding unit'),
    },
    mode: switch (v['mode']) {
      'half_up' => TaxRoundingMode.halfUp,
      'half_even' => TaxRoundingMode.halfEven,
      _ => throw const TaxContentError('Invalid rounding mode'),
    },
    scope: switch (v['scope']) {
      'per_document' => RoundingScope.perDocument,
      'per_line' => RoundingScope.perLine,
      'per_payer_period' => RoundingScope.perPayerPeriod,
      _ => throw const TaxContentError('Invalid rounding scope'),
    },
  );
}

/// Decodes a finite sequence of closed instructions.
Formula? decodeFormula(Object? input) {
  if (input == null) return null;
  final values = input is String ? jsonDecode(input) : input;
  if (values is! List<Object?>) {
    throw const TaxContentError('Formula must be a list');
  }
  return List.unmodifiable(
    values.map((value) {
      if (value is! Map<String, Object?>) {
        throw const TaxContentError('Invalid formula step');
      }
      final kind = contentString(value, 'kind');
      final keys = switch (kind) {
        'percent_of_base' || 'compound_on_previous' => {'kind', 'rate_nano'},
        'fixed_per_unit' => {'kind', 'amount_minor', 'unit_ref'},
        'bracket_apply' => {'kind', 'schedule_id'},
        'subtract_deduction' => {'kind', 'deduction_ref'},
        'min_cap' || 'max_cap' || 'multiply_param' => {'kind', 'param_ref'},
        _ => throw TaxContentError('Unknown instruction: $kind'),
      };
      final v = contentObject(value, keys);
      return switch (kind) {
        'percent_of_base' => PercentOfBase(
          rateNano: contentInt(v, 'rate_nano'),
        ),
        'compound_on_previous' => CompoundOnPrevious(
          rateNano: contentInt(v, 'rate_nano'),
        ),
        'fixed_per_unit' => FixedPerUnit(
          amountMinor: contentInt(v, 'amount_minor'),
          unitRef: contentString(v, 'unit_ref'),
        ),
        'bracket_apply' => BracketApply(
          scheduleId: contentString(v, 'schedule_id'),
        ),
        'subtract_deduction' => SubtractDeduction(
          deductionRef: contentString(v, 'deduction_ref'),
        ),
        'min_cap' => MinCap(paramRef: contentString(v, 'param_ref')),
        'max_cap' => MaxCap(paramRef: contentString(v, 'param_ref')),
        'multiply_param' => MultiplyParam(
          paramRef: contentString(v, 'param_ref'),
        ),
        _ => throw TaxContentError('Unknown instruction: $kind'),
      };
    }),
  );
}

/// Domain mapping for one persisted rule version.
TaxRule decodeTaxRule(Map<String, Object?> v, {RateSchedule? schedule}) =>
    TaxRule(
      id: contentString(v, 'id'),
      ruleKey: contentString(v, 'rule_key'),
      taxCode: contentString(v, 'tax_code'),
      regimeCode: optionalContent<String>(v, 'regime_code'),
      kind: switch (v['rule_kind']) {
        'rate' => RuleKind.rate,
        'threshold' => RuleKind.threshold,
        'exemption' => RuleKind.exemption,
        'min_tax' => RuleKind.minTax,
        'coefficient' => RuleKind.coefficient,
        'deduction' => RuleKind.deduction,
        'base_rule' => RuleKind.baseRule,
        'deadline' => RuleKind.deadline,
        _ => throw const TaxContentError('Invalid rule kind'),
      },
      jurisdictionId: contentString(v, 'jurisdiction_id'),
      applicability: decodeApplicability(v['applicability']),
      dateBasis: switch (v['date_basis']) {
        'accrual' => DateBasis.accrual,
        'cash' => DateBasis.cash,
        'payment_due' => DateBasis.paymentDue,
        'registration' => DateBasis.registration,
        _ => throw const TaxContentError('Invalid date basis'),
      },
      valueNano: optionalContent<int>(v, 'value_nano'),
      schedule: schedule,
      formula: decodeFormula(v['formula']),
      rounding: decodeRounding(v['rounding']),
      priority: contentInt(v, 'priority'),
      legalSourceId: contentString(v, 'legal_source_id'),
      contentPackageId: optionalContent<String>(v, 'content_package_id'),
      freezeUntil: v['freeze_until'] == null
          ? null
          : BusinessDate.parse(contentString(v, 'freeze_until')),
      validFrom: BusinessDate.parse(contentString(v, 'valid_from')),
      validTo: v['valid_to'] == null
          ? null
          : BusinessDate.parse(contentString(v, 'valid_to')),
      recordedAt: DateTime.fromMicrosecondsSinceEpoch(
        contentInt(v, 'recorded_at'),
        isUtc: true,
      ),
      supersededById: optionalContent<String>(v, 'superseded_by_id'),
      supersededAt: v['superseded_at'] == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(
              contentInt(v, 'superseded_at'),
              isUtc: true,
            ),
    );
