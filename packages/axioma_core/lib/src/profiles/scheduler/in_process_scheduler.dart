import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Timer-backed scheduler. Executions of one task key never overlap; ticks
/// arriving while it runs are skipped. Stop/cancel drain admitted executions.
final class InProcessScheduler extends Scheduler {
  /// Creates a scheduler using the canonical envelope factory.
  InProcessScheduler({
    required this.envelopeFactory,
    required this.clock,
    this.drainTimeout = const Duration(seconds: 30),
    this.onError,
  }) {
    if (drainTimeout <= Duration.zero) {
      throw ArgumentError.value(
        drainTimeout,
        'drainTimeout',
        'Must be positive',
      );
    }
  }

  /// A timeout leaves resources owned by the host open for a later drain retry.
  final Duration drainTimeout;

  /// Observes task failures. Without an observer, the execution Zone receives
  /// the error. A task failure never triggers an automatic immediate retry.
  final void Function(String key, Object error, StackTrace stackTrace)? onError;

  /// Factory used only to mint fresh tick roots.
  final EnvelopeFactory envelopeFactory;

  /// Sole wall-clock boundary for scheduling and task context.
  final Clock clock;
  final Map<String, ScheduledTask> _tasks = {};
  final Map<String, Timer> _timers = {};
  final Map<String, Future<void>> _active = {};
  bool _started = false;
  Future<void>? _stopping;

  @override
  Future<void> register(ScheduledTask task) async {
    if (task.key.isEmpty) {
      throw ArgumentError.value(task.key, 'task.key', 'Must not be empty');
    }
    if ((task.every == null) == (task.at == null)) {
      throw ArgumentError('Exactly one of every or at must be provided');
    }
    if (task.every case final every? when every <= Duration.zero) {
      throw ArgumentError.value(every, 'task.every', 'Must be positive');
    }
    if (task.at case final at? when !at.isUtc) {
      throw ArgumentError.value(at, 'task.at', 'Must be UTC');
    }
    if (_stopping != null) throw StateError('Scheduler is draining');
    if (_tasks.containsKey(task.key)) {
      throw StateError('Scheduled task already registered: ${task.key}');
    }
    _tasks[task.key] = task;
    if (_started) _schedule(task);
  }

  @override
  Future<void> cancel(String key) async {
    _tasks.remove(key);
    _timers.remove(key)?.cancel();
    await _active[key]?.timeout(drainTimeout);
  }

  @override
  Future<void> start() async {
    if (_started) return;
    if (_stopping != null || _active.isNotEmpty) {
      throw StateError('Scheduler is still draining');
    }
    _started = true;
    _tasks.values.forEach(_schedule);
  }

  void _schedule(ScheduledTask task) {
    if (task.every case final interval?) {
      _timers[task.key] = Timer.periodic(
        interval,
        (_) => _admit(task),
      );
      return;
    }
    final at = task.at!;
    if (!at.isUtc) {
      throw ArgumentError.value(at, 'task.at', 'Must be UTC');
    }
    final delay = at.difference(clock.nowUtc());
    _timers[task.key] = Timer(
      delay.isNegative ? Duration.zero : delay,
      () => _admit(task),
    );
  }

  void _admit(ScheduledTask task) {
    if (!_started ||
        !identical(_tasks[task.key], task) ||
        _active.containsKey(task.key)) {
      return;
    }
    final finished = Completer<void>();
    _active[task.key] = finished.future;
    unawaited(() async {
      try {
        await _run(task);
      } on Object catch (error, stackTrace) {
        final observer = onError;
        if (observer == null) {
          Zone.current.handleUncaughtError(error, stackTrace);
        } else {
          observer(task.key, error, stackTrace);
        }
      } finally {
        unawaited(_active.remove(task.key));
        finished.complete();
      }
    }());
  }

  Future<void> _run(ScheduledTask task) async {
    final root = envelopeFactory.mintRoot();
    await Observability.runWithContext(
      TelemetryContext(correlationId: root.toUlid()),
      () => task.run(
        TaskContext(
          correlationId: root,
          tickAt: clock.nowUtc(),
          orgId: task.orgId,
        ),
      ),
    );
  }

  @override
  Future<void> stop() =>
      _stopping ??= _stop().whenComplete(() => _stopping = null);

  Future<void> _stop() async {
    _started = false;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    await Future.wait(_active.values).timeout(drainTimeout);
  }
}
