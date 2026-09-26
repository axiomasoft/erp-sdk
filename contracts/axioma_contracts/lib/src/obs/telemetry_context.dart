import 'package:axioma_contracts/src/values/ulid.dart';
import 'package:meta/meta.dart';

/// Request correlation inherited by logs, metrics and spans.
@immutable
final class TelemetryContext {
  /// Requires a validated 128-bit identifier; raw strings parse at the
  /// boundary.
  const TelemetryContext({required this.correlationId, this.causationId});

  /// Root request identifier, shared by all descendant operations.
  final Ulid correlationId;

  /// Optional command that caused this operation.
  final Ulid? causationId;

  /// OTLP's lowercase 32-hex representation of the same 128 bits.
  String get traceHex => correlationId
      .toBytes()
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}
