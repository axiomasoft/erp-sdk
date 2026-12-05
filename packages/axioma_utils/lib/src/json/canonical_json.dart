import 'dart:convert';
import 'dart:typed_data';

/// Internal trace canonicalization: integer numbers and UTF-8 byte key order.
///
/// This intentionally differs from RFC 8785 JCS's UTF-16 key order and is
/// preserved verbatim for local historical hashes such as
/// `tax_calculation.facts_hash` and `CanonicalDecisionTrace`.
abstract final class CanonicalJsonUtf8V1 {
  /// Stable identifier for this local historical canonicalization algorithm.
  static const String algorithmId = 'axioma-utf8-v1';

  /// Produces compact JSON, rejecting unsupported values before hashing.
  static String canonicalize(Object? value) {
    final buffer = StringBuffer();
    _write(buffer, value);
    return buffer.toString();
  }

  static void _write(StringBuffer buffer, Object? value) {
    // Integer zero has one representation; textual negative zero is not input.
    if (value is int) {
      buffer.write(value.toString());
      return;
    }
    if (value == null) {
      buffer.write('null');
      return;
    }
    if (value is bool) {
      buffer.write(value ? 'true' : 'false');
      return;
    }
    if (value is String) {
      _validateString(value);
      buffer.write(jsonEncode(value));
      return;
    }
    // Byte arrays are not JSON lists in the canonical input contract.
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
      final keys = <({String key, Uint8List bytes})>[];
      for (final key in value.keys) {
        if (key is! String) {
          throw CanonicalJsonError('Object keys must be strings', key);
        }
        _validateString(key);
        keys.add((key: key, bytes: utf8.encode(key)));
      }
      keys.sort((a, b) => _compareBytes(a.bytes, b.bytes));
      buffer.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i != 0) buffer.write(',');
        final key = keys[i].key;
        buffer
          ..write(jsonEncode(key))
          ..write(':');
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

  /// UTF-8 bytes of the canonical representation.
  static Uint8List canonicalBytes(Object? value) =>
      Uint8List.fromList(utf8.encode(canonicalize(value)));

  static int _compareBytes(List<int> a, List<int> b) {
    final count = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < count; i++) {
      final comparison = a[i].compareTo(b[i]);
      if (comparison != 0) return comparison;
    }
    return a.length.compareTo(b.length);
  }

  static void _validateString(String value) {
    final units = value.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (i + 1 >= units.length ||
            units[i + 1] < 0xdc00 ||
            units[i + 1] > 0xdfff) {
          throw CanonicalJsonError('Unpaired high surrogate', value);
        }
        i++;
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        throw CanonicalJsonError('Unpaired low surrogate', value);
      }
    }
  }
}

/// Legacy delegating alias for [CanonicalJsonUtf8V1].
///
/// Deprecated: Use `Rfc8785Jcs` on external/crypto seams or
/// [CanonicalJsonUtf8V1] for local historical hashes.
abstract final class CanonicalJson {
  /// Delegates to [CanonicalJsonUtf8V1.canonicalize].
  static String canonicalize(Object? value) =>
      CanonicalJsonUtf8V1.canonicalize(value);

  /// Delegates to [CanonicalJsonUtf8V1.canonicalBytes].
  static Uint8List canonicalBytes(Object? value) =>
      CanonicalJsonUtf8V1.canonicalBytes(value);
}

/// Programming error: an input cannot have a unique canonical JSON encoding.
final class CanonicalJsonError extends Error {
  /// Reports the invalid value and reason.
  CanonicalJsonError(this.message, this.offending);

  /// Reason canonicalization failed.
  final String message;

  /// Original invalid value.
  final Object? offending;
}

/// Unpaired UTF-16 surrogate (`0xD800..0xDFFF`) rejected by `Rfc8785Jcs`.
final class JcsLoneSurrogateException extends CanonicalJsonError {
  /// Reports the offending string containing an unpaired surrogate.
  JcsLoneSurrogateException(super.message, super.offending);
}

/// Integer outside the RFC 7493 I-JSON safe range `±(2^53 - 1)`.
final class JcsUnsafeIntegerException extends CanonicalJsonError {
  /// Reports the unsafe integer value.
  JcsUnsafeIntegerException(super.message, super.offending);
}
