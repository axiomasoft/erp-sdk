import 'package:axioma_contracts/axioma_contracts.dart';

// allocation.dart
/// Exact minor-unit distribution extensions.
extension MoneyAllocation on Money {
  /// Распределяет сумму по весам БЕЗ потери минорных единиц: Σ результата
  /// == this (инвариант).
  /// Алгоритм largest-remainder: floor-доли, затем остаток раздаётся по
  /// убыванию
  /// дробного остатка; при равенстве — меньший индекс (детерминизм, §9.2
  /// «Округление»).
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty) throw ArgumentError('weights must be non-empty');
    if (weights.any((w) => w < 0)) throw ArgumentError('weights must be >= 0');
    final den = weights.fold<BigInt>(BigInt.zero, (a, b) => a + BigInt.from(b));
    if (den == BigInt.zero) throw ArgumentError('sum of weights must be > 0');

    // Compute on the absolute amount, then restore the original sign.
    final negative = amountMinor < 0;
    final total = BigInt.from(amountMinor).abs();

    final base = List<BigInt>.filled(weights.length, BigInt.zero);
    final rem = List<BigInt>.filled(weights.length, BigInt.zero);
    var assigned = BigInt.zero;
    for (var i = 0; i < weights.length; i++) {
      final exact =
          total * BigInt.from(weights[i]); // числитель точной доли (exact/den)
      base[i] = exact ~/ den; // floor (аргументы неотрицательны)
      rem[i] = exact % den; // «дробная часть» × den
      assigned += base[i];
    }
    final leftover = (total - assigned)
        .toInt(); // 0 <= leftover < weights.length

    final order = List<int>.generate(weights.length, (i) => i)
      ..sort((a, b) {
        final byRem = rem[b].compareTo(rem[a]); // убывание остатка
        return byRem != 0 ? byRem : a.compareTo(b); // tie-break: меньший индекс
      });
    for (var k = 0; k < leftover; k++) {
      base[order[k]] += BigInt.one;
    }

    return [
      for (var i = 0; i < weights.length; i++)
        Money(checkedToInt(negative ? -base[i] : base[i]), currencyCode),
    ];
  }

  /// Поровну на n частей (расхождение ≤ 1 минорной единицы между частями).
  List<Money> allocateEvenly(int parts) {
    if (parts <= 0) {
      throw ArgumentError.value(parts, 'parts', 'Must be positive');
    }
    return allocate(List<int>.filled(parts, 1));
  }
}
