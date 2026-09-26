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
