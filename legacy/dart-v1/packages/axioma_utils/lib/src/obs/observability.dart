import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_utils/src/time/clock.dart';

const _contextKey = #axiomaTelemetryContext;

/// Sink used when collection is disabled; no storage or exporter dependency.
final class NoopObservabilitySink extends ObservabilitySink {
  /// Creates a stateless sink.
  const NoopObservabilitySink();

  @override
  void record(TelemetryEvent event) {}
}

/// OTel-free operational telemetry with request-scoped correlation and
/// filtering.
final class Observability {
  /// Code registry must contain only approved operational counters/events.
  Observability({
    required this._clock,
    required Set<String> allowedCodes,
    this._sink = const NoopObservabilitySink(),
  }) : _allowedCodes = Set<String>.unmodifiable(allowedCodes);

  final Clock _clock;
  final ObservabilitySink _sink;
  final Set<String> _allowedCodes;

  /// Ambient request context, preserved through asynchronous Zone
  /// continuations.
  static TelemetryContext? get currentContext =>
      Zone.current[_contextKey] as TelemetryContext?;

  /// Seeds correlation for this operation and its asynchronous descendants.
  static T runWithContext<T>(TelemetryContext context, T Function() action) =>
      runZoned(action, zoneValues: {_contextKey: context});

  /// Structured log: unknown codes and non-allow-listed fields are discarded.
  void log(
    String code,
    Map<String, Object> fields, {
    TelemetryLevel level = TelemetryLevel.info,
  }) => _record(TelemetrySignal.log, level, code, fields, currentContext);

  /// Nonnegative integer operational counter; amounts must never be submitted.
  void metric(String code, int count) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'Must be nonnegative');
    }
    _record(TelemetrySignal.metric, TelemetryLevel.info, code, {
      'count': count,
    }, currentContext);
  }

  /// Starts a duration measurement, retaining its original correlation context.
  ObservabilitySpan startSpan(String code) =>
      ObservabilitySpan._(code, _clock.nowUtc(), currentContext);

  /// Records a span once; elapsed duration comes solely from the injected
  /// clock.
  void endSpan(ObservabilitySpan span) {
    if (span._ended) return;
    span._ended = true;
    final elapsed = _clock.nowUtc().difference(span._started).inMilliseconds;
    _record(TelemetrySignal.span, TelemetryLevel.info, span._code, {
      'duration_ms': elapsed < 0 ? 0 : elapsed,
    }, span._context);
  }

  /// Captures a stable error code, without an exception message or stack/PII.
  void captureException(String code, {required String errorCode}) =>
      log(code, {'error_code': errorCode}, level: TelemetryLevel.error);

  void _record(
    TelemetrySignal signal,
    TelemetryLevel level,
    String code,
    Map<String, Object> fields,
    TelemetryContext? context,
  ) {
    if (context == null || !_allowedCodes.contains(code)) return;
    final safe = <String, Object>{};
    for (final entry in fields.entries) {
      switch (entry.key) {
        case 'duration_ms':
        case 'retry_count':
        case 'count':
          final value = entry.value;
          if (value is int && value >= 0) safe[entry.key] = value;
        case 'offline':
          if (entry.value is bool) safe[entry.key] = entry.value;
        case 'error_code':
          final value = entry.value;
          if (value is String &&
              RegExp(r'^[A-Z][A-Z0-9_]{0,31}$').hasMatch(value)) {
            safe[entry.key] = value;
          }
      }
    }
    try {
      _sink.record(
        TelemetryEvent(
          signal: signal,
          level: level,
          code: code,
          context: context,
          occurredAt: _clock.nowUtc(),
          fields: safe,
        ),
      );
    } on Object {
      // Disposable telemetry failure cannot change the business result (SP-27).
    }
  }
}

/// Opaque duration handle created by the facade; no external tracing SDK.
final class ObservabilitySpan {
  ObservabilitySpan._(this._code, this._started, this._context);

  final String _code;
  final DateTime _started;
  final TelemetryContext? _context;
  bool _ended = false;
}
