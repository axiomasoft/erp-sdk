import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

import 'tool_tier.dart';

/// Trusted host snapshot, refreshed at each action boundary.
final class ToolActor {
  const ToolActor(this.subject, this.context);
  final Subject subject;
  final AuthzContext context;
}

/// Authorization target and revision loaded by the host, never from tool text.
final class ToolTarget {
  const ToolTarget(this.resource, this.revision);
  final ResourceRef resource;
  final String revision;
}

/// Inspected change, bound to principal, tenant, action, arguments and policy.
/// Replaces legacy `ConfirmationPackage`.
final class ConfirmationProposal {
  ConfirmationProposal._(
    this._arguments, {
    required this.actor,
    required this.tool,
    required this.argsHash,
    required this.target,
    required this.policyHash,
    required this.expiresAt,
    required this.summary,
    required this.diffs,
    this.proposalId,
    this.tokenId,
  });
  final Map<String, Object?> _arguments;
  final ToolActor actor;
  final String tool;
  final String argsHash;
  final ToolTarget target;
  final String policyHash;
  final DateTime expiresAt;
  final String summary;
  final List<Map<String, Object?>> diffs;

  /// Durable `agt_run.proposal_id` when persisted via [AgentoolsStorage].
  final String? proposalId;

  /// Durable `agt_run.token_id` when persisted via [AgentoolsStorage].
  final String? tokenId;
}

/// Opaque signoff. Only the host registry can mint this artifact after
/// auditing.
final class ToolConfirmation {
  ToolConfirmation._(this.package, {this.isStanding = false});
  final ConfirmationProposal package;
  final bool isStanding;
}

/// Host-approved finite standing scope; every effect retains an exact binding.
final class StandingAuthorization {
  StandingAuthorization._(Map<String, ToolConfirmation> effects)
    : _effects = Map.unmodifiable(effects);
  final Map<String, ToolConfirmation> _effects;

  /// Returns a proof only for an explicitly inspected tool/argument pair.
  ToolConfirmation? confirmationFor(
    String tool,
    Map<String, Object?> arguments,
  ) => _effects[_hash([tool, _hash(_copyData(arguments))])];
}

/// Receipt delivered to the host's durable post-hoc review workflow.
final class ToolPostHocReview {
  ToolPostHocReview._(
    this.package,
    this.commandId,
    this.correlationId,
    this.succeeded,
  );
  final ConfirmationProposal package;
  final String commandId;
  final String correlationId;
  final bool succeeded;
}

/// Immutable tool metadata; write implementation is the existing command bus.
final class HostTool {
  HostTool({
    required this.name,
    required this.permission,
    required this.tier,
    required Map<String, Object?> schema,
    required this.resolveTarget,
    this.read,
    this.commandKey,
    this.aiForbidden = false,
    this.summary,
    this.inspectChanges,
  }) : _schema = CanonicalJson.canonicalize(schema) {
    if (name.isEmpty ||
        permission.isEmpty ||
        schema['type'] != 'object' ||
        schema['additionalProperties'] != false ||
        schema['properties'] is! Map ||
        tier == ToolTier.readOnly && (read == null || commandKey != null) ||
        tier != ToolTier.readOnly && (commandKey == null || read != null) ||
        tier.level >= 2 && (summary == null || inspectChanges == null)) {
      throw ArgumentError(
        'Tool needs name, permission, closed schema, tier '
        'and execution contract',
      );
    }
    _validateSchema(schema, 0);
  }
  final String name;
  final String permission;
  final ToolTier tier;
  final String _schema;
  Map<String, Object?> get schema =>
      jsonDecode(_schema) as Map<String, Object?>;
  final Future<ToolTarget> Function(Map<String, Object?> args, ToolActor actor)
  resolveTarget;
  final Future<Map<String, Object?>> Function(
    Map<String, Object?> args,
    ToolActor actor,
  )?
  read;
  final String? commandKey;
  final bool aiForbidden;
  final String? summary;
  final Future<List<Map<String, Object?>>> Function(
    Map<String, Object?> args,
    ToolActor actor,
  )?
  inspectChanges;
}

