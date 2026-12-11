import 'package:axioma_contracts/axioma_contracts.dart';

// allocation.dart
/// Exact minor-unit distribution extensions using Hamilton largest-remainder.
extension MoneyAllocation on Money {
  /// Распределяет сумму по весам БЕЗ потери минорных единиц: Σ результата
  /// == this (инвариант).
  /// Алгоритм largest-remainder: floor-доли, затем остаток раздаётся по
  /// убыванию дробного остатка; при равенстве — меньший индекс (детерминизм,
  /// §9.2 «Округление»).
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty) throw ArgumentError('weights must be non-empty');
    if (weights.any((w) => w < 0)) throw ArgumentError('weights must be >= 0');
    final bigWeights = [for (final w in weights) BigInt.from(w)];
    final distributed = _hamiltonDistribute(
      amountMinor: amountMinor,
      weights: bigWeights,
      tieBreak: (a, b) => a.compareTo(b),
    );
    return [
      for (final share in distributed) Money(checkedToInt(share), currencyCode),
    ];
  }

  /// Поровну на n частей (расхождение ≤ 1 минорной единицы между частями).
  List<Money> allocateEvenly(int parts) {
    if (parts <= 0) {
      throw ArgumentError.value(parts, 'parts', 'Must be positive');
    }
    return allocate(List<int>.filled(parts, 1));
  }

  /// Top-down Hamilton largest-remainder allocation across keyed [buckets].
  ///
  /// Uses Euclidean floor/remainder (`product = |total| * weight`,
  /// `q = product ~/ sumWeights`, `rem = product % sumWeights`), deterministic
  /// tie-break `(-remainder, -weight, key ASC)` and exact sign antisymmetry
  /// `(-m).allocateKeyed(w) == -(m.allocateKeyed(w))`.
  Map<String, Money> allocateKeyed(
    List<({String key, BigInt weight})> buckets,
  ) {
    if (buckets.isEmpty) {
      throw ArgumentError.value(buckets, 'buckets', 'Must be non-empty');
    }
    final seen = <String>{};
    for (final bucket in buckets) {
      if (bucket.weight < BigInt.zero) {
        throw ArgumentError.value(
          bucket.weight,
          'weight',
          'weights must be >= 0',
        );
      }
      if (!seen.add(bucket.key)) {
        throw ArgumentError.value(
          bucket.key,
          'buckets',
          'Duplicate bucket key',
        );
      }
    }
    final sorted = [...buckets]..sort((a, b) => a.key.compareTo(b.key));
    final distributed = _hamiltonDistribute(
      amountMinor: amountMinor,
      weights: [for (final b in sorted) b.weight],
      tieBreak: (a, b) {
        final byWeight = sorted[b].weight.compareTo(sorted[a].weight);
        return byWeight != 0
            ? byWeight
            : sorted[a].key.compareTo(sorted[b].key);
      },
    );
    return Map<String, Money>.unmodifiable({
      for (var i = 0; i < sorted.length; i++)
        sorted[i].key: Money(checkedToInt(distributed[i]), currencyCode),
    });
  }

  /// Distributes this money amount across keyed [rates] (`rateNano >= 0`,
  /// sum > 0) through `allocateKeyed` without per-item rounding drift.
  Map<String, Money> allocateByRates(
    List<({String key, int rateNano})> rates,
  ) => allocateKeyed([
    for (final r in rates) (key: r.key, weight: BigInt.from(r.rateNano)),
  ]);
}

/// Top-level convenience wrapper for [MoneyAllocation.allocateKeyed].
Map<String, Money> allocateKeyed(
  Money total,
  List<({String key, BigInt weight})> buckets,
) => total.allocateKeyed(buckets);

/// Top-level convenience wrapper for [MoneyAllocation.allocateByRates].
Map<String, Money> allocateByRates(
  Money total,
  List<({String key, int rateNano})> rates,
) => total.allocateByRates(rates);

List<BigInt> _hamiltonDistribute({
  required int amountMinor,
  required List<BigInt> weights,
  required int Function(int a, int b) tieBreak,
}) {
  final sumWeights = weights.fold<BigInt>(BigInt.zero, (a, b) => a + b);
  if (sumWeights <= BigInt.zero) {
    throw ArgumentError('sum of weights must be > 0');
  }
  final negative = amountMinor < 0;
  final absTotal = BigInt.from(amountMinor).abs();

  final base = List<BigInt>.filled(weights.length, BigInt.zero);
  final rem = List<BigInt>.filled(weights.length, BigInt.zero);
  var assigned = BigInt.zero;
  for (var i = 0; i < weights.length; i++) {
    final product = absTotal * weights[i];
    base[i] = product ~/ sumWeights;
    rem[i] = product % sumWeights;
    assigned += base[i];
  }
  final leftover = (absTotal - assigned).toInt();
  final order = List<int>.generate(weights.length, (i) => i)
    ..sort((a, b) {
      final byRem = rem[b].compareTo(rem[a]);
      return byRem != 0 ? byRem : tieBreak(a, b);
    });
  for (var k = 0; k < leftover; k++) {
    base[order[k]] += BigInt.one;
  }
  return [
    for (var i = 0; i < weights.length; i++)
      if (negative) -base[i] else base[i],
  ];
}
