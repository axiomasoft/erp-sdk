// Diagnostic for D54. Exercises existing P6.1 APIs, not a P6.2 acceptance test.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void main() {
  TaxFacts facts(int share) => TaxFacts(
    orgId: 'org',
    dates: FactDates(docDate: BusinessDate.parse('2026-01-01')),
    payerKind: 'person',
    jurisdictionId: 'zone',
    incomeShares: {
      'activity': IncomeShare(partMinor: share, totalMinor: 100),
    },
  );
  // Restrict the projection to the closed keys in research/31 §3.4.
  // Missing P6.2 fields are equal placeholders in both inputs.
  Map<String, Object?> specifiedSnapshot(TaxFacts f) => {
    'orgId': f.orgId,
    'regimeCode': f.regimeCode,
    'payerKind': f.payerKind,
    'jurisdictionId': f.jurisdictionId,
    'dates': {
      'doc': f.dates.docDate.toString(),
      'shipment': null,
      'payment': null,
      'registration': null,
    },
    'statuses': <String>[],
    'activityCodes': <String>[],
    'lines': <Object?>[],
    'accumulators': <String, Object?>{},
    'requiredWatermark': f.requiredWatermark,
    'minorPerMajor': 100,
  };

  final a = facts(40);
  final b = facts(80);
  final selector = Applicability(
    shareOfIncome: ShareOfIncomeCond(activitySet: 'activity', gtePct: 50),
  );
  final sameProjection =
      CanonicalJson.canonicalize(specifiedSnapshot(a)) ==
      CanonicalJson.canonicalize(specifiedSnapshot(b));
  final differentApplicability =
      selector.evaluate(a).applies != selector.evaluate(b).applies;
  require(sameProjection && differentApplicability, 'Snapshot witness failed');

  final schedule = MarginalSchedule(
    id: 'schedule',
    baseRef: 'base_ytd',
    brackets: [
      const Bracket(id: 'bracket', seq: 0, fromMinor: 0, rateNano: 120000000),
    ],
  );
  final rule = TaxRule(
    id: 'rule',
    ruleKey: 'key',
    taxCode: 'synthetic',
    kind: RuleKind.rate,
    jurisdictionId: 'zone',
    applicability: Applicability(),
    dateBasis: DateBasis.accrual,
    rounding: const Rounding(
      unit: RoundingUnit.minor,
      mode: TaxRoundingMode.halfUp,
      scope: RoundingScope.perDocument,
    ),
    priority: 0,
    legalSourceId: 'illustrative',
    validFrom: BusinessDate.parse('2026-01-01'),
    recordedAt: DateTime.utc(2026),
    schedule: schedule,
    formula: const [BracketApply(scheduleId: 'schedule')],
  );
  final ruleset = TaxRuleset(
    rules: [rule],
    params: {},
    knowledgeAt: DateTime.utc(2026),
    engineVersion: 'diagnostic',
  );
  final instructionCount = [
    rule.valueNano,
    rule.schedule,
    rule.formula,
  ].where((v) => v != null).length;
  require(
    instructionCount == 2 && ruleset.rules.length == 1,
    'BracketApply witness failed',
  );

  final roundingSource = File(
    'packages/axioma_tax/lib/src/domain/rounding.dart',
  ).readAsStringSync();
  final hasApply = RegExp(r'\bapply\s*\(').hasMatch(roundingSource);
  final hasCumulative = RegExp(r'\bapplyCumulative\s*\(')
      .hasMatch(roundingSource);
  require(!hasApply && !hasCumulative, 'Reinspect rounding prerequisite');

  final raw = rateFromNano(10400000000);
  require(
    raw.toRational().denominator != BigInt.one,
    'Raw accumulator witness must be fractional',
  );
  print(
    const JsonEncoder.withIndent('  ').convert({
      'purpose': 'diagnostic only; not GREEN evidence for P6.2',
      'rounding': {
        'applyPresent': hasApply,
        'applyCumulativePresent': hasCumulative,
      },
      'snapshot': {
        'sameSpecifiedProjection': sameProjection,
        'firstApplies': selector.evaluate(a).applies,
        'secondApplies': selector.evaluate(b).applies,
        'omittedField': 'incomeShares',
      },
      'bracketApply': {
        'acceptedByCurrentRuleset': true,
        'nonNullInstructionFields': instructionCount,
        'specifiedExclusiveCount': 1,
      },
      'rawAccumulator': {
        'requiredExample': raw.toString(),
        'representableAsIntegerMinor': false,
        'currentField': 'AccumulatorFact.valueMinor: int',
      },
    }),
  );
}
