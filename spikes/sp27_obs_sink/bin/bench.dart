import 'dart:convert';
import 'package:sp27_obs_sink/obs.dart';

void main() {
  final sink = RingBufferSink(
    quotas: {for (final s in Signal.values) s: 1024},
    allowedCodes: {'bench.append'},
  );
  final id = CorrelationId.mint();
  const count = 100000;
  final event = TelemetryEvent(
    signal: Signal.log,
    level: Level.info,
    code: 'bench.append',
    correlationId: id,
    fields: const {'duration_ms': 1},
  );
  final watch = Stopwatch()..start();
  for (var i = 0; i < count; i++) {
    sink.record(event);
  }
  watch.stop();
  print(
    jsonEncode({
      'iterations': count,
      'elapsed_us': watch.elapsedMicroseconds,
      'mean_us': watch.elapsedMicroseconds / count,
      'retained': sink.length(Signal.log),
      'evicted': sink.evicted,
    }),
  );
}
