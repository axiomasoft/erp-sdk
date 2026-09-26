import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/src/bus/subscription.dart';
import 'package:axioma_events/src/registry/event_type_registry.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Ordered sync delivery with isolated asynchronous fan-out (SP-6).
final class EventBusImpl extends EventBus {
  /// Uses the single event catalog and the sanitized telemetry logger.
  EventBusImpl({required this._registry, required this._log});
  final EventTypeRegistry _registry;
  final AxiomaLogger _log;
  final List<_Subscriber> _subs = [];
  var _sequence = 0;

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
    late final _Subscriber entry;
    final token = EventSubscription(() => _subs.remove(entry));
    entry = _Subscriber(
      pattern,
      handler,
      owner,
      mode,
      priority,
      _sequence++,
      token,
    );
    _subs.add(entry);
    return token;
  }

  @override
  Future<void> publish(EventEnvelope envelope) async {
    if (!_registry.isRegistered(envelope.type)) {
      throw StateError('Event type not registered: ${envelope.type.value}');
    }
    final matched =
        _subs.where((s) => envelope.type.matchesPattern(s.pattern)).toList()
          ..sort((a, b) {
            final priority = b.priority.compareTo(a.priority);
            return priority != 0 ? priority : a.sequence.compareTo(b.sequence);
          });
    for (final s in matched.where((s) => s.mode == DeliveryMode.sync)) {
      await _guarded(s, envelope);
    }
    for (final s in matched.where((s) => s.mode == DeliveryMode.async)) {
      scheduleMicrotask(() => unawaited(_guarded(s, envelope)));
    }
  }

  Future<void> _guarded(_Subscriber s, EventEnvelope envelope) async {
    if (!s.token.isActive) return;
    await Observability.runWithContext(
      TelemetryContext(
        correlationId: envelope.correlationId.toUlid(),
        causationId: envelope.causationId,
      ),
      () async {
        try {
          await s.handler(envelope);
        } on Object {
          _log.log('events.subscriber_failed', {
            'error_code': 'EVT_SUBSCRIBER_FAILED',
          }, level: TelemetryLevel.error);
        }
      },
    );
  }

  @override
  void unsubscribeAll(Object owner) {
    for (final s in _subs.toList()) {
      if (identical(s.owner, owner) || s.owner == owner) s.token.cancel();
    }
  }
}

final class _Subscriber {
  const _Subscriber(
    this.pattern,
    this.handler,
    this.owner,
    this.mode,
    this.priority,
    this.sequence,
    this.token,
  );
  final String pattern;
  final EventHandler handler;
  final Object owner;
  final DeliveryMode mode;
  final int priority;
  final int sequence;
  final EventSubscription token;
}
