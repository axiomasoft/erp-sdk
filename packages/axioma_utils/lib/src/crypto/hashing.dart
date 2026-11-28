import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Lowercase SHA-256 digest of the supplied bytes.
String sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

/// Raw 32-byte SHA-256 digest.
Uint8List sha256Bytes(Uint8List bytes) =>
    Uint8List.fromList(sha256.convert(bytes).bytes);

/// Compares all positions of equal-length inputs without an early mismatch
/// exit.
///
/// Length is public; managed Dart execution cannot promise CPU-level timing.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}
