import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/src/bus/subscription.dart';

/// Domain-test bus that records publications without delivering callbacks.
final class RecordingEventBus extends EventBus {
  /// Published events in call order; tests may clear their own recording.
  final List<EventEnvelope> published = [];

  @override
  Future<void> publish(EventEnvelope envelope) async => published.add(envelope);

  @override
  Subscription subscribe(
    String pattern,
    EventHandler handler, {
    required Object owner,
    DeliveryMode mode = DeliveryMode.async,
    int priority = 0,
  }) {
    if (!EventType.isValidPattern(pattern)) {
      throw ArgumentError.value(pattern, 'pattern', 'Invalid event pattern');
    }
    return EventSubscription(() {});
  }

  @override
  void unsubscribeAll(Object owner) {}
}
