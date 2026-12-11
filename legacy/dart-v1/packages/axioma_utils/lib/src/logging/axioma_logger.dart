import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_utils/src/obs/observability.dart';

/// Structured logging port backed by the shared sanitized observability facade.
final class AxiomaLogger {
  /// Uses the injected facade's sink, code registry, clock and Zone context.
  const AxiomaLogger(this._observability);

  final Observability _observability;

  /// Records an approved code and operational fields; never accepts a message.
  void log(
    String code,
    Map<String, Object> fields, {
    TelemetryLevel level = TelemetryLevel.info,
  }) => _observability.log(code, fields, level: level);
}
