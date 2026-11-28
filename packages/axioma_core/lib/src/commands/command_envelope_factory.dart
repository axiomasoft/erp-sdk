import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Sole core builder for correlated command envelopes.
final class CommandEnvelopeFactory {
  /// Creates a builder over the shared ID source and root factory.
  const CommandEnvelopeFactory({
    required this.ids,
    required this.roots,
  });

  /// Shared command identifier source.
  final UlidGenerator ids;

  /// Existing Zone-aware correlation root factory.
  final EnvelopeFactory roots;

  /// Creates an invocation that inherits ambient correlation or mints a root.
  CommandEnvelope<P> command<P>({
    required String commandKey,
    required P payload,
    required OrgId orgId,
    required Initiator initiator,
    Ulid? causationId,
    String? idempotencyKey,
  }) {
    if (commandKey.isEmpty) {
      throw ArgumentError.value(commandKey, 'commandKey', 'Must not be empty');
    }
    final commandId = ids.next();
    final ambient = Observability.currentContext;
    final correlationId = ambient == null
        ? roots.mintRoot()
        : CorrelationId.fromUlid(ambient.correlationId);
    return CommandEnvelope(
      commandId: commandId,
      commandKey: commandKey,
      payload: payload,
      orgId: orgId,
      initiator: initiator,
      correlationId: correlationId,
      causationId: causationId,
      idempotencyKey: idempotencyKey,
    );
  }
}
