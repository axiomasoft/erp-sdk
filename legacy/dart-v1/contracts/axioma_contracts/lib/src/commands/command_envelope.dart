import 'package:axioma_contracts/src/events/correlation.dart';
import 'package:axioma_contracts/src/events/initiator.dart';
import 'package:axioma_contracts/src/values/org_id.dart';
import 'package:axioma_contracts/src/values/ulid.dart';

/// Immutable invocation carried by every UI, API, AXF and MCP write path.
final class CommandEnvelope<P> {
  /// Creates an invocation. A nullable correlation ID lets the bus reject
  /// hand-built envelopes explicitly instead of crashing while parsing them.
  const CommandEnvelope({
    required this.commandId,
    required this.commandKey,
    required this.payload,
    required this.orgId,
    required this.initiator,
    this.correlationId,
    this.causationId,
    this.idempotencyKey,
  });

  /// Unique command identity.
  final Ulid commandId;

  /// Stable registry key, such as `finance.invoice.post`.
  final String commandKey;

  /// Typed handler input.
  final P payload;

  /// Tenant boundary selected by the authenticated entry point.
  final OrgId orgId;

  /// Authenticated provenance of the operation.
  final Initiator initiator;

  /// Request correlation; missing values are rejected by core middleware.
  final CorrelationId? correlationId;

  /// Command that caused this command, if any.
  final Ulid? causationId;

  /// Retry key scoped by command and organization.
  final String? idempotencyKey;
}
