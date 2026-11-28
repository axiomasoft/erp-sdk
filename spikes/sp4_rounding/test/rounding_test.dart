import 'package:decimal/decimal.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:sp4_rounding/rounding.dart';
import 'package:test/test.dart';

const _seed = 240924;

Decimal _vat(int baseMinor, int rateNano) =>
    Decimal.fromInt(baseMinor) * Decimal.fromInt(rateNano).shift(-9);

void main() {
  group('Rounding Contract', () {
    test('one set of lines distinguishes per-line and per-document', () {
      const line = Rounding(
        unit: RoundingUnit.minor,
        mode: RoundingMode.halfUp,
        scope: RoundingScope.perLine,
      );
      const document = Rounding(
        unit: RoundingUnit.minor,
        mode: RoundingMode.halfUp,
        scope: RoundingScope.perDocument,
      );
      final raw = [
        104,
        104,
        104,
      ].map((amount) => _vat(amount, 120000000)).toList();
      expect(
        line.applyLines(raw, minorPerMajor: 100, currencyCode: 'RUB'),
        const Money(36, 'RUB'),
      );
      expect(
        document.applyLines(raw, minorPerMajor: 100, currencyCode: 'RUB'),
        const Money(37, 'RUB'),
      );
    });

    test('ties are symmetric and half-even uses quotient parity', () {
      for (final unit in RoundingUnit.values) {
        final quantum = unit == RoundingUnit.major ? 100 : 1;
        for (final mode in RoundingMode.values) {
          final round = Rounding(
            unit: unit,
            mode: mode,
            scope: RoundingScope.perDocument,
          );
          final half = Decimal.fromInt(quantum).shift(-1) * Decimal.fromInt(5);
          final plus = round.apply(
            half,
            minorPerMajor: 100,
            currencyCode: 'RUB',
          );
          final minus = round.apply(
            -half,
            minorPerMajor: 100,
            currencyCode: 'RUB',
          );
          expect(plus.amountMinor, mode == RoundingMode.halfUp ? quantum : 0);
          expect(minus.amountMinor, -plus.amountMinor);
          expect(
            round.apply(
              Decimal.fromInt(quantum) + half,
              minorPerMajor: 100,
              currencyCode: 'RUB',
            ),
            Money(2 * quantum, 'RUB'),
          );
        }
      }
    });

    property('line/document gap is bounded by line count in declared unit', () {
      forAll(
        list(integer(min: -1000000, max: 1000000), minLength: 1, maxLength: 30),
        (amounts) {
          for (final rateNano in [1, 120000000, 220000000, 300000000]) {
            final raw = amounts.map((minor) => _vat(minor, rateNano)).toList();
            for (final factor in [1, 100, 1000]) {
              for (final unit in RoundingUnit.values) {
                for (final mode in RoundingMode.values) {
                  final line = Rounding(
                    unit: unit,
                    mode: mode,
                    scope: RoundingScope.perLine,
                  );
                  final document = Rounding(
                    unit: unit,
                    mode: mode,
                    scope: RoundingScope.perDocument,
                  );
                  final a = line.applyLines(
                    raw,
                    minorPerMajor: factor,
                    currencyCode: 'XXX',
                  );
                  final b = document.applyLines(
                    raw,
                    minorPerMajor: factor,
                    currencyCode: 'XXX',
                  );
                  final quantum = unit == RoundingUnit.major ? factor : 1;
                  expect(
                    (a.amountMinor - b.amountMinor).abs(),
                    lessThanOrEqualTo(amounts.length * quantum),
                    reason: '$amounts / $rateNano / $factor / $unit / $mode',
                  );
                }
              }
            }
          }
        },
        seed: _seed,
        maxExamples: 150,
      );
    });

    property('Decimal to Money rounding is idempotent in both units', () {
      forAll(
        integer(min: -1000000000, max: 1000000000),
        (tenths) {
          final raw = Decimal.fromInt(tenths).shift(-1);
          for (final factor in [1, 100, 1000]) {
            for (final unit in RoundingUnit.values) {
              for (final mode in RoundingMode.values) {
                final round = Rounding(
                  unit: unit,
                  mode: mode,
                  scope: RoundingScope.perDocument,
                );
                final once = round.apply(
                  raw,
                  minorPerMajor: factor,
                  currencyCode: 'XXX',
                );
                expect(
                  round.apply(
                    once.toDecimal(),
                    minorPerMajor: factor,
                    currencyCode: 'XXX',
                  ),
                  once,
                );
              }
            }
          }
        },
        seed: _seed + 1,
        maxExamples: 300,
      );
    });

    test(
      'cumulative rounding emits 10, 11, 10 and catches retro insertion',
      () {
        const round = Rounding(
          unit: RoundingUnit.minor,
          mode: RoundingMode.halfUp,
          scope: RoundingScope.perPayerPeriod,
        );
        var rawYtd = Decimal.zero;
        var emittedYtd = const Money(0, 'RUB');
        final outputs = <int>[];
        for (final raw in ['10.4', '10.4', '10.4']) {
          final amount = Decimal.parse(raw);
          final out = round.applyCumulative(
            amount,
            rawYtdPrev: rawYtd,
            emittedYtdPrev: emittedYtd,
            minorPerMajor: 100,
            currencyCode: 'RUB',
          );
          outputs.add(out.amountMinor);
          rawYtd += amount;
          emittedYtd += out;
          expect(
            emittedYtd,
            round.apply(rawYtd, minorPerMajor: 100, currencyCode: 'RUB'),
          );
        }
        expect(outputs, [10, 11, 10]);

        final caughtUp = round.applyCumulative(
          Decimal.zero,
          rawYtdPrev: Decimal.parse('25.8'),
          emittedYtdPrev: const Money(21, 'RUB'),
          minorPerMajor: 100,
          currencyCode: 'RUB',
        );
        expect(caughtUp, const Money(5, 'RUB'));
      },
    );

    property(
      'period emitted total equals rounded raw total after each emission',
      () {
        forAll(
          list(integer(min: -100000, max: 100000), minLength: 1, maxLength: 30),
          (tenths) {
            for (final factor in [1, 100, 1000]) {
              for (final unit in RoundingUnit.values) {
                for (final mode in RoundingMode.values) {
                  final round = Rounding(
                    unit: unit,
                    mode: mode,
                    scope: RoundingScope.perPayerPeriod,
                  );
                  var rawYtd = Decimal.zero;
                  var emittedYtd = const Money(0, 'XXX');
                  for (var i = 0; i < tenths.length; i++) {
                    // An un-emitted retro insert desynchronizes state.
                    if (i.isOdd) rawYtd += Decimal.fromInt(tenths[i]).shift(-2);
                    final raw = Decimal.fromInt(tenths[i]).shift(-1);
                    final out = round.applyCumulative(
                      raw,
                      rawYtdPrev: rawYtd,
                      emittedYtdPrev: emittedYtd,
                      minorPerMajor: factor,
                      currencyCode: 'XXX',
                    );
                    rawYtd += raw;
                    emittedYtd += out;
                    expect(
                      emittedYtd,
                      round.apply(
                        rawYtd,
                        minorPerMajor: factor,
                        currencyCode: 'XXX',
                      ),
                    );
                  }
                }
              }
            }
          },
          seed: _seed + 2,
          maxExamples: 100,
        );
      },
    );

    property(
      'largest remainder preserves every unit and deterministic ties',
      () {
        forAll(
          integer(min: -1000000, max: 1000000),
          (total) {
            final parts = Money(total, 'RUB').allocate([1, 1, 1]);
            expect(
              parts.fold<int>(0, (sum, part) => sum + part.amountMinor),
              total,
            );
            expect(parts, Money(total, 'RUB').allocate([1, 1, 1]));
            expect(
              parts
                      .map((part) => part.amountMinor.abs())
                      .reduce((a, b) => a > b ? a : b) -
                  parts
                      .map((part) => part.amountMinor.abs())
                      .reduce((a, b) => a < b ? a : b),
              lessThanOrEqualTo(1),
            );
          },
          seed: _seed + 3,
          maxExamples: 200,
        );
        expect(const Money(2, 'RUB').allocate([1, 1, 1]), [
          const Money(1, 'RUB'),
          const Money(1, 'RUB'),
          const Money(0, 'RUB'),
        ]);
      },
    );

    test('invalid factors and mixed currencies are rejected', () {
      const round = Rounding(
        unit: RoundingUnit.major,
        mode: RoundingMode.halfEven,
        scope: RoundingScope.perDocument,
      );
      expect(
        () => round.apply(Decimal.one, minorPerMajor: 0, currencyCode: 'RUB'),
        throwsArgumentError,
      );
      expect(
        () => const Money(1, 'RUB') + const Money(1, 'USD'),
        throwsArgumentError,
      );
      expect(
        () => const Money(9223372036854775807, 'RUB') + const Money(1, 'RUB'),
        throwsRangeError,
      );
    });
  });
}
