import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';
import '../support/calculation.dart';

void main() {
  test(
    'exact 10.4 is captured before trace floor without changing trace hash',
    () {
      final result = calculate(
        ruleset: rules([calcRule(rate: 100000000)]),
        facts: input([line(104)]),
      );
      final emission = result.emissions!.single;
      expect(emission.rawDecimal, '10.4');
      expect(emission.emittedMinor, 10);
      expect(result.trace.steps[emission.roundingStepSeq].baseMinor, 10);
      expect(result.trace.steps[emission.roundingStepSeq].stepKind, 'rounding');
      final legacy = TaxResult(
        amountsPerTax: result.amountsPerTax,
        trace: result.trace,
      );
      expect(legacy.emissions, isNull);
      expect(legacy.trace.traceHash, result.trace.traceHash);
      expect(() => result.emissions!.clear(), throwsUnsupportedError);
    },
  );
  test('multiple rules and rounding granules conserve emitted totals', () {
    final result = calculate(
      ruleset: rules([
        calcRule(
          id: 'a',
          key: 'a',
          rate: 100000000,
          scope: RoundingScope.perLine,
        ),
        calcRule(id: 'b', key: 'b', rate: 200000000),
      ]),
      facts: input([line(104), line(4)]),
    );
    expect(result.emissions, hasLength(3));
    final seqs = result.emissions!.map((e) => e.roundingStepSeq).toList();
    expect(seqs.toSet(), hasLength(3));
    expect(
      seqs,
      orderedEquals(
        result.trace.steps
            .where((s) => s.stepKind == 'rounding')
            .map((s) => s.seq),
      ),
    );
    expect(
      result.emissions!.fold(0, (sum, e) => sum + e.emittedMinor),
      result.amountsPerTax['test']!.amountMinor,
    );
  });
  test('negative raw is exact and signed', () {
    final result = calculate(
      ruleset: rules([calcRule(rate: 100000000)]),
      facts: input([line(-104)]),
    );
    expect(result.emissions!.single.rawDecimal, '-10.4');
    expect(result.emissions!.single.emittedMinor, -10);
    expect(result.trace.steps.last.baseMinor, -11);
  });
  test('split party per-line output carries each authoritative party', () {
    final result = calculate(
      ruleset: rules([
        calcRule(schedule: schedule('split'), scope: RoundingScope.perLine),
      ]),
      facts: input(
        [line(200, party: 'B'), line(200, party: 'A')],
        accumulators: {
          'base::A': acc('base', 900, party: 'A'),
          'base::B': acc('base', 200, party: 'B'),
        },
      ),
    );
    expect(result.emissions!.map((e) => e.partyId), ['B', 'A']);
    expect(result.emissions!.map((e) => e.rawDecimal), ['24', '33']);
  });
  test('per-document split emits a single unattributed aggregate', () {
    final result = calculate(
      ruleset: rules([calcRule(schedule: schedule('split'))]),
      facts: input(
        [line(200, party: 'B'), line(200, party: 'A')],
        accumulators: {
          'base::A': acc('base', 900, party: 'A'),
          'base::B': acc('base', 200, party: 'B'),
        },
      ),
    );
    expect(result.emissions!.single.partyId, isNull);
    expect(result.emissions!.single.rawDecimal, '57');
  });
  test('cumulative output preserves fractional delta and emitted catch-up', () {
    final result = calculate(
      ruleset: rules([
        calcRule(rate: 100000000, scope: RoundingScope.perPayerPeriod),
      ]),
      facts: input(
        [line(4)],
        accumulators: {
          'test.raw_ytd': acc('test.raw_ytd', 0, raw: '10.4'),
          'test.emitted_ytd': acc('test.emitted_ytd', 10),
        },
      ),
    );
    expect(result.emissions!.single.rawDecimal, '0.4');
    expect(result.emissions!.single.emittedMinor, 1);
  });
  test('fresh empty differs from legacy incomplete', () {
    expect(calculate(ruleset: rules([]), facts: input([])).emissions, isEmpty);
  });
  test('rule date basis chooses independent effective dates', () {
    final original = calcRule();
    final cash = TaxRule(
      id: 'cash',
      ruleKey: 'cash',
      taxCode: 'cash',
      kind: original.kind,
      jurisdictionId: original.jurisdictionId,
      applicability: original.applicability,
      dateBasis: DateBasis.cash,
      rounding: original.rounding,
      priority: 0,
      legalSourceId: original.legalSourceId,
      validFrom: original.validFrom,
      recordedAt: original.recordedAt,
      valueNano: original.valueNano,
    );
    final result = calculate(
      ruleset: rules([original, cash]),
      facts: input(
        [line(100)],
        dates: const FactDates(
          docDate: BusinessDate(2025, 12, 31),
          shipmentDate: BusinessDate(2025, 12, 31),
          paymentDate: BusinessDate(2026, 1, 5),
        ),
      ),
    );
    expect(
      {
        for (final e in result.emissions!)
          e.taxCode: e.effectiveDate.toString(),
      },
      {'test': '2025-12-31', 'cash': '2026-01-05'},
    );
  });
}
