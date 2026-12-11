import 'dart:async';

/// Minimal domain event envelope used by the delivery proof.
final class EventEnvelope {
  /// Creates a tenant-bound event.
  const EventEnvelope({
    required this.type,
    required this.orgId,
    this.payload = const {},
  });

  /// Dot-separated event type.
  final String type;

  /// Event owner.
  final String orgId;

  /// Event details.
  final Map<String, Object?> payload;
}

/// An isolated subscriber failure returned to the publisher.
final class DeliveryFailure {
  /// Records which subscription failed.
  const DeliveryFailure(this.subscriptionId, this.error);

  /// Stable subscription identity.
  final int subscriptionId;

  /// Caught error.
  final Object error;
}

/// Handle that can unsubscribe exactly once.
final class EventSubscription {
  EventSubscription._(this.id, this.owner, this._cancel);

  /// Stable subscription identity.
  final int id;

  /// Module that owns the subscription.
  final String owner;

  final void Function(int) _cancel;
  bool _active = true;

  /// Whether delivery is still enabled.
  bool get isActive => _active;

  /// Detaches this subscriber; repeated calls are harmless.
  void cancel() {
    if (!_active) return;
    _active = false;
    _cancel(id);
  }
}

/// Synchronous or asynchronous event callback.
typedef EventHandler = FutureOr<void> Function(EventEnvelope);
typedef _SubscriptionEntry = ({
  String type,
  EventHandler handler,
  EventSubscription token,
});

/// In-process event bus with independent subscribers.
final class EventBus {
  final _subscriptions = <int, _SubscriptionEntry>{};
  var _nextId = 0;

  /// Adds a handler for one event type under a module owner.
  EventSubscription subscribe(
    String type,
    String owner,
    EventHandler handler,
  ) {
    final id = ++_nextId;
    final token = EventSubscription._(id, owner, _subscriptions.remove);
    _subscriptions[id] = (type: type, handler: handler, token: token);
    return token;
  }

  /// Removes every subscription owned by a module before its unload completes.
  void unload(String owner) {
    for (final item in _subscriptions.values.toList()) {
      if (item.token.owner == owner) item.token.cancel();
    }
  }

  /// Delivers synchronous callbacks in registration order, isolating failures.
  /// Async callbacks require [publishAsync].
  List<DeliveryFailure> publishSync(EventEnvelope event) {
    final failures = <DeliveryFailure>[];
    for (final item in _matching(event.type)) {
      if (!item.token.isActive) continue;
      try {
        final result = item.handler(event);
        if (result is Future<void>) {
          unawaited(result.catchError((Object _) {}));
          throw StateError('Async subscriber requires publishAsync');
        }
      } on Object catch (error) {
        failures.add(DeliveryFailure(item.token.id, error));
      }
    }
    return failures;
  }

  /// Starts every subscriber before awaiting any one of them.
  Future<List<DeliveryFailure>> publishAsync(EventEnvelope event) async {
    final pending = <Future<DeliveryFailure?>>[];
    for (final item in _matching(event.type)) {
      if (!item.token.isActive) continue;
      pending.add(
        Future.sync(() => item.handler(event)).then<DeliveryFailure?>(
          (_) => null,
          onError: (Object error) => DeliveryFailure(item.token.id, error),
        ),
      );
    }
    return (await Future.wait(pending)).whereType<DeliveryFailure>().toList();
  }

  List<_SubscriptionEntry> _matching(
    String type,
  ) => _subscriptions.values.where((item) => item.type == type).toList();
}

/// Test double that records the events sent through either delivery mode.
final class RecordingEventBus {
  /// Creates a recorder around an in-process bus.
  RecordingEventBus(this.bus);

  /// Wrapped bus.
  final EventBus bus;

  /// Events observed by this recorder.
  final events = <EventEnvelope>[];

  /// Records and delivers synchronously.
  List<DeliveryFailure> publishSync(EventEnvelope event) {
    events.add(event);
    return bus.publishSync(event);
  }

  /// Records and delivers asynchronously.
  Future<List<DeliveryFailure>> publishAsync(EventEnvelope event) {
    events.add(event);
    return bus.publishAsync(event);
  }
}
