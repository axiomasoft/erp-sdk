import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/lifecycle/kernel_readiness.dart';
import 'package:axioma_core/src/lifecycle/shutdown.dart';
import 'package:axioma_core/src/profiles/deploy_profile.dart';
import 'package:riverpod/riverpod.dart';

/// Monotonic kernel lifecycle states.
enum KernelStage {
  /// No startup work has completed.
  initial,

  /// Configuration and DI overrides are available.
  configLoaded,

  /// Database connection is open.
  dbOpened,

  /// Schema migrations completed.
  migrated,

  /// Plugin contributions are active.
  pluginsActivated,

  /// Projection watermarks are current.
  projectionsReady,

  /// Command dispatch and scheduling are enabled.
  ready,

  /// Startup stopped at the first failed stage.
  failed,
}

/// Observable completion or failure of one kernel stage.
final class KernelStageEvent {
  /// Creates a stage event.
  const KernelStageEvent({
    required this.stage,
    required this.elapsed,
    this.failure,
  });

  /// Completed state, or [KernelStage.failed].
  final KernelStage stage;

  /// Time spent in the attempted stage.
  final Duration elapsed;

  /// Tagged failure when [stage] is failed.
  final Failure? failure;
}

/// Startup operation paired with its reverse shutdown operation.
final class KernelLifecycleStep {
  /// Creates one named lifecycle operation.
  const KernelLifecycleStep({
    required this.stage,
    required this.start,
    this.stop,
  });

  /// State reached after [start] succeeds.
  final KernelStage stage;

  /// Typed startup operation.
  final Future<Result<void>> Function() start;

  /// Optional reverse cleanup operation.
  final Future<void> Function()? stop;
}

/// Infrastructure failure annotated with the startup stage that failed.
final class KernelStageFailure extends InfraFailure {
  /// Wraps a typed failure without losing its diagnostic object.
  KernelStageFailure({required KernelStage stage, required Failure failure})
    : original = failure,
      stage = stage,
      super(
        message: 'Kernel startup failed at ${stage.name}',
        retryable: failure is InfraFailure && failure.retryable,
        cause: failure,
        details: {'stage': stage.name, 'failure_code': failure.code},
      );

  /// Failed lifecycle state.
  final KernelStage stage;

  /// Original typed failure.
  final Failure original;
}

/// Ready kernel and the resources it owns.
final class AxiomaKernel {
  /// Creates a ready kernel.
  const AxiomaKernel({
    required this.context,
    required this.container,
    required this._shutdown,
  });

  /// Fully assembled module context.
  final AxiomaContext context;

  /// Process DI container.
  final ProviderContainer container;

  final KernelShutdown _shutdown;

  /// Stops owned resources in reverse startup order.
  Future<void> shutdown() => _shutdown.run();
}

/// Strict config→db→migrations→plugins→projections→ready state machine.
final class KernelBootstrap {
  /// Creates the lifecycle state machine.
  KernelBootstrap({
    required this.profile,
    required this.container,
    required List<KernelLifecycleStep> steps,
    required this._buildContext,
    required this._scheduler,
    required this._readiness,
    this.drainTimeout = const Duration(seconds: 30),
  }) : _steps = List.unmodifiable(steps) {
    const requiredStages = [
      KernelStage.configLoaded,
      KernelStage.dbOpened,
      KernelStage.migrated,
      KernelStage.pluginsActivated,
      KernelStage.projectionsReady,
    ];
    if (_steps.length != requiredStages.length ||
        !_steps.indexed.every(
          (entry) => entry.$2.stage == requiredStages[entry.$1],
        )) {
      throw ArgumentError.value(
        _steps.map((step) => step.stage.name).toList(),
        'steps',
        'Expected configLoaded, dbOpened, migrated, '
            'pluginsActivated, projectionsReady',
      );
    }
  }

  /// Selected deployment capability matrix.
  final DeployProfile profile;

  /// Process DI container.
  final ProviderContainer container;

  final List<KernelLifecycleStep> _steps;
  final AxiomaContext Function() _buildContext;
  final Scheduler _scheduler;
  final KernelReadiness _readiness;

  /// Maximum command drain wait after a partially started scheduler fails.
  final Duration drainTimeout;
  Future<void> Function()? _rollbackRetry;
  Future<void>? _cleanupAttempt;

  /// Whether active work prevented cleanup; resources remain owned and open.
  bool get cleanupPending => _rollbackRetry != null;

