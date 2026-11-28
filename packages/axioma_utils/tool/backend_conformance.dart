import 'dart:math';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

// Executed identically on native and wasm. No assert-only gates.
void main() {
  const min = -0x8000000000000000;
  const max = 0x7fffffffffffffff;
  final random = Random(20260721);
  final results = <Object?>[];
  for (var i = 0; i < 1000; i++) {
    final amount = i == 0
        ? min
        : i == 1
        ? max
        : random.nextInt(1000000000) * 1000000000 + random.nextInt(1000000000);
    final weights = [max, max, random.nextInt(1000000)];
    final parts = Money(amount, 'RUB').allocate(weights);
    final total = parts.fold(
      BigInt.zero,
      (sum, part) => sum + BigInt.from(part.amountMinor),
    );
    if (total != BigInt.from(amount)) throw StateError('Allocation lost units');
    results.add(parts.map((p) => p.amountMinor).toList());
    if (i > 1) {
      final rate = random.nextInt(1000000) - 500000;
      for (final mode in RoundingMode.values) {
        results.add(applyRateNano(amount, rate, mode));
      }
    }
  }
  for (final operation in <Object Function()>[
    () => const Money(max, 'RUB') + const Money(1, 'RUB'),
    () => const Money(min, 'RUB') - const Money(1, 'RUB'),
    () => -const Money(min, 'RUB'),
    () => const Money(max, 'RUB') * 2,
  ]) {
    try {
      operation();
      throw StateError('Overflow accepted');
      // Conformance runner verifies the prescribed error contract.
      // ignore: avoid_catching_errors
    } on MoneyOverflowError {
      // Required int64 boundary behavior on both supported backends.
    }
  }
  if (rateNanoFromDecimal(rateFromNano(min)) != min ||
      rateNanoFromDecimal(rateFromNano(max)) != max) {
    throw StateError('Rate precision lost');
  }
  if (const Money(
        1,
        'RUB',
      ).multiplyDecimal(Decimal.parse('2.5'), RoundingMode.halfEven) !=
      const Money(2, 'RUB')) {
    throw StateError('Half-even changed');
  }
  try {
    CanonicalJson.canonicalize('\uD800');
    throw StateError('Unpaired surrogate accepted');
    // Conformance runner verifies the prescribed error contract.
    // ignore: avoid_catching_errors
  } on CanonicalJsonError {
    // Distinct inputs must not merge through replacement encoding.
  }
  results.add({'\u{10000}': 3, '\uE000': 2, 'z': 1});
  final digest = sha256Hex(CanonicalJson.canonicalBytes(results));
  // Byte-identical stdout is the native/wasm acceptance artifact.
  // ignore: avoid_print
  print('1000 cases; int64, rates, rounding, canonical bytes: $digest');
}
