import 'dart:async';

import 'package:axioma_mcp/axioma_mcp.dart';

/// The host chooses availability; no planner or retrieved text can change it.
enum AssistantRoute { cloud, local, deterministic }

enum AssistantPhase {
  planning,
  running,
  verifying,
  complete,
  blocked,
  needConfirmation,
  cancelled,
  timeout,
  queuedReconfirmation,
}

final class AssistantAvailability {
  const AssistantAvailability({
    required this.connected,
    this.localModelAvailable = false,
  });
  final bool connected;
  final bool localModelAvailable;
  AssistantRoute get route => connected
      ? AssistantRoute.cloud
      : localModelAvailable
      ? AssistantRoute.local
      : AssistantRoute.deterministic;
  String get banner => switch (route) {
    AssistantRoute.cloud => 'cloud-enhanced',
    AssistantRoute.local => 'local-only',
    AssistantRoute.deterministic => 'offline-limited',
  };
}

/// An explicit cancellation signal, checked before every tool boundary.
final class AssistantCancellation {
  final Completer<void> _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get cancelled => _cancelled.future;
  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }
}

/// Plan-time write surface supplied by the authenticated host, not the model.
final class AssistantPlan {
  AssistantPlan({
    required this.correlationId,
    required Iterable<String> writeTools,
    required this.instruction,
    Iterable<AssistantData> data = const [],
  }) : writeTools = Set.unmodifiable(writeTools),
       data = List.unmodifiable(data) {
    if (correlationId.isEmpty || instruction.isEmpty) {
      throw ArgumentError('Invalid plan');
    }
  }
  final String correlationId;
  final Set<String> writeTools;
  final String instruction;
  final List<AssistantData> data;
}

/// Retrieved content remains in a distinct data channel.
final class AssistantData {
  const AssistantData(this.source, this.content);
  final String source;
  final String content;
}

final class AssistantStep {
  AssistantStep({
    required this.id,
    required this.tool,
    required Map<String, Object?> arguments,
    Iterable<String> after = const [],
  }) : arguments = Map.unmodifiable(arguments),
       after = Set.unmodifiable(after);
  final String id;
  final String tool;
  final Map<String, Object?> arguments;
  final Set<String> after;
}

/// Planner sees results as data. It does not choose permissions or tiers.
typedef AssistantPlanner =
    Future<List<AssistantStep>> Function(
      AssistantPlan plan,
      List<HostToolResult> results,
    );

final class AssistantProgress {
  AssistantProgress(this.phase, this.banner, this.eta, Iterable<String> history)
    : history = List.unmodifiable(history);
  final AssistantPhase phase;
  final String banner;
  final Duration eta;
  final List<String> history;
}

final class AssistantTurn {
  AssistantTurn(
    this.progress,
    Iterable<HostToolResult> results,
    this.reason, {
    this.proposalId,
  }) : results = List.unmodifiable(results);
  final AssistantProgress progress;
  final List<HostToolResult> results;
  final String reason;

  /// Durable proposal identity, present only after the host confirms storage.
  final String? proposalId;
}

/// Bounded planner/executor/verifier. Cancellation stops future dispatches; an
/// already dispatched write requires command receipt reconciliation, never
/// retry.
final class AssistantOrchestrator {
  AssistantOrchestrator({
    required this.registry,
    required this.availability,
    required this.cloud,
    required this.deterministic,
    this.local,
    this.maxRounds = 8,
    this.maxCalls = 64,
    this.timeout = const Duration(seconds: 30),
    this.onProgress,
    this.queueOffline,
  });
  final HostMcpRegistry registry;
  final AssistantAvailability Function() availability;
  final AssistantPlanner cloud;
  final AssistantPlanner deterministic;
  final AssistantPlanner? local;

  /// Host durable proposal sink. It receives only a frozen plan/blocked step;
  /// no confirmation artifact or execution grant crosses this boundary.
  /// Returns the stored job identity; completing without a receipt is invalid.
  final Future<String> Function(AssistantPlan plan, AssistantStep step)?
  queueOffline;
  final int maxRounds;
  final int maxCalls;
  final Duration timeout;
  final void Function(AssistantProgress)? onProgress;

  AssistantAvailability _effectiveAvailability() {
    final current = availability();
    return AssistantAvailability(
      connected: current.connected,
      localModelAvailable: current.localModelAvailable && local != null,
    );
  }

