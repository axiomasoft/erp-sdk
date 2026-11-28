import 'dart:convert';

import 'package:axioma_assistant/src/orchestration/orchestration.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Only proposed actions are durable. Confirmation artifacts are never
/// persisted.
final class AssistantQueueSchemaModule extends SchemaModule {
  /// Host includes this only where offline assistant proposals are enabled.
  AssistantQueueSchemaModule();
  @override
  String get key => 'assistant_queue';
  @override
  Set<String> get prefixes => {'ai_'};
  @override
  List<String> get dependencies => ['core'];
  @override
  List<SchemaTable> get tables =>
      durableQueueTables(DurableQueueKind.assistant);
}

/// Fresh inspection capability, minted by this queue after reconnect.
/// It contains no reusable/persisted authorization.
final class PendingActionInspection {
  PendingActionInspection._(this.job, this.confirmation, this._owner);

  /// Exact immutable proposal/revision being inspected.
  final DurableJob job;

  /// Newly prepared host confirmation package, for explicit human signoff.
  final ConfirmationPackage confirmation;
  final Object _owner;
}

/// Offline proposals retain tenant, initiator, arguments and frozen write
/// scope.
/// Effects run only through the existing HostMcpRegistry/CommandBus boundary.
final class AssistantPendingActions {
  /// Authenticated host composes the tenant store, actor and current
  /// availability.
  AssistantPendingActions({
    required this.jobs,
    required this.authority,
    required this.registry,
    required this.clock,
    required this.ids,
    required this.deviceId,
    required this.connected,
  }) {
    Ulid.parse(deviceId);
    if (jobs.kind != DurableQueueKind.assistant ||
        jobs.orgId != registry.orgId ||
        authority.orgId != jobs.orgId) {
      throw ArgumentError('Invalid assistant queue binding');
    }
  }

  /// Dedicated data-owned proposal store.
  final DurableJobStorage jobs;

  /// Explicit host single-writer capability.
  final RuntimeAuthority authority;

  /// Existing tool authorization and execution boundary.
  final HostMcpRegistry registry;

  /// Current UTC source.
  final Clock clock;

  /// Host ULID source.
  final UlidGenerator ids;

  /// Enrolled originating device.
  final String deviceId;

  /// Current host network availability, never selected by a planner.
  final bool Function() connected;
  final Object _identity = Object();

  void _actor(String actorId) {
    final current = registry.actor();
    if (current.subject.id != actorId || current.subject.orgId != jobs.orgId) {
      throw StateError('Pending action belongs to another initiator');
    }
  }

  /// Called by the existing orchestrator when an offline Tier 2+ step is
  /// blocked.
  Future<DurableJob> propose(AssistantPlan plan, AssistantStep step) async {
    final actor = registry.actor().subject;
    _actor(actor.id);
    final tool = registry
        .catalog()
        .where((t) => t.name == step.tool)
        .singleOrNull;
    if (!plan.writeTools.contains(step.tool) ||
        tool == null ||
        tool.tier.level < 2) {
      throw StateError('Offline proposal exceeds frozen scope');
    }
    final frozenScope = plan.writeTools.toList()..sort();
    return jobs.create(
      id: ids.next().toString(),
      deviceId: deviceId,
      key: '${plan.correlationId}:${step.id}',
      actorId: actor.id,
      correlationId: plan.correlationId,
      state: 'queuedReconfirmation',
      now: clock.nowUtc(),
      intent: {
        'tool': step.tool,
        'stepId': step.id,
        'arguments': step.arguments,
        'writeTools': frozenScope,
      },
    );
  }

  /// Reconnect requires a new inspection; no previous confirmation is accepted.
  Future<PendingActionInspection> inspect(String id) async {
    if (!connected()) throw StateError('Reconnect before inspection');
    await authority.verify();
    final job = await jobs.get(id);
    if (job == null || job.state != 'queuedReconfirmation') {
      throw StateError('Proposal unavailable');
    }
    _actor(job.actorId);
    final intent = jsonDecode(job.intent) as Map;
    final tool = intent['tool']! as String;
    if (!(intent['writeTools']! as List).contains(tool)) {
      throw StateError('Invalid frozen scope');
    }
    final confirmation = await registry.prepareConfirmation(
      tool,
      Map<String, Object?>.from(intent['arguments']! as Map),
    );
    _actor(job.actorId);
    if (!connected()) {
      throw StateError('Availability changed during inspection');
    }
    return PendingActionInspection._(job, confirmation, _identity);
  }

  /// Host calls after actual human signoff on [inspection]. Unknown command
  /// outcomes remain dispatching and require receipt reconciliation, never
  /// retry.
  Future<HostToolResult> confirmAndRun(PendingActionInspection inspection) =>
      authority.runExclusive('assistant:$deviceId', () async {
        if (!identical(inspection._owner, _identity) || !connected()) {
          throw StateError('Fresh online inspection required');
        }
        final job = await jobs.get(inspection.job.id);
        if (job == null ||
            job.state != 'queuedReconfirmation' ||
            job.revision != inspection.job.revision) {
          throw StateError('Stale proposal');
        }
        _actor(job.actorId);
        final proof = await registry.confirm(inspection.confirmation);
        _actor(job.actorId);
        if (!connected()) throw StateError('Connection lost before dispatch');
        final sent = await jobs.transition(
          job,
          'dispatching',
          result: const {},
          now: clock.nowUtc(),
        );
        final intent = jsonDecode(job.intent) as Map;
        final result = await registry.invoke(
          intent['tool']! as String,
          Map<String, Object?>.from(intent['arguments']! as Map),
          correlationId: job.correlationId,
          stepId: intent['stepId']! as String,
          confirmation: proof,
          cancelled: () =>
              !connected() || registry.actor().subject.id != job.actorId,
        );
        await jobs.transition(
          sent,
          result.isSuccess ? 'complete' : 'blocked',
          result: {
            'success': result.isSuccess,
            if (result.error != null) 'reason': result.error,
          },
          now: clock.nowUtc(),
        );
        return result;
      });
}
