import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';

/// Single source of event documentation, schema and webhook visibility.
final class EventTypeSpec {
  /// Describes the owning package's event and its JSON Schema payload.
  const EventTypeSpec({
    required this.type,
    required this.ownerPackage,
    required this.summary,
    required this.payloadJsonSchema,
    this.webhookExposed = false,
  });

  /// Concrete dot-hierarchical event name.
  final EventType type;

  /// Package responsible for publishing this event.
  final String ownerPackage;

  /// Human-readable event summary.
  final String summary;

  /// Shared JSON Schema for AsyncAPI and webhooks.
  final Map<String, Object?> payloadJsonSchema;

  /// Whether this event appears in the external webhook catalog.
  final bool webhookExposed;
}

/// Process-local event registry; duplicate publication contracts fail closed.
final class EventTypeRegistry {
  final Map<EventType, EventTypeSpec> _types = {};

  /// Registers a concrete type once; invalid names and conflicts are bugs.
  void register(EventTypeSpec spec) {
    if (!spec.type.isValid) {
      throw ArgumentError.value(spec.type.value, 'type', 'Invalid event type');
    }
    if (_types.containsKey(spec.type)) {
      throw StateError('Event type already registered: ${spec.type.value}');
    }
    _types[spec.type] = spec;
  }

  /// Whether publishers may dispatch this type.
  bool isRegistered(EventType type) => _types.containsKey(type);

  /// Looks up the one schema associated with a type.
  EventTypeSpec? spec(EventType type) => _types[type];

  /// Read-only snapshot in registration order.
  Iterable<EventTypeSpec> get all => List.unmodifiable(_types.values);

  /// Selects exactly the types exposed through webhooks.
  List<EventTypeSpec> webhookCatalog() =>
      all.where((s) => s.webhookExposed).toList();

  /// Returns an expected failure when a plugin subscribes to unknown patterns.
  Result<void> validateSubscriptions(List<String> patterns) {
    final dead = patterns
        .where((p) => !all.any((s) => s.type.matchesPattern(p)))
        .toList();
    return dead.isEmpty
        ? const Result.ok(null)
        : Result.failure(
            ValidationFailure(
              code: 'EVT_UNKNOWN_SUBSCRIPTION',
              details: {'patterns': dead},
            ),
          );
  }

  /// AsyncAPI 3 channels as YAML, with JSON flow-style payload schemas.
  /// Sorting makes output independent of package registration order.
  String asyncApiFragment() {
    if (_types.isEmpty) return 'channels: {}\n';
    final specs = all.toList()
      ..sort((a, b) => a.type.value.compareTo(b.type.value));
    final yaml = StringBuffer('channels:\n');
    for (final s in specs) {
      final name = jsonEncode(s.type.value);
      yaml
        ..writeln('  $name:')
        ..writeln('    address: $name')
        ..writeln('    messages:')
        ..writeln('      event:')
        ..writeln('        name: $name')
        ..writeln('        summary: ${jsonEncode(s.summary)}')
        ..writeln('        payload: ${jsonEncode(s.payloadJsonSchema)}');
    }
    return yaml.toString();
  }
}
