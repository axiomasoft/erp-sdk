import 'dart:convert';
import 'dart:typed_data';

/// Internal trace canonicalization: integer numbers and UTF-8 byte key order.
///
/// This intentionally differs from JCS's UTF-16 key order.
abstract final class CanonicalJson {
  /// Produces compact JSON, rejecting unsupported values before hashing.
  static String canonicalize(Object? value) {
    // Integer zero has one representation; textual negative zero is not input.
    if (value is int) return value.toString();
    if (value == null) return 'null';
    if (value is bool) return value ? 'true' : 'false';
    if (value is String) {
      _validateString(value);
      return jsonEncode(value);
    }
    // Byte arrays are not JSON lists in the canonical input contract.
    if (value is TypedData) {
      throw CanonicalJsonError(
        'Serialize typed data before canonicalization',
        value,
      );
    }
    if (value is List<Object?>) {
      return '[${value.map(canonicalize).join(',')}]';
    }
    if (value is Map<Object?, Object?>) {
      final keys = <String>[];
      final encoded = <String, List<int>>{};
      for (final key in value.keys) {
        if (key is! String) {
          throw CanonicalJsonError('Object keys must be strings', key);
        }
        _validateString(key);
        keys.add(key);
        encoded[key] = utf8.encode(key);
      }
      keys.sort((a, b) => _compareBytes(encoded[a]!, encoded[b]!));
      final entries = keys.map(
        (k) => '${jsonEncode(k)}:${canonicalize(value[k])}',
      );
      return '{${entries.join(',')}}';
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

/// Programming error: an input cannot have a unique canonical JSON encoding.
final class CanonicalJsonError extends Error {
  /// Reports the invalid value and reason.
  CanonicalJsonError(this.message, this.offending);

  /// Reason canonicalization failed.
  final String message;

  /// Original invalid value.
  final Object? offending;
}
