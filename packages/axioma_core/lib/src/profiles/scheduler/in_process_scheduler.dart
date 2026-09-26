import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Timer-backed standalone scheduler with a fresh root correlation per tick.
final class InProcessScheduler extends Scheduler {
  /// Creates a scheduler using the canonical envelope factory.
  InProcessScheduler({required this.envelopeFactory, required this.clock});

  /// Factory used only to mint fresh tick roots.
  final EnvelopeFactory envelopeFactory;

  /// Sole wall-clock boundary for scheduling and task context.
  final Clock clock;
  final Map<String, ScheduledTask> _tasks = {};
  final Map<String, Timer> _timers = {};
  bool _started = false;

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
  }

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _tasks.values.forEach(_schedule);
  }

  void _schedule(ScheduledTask task) {
    if (task.every case final interval?) {
      _timers[task.key] = Timer.periodic(
        interval,
        (_) => unawaited(_run(task)),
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
      () => unawaited(_run(task)),
    );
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
  Future<void> stop() async {
    _started = false;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