/// A complete audit record with no raw prompt or argument values.
final class ToolAudit {
  const ToolAudit({
    required this.tool,
    required this.actor,
    required this.argsHash,
    required this.correlationId,
    required this.outcome,
    this.decision,
  });
  final String tool;
  final ToolActor actor;
  final String argsHash;
  final String correlationId;
  final String outcome;
  final Decision? decision;
}

/// Bound invocation passed only to the host command-envelope builder.
final class AuthorizedToolCommand {
  AuthorizedToolCommand._(
    this.tool,
    this.args,
    this.actor,
    this.target,
    this.decision,
    this.confirmation,
    this.correlationId,
    this.idempotencyKey,
  );
  final HostTool tool;
  final Map<String, Object?> args;
  final ToolActor actor;
  final ToolTarget target;
  final Decision decision;
  final ToolConfirmation? confirmation;
  final String correlationId;
  final String idempotencyKey;
}

/// Explicit denial and transport-neutral result.
final class HostToolResult {
  HostToolResult._(this.error, this.value, this.decision);
  factory HostToolResult.denied(String reason, [Decision? decision]) =>
      HostToolResult._(reason, null, decision);
  factory HostToolResult.success(
    Map<String, Object?> value,
    Decision decision,
  ) => HostToolResult._(
    null,
    jsonDecode(CanonicalJson.canonicalize(value)) as Map<String, Object?>,
    decision,
  );
  final String? error;
  final Map<String, Object?>? value;
  final Decision? decision;
  bool get isSuccess => error == null;
}

/// MCP registry/PEP. Host binds authenticated identity, authoritative
/// resources,
/// durable audit and the existing command bus; tool output never changes
/// policy.
final class HostMcpRegistry extends McpRegistry {
  HostMcpRegistry({
    required this.orgId,
    required this.actor,
    required this.authz,
    required this.clock,
    required this.audit,
    required this.satisfyObligation,
    required this.commands,
    required this.envelope,
    this.postHocReview,
    this.confirmationStorage,
    UlidGenerator? ids,
  }) : _ids = ids ?? UuidV7UlidGenerator(clock);
  final Future<void> Function(ToolPostHocReview review)? postHocReview;

  /// Optional durable `agt_*` persistence backing proposals and single-use
  /// confirmation consumption (`agt_run`, `agt_confirmation_tokens`).
  final AgentoolsStorage? confirmationStorage;
  final UlidGenerator _ids;
  final String orgId;
  final ToolActor Function() actor;
  final Authz authz;
  final Clock clock;
  final Future<void> Function(ToolAudit audit) audit;
  final Future<bool> Function(
    Obligation obligation,
    ToolActor actor,
    ToolTarget target,
    Decision decision,
  )
  satisfyObligation;
  final CommandBus commands;
  final CommandEnvelope<Map<String, Object?>> Function(
    AuthorizedToolCommand invocation,
  )
  envelope;
  final Map<String, HostTool> _tools = {};
  final Set<ToolConfirmation> _signoffs = {};
  final Set<ConfirmationProposal> _packages = {};

  void _expireSignoffs() {
    final now = clock.nowUtc();
    _packages.removeWhere((p) => !now.isBefore(p.expiresAt));
    _signoffs.removeWhere((s) => !now.isBefore(s.package.expiresAt));
    if (_packages.length + _signoffs.length >= 512) {
      throw StateError('Confirmation capacity reached');
    }
  }

  @override
  void registerTool(Object tool) {
    if (tool is! HostTool) throw ArgumentError('HostTool required');
    registerTools([tool]);
  }

