@Tags(['property'])
library;

import 'dart:math';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';

final int _seed = propertyTestSeed(630073);
final int _lineSeed = propertyTestSeed(630074);
const _cases = 500;
final Decimal _scale = Decimal.parse('0.0001');

Decimal _raw(Random random) =>
    Decimal.fromInt(random.nextInt(200000001) - 100000000) * _scale;

void main() {
  group('rounding properties seed=$_seed cases=$_cases', () {
    test('N7: 500 emissions per series, signed raw and retro catch-up', () {
      final random = Random(_seed);
      for (var sample = 0; sample < _cases; sample++) {
        final rounding = Rounding(
          unit: RoundingUnit.values[sample % 2],
          mode: TaxRoundingMode.values[(sample ~/ 2) % 2],
          scope: RoundingScope.perPayerPeriod,
        );
        final factor = [1, 100, 1000][sample % 3];
        var rawYtd = Decimal.zero;
        var emittedYtd = const Money(0, 'XXX');
        for (var operation = 0; operation < 500; operation++) {
          if (operation % 7 == 3) {
            // A new journal position with an old effective date changes only
            // raw. The next emission must absorb the entire retro delta.
            rawYtd += _raw(random);
          }
          final raw = _raw(random);
          final emitted = rounding.applyCumulative(
            raw,
            rawYtdPrev: rawYtd,
            emittedYtdPrev: emittedYtd,
            minorPerMajor: factor,
            currencyCode: 'XXX',
          );
          rawYtd += raw;
          emittedYtd += emitted;
          final expected = rounding.apply(
            rawYtd,
            minorPerMajor: factor,
            currencyCode: 'XXX',
          );
          expect(
            emittedYtd,
            expected,
            reason: 'seed=$_seed sample=$sample operation=$operation',
          );
          final unit = rounding.unit == RoundingUnit.major ? factor : 1;
          expect(
            (Decimal.fromInt(emittedYtd.amountMinor) - rawYtd).abs() *
                Decimal.fromInt(2),
            lessThanOrEqualTo(Decimal.fromInt(unit)),
          );
        }
      }
    });

    test('N8: idempotence and per-line bound across every scope', () {
      final random = Random(_lineSeed);
      for (var sample = 0; sample < _cases; sample++) {
        final rawLines = List.generate(
          1 + random.nextInt(50),
          (_) => _raw(random),
        );
        for (final unit in RoundingUnit.values) {
          for (final mode in TaxRoundingMode.values) {
            for (final scope in RoundingScope.values) {
              final rounding = Rounding(unit: unit, mode: mode, scope: scope);
              final factor = [1, 100, 1000][sample % 3];
              var rawTotal = Decimal.zero;
              var lineTotal = 0;
              for (final raw in rawLines) {
                final rounded = rounding.apply(
                  raw,
                  minorPerMajor: factor,
                  currencyCode: 'XXX',
                );
                expect(
                  rounding.apply(
                    Decimal.fromInt(rounded.amountMinor),
                    minorPerMajor: factor,
                    currencyCode: 'XXX',
                  ),
                  rounded,
                  reason: 'seed=$_lineSeed sample=$sample',
                );
                rawTotal += raw;
                lineTotal += rounded.amountMinor;
              }
              final documentTotal = rounding.apply(
                rawTotal,
                minorPerMajor: factor,
                currencyCode: 'XXX',
              );
              final scale = unit == RoundingUnit.major ? factor : 1;
              expect(
                (lineTotal - documentTotal.amountMinor).abs(),
                lessThanOrEqualTo(rawLines.length * scale),
              );
            }
          }
        }
      }
    });
  });
}
