import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import '../support/calculation.dart';
import '../support/domain.dart' as old;

void main() {
  int amount(
    TaxRule r,
    TaxFacts f, {
    Map<String, int> params = const {},
    Iterable<String>? nanoParams,
  }) => calculate(
    ruleset: rules([r], params: params, nanoParams: nanoParams),
    facts: f,
  ).amountsPerTax['test']!.amountMinor;
  group('calculate', () {
    test('rounding granules differ without intermediate rounding', () {
      final f = input([line(104), line(104), line(104)]);
      expect(amount(calcRule(scope: RoundingScope.perLine), f), 36);
      expect(amount(calcRule(), f), 37);
      expect(
        amount(
          calcRule(unit: RoundingUnit.major),
          input([line(15000)], factor: 1000),
        ),
        2000,
      );
    });
    test('schedule increments and per-line running base, without mutation', () {
      for (final kind in ['marginal', 'switch']) {
        final f = input(
          [line(100), line(100)],
          accumulators: {'base': acc('base', 900)},
        );
        final result = calculate(
          ruleset: rules([
            calcRule(schedule: schedule(kind), scope: RoundingScope.perLine),
          ]),
          facts: f,
        );
        expect(
          result.amountsPerTax['test']!.amountMinor,
          kind == 'switch' ? 123 : 33,
        );
        expect(f.accumulators['base']!.valueMinor, 900);
        expect(
          result.trace.steps.where((s) => s.stepKind == 'rounding').length,
          2,
        );
      }
    });
    test('split-base groups people and rounds only once per document', () {
      final f = input(
        [line(200, party: 'B'), line(200, party: 'A')],
        accumulators: {
          'base::A': acc('base', 900, party: 'A'),
          'base::B': acc('base', 200, party: 'B'),
        },
      );
      final result = calculate(
        ruleset: rules([calcRule(schedule: schedule('split'))]),
        facts: f,
      );
      expect(result.amountsPerTax['test']!.amountMinor, 57);
      expect(result.trace.steps.first.note, endsWith(';party:A'));
      expect(
        result.trace.steps.where((s) => s.stepKind == 'rounding'),
        hasLength(1),
      );
      expect(
        () => amount(calcRule(schedule: schedule('split')), input([line(200)])),
        throwsA(isA<ScheduleDomainError>()),
      );
    });
    test('zero and reversal preserve explainability; over-reversal fails', () {
      for (final kind in ['marginal', 'switch']) {
        final r = calcRule(schedule: schedule(kind));
        expect(
          amount(
            r,
            input([line(-200)], accumulators: {'base': acc('base', 1100)}),
          ),
          kind == 'switch' ? -123 : -33,
        );
        expect(
          amount(
            r,
            input([line(0)], accumulators: {'base': acc('base', 1100)}),
          ),
          0,
        );
        expect(
          () => amount(
            r,
            input([line(-1200)], accumulators: {'base': acc('base', 1100)}),
          ),
          throwsA(isA<ScheduleDomainError>()),
        );
      }
      expect(amount(calcRule(), input([line(-100)])), -12);
    });
    test(
      'freshness checks unused facts before applicability; missing '
      'fails closed',
      () {
        expect(
          () => calculate(
            ruleset: rules([]),
            facts: input(
              [],
              accumulators: {'unused': acc('unused', 0, watermark: 4)},
            ),
          ),
          throwsA(isA<StaleAccumulatorError>()),
        );
        expect(
          () => amount(
            calcRule(schedule: schedule('marginal')),
            input([line(1)]),
          ),
          throwsA(isA<MissingAccumulatorError>()),
        );
        expect(
          () => amount(
            calcRule(
              applicability: Applicability(
                threshold: ThresholdCond(metric: 'missing', gteMinor: 0),
              ),
            ),
            input([line(1)]),
          ),
          throwsA(isA<MissingAccumulatorError>()),
        );
        expect(
          () => amount(
            calcRule(formula: const [SubtractDeduction(deductionRef: 'd')]),
            input([line(1)]),
          ),
          throwsA(isA<MissingAccumulatorError>()),
        );
      },
    );
    test(
      'formula fold: exact quantities, coefficients, caps, '
      'deduction and compound',
      () {
        final r = calcRule(
          formula: const [
            FixedPerUnit(amountMinor: 100, unitRef: 'units'),
            MultiplyParam(paramRef: 'factor'),
            SubtractDeduction(deductionRef: 'd'),
            MinCap(paramRef: 'min'),
            MaxCap(paramRef: 'max'),
            CompoundOnPrevious(rateNano: 100000000),
          ],
        );
        expect(
          amount(
            r,
            input(
              [line(1000, quantity: '1.50')],
              accumulators: {'d': acc('d', 50)},
            ),
            params: {'factor': 2000000000, 'min': 260, 'max': 270},
            nanoParams: ['factor'],
          ),
          286,
        );
        expect(
          amount(
            calcRule(
              formula: const [
                PercentOfBase(rateNano: 120000000),
                SubtractDeduction(deductionRef: 'd'),
              ],
            ),
            input([line(100)], accumulators: {'d': acc('d', 50)}),
          ),
          0,
        );
        expect(
          () => amount(
            r,
            input([line(1)]),
            params: {'factor': 2000000000, 'min': 260, 'max': 270},
            nanoParams: ['factor'],
          ),
          throwsA(isA<ScheduleDomainError>()),
        );
        expect(
          () => amount(
            calcRule(formula: const [MultiplyParam(paramRef: 'absent')]),
            input([line(1)]),
          ),
          throwsStateError,
        );
        expect(
          amount(
            calcRule(formula: const [MultiplyParam(paramRef: 'integer')]),
            input([line(7)]),
            params: {'integer': 3},
            nanoParams: [],
          ),
          21,
        );
      },
    );
    test('BracketApply uses its attached schedule; mismatches reject', () {
      final f = input([line(200)], accumulators: {'base': acc('base', 900)});
      final r = calcRule(
        schedule: schedule('marginal'),
        formula: const [BracketApply(scheduleId: 's')],
      );
      expect(amount(r, f), 33);
      expect(
        () => amount(
          calcRule(
            schedule: schedule('marginal'),
            formula: const [BracketApply(scheduleId: 'wrong')],
          ),
          f,
        ),
        throwsStateError,
      );
    });
    test('cumulative raw retains fractions and repairs retro differences', () {
      final r = calcRule(rate: 100000000, scope: RoundingScope.perPayerPeriod);
      final f = input(
        [line(104)],
        accumulators: {
          'test.raw_ytd': acc('test.raw_ytd', 0, raw: '25.8'),
          'test.emitted_ytd': acc('test.emitted_ytd', 21),
        },
      );
      expect(amount(r, f), 15);
      expect(f.accumulators['test.raw_ytd']!.rawDecimal, '25.8');
      expect(
        () => amount(
          r,
          input(
            [line(104)],
            accumulators: {
              'test.raw_ytd': acc('test.raw_ytd', 25),
              'test.emitted_ytd': acc('test.emitted_ytd', 21),
            },
          ),
        ),
        throwsA(isA<MissingAccumulatorError>()),
      );
    });
    test('same-tax cumulative rules share local raw/emitted progress', () {
      final rs = rules([
        calcRule(
          key: 'a',
          id: 'a',
          rate: 100000000,
          scope: RoundingScope.perPayerPeriod,
        ),
        calcRule(
          key: 'b',
          id: 'b',
          rate: 100000000,
          scope: RoundingScope.perPayerPeriod,
        ),
      ]);
      final f = input(
        [line(104)],
        accumulators: {
          'test.raw_ytd': acc('test.raw_ytd', 0, raw: '0'),
          'test.emitted_ytd': acc('test.emitted_ytd', 0),
        },
      );
      expect(
        calculate(ruleset: rs, facts: f).amountsPerTax['test']!.amountMinor,
        21,
      );
    });
    test('no applicable rules is empty, currency mixing rejects', () {
      final result = calculate(
        ruleset: rules([
          calcRule(applicability: Applicability(payerKind: ['company'])),
        ]),
        facts: input([line(1)]),
      );
      expect(result.amountsPerTax, isEmpty);
      expect(result.trace.steps, isEmpty);
      expect(result.warnings, isEmpty);
      expect(
        () => amount(calcRule(), input([line(1), line(2, currency: 'USD')])),
        throwsA(isA<CurrencyMismatchError>()),
      );
    });
    test(
      'resolver preserves coefficient units and selected activity versions',
      () async {
        final port =
            old.MemoryPort([
                old.rule(
                  'selected',
                  formula: const [MultiplyParam(paramRef: 'factor')],
                  applicability: Applicability(activityInSet: 'eligible'),
                ),
              ])
              ..sets = {
                '2026-01-05': {
                  'eligible': ActivitySet(
                    id: 'version',
                    setKey: 'eligible',
                    items: [
                      const ActivitySetItem(scheme: 's', codePrefix: '10.'),
                    ],
                  ),
                },
              };
        final f = input(
          [line(100)],
          codes: [const IndustryCode(scheme: 's', code: '10.2')],
        );
        port.parameters = {
          2026: {
            'factor': TaxParameter(
              id: 'p',
              key: 'factor',
              year: 2026,
              legalSourceId: 'law',
              valueNano: 1500000000,
            ),
          },
        };
        final nano = await old.resolve(old.resolver(port), context: f);
        expect(
          calculate(ruleset: nano, facts: f).amountsPerTax['test']!.amountMinor,
          150,
        );
        port.parameters = {
          2026: {
            'factor': TaxParameter(
              id: 'p',
              key: 'factor',
              year: 2026,
              legalSourceId: 'law',
              valueMinor: 2,
            ),
          },
        };
        final integer = await old.resolve(old.resolver(port), context: f);
        expect(
          calculate(
            ruleset: integer,
            facts: f,
          ).amountsPerTax['test']!.amountMinor,
          200,
        );
        expect(nano.activitySetsByRule['selected']!['eligible']!.id, 'version');
      },
    );
    test('facts hash distinguishes applicability-changing shares', () {
      final a = input(
        [line(100)],
        shares: {'eligible': IncomeShare(partMinor: 40, totalMinor: 100)},
      );
      final b = input(
        [line(100)],
        shares: {'eligible': IncomeShare(partMinor: 80, totalMinor: 100)},
      );
      final rs = rules([
        calcRule(
          applicability: Applicability(
            shareOfIncome: ShareOfIncomeCond(
              activitySet: 'eligible',
              gtePct: 50,
            ),
          ),
        ),
      ]);
      expect(canonicalFactsHash(a), isNot(canonicalFactsHash(b)));
      expect(calculate(ruleset: rs, facts: a).amountsPerTax, isEmpty);
      expect(
        calculate(
          ruleset: rs,
          facts: taxFactsFromSnapshot(factsSnapshot(b)),
        ).amountsPerTax['test']!.amountMinor,
        12,
      );
    });
    test('N12 resolver uses exact half-open date boundary', () async {
      final port = old.MemoryPort([
        old.rule('before', to: '2026-01-05', value: 120000000),
        old.rule('after', from: '2026-01-05', value: 210000000),
      ]);
      for (final v in [(4, 12), (5, 21)]) {
        final f = input([
          line(100),
        ], dates: FactDates(docDate: BusinessDate(2026, 1, v.$1)));
        final rs = await old.resolve(
          old.resolver(port),
          on: f.dates,
          context: f,
        );
        expect(
          calculate(ruleset: rs, facts: f).amountsPerTax['test']!.amountMinor,
          v.$2,
        );
      }
    });
  });
}