  /// Atomically registers a validated contribution batch.
  /// A conflict leaves startup state unchanged.
  void registerTools(Iterable<HostTool> tools) {
    final batch = tools.toList();
    final names = <String>{};
    for (final tool in batch) {
      if (tool.tier == ToolTier.standingPreAuth && postHocReview == null) {
        throw StateError('Tier 3 requires a durable post-hoc review sink');
      }
      if (_tools.containsKey(tool.name) || !names.add(tool.name)) {
        throw StateError('Duplicate tool');
      }
    }
    _tools.addEntries(batch.map((tool) => MapEntry(tool.name, tool)));
  }

  /// Removes an unloaded module's tool and invalidates its confirmations.
  void unregisterTool(String name) {
    _tools.remove(name);
    _packages.removeWhere((p) => p.tool == name);
    _signoffs.removeWhere((s) => s.package.tool == name);
  }

  List<HostTool> catalog() {
    final current = actor();
    if (current.subject.orgId != orgId) return const [];
    final abilities = authz.effectiveAbilities(
      current.subject,
      current.context,
    );
    return List.unmodifiable(
      _tools.values
          .where((t) => !_money(t) && abilities.contains(t.permission))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name)),
    );
  }

  /// Creates an inspectable proposal, never a reusable boolean consent flag.
  Future<ConfirmationProposal> prepareConfirmation(
    String name,
    Map<String, Object?> input, {
    Duration ttl = const Duration(minutes: 5),
  }) async {
    final tool = _tools[name];
    if (tool == null ||
        tool.tier.level < 2 ||
        _money(tool) ||
        ttl <= Duration.zero ||
        ttl > const Duration(minutes: 15)) {
      throw StateError('Confirmation unavailable');
    }
    final args = _arguments(tool, input);
    final current = _aiActor(tool);
    final target = await tool.resolveTarget(args, current);
    _tenant(current, target);
    final decision = authz.can(
      current.subject,
      tool.permission,
      target.resource,
      current.context,
    );
    // Policies may deny until confirmation is present. Inspection itself is
    // delegated to the host and must enforce authorized before/after reads.
    final diffs = await tool.inspectChanges!(args, current);
    if (diffs.isEmpty) throw StateError('Inspectable diffs required');
    if (!_isCurrent(current, tool)) throw StateError('Session changed');
    _expireSignoffs();
    final proposalId = _ids.next().toString();
    final tokenId = _ids.next().toString();
    final actionId = _ids.next().toString();
    final expiresAt = clock.nowUtc().add(ttl);
    final package = ConfirmationProposal._(
      args,
      actor: current,
      tool: name,
      argsHash: _hash(args),
      target: target,
      policyHash: decision.trace.hash(),
      expiresAt: expiresAt,
      summary: tool.summary!,
      diffs: List.unmodifiable(
        diffs.map((d) => _copyData(d)! as Map<String, Object?>),
      ),
      proposalId: proposalId,
      tokenId: tokenId,
    );
    final storage = confirmationStorage;
    if (storage != null) {
      final nowMs = clock.nowUtc().millisecondsSinceEpoch;
      final orgStr = orgId;
      final sessionId = 'mcp-session-${current.subject.id}';
      final payloadJson = jsonEncode({
        'proposalId': proposalId,
        'argsHash': package.argsHash,
        'policyHash': package.policyHash,
      });
      await storage.runImmediateTransaction((tx) async {
        await tx.execute(
          tx.isPostgres
              ? 'INSERT INTO agt_session '
                    '(id, org_id, actor_id, title, taint_mode, created_at, '
                    'updated_at) '
                    r'VALUES ($1, $2, $3, $4, $5, $6, $7) ON CONFLICT DO NOTHING'
              : 'INSERT OR IGNORE INTO agt_session '
                    '(id, org_id, actor_id, title, taint_mode, created_at, '
                    'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [sessionId, orgStr, current.subject.id, name, 'clean', nowMs, nowMs],
        );
        await tx.execute(
          tx.isPostgres
              ? 'INSERT INTO agt_run '
                    '(id, org_id, session_id, action_id, proposal_id, '
                    'token_id, tool_name, status, payload_json, created_at, '
                    'updated_at) '
                    r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)'
              : 'INSERT INTO agt_run '
                    '(id, org_id, session_id, action_id, proposal_id, '
                    'token_id, tool_name, status, payload_json, created_at, '
                    'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _ids.next().toString(),
            orgStr,
            sessionId,
            actionId,
            proposalId,
            tokenId,
            name,
            'pending',
            payloadJson,
            nowMs,
            nowMs,
          ],
        );
      });
    }
    _packages.add(package);
    return package;
  }

  /// Host invokes after actual user signoff; immutable audit precedes issuance.
  Future<ToolConfirmation> confirm(ConfirmationProposal package) async {
    final current = actor();
    _expireSignoffs();
    if (_tools[package.tool]?.tier == ToolTier.standingPreAuth) {
      throw StateError('Tier 3 requires standing authorization');
    }
    if (!_packages.remove(package) ||
        current.subject != package.actor.subject ||
        !clock.nowUtc().isBefore(package.expiresAt)) {
      throw StateError('Stale signoff');
    }
    await audit(
      ToolAudit(
        tool: package.tool,
        actor: package.actor,
        argsHash: package.argsHash,
        correlationId: 'confirmation:${package.argsHash}',
        outcome: 'confirmed',
      ),
    );
    final signoff = ToolConfirmation._(package);
    _signoffs.add(signoff);
    return signoff;
  }

  /// Approves an inspected bounded effect set once, before Tier 3 execution.
  /// There are no wildcards or reusable boolean consent flags in this grant.
  Future<StandingAuthorization> authorizeStanding(
    Iterable<ConfirmationProposal> packages,
  ) async {
    _expireSignoffs();
    final scope = packages.toList();
    if (scope.isEmpty ||
        scope.length > 64 ||
        scope.toSet().length != scope.length) {
      throw StateError('Standing scope budget or duplicate package');
    }
    Future<void> verify(ConfirmationProposal p) async {
      final tool = _tools[p.tool];
      if (!_packages.contains(p) ||
          tool?.tier != ToolTier.standingPreAuth ||
          postHocReview == null ||
          !clock.nowUtc().isBefore(p.expiresAt)) {
        throw StateError('Standing scope unavailable');
      }
      final current = _aiActor(tool!);
      final latest = await tool.resolveTarget(p._arguments, current);
      _tenant(current, latest);
      if (!_isCurrent(p.actor, tool) ||
          latest.resource != p.target.resource ||
          latest.revision != p.target.revision ||
          authz
                  .can(
                    current.subject,
                    tool.permission,
                    latest.resource,
                    current.context,
                  )
                  .trace
                  .hash() !=
              p.policyHash) {
        throw StateError('Standing scope changed');
      }
    }

    for (final p in scope) {
      await verify(p);
    }
    final keys = scope.map((p) => _hash([p.tool, p.argsHash])).toList();
    if (keys.toSet().length != keys.length) {
      throw StateError('Ambiguous standing effects');
    }
    await audit(
      ToolAudit(
        tool: 'standing-authorization',
        actor: scope.first.actor,
        argsHash: _hash(keys),
        correlationId: 'standing:${_hash(keys)}',
        outcome: 'standing_authorized',
      ),
    );
    for (final p in scope) {
      await verify(p);
    }
    // No async boundary between final validity/ownership checks and issuance.
    if (scope.any(
      (p) => !_packages.contains(p) || !clock.nowUtc().isBefore(p.expiresAt),
    )) {
      throw StateError('Standing scope consumed or expired');
    }
    final effects = <String, ToolConfirmation>{};
    for (var i = 0; i < scope.length; i++) {
      final proof = ToolConfirmation._(scope[i], isStanding: true);
      _packages.remove(scope[i]);
      _signoffs.add(proof);
      effects[keys[i]] = proof;
    }
    return StandingAuthorization._(effects);
  }

  Future<HostToolResult> invoke(
    String name,
    Map<String, Object?> input, {
    required String correlationId,
    required String stepId,
    ToolConfirmation? confirmation,
    bool Function()? cancelled,
  }) async {
    final tool = _tools[name];
    final origin = actor();
    String argsHash;
    try {
      argsHash = _hash(_copyData(input));
    } on FormatException {
      argsHash = _hash('invalid_arguments');
    }
    Future<HostToolResult> deny(String reason, [Decision? d]) async {
      await audit(
        ToolAudit(
          tool: name,
          actor: origin,
          argsHash: argsHash,
          correlationId: correlationId,
          outcome: reason,
          decision: d,
        ),
      );
      return HostToolResult.denied(reason, d);
    }

    if (cancelled?.call() ?? false) return deny('cancelled');
    if (tool == null) return deny('tool_not_registered');
    if (correlationId.isEmpty || stepId.isEmpty) {
      return deny('invalid_envelope');
    }
    if (_money(tool)) return deny('ai_forbidden');
    Map<String, Object?> args;
    try {
      args = _arguments(tool, input);
    } on FormatException {
      return deny('invalid_arguments');
    }
    final current = _aiActor(tool);
    if (current.subject.orgId != orgId) return deny('cross_org');
    final target = await tool.resolveTarget(args, current);
    if (target.resource.orgId != orgId) return deny('cross_org');
    if (!_isCurrent(current, tool)) return deny('session_changed');
    if (tool.tier == ToolTier.draft &&
        target.resource.attrs['state'] != 'draft') {
      return deny('draft_only');
    }
    var confirmed = false;
    if (tool.tier.level >= 2 &&
        confirmation != null &&
        _signoffs.contains(confirmation)) {
      final p = confirmation.package;
      confirmed =
          p.actor.subject == current.subject &&
          p.tool == name &&
          p.argsHash == argsHash &&
          p.target.resource == target.resource &&
          p.target.revision == target.revision &&
          clock.nowUtc().isBefore(p.expiresAt) &&
          (tool.tier != ToolTier.standingPreAuth || confirmation.isStanding);
    }
    if (tool.tier.level >= 2 && !confirmed) {
      return deny('confirmation_required');
    }
    final ctx = AuthzContext(
      channel: 'mcp',
      actorKind: 'ai',
      aiTier: tool.tier.level,
      attrs: {
        ...current.context.attrs,
        'initiator_user_id': current.subject.id,
        'confirmation_present': confirmed,
        'standing_preauth_present': confirmed && confirmation!.isStanding,
      },
    );
    final active = ToolActor(current.subject, ctx);
    final decision = authz.can(
      active.subject,
      tool.permission,
      target.resource,
      ctx,
    );
    if (decision.effect != Effect.allow) return deny(decision.reason, decision);
    if (confirmed) {
      // Compare the policy snapshot before introducing the verified signoff.
      final baseline = authz.can(
        current.subject,
        tool.permission,
        target.resource,
        current.context,
      );
      if (confirmation!.package.policyHash != baseline.trace.hash()) {
        return deny('policy_changed', decision);
      }
    }
    for (final obligation in decision.obligations) {
      if (obligation is ConfirmObligation && confirmed) continue;
      if (!await satisfyObligation(obligation, active, target, decision)) {
        return deny('obligation_${obligation.kind}', decision);
      }
    }
    await audit(
      ToolAudit(
        tool: name,
        actor: active,
        argsHash: argsHash,
        correlationId: correlationId,
        outcome: 'authorized',
        decision: decision,
      ),
    );
    // Async obligation/audit work can outlive a principal or policy change.
    if (!_isCurrent(current, tool) ||
        authz.can(active.subject, tool.permission, target.resource, ctx) !=
            decision) {
      return deny('authorization_changed', decision);
    }
    if (cancelled?.call() ?? false) return deny('cancelled', decision);
    final latest = await tool.resolveTarget(args, active);
    if (latest.resource != target.resource ||
        latest.revision != target.revision) {
      return deny('resource_changed', decision);
    }
    if (confirmed &&
        !clock.nowUtc().isBefore(confirmation!.package.expiresAt)) {
      return deny('confirmation_expired', decision);
    }
    if (cancelled?.call() ?? false) return deny('cancelled', decision);
    if (!_isCurrent(current, tool) ||
        authz.can(active.subject, tool.permission, target.resource, ctx) !=
            decision) {
      return deny('authorization_changed', decision);
    }
    if (tool.read != null) {
      final value = await tool.read!(args, active);
      if (!_isCurrent(current, tool) ||
          authz.can(active.subject, tool.permission, target.resource, ctx) !=
              decision) {
        return deny('authorization_changed', decision);
      }
      await audit(
        ToolAudit(
          tool: name,
          actor: active,
          argsHash: argsHash,
          correlationId: correlationId,
          outcome: 'read',
          decision: decision,
        ),
      );
      if (!_isCurrent(current, tool) ||
          authz.can(active.subject, tool.permission, target.resource, ctx) !=
              decision) {
        return deny('authorization_changed', decision);
      }
      if (cancelled?.call() ?? false) return deny('cancelled', decision);
      return HostToolResult.success(value, decision);
    }
    final invocation = AuthorizedToolCommand._(
      tool,
      args,
      active,
      target,
      decision,
      confirmation,
      correlationId,
      _hash([orgId, active.subject.id, correlationId, stepId]),
    );
    final command = envelope(invocation);
    if (command.commandKey != tool.commandKey ||
        command.orgId.value.toString() != orgId ||
        command.initiator.actorKind != ActorKind.ai ||
        command.initiator.userId?.toString() != active.subject.id ||
        command.idempotencyKey != invocation.idempotencyKey ||
        _hash(command.payload) != argsHash) {
      return deny('untrusted_command_envelope', decision);
    }
    // Consume before the asynchronous command boundary: two simultaneous
    // invocations cannot reuse one signoff with different step identifiers.
    final activeConfirmation = confirmation;
    if (confirmed && activeConfirmation != null) {
      if (!_signoffs.remove(activeConfirmation)) {
        return deny('confirmation_consumed', decision);
      }
      final storage = confirmationStorage;
      final tokenId = activeConfirmation.package.tokenId;
      if (storage != null && tokenId != null) {
        final nowIso = clock.nowUtc().toUtc().toIso8601String();
        final nowMs = clock.nowUtc().millisecondsSinceEpoch;
        final expiresIso = activeConfirmation.package.expiresAt
            .toUtc()
            .toIso8601String();
        final digest = _hash([
          tokenId,
          activeConfirmation.package.argsHash,
          activeConfirmation.package.policyHash,
        ]);
        final consumedDurably = await storage.runImmediateTransaction((
          tx,
        ) async {
          final existing = await tx.query(
            tx.isPostgres
                ? 'SELECT token_id FROM agt_confirmation_tokens '
                      r'WHERE org_id = $1 AND token_id = $2'
                : 'SELECT token_id FROM agt_confirmation_tokens '
                      'WHERE org_id = ? AND token_id = ?',
            [orgId, tokenId],
          );
          if (existing.isNotEmpty) return false;
          await tx.execute(
            tx.isPostgres
                ? 'INSERT INTO agt_confirmation_tokens '
                      '(id, org_id, token_id, token_digest, purpose, outcome, '
                      'expires_at, presented_at) '
                      r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8)'
                : 'INSERT INTO agt_confirmation_tokens '
                      '(id, org_id, token_id, token_digest, purpose, outcome, '
                      'expires_at, presented_at) '
                      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _ids.next().toString(),
              orgId,
              tokenId,
              digest,
              'confirmation',
              'consumed',
              expiresIso,
              nowIso,
            ],
          );
          await tx.execute(
            tx.isPostgres
                ? r'UPDATE agt_run SET status = $1, updated_at = $2 '
                      r'WHERE org_id = $3 AND token_id = $4'
                : 'UPDATE agt_run SET status = ?, updated_at = ? '
                      'WHERE org_id = ? AND token_id = ?',
            ['committed', nowMs, orgId, tokenId],
          );
          return true;
        });
        if (!consumedDurably) {
          return deny('confirmation_consumed', decision);
        }
      }
    }
    final result = await commands
        .dispatch<Map<String, Object?>, Map<String, Object?>>(command);
    await audit(
      ToolAudit(
        tool: name,
        actor: active,
        argsHash: argsHash,
        correlationId: correlationId,
        outcome: result is Ok ? 'executed' : 'failed',
        decision: decision,
      ),
    );
    if (tool.tier == ToolTier.standingPreAuth) {
      try {
        await postHocReview!(
          ToolPostHocReview._(
            confirmation!.package,
            command.commandId.toString(),
            correlationId,
            result is Ok,
          ),
        );
      } on Exception {
        await audit(
          ToolAudit(
            tool: name,
            actor: active,
            argsHash: argsHash,
            correlationId: correlationId,
            outcome: 'review_delivery_failed',
            decision: decision,
          ),
        );
        return deny('review_delivery_failed_reconcile', decision);
      }
    }
    return switch (result) {
      Ok(:final value) => HostToolResult.success(value, decision),
      Err(:final failure) => HostToolResult.denied(failure.message, decision),
    };
  }

  bool _isCurrent(ToolActor snapshot, HostTool tool) {
    final latest = _aiActor(tool);
    return identical(_tools[tool.name], tool) &&
        latest.subject == snapshot.subject &&
        latest.context == snapshot.context;
  }

  ToolActor _aiActor(HostTool tool) {
    final current = actor();
    return ToolActor(
      current.subject,
      AuthzContext(
        channel: 'mcp',
        actorKind: 'ai',
        aiTier: tool.tier.level,
        attrs: {
          ...current.context.attrs,
          'initiator_user_id': current.subject.id,
        },
      ),
    );
  }

  void _tenant(ToolActor a, ToolTarget t) {
    if (a.subject.orgId != orgId || t.resource.orgId != orgId) {
      throw StateError('Cross tenant');
    }
  }

  bool _money(HostTool t) =>
      t.aiForbidden ||
      t.permission == 'payment.execute' ||
      t.permission == 'payment.settle' ||
      t.permission.startsWith('bank.transfer.');
  Map<String, Object?> _arguments(HostTool t, Map<String, Object?> input) {
    final copied = _copyData(input)! as Map<String, Object?>;
    final encoded = CanonicalJson.canonicalize(copied);
    if (encoded.length > 65536) throw const FormatException('Arguments budget');
    final args = jsonDecode(encoded) as Map<String, Object?>;
    _validateValue(t.schema, args, 0);
    return _copyData(args)! as Map<String, Object?>;
  }
}

