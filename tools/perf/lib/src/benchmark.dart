import 'dart:async';

int nearestRank(List<int> samples, double p) {
  if (samples.isEmpty || p <= 0 || p > 1)
    throw ArgumentError('samples and 0<p<=1 required');
  final sorted = [...samples]..sort();
  return sorted[(p * sorted.length).ceil() - 1];
}

Future<Map<String, Object>> bench(
  FutureOr<void> Function() op, {
  int warmup = 10,
  int iterations = 1000,
}) async {
  if (warmup < 0 || iterations < 1)
    throw ArgumentError('Invalid sample counts');
  for (var i = 0; i < warmup; i++) {
    await op();
  }
  final samples = <int>[];
  for (var i = 0; i < iterations; i++) {
    final sw = Stopwatch()..start();
    await op();
    sw.stop();
    samples.add(sw.elapsedMicroseconds);
  }
  return {
    'p50_us': nearestRank(samples, .5),
    'p95_us': nearestRank(samples, .95),
    'p99_us': nearestRank(samples, .99),
    'iterations': iterations,
    'warmup': warmup,
    'percentile': 'nearest-rank',
    'samples_us': samples,
  };
}
