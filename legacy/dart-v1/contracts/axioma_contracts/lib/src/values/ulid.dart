import 'dart:typed_data';

import 'package:meta/meta.dart';

const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/// Immutable 128-bit identifier in strict uppercase Crockford Base32.
@immutable
final class Ulid implements Comparable<Ulid> {
  const Ulid._(this._canonical);

  /// Parses 26 symbols; lowercase is accepted, confusable aliases are rejected.
  factory Ulid.parse(String text) {
    final canonical = text.toUpperCase();
    if (text.codeUnits.any((unit) => unit > 0x7f) ||
        canonical.length != 26 ||
        !_alphabet.contains(canonical[0]) ||
        _alphabet.indexOf(canonical[0]) > 7 ||
        canonical.split('').any((c) => !_alphabet.contains(c))) {
      throw FormatException('Invalid 128-bit Crockford ULID', text);
    }
    return Ulid._(canonical);
  }

  /// Copies exactly 16 bytes into their canonical textual representation.
  factory Ulid.fromBytes(Uint8List bytes16) {
    if (bytes16.length != 16) {
      throw ArgumentError.value(bytes16.length, 'bytes16.length', 'Must be 16');
    }
    var v = bytes16.fold<BigInt>(
      BigInt.zero,
      (acc, b) => (acc << 8) | BigInt.from(b),
    );
    final out = List<String>.filled(26, '0');
    for (var i = 25; i >= 0; i--) {
      out[i] = _alphabet[(v & BigInt.from(31)).toInt()];
      v >>= 5;
    }
    return Ulid._(out.join());
  }

  final String _canonical;

  /// Returns fresh bytes, preserving value immutability.
  Uint8List toBytes() {
    var v = BigInt.zero;
    for (final c in _canonical.split('')) {
      v = (v << 5) | BigInt.from(_alphabet.indexOf(c));
    }
    final bytes = Uint8List(16);
    for (var i = 15; i >= 0; i--) {
      bytes[i] = (v & BigInt.from(255)).toInt();
      v >>= 8;
    }
    return bytes;
  }

  /// UTC instant represented by the most significant 48 bits.
  DateTime get timestamp {
    final bytes = toBytes();
    var ms = 0;
    for (var i = 0; i < 6; i++) {
      ms = (ms << 8) | bytes[i];
    }
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  @override
  int compareTo(Ulid other) => _canonical.compareTo(other._canonical);

  @override
  bool operator ==(Object other) =>
      other is Ulid && _canonical == other._canonical;

  @override
  int get hashCode => _canonical.hashCode;

  @override
  String toString() => _canonical;
}
