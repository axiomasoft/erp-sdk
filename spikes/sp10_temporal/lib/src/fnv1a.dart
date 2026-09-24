/// Blueprint lock identity: deterministic signed int4 on Dart and PostgreSQL.
int fnv1a32(String value) {
  var hash = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toSigned(32);
}
