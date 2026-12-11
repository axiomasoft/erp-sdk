import 'dart:async';

import 'package:sp6_eventbus/event_bus.dart';
import 'package:test/test.dart';

const _event = EventEnvelope(type: 'invoice.paid', orgId: 'org-1');

void main() {
  test('sync delivery isolates a throwing subscriber', () {
    final bus = EventBus();
    final seen = <String>[];
    bus
      ..subscribe(_event.type, 'bad', (_) => throw StateError('broken'))
      ..subscribe(_event.type, 'good', (_) => seen.add('delivered'));
    final failures = bus.publishSync(_event);
    expect(seen, ['delivered']);
    expect(failures, hasLength(1));
    expect(failures.single.error, isA<StateError>());
  });

  test('async fan-out starts all handlers and isolates failures', () async {
    final bus = EventBus();
    final latch = Completer<void>();
    final started = <String>[];
    bus
      ..subscribe(_event.type, 'slow', (_) async {
        started.add('slow');
        await latch.future;
      })
      ..subscribe(_event.type, 'bad', (_) async {
        started.add('bad');
        throw StateError('broken');
      })
      ..subscribe(_event.type, 'fast', (_) => started.add('fast'));
    final delivery = bus.publishAsync(_event);
    await Future<void>.delayed(Duration.zero);
    expect(started, ['slow', 'bad', 'fast']);
    latch.complete();
    expect((await delivery).single.error, isA<StateError>());
  });

  test('unload removes only the owning module subscriptions', () {
    final bus = EventBus();
    final recorder = RecordingEventBus(bus);
    var first = 0;
    var second = 0;
    final token = bus.subscribe(_event.type, 'module-1', (_) => first++);
    bus.subscribe(_event.type, 'module-2', (_) => second++);
    recorder.publishSync(_event);
    bus
      ..unload('module-1')
      ..unload('module-1');
    recorder.publishSync(_event);
    expect(token.isActive, isFalse);
    expect(first, 1);
    expect(second, 2);
    expect(recorder.events, hasLength(2));
  });
}
