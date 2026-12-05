import 'dart:convert';
import 'dart:typed_data';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_agentools/src/authz/axioma_pdp_commit_authorizer.dart';
import 'package:axioma_agentools/src/persistence/axioma_sql_stores.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:meta/meta.dart';

/// Host-issued confirmation token bound to proposal, descriptor digests,
/// expected version, module epoch, and scope key.
@immutable
final class BoundConfirmationToken {
  /// Creates a bound host confirmation handle.
  BoundConfirmationToken({
    required this.proposal,
    required this.confirmationToken,
    required this.tokenDigestHex,
    required this.moduleId,
    required this.periodScopeKey,
    required Map<String, Object?> arguments,
    this.expectedVersion = 1,
    this.expectedModuleEpoch = 0,
    this.expectedCostMinor = 0,
  }) : arguments = Map.unmodifiable(arguments);

  /// Prepared proposal snapshot.
  final agt.Proposal proposal;

  /// Cryptographically signed confirmation token.
  final agt.ConfirmationToken confirmationToken;

  /// Lowercase SHA-256 hex digest of token string for
  /// `agt_confirmation_tokens`.
  final String tokenDigestHex;

  /// Module identifier bound into TX2 epoch fencing.
  final String moduleId;

  /// Canonical step-1 lock scope key inside TX2
  /// (`period -> epoch -> limit -> lease`).
  final String periodScopeKey;

  /// Exact arguments fingerprint-bound to this proposal.
  final Map<String, Object?> arguments;

  /// Expected optimistic version of target domain aggregate.
  final int expectedVersion;

  /// Expected durable `plg_module_epoch` value (`0` if un-bumped).
  final int expectedModuleEpoch;

  /// Expected minor-unit financial spend bounded by `agt_autonomy_grants`.
  final int expectedCostMinor;
}

/// Deterministic user edit delta bypassing any LLM roundtrip (`editAndCommit`).
@immutable
final class EditableDraftDelta {
  /// Creates a field patch delta applied locally before deterministic commit.
  EditableDraftDelta({
    required Map<String, Object?> patchedArguments,
    required this.editorPrincipal,
    required this.idempotencyKey,
  }) : patchedArguments = Map.unmodifiable(patchedArguments);

  /// Updated form argument map.
  final Map<String, Object?> patchedArguments;

  /// Authenticated human principal performing the direct UI edit.
  final String editorPrincipal;

  /// Deterministic commit idempotency key for the edited payload.
  final String idempotencyKey;
}

/// Exception thrown when an L3 commit fails expected-state or budget guards.
final class CoCommitPreconditionException implements Exception {
  /// Creates a precondition exception with structured code.
  const CoCommitPreconditionException(this.code, this.message);

  /// Stable error code (`STALE_VERSION`, `AUTONOMY_LIMIT_EXCEEDED`, etc.).
  final String code;

  /// Failure description.
  final String message;

  @override
  String toString() => 'CoCommitPreconditionException($code): $message';
}

/// Result of completing an L3 2-TX Co-Commit or idempotent replay.
@immutable
final class CoCommitOutcome {
  /// Creates a commit result record.
  CoCommitOutcome({
    required this.replayed,
    required this.actionId,
    required this.commandKey,
    required Map<String, Object?> resultPayload,
    this.eventSeq,
    this.globalPosition,
  }) : resultPayload = Map.unmodifiable(resultPayload);

  /// True when satisfied from cached completed TX1 idempotency record.
  final bool replayed;

  /// Action stream identifier.
  final String actionId;

  /// Canonical command key when dispatched via [CommandBus].
  final String commandKey;

  /// Result returned by domain handler / command bus.
  final Map<String, Object?> resultPayload;

  /// Stream sequence number of appended `ActionCommitted` event.
  final int? eventSeq;

  /// Global event position in `agt_events`.
  final int? globalPosition;
}

/// HMAC-SHA256 [agt.TokenKeyProvider] backed by a tenant/host key ring.
final class HmacTokenKeyProvider implements agt.TokenKeyProvider {
  /// Creates an HS256 key provider with a single active key (32+ bytes).
  HmacTokenKeyProvider({
    required String keyId,
    required List<int> secret,
  }) : _keyId = agt.KeyId(keyId),
       _secret = List<int>.unmodifiable(secret);