  Future<AssistantTurn> run(
    AssistantPlan plan,
    AssistantCancellation cancellation, {
    Map<String, ToolConfirmation> confirmations = const {},
  }) async {
    if (maxRounds < 1 || maxCalls < 1 || timeout <= Duration.zero) {
      throw ArgumentError('Execution budget');
    }
    final watch = Stopwatch()..start();
    final history = <String>[];
    final results = <HostToolResult>[];
    final done = <String>{};
    var calls = 0;
    AssistantProgress progress(AssistantPhase phase) {
      final eta = timeout - watch.elapsed;
      final value = AssistantProgress(
        phase,
        _effectiveAvailability().banner,
        eta < Duration.zero ? Duration.zero : eta,
        history,
      );
      onProgress?.call(value);
      return value;
    }

    AssistantTurn finish(
      AssistantPhase phase,
      String reason, {
      String? proposalId,
    }) =>
        AssistantTurn(progress(phase), results, reason, proposalId: proposalId);
    Future<T> bounded<T>(Future<T> operation) {
      final remaining = timeout - watch.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('Turn budget');
      return Future.any<T>([
        operation,
        cancellation.cancelled.then<T>((_) => throw const _Cancelled()),
      ]).timeout(remaining);
    }

    for (var round = 0; round < maxRounds; round++) {
      if (cancellation.isCancelled) {
        return finish(AssistantPhase.cancelled, 'cancelled');
      }
      final current = _effectiveAvailability();
      final planner = switch (current.route) {
        AssistantRoute.cloud => cloud,
        AssistantRoute.local => local ?? deterministic,
        AssistantRoute.deterministic => deterministic,
      };
      try {
        history.add('planning');
        progress(AssistantPhase.planning);
        final steps = await bounded(planner(plan, List.unmodifiable(results)));
        if (steps.isEmpty) return finish(AssistantPhase.complete, 'complete');
        if (steps.map((s) => s.id).toSet().length != steps.length ||
            steps.any((s) => s.id.isEmpty || done.contains(s.id))) {
          return finish(AssistantPhase.blocked, 'duplicate-step');
        }
        if (calls + steps.length > maxCalls) {
          return finish(AssistantPhase.blocked, 'call-budget');
        }
        calls += steps.length;
        final pending = List<AssistantStep>.of(steps);
        while (pending.isNotEmpty) {
          final ready = pending
              .where((s) => s.after.every(done.contains))
              .toList();
          if (ready.isEmpty) {
            return finish(
              AssistantPhase.blocked,
              'dependency-cycle-or-missing',
            );
          }
          // Writes are serialized; read waves can be parallelized by an
          // injected
          // planner without creating a second execution policy boundary.
          for (final step in ready) {
            if (cancellation.isCancelled) {
              return finish(AssistantPhase.cancelled, 'cancelled');
            }
            final tools = {for (final t in registry.catalog()) t.name: t};
            final tool = tools[step.tool];
            if (tool == null) {
              return finish(AssistantPhase.blocked, 'tool_unavailable');
            }
            if (tool.tier != ToolTier.readOnly &&
                !plan.writeTools.contains(step.tool)) {
              return finish(AssistantPhase.blocked, 'write-scope-frozen');
            }
            if (!availability().connected && tool.tier.level >= 2) {
              final sink = queueOffline;
              if (sink == null) {
                return finish(
                  AssistantPhase.blocked,
                  'offline-queue-unavailable',
                );
              }
              final String proposalId;
              try {
                proposalId = await bounded(sink(plan, step));
              } on _Cancelled {
                rethrow;
              } on TimeoutException {
                rethrow;
              } on Object {
                return finish(AssistantPhase.blocked, 'offline-queue-failed');
              }
              if (proposalId.isEmpty) {
                return finish(
                  AssistantPhase.blocked,
                  'offline-queue-invalid-receipt',
                );
              }
              return finish(
                AssistantPhase.queuedReconfirmation,
                'queued-reconfirm',
                proposalId: proposalId,
              );
            }
            history.add('running:${step.id}');
            progress(AssistantPhase.running);
            final result = await bounded(
              registry.invoke(
                step.tool,
                step.arguments,
                correlationId: plan.correlationId,
                stepId: step.id,
                confirmation: confirmations[step.id],
                cancelled: () =>
                    cancellation.isCancelled || watch.elapsed >= timeout,
              ),
            );
            results.add(result);
            if (!result.isSuccess) {
              return finish(
                result.error == 'confirmation_required'
                    ? AssistantPhase.needConfirmation
                    : AssistantPhase.blocked,
                result.error!,
              );
            }
            done.add(step.id);
            pending.remove(step);
          }
        }
        history.add('verifying');
        progress(AssistantPhase.verifying);
      } on _Cancelled {
        return finish(
          AssistantPhase.cancelled,
          'cancelled-in-flight-reconcile',
        );
      } on TimeoutException {
        return finish(AssistantPhase.timeout, 'timeout-in-flight-reconcile');
      } on Exception {
        return finish(AssistantPhase.blocked, 'planner-or-tool-failed');
      }
    }
    return finish(AssistantPhase.blocked, 'round-budget');
  }
}

final class _Cancelled implements Exception {
  const _Cancelled();
}
