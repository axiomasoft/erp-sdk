import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Sole production builder of events and root correlation (D76/RV-9).
final class EnvelopeFactory {
  /// Injects identifier generation and UTC time; ambient context uses Zone.
  const EnvelopeFactory({required this._ids, required this._clock});
  final UlidGenerator _ids;
  final Clock _clock;

  /// Mints a root at an initiation point; seed it through runWithContext.
  CorrelationId mintRoot() => CorrelationId.fromUlid(_ids.next());

  /// Inherits the ambient root, minting only when called outside a request.
  EventEnvelope event({
    required EventType type,
    required Map<String, Object?> payload,
    required OrgId orgId,
    required Initiator initiator,
    Ulid? causationId,
  }) {
    final context = Observability.currentContext;
    return EventEnvelope(
      eventId: _ids.next(),
      type: type,
      payload: payload,
      orgId: orgId,
      occurredAt: _clock.nowUtc(),
      initiator: initiator,
      correlationId: context == null
          ? mintRoot()
          : CorrelationId.fromUlid(context.correlationId),
      causationId: causationId,
    );
  }
}