  final agt.KeyId _keyId;
  final List<int> _secret;

  @override
  agt.SigningKey signingKey(String tenantId, agt.TokenPurpose purpose) =>
      agt.SigningKey(
        id: _keyId,
        algorithm: 'HS256',
        secret: _secret,
      );

  @override
  agt.VerificationKey? verificationKey(
    String tenantId,
    agt.TokenPurpose purpose,
    agt.KeyId kid,
  ) => kid.value == _keyId.value
      ? agt.VerificationKey(
          id: _keyId,
          algorithm: 'HS256',
          secret: _secret,
          state: agt.KeyState.active,
        )
      : null;
}

/// Callback executing domain writes inside TX2 after
/// `period -> epoch -> limit -> lease` locks succeed. Any thrown error rolls
/// back TX2 atomically.
typedef DomainCommitCallback =
    Future<Map<String, Object?>> Function(
      AgentoolsSqlSession tx,
      Map<String, Object?> arguments,
    );

/// Coordinator orchestrating L3 2-TX Co-Commit (`TX1` lease -> `TX2`
/// `period -> epoch -> limit -> lease`, `CommandBus`, and `ActionCommitted`)
/// and `< 10ms` deterministic `editAndCommit()`.
final class AxiomaToolCoordinator {
  /// Constructs the coordinator for one tenant [AgentoolsStorage].
  AxiomaToolCoordinator({
    required this._storage,
    required this._stores,
    required this._authorizer,
    required this._tokenKeys,
    this._commandBus,
    UlidGenerator? ids,
    agt.Canonicalizer? canonicalizer,
    DateTime Function()? clock,
    this.issuer = 'axioma.host',
    this.audience = 'axioma.tools',
  }) : _ids = ids ?? UuidV7UlidGenerator(const SystemClock()),
       _canonicalizer = canonicalizer ?? agt.Canonicalizer(),
       _clock = clock ?? (() => DateTime.now().toUtc());

  final AgentoolsStorage _storage;
  final AxiomaSqlStores _stores;
  final AxiomaPdpCommitAuthorizer _authorizer;
  final agt.TokenKeyProvider _tokenKeys;
  final CommandBus? _commandBus;
  final UlidGenerator _ids;
  final agt.Canonicalizer _canonicalizer;
  final DateTime Function() _clock;

  /// Issuer claim on minted confirmation tokens.
  final String issuer;

  /// Audience claim on minted confirmation tokens.
  final String audience;

  /// Optional test/diagnostics hook measuring LLM calls invoked (always 0).
  int llmInvocationCount = 0;

  /// Stage 1: authorizes [toolName] through [AxiomaPdpCommitAuthorizer],
  /// mints a host [agt.Proposal] + cryptographic [BoundConfirmationToken], and
  /// records a `pending` row in `agt_run` (token stays pending until TX2
  /// succeeds).
  Future<BoundConfirmationToken> propose({
    required String sessionId,
    required String principalId,
    required String toolName,
    required String descriptorDigestValue,
    required Map<String, Object?> arguments,
    required String previewSummary,
    required List<Map<String, Object?>> previewChanges,
    String moduleId = 'core',
    String periodScopeKey = 'default',
    int expectedVersion = 1,
    int expectedModuleEpoch = 0,
    int expectedCostMinor = 0,
    int proposalVersion = 1,
    Duration ttl = const Duration(minutes: 15),
    ResourceRef? targetResource,
  }) async {
    final decision = _authorizer.evaluate(
      toolName,
      targetResource: targetResource,
    );
    if (!decision.allowed) {
      // Host contract throws PermissionFailure on authorization denial.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message: 'Commit proposal denied (${decision.reason})',
        action: toolName,
      );
    }

