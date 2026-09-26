// Keep scenario setup and actions individually visible.
// ignore_for_file: cascade_invocations

import 'dart:async';

import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('EventBusImpl', () {
    late EventBusImpl bus;
    late TestSink sink;
    setUp(() {
      sink = TestSink();
      final registry = EventTypeRegistry()
        ..register(spec('invoice.paid'))
        ..register(spec('doc.posted'));
      bus = EventBusImpl(
        registry: registry,
        log: AxiomaLogger(
          Observability(
            clock: FixedClock(instant),
            sink: sink,
            allowedCodes: {'events.subscriber_failed'},
          ),
        ),
      );
    });
    test(
      'sync subscribers run inline in descending priority and tie order',
      () async {
        final seen = <int>[];
        for (final (index, n) in [1, 4, 2, 4].indexed) {
          bus.subscribe(
            'invoice.paid',
            (_) async {
              seen.add(index);
            },
            owner: n,
            mode: DeliveryMode.sync,
            priority: n,
          );
        }
        final pending = bus.publish(event());
        expect(seen, [1]);
        await pending;
        expect(seen, [1, 3, 2, 0]);
      },
    );
    test('sync subscriber completion precedes next handler', () async {
      final gate = Completer<void>();
      final seen = <String>[];
      bus.subscribe(
        'invoice.*',
        (_) async {
          seen.add('start');
          await gate.future;
          seen.add('done');
        },
        owner: 'first',
        mode: DeliveryMode.sync,
      );
      bus.subscribe(
        'invoice.*',
        (_) async {
          seen.add('next');
        },
        owner: 'second',
        mode: DeliveryMode.sync,
      );
      final pending = bus.publish(event());
      expect(seen, ['start']);
      gate.complete();
      await pending;
      expect(seen, ['start', 'done', 'next']);
    });
    test(
      'async fan-out starts independently; publish does not await handlers',
      () async {
        final gate = Completer<void>();
        final seen = <int>[];
        bus.subscribe('invoice.*', (_) async {
          seen.add(1);
          await gate.future;
          seen.add(3);
        }, owner: 1);
        bus.subscribe('invoice.*', (_) async {
          seen.add(2);
        }, owner: 2);
        final pending = bus.publish(event());
        expect(seen, isEmpty);
        await pending;
        expect(seen, [1, 2]);
        gate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(seen, [1, 2, 3]);
      },
    );
    test('subscriber failure isolates delivery and logs correlation', () async {
      final seen = <String>[];
      final asyncDelivered = Completer<void>();
      bus.subscribe(
        'invoice.*',
        (_) {
          throw StateError('private secret');
        },
        owner: 'thrower',
        mode: DeliveryMode.sync,
      );
      bus.subscribe(
        'invoice.*',
        (_) async {
          seen.add('sync');
        },
        owner: 'other',
        mode: DeliveryMode.sync,
      );
      bus.subscribe('invoice.*', (_) async {
        seen.add('async');
        asyncDelivered.complete();
      }, owner: 'async');
      final e = event();
      await Observability.runWithContext(
        TelemetryContext(correlationId: id(9)),
        () => bus.publish(e),
      );
      await asyncDelivered.future;
      expect(seen, ['sync', 'async']);
      final log = sink.events.single;
      expect(log.code, 'events.subscriber_failed');
      expect(log.level, TelemetryLevel.error);
      expect(log.context.traceHex, e.correlationId.toOtlpTraceId());
      expect(log.fields, {'error_code': 'EVT_SUBSCRIBER_FAILED'});
    });
    test(
      'asynchronous error after suspension is caught independently',
      () async {
        final gate = Completer<void>();
        final delivered = Completer<void>();
        bus.subscribe('invoice.*', (_) async {
          await gate.future;
          throw ArgumentError('sensitive');
        }, owner: 1);
        bus.subscribe('invoice.*', (_) async {
          delivered.complete();
        }, owner: 2);
        await bus.publish(event());
        await delivered.future;
        expect(sink.events, isEmpty);
        gate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(sink.events.single.code, 'events.subscriber_failed');
      },
    );
    test(
      'wildcard invoice.* matches invoice.paid but not doc.posted',
      () async {
        final seen = <String>[];
        bus.subscribe('invoice.*', (e) async {
          seen.add(e.type.value);
        }, owner: 1);
        await bus.publish(event());
        await bus.publish(event(type: 'doc.posted'));
        expect(seen, ['invoice.paid']);
      },
    );
    test(
      'unsubscribeAll removes every owner subscription and preserves others',
      () async {
        final owner = Object();
        final seen = <int>[];
        for (final mode in DeliveryMode.values) {
          bus.subscribe(
            'invoice.*',
            (_) async {
              seen.add(1);
            },
            owner: owner,
            mode: mode,
          );
        }
        bus.subscribe('invoice.paid', (_) async {
          seen.add(2);
        }, owner: 'other');
        bus.unsubscribeAll(owner);
        bus.unsubscribeAll(owner);
        await bus.publish(event());
        expect(seen, [2]);
      },
    );
    test('owner equality also cancels subscriptions', () async {
      final seen = <int>[];
      bus.subscribe('invoice.*', (_) async {
        seen.add(1);
      }, owner: 'owner');
      bus.unsubscribeAll(['ow', 'ner'].join());
      await bus.publish(event());
      expect(seen, isEmpty);
    });
    test('cancel is idempotent and disables queued async delivery', () async {
      final seen = <int>[];
      final token = bus.subscribe('invoice.*', (_) async {
        seen.add(1);
      }, owner: 1);
      final pending = bus.publish(event());
      token.cancel();
      token.cancel();
      await pending;
      expect(seen, isEmpty);
    });
    test(
      'unload during sync delivery cancels snapshot and queued subscribers',
      () async {
        final seen = <int>[];
        bus.subscribe(
          'invoice.*',
          (_) async {
            bus.unsubscribeAll('plugin');
          },
          owner: 'unloader',
          mode: DeliveryMode.sync,
          priority: 1,
        );
        bus.subscribe(
          'invoice.*',
          (_) async {
            seen.add(1);
          },
          owner: 'plugin',
          mode: DeliveryMode.sync,
        );
        bus.subscribe('invoice.*', (_) async {
          seen.add(2);
        }, owner: 'plugin');
        await bus.publish(event());
        expect(seen, isEmpty);
      },
    );
    test('subscriber-created events inherit delivered root', () async {
      final factory = EnvelopeFactory(
        ids: FixedUlidGenerator([id(8)]),
        clock: FixedClock(instant),
      );
      CorrelationId? root;
      bus.subscribe(
        'invoice.*',
        (_) async {
          await Future<void>.value();
          root = factory
              .event(
                type: const EventType('doc.posted'),
                payload: const {},
                orgId: tenant,
                initiator: actor,
              )
              .correlationId;
        },
        owner: 1,
        mode: DeliveryMode.sync,
      );
      final e = event();
      await bus.publish(e);
      expect(root, e.correlationId);
    });
    test('unregistered publication fails closed', () async {
      await expectLater(
        bus.publish(event(type: 'unknown.event')),
        throwsStateError,
      );
    });
    test('invalid subscription pattern is a programmer error', () {
      expect(
        () => bus.subscribe('invoice.*.paid', (_) async {}, owner: 1),
        throwsArgumentError,
      );
    });
  });
}
