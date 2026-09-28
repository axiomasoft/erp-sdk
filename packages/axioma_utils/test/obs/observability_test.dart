import 'dart:async';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

final class FailingSink extends ObservabilitySink {
  @override
  void record(TelemetryEvent event) => throw StateError('secret stack payload');
}

final class RecordingSink extends ObservabilitySink {
  final events = <TelemetryEvent>[];
  @override
  void record(TelemetryEvent event) => events.add(event);
}

void main() {
  test('exporter failure cannot change a business operation result', () async {
    final clock = FixedClock(DateTime.utc(2026, 9, 28));
    final context = TelemetryContext(
      correlationId: UuidV7UlidGenerator(clock).next(),
    );
    final obs = Observability(
      clock: clock,
      allowedCodes: {'business.post'},
      sink: FailingSink(),
    );
    final result = await Observability.runWithContext(context, () async {
      await Future<void>.delayed(Duration.zero);
      obs
        ..log('business.post', {'count': 1})
        ..captureException('business.post', errorCode: 'POST_FAILED');
      return 'committed';
    });
    expect(result, 'committed');
    expect(Observability.currentContext, isNull);
  });

  test('async correlation and one-shot spans retain no free text', () async {
    final clock = FixedClock(DateTime.utc(2026, 9, 28));
    final context = TelemetryContext(
      correlationId: UuidV7UlidGenerator(clock).next(),
    );
    final sink = RecordingSink();
    final obs = Observability(
      clock: clock,
      allowedCodes: {'sync.run'},
      sink: sink,
    );
    await Observability.runWithContext(context, () async {
      final span = obs.startSpan('sync.run');
      await Future<void>.delayed(Duration.zero);
      obs
        ..log('sync.run', {
          'count': 1,
          'message': 'alice@example.com',
          'path': '/home/alice',
          'amountMinor': 100,
          'token': 'Bearer secret',
        })
        ..log('dependency.raw', {'count': 2})
        ..captureException('sync.run', errorCode: 'alice@example.com')
        ..endSpan(span)
        ..endSpan(span);
    });
    expect(sink.events.length, 3);
    expect(sink.events.first.fields, {'count': 1});
    expect(sink.events[1].fields, isEmpty);
    expect(sink.events.last.fields, {'duration_ms': 0});
    expect(sink.events.every((event) => event.context == context), true);
  });
}
