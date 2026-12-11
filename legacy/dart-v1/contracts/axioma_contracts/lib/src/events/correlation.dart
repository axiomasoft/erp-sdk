import 'dart:typed_data';

import 'package:axioma_contracts/src/values/ulid.dart';
import 'package:meta/meta.dart';

/// Immutable 128-bit request identity; span IDs remain separate (12 §3.1).
@immutable
final class CorrelationId {
  /// Preserves the ULID's exact bits.
  const CorrelationId.fromUlid(this._ulid);

  /// Parses the OTLP wire representation; malformed input is a format error.
  factory CorrelationId.parse(String hex32) {
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex32)) {
      throw FormatException('Expected 32 hexadecimal trace ID symbols', hex32);
    }
    return CorrelationId.fromUlid(
      Ulid.fromBytes(
        Uint8List.fromList([
          for (var i = 0; i < 32; i += 2)
            int.parse(hex32.substring(i, i + 2), radix: 16),
        ]),
      ),
    );
  }

  final Ulid _ulid;

  /// Returns lowercase hexadecimal, suitable for OTLP trace_id.
  String toOtlpTraceId() =>
      _ulid.toBytes().map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Returns the same immutable identifier in Crockford form.
  Ulid toUlid() => _ulid;

  @override
  bool operator ==(Object other) =>
      other is CorrelationId && _ulid == other._ulid;

  @override
  int get hashCode => _ulid.hashCode;
}
