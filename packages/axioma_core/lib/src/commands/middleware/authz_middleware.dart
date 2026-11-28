import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/commands/middleware/command_middleware.dart';

/// Durable sink for denied write attempts.
// This object boundary allows audit persistence without a storage dependency.
// ignore: one_member_abstracts
abstract interface class AuthzDenySink {
  /// Records the decision before returning denial.
  Future<void> record(CommandContext context, Decision decision);
}

/// Trusted resolved inputs; never populated directly from untrusted payload.
final class CommandAuthorization {
  /// Binds the authenticated subject and stored target to entry-point metadata.
  const CommandAuthorization(
    this.subject,
    this.resource,
    this.context, {
    this.reason,
  });

  /// Authenticated rights-bearing principal.
  final Subject subject;

  /// Target loaded and scoped by the trusted resolver.
  final ResourceRef resource;

  /// Verified context, including confirmation provenance and logical time.
  final AuthzContext context;

  /// Explicit justification extracted and validated by the trusted resolver.
  final String? reason;
}

/// Prepares a fresh snapshot and target using trusted host services.
typedef CommandAuthzResolver =
    Future<CommandAuthorization> Function(CommandContext context);

/// Executes one obligation; false means the handler must remain uncalled.
typedef CommandObligationExecutor =
    Future<bool> Function(
      CommandContext context,
      CommandAuthorization input,
      Obligation obligation,
    );

/// Persists each write decision, including allowed retries and PEP denials.
typedef CommandDecisionRecorder =
    Future<void> Function(CommandContext context, Decision decision);

/// The sole command authorization PEP: decision, obligations, then next stage.
final class AuthzMiddleware extends CommandMiddleware {
  /// Missing resolver or recorder fails closed until the host wires both ports.
  const AuthzMiddleware(
    this._denySink, {
    this.resolve,
    this.executeObligation,
    this.recordDecision,
  });
  final AuthzDenySink _denySink;

  /// Trusted input/snapshot preparation.
  final CommandAuthzResolver? resolve;

  /// Host enforcement for reason, approval, confirmation or read-audit.
  final CommandObligationExecutor? executeObligation;

  /// Durable write trace recording, required before proceeding.
  final CommandDecisionRecorder? recordDecision;

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) async {
    final resolver = resolve;
    final recorder = recordDecision;
    if (resolver == null || recorder == null) {
      return _failure(context, 'AUTHZ_UNAVAILABLE');
    }
    Decision decision;
    CommandAuthorization input;
    try {
      input = await resolver(context);
      final envelope = context.envelope;
      final initiator = envelope.initiator;
      final expectedUser = initiator.userId?.toString();
      if (input.subject.orgId != envelope.orgId.value.toString() ||
          input.context.actorKind !=
              switch (initiator.actorKind) {
                ActorKind.plugin || ActorKind.integration => 'vendor',
                final kind => kind.name,
              } ||
          ((input.context.actorKind == 'ai' ||
                  input.context.actorKind == 'user') &&
              expectedUser == null) ||
          (expectedUser != null && input.subject.id != expectedUser)) {
        return _failure(context, 'AUTHZ_UNTRUSTED_INPUT');
      }
      decision = context.context.authz.can(
        input.subject,
        context.spec.requiredAbility,
        input.resource,
        input.context,
      );
      await recorder(context, decision);
    } on Exception {
      return _failure(context, 'AUTHZ_UNAVAILABLE');
    }
    context.authzDecision = decision;
    if (decision.effect == Effect.deny) {
      await _denySink.record(context, decision);
      return _failure(context, decision.reason);
    }
    for (final obligation in decision.obligations) {
      if (obligation is ReasonRequiredObligation &&
          (input.reason == null || input.reason!.trim().isEmpty)) {
        await _denySink.record(context, decision);
        return _failure(context, 'AUTHZ_OBLIGATION_reasonRequired');
      }
      final executor = executeObligation;
      var satisfied = false;
      if (executor != null) {
        try {
          satisfied = await executor(context, input, obligation);
        } on Exception {
          satisfied = false;
        }
      }
      if (!satisfied) {
        await _denySink.record(context, decision);
        return _failure(context, 'AUTHZ_OBLIGATION_${obligation.kind}');
      }
    }
    return next();
  }

  Result<R> _failure<R>(CommandContext context, String reason) =>
      Result.failure(
        PermissionFailure(
          message: 'Authorization denied: $reason',
          action: context.spec.requiredAbility,
          resource: context.spec.key,
          details: {
            'reason': reason,
            'trace_ref': ?context.authzDecision?.trace.ref,
            'correlation_id': context.envelope.correlationId?.toOtlpTraceId(),
          },
        ),
      );
}
