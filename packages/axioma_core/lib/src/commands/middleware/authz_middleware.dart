import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/middleware/command_middleware.dart';

/// Durable sink for denied write attempts.
// A port object keeps persistence replaceable without exposing its backend.
// ignore: one_member_abstracts
abstract interface class AuthzDenySink {
  /// Records a deny decision before returning it to the caller.
  Future<void> record(CommandContext context, AuthzDecision decision);
}

/// PEP that delegates all policy semantics to the Authz facet.
final class AuthzMiddleware extends CommandMiddleware {
  /// Creates a policy-enforcement stage.
  const AuthzMiddleware(this._denySink);

  final AuthzDenySink _denySink;

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) async {
    final envelope = context.envelope;
    final decision = await context.context.authz.can(
      initiator: envelope.initiator,
      ability: context.spec.requiredAbility,
      orgId: envelope.orgId,
      resource: envelope.payload,
    );
    if (decision.allowed) return next();
    await _denySink.record(context, decision);
    return Result.failure(
      PermissionFailure(
        message: 'Authorization denied: ${decision.reasonCode ?? 'DENIED'}',
        action: context.spec.requiredAbility,
        resource: context.spec.key,
        details: {
          'trace_ref': ?decision.traceRef,
          'correlation_id': envelope.correlationId?.toOtlpTraceId(),
        },
      ),
    );
  }
}
