import 'package:axioma_contracts/src/obs/telemetry_context.dart';
import 'package:meta/meta.dart';

/// Disposable signal category; durable business audit is a separate port.
enum TelemetrySignal {
  /// Structured operational log.
  log,

  /// Integer counter or measurement.
  metric,

  /// Completed operation duration.
  span,
}

/// Priority used by the disposable store's retention policy.
enum TelemetryLevel {
  /// Diagnostic entry.
  debug,

  /// Normal operation.
  info,

  /// Failed operation.
  error,
}

/// Structured, sanitized telemetry passed to the product's chosen sink.
@immutable
final class TelemetryEvent {
  /// Takes an immutable copy of the fields.
  TelemetryEvent({
    required this.signal,
    required this.level,
    required this.code,
    required this.context,
    required this.occurredAt,
    required Map<String, Object> fields,
  }) : fields = Map<String, Object>.unmodifiable(fields) {
    if (!occurredAt.isUtc) {
      throw ArgumentError.value(occurredAt, 'occurredAt', 'Must be UTC');
    }
  }

  /// Signal category.
  final TelemetrySignal signal;

  /// Retention priority.
  final TelemetryLevel level;

  /// Stable allow-listed operation code, never a free-form message.
  final String code;

  /// Request correlation.
  final TelemetryContext context;

  /// UTC instant from the injected clock.
  final DateTime occurredAt;

  /// Allow-listed scalars; no documents, raw amounts or personal data.
  final Map<String, Object> fields;
}

/// Adapter boundary for disposable telemetry (never the audit journal).
///
/// Implementations extend this base; optional operations have safe defaults.
abstract class ObservabilitySink {
  /// Base constructor for sink adapters.
  const ObservabilitySink();

  /// Records an already sanitized event.
  void record(TelemetryEvent event);

  /// Returns disposable buffered events if supported by the adapter.
  List<TelemetryEvent> export() => const [];

  /// Discards disposable events if supported by the adapter.
  void purge() {}
}
