import 'dart:convert';
import 'dart:typed_data';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_agentools/src/authz/axioma_pdp_commit_authorizer.dart';
import 'package:axioma_agentools/src/persistence/axioma_sql_stores.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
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
    required this.sessionId,
    this.expectedVersion = 1,
    this.expectedModuleEpoch = 0,
    this.expectedPolicyEpoch = 0,
    this.expectedEngagementEpoch = 0,
    this.engagementId = 'default',
    Set<String>? allowedPartyIds,
    this.expectedCostMinor = 0,
  }) : arguments = Map.unmodifiable(arguments),
       allowedPartyIds = allowedPartyIds == null
           ? null
           : Set.unmodifiable(allowedPartyIds);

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

  /// Session identifier associated with the proposal.
  final String sessionId;

  /// Expected optimistic version of target domain aggregate.
  final int expectedVersion;

  /// Expected durable `plg_module_epoch` value (`0` if un-bumped).
  final int expectedModuleEpoch;

  /// Expected durable policy epoch fence (`0` if un-bumped).
  final int expectedPolicyEpoch;

  /// Expected durable engagement epoch fence (`0` if un-bumped).
  final int expectedEngagementEpoch;

  /// Engagement identifier bound into TX2 epoch fencing.
  final String engagementId;

  /// Frozen allowed counterparty/party identifiers when bounded by planning.
  /// `null` means unconstrained; an empty set means zero parties permitted.
  final Set<String>? allowedPartyIds;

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
    CommandRegistry? commandRegistry,
    UlidGenerator? ids,
    agt.Canonicalizer? canonicalizer,
    DateTime Function()? clock,
    this.issuer = 'axioma.host',
    this.audience = 'axioma.tools',
  }) : _commandRegistry = commandRegistry,
       _ids = ids ?? UuidV7UlidGenerator(const SystemClock()),
       _canonicalizer = canonicalizer ?? agt.Canonicalizer(),
       _clock = clock ?? (() => DateTime.now().toUtc());

  final AgentoolsStorage _storage;
  final AxiomaSqlStores _stores;
  final AxiomaPdpCommitAuthorizer _authorizer;
  final agt.TokenKeyProvider _tokenKeys;
  final CommandBus? _commandBus;
  final CommandRegistry? _commandRegistry;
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
    String engagementId = 'default',
    Set<String>? allowedPartyIds,
    Set<String>? frozenWriteTools,
    bool isTainted = false,
    int expectedCostMinor = 0,
    int proposalVersion = 1,
    Duration ttl = const Duration(minutes: 15),
    ResourceRef? targetResource,
  }) async {
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'Must not be empty');
    }
    if (principalId != _authorizer.subject.id) {
      // Host contract throws PermissionFailure on principal mismatch.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message:
            'Principal "$principalId" does not match authenticated subject '
            '"${_authorizer.subject.id}"',
        action: toolName,
      );
    }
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

    final orgStr = _storage.orgId.value.toString();
    final token = agt.ConfirmationToken.issueAt1(
      proposal: proposal,
      tenantId: orgStr,
      keys: _tokenKeys,
      issuer: issuer,
      audience: audience,
      now: now,
    );
    final digestHex = sha256Hex(Uint8List.fromList(utf8.encode(token.value)));

    final nowMs = now.millisecondsSinceEpoch;
    final payloadJson = jsonEncode({
      'proposalId': proposalId,
      'toolName': toolName,
      'argsFingerprint': fingerprint.value,
      'expectedVersion': expectedVersion,
      'expectedModuleEpoch': expectedModuleEpoch,
    });
    final allowedPartiesJcs = allowedPartyIds == null
        ? 'null'
        : Rfc8785Jcs.encode(allowedPartyIds.toList()..sort());
    final sortedWriteTools = (frozenWriteTools ?? {toolName}).toList()..sort();
    final frozenWriteToolsJcs = Rfc8785Jcs.encode(sortedWriteTools);

    late final int policyEpoch;
    late final int engagementEpoch;
    await _storage.runImmediateTransaction((tx) async {
      policyEpoch = await _readEpochInTx(tx, orgStr, 'policy', 'org');
      engagementEpoch = await _readEpochInTx(
        tx,
        orgStr,
        'engagement',
        engagementId,
      );

      final existingSession = await tx.query(
        tx.isPostgres
            ? 'SELECT is_tainted, frozen_write_tools_jcs, '
                  r'allowed_party_ids_jcs FROM agt_session WHERE id = $1'
            : 'SELECT is_tainted, frozen_write_tools_jcs, '
                  'allowed_party_ids_jcs FROM agt_session WHERE id = ?',
        [sessionId],
      );
      if (existingSession.isEmpty) {
        await tx.execute(
          tx.isPostgres
              ? 'INSERT INTO agt_session '
                    '(id, org_id, actor_id, title, taint_mode, is_tainted, '
                    'frozen_write_tools_jcs, allowed_party_ids_jcs, '
                    'created_at, updated_at) '
                    r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)'
              : 'INSERT INTO agt_session '
                    '(id, org_id, actor_id, title, taint_mode, is_tainted, '
                    'frozen_write_tools_jcs, allowed_party_ids_jcs, '
                    'created_at, updated_at) '
                    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            sessionId,
            orgStr,
            principalId,
            toolName,
            isTainted ? 'tainted' : 'clean',
            if (tx.isPostgres)
              isTainted
            else if (isTainted)
              1
            else
              0,
            frozenWriteToolsJcs,
            allowedPartiesJcs,
            nowMs,
            nowMs,
          ],
        );
      } else if (isTainted) {
        await tx.execute(
          tx.isPostgres
              ? 'UPDATE agt_session SET is_tainted = true, '
                    r'taint_mode = $1, updated_at = $2 WHERE id = $3'
              : 'UPDATE agt_session SET is_tainted = 1, '
                    'taint_mode = ?, updated_at = ? WHERE id = ?',
          ['tainted', nowMs, sessionId],
        );
      }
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
      sessionId: sessionId,
      expectedVersion: expectedVersion,
      expectedModuleEpoch: expectedModuleEpoch,
      expectedPolicyEpoch: policyEpoch,
      expectedEngagementEpoch: engagementEpoch,
      engagementId: engagementId,
      allowedPartyIds: allowedPartyIds,
      expectedCostMinor: expectedCostMinor,
    );
  }

  Future<int> _readEpochInTx(
    AgentoolsSqlSession tx,
    String orgStr,
    String fenceKind,
    String scopeId,
  ) async {
    if (!tx.hasTable('agt_epoch_fences')) return 0;
    final rows = await tx.query(
      tx.isPostgres
          ? 'SELECT epoch FROM agt_epoch_fences '
                r'WHERE org_id = $1 AND fence_kind = $2 AND scope_id = $3'
          : 'SELECT epoch FROM agt_epoch_fences '
                'WHERE org_id = ? AND fence_kind = ? AND scope_id = ?',
      [orgStr, fenceKind, scopeId],
    );
    if (rows.isEmpty) return 0;
    return (rows.single['epoch'] as int?) ?? 0;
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
  /// - **TX1**: verifies cryptographic confirmation token (`TokenEnvelope.parse`),
  ///   claims/subject/commandEnvelope bindings, and acquires an idempotency
  ///   lease in `agt_idempotency_records`.
  /// - **TX2**: enforces strict lock order `period -> epoch -> limit -> lease`,
  ///   re-evaluates PDP & live aggregate version & period/policy/engagement
  ///   epochs inside TX2, consumes [boundToken] via `ambientTx`, executes
  ///   [domainCommit] / [CommandBus] dispatch / `cmd_receipt`, appends
  ///   `ActionCommitted` to `agt_events` (`ambientTx`), and finishes the lease
  ///   with fresh commit timestamp. Any exception inside TX2 rolls back
  ///   atomically leaving [boundToken] unspent (`pending`).
  Future<CoCommitOutcome> commit({
    required BoundConfirmationToken boundToken,
    required String idempotencyKey,
    required DomainCommitCallback domainCommit,
    int? actualCurrentVersion,
    Future<int?> Function(AgentoolsSqlSession tx)? readCurrentVersion,
    CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    Duration leaseDuration = const Duration(seconds: 30),
    ResourceRef? targetResource,
    String bookCode = 'RSBU',
  }) => _commitInternal(
    boundToken: boundToken,
    idempotencyKey: idempotencyKey,
    domainCommit: domainCommit,
    actualCurrentVersion: actualCurrentVersion,
    readCurrentVersion: readCurrentVersion,
    commandEnvelope: commandEnvelope,
    leaseDuration: leaseDuration,
    targetResource: targetResource,
    bookCode: bookCode,
  );

  agt.ArgumentsFingerprint _verifyBoundToken(
    BoundConfirmationToken bound,
    DateTime now,
  ) {
    final orgStr = _storage.orgId.value.toString();
    final token = bound.confirmationToken;
    final proposal = bound.proposal;
    final envelope = agt.TokenEnvelope.parse(
      token: token.value,
      keys: _tokenKeys,
      now: now,
      expectedIss: issuer,
      expectedAud: audience,
    );
    if (bound.sessionId.trim().isEmpty) {
      throw agt.ConfirmationFailure.tokenInvalid();
    }
    if (envelope.jti != token.jti ||
        envelope.tenantId != orgStr ||
        envelope.claims['purpose'] != agt.TokenPurpose.confirmation.wire ||
        envelope.claims['proposal_id'] != proposal.proposalId ||
        envelope.claims['proposal_version'] != proposal.proposalVersion ||
        envelope.claims['action_id'] != proposal.actionId ||
        envelope.claims['tool_name'] != proposal.toolName ||
        envelope.claims['principal'] != proposal.principal) {
      throw agt.ConfirmationFailure.tokenInvalid();
    }
    if (proposal.principal != _authorizer.subject.id) {
      // Host contract throws PermissionFailure on principal mismatch.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message:
            'Proposal principal "${proposal.principal}" does not match '
            'authenticated subject "${_authorizer.subject.id}"',
        action: proposal.toolName,
      );
    }
    final verifiedDigest = sha256Hex(
      Uint8List.fromList(utf8.encode(envelope.value)),
    );
    if (verifiedDigest != bound.tokenDigestHex) {
      throw agt.ConfirmationFailure.tokenInvalid();
    }
    if (token.expiresAt.isBefore(now) || proposal.expiresAt.isBefore(now)) {
      throw agt.ConfirmationFailure.expired();
    }
    final fingerprint = agt.ArgumentsFingerprint.fromArguments(
      bound.arguments,
      _canonicalizer,
    );
    if (fingerprint.value != proposal.argsFingerprint.value ||
        envelope.claims['args_fingerprint'] != fingerprint.value ||
        envelope.claims['descriptor_digest'] !=
            proposal.descriptorDigest.value) {
      throw agt.ConfirmationFailure.argsMismatch();
    }
    return fingerprint;
  }

  Future<CoCommitOutcome> _commitInternal({
    required BoundConfirmationToken boundToken,
    required String idempotencyKey,
    required DomainCommitCallback domainCommit,
    int? actualCurrentVersion,
    Future<int?> Function(AgentoolsSqlSession tx)? readCurrentVersion,
    CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    Duration leaseDuration = const Duration(seconds: 30),
    ResourceRef? targetResource,
    String bookCode = 'RSBU',
    BoundConfirmationToken? supersedes,
    bool verifySupersedes = true,
  }) async {
    final orgStr = _storage.orgId.value.toString();
    final now = _clock();
    final token = boundToken.confirmationToken;
    final proposal = boundToken.proposal;

    // 1. Cryptographic signature + claims verification on TokenEnvelope.
    final fingerprint = _verifyBoundToken(boundToken, now);
    if (supersedes != null && verifySupersedes) {
      _verifyBoundToken(supersedes, now);
    }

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
    if (targetResource != null && targetResource.orgId != orgStr) {
      // ignore: only_throw_errors
      throw PermissionFailure(
        message: 'Target resource orgId mismatch',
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

    final policy = _authorizer.policyFor(proposal.toolName);
    final commandKey = policy?.commandKey ?? proposal.toolName;
    if (commandEnvelope != null) {
      if (commandEnvelope.orgId.value.toString() != orgStr) {
        // Host contract throws PermissionFailure on tenant mismatch.
        // ignore: only_throw_errors
        throw PermissionFailure(
          message: 'CommandEnvelope orgId does not match tenant context',
          action: proposal.toolName,
        );
      }
      if (commandEnvelope.commandKey != commandKey) {
        throw CoCommitPreconditionException(
          'COMMAND_KEY_MISMATCH',
          'Expected commandKey "$commandKey", '
              'got "${commandEnvelope.commandKey}"',
        );
      }
      if (commandEnvelope.idempotencyKey != null &&
          commandEnvelope.idempotencyKey != idempotencyKey) {
        throw const CoCommitPreconditionException(
          'IDEMPOTENCY_KEY_MISMATCH',
          'CommandEnvelope idempotencyKey does not match commit key',
        );
      }
      final envFingerprint = agt.ArgumentsFingerprint.fromArguments(
        commandEnvelope.payload,
        _canonicalizer,
      );
      if (envFingerprint.value != fingerprint.value) {
        throw agt.ConfirmationFailure.argsMismatch();
      }
      final envUserId = commandEnvelope.initiator.userId?.toString();
      if (envUserId != null && envUserId != _authorizer.subject.id) {
        // Host contract throws PermissionFailure on initiator mismatch.
        // ignore: only_throw_errors
        throw PermissionFailure(
          message:
              'CommandEnvelope initiator "$envUserId" does not match '
              'subject "${_authorizer.subject.id}"',
          action: proposal.toolName,
        );
      }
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
          commandKey: payload['commandKey'] as String? ?? commandKey,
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
    late String commandId;
    late Map<String, Object?> finalResultPayload;
    late agt.AppendResult appendResult;

    await _storage.runImmediateTransaction((tx) async {
      final ambientTx = _stores.executor.sessionAdapter(tx);

      // 1. period lock (+ real fin_period_lock / fin_period_close check)
      await tx.acquirePeriodLock(
        boundToken.periodScopeKey,
        bookCode: bookCode,
      );

      // 2. epoch locks (plg_module_epoch + policy + engagement) + live PDP
      await tx.checkAndLockModuleEpoch(
        boundToken.moduleId,
        expectedEpoch: boundToken.expectedModuleEpoch,
      );
      await tx.checkAndLockPolicyAndEngagement(
        expectedPolicyEpoch: boundToken.expectedPolicyEpoch,
        engagementId: boundToken.engagementId,
        expectedEngagementEpoch: boundToken.expectedEngagementEpoch,
      );
      final txDecision = _authorizer.evaluate(
        proposal.toolName,
        targetResource: targetResource,
      );
      if (!txDecision.allowed) {
        // Host contract throws PermissionFailure on TX2 PDP denial.
        // ignore: only_throw_errors
        throw PermissionFailure(
          message: 'Commit denied by PDP inside TX2 (${txDecision.reason})',
          action: proposal.toolName,
        );
      }

      if (readCurrentVersion != null) {
        final liveVersion = await readCurrentVersion(tx);
        if (liveVersion != null && liveVersion != boundToken.expectedVersion) {
          throw CoCommitPreconditionException(
            'STALE_VERSION',
            'Expected version ${boundToken.expectedVersion}, '
                'actual $liveVersion',
          );
        }
      }

      // Lock & verify agt_run lineage and recover durable session_id BEFORE
      // checking frozen session bounds (M5) and capturing post-lock clock (B3).
      final String verifiedSessionId;
      if (supersedes != null) {
        if (proposal.actionId != supersedes.proposal.actionId ||
            proposal.toolName != supersedes.proposal.toolName ||
            proposal.proposalVersion !=
                supersedes.proposal.proposalVersion + 1 ||
            boundToken.sessionId != supersedes.sessionId) {
          throw agt.ConfirmationFailure.tokenInvalid();
        }
        verifiedSessionId = await _loadAndVerifyPendingRun(
          tx,
          orgStr: orgStr,
          token: supersedes,
          expectedArgsFingerprint: supersedes.proposal.argsFingerprint.value,
          throwSpentOnMissing: true,
        );
      } else {
        verifiedSessionId = await _loadAndVerifyPendingRun(
          tx,
          orgStr: orgStr,
          token: boundToken,
          expectedArgsFingerprint: fingerprint.value,
          throwSpentOnMissing: false,
        );
      }

      // Verify frozen plan party / write tool bounds against verified session.
      await _verifyFrozenBounds(
        tx,
        orgStr: orgStr,
        sessionId: verifiedSessionId,
        boundToken: boundToken,
        toolName: proposal.toolName,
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

      // Capture redemption timestamp AFTER waiting for TX2 period/epoch/
      // agt_run FOR UPDATE/limit locks so supersede & consume reflect
      // post-lock reality.
      final consumeNow = _clock();
      final consumeNowMs = consumeNow.millisecondsSinceEpoch;
      if (token.expiresAt.isBefore(consumeNow) ||
          (supersedes != null &&
              supersedes.confirmationToken.expiresAt.isBefore(consumeNow))) {
        throw agt.ConfirmationFailure.expired();
      }

      var expectedPrevSeq = 0;
      if (supersedes != null) {
        expectedPrevSeq = await _applySupersedeWritesInsideTx(
          tx,
          ambientTx: ambientTx,
          orgStr: orgStr,
          sessionId: verifiedSessionId,
          originalToken: supersedes,
          newToken: token,
          newProposal: proposal,
          txNow: consumeNow,
          txNowMs: consumeNowMs,
        );
      }

      // 4. lease / confirmation consumption (inside same TX2 via ambientTx)
      await _stores.confirmationTokenStore.consume(
        tenantId: orgStr,
        tokenId: token.jti,
        tokenDigestHex: boundToken.tokenDigestHex,
        purpose: agt.TokenPurpose.confirmation,
        expiresAt: token.expiresAt,
        now: consumeNow,
        ambientTx: ambientTx,
      );
      if (boundToken.expectedPolicyEpoch != 0 ||
          boundToken.expectedEngagementEpoch != 0) {
        await tx.execute(
          tx.isPostgres
              ? 'UPDATE agt_confirmation_tokens '
                    r'SET bound_policy_epoch = $1, '
                    r'bound_engagement_epoch = $2 '
                    r'WHERE org_id = $3 AND token_id = $4'
              : 'UPDATE agt_confirmation_tokens '
                    'SET bound_policy_epoch = ?, bound_engagement_epoch = ? '
                    'WHERE org_id = ? AND token_id = ?',
          [
            boundToken.expectedPolicyEpoch,
            boundToken.expectedEngagementEpoch,
            orgStr,
            token.jti,
          ],
        );
      }

      // Lookup existing cmd_receipt first before dispatch/insert.
      final effectiveCmdKey = commandEnvelope?.commandKey ?? commandKey;
      final receiptFingerprint = _computeReceiptFingerprint(
        effectiveCmdKey: effectiveCmdKey,
        commandEnvelope: commandEnvelope,
        argsFingerprint: fingerprint,
      );
      final existingReceipt = await tx.findCommandReceipt(
        commandKey: effectiveCmdKey,
        idempotencyKey: idempotencyKey,
      );
      if (existingReceipt != null &&
          existingReceipt['fingerprint'] != receiptFingerprint) {
        throw const CoCommitPreconditionException(
          'RECEIPT_FINGERPRINT_CONFLICT',
          'Existing cmd_receipt has conflicting command fingerprint',
        );
      }
      commandId =
          existingReceipt?['id'] as String? ??
          commandEnvelope?.commandId.toString() ??
          _ids.next().toString();

      // Execute domain command (optionally via CommandBus) inside TX2.
      Map<String, Object?>? busPayload;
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
          case Ok(:final value):
            busPayload = value;
        }
      }
      final domainResult = await domainCommit(tx, boundToken.arguments);
      final postReceipt =
          existingReceipt ??
          await tx.findCommandReceipt(
            commandKey: effectiveCmdKey,
            idempotencyKey: idempotencyKey,
          );
      if (postReceipt != null &&
          postReceipt['fingerprint'] != receiptFingerprint) {
        throw const CoCommitPreconditionException(
          'RECEIPT_FINGERPRINT_CONFLICT',
          'Existing cmd_receipt has conflicting command fingerprint',
        );
      }
      if (postReceipt != null && postReceipt['id'] is String) {
        commandId = postReceipt['id']! as String;
      }

      final mergedDomain = <String, Object?>{
        ...?busPayload,
        ...domainResult,
      };
      final encodedResult = <String, Object?>{
        ...mergedDomain,
        'commandId': commandId,
        'commandKey': effectiveCmdKey,
        'proposalId': proposal.proposalId,
      };
      finalResultPayload = Map<String, Object?>.unmodifiable(encodedResult);
      final resultJson = Rfc8785Jcs.encode(encodedResult);

      if (postReceipt == null) {
        await tx.recordCommandReceipt(
          commandId: commandId,
          commandKey: effectiveCmdKey,
          idempotencyKey: idempotencyKey,
          fingerprint: receiptFingerprint,
          resultJson: resultJson,
          createdAt: consumeNowMs,
        );
      }

      await tx.execute(
        tx.isPostgres
            ? r'UPDATE agt_run SET status = $1, updated_at = $2 '
                  r'WHERE org_id = $3 AND token_id = $4'
            : 'UPDATE agt_run SET status = ?, updated_at = ? '
                  'WHERE org_id = ? AND token_id = ?',
        ['committed', consumeNowMs, orgStr, token.jti],
      );

      // Append ActionCommitted inside TX2 via ambientTx.
      final eventId = _ids.next().toString();
      appendResult = await _stores.eventStore.append(
        orgStr,
        proposal.actionId,
        expectedPrevSeq,
        [
          agt.UncommittedEvent(
            eventId: eventId,
            kind: 'ActionCommitted',
            eventVersion: 1,
            specRevision: 'v1',
            actor: agt.Actor(
              type: 'user',
              id: proposal.principal,
            ),
            timestamp: consumeNow.toIso8601String(),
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

      // Finish idempotency lease cleanly inside TX2 with fresh timestamp.
      final completionNow = _clock();
      final storedResult = agt.StoredToolResult(
        value: Map<String, dynamic>.from(encodedResult),
      );
      await _stores.idempotencyStore.complete(
        lease,
        storedResult,
        agt.StoredResultDigest.fromJcs(resultJson),
        completionNow,
        ambientTx: ambientTx,
      );
    });

    return CoCommitOutcome(
      replayed: false,
      actionId: proposal.actionId,
      commandKey: commandEnvelope?.commandKey ?? commandKey,
      resultPayload: finalResultPayload,
      eventSeq: appendResult.lastSeq,
      globalPosition: appendResult.lastGlobalPosition,
    );
  }

  String _computeReceiptFingerprint({
    required String effectiveCmdKey,
    required CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    required agt.ArgumentsFingerprint argsFingerprint,
  }) {
    if (commandEnvelope == null) {
      return argsFingerprint.value;
    }
    final spec =
        _commandRegistry?.spec(effectiveCmdKey) ??
        (_commandBus is CommandBusImpl
            ? _commandBus.specFor(effectiveCmdKey)
            : null);
    if (spec != null) {
      return IdempotencyMiddleware.fingerprintFor(spec, commandEnvelope);
    }
    return IdempotencyMiddleware.fingerprintFromParts(
      receiptVersion: 1,
      completionName: CommandCompletion.atomic.name,
      commandKey: effectiveCmdKey,
      envelope: commandEnvelope,
      canonicalPayload: commandEnvelope.payload,
    );
  }

  Future<String> _loadAndVerifyPendingRun(
    AgentoolsSqlSession tx, {
    required String orgStr,
    required BoundConfirmationToken token,
    required String expectedArgsFingerprint,
    required bool throwSpentOnMissing,
  }) async {
    final runs = await tx.query(
      tx.isPostgres
          ? 'SELECT session_id, action_id, proposal_id, tool_name, status, '
                'payload_json FROM agt_run '
                r'WHERE org_id = $1 AND token_id = $2 FOR UPDATE'
          : 'SELECT session_id, action_id, proposal_id, tool_name, status, '
                'payload_json FROM agt_run '
                'WHERE org_id = ? AND token_id = ?',
      [orgStr, token.confirmationToken.jti],
    );
    if (runs.isEmpty) {
      throw throwSpentOnMissing
          ? agt.ConfirmationFailure.spent()
          : agt.ConfirmationFailure.tokenInvalid();
    }
    final row = runs.single;
    if (row['status'] != 'pending') {
      throw agt.ConfirmationFailure.spent();
    }
    final sessionId = row['session_id'];
    if (sessionId is! String ||
        sessionId.isEmpty ||
        row['action_id'] != token.proposal.actionId ||
        row['proposal_id'] != token.proposal.proposalId ||
        row['tool_name'] != token.proposal.toolName ||
        sessionId != token.sessionId) {
      throw agt.ConfirmationFailure.tokenInvalid();
    }
    final rawPayload = row['payload_json'] as String?;
    if (rawPayload != null && rawPayload.isNotEmpty) {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map<String, Object?> ||
          decoded['proposalId'] != token.proposal.proposalId ||
          decoded['toolName'] != token.proposal.toolName ||
          decoded['argsFingerprint'] != expectedArgsFingerprint ||
          (decoded.containsKey('expectedVersion') &&
              decoded['expectedVersion'] != token.expectedVersion) ||
          (decoded.containsKey('expectedModuleEpoch') &&
              decoded['expectedModuleEpoch'] != token.expectedModuleEpoch)) {
        throw agt.ConfirmationFailure.tokenInvalid();
      }
    }
    return sessionId;
  }

  Future<int> _applySupersedeWritesInsideTx(
    AgentoolsSqlSession tx, {
    required agt.SqlExecutor ambientTx,
    required String orgStr,
    required String sessionId,
    required BoundConfirmationToken originalToken,
    required agt.ConfirmationToken newToken,
    required agt.Proposal newProposal,
    required DateTime txNow,
    required int txNowMs,
  }) async {
    final origJti = originalToken.confirmationToken.jti;

    await _stores.confirmationTokenStore.supersede(
      tenantId: orgStr,
      tokenId: origJti,
      tokenDigestHex: originalToken.tokenDigestHex,
      purpose: agt.TokenPurpose.confirmation,
      supersededByTokenId: newToken.jti,
      expiresAt: originalToken.confirmationToken.expiresAt,
      now: txNow,
      ambientTx: ambientTx,
    );
    await tx.execute(
      tx.isPostgres
          ? 'UPDATE agt_confirmation_tokens '
                r'SET superseded_by_proposal_id = $1 '
                r'WHERE org_id = $2 AND token_id = $3'
          : 'UPDATE agt_confirmation_tokens '
                'SET superseded_by_proposal_id = ? '
                'WHERE org_id = ? AND token_id = ?',
      [newProposal.proposalId, orgStr, origJti],
    );
    await tx.execute(
      tx.isPostgres
          ? r'UPDATE agt_run SET status = $1, updated_at = $2 '
                r'WHERE org_id = $3 AND token_id = $4'
          : 'UPDATE agt_run SET status = ?, updated_at = ? '
                'WHERE org_id = ? AND token_id = ?',
      ['superseded', txNowMs, orgStr, origJti],
    );

    final newPayloadJson = jsonEncode({
      'proposalId': newProposal.proposalId,
      'actionId': newProposal.actionId,
      'toolName': newProposal.toolName,
      'argsFingerprint': newProposal.argsFingerprint.value,
      'supersededTokenId': origJti,
      'supersededProposalId': originalToken.proposal.proposalId,
      'expectedVersion': originalToken.expectedVersion,
      'expectedModuleEpoch': originalToken.expectedModuleEpoch,
    });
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
        newProposal.actionId,
        newProposal.proposalId,
        newToken.jti,
        newProposal.toolName,
        'pending',
        newPayloadJson,
        txNowMs,
        txNowMs,
      ],
    );

    final editEvent = await _stores.eventStore.append(
      orgStr,
      newProposal.actionId,
      0,
      [
        agt.UncommittedEvent(
          eventId: _ids.next().toString(),
          kind: 'ProposalEditedByHuman',
          eventVersion: 1,
          specRevision: 'v1',
          actor: agt.Actor(type: 'user', id: newProposal.principal),
          timestamp: txNow.toIso8601String(),
          payload: {
            'supersededTokenId': origJti,
            'supersededProposalId': originalToken.proposal.proposalId,
            'newProposalId': newProposal.proposalId,
            'newTokenId': newToken.jti,
          },
        ),
      ],
      ambientTx: ambientTx,
    );
    return editEvent.lastSeq;
  }

  Future<void> _verifyFrozenBounds(
    AgentoolsSqlSession tx, {
    required String orgStr,
    required String sessionId,
    required BoundConfirmationToken boundToken,
    required String toolName,
  }) async {
    Set<String>? sessionTools;
    Set<String>? sessionParties;
    final rows = await tx.query(
      tx.isPostgres
          ? 'SELECT frozen_write_tools_jcs, allowed_party_ids_jcs '
                r'FROM agt_session WHERE org_id = $1 AND id = $2'
          : 'SELECT frozen_write_tools_jcs, allowed_party_ids_jcs '
                'FROM agt_session WHERE org_id = ? AND id = ?',
      [orgStr, sessionId],
    );
    if (rows.isEmpty) {
      throw CoCommitPreconditionException(
        'SESSION_NOT_FOUND',
        'Session "$sessionId" not found for frozen bounds',
      );
    }
    final rawTools = rows.single['frozen_write_tools_jcs'] as String?;
    if (rawTools != null && rawTools.isNotEmpty) {
      final decoded = jsonDecode(rawTools);
      if (decoded is List<Object?>) {
        sessionTools = {for (final e in decoded) e.toString()};
      }
    }
    final rawParties = rows.single['allowed_party_ids_jcs'] as String?;
    if (rawParties != null && rawParties.isNotEmpty) {
      final decoded = jsonDecode(rawParties);
      if (decoded is List<Object?>) {
        sessionParties = {for (final e in decoded) e.toString()};
      }
    }
    if (sessionTools != null && !sessionTools.contains(toolName)) {
      throw CoCommitPreconditionException(
        'TOOL_OUTSIDE_FROZEN_BOUNDS',
        'Tool "$toolName" is outside frozen session write tool bounds',
      );
    }
    final tokenParties = boundToken.allowedPartyIds;
    final Set<String>? effectiveParties;
    if (sessionParties != null && tokenParties != null) {
      effectiveParties = sessionParties.intersection(tokenParties);
    } else {
      effectiveParties = sessionParties ?? tokenParties;
    }
    if (effectiveParties != null) {
      final partyArg =
          boundToken.arguments['party_id'] ??
          boundToken.arguments['partyId'] ??
          boundToken.arguments['counterparty_id'] ??
          boundToken.arguments['counterpartyId'];
      if (partyArg is! String || !effectiveParties.contains(partyArg)) {
        throw CoCommitPreconditionException(
          'PARTY_OUTSIDE_FROZEN_BOUNDS',
          'Party "$partyArg" is not inside frozen allowedPartyIds',
        );
      }
    }
  }

  /// Deterministic UI draft-edit commit path requiring **0 LLM calls** and
  /// completing within `< 10ms` in-memory/SQLite. Supersedes original proposal
  /// atomically inside TX2 and executes TX1 + TX2 co-commit directly.
  Future<CoCommitOutcome> editAndCommit({
    required BoundConfirmationToken originalToken,
    required EditableDraftDelta delta,
    required DomainCommitCallback domainCommit,
    int? actualCurrentVersion,
    Future<int?> Function(AgentoolsSqlSession tx)? readCurrentVersion,
    CommandEnvelope<Map<String, Object?>>? commandEnvelope,
    ResourceRef? targetResource,
    String bookCode = 'RSBU',
  }) async {
    // 0 LLM calls asserted by caller & coordinator design.
    final now = _clock();
    // Verify originalToken signature, claims, digest, principal, and TTL
    // BEFORE constructing or signing any successor proposal/token.
    _verifyBoundToken(originalToken, now);
    if (delta.editorPrincipal != _authorizer.subject.id) {
      // Host contract throws PermissionFailure on principal mismatch.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message:
            'Editor principal "${delta.editorPrincipal}" does not match '
            'authenticated subject "${_authorizer.subject.id}"',
        action: originalToken.proposal.toolName,
      );
    }
    final preDecision = _authorizer.evaluate(
      originalToken.proposal.toolName,
      targetResource: targetResource,
    );
    if (!preDecision.allowed) {
      // Host contract throws PermissionFailure on authorization denial.
      // ignore: only_throw_errors
      throw PermissionFailure(
        message: 'Edit commit denied by PDP (${preDecision.reason})',
        action: originalToken.proposal.toolName,
      );
    }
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
      sessionId: originalToken.sessionId,
      expectedVersion: originalToken.expectedVersion,
      expectedModuleEpoch: originalToken.expectedModuleEpoch,
      expectedPolicyEpoch: originalToken.expectedPolicyEpoch,
      expectedEngagementEpoch: originalToken.expectedEngagementEpoch,
      engagementId: originalToken.engagementId,
      allowedPartyIds: originalToken.allowedPartyIds,
      expectedCostMinor: originalToken.expectedCostMinor,
    );
    return _commitInternal(
      boundToken: bound,
      idempotencyKey: delta.idempotencyKey,
      domainCommit: domainCommit,
      actualCurrentVersion: actualCurrentVersion,
      readCurrentVersion: readCurrentVersion,
      commandEnvelope: commandEnvelope,
      targetResource: targetResource,
      bookCode: bookCode,
      supersedes: originalToken,
      verifySupersedes: false,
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
          ? 'SELECT id, max_budget_minor, spent_budget_minor, expires_at, '
                'issuer_engagement_id, issuer_engagement_epoch '
                'FROM agt_autonomy_grants '
                r'WHERE org_id = $1 AND principal_id = $2 AND tool_name = $3 '
                'FOR UPDATE'
          : 'SELECT id, max_budget_minor, spent_budget_minor, expires_at, '
                'issuer_engagement_id, issuer_engagement_epoch '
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
    final grantNow = _clock();
    final grant = rows.single;
    final expiresAtStr = grant['expires_at'] as String?;
    if (expiresAtStr != null && expiresAtStr.isNotEmpty) {
      final parsedExpiry = DateTime.tryParse(expiresAtStr);
      if (parsedExpiry == null || parsedExpiry.isBefore(grantNow)) {
        throw const CoCommitPreconditionException(
          'AUTONOMY_GRANT_EXPIRED',
          'agt_autonomy_grants budget grant has expired',
        );
      }
    }
    final issuerEngId =
        (grant['issuer_engagement_id'] as String?) ?? 'default';
    final issuerEngEpoch = (grant['issuer_engagement_epoch'] as int?) ?? 0;
    await tx.checkAndLockAuthEpoch(
      fenceKind: 'engagement',
      scopeId: issuerEngId,
      expectedEpoch: issuerEngEpoch,
    );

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