// Copy before hashing and freeze every level. Cycles and oversized data are
// rejected before recursive canonicalization; callbacks cannot mutate signoffs.
Object? _copyData(Object? input) {
  var nodes = 0;
  Object? copy(Object? value, int depth) {
    if (++nodes > 10000 || depth > 16) {
      throw const FormatException('JSON budget');
    }
    if (value is String) {
      if (value.length > 65536) throw const FormatException('String budget');
      return value;
    }
    if (value == null || value is int || value is bool) return value;
    if (value is List<Object?>) {
      return List<Object?>.unmodifiable(value.map((v) => copy(v, depth + 1)));
    }
    if (value is Map<String, Object?>) {
      return Map<String, Object?>.unmodifiable(
        value.map(
          (k, v) => MapEntry(k, copy(v, depth + 1)),
        ),
      );
    }
    throw const FormatException('Canonical JSON data required');
  }

  return copy(input, 0);
}

String _hash(Object? value) => sha256Hex(
  Uint8List.fromList(utf8.encode(CanonicalJson.canonicalize(value))),
);

// Closed, finite tool-schema subset. Unsupported schema constructs fail during
// registration, so a field cannot silently skip runtime validation.
void _validateSchema(Map<String, Object?> s, int depth) {
  if (depth > 16 ||
      s.keys.any(
        (k) => !const {
          'type',
          'properties',
          'required',
          'additionalProperties',
          'items',
          'enum',
          'minimum',
          'maximum',
          'description',
        }.contains(k),
      )) {
    throw ArgumentError('Unsupported tool schema');
  }
  if (!const {
    'object',
    'array',
    'string',
    'integer',
    'number',
    'boolean',
  }.contains(s['type'])) {
    throw ArgumentError('Schema type');
  }
  if (s['description'] != null && s['description'] is! String ||
      s['enum'] != null &&
          (s['enum'] is! List || (s['enum']! as List).isEmpty) ||
      ['minimum', 'maximum'].any((k) => s[k] != null && s[k] is! int) ||
      (s['minimum'] is int &&
          s['maximum'] is int &&
          (s['minimum']! as int) > (s['maximum']! as int))) {
    throw ArgumentError('Invalid schema constraints');
  }
  if (s['type'] == 'object') {
    if (s['additionalProperties'] != false ||
        s['properties'] is! Map<String, Object?>) {
      throw ArgumentError('Closed object schema required');
    }
    final props = s['properties']! as Map<String, Object?>;
    for (final value in props.values) {
      if (value is! Map<String, Object?>) {
        throw ArgumentError('Property schema');
      }
      _validateSchema(value, depth + 1);
    }
    final required = s['required'] ?? const <Object?>[];
    if (required is! List ||
        required.any((k) => k is! String || !props.containsKey(k))) {
      throw ArgumentError('Schema required');
    }
  }
  if (s['type'] == 'array') {
    final items = s['items'];
    if (items is! Map<String, Object?>) throw ArgumentError('Items schema');
    _validateSchema(items, depth + 1);
  }
}

