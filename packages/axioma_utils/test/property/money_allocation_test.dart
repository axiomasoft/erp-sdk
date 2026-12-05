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

  group('allocateKeyed / allocateByRates Hamilton property suite', () {
    test('fixed vector 7 and -7 with weights a=2, b=1 and tie-breaks', () {
      final weights = [
        (key: 'b', weight: BigInt.one),
        (key: 'a', weight: BigInt.two),
      ];
      expect(const Money(7, 'RUB').allocateKeyed(weights), {
        'a': const Money(5, 'RUB'),
        'b': const Money(2, 'RUB'),
      });
      expect(const Money(-7, 'RUB').allocateKeyed(weights), {
        'a': const Money(-5, 'RUB'),
        'b': const Money(-2, 'RUB'),
      });
      // Equal remainder, unequal weight -> larger weight wins.
      expect(
        allocateKeyed(const Money(2, 'RUB'), [
          (key: 'a', weight: BigInt.one),
          (key: 'b', weight: BigInt.from(3)),
        ]),
        {
          'a': const Money.zero('RUB'),
          'b': const Money(2, 'RUB'),
        },
      );
      // Equal remainder and equal weight -> key ASC wins.
      expect(
        allocateKeyed(const Money(1, 'RUB'), [
          (key: 'b', weight: BigInt.one),
          (key: 'a', weight: BigInt.one),
        ]),
        {
          'a': const Money(1, 'RUB'),
          'b': const Money.zero('RUB'),
        },
      );
    });

    test('rejects negative weights, duplicate keys, empty and zero sum', () {
      expect(
        () => const Money(10, 'RUB').allocateKeyed([]),
        throwsArgumentError,
      );
      expect(
        () => const Money(10, 'RUB').allocateKeyed([
          (key: 'a', weight: BigInt.from(-1)),
          (key: 'b', weight: BigInt.two),
        ]),
        throwsArgumentError,
      );
      expect(
        () => const Money(10, 'RUB').allocateKeyed([
          (key: 'a', weight: BigInt.one),
          (key: 'a', weight: BigInt.two),
        ]),
        throwsArgumentError,
      );
      expect(
        () => const Money(10, 'RUB').allocateKeyed([
          (key: 'a', weight: BigInt.zero),
          (key: 'b', weight: BigInt.zero),
        ]),
        throwsArgumentError,
      );
    });

    test(
      '500 pseudorandom vectors in [-10^12, +10^12] up to 50 buckets: '
      'exact sum, permutation invariance, sign antisymmetry',
      () {
        final seed = propertyTestSeed(20261205);
        final random = Random(seed);
        const maxTrillion = 1000000000000; // 10^12
        for (var trial = 0; trial < 500; trial++) {
          final mag =
              random.nextInt(1000000) * 1000000 + random.nextInt(1000001);
          final rawAmount = mag > maxTrillion ? maxTrillion : mag;
          final amount = random.nextBool() ? rawAmount : -rawAmount;
          final total = Money(amount, 'RUB');

          final count = 1 + random.nextInt(50);
          final equalWeights = trial % 5 == 0;
          final baseWeight = BigInt.from(1 + random.nextInt(1000));
          final buckets = <({String key, BigInt weight})>[
            for (var i = 0; i < count; i++)
              (
                key: 'k_${i.toString().padLeft(2, '0')}',
                weight: equalWeights
                    ? baseWeight
                    : (random.nextInt(5) == 0
                          ? BigInt.zero
                          : BigInt.from(random.nextInt(1000000) + 1)),
              ),
          ];
          if (buckets.every((b) => b.weight == BigInt.zero)) {
            buckets[0] = (key: buckets[0].key, weight: BigInt.one);
          }

          final shares = allocateKeyed(total, buckets);
          expect(
            shares.values.fold(
              BigInt.zero,
              (acc, m) => acc + BigInt.from(m.amountMinor),
            ),
            BigInt.from(amount),
            reason: 'seed $seed trial $trial sum',
          );

          final permuted = [...buckets]..shuffle(random);
          final permutedShares = allocateKeyed(total, permuted);
          expect(permutedShares.keys.toList(), shares.keys.toList());
          expect(permutedShares, shares);

          final negatedShares = allocateKeyed(-total, buckets);
          expect(
            negatedShares,
            shares.map((k, v) => MapEntry(k, -v)),
            reason: 'seed $seed trial $trial antisymmetry',
          );
          expect((-total).allocateKeyed(buckets), negatedShares);
        }
      },
    );

    test(
      'allocateByRates, RoundingMode.halfAwayFromZero, and rounding helpers',
      () {
        expect(RoundingMode.halfAwayFromZero, RoundingMode.halfUp);
        expect(RoundingMode.values.length, 6);

        final byRates = const Money(100, 'RUB').allocateByRates([
          (key: 'vat22', rateNano: 220000000),
          (key: 'vat10', rateNano: 100000000),
        ]);
        expect(
          byRates.values.fold(0, (s, m) => s + m.amountMinor),
          100,
        );
        expect(byRates, {
          'vat10': const Money(31, 'RUB'),
          'vat22': const Money(69, 'RUB'),
        });

        expect(
          divRoundedBigInt(
            BigInt.from(5),
            BigInt.two,
            RoundingMode.halfAwayFromZero,
          ),
          BigInt.from(3),
        );
        expect(
          divRoundedBigInt(
            BigInt.from(-5),
            BigInt.two,
            RoundingMode.halfAwayFromZero,
          ),
          BigInt.from(-3),
        );
        expect(roundHalfAwayFromZero(BigInt.zero, BigInt.two), BigInt.zero);
        expect(
          roundHalfAwayFromZero(BigInt.from(5), BigInt.two),
          BigInt.from(3),
        );
        expect(
          roundHalfAwayFromZero(BigInt.from(-5), BigInt.two),
          BigInt.from(-3),
        );
        expect(
          roundHalfAwayFromZero(BigInt.from(4), BigInt.from(3)),
          BigInt.one,
        );
        expect(
          roundHalfAwayFromZero(BigInt.from(-5), BigInt.from(3)),
          BigInt.from(-2),
        );
        expect(
          () => roundHalfAwayFromZero(BigInt.one, BigInt.zero),
          throwsArgumentError,
        );
      },
    );
  });
}