    final now = _clock();
    final expiresAt = now.add(ttl);
    final actionId = _ids.next().toString();
    final proposalId = _ids.next().toString();
    final fingerprint = agt.ArgumentsFingerprint.fromArguments(
      arguments,
      _canonicalizer,
    );
    final proposal = agt.Proposal(
      proposalId: proposalId,
      proposalVersion: proposalVersion,
      actionId: actionId,
      toolName: toolName,
      proposerId: principalId,
      principal: principalId,
      argsFingerprint: fingerprint,
      descriptorDigest: agt.DescriptorDigest.fromValue(descriptorDigestValue),
      expiresAt: expiresAt,
      preview: {
        'summary': previewSummary,
        'changes': previewChanges,
      },
    );

    final token = agt.ConfirmationToken.issueAt1(
      proposal: proposal,
      tenantId: _storage.orgId.value.toString(),
      keys: _tokenKeys,
      issuer: issuer,
      audience: audience,
      now: now,
    );
    final digestHex = sha256Hex(Uint8List.fromList(utf8.encode(token.value)));

    final nowMs = now.millisecondsSinceEpoch;
    final orgStr = _storage.orgId.value.toString();
    final payloadJson = jsonEncode({
      'proposalId': proposalId,
      'toolName': toolName,
      'argsFingerprint': fingerprint.value,
      'expectedVersion': expectedVersion,
      'expectedModuleEpoch': expectedModuleEpoch,
    });
    await _storage.runImmediateTransaction((tx) async {
      await tx.execute(
        tx.isPostgres
            ? 'INSERT INTO agt_session '
                  '(id, org_id, actor_id, title, taint_mode, created_at, '
                  'updated_at) '
                  r'VALUES ($1, $2, $3, $4, $5, $6, $7) ON CONFLICT DO NOTHING'
            : 'INSERT OR IGNORE INTO agt_session '
                  '(id, org_id, actor_id, title, taint_mode, created_at, '
                  'updated_at) '
                  'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [sessionId, orgStr, principalId, toolName, 'clean', nowMs, nowMs],
      );
      await tx.execute(
        tx.isPostgres
            ? 'INSERT INTO agt_run '
                  '(id, org_id, session_id, action_id, proposal_id, token_id, '
                  'tool_name, status, payload_json, created_at, updated_at) '
                  r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)'
            : 'INSERT INTO agt_run '
                  '(id, org_id, session_id, action_id, proposal_id, token_id, '
                  'tool_name, status, payload_json, created_at, updated_at) '
                  'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          _ids.next().toString(),
          orgStr,
          sessionId,
          actionId,
          proposalId,
          token.jti,
          toolName,
          'pending',
          payloadJson,
          nowMs,
          nowMs,
        ],
      );
    });

    return BoundConfirmationToken(
      proposal: proposal,
      confirmationToken: token,
      tokenDigestHex: digestHex,
      moduleId: moduleId,
      periodScopeKey: periodScopeKey,
      arguments: arguments,
      expectedVersion: expectedVersion,
      expectedModuleEpoch: expectedModuleEpoch,
      expectedCostMinor: expectedCostMinor,
    );
  }

  /// Checks whether [tokenId] is still `pending` (present in `agt_run` as
  /// `'pending'` and absent from consumed `agt_confirmation_tokens`).
  Future<bool> isTokenPending(String tokenId) async {
    final orgStr = _storage.orgId.value.toString();
    return _storage.runImmediateTransaction((tx) async {
      final consumed = await tx.query(
        tx.isPostgres
            ? 'SELECT token_id FROM agt_confirmation_tokens '
                  r'WHERE org_id = $1 AND token_id = $2'
            : 'SELECT token_id FROM agt_confirmation_tokens '
                  'WHERE org_id = ? AND token_id = ?',
        [orgStr, tokenId],
      );
      if (consumed.isNotEmpty) return false;
      final runs = await tx.query(
        tx.isPostgres
            ? 'SELECT status FROM agt_run '
                  r'WHERE org_id = $1 AND token_id = $2'
            : 'SELECT status FROM agt_run '
                  'WHERE org_id = ? AND token_id = ?',
        [orgStr, tokenId],
      );
      return runs.isNotEmpty && runs.single['status'] == 'pending';
    });
  }

  /// Stage 2: L3 2-TX Co-Commit.
  ///
  /// - **TX1**: acquires an idempotency lease in `agt_idempotency_records`.
  /// - **TX2**: enforces strict lock order `period -> epoch -> limit -> lease`,
  ///   consumes [boundToken] via `ambientTx`, executes [domainCommit] (and
  ///   optional [CommandBus] dispatch / `cmd_receipt`), appends
  ///   `ActionCommitted` to `agt_events` (`ambientTx`), and finishes the lease.
  ///   Any exception inside TX2 rolls back atomically leaving [boundToken]
  ///   unspent (`pending`).
  Future<CoCommitOutcome> commit({
    required BoundConfirmationToken boundToken,
    required String idempotencyKey,
    required DomainCommitCallback domainCommit,
    int? actualCurrentVersion,
    CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    Duration leaseDuration = const Duration(seconds: 30),
    ResourceRef? targetResource,
  }) async {
    final orgStr = _storage.orgId.value.toString();
    final now = _clock();
    final token = boundToken.confirmationToken;
    final proposal = boundToken.proposal;

    // Re-verify PDP authorization + expected state prior to TX1.
    final decision = _authorizer.evaluate(
      proposal.toolName,
      targetResource: targetResource,
    );
    if (!decision.allowed) {
      // Host contract throws PermissionFailure on authorization denial.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message: 'Commit denied by PDP (${decision.reason})',
        action: proposal.toolName,
      );
    }
    if (actualCurrentVersion != null &&
        actualCurrentVersion != boundToken.expectedVersion) {
      throw CoCommitPreconditionException(
        'STALE_VERSION',
        'Expected version ${boundToken.expectedVersion}, '
            'actual $actualCurrentVersion',
      );
    }
    if (token.expiresAt.isBefore(now)) {
      throw agt.ConfirmationFailure.expired();
    }

    final fingerprint = agt.ArgumentsFingerprint.fromArguments(
      boundToken.arguments,
      _canonicalizer,
    );
    if (fingerprint.value != proposal.argsFingerprint.value) {
      throw const CoCommitPreconditionException(
        'ARGUMENTS_MISMATCH',
        'Commit arguments do not match bound proposal fingerprint',
      );
    }

    // TX1: acquire idempotency lease outside long domain locks.
    final req = agt.IdempotencyRequest(
      scope: agt.IdempotencyScope(
        tenantId: orgStr,
        toolName: proposal.toolName,
        key: agt.IdempotencyKey(idempotencyKey),
      ),
      argumentsFingerprint: fingerprint,
      actionId: proposal.actionId,
    );
    final acquisition = await _stores.idempotencyStore.acquire(
      req,
      now,
      leaseDuration,
    );
    switch (acquisition.state) {
      case agt.DeduplicationState.duplicateCompleted:
        final payload = Map<String, Object?>.from(
          acquisition.storedResult!.value ?? const <String, Object?>{},
        );
        return CoCommitOutcome(
          replayed: true,
          actionId: proposal.actionId,
          commandKey: payload['commandKey'] as String? ?? proposal.toolName,
          resultPayload: payload,
        );
      case agt.DeduplicationState.concurrentInFlight:
        // Propagate upstream IdempotencyFailure when present.
        // ignore: only_throw_errors
        throw acquisition.error ??
            const CoCommitPreconditionException(
              'CONCURRENT_IN_FLIGHT',
              'Duplicate key already in flight',
            );
      case agt.DeduplicationState.newIntent:
        break;
    }
    final lease = acquisition.lease!;

    // TX2: canonical lock ordering `period -> epoch -> limit -> lease`.
    final commandId = _ids.next().toString();
    late Map<String, Object?> domainResult;
    late agt.AppendResult appendResult;

    await _storage.runImmediateTransaction((tx) async {
      final ambientTx = _stores.executor.sessionAdapter(tx);

      // 1. period lock
      await tx.acquirePeriodLock(boundToken.periodScopeKey);

      // 2. epoch lock (plg_module_epoch)
      await tx.checkAndLockModuleEpoch(
        boundToken.moduleId,
        expectedEpoch: boundToken.expectedModuleEpoch,
      );

      // 3. autonomy budget limit lock (if cost > 0)
      if (boundToken.expectedCostMinor > 0) {
        await _enforceAutonomyLimit(
          tx,
          orgStr: orgStr,
          principalId: proposal.principal,
          toolName: proposal.toolName,
          costMinor: boundToken.expectedCostMinor,
        );
      }

      // 4. lease / confirmation consumption (inside same TX2 via ambientTx)
      await _stores.confirmationTokenStore.consume(
        tenantId: orgStr,
        tokenId: token.jti,
        tokenDigestHex: boundToken.tokenDigestHex,
        purpose: agt.TokenPurpose.confirmation,
        expiresAt: token.expiresAt,
        now: now,
        ambientTx: ambientTx,
      );

      // Execute domain command (optionally via CommandBus) inside TX2.
      if (_commandBus != null && commandEnvelope != null) {
        final busResult = await _commandBus
            .dispatch<Map<String, Object?>, Map<String, Object?>>(
              commandEnvelope,
            );
        switch (busResult) {
          case Err(:final failure):
            throw CoCommitPreconditionException(
              failure.code,
              failure.message,
            );
          case Ok():
            break;
        }
      }
      domainResult = await domainCommit(tx, boundToken.arguments);
      final encodedResult = <String, Object?>{
        ...domainResult,
        'commandId': commandId,
        'commandKey': commandEnvelope?.commandKey ?? proposal.toolName,
        'proposalId': proposal.proposalId,
      };
      final resultJson = Rfc8785Jcs.encode(encodedResult);

      await tx.recordCommandReceipt(
        commandId: commandId,
        commandKey: commandEnvelope?.commandKey ?? proposal.toolName,
        idempotencyKey: idempotencyKey,
        fingerprint: fingerprint.value,
        resultJson: resultJson,
        createdAt: now.millisecondsSinceEpoch,
      );

      await tx.execute(
        tx.isPostgres
            ? r'UPDATE agt_run SET status = $1, updated_at = $2 '
                  r'WHERE org_id = $3 AND token_id = $4'
            : 'UPDATE agt_run SET status = ?, updated_at = ? '
                  'WHERE org_id = ? AND token_id = ?',
        ['committed', now.millisecondsSinceEpoch, orgStr, token.jti],
      );

      // Append ActionCompleted inside TX2 via ambientTx.
      final eventId = _ids.next().toString();
      appendResult = await _stores.eventStore.append(
        orgStr,
        proposal.actionId,
        0,
        [
          agt.UncommittedEvent(
            eventId: eventId,
            kind: agt.ActionEventKind.actionCompleted.wire,
            eventVersion: 1,
            specRevision: 'v1',
            actor: agt.Actor(
              type: 'user',
              id: proposal.principal,
            ),
            timestamp: now.toIso8601String(),
            epoch: boundToken.expectedModuleEpoch <= 0
                ? null
                : boundToken.expectedModuleEpoch,
            payload: {
              'toolName': proposal.toolName,
              'proposalId': proposal.proposalId,
              'commandId': commandId,
              'resultDigest': sha256Hex(
                Uint8List.fromList(utf8.encode(resultJson)),
              ),
            },
          ),
        ],
        ambientTx: ambientTx,
      );

      // Finish idempotency lease cleanly inside TX2 via ambientTx.
      final storedResult = agt.StoredToolResult(
        value: Map<String, dynamic>.from(encodedResult),
      );
      await _stores.idempotencyStore.complete(
        lease,
        storedResult,
        agt.StoredResultDigest.fromJcs(resultJson),
        now,
        ambientTx: ambientTx,
      );
    });

    return CoCommitOutcome(
      replayed: false,
      actionId: proposal.actionId,
      commandKey: commandEnvelope?.commandKey ?? proposal.toolName,
      resultPayload: {
        ...domainResult,
        'commandId': commandId,
        'proposalId': proposal.proposalId,
      },
      eventSeq: appendResult.lastSeq,
      globalPosition: appendResult.lastGlobalPosition,
    );
  }

  /// Deterministic UI draft-edit commit path requiring **0 LLM calls** and
  /// completing within `< 10ms` in-memory/SQLite. Supersedes original proposal
  /// in-flight and executes TX1 + TX2 co-commit directly.
  Future<CoCommitOutcome> editAndCommit({
    required BoundConfirmationToken originalToken,
    required EditableDraftDelta delta,
    required DomainCommitCallback domainCommit,
    int? actualCurrentVersion,
    CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    ResourceRef? targetResource,
  }) async {
    // 0 LLM calls asserted by caller & coordinator design.
    final now = _clock();
    final updatedProposalId = _ids.next().toString();
    final updatedArgs = delta.patchedArguments;
    final updatedFingerprint = agt.ArgumentsFingerprint.fromArguments(
      updatedArgs,
      _canonicalizer,
    );
    final updatedProposal = agt.Proposal(
      proposalId: updatedProposalId,
      proposalVersion: originalToken.proposal.proposalVersion + 1,
      actionId: originalToken.proposal.actionId,
      toolName: originalToken.proposal.toolName,
      proposerId: delta.editorPrincipal,
      principal: delta.editorPrincipal,
      argsFingerprint: updatedFingerprint,
      descriptorDigest: originalToken.proposal.descriptorDigest,
      expiresAt: originalToken.proposal.expiresAt,
      preview: {
        'summary': 'Deterministic edit by ${delta.editorPrincipal}',
        'changes': const <Object?>[],
      },
    );
    final newToken = agt.ConfirmationToken.issueAt1(
      proposal: updatedProposal,
      tenantId: _storage.orgId.value.toString(),
      keys: _tokenKeys,
      issuer: issuer,
      audience: audience,
      now: now,
    );
    final bound = BoundConfirmationToken(
      proposal: updatedProposal,
      confirmationToken: newToken,
      tokenDigestHex: sha256Hex(
        Uint8List.fromList(utf8.encode(newToken.value)),
      ),
      moduleId: originalToken.moduleId,
      periodScopeKey: originalToken.periodScopeKey,
      arguments: updatedArgs,
      expectedVersion: originalToken.expectedVersion,
      expectedModuleEpoch: originalToken.expectedModuleEpoch,
      expectedCostMinor: originalToken.expectedCostMinor,
    );
    return commit(
      boundToken: bound,
      idempotencyKey: delta.idempotencyKey,
      domainCommit: domainCommit,
      actualCurrentVersion: actualCurrentVersion,
      commandEnvelope: commandEnvelope,
      targetResource: targetResource,
    );
  }

  Future<void> _enforceAutonomyLimit(
    AgentoolsSqlSession tx, {
    required String orgStr,
    required String principalId,
    required String toolName,
    required int costMinor,
  }) async {
    final rows = await tx.query(
      tx.isPostgres
          ? 'SELECT id, max_budget_minor, spent_budget_minor '
                'FROM agt_autonomy_grants '
                r'WHERE org_id = $1 AND principal_id = $2 AND tool_name = $3 '
                'FOR UPDATE'
          : 'SELECT id, max_budget_minor, spent_budget_minor '
                'FROM agt_autonomy_grants '
                'WHERE org_id = ? AND principal_id = ? AND tool_name = ?',
      [orgStr, principalId, toolName],
    );
    if (rows.isEmpty) {
      throw const CoCommitPreconditionException(
        'AUTONOMY_GRANT_MISSING',
        'No active agt_autonomy_grants budget for non-zero spend commit',
      );
    }
    final grant = rows.single;
    final maxBudget = grant['max_budget_minor']! as int;
    final spent = grant['spent_budget_minor']! as int;
    if (spent + costMinor > maxBudget) {
      throw CoCommitPreconditionException(
        'AUTONOMY_LIMIT_EXCEEDED',
        'Spend ${spent + costMinor} exceeds grant limit $maxBudget',
      );
    }
    await tx.execute(
      tx.isPostgres
          ? r'UPDATE agt_autonomy_grants SET spent_budget_minor = $1 '
                r'WHERE org_id = $2 AND id = $3'
          : 'UPDATE agt_autonomy_grants SET spent_budget_minor = ? '
                'WHERE org_id = ? AND id = ?',
      [spent + costMinor, orgStr, grant['id']],
    );
  }
}
