@Tags(['property'])
library;

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';
import '../support/calculation.dart';
import '../support/domain.dart' as domain;
import 'support/gen.dart';

void main() {
  property('§9.2 PT-1 Детерминизм', () {
    samples(
      combine3(genAmounts(), integer(min: 0, max: 1000000000), genMarginal()),
      (v) {
        final rs = rules(
          [
            calcRule(rate: v.$2),
            calcRule(id: 'generated', key: 'generated', schedule: v.$3),
            calcRule(
              id: 'formula',
              key: 'formula',
              formula: [
                PercentOfBase(rateNano: v.$2),
                const MultiplyParam(paramRef: 'coefficient'),
              ],
            ),
          ],
          params: {'coefficient': 1250000000},
        );
        final f = input(
          [
            for (var i = 0; i < v.$1.length; i++) line(v.$1[i], id: 'l$i'),
          ],
          accumulators: {'base': acc('base', 0)},
        );
        final a = calculate(ruleset: rs, facts: f);
        final b = calculate(ruleset: rs, facts: f);
        expect(a.amountsPerTax, b.amountsPerTax);
        expect(
          a.trace.steps.map((s) => s.toJson()),
          b.trace.steps.map((s) => s.toJson()),
        );
        expect(a.trace.traceHash, b.trace.traceHash);
      },
    );
  });
  property('§9.2 PT-4 Непрерывность шкал', () {
    samples(combine2(genMarginal(), genMoneyMinor()), (v) {
      final s = v.$1;
      Decimal f(Decimal x) => evalSchedule(s, x);
      final epsilon = Decimal.parse('0.000000001');
      final maxRate = rateFromNano(
        s.brackets.map((b) => b.rateNano).reduce((a, b) => a > b ? a : b),
      );
      final x = Decimal.fromInt(v.$2);
      expect(f(x + epsilon) >= f(x), isTrue);
      for (final b in s.brackets.skip(1)) {
        final edge = Decimal.fromInt(b.fromMinor!);
        expect(f(edge + epsilon) >= f(edge), isTrue);
        expect(f(edge) >= f(edge - epsilon), isTrue);
        expect(
          f(edge + epsilon) - f(edge - epsilon) <=
              maxRate * epsilon * Decimal.fromInt(2),
          isTrue,
        );
      }
    });
  });
  property('§9.2 PT-5 Switch-шкалы', () {
    samples(
      combine3(
        integer(min: 3, max: 1000000),
        integer(min: 0, max: 499999999),
        integer(min: 500000000, max: 1000000000),
      ),
      (v) {
        final s = schedule('switch', edge: v.$1, low: v.$2, high: v.$3);
        var transitions = 0;
        int? prev;
        for (var x = v.$1 - 2; x <= v.$1 + 2; x++) {
          final rate = s.brackets.lastWhere((b) => x >= b.fromMinor!).rateNano;
          if (prev != null && prev != rate) transitions++;
          expect(
            evalSchedule(s, Decimal.fromInt(x)),
            Decimal.fromInt(x) * rateFromNano(x < v.$1 ? v.$2 : v.$3),
          );
          prev = rate;
        }
        expect(transitions, 1);
        final edge = Decimal.fromInt(v.$1);
        expect(
          evalSchedule(s, edge) - evalSchedule(s, edge - Decimal.one),
          edge * rateFromNano(v.$3) - (edge - Decimal.one) * rateFromNano(v.$2),
        );
      },
    );
  });
  property('§9.2 PT-8 Округление', () {
    samples(combine2(genAmounts(), integer(min: 0, max: 1000000000)), (v) {
      final lines = [
        for (var i = 0; i < v.$1.length; i++) line(v.$1[i], id: 'l$i'),
      ];
      final rate = rateFromNano(v.$2);
      final round = calcRule().rounding;
      final raw = v.$1.fold(
        Decimal.zero,
        (sum, x) => sum + Decimal.fromInt(x) * rate,
      );
      final doc = round
          .apply(raw, minorPerMajor: 100, currencyCode: 'RUB')
          .amountMinor;
      final perLine = v.$1.fold(
        0,
        (sum, x) =>
            sum +
            round
                .apply(
                  Decimal.fromInt(x) * rate,
                  minorPerMajor: 100,
                  currencyCode: 'RUB',
                )
                .amountMinor,
      );
      expect((doc - perLine).abs(), lessThanOrEqualTo(lines.length));
      for (final entry in [
        (RoundingScope.perDocument, doc),
        (RoundingScope.perLine, perLine),
      ]) {
        expect(
          calculate(
            ruleset: rules([calcRule(rate: v.$2, scope: entry.$1)]),
            facts: input(lines),
          ).amountsPerTax['test']!.amountMinor,
          entry.$2,
        );
      }
      final cumulative = calculate(
        ruleset: rules([
          calcRule(rate: v.$2, scope: RoundingScope.perPayerPeriod),
        ]),
        facts: input(
          lines,
          accumulators: {
            'test.raw_ytd': acc('test.raw_ytd', 0, raw: '0'),
            'test.emitted_ytd': acc('test.emitted_ytd', 0),
          },
        ),
      );
      expect(cumulative.amountsPerTax['test']!.amountMinor, doc);
      for (final unit in RoundingUnit.values) {
        for (final mode in TaxRoundingMode.values) {
          final r = Rounding(
            unit: unit,
            mode: mode,
            scope: RoundingScope.perPayerPeriod,
          );
          var rawPrev = Decimal.zero;
          var emitted = const Money(0, 'RUB');
          for (final x in v.$1) {
            final delta = Decimal.fromInt(x) * rate;
            emitted += r.applyCumulative(
              delta,
              rawYtdPrev: rawPrev,
              emittedYtdPrev: emitted,
              minorPerMajor: 100,
              currencyCode: 'RUB',
            );
            rawPrev += delta;
            expect(
              emitted,
              r.apply(rawPrev, minorPerMajor: 100, currencyCode: 'RUB'),
            );
          }
          expect(
            r.apply(
              Decimal.fromInt(emitted.amountMinor),
              minorPerMajor: 100,
              currencyCode: 'RUB',
            ),
            emitted,
          );
        }
      }
    });
  });
  property('§9.2 PT-6 Границы дат', () {
    samples(integer(min: 2020, max: 2035), (year) async {
      final old = domain.rule(
        'old',
        from: '$year-01-01',
        to: '${year + 1}-01-01',
        value: 200000000,
      );
      final fresh = domain.rule(
        'new',
        from: '${year + 1}-01-01',
        value: 220000000,
      );
      final r = domain.resolver(domain.MemoryPort([old, fresh]));
      for (final pair in [
        (BusinessDate(year, 12, 31), old),
        (BusinessDate(year + 1, 1, 1), fresh),
      ]) {
        final on = FactDates(docDate: pair.$1);
        final rs = await domain.resolve(r, on: on);
        expect(rs.rules.single.id, pair.$2.id);
        expect(
          calculate(
            ruleset: rs,
            facts: input([line(10000)], dates: on),
          ).amountsPerTax['test']!.amountMinor,
          pair.$2.valueNano! ~/ 100000,
        );
      }
    });
  });
  property('§9.2 PT-7 Дата-семантика', () {
    samples(integer(min: 1, max: 28), (day) async {
      final r = domain.resolver(
        domain.MemoryPort([
          for (final basis in [DateBasis.accrual, DateBasis.cash]) ...[
            domain.rule(
              '${basis.name}-old',
              key: basis.name,
              basis: basis,
              to: '2026-01-01',
              value: 100000000,
            ),
            domain.rule(
              '${basis.name}-new',
              key: basis.name,
              basis: basis,
              from: '2026-01-01',
              value: 300000000,
            ),
          ],
        ]),
      );
      final on = FactDates(
        docDate: BusinessDate(2026, 1, day),
        shipmentDate: const BusinessDate(2025, 12, 31),
        paymentDate: BusinessDate(2026, 1, day),
      );
      final rs = await domain.resolve(r, on: on);
      expect(rs.rules.map((r) => r.id).toSet(), {'accrual-old', 'cash-new'});
      expect(
        calculate(
          ruleset: rs,
          facts: input([line(10000)], dates: on),
        ).amountsPerTax['test']!.amountMinor,
        4000,
      );
    });
  });
  property('§9.2 PT-9 Резолвер: детерминированность', () {
    samples(list(integer(min: 0, max: 100), minLength: 3, maxLength: 3), (
      ordering,
    ) async {
      final candidates = [
        domain.rule('country'),
        domain.rule('region', jurisdiction: 'region'),
        domain.rule('town', jurisdiction: 'town'),
      ];
      final permuted = List.of(candidates)
        ..sort(
          (a, b) => ordering[candidates.indexOf(a)].compareTo(
            ordering[candidates.indexOf(b)],
          ),
        );
      final a = await domain.resolve(
        domain.resolver(domain.MemoryPort(candidates)),
      );
      final b = await domain.resolve(
        domain.resolver(domain.MemoryPort(permuted)),
      );
      expect(a.rules.single.id, 'town');
      expect(a.rulesetHash, b.rulesetHash);
    });
  });
  property('§9.2 PT-10 Резолвер: наследование зон', () {
    samples(integer(min: 1, max: 1000000000), (rate) async {
      final federal = domain.rule('f', value: rate);
      final regional = domain.rule('r', jurisdiction: 'region', value: rate);
      final municipal = domain.rule('m', jurisdiction: 'town', value: rate);
      for (final pair in [
        ([federal, regional, municipal], 'm'),
        ([federal, regional], 'r'),
        ([federal], 'f'),
      ]) {
        expect(
          (await domain.resolve(
            domain.resolver(domain.MemoryPort(pair.$1)),
          )).rules.single.id,
          pair.$2,
        );
      }
    });
  });
  property('§9.2 PT-16 Ничья специфичности', () {
    samples(integer(min: 0, max: 999999999), (rate) async {
      final port = domain.MemoryPort([domain.rule('pack-a', value: rate)]);
      // Independent pack application; content id cannot break a semantic tie.
      port.rules.add(domain.rule('pack-b', value: rate + 1));
      await expectLater(
        domain.resolve(domain.resolver(port)),
        throwsA(isA<TaxResolveTieError>()),
      );
    });
  });
  property('§9.2 PT-17 Свежесть накопителей', () {
    samples(combine2(integer(min: 1, max: 100000), genMoneyMinor()), (v) {
      final rs = rules([calcRule(schedule: schedule('marginal'))]);
      final f = input(
        [line(100)],
        accumulators: {'base': acc('base', v.$2, watermark: v.$1 - 1)},
        watermark: v.$1,
      );
      expect(
        () => calculate(ruleset: rs, facts: f),
        throwsA(isA<StaleAccumulatorError>()),
      );
      final fresh = input(
        [line(100)],
        accumulators: {'base': acc('base', v.$2, watermark: v.$1)},
        watermark: v.$1,
      );
      expect(() => calculate(ruleset: rs, facts: fresh), returnsNormally);
    });
  });
}