void _validateValue(Map<String, Object?> s, Object? value, int depth) {
  if (depth > 16) throw const FormatException('Arguments depth');
  final matches = switch (s['type']) {
    'object' => value is Map<String, Object?>,
    'array' => value is List<Object?>,
    'string' => value is String,
    'integer' => value is int,
    'number' => value is num && value.isFinite,
    'boolean' => value is bool,
    _ => false,
  };
  if (!matches || s['enum'] is List && !(s['enum']! as List).contains(value)) {
    throw const FormatException('Argument type or enum');
  }
  if (value is Map<String, Object?>) {
    final properties = s['properties']! as Map<String, Object?>;
    if (value.keys.any((k) => !properties.containsKey(k)) ||
        (s['required'] as List? ?? const []).any(
          (k) => !value.containsKey(k),
        )) {
      throw const FormatException('Argument fields');
    }
    for (final entry in value.entries) {
      _validateValue(
        properties[entry.key]! as Map<String, Object?>,
        entry.value,
        depth + 1,
      );
    }
  }
  if (value is List<Object?>) {
    for (final item in value) {
      _validateValue(s['items']! as Map<String, Object?>, item, depth + 1);
    }
  }
  if (value is num &&
      (s['minimum'] is num && value < (s['minimum']! as num) ||
          s['maximum'] is num && value > (s['maximum']! as num))) {
    throw const FormatException('Argument range');
  }
}
