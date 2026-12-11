import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/commands/middleware/command_middleware.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Successful command audit record linked to telemetry and PDP traces.
final class AuditRecord {
  /// Creates a write audit record.
  const AuditRecord({
    required this.commandId,
    required this.commandKey,
    required this.correlationId,
    required this.initiator,
    required this.orgId,
    required this.at,
    this.authzTrace,
  });

  /// Unique invocation identity.
  final Ulid commandId;

  /// Stable command registry key.
  final String commandKey;

  /// Correlation shared with telemetry and authorization traces.
  final CorrelationId correlationId;

  /// Authenticated provenance.
  final Initiator initiator;

  /// Tenant boundary.
  final OrgId orgId;

  /// UTC completion time.
  final DateTime at;

  /// Full write evidence; stored alongside the command audit record.
  final DecisionTrace? authzTrace;
}

/// Durable sink for successful command execution.
// A port object keeps persistence replaceable without exposing its backend.
// ignore: one_member_abstracts
abstract interface class AuditSink {
  /// Appends one immutable audit record.
  Future<void> record(AuditRecord record);
}

/// Audits only successful handler outcomes.
final class AuditMiddleware extends CommandMiddleware {
  /// Creates an audit stage.
  const AuditMiddleware(this._sink, this._clock);

  final AuditSink _sink;
  final Clock _clock;

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) async {
    final result = await next();
    if (!result.isOk) return result;
    final envelope = context.envelope;
    await _sink.record(
      AuditRecord(
        commandId: envelope.commandId,
        commandKey: context.spec.key,
        correlationId: envelope.correlationId!,
        initiator: envelope.initiator,
        orgId: envelope.orgId,
        at: _clock.nowUtc(),
        authzTrace: context.authzDecision?.trace,
      ),
    );
    return result;
  }
}
