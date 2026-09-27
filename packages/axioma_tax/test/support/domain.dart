import 'dart:typed_data';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

final class TestClock implements Clock {
  DateTime now = DateTime.utc(2026, 6);
  @override
  DateTime nowUtc() => now;
  @override
  BusinessDate todayInOffset(Duration offset) =>
      BusinessDate.ofUtc(now.add(offset));
}

final class TestIds implements UlidGenerator {
  int counter = 0;
  @override
  Ulid next() {
    final bytes = Uint8List(16);
    ByteData.sublistView(bytes).setUint64(8, ++counter);
    return Ulid.fromBytes(bytes);
  }
}

const dates = FactDates(docDate: BusinessDate(2026, 1, 5));
const rounding = Rounding(
  unit: RoundingUnit.minor,
  mode: TaxRoundingMode.halfEven,
  scope: RoundingScope.perDocument,
);
final jurisdictions = JurisdictionIndex([
  Jurisdiction(id: 'country', path: 'xx', kind: 'country'),
  Jurisdiction(id: 'region', path: 'xx/01', kind: 'region'),
  Jurisdiction(id: 'town', path: 'xx/01/02', kind: 'municipality'),
  Jurisdiction(id: 'zone', path: 'xx/z1', kind: 'special_zone'),
  Jurisdiction(id: 'zone2', path: 'xx/z2', kind: 'special_zone'),
]);
TaxFacts facts({
  String org = 'org',
  String payer = 'ip',
  Iterable<String> statuses = const [],
  String? objectKind,
  Iterable<String> zones = const [],
  Map<String, AccumulatorFact> accumulators = const {},
  Map<String, ActivitySet> activitySets = const {},
  Iterable<IndustryCode> codes = const [],
  Map<String, IncomeShare> shares = const {},
  int? periods,
  Map<String, int> years = const {},
  int watermark = 0,
}) => TaxFacts(
  orgId: org,
  dates: dates,
  payerKind: payer,
  jurisdictionId: 'town',
  statuses: statuses,
  objectKind: objectKind,
  specialZoneIds: zones,
  accumulators: accumulators,
  activitySets: activitySets,
  activityCodes: codes,
  incomeShares: shares,
  firstRegisteredPeriods: periods,
  registeredYears: years,
  requiredWatermark: watermark,
);
TaxRule rule(
  String id, {
  String key = 'rate',
  String jurisdiction = 'country',
  String? from,
  String? to,
  DateBasis basis = DateBasis.accrual,
  int value = 100,
  int priority = 0,
  Applicability? applicability,
  RateSchedule? schedule,
  Formula? formula,
  DateTime? recorded,
  String? replacedBy,
  DateTime? retired,
  String? regime,
}) => TaxRule(
  id: id,
  ruleKey: key,
  taxCode: 'test',
  kind: RuleKind.rate,
  jurisdictionId: jurisdiction,
  applicability: applicability ?? Applicability(),
  dateBasis: basis,
  rounding: rounding,
  priority: priority,
  legalSourceId: 'law',
  validFrom: BusinessDate.parse(from ?? '2025-01-01'),
  validTo: to == null ? null : BusinessDate.parse(to),
  recordedAt: recorded ?? DateTime.utc(2025),
  valueNano: schedule == null && formula == null ? value : null,
  schedule: schedule,
  formula: formula,
  supersededById: replacedBy,
  supersededAt: retired,
  regimeCode: regime,
);

final class MemoryPort implements TaxRuleReadPort {
  MemoryPort(this.rules);
  List<TaxRule> rules;
  int reads = 0;
  Map<int, Map<String, TaxParameter>> parameters = {};
  Map<String, Map<String, ActivitySet>> sets = {};
  Future<void> Function()? beforeReturn;
  @override
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) async {
    reads++;
    final result = CandidateSet(
      fingerprint: fingerprint,
      knowledgeAt: knowledgeAt ?? observedAt,
      rules: rules,
      jurisdictions: jurisdictions,
      activitySets: sets,
      parameters: parameters,
    );
    await beforeReturn?.call();
    return result;
  }
}

TaxRuleResolver resolver(MemoryPort port, {RulesetCache? cache}) =>
    TaxRuleResolver(
      port: port,
      cache: cache ?? LruRulesetCache(),
      engineVersion: 'test',
      clock: TestClock(),
    );
Future<TaxRuleset> resolve(
  TaxRuleResolver r, {
  TaxFacts? context,
  FactDates? on,
  DateTime? knowledgeAt,
  String? regime,
}) => r.resolve(
  dates: on ?? dates,
  jurisdictionId: 'town',
  context: context ?? facts(),
  knowledgeAt: knowledgeAt,
  regimeCode: regime,
);
