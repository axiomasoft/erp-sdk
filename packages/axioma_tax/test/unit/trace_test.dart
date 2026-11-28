import 'dart:math';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import '../support/calculation.dart';

void main() {
  group('trace', () {
    test(
      'N1: 500 repeatable inputs preserve results, hashes and original facts',
      () {
        final random = Random(6202);
        for (var i = 0; i < 500; i++) {
          final f = input(
            [line(random.nextInt(3000), quantity: '1.50')],
            accumulators: {'base': acc('base', random.nextInt(2000))},
          );
          final r = rules([
            calcRule(schedule: schedule(i.isEven ? 'marginal' : 'switch')),
          ]);
          final a = calculate(ruleset: r, facts: f);
          final b = calculate(ruleset: r, facts: f);
          expect(a.amountsPerTax, b.amountsPerTax);
          expect(a.trace.traceHash, b.trace.traceHash);
          expect(
            canonicalFactsHash(taxFactsFromSnapshot(factsSnapshot(f))),
            canonicalFactsHash(f),
          );
          expect(a.appliedRuleVersionIds, {'rule'});
        }
      },
    );
    test(
      'N2: maps/sets canonicalize, line order stays meaningful, '
      'Decimal normalizes',
      () {
        final a = input(
          [line(1, quantity: '1.50')],
          statuses: ['b', 'a'],
          years: {'b': 2, 'a': 1},
        );
        final b = input(
          [line(1, quantity: '1.5')],
          statuses: ['a', 'b'],
          years: {'a': 1, 'b': 2},
        );
        expect(canonicalFactsHash(a), canonicalFactsHash(b));
        expect(
          canonicalFactsHash(input([line(1), line(2)])),
          isNot(canonicalFactsHash(input([line(2), line(1)]))),
        );
      },
    );
    test(
      'full snapshot survives all applicability inputs and hashes '
      'their changes',
      () {
        final set = ActivitySet(
          id: 'v1',
          setKey: 'eligible',
          items: [const ActivitySetItem(scheme: 's', codePrefix: '10.')],
        );
        final f = input(
          [line(10, party: 'A', quantity: '2.50')],
          shares: {'eligible': IncomeShare(partMinor: 80, totalMinor: 100)},
          years: {'zone': 5},
          periods: 2,
          codes: [const IndustryCode(scheme: 's', code: '10.2')],
          sets: {'eligible': set},
          objectKind: 'room',
          zones: ['special'],
          dates: const FactDates(
            docDate: BusinessDate(2026, 1, 5),
            paymentDueDate: BusinessDate(2026, 2, 5),
          ),
        );
        final snapshot = factsSnapshot(f);
        expect(factsSnapshot(taxFactsFromSnapshot(snapshot)), snapshot);
        for (final field in [
          'incomeShares',
          'registeredYears',
          'activitySets',
          'objectKind',
          'specialZoneIds',
          'dates',
          'minorPerMajor',
        ]) {
          final changed = Map<String, Object?>.of(snapshot)..[field] = null;
          expect(
            sha256Hex(CanonicalJson.canonicalBytes(changed)),
            isNot(canonicalFactsHash(f)),
          );
        }
        expect(
          () => taxFactsFromSnapshot({...snapshot, 'unexpected': 1}),
          throwsFormatException,
        );
      },
    );
    test(
      'steps contain ten keys including nulls; metadata is excluded from hash',
      () {
        final result = calculate(
          ruleset: rules([calcRule()]),
          facts: input([line(100)]),
        );
        final t = result.trace;
        expect(
          t.traceHash,
          '89223b029be34c48afd1633351a97072762c0c497cf2e1066ca0b7b9d099d2f5',
        );
        expect(t.steps.first.toJson(), {
          'seq': 0,
          'taxCode': 'test',
          'ruleVersionId': 'rule',
          'stepKind': 'rate',
          'baseMinor': 100,
          'rateNano': 120000000,
          'resultMinor': 12,
          'bracketId': null,
          'note': 'applicability:',
          'legalSourceId': 'law',
        });
        expect(t.steps.last.toJson().keys, hasLength(10));
        expect(
          EvaluationTrace(
            steps: t.steps,
            engineVersion: 'other',
            rulesetKnowledgeAt: DateTime.utc(2000),
            factsHash: 'other',
          ).traceHash,
          t.traceHash,
        );
        expect(t.steps.clear, throwsUnsupportedError);
        expect(result.amountsPerTax.clear, throwsUnsupportedError);
      },
    );
  });
}
