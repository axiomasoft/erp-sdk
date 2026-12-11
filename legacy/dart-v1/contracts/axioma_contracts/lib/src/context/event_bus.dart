import 'package:axioma_contracts/src/events/event_envelope.dart';

/// Callback invoked for one subscribed event.
typedef EventHandler = Future<void> Function(EventEnvelope envelope);

/// Delivery timing relative to the publisher.
enum DeliveryMode {
  /// Ordered inline delivery; publish waits for completion.
  sync,

  /// Independent microtask fan-out; publish does not wait for completion.
  async,
}

/// Revocable subscription; cancel is idempotent.
// ignore: one_member_abstracts
abstract interface class Subscription {
  /// Prevents future deliveries, including queued fan-out after unload.
  void cancel();
}

/// In-process event facet; implementations extend this contract (02 §2.2).
abstract base class EventBus {
  /// Subscribes a module to an exact name or final-segment wildcard.
  Subscription subscribe(
    String pattern,
    EventHandler handler, {
    required Object owner,
    DeliveryMode mode = DeliveryMode.async,
    int priority = 0,
  });

  /// Delivers sync subscribers and schedules independent async subscribers.
  Future<void> publish(EventEnvelope envelope);

  /// Removes every subscription owned by a module before unloading it.
  void unsubscribeAll(Object owner);
}
