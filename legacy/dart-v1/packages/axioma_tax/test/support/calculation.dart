import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

TaxRule calcRule({
  String id = 'rule',
  String key = 'rule',
  String tax = 'test',
  int? rate = 120000000,
  RateSchedule? schedule,
  Formula? formula,
  RoundingScope scope = RoundingScope.perDocument,
  RoundingUnit unit = RoundingUnit.minor,
  TaxRoundingMode mode = TaxRoundingMode.halfUp,
  Applicability? applicability,
}) => TaxRule(
  id: id,
  ruleKey: key,
  taxCode: tax,
  kind: RuleKind.rate,
  jurisdictionId: 'zone',
  applicability: applicability ?? Applicability(),
  dateBasis: DateBasis.accrual,
  rounding: Rounding(unit: unit, mode: mode, scope: scope),
  priority: 0,
  legalSourceId: 'law',
  validFrom: const BusinessDate(2025, 1, 1),
  recordedAt: DateTime.utc(2025),
  valueNano: schedule == null && formula == null ? rate : null,
  schedule: schedule,
  formula: formula,
);
TaxRuleset rules(
  Iterable<TaxRule> r, {
  Map<String, int> params = const {},
  Iterable<String>? nanoParams,
}) => TaxRuleset(
  rules: r,
  params: params,
  nanoParams: nanoParams,
  knowledgeAt: DateTime.utc(2026),
  engineVersion: 'test',
);
RateSchedule schedule(
  String kind, {
  int edge = 1000,
  int low = 120000000,
  int high = 210000000,
}) {
  final bs = [
    Bracket(id: 'b0', seq: 0, fromMinor: 0, toMinor: edge, rateNano: low),
    Bracket(id: 'b1', seq: 1, fromMinor: edge, rateNano: high),
  ];
  return switch (kind) {
    'switch' => SwitchSchedule(id: 's', baseRef: 'base', brackets: bs),
    'split' => SplitBaseSchedule(id: 's', baseRef: 'base', brackets: bs),
    _ => MarginalSchedule(id: 's', baseRef: 'base', brackets: bs),
  };
}

LineFacts line(
  int amount, {
  String id = 'l',
  String? party,
  String currency = 'RUB',
  String? quantity,
}) => LineFacts(
  lineId: id,
  amount: Money(amount, currency),
  partyId: party,
  quantity: quantity == null ? null : Decimal.parse(quantity),
);
AccumulatorFact acc(
  String key,
  int value, {
  String? party,
  int watermark = 5,
  String? raw,
}) => AccumulatorFact(
  metricKey: key,
  valueMinor: value,
  partyId: party,
  sourceWatermark: watermark,
  rawDecimal: raw,
);
TaxFacts input(
  Iterable<LineFacts> lines, {
  Map<String, AccumulatorFact> accumulators = const {},
  int watermark = 5,
  int factor = 100,
  String org = 'org',
  Iterable<String> statuses = const [],
  Map<String, IncomeShare> shares = const {},
  Map<String, int> years = const {},
  Iterable<IndustryCode> codes = const [],
  Map<String, ActivitySet> sets = const {},
  int? periods,
  String? objectKind,
  Iterable<String> zones = const [],
  FactDates? dates,
}) => TaxFacts(
  orgId: org,
  dates: dates ?? const FactDates(docDate: BusinessDate(2026, 1, 5)),
  payerKind: 'person',
  jurisdictionId: 'zone',
  lines: lines,
  accumulators: accumulators,
  requiredWatermark: watermark,
  minorPerMajor: factor,
  statuses: statuses,
  incomeShares: shares,
  registeredYears: years,
  activityCodes: codes,
  activitySets: sets,
  firstRegisteredPeriods: periods,
  objectKind: objectKind,
  specialZoneIds: zones,
);
