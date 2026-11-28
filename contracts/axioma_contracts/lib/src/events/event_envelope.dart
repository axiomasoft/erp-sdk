import 'package:axioma_contracts/src/events/correlation.dart';
import 'package:axioma_contracts/src/events/initiator.dart';
import 'package:axioma_contracts/src/values/org_id.dart';
import 'package:axioma_contracts/src/values/ulid.dart';

/// Dot-hierarchical event name; subscriptions may wildcard the final segment.
extension type const EventType(String value) {
  /// Whether this concrete name belongs to a valid subscription pattern.
  bool matchesPattern(String pattern) {
    if (!isValidPattern(pattern)) return false;
    final parts = value.split('.');
    final expected = pattern.split('.');
    if (parts.length != expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (expected[i] != '*' && expected[i] != parts[i]) return false;
    }
    return true;
  }

  /// Concrete event names contain nonempty identifier segments, without '*'.
  bool get isValid => RegExp(
    r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)*$',
  ).hasMatch(value);

  /// Only an entire final segment can be a wildcard, including bare '*'.
  static bool isValidPattern(String pattern) {
    if (pattern == '*') return true;
    final concrete = pattern.endsWith('.*')
        ? pattern.substring(0, pattern.length - 2)
        : pattern;
    return EventType(concrete).isValid;
  }
}

/// Tenant-bound event; production callers use EnvelopeFactory (D76/RV-9).
final class EventEnvelope {
  /// Direct construction is reserved for conformance tests.
  const EventEnvelope({
    required this.eventId,
    required this.type,
    required this.payload,
    required this.orgId,
    required this.occurredAt,
    required this.initiator,
    required this.correlationId,
    this.causationId,
  });

  /// Unique event identity.
  final Ulid eventId;

  /// Registered event type.
  final EventType type;

  /// Canonicalizable JSON payload owned by the publisher.
  final Map<String, Object?> payload;

  /// Tenant within which this event occurred.
  final OrgId orgId;

  /// Time provided by the injected clock.
  final DateTime occurredAt;

  /// Authenticated operation provenance.
  final Initiator initiator;

  /// Root correlation shared with telemetry and audit.
  final CorrelationId correlationId;

  /// Command or event that caused this event.
  final Ulid? causationId;
}
