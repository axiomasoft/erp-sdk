import 'dart:convert';

import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_assistant/src/orchestration/orchestration.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Persisted offline proposal row stored in `agt_run` (`AgtSchemaModule`).
/// Replaces legacy `AssistantQueueSchemaModule` (`ai_pending_action`).
final class PendingActionRecord {
  /// Creates an immutable snapshot of one `agt_run` offline proposal.
  const PendingActionRecord({
    required this.id,
    required this.actionId,
    required this.orgId,
    required this.actorId,
    required this.correlationId,
    required this.state,
    required this.revision,
    required this.intent,
  });

  /// Primary `agt_run.id`.
  final String id;

  /// Bound AgenTools `action_id` stream identifier.
  final String actionId;

  /// Tenant identifier.
  final String orgId;

  /// Originating actor identifier.
  final String actorId;

  /// Request correlation identifier.
  final String correlationId;

  /// Current durable state (`queuedReconfirmation`, `dispatching`, `complete`, `blocked`).
  final String state;

  /// Monotonic optimistic revision counter.
  final int revision;

  /// Canonical JSON intent payload.
  final String intent;
}

/// Fresh inspection capability, minted by [AssistantPendingActions] after
/// reconnect. Contains no reusable/persisted authorization.
final class PendingActionInspection {
  PendingActionInspection._(this.job, this.confirmation, this._owner);

  /// Exact immutable proposal/revision being inspected.
  final PendingActionRecord job;

  /// Newly prepared host confirmation proposal, for explicit human signoff.
  final ConfirmationProposal confirmation;
  final Object _owner;
}

/// Offline proposals stored in `AgtSchemaModule` (`agt_session` + `agt_run` +
/// `agt_events`) retaining tenant, initiator, arguments, and frozen write scope.
/// Effects run only through the existing [HostMcpRegistry] / CommandBus boundary.
final class AssistantPendingActions {
  /// Authenticated host composes [AgentoolsStorage], authority, and registry.
  AssistantPendingActions({
    required this.storage,
    required this.authority,
    required this.registry,
    required this.clock,
    required this.ids,
    required this.deviceId,
    required this.connected,
  }) {
    Ulid.parse(deviceId);
    if (storage.orgId.value.toString() != registry.orgId ||
        authority.orgId != registry.orgId) {
      throw ArgumentError('Invalid assistant queue binding');
    }
  }

  /// Tenant-scoped AgenTools SQL store (`agt_*`).
  final AgentoolsStorage storage;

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

  String get _orgStr => storage.orgId.value.toString();

  void _actor(String actorId) {
    final current = registry.actor();
    if (current.subject.id != actorId || current.subject.orgId != _orgStr) {
      throw StateError('Pending action belongs to another initiator');
    }
  }

  /// Reads one persisted proposal record by `agt_run.id`, or `null` if missing.
  /// Automatically migrates matching rows from legacy `ai_pending_action` if
  /// still present.
  Future<PendingActionRecord?> get(String id) => storage.runImmediateTransaction(
    (tx) async => await _getInTx(tx, id) ?? await _migrateSingleLegacy(tx, id),
  );

  /// Migrates any pending rows and journals from legacy `ai_pending_action` +
  /// `ai_pending_action_journal` into `agt_session`, `agt_run`, and `agt_events`.
  /// Safe no-op when legacy tables are not physically present.
  Future<int> migrateLegacyQueue() => storage.runImmediateTransaction((tx) async {
    if (!await tx.hasPhysicalTable('ai_pending_action')) return 0;
    final legacyRows = await tx.query(
      tx.isPostgres
          ? 'SELECT id, actor_id, correlation_id, state, revision, intent, '
                r'created_at, updated_at FROM ai_pending_action WHERE org_id = $1'
          : 'SELECT id, actor_id, correlation_id, state, revision, intent, '
                'created_at, updated_at FROM ai_pending_action WHERE org_id = ?',
      [_orgStr],
    );
    var migrated = 0;
    for (final row in legacyRows) {
      final id = row['id']! as String;
      await _migrateLegacyRow(tx, row);
      migrated++;
      await _deleteLegacyRow(tx, id);
    }
    return migrated;
  });

  Future<PendingActionRecord?> _migrateSingleLegacy(
    AgentoolsSqlSession tx,
    String id,
  ) async {
    if (!await tx.hasPhysicalTable('ai_pending_action')) return null;
    final legacyRows = await tx.query(
      tx.isPostgres
          ? 'SELECT id, actor_id, correlation_id, state, revision, intent, '
                'created_at, updated_at FROM ai_pending_action '
                r'WHERE org_id = $1 AND id = $2'
          : 'SELECT id, actor_id, correlation_id, state, revision, intent, '
                'created_at, updated_at FROM ai_pending_action '
                'WHERE org_id = ? AND id = ?',
      [_orgStr, id],
    );
    if (legacyRows.isEmpty) return null;
    await _migrateLegacyRow(tx, legacyRows.single);
    await _deleteLegacyRow(tx, id);
    return _getInTx(tx, id);
  }

