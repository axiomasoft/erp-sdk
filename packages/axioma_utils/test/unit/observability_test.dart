import 'dart:async';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

void main() {
  final root = TelemetryContext(
    correlationId: Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV'),
  );

  test('same 128 bits produce canonical ULID and 32-hex OTLP id', () {
    expect(root.traceHex, '01563e3ab5d3d6764c61efb99302bd5b');
    expect(
      TelemetryContext(correlationId: Ulid.fromBytes(Uint8List(16))).traceHex,
      '0' * 32,
    );
  });

  test(
    'filters unknown codes and PII before the sink; fields are immutable',
    () {
      final clock = FixedClock(DateTime.utc(2026));
      final sink = _RecordingSink();
      final obs = Observability(
        clock: clock,
        sink: sink,
        allowedCodes: {'command.dispatch', 'command.error'},
      );
      final logger = AxiomaLogger(obs);
      Observability.runWithContext(root, () {
        logger
          ..log('command.dispatch', {
            'retry_count': 2,
            'offline': true,
            'duration_ms': 3,
            'error_code': 'BUSY',
            'email': 'secret@example.invalid',
            'amount_minor': 100,
            'document': {'name': 'secret'},
          })
          ..log('freeform secret', {'duration_ms': 1});
        obs
          ..log('command.dispatch', {
            'retry_count': -1,
            'offline': 'secret',
            'error_code': 'private message',
          })
          ..captureException('command.error', errorCode: 'BUSY');
      });
      obs.log(
        'command.dispatch',
        const {},
      ); // Unseeded requests do not invent ids.
      expect(sink.events.length, 3);
      expect(sink.events.first.fields, {
        'retry_count': 2,
        'offline': true,
        'duration_ms': 3,
        'error_code': 'BUSY',
      });
      expect(sink.events[1].fields, isEmpty);
      expect(sink.events.last.level, TelemetryLevel.error);
      expect(sink.events.last.fields, {'error_code': 'BUSY'});
      expect(sink.events.every((e) => e.context == root), isTrue);
      expect(sink.events.first.occurredAt, clock.nowUtc());
      expect(
        () => sink.events.first.fields['email'] = 'x',
        throwsUnsupportedError,
      );
    },
  );

  test('metrics and spans retain correlation; end records once', () {
    final clock = FixedClock(DateTime.utc(2026));
    final sink = _RecordingSink();
    final obs = Observability(
      clock: clock,
      sink: sink,
      allowedCodes: {'command.count', 'command.duration'},
    );
    final span = Observability.runWithContext(root, () {
      obs.metric('command.count', 3);
      return obs.startSpan('command.duration');
    });
    clock.advance(const Duration(milliseconds: 5));
    obs
      ..endSpan(span)
      ..endSpan(span);
    expect(sink.events.length, 2);
    expect(sink.events.first.signal, TelemetrySignal.metric);
    expect(sink.events.first.fields, {'count': 3});
    expect(sink.events.last.signal, TelemetrySignal.span);
    expect(sink.events.last.context, root);
    expect(sink.events.last.fields, {'duration_ms': 5});
    expect(() => obs.metric('command.count', -1), throwsArgumentError);
  });

  test(
    'concurrent asynchronous contexts stay isolated and restore parent',
    () async {
      final other = TelemetryContext(
        correlationId: Ulid.fromBytes(Uint8List(16)..[15] = 1),
      );
      final sink = _RecordingSink();
      final obs = Observability(
        clock: FixedClock(DateTime.utc(2026)),
        sink: sink,
        allowedCodes: {'request.read'},
      );
      await Future.wait([
        for (final context in [root, other])
          Observability.runWithContext(context, () async {
            await Future<void>.delayed(Duration.zero);
            obs.log('request.read', const {});
            expect(Observability.currentContext, same(context));
            Observability.runWithContext(
              other,
              () => expect(Observability.currentContext, same(other)),
            );
            expect(Observability.currentContext, same(context));
          }),
      ]);
      expect(sink.events.map((e) => e.context), containsAll([root, other]));
      expect(Observability.currentContext, isNull);
      expect(
        () => Observability.runWithContext(
          root,
          () => throw StateError('business failure'),
        ),
        throwsStateError,
      );
      expect(Observability.currentContext, isNull);
    },
  );

  test('sink failures and no-op collection preserve business outcomes', () {
    for (final sink in [const NoopObservabilitySink(), _ThrowingSink()]) {
      final obs = Observability(
        clock: FixedClock(DateTime.utc(2026)),
        sink: sink,
        allowedCodes: {'command.dispatch'},
      );
      final result = Observability.runWithContext(root, () {
        obs.log('command.dispatch', const {});
        return 42;
      });
      expect(result, 42);
    }
  });
}

final class _RecordingSink extends ObservabilitySink {
  final events = <TelemetryEvent>[];
  @override
  void record(TelemetryEvent event) => events.add(event);
}

final class _ThrowingSink extends ObservabilitySink {
  @override
  void record(TelemetryEvent event) => throw StateError('offline');
}
