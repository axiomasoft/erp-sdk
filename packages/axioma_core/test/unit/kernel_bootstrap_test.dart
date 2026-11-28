import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:riverpod/riverpod.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('KernelBootstrap FSM', () {
    test(
      'stages are config→db→migrations→plugins→projections→ready',
      () async {
        final trace = <String>[];
        final scheduler = TestScheduler(trace: trace);
        final readiness = KernelReadiness();
        final container = ProviderContainer();
        final bootstrap = KernelBootstrap(
          profile: DeployProfile.standalone,
          container: container,
          steps: _steps(trace),
          buildContext: () => testContext(
            authz: FakeAuthz(),
            scheduler: scheduler,
          ),
          scheduler: scheduler,
          readiness: readiness,
        );
        final events = <KernelStageEvent>[];
        final subscription = bootstrap.stages.listen(events.add);

        final result = await bootstrap.run();

        expect(result.isOk, isTrue);
        expect(readiness.isReady, isTrue);
        expect(events.map((event) => event.stage), [
          KernelStage.configLoaded,
          KernelStage.dbOpened,
          KernelStage.migrated,
          KernelStage.pluginsActivated,
          KernelStage.projectionsReady,
          KernelStage.ready,
        ]);
        expect(trace, [
          'start.configLoaded',
          'start.dbOpened',
          'start.migrated',
          'start.pluginsActivated',
          'start.projectionsReady',
          'scheduler.start',
        ]);

        await result.valueOrNull!.shutdown();
        await subscription.cancel();
        expect(readiness.isReady, isFalse);
        expect(trace.skip(6), [
          'scheduler.stop',
          'stop.projectionsReady',
          'stop.pluginsActivated',
          'stop.migrated',
          'stop.dbOpened',
          'stop.configLoaded',
        ]);
      },
    );

    test('migration failure is tagged and later stages do not run', () async {
      final trace = <String>[];
      final scheduler = TestScheduler(trace: trace);
      final readiness = KernelReadiness();
      final container = ProviderContainer();
      final steps = _steps(trace).toList();
      steps[2] = KernelLifecycleStep(
        stage: KernelStage.migrated,
        start: () async {
          trace.add('start.migrated');
          return Result.failure(
            InfraFailure(
              message: 'migration unavailable',
              retryable: true,
            ),
          );
        },
      );
      final bootstrap = KernelBootstrap(
        profile: DeployProfile.standalone,
        container: container,
        steps: steps,
        buildContext: () => testContext(authz: FakeAuthz()),
        scheduler: scheduler,
        readiness: readiness,
      );
      final events = <KernelStageEvent>[];
      final subscription = bootstrap.stages.listen(events.add);
      addTearDown(subscription.cancel);

      final result = await bootstrap.run();

      expect(result.failureOrNull, isA<KernelStageFailure>());
      final failure = result.failureOrNull! as KernelStageFailure;
      expect(failure.stage, KernelStage.migrated);
      expect(failure.retryable, isTrue);
      expect(events.last.stage, KernelStage.failed);
      expect(readiness.isReady, isFalse);
      expect(trace, [
        'start.configLoaded',
        'start.dbOpened',
        'start.migrated',
        'stop.dbOpened',
        'stop.configLoaded',
      ]);
    });
    for (var failureAt = 0; failureAt < 7; failureAt++) {
      for (final isError in [false, true]) {
        test(
          'cleanup at stage $failureAt after '
          '${isError ? 'Error' : 'Exception'}',
          () async {
            final trace = <String>[];
            final original = isError
                ? StateError('startup')
                : Exception('startup');
            final steps = _steps(trace).indexed.map((entry) {
              final step = entry.$2;
              return KernelLifecycleStep(
                stage: step.stage,
                start: () async {
                  if (entry.$1 == failureAt) {
                    Error.throwWithStackTrace(original, StackTrace.current);
                  }
                  return step.start();
                },
                stop: step.stop,
              );
            }).toList();
            final scheduler = _StartupScheduler(
              trace,
              failureAt == 6 ? original : null,
            );
            final readiness = KernelReadiness();
            final bootstrap = KernelBootstrap(
              profile: DeployProfile.standalone,
              container: ProviderContainer(),
              steps: steps,
              buildContext: () {
                if (failureAt == 5) {
                  Error.throwWithStackTrace(original, StackTrace.current);
                }
                return testContext(authz: FakeAuthz());
              },
              scheduler: scheduler,
              readiness: readiness,
            );
            if (isError) {
              await expectLater(bootstrap.run(), throwsA(same(original)));
            } else {
              final result = await bootstrap.run();
              expect(result.failureOrNull, isA<KernelStageFailure>());
            }
            final completed = steps.take(failureAt < 5 ? failureAt : 5);
            expect(trace.where((s) => s.startsWith('stop.')), [
              for (final step in completed.toList().reversed)
                'stop.${step.stage.name}',
            ]);
            expect(
              trace.where((s) => s == 'scheduler.stop').length,
              failureAt == 6 ? 1 : 0,
            );
            expect(readiness.isReady, isFalse);
            expect(bootstrap.cleanupErrors, isEmpty);
          },
        );
      }
    }
    test(
      'failed startup drain retains resources until an explicit retry',
      () async {
        final trace = <String>[];
        final scheduler = _DrainFailureScheduler();
        final bootstrap = KernelBootstrap(
          profile: DeployProfile.standalone,
          container: ProviderContainer(),
          steps: _steps(trace),
          buildContext: () => testContext(authz: FakeAuthz()),
          scheduler: scheduler,
          readiness: KernelReadiness(),
        );
        expect((await bootstrap.run()).isErr, isTrue);
        expect(bootstrap.cleanupPending, isTrue);
        expect(trace.where((s) => s.startsWith('stop.')), isEmpty);
        scheduler.drained = true;
        await bootstrap.retryCleanup();
        expect(bootstrap.cleanupPending, isFalse);
        expect(trace.where((s) => s.startsWith('stop.')), hasLength(5));
        await bootstrap.retryCleanup();
        expect(trace.where((s) => s.startsWith('stop.')), hasLength(5));
      },
    );
    test(
      'cleanup failures are recorded without replacing the startup error',
      () async {
        final trace = <String>[];
        final original = StateError('context');
        final cleanupError = StateError('cleanup');
        final steps = _steps(trace).toList();
        steps[4] = KernelLifecycleStep(
          stage: steps[4].stage,
          start: steps[4].start,
          stop: () async => throw cleanupError,
        );
        final bootstrap = KernelBootstrap(
          profile: DeployProfile.standalone,
          container: ProviderContainer(),
          steps: steps,
          buildContext: () => throw original,
          scheduler: TestScheduler(),
          readiness: KernelReadiness(),
        );
        await expectLater(bootstrap.run(), throwsA(same(original)));
        expect(trace.last, 'stop.configLoaded');
        expect(bootstrap.cleanupErrors.single.error, same(cleanupError));
        expect(bootstrap.cleanupErrors.single.resource, 'projectionsReady');
      },
    );
  });
}

List<KernelLifecycleStep> _steps(List<String> trace) => [
  for (final stage in const [
    KernelStage.configLoaded,
    KernelStage.dbOpened,
    KernelStage.migrated,
    KernelStage.pluginsActivated,
    KernelStage.projectionsReady,
  ])
    KernelLifecycleStep(
      stage: stage,
      start: () async {
        trace.add('start.${stage.name}');
        return const Result.ok(null);
      },
      stop: () async => trace.add('stop.${stage.name}'),
    ),
];

final class _StartupScheduler extends Scheduler {
  _StartupScheduler(this.trace, this.error);
  final List<String> trace;
  final Object? error;
  @override
  Future<void> register(ScheduledTask task) async {}
  @override
  Future<void> cancel(String key) async {}
  @override
  Future<void> start() async {
    if (error case final error?) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  @override
  Future<void> stop() async => trace.add('scheduler.stop');
}

final class _DrainFailureScheduler extends Scheduler {
  bool drained = false;
  @override
  Future<void> register(ScheduledTask task) async {}
  @override
  Future<void> cancel(String key) async {}
  @override
  Future<void> start() async => throw Exception('partial startup');
  @override
  Future<void> stop() async {
    if (!drained) throw Exception('work still active');
  }
}
