import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_utils/src/json/canonical_json.dart';

/// Strict RFC 8785 (JCS) canonical JSON encoder for external/crypto seams.
///
/// Sorts object keys by UTF-16 code units (`String.compareTo`), rejects
/// unpaired UTF-16 surrogates via [JcsLoneSurrogateException], enforces the
/// RFC 7493 I-JSON safe integer range via [JcsUnsafeIntegerException], and
/// normalizes `-0.0` to `"0"`.
abstract final class Rfc8785Jcs {
  /// Minimum IEEE-754 exact integer allowed by RFC 7493 I-JSON (`-(2^53 - 1)`).
  static const int minSafeInteger = -9007199254740991;

  /// Maximum IEEE-754 exact integer allowed by RFC 7493 I-JSON (`2^53 - 1`).
  static const int maxSafeInteger = 9007199254740991;

  /// Encodes [value] into an RFC 8785 canonical JSON string.
  static String encode(Object? value) {
    final buffer = StringBuffer();
    _write(buffer, value);
    return buffer.toString();
  }

  /// Encodes [value] into RFC 8785 canonical UTF-8 bytes.
  static Uint8List encodeUtf8(Object? value) =>
      Uint8List.fromList(utf8.encode(encode(value)));

  static void _write(StringBuffer buffer, Object? value) {
    if (value == null) {
      buffer.write('null');
      return;
    }
    if (value is bool) {
      buffer.write(value ? 'true' : 'false');
      return;
    }
    if (value is int) {
      if (value < minSafeInteger || value > maxSafeInteger) {
        throw JcsUnsafeIntegerException(
          'Integer outside safe I-JSON range [-(2^53 - 1), 2^53 - 1]',
          value,
        );
      }
      buffer.write(value == 0 ? '0' : value.toString());
      return;
    }
    if (value is num) {
      if (value.isNaN || value.isInfinite) {
        throw CanonicalJsonError(
          'Non-finite numbers cannot be represented in JSON',
          value,
        );
      }
      if (value == 0) {
        buffer.write('0');
        return;
      }
      var formatted = value.toString();
      if (formatted.endsWith('.0')) {
        formatted = formatted.substring(0, formatted.length - 2);
      }
      buffer.write(formatted);
      return;
    }
    if (value is String) {
      _writeString(buffer, value);
      return;
    }
    if (value is TypedData) {
      throw CanonicalJsonError(
        'Serialize typed data before canonicalization',
        value,
      );
    }
    if (value is List<Object?>) {
      buffer.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i != 0) buffer.write(',');
        _write(buffer, value[i]);
      }
      buffer.write(']');
      return;
    }
    if (value is Map<Object?, Object?>) {
      final keys = <String>[];
      for (final key in value.keys) {
        if (key is! String) {
          throw CanonicalJsonError('Object keys must be strings', key);
        }
        _validateNoLoneSurrogates(key);
        keys.add(key);
      }
      keys.sort((a, b) => a.compareTo(b));
      buffer.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i != 0) buffer.write(',');
        final key = keys[i];
        _writeString(buffer, key);
        buffer.write(':');
        _write(buffer, value[key]);
      }
      buffer.write('}');
      return;
    }
    throw CanonicalJsonError(
      'Serialize to JSON primitives before canonicalization',
      value,
    );
  }

  static void _validateNoLoneSurrogates(String value) {
    final units = value.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (i + 1 >= units.length ||
            units[i + 1] < 0xdc00 ||
            units[i + 1] > 0xdfff) {
          throw JcsLoneSurrogateException('Unpaired high surrogate', value);
        }
        i++;
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        throw JcsLoneSurrogateException('Unpaired low surrogate', value);
      }
    }
  }

  static void _writeString(StringBuffer buffer, String value) {
    _validateNoLoneSurrogates(value);
    buffer.write('"');
    final units = value.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      switch (unit) {
        case 0x08:
          buffer.write(r'\b');
        case 0x09:
          buffer.write(r'\t');
        case 0x0a:
          buffer.write(r'\n');
        case 0x0c:
          buffer.write(r'\f');
        case 0x0d:
          buffer.write(r'\r');
        case 0x22:
          buffer.write(r'\"');
        case 0x5c:
          buffer.write(r'\\');
        default:
          if (unit < 0x20) {
            buffer
              ..write(r'\u00')
              ..write(unit.toRadixString(16).padLeft(2, '0'));
          } else {
            buffer.writeCharCode(unit);
          }
      }
    }
    buffer.write('"');
  }
}
