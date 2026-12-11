import 'dart:async';

import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:riverpod/riverpod.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  InProcessScheduler scheduler({
    Duration timeout = const Duration(seconds: 1),
    void Function(String, Object, StackTrace)? onError,
  }) {
    final clock = FixedClock(DateTime.utc(2026));
    return InProcessScheduler(
      clock: clock,
      envelopeFactory: EnvelopeFactory(
        ids: UuidV7UlidGenerator(clock),
        clock: clock,
      ),
      drainTimeout: timeout,
      onError: onError,
    );
  }

  test('stop drains admitted work and serializes periodic ticks', () async {
    final subject = scheduler();
    final entered = Completer<void>();
    final release = Completer<void>();
    var calls = 0;
    await subject.register(
      ScheduledTask(
        key: 'sync',
        every: const Duration(milliseconds: 1),
        run: (_) async {
          calls++;
          if (!entered.isCompleted) entered.complete();
          await release.future;
        },
      ),
    );
    await subject.start();
    await entered.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, 1);
    var stopped = false;
    final stopping = subject.stop().then((_) => stopped = true);
    await Future<void>.delayed(Duration.zero);
    expect(stopped, isFalse);
    release.complete();
    await stopping;
    expect(calls, 1);
    expect(stopped, isTrue);
  });

  test(
    'drain timeout is explicit and can be retried after work completes',
    () async {
      final subject = scheduler(timeout: const Duration(milliseconds: 10));
      final entered = Completer<void>();
      final release = Completer<void>();
      await subject.register(
        ScheduledTask(
          key: 'once',
          at: DateTime.utc(2026),
          run: (_) async {
            entered.complete();
            await release.future;
          },
        ),
      );
      await subject.start();
      await entered.future;
      await expectLater(subject.stop(), throwsA(isA<TimeoutException>()));
      await expectLater(subject.start(), throwsStateError);
      release.complete();
      await subject.stop();
    },
  );

  test(
    'cancel drains its own task and a failure reaches the observer',
    () async {
      final failure = StateError('task failed');
      final observed = Completer<Object>();
      final subject = scheduler(
        onError: (key, error, stack) {
          expect(key, 'once');
          observed.complete(error);
        },
      );
      final entered = Completer<void>();
      final release = Completer<void>();
      await subject.register(
        ScheduledTask(
          key: 'once',
          at: DateTime.utc(2026),
          run: (_) async {
            entered.complete();
            await release.future;
            throw failure;
          },
        ),
      );
      await subject.start();
      await entered.future;
      var cancelled = false;
      final cancelling = subject.cancel('once').then((_) => cancelled = true);
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isFalse);
      release.complete();
      expect(await observed.future, same(failure));
      await cancelling;
      await subject.stop();
    },
  );

  test(
    'kernel keeps resources open when admitted commands cannot drain',
    () async {
      final readiness = KernelReadiness()..markReady();
      final release = Completer<void>();
      final command = readiness.run(() => release.future);
      var closed = 0;
      final shutdown = KernelShutdown(
        scheduler: TestScheduler(),
        readiness: readiness,
        container: ProviderContainer(),
        completedStages: [
          CompletedKernelStage(
            name: 'db',
            stop: () async {
              closed++;
            },
          ),
        ],
        closeStageStream: () async {},
        drainTimeout: const Duration(milliseconds: 10),
      );
      await expectLater(shutdown.run(), throwsA(isA<TimeoutException>()));
      expect(closed, 0);
      expect(() => readiness.run(() async {}), throwsStateError);
      release.complete();
      await command;
      await shutdown.run();
      await shutdown.run();
      expect(closed, 1);
    },
  );
}
