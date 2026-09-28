// Reproduces the arithmetic used by BP-P4-money-utils §3.1 on native Dart.
void main() {
  const min = -0x8000000000000000;
  const max = 0x7fffffffffffffff;
  final totalW = [max, max].fold<int>(0, (a, b) => a + b);
  print('min.amount.abs() = ${min.abs()}');
  print('BigInt.from(min.abs()) = ${BigInt.from(min.abs())}');
  print('BigInt.from(min).abs() = ${BigInt.from(min).abs()}');
  print('sum([max,max]) in int = $totalW');
  print('sum([max,max]) in BigInt = ${BigInt.from(max) + BigInt.from(max)}');
}
