// Run with `dart run packages/axioma_tax/bin/bench_resolver.dart`.
// Measures the complete warm resolver, including applicability and snapshot
// hashing. A synthetic 5,000-rule in-memory corpus retains unrelated
// candidates; this is not a cold database/I/O benchmark or production tax data.
import 'dart:convert';
import 'dart:io';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

final class _Clock implements Clock {
  @override
  DateTime nowUtc() => DateTime.utc(2026, 6);
  @override
  BusinessDate todayInOffset(Duration offset) => const BusinessDate(2026, 6, 1);
}

final class _Corpus implements TaxRuleReadPort {
  _Corpus()
    : rules = [
        for (var i = 0; i < 5000; i++)
          TaxRule(
            id: 'v$i',
            ruleKey: i < 75 ? 'family${i % 25}' : 'unused$i',
            taxCode: 'synthetic',
            kind: RuleKind.rate,
            jurisdictionId: i < 25
                ? 'country'
                : i < 50
                ? 'region'
                : i < 75
                ? 'town'
                : 'remote',
            applicability: Applicability(payerKind: ['synthetic']),
            dateBasis: DateBasis.accrual,
            valueNano: 100 + i,
            rounding: const Rounding(
              unit: RoundingUnit.minor,
              mode: TaxRoundingMode.halfEven,
              scope: RoundingScope.perLine,
            ),
            priority: 0,
            legalSourceId: 'synthetic-law',
            validFrom: const BusinessDate(2025, 1, 1),
            recordedAt: DateTime.utc(2025),
          ),
      ];
  final List<TaxRule> rules;
  int reads = 0;
  final jurisdictions = JurisdictionIndex([
    Jurisdiction(id: 'country', path: 'xx', kind: 'country'),
    Jurisdiction(id: 'region', path: 'xx/r', kind: 'region'),
    Jurisdiction(id: 'town', path: 'xx/r/t', kind: 'municipality'),
    Jurisdiction(id: 'remote', path: 'yy', kind: 'country'),
  ]);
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
    return CandidateSet(
      fingerprint: fingerprint,
      knowledgeAt: knowledgeAt ?? observedAt,
      rules: rules,
      jurisdictions: jurisdictions,
      activitySets: const {},
      parameters: const {},
    );
  }
}

Future<void> main() async {
  final port = _Corpus();
  final resolver = TaxRuleResolver(
    port: port,
    cache: LruRulesetCache(),
    engineVersion: 'P6.1-benchmark',
    clock: _Clock(),
  );
  const dates = FactDates(docDate: BusinessDate(2026, 6, 1));
  final context = TaxFacts(
    orgId: 'bench-org',
    dates: dates,
    payerKind: 'synthetic',
    jurisdictionId: 'town',
  );
  Future<TaxRuleset> run() =>
      resolver.resolve(dates: dates, jurisdictionId: 'town', context: context);
  for (var i = 0; i < 300; i++) {
    await run();
  }
  final samples = <double>[];
  for (var repetition = 0; repetition < 3; repetition++) {
    final elapsed = <int>[];
    for (var i = 0; i < 3000; i++) {
      final timer = Stopwatch()..start();
      final result = await run();
      timer.stop();
      if (result.rules.length != 25) {
        throw StateError('Invalid benchmark fixture');
      }
      elapsed.add(timer.elapsedMicroseconds);
    }
    elapsed.sort();
    samples.add(elapsed[(elapsed.length * 0.99).ceil() - 1] / 1000);
  }
  if (port.reads != 1) throw StateError('Expected a warm candidate cache');
  stdout.writeln(
    jsonEncode({
      'corpus_rules': port.rules.length,
      'jurisdiction_depth': 3,
      'winners_per_line': 25,
      'samples_per_run': 3000,
      'runs': 3,
      'p99_ms': samples,
      'read_port_calls': port.reads,
      'scope':
          'warm resolver including ruleset hash; synthetic corpus, no database I/O',
      'pass': samples.every((v) => v < 10),
    }),
  );
  if (samples.any((v) => v >= 10)) {
    throw StateError('Warm resolver exceeds 10ms p99');
  }
}
