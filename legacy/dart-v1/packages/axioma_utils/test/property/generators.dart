import 'dart:math';

const minInt64 = -0x8000000000000000;
const maxInt64 = 0x7fffffffffffffff;

int ordinaryAmount(Random random) {
  final magnitude =
      random.nextInt(1000000000) * 1000000 + random.nextInt(1000000);
  return random.nextBool() ? magnitude : -magnitude;
}

int sampleAmount(Random random) {
  if (random.nextInt(10) < 2) {
    const edges = [0, 1, -1, 1 << 62, -(1 << 62), maxInt64, minInt64 + 1];
    return edges[random.nextInt(edges.length)];
  }
  return ordinaryAmount(random);
}

List<int> sampleWeights(Random random) {
  final weights = List.generate(
    1 + random.nextInt(40),
    (_) => random.nextInt(4) == 0 ? 0 : random.nextInt(1000001),
  );
  if (weights.every((w) => w == 0)) weights[0] = 1;
  return weights;
}
