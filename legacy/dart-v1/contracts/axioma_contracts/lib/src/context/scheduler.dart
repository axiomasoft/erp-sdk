import 'package:axioma_contracts/src/events/correlation.dart';
import 'package:axioma_contracts/src/values/org_id.dart';

/// Context supplied to one scheduled invocation.
final class TaskContext {
  /// Creates a correlated scheduled invocation.
  TaskContext({
    required this.correlationId,
    required this.tickAt,
    this.orgId,
  }) {
    if (!tickAt.isUtc) {
      throw ArgumentError.value(tickAt, 'tickAt', 'Must be UTC');
    }
  }

  /// Fresh root correlation minted for this tick.
  final CorrelationId correlationId;

  /// Injected UTC instant associated with this tick.
  final DateTime tickAt;

  /// Optional tenant for a tenant-scoped task.
  final OrgId? orgId;
}

/// A periodic or one-shot task; exactly one schedule form must be present.
final class ScheduledTask {
  /// Creates a task definition.
  const ScheduledTask({
    required this.key,
    required this.run,
    this.every,
    this.at,
    this.orgId,
  });

  /// Stable task key.
  final String key;

  /// Period for a recurring task.
  final Duration? every;

  /// UTC instant for a one-shot task.
  final DateTime? at;

  /// Optional tenant scope.
  final OrgId? orgId;

  /// Work executed under the tick's correlation context.
  final Future<void> Function(TaskContext context) run;
}

/// Scheduling facet exposed by the root application context.
abstract base class Scheduler {
  /// Creates a scheduler implementation.
  const Scheduler();

  /// Registers one unique task key.
  Future<void> register(ScheduledTask task);

  /// Cancels a task if it exists.
  Future<void> cancel(String key);

  /// Starts execution after the kernel reaches ready.
  Future<void> start();

  /// Stops execution during kernel shutdown.
  Future<void> stop();
}
