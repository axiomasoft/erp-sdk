import 'dart:convert';

/// Stable signed int4 FNV-1a over UTF-8; collisions only serialize more keys.
int fnv1a32(String value) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(value)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash.toSigned(32);
}
