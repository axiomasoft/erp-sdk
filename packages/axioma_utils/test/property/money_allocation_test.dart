@TestOn('vm')
@Tags(['property'])
library;

import 'dart:math';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import 'generators.dart';

void main() {
  test('A1–A4: exact sum, determinism, zero weights, quota (2000 cases)', () {
    final seed = propertyTestSeed(20260712);
    final random = Random(seed);
    for (var trial = 0; trial < 2000; trial++) {
      final amount = sampleAmount(random);
      final weights = sampleWeights(random);
      final money = Money(amount, 'RUB');
      final parts = money.allocate(weights);
      expect(
        parts,
        money.allocate(weights),
        reason: 'seed $seed trial $trial',
      );
      expect(parts.length, weights.length);
      expect(
        parts.fold(BigInt.zero, (sum, p) => sum + BigInt.from(p.amountMinor)),
        BigInt.from(amount),
      );
      final den = weights.fold(BigInt.zero, (s, w) => s + BigInt.from(w));
      for (var i = 0; i < parts.length; i++) {
        expect(parts[i].currencyCode, 'RUB');
        if (weights[i] == 0) expect(parts[i], const Money.zero('RUB'));
        final deviation =
            (BigInt.from(parts[i].amountMinor) * den -
                    BigInt.from(amount) * BigInt.from(weights[i]))
                .abs();
        expect(deviation < den, isTrue);
      }
    }
  });

  test('A5: largest remainder tie chooses the smaller index', () {
    expect(const Money(100, 'RUB').allocateEvenly(3), [
      const Money(34, 'RUB'),
      const Money(33, 'RUB'),
      const Money(33, 'RUB'),
    ]);
    expect(const Money(2, 'RUB').allocate([0, 1, 1, 1]), [
      const Money.zero('RUB'),
      const Money(1, 'RUB'),
      const Money(1, 'RUB'),
      const Money.zero('RUB'),
    ]);
  });

  test('A6: sign antisymmetry (2000 cases)', () {
    final random = Random(propertyTestSeed(20260713));
    for (var trial = 0; trial < 2000; trial++) {
      final amount = sampleAmount(random).abs();
      final weights = sampleWeights(random);
      expect(
        Money(-amount, 'RUB').allocate(weights),
        Money(amount, 'RUB').allocate(weights).map((p) => -p).toList(),
      );
    }
  });

  test('D45: minimum amount and weights whose sum exceeds int64', () {
    for (final amount in [minInt64, minInt64 + 1, maxInt64, -1, 0, 1]) {
      for (final weights in [
        [maxInt64, maxInt64],
        [maxInt64, 1],
        [1],
        [0, maxInt64, maxInt64, 0],
      ]) {
        final parts = Money(amount, 'RUB').allocate(weights);
        expect(
          parts.fold(BigInt.zero, (s, p) => s + BigInt.from(p.amountMinor)),
          BigInt.from(amount),
        );
        expect(parts, Money(amount, 'RUB').allocate(weights));
      }
    }
    expect(const Money(minInt64, 'RUB').allocate([1]), [
      const Money(minInt64, 'RUB'),
    ]);
  });

  test('invalid weights and part count fail explicitly', () {
    for (final weights in <List<int>>[
      [],
      [0],
      [0, 0],
      [1, -1],
    ]) {
      expect(
        () => const Money(1, 'RUB').allocate(weights),
        throwsArgumentError,
      );
    }
    for (final count in [0, -1]) {
      expect(
        () => const Money(1, 'RUB').allocateEvenly(count),
        throwsArgumentError,
      );
    }
  });
}