  Future<void> _migrateLegacyRow(
    AgentoolsSqlSession tx,
    Map<String, Object?> row,
  ) async {
    final id = row['id']! as String;
    final actorId = row['actor_id']! as String;
    final correlationId = row['correlation_id']! as String;
    final state = row['state']! as String;
    final revision = (row['revision'] as int?) ?? 1;
    final intentMap =
        jsonDecode(row['intent']! as String) as Map<String, Object?>;
    final toolName = (intentMap['tool'] as String?) ?? 'legacy_tool';
    final nowMs =
        (row['updated_at'] as int?) ?? clock.nowUtc().millisecondsSinceEpoch;
    final createdAt = (row['created_at'] as int?) ?? nowMs;
    final sessionId = ids.next().toString();

    final journalRows = await tx.hasPhysicalTable('ai_pending_action_journal')
        ? await tx.query(
            tx.isPostgres
                ? 'SELECT state, sequence, payload FROM '
                      'ai_pending_action_journal '
                      r'WHERE org_id = $1 AND job_id = $2 ORDER BY sequence ASC'
                : 'SELECT state, sequence, payload FROM '
                      'ai_pending_action_journal '
                      'WHERE org_id = ? AND job_id = ? ORDER BY sequence ASC',
            [_orgStr, id],
          )
        : const <Map<String, Object?>>[];

    final seq = journalRows.isEmpty
        ? revision
        : ((journalRows.last['sequence'] as int?) ?? revision);
    final payload = jsonEncode({
      'correlationId': correlationId,
      'revision': revision,
      'seq': seq,
      'intent': intentMap,
    });

    await tx.execute(
      tx.isPostgres
          ? 'INSERT INTO agt_session '
                '(id, org_id, actor_id, title, taint_mode, created_at, '
                'updated_at) '
                r'VALUES ($1, $2, $3, $4, $5, $6, $7) ON CONFLICT DO NOTHING'
          : 'INSERT OR IGNORE INTO agt_session '
                '(id, org_id, actor_id, title, taint_mode, created_at, '
                'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [sessionId, _orgStr, actorId, toolName, 'clean', createdAt, nowMs],
    );
    await tx.execute(
      tx.isPostgres
          ? 'INSERT INTO agt_run '
                '(id, org_id, session_id, action_id, proposal_id, token_id, '
                'tool_name, status, payload_json, created_at, updated_at) '
                r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) '
                'ON CONFLICT DO NOTHING'
          : 'INSERT OR IGNORE INTO agt_run '
                '(id, org_id, session_id, action_id, proposal_id, token_id, '
                'tool_name, status, payload_json, created_at, updated_at) '
                'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        _orgStr,
        sessionId,
        id,
        id,
        'migrated:$id',
        toolName,
        state,
        payload,
        createdAt,
        nowMs,
      ],
    );

    for (final j in journalRows) {
      final entryJson =
          jsonDecode(j['payload']! as String) as Map<String, Object?>;
      await _appendTransitionEvent(
        tx,
        runId: id,
        state: j['state']! as String,
        actorId: actorId,
        seq: j['sequence']! as int,
        extra: entryJson,
      );
    }
  }

  Future<void> _deleteLegacyRow(AgentoolsSqlSession tx, String id) async {
    if (await tx.hasPhysicalTable('ai_pending_action_journal')) {
      await tx.execute(
        tx.isPostgres
            ? 'DELETE FROM ai_pending_action_journal '
                  r'WHERE org_id = $1 AND job_id = $2'
            : 'DELETE FROM ai_pending_action_journal '
                  'WHERE org_id = ? AND job_id = ?',
        [_orgStr, id],
      );
    }
    if (await tx.hasPhysicalTable('ai_pending_action')) {
      await tx.execute(
        tx.isPostgres
            ? r'DELETE FROM ai_pending_action WHERE org_id = $1 AND id = $2'
            : 'DELETE FROM ai_pending_action WHERE org_id = ? AND id = ?',
        [_orgStr, id],
      );
    }
  }

  /// Returns chronological state transition entries from `agt_events` for [runId].
  Future<List<Map<String, Object?>>> journal(String runId) async {
    return storage.runImmediateTransaction((tx) async {
      final rows = await tx.query(
        tx.isPostgres
            ? 'SELECT kind, payload_json, seq FROM agt_events '
                  r'WHERE org_id = $1 AND action_id = $2 ORDER BY seq ASC'
            : 'SELECT kind, payload_json, seq FROM agt_events '
                  'WHERE org_id = ? AND action_id = ? ORDER BY seq ASC',
        [_orgStr, runId],
      );
      return [
        for (final row in rows)
          jsonDecode(row['payload_json']! as String) as Map<String, Object?>,
      ];
    });
  }

  Future<PendingActionRecord?> _getInTx(
    AgentoolsSqlSession tx,
    String id,
  ) async {
    final rows = await tx.query(
      tx.isPostgres
          ? 'SELECT r.id, r.action_id, r.org_id, r.status, r.payload_json, '
                'r.updated_at, s.actor_id '
                'FROM agt_run r JOIN agt_session s ON s.id = r.session_id '
                r'WHERE r.org_id = $1 AND r.id = $2'
          : 'SELECT r.id, r.action_id, r.org_id, r.status, r.payload_json, '
                'r.updated_at, s.actor_id '
                'FROM agt_run r JOIN agt_session s ON s.id = r.session_id '
                'WHERE r.org_id = ? AND r.id = ?',
      [_orgStr, id],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final payload =
        jsonDecode(row['payload_json']! as String) as Map<String, Object?>;
    return PendingActionRecord(
      id: row['id']! as String,
      actionId: row['action_id']! as String,
      orgId: row['org_id']! as String,
      actorId: row['actor_id']! as String,
      correlationId: payload['correlationId']! as String,
      state: row['status']! as String,
      revision: (payload['revision'] as int?) ?? 1,
      intent: jsonEncode(payload['intent']),
    );
  }

  Future<void> _appendTransitionEvent(
    AgentoolsSqlSession tx, {
    required String runId,
    required String state,
    required String actorId,
    required int seq,
    Map<String, Object?> extra = const {},
  }) async {
    final nowIso = clock.nowUtc().toIso8601String();
    final eventId = ids.next().toString();
    final payloadJson = jsonEncode({'state': state, ...extra});
    await tx.execute(
      tx.isPostgres
          ? 'INSERT INTO agt_events '
                '(id, org_id, action_id, seq, event_id, kind, event_version, spec_rev, '
                'actor_type, actor_id, ts, ts_text, payload_json, prev_hash, content_hash, expected_prev_seq, global_position) '
                r'VALUES ($1, $2, $3, $4, $5, $6, 1, $7, $8, $9, $10, $11, $12, NULL, $13, $14, $15)'
          : 'INSERT INTO agt_events '
                '(id, org_id, action_id, seq, event_id, kind, event_version, spec_rev, '
                'actor_type, actor_id, ts, ts_text, payload_json, prev_hash, content_hash, expected_prev_seq, global_position) '
                'VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?)',
      [
        ids.next().toString(),
        _orgStr,
        runId,
        seq,
        eventId,
        'audit.pending_action',
        'v1',
        'user',
        actorId,
        nowIso,
        nowIso,
        payloadJson,
        sha256TextHex('$runId:$seq:$state'),
        seq - 1,
        seq,
      ],
    );
  }

  /// Called by the orchestrator when an offline Tier 2+ step is blocked.
  Future<PendingActionRecord> propose(
    AssistantPlan plan,
    AssistantStep step,
  ) async {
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
    final key = '${plan.correlationId}:${step.id}';
    final intent = <String, Object?>{
      'tool': step.tool,
      'stepId': step.id,
      'arguments': step.arguments,
      'writeTools': frozenScope,
    };

    return storage.runImmediateTransaction((tx) async {
      // Idempotent lookup by deterministic offline token_id = key.
      final existing = await tx.query(
        tx.isPostgres
            ? r'SELECT id FROM agt_run WHERE org_id = $1 AND token_id = $2'
            : 'SELECT id FROM agt_run WHERE org_id = ? AND token_id = ?',
        [_orgStr, key],
      );
      if (existing.isNotEmpty) {
        return (await _getInTx(tx, existing.single['id']! as String))!;
      }

      final nowMs = clock.nowUtc().millisecondsSinceEpoch;
      final sessionId = ids.next().toString();
      final runId = ids.next().toString();
      final payload = jsonEncode({
        'correlationId': plan.correlationId,
        'revision': 1,
        'seq': 1,
        'intent': intent,
      });

      await tx.execute(
        tx.isPostgres
            ? 'INSERT INTO agt_session '
                  '(id, org_id, actor_id, title, taint_mode, created_at, updated_at) '
                  r'VALUES ($1, $2, $3, $4, $5, $6, $7) ON CONFLICT DO NOTHING'
            : 'INSERT OR IGNORE INTO agt_session '
                  '(id, org_id, actor_id, title, taint_mode, created_at, updated_at) '
                  'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [sessionId, _orgStr, actor.id, step.tool, 'clean', nowMs, nowMs],
      );
      await tx.execute(
        tx.isPostgres
            ? 'INSERT INTO agt_run '
                  '(id, org_id, session_id, action_id, proposal_id, token_id, tool_name, status, payload_json, created_at, updated_at) '
                  r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)'
            : 'INSERT INTO agt_run '
                  '(id, org_id, session_id, action_id, proposal_id, token_id, tool_name, status, payload_json, created_at, updated_at) '
                  'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          runId,
          _orgStr,
          sessionId,
          runId,
          runId,
          key,
          step.tool,
          'queuedReconfirmation',
          payload,
          nowMs,
          nowMs,
        ],
      );
      await _appendTransitionEvent(
        tx,
        runId: runId,
        state: 'queuedReconfirmation',
        actorId: actor.id,
        seq: 1,
      );
      return (await _getInTx(tx, runId))!;
    });
  }

  /// Reconnect requires a new inspection; no previous confirmation is accepted.
  Future<PendingActionInspection> inspect(String id) async {
    if (!connected()) throw StateError('Reconnect before inspection');
    await authority.verify();
    final job = await get(id);
    if (job == null || job.state != 'queuedReconfirmation') {
      throw StateError('Proposal unavailable');
    }
    _actor(job.actorId);
    final intent = jsonDecode(job.intent) as Map<String, Object?>;
    final tool = intent['tool']! as String;
    if (!(intent['writeTools']! as List<Object?>).contains(tool)) {
      throw StateError('Invalid frozen scope');
    }
    final confirmation = await registry.prepareConfirmation(
      tool,
      Map<String, Object?>.from(intent['arguments']! as Map<Object?, Object?>),
    );
    _actor(job.actorId);
    if (!connected()) {
      throw StateError('Availability changed during inspection');
    }
    return PendingActionInspection._(job, confirmation, _identity);
  }

  Future<PendingActionRecord> _transition(
    PendingActionRecord current,
    String nextState, {
    Map<String, Object?> extra = const {},
  }) => storage.runImmediateTransaction((tx) async {
    final rows = await tx.query(
      tx.isPostgres
          ? r'SELECT payload_json FROM agt_run WHERE org_id = $1 AND id = $2'
          : 'SELECT payload_json FROM agt_run WHERE org_id = ? AND id = ?',
      [_orgStr, current.id],
    );
    final existingPayload =
        jsonDecode(rows.single['payload_json']! as String)
            as Map<String, Object?>;
    final nextRev = ((existingPayload['revision'] as int?) ?? 1) + 1;
    final nextSeq = ((existingPayload['seq'] as int?) ?? 1) + 1;
    final nextPayload = jsonEncode({
      ...existingPayload,
      'revision': nextRev,
      'seq': nextSeq,
    });
    final nowMs = clock.nowUtc().millisecondsSinceEpoch;
    await tx.execute(
      tx.isPostgres
          ? r'UPDATE agt_run SET status = $1, payload_json = $2, updated_at = $3 '
                r'WHERE org_id = $4 AND id = $5'
          : 'UPDATE agt_run SET status = ?, payload_json = ?, updated_at = ? '
                'WHERE org_id = ? AND id = ?',
      [nextState, nextPayload, nowMs, _orgStr, current.id],
    );
    await _appendTransitionEvent(
      tx,
      runId: current.id,
      state: nextState,
      actorId: current.actorId,
      seq: nextSeq,
      extra: extra,
    );
    return (await _getInTx(tx, current.id))!;
  });

  /// Host calls after actual human signoff on [inspection].
  Future<HostToolResult> confirmAndRun(PendingActionInspection inspection) =>
      authority.runExclusive('assistant:$deviceId', () async {
        if (!identical(inspection._owner, _identity) || !connected()) {
          throw StateError('Fresh online inspection required');
        }
        final job = await get(inspection.job.id);
        if (job == null ||
            job.state != 'queuedReconfirmation' ||
            job.revision != inspection.job.revision) {
          throw StateError('Stale proposal');
        }
        _actor(job.actorId);
        final proof = await registry.confirm(inspection.confirmation);
        _actor(job.actorId);
        if (!connected()) throw StateError('Connection lost before dispatch');
        final sent = await _transition(job, 'dispatching');
        final intent = jsonDecode(job.intent) as Map<String, Object?>;
        final result = await registry.invoke(
          intent['tool']! as String,
          Map<String, Object?>.from(
            intent['arguments']! as Map<Object?, Object?>,
          ),
          correlationId: job.correlationId,
          stepId: intent['stepId']! as String,
          confirmation: proof,
          cancelled: () =>
              !connected() || registry.actor().subject.id != job.actorId,
        );
        await _transition(
          sent,
          result.isSuccess ? 'complete' : 'blocked',
          extra: {
            'success': result.isSuccess,
            if (result.error != null) 'reason': result.error,
          },
        );
        return result;
      });
}
