import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../support/calculation.dart';

PayerPosting posting(
  int position,
  List<PayerMetricDelta> deltas, {
  String org = 'org',
  BusinessDate date = const BusinessDate(2026, 6, 1),
}) => PayerPosting(
  position: position,
  orgId: org,
  effectiveDate: date,
  deltas: deltas,
);

void main() {
  group('payer_state', () {
    test('exact raw, duplicate deltas, retro catch-up and stale facts', () {
      var state = PayerState.empty('org').applyPosting(
        posting(1, [
          PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: '10.4'),
          PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: '10.4'),
          PayerMetricDelta(metricKey: 'test.emitted_ytd', valueMinor: 21),
          PayerMetricDelta(metricKey: 'income_ytd.test', valueMinor: 100),
        ]),
      );
      const keys = {'test.raw_ytd', 'test.emitted_ytd', 'income_ytd.test'};
      final oldFacts = state.facts(periodYear: 2026, keys: keys);
      state = state.applyPosting(
        posting(4, [
          PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: '5'),
        ], date: const BusinessDate(2026, 1, 1)),
      );
      expect(state.requiredWatermark(periodYear: 2026, keys: keys), 4);
      final rs = rules([
        calcRule(rate: 100000000, scope: RoundingScope.perPayerPeriod),
      ]);
      expect(
        () => calculate(
          ruleset: rs,
          facts: input([line(104)], accumulators: oldFacts, watermark: 4),
        ),
        throwsA(isA<StaleAccumulatorError>()),
      );
      final refreshed = state.facts(periodYear: 2026, keys: keys);
      expect(refreshed.values.map((f) => f.sourceWatermark), everyElement(4));
      final result = calculate(
        ruleset: rs,
        facts: input([line(104)], accumulators: refreshed, watermark: 4),
      );
      expect(result.amountsPerTax['test']!.amountMinor, 15);
      expect(oldFacts['test.raw_ytd']!.rawDecimal, '20.8');
      expect(
        state.metrics.values
            .singleWhere((m) => m.metricKey == 'test.raw_ytd')
            .asOf,
        const BusinessDate(2026, 6, 1),
      );
      state = state.applyPosting(
        posting(5, [
          PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: '10.4'),
          PayerMetricDelta(metricKey: 'test.emitted_ytd', valueMinor: 15),
        ]),
      );
      final after = state.facts(periodYear: 2026, keys: keys);
      expect(after['test.raw_ytd']!.rawDecimal, '36.2');
      expect(after['test.emitted_ytd']!.valueMinor, 36);
    });

    test('year/person isolation, unrelated events and arbitrary precision', () {
      var state = PayerState.empty('org').applyPosting(
        posting(1, [
          PayerMetricDelta.raw(
            metricKey: 'x.raw_ytd',
            rawDecimal: '0.000000000000000000000000001',
          ),
          PayerMetricDelta(
            metricKey: 'employee_base_ytd',
            partyId: 'a',
            valueMinor: 10,
          ),
          PayerMetricDelta(
            metricKey: 'employee_base_ytd',
            partyId: 'b',
            valueMinor: 20,
          ),
        ]),
      );
      state = state.applyPosting(
        posting(2, [
          PayerMetricDelta(
            metricKey: 'employee_base_ytd',
            partyId: 'a',
            valueMinor: 99,
          ),
        ], date: const BusinessDate(2025, 12, 31)),
      );
      state = state.applyPosting(posting(3, []));
      expect(state.watermark, 3);
      expect(
        state.requiredWatermark(
          periodYear: 2026,
          keys: {'employee_base_ytd::a'},
        ),
        1,
      );
      final facts = state.facts(
        periodYear: 2026,
        keys: {
          'employee_base_ytd::a',
          'employee_base_ytd::b',
          'x.raw_ytd',
          'missing',
        },
      );
      expect(facts.length, 3);
      expect(facts['employee_base_ytd::a']!.valueMinor, 10);
      expect(facts['employee_base_ytd::b']!.valueMinor, 20);
      expect(facts['x.raw_ytd']!.rawDecimal, '0.000000000000000000000000001');
      expect(facts.values.map((f) => f.sourceWatermark), everyElement(3));
      expect(PayerState.fromJson(state.toJson()).toJson(), state.toJson());
    });

    test('reversal is a fold, including negative and zero base', () {
      final state = PayerState.rebuild('org', [
        posting(1, [PayerMetricDelta(metricKey: 'base', valueMinor: 10)]),
        posting(2, [PayerMetricDelta(metricKey: 'base', valueMinor: -10)]),
        posting(3, [PayerMetricDelta(metricKey: 'base', valueMinor: -1)]),
      ]);
      expect(state.metrics.values.single.valueMinor, -1);
      expect(
        () => calculate(
          ruleset: rules([calcRule(schedule: schedule('marginal'))]),
          facts: input(
            [line(1)],
            accumulators: state.facts(periodYear: 2026, keys: {'base'}),
            watermark: 3,
          ),
        ),
        throwsA(isA<ScheduleDomainError>()),
      );
    });

    test(
      'invalid payload, foreign org, ordering and overflow fail atomically',
      () {
        expect(
          () => PayerMetricDelta(metricKey: 'x.raw_ytd', valueMinor: 10),
          throwsArgumentError,
        );
        expect(
          () =>
              PayerMetricDelta.raw(metricKey: 'income_ytd', rawDecimal: '10.2'),
          throwsArgumentError,
        );
        expect(
          () => PayerMetricDelta(metricKey: 'metric::party', valueMinor: 1),
          throwsArgumentError,
        );
        expect(
          () => PayerPosting.fromJson(1, {
            ...posting(1, []).toJson(),
            'position': 9,
          }),
          throwsFormatException,
        );
        final state = PayerState.empty('org').applyPosting(
          posting(1, [
            PayerMetricDelta(metricKey: 'base', valueMinor: 0x7fffffffffffffff),
          ]),
        );
        expect(
          () => state.applyPosting(
            posting(2, [
              PayerMetricDelta.raw(metricKey: 'x.raw_ytd', rawDecimal: '0.1'),
              PayerMetricDelta(metricKey: 'base', valueMinor: 1),
            ]),
          ),
          throwsA(isA<MoneyOverflowError>()),
        );
        expect(state.metrics.length, 1);
        expect(state.watermark, 1);
        expect(
          () => state.applyPosting(posting(1, [], org: 'foreign')),
          throwsArgumentError,
        );
        expect(
          () => PayerState.rebuild('org', [posting(3, []), posting(2, [])]),
          throwsStateError,
        );
        expect(state.metrics.clear, throwsUnsupportedError);
      },
    );
  });
}
