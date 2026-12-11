import 'package:sp27_obs_sink/obs.dart';
import 'package:test/test.dart';

class BrokenSink implements ObservabilitySink {
  @override
  void record(TelemetryEvent event) => throw StateError('offline');
  @override
  List<TelemetryEvent> export() => [];
  @override
  void purge() {}
}

void main() {
  test('root and child carry one correlation through bus and telemetry', () {
    final sink = RingBufferSink(
      quotas: {for (final s in Signal.values) s: 4},
      allowedCodes: {'command.dispatch'},
    );
    final factory = EnvelopeFactory();
    final root = factory.root<Object>('post');
    final child = factory.child<Object>(root, 'sync');
    final bus = CommandBus(sink);
    final result = bus.dispatch(
      root,
      (_) => bus.dispatch(child, (_) {
        expect(currentCorrelationId, root.correlationId);
        return 'done';
      }),
    );
    expect(result, 'done');
    expect(child.correlationId, root.correlationId);
    expect(child.causationId, root.commandId);
    expect(
      CorrelationId.traceHex(root.correlationId),
      matches(RegExp(r'^[0-9a-f]{32}$')),
    );
    expect(sink.export().map((event) => event.correlationId).toSet(), {
      root.correlationId,
    });
  });

  test('hand-rolled envelope without correlation is rejected', () {
    final bus = CommandBus(
      RingBufferSink(
        quotas: {for (final s in Signal.values) s: 2},
        allowedCodes: {
          'command.dispatch',
          'first',
          'second',
          'third',
          'fourth',
        },
      ),
    );
    expect(
      () => bus.dispatch(
        const CommandEnvelope(commandId: 'x', correlationId: '', command: 1),
        (x) => x,
      ),
      throwsFormatException,
    );
  });

  test(
    'bounded ring drops debug, evicts oldest, sanitizes twice and purges',
    () {
      final id = CorrelationId.mint();
      final sink = RingBufferSink(
        quotas: {for (final s in Signal.values) s: 2},
        allowedCodes: {'first', 'second', 'third', 'fourth'},
      );
      TelemetryEvent event(
        String code,
        Level level,
        Map<String, Object> fields,
      ) => TelemetryEvent(
        signal: Signal.log,
        level: level,
        code: code,
        correlationId: id,
        fields: fields,
      );
      sink.record(
        event('first', Level.debug, {'memo': 'secret', 'duration_ms': 2}),
      );
      sink.record(
        event('second', Level.info, {
          'amount_minor': 9000,
          'error_code': 'TIMEOUT',
        }),
      );
      sink.record(event('third', Level.debug, {}));
      expect(sink.dropped, 1);
      sink.record(event('undeclared', Level.info, {}));
      expect(sink.dropped, 2);
      sink.record(event('fourth', Level.error, {'email': 'a@example.org'}));
      expect(sink.length(Signal.log), 2);
      expect(sink.evicted, 1);
      expect(sink.export().map((item) => item.code), ['second', 'fourth']);
      expect(sink.export().first.fields, {'error_code': 'TIMEOUT'});
      sink.purge();
      expect(sink.export(), isEmpty);
    },
  );

  test('sink failure does not fail command', () {
    final result = CommandBus(
      BrokenSink(),
    ).dispatch(EnvelopeFactory().root(4), (x) => x + 1);
    expect(result, 5);
  });
}