  /// Retries drain before closing startup resources; never re-runs startup.
  /// Diagnostics retain the original startup/cleanup failures.
  Future<void> retryCleanup() async {
    if (_cleanupAttempt case final pending?) return pending;
    final operation = _rollbackRetry;
    if (operation == null) return;
    final pending = _cleanupAttempt = operation();
    try {
      await pending;
    } finally {
      _cleanupAttempt = null;
    }
  }

  final StreamController<KernelStageEvent> _events =
      StreamController<KernelStageEvent>.broadcast(sync: true);
  bool _started = false;
  final _cleanupErrors =
      <({String resource, Object error, StackTrace stackTrace})>[];

  /// Cleanup diagnostics retained separately from the original startup failure.
  List<({String resource, Object error, StackTrace stackTrace})>
  get cleanupErrors => List.unmodifiable(_cleanupErrors);

  /// Lifecycle events for splash and health surfaces.
  Stream<KernelStageEvent> get stages => _events.stream;

  /// Runs every stage once and enables dispatch only after all succeed.
  Future<Result<AxiomaKernel>> run() async {
    if (_started) throw StateError('kernel bootstrap already started');
    _started = true;
    _readiness.markNotReady();
    final completed = <CompletedKernelStage>[];
    var stage = KernelStage.initial;
    var schedulerAttempted = false;
    var succeeded = false;
    final watch = Stopwatch();
    try {
      for (final step in _steps) {
        stage = step.stage;
        watch
          ..reset()
          ..start();
        final result = await step.start();
        watch.stop();
        if (result case Err(:final failure)) {
          final tagged = KernelStageFailure(stage: stage, failure: failure);
          _events.add(
            KernelStageEvent(
              stage: KernelStage.failed,
              elapsed: watch.elapsed,
              failure: tagged,
            ),
          );
          return Result.failure(tagged);
        }
        completed.add(
          CompletedKernelStage(name: stage.name, stop: step.stop),
        );
        _events.add(
          KernelStageEvent(stage: stage, elapsed: watch.elapsed),
        );
      }
      stage = KernelStage.ready;
      watch
        ..reset()
        ..start();
      final context = _buildContext();
      _readiness.markReady();
      schedulerAttempted = true;
      await _scheduler.start();
      _events.add(
        KernelStageEvent(stage: KernelStage.ready, elapsed: watch.elapsed),
      );
      final shutdown = KernelShutdown(
        scheduler: _scheduler,
        readiness: _readiness,
        container: container,
        completedStages: completed,
        closeStageStream: _events.close,
      );
      succeeded = true;
      return Result.ok(
        AxiomaKernel(
          context: context,
          container: container,
          shutdown: shutdown,
        ),
      );
    } on Object catch (error) {
      final failure = KernelStageFailure(
        stage: stage,
        failure: InfraFailure(
          message: 'Kernel startup raised an exception',
          retryable: error is Exception,
          cause: error,
        ),
      );
      _events.add(
        KernelStageEvent(
          stage: KernelStage.failed,
          elapsed: watch.elapsed,
          failure: failure,
        ),
      );
      if (error is! Exception) rethrow;
      return Result.failure(failure);
    } finally {
      if (!succeeded) {
        _rollbackRetry = () =>
            _rollback(completed, stopScheduler: schedulerAttempted);
        await retryCleanup();
      }
    }
  }

  Future<void> _rollback(
    List<CompletedKernelStage> completed, {
    bool stopScheduler = false,
  }) async {
    _readiness.markNotReady();
    Future<void> cleanup(String resource, Future<void> Function() stop) async {
      try {
        await stop();
      } on Object catch (error, stackTrace) {
        _cleanupErrors.add((
          resource: resource,
          error: error,
          stackTrace: stackTrace,
        ));
      }
    }

    try {
      if (stopScheduler) await _scheduler.stop();
      await _readiness.drain(timeout: drainTimeout);
    } on Object catch (error, stackTrace) {
      _cleanupErrors.add((
        resource: 'drain',
        error: error,
        stackTrace: stackTrace,
      ));
      return;
    }
    for (final stage in completed.reversed) {
      if (stage.stop case final stop?) {
        await cleanup(stage.name, stop);
      }
    }
    await cleanup('container', () async => container.dispose());
    await cleanup('stage-stream', _events.close);
    _rollbackRetry = null;
  }
}
