@TestOn('vm')
@Tags(['property'])
library;

import 'dart:math';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import 'generators.dart';

void main() {
  test('M1–M3: arithmetic laws and currency guards (2000 cases)', () {
    final random = Random(propertyTestSeed(20260714));
    for (var i = 0; i < 2000; i++) {
      final a = Money(ordinaryAmount(random), 'RUB');
      final b = Money(ordinaryAmount(random), 'RUB');
      final c = Money(ordinaryAmount(random), 'RUB');
      expect((a + b) + c, a + (b + c));
      expect(a + b, b + a);
      final m = Money(sampleAmount(random), 'RUB');
      expect(m + const Money.zero('RUB'), m);
      expect(m - m, const Money.zero('RUB'));
      final inverse = -m;
      expect(-inverse, m);
      final foreign = Money(sampleAmount(random), 'USD');
      for (final operation in <Object Function()>[
        () => m + foreign,
        () => m - foreign,
        () => m.compareTo(foreign),
        () => m < foreign,
        () => m > foreign,
        () => m <= foreign,
        () => m >= foreign,
      ]) {
        expect(operation, throwsA(isA<CurrencyMismatchError>()));
      }
      expect(m == foreign, isFalse);
    }
  });

  test('M4: Decimal bridge differs only at an exact half (2000 cases)', () {
    final random = Random(propertyTestSeed(20260715));
    for (var i = 0; i < 2000; i++) {
      final a = sampleAmount(random);
      final mantissa = ordinaryAmount(random) ~/ 1000;
      final scale = random.nextInt(10);
      final decimal = Decimal.parse('${mantissa}e-$scale');
      final r = decimal.toRational();
      final numerator = BigInt.from(a) * r.numerator;
      final up = divRounded(numerator, r.denominator, RoundingMode.halfUp);
      final even = divRounded(numerator, r.denominator, RoundingMode.halfEven);
      for (final pair in [
        (RoundingMode.halfUp, up),
        (RoundingMode.halfEven, even),
      ]) {
        if (pair.$2.isValidInt) {
          expect(
            Money(a, 'RUB').multiplyDecimal(decimal, pair.$1),
            Money(pair.$2.toInt(), 'RUB'),
          );
        } else {
          expect(
            () => Money(a, 'RUB').multiplyDecimal(decimal, pair.$1),
            throwsA(
              isA<MoneyOverflowError>().having(
                (e) => e.value,
                'exact value',
                pair.$2,
              ),
            ),
          );
        }
      }
      if (up != even) {
        expect(
          numerator.remainder(r.denominator).abs() * BigInt.two,
          r.denominator,
        );
      }
    }
    expect(
      const Money(
        1,
        'RUB',
      ).multiplyDecimal(Decimal.parse('2.5'), RoundingMode.halfEven),
      const Money(2, 'RUB'),
    );
  });

  test('M5: line/document rounding and determinism (2000 cases)', () {
    final random = Random(propertyTestSeed(20260716));
    for (var i = 0; i < 2000; i++) {
      final lines = List.generate(
        1 + random.nextInt(20),
        (_) => ordinaryAmount(random) ~/ 1000,
      );
      final rate = random.nextInt(100001) * 100000 - 5000000000;
      final mode = RoundingMode.values[random.nextInt(6)];
      final values = lines.map((a) => applyRateNano(a, rate, mode)).toList();
      expect(values, lines.map((a) => applyRateNano(a, rate, mode)).toList());
      final total = lines.fold<int>(0, (a, b) => a + b);
      final sum = values.fold<int>(0, (a, b) => a + b);
      expect(
        (sum - applyRateNano(total, rate, mode)).abs(),
        lessThanOrEqualTo(lines.length),
      );
    }
  });

  test('M6: division error, exactness and signed rounding (2000 cases)', () {
    final random = Random(propertyTestSeed(20260717));
    for (var i = 0; i < 2000; i++) {
      final n = BigInt.from(sampleAmount(random));
      final d = BigInt.from(1 + random.nextInt(1000000000));
      for (final mode in RoundingMode.values) {
        final result = divRounded(n, d, mode);
        expect((n - result * d).abs() < d, isTrue);
        expect(divRounded(n * d, d, mode), n);
        if (mode == RoundingMode.halfUp ||
            mode == RoundingMode.halfEven ||
            mode == RoundingMode.down ||
            mode == RoundingMode.up) {
          expect(divRounded(-n, d, mode), -result);
        }
      }
      expect(
        divRounded(-n, d, RoundingMode.floor),
        -divRounded(n, d, RoundingMode.ceiling),
      );
    }
    for (final d in [BigInt.zero, -BigInt.one]) {
      for (final mode in RoundingMode.values) {
        expect(() => divRounded(BigInt.one, d, mode), throwsArgumentError);
      }
    }
  });

  test('M7: int64 overflow preserves exact diagnostics', () {
    final cases = <(Object Function(), BigInt)>[
      (
        () => const Money(maxInt64, 'RUB') + const Money(1, 'RUB'),
        BigInt.from(maxInt64) + BigInt.one,
      ),
      (
        () => const Money(minInt64 + 1, 'RUB') - const Money(2, 'RUB'),
        BigInt.from(minInt64) - BigInt.one,
      ),
      (() => -const Money(minInt64, 'RUB'), -BigInt.from(minInt64)),
      (
        () => const Money(maxInt64, 'RUB') * 2,
        BigInt.from(maxInt64) * BigInt.two,
      ),
      (
        () => const Money(minInt64, 'RUB') + const Money(-1, 'RUB'),
        BigInt.from(minInt64) - BigInt.one,
      ),
      (
        () => const Money(maxInt64, 'RUB') - const Money(-1, 'RUB'),
        BigInt.from(maxInt64) + BigInt.one,
      ),
      (
        () => applyRateNano(maxInt64, 2000000000, RoundingMode.down),
        BigInt.from(maxInt64) * BigInt.two,
      ),
    ];
    for (final c in cases) {
      expect(
        c.$1,
        throwsA(
          isA<MoneyOverflowError>().having((e) => e.value, 'exact value', c.$2),
        ),
      );
    }
    expect(checkedToInt(BigInt.from(minInt64)), minInt64);
    expect(checkedToInt(BigInt.from(maxInt64)), maxInt64);
    expect(const Money(minInt64, 'RUB') * 1, const Money(minInt64, 'RUB'));
    expect(
      const Money(maxInt64, 'RUB') + const Money(-1, 'RUB'),
      const Money(maxInt64 - 1, 'RUB'),
    );
  });

  test('M8: all six modes on the normative signed golden table', () {
    final fractions = [(-3, 2), (3, 2), (-5, 2), (5, 2), (-7, 5), (7, 5)];
    final rows = {
      RoundingMode.down: [-1, 1, -2, 2, -1, 1],
      RoundingMode.up: [-2, 2, -3, 3, -2, 2],
      RoundingMode.floor: [-2, 1, -3, 2, -2, 1],
      RoundingMode.ceiling: [-1, 2, -2, 3, -1, 2],
      RoundingMode.halfUp: [-2, 2, -3, 3, -1, 1],
      RoundingMode.halfEven: [-2, 2, -2, 2, -1, 1],
    };
    for (final row in rows.entries) {
      for (var i = 0; i < fractions.length; i++) {
        expect(
          divRounded(
            BigInt.from(fractions[i].$1),
            BigInt.from(fractions[i].$2),
            row.key,
          ),
          BigInt.from(row.value[i]),
        );
      }
    }
  });

  test('M9: rate roundtrip, precision rejection and overflow (2000 cases)', () {
    final random = Random(propertyTestSeed(20260718));
    for (var i = 0; i < 2000; i++) {
      final rate = random.nextInt(100001) * 100000 - 5000000000;
      expect(rateNanoFromDecimal(rateFromNano(rate)), rate);
      final tooPrecise = Decimal.parse(
        '${1 + random.nextInt(9)}e-'
        '${10 + random.nextInt(3)}',
      );
      expect(() => rateNanoFromDecimal(tooPrecise), throwsArgumentError);
    }
    for (final rate in [minInt64, maxInt64]) {
      expect(rateNanoFromDecimal(rateFromNano(rate)), rate);
    }
    expect(
      () => rateNanoFromDecimal(Decimal.parse('9223372036.854775808')),
      throwsA(isA<MoneyOverflowError>()),
    );
    expect(applyRateNano(100, -500000000, RoundingMode.halfUp), -50);
  });
}
