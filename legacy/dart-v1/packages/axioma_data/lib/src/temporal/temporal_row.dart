/// Immutable temporal version: ISO calendar dates and UTC microsecond instants.
abstract interface class TemporalRow {
  /// Stored ULID; a fresh identity is assigned by supersede.
  String get id;

  /// Inclusive calendar boundary (YYYY-MM-DD).
  String get validFrom;

  /// Exclusive boundary; null means unbounded.
  String? get validTo;

  /// Logical recording instant in UTC epoch microseconds.
  int get recordedAt;

  /// Identity of the replacing version, or null for active versions.
  String? get supersededById;

  /// Recording instant of the replacing version.
  int? get supersededAt;
}

/// Domain mapping to a declared temporal table, without SQL or Drift types.
/// Encoders provide domain columns only; temporal metadata is repository-owned.
abstract interface class TemporalCodec<T extends TemporalRow> {
  /// Name of a composed table with a declared temporal key.
  String get tableName;

  /// Domain columns, including all business key components and tenant identity.
  Map<String, Object?> encode(T row);

  /// Reconstructs the domain row from the stored columns.
  T decode(Map<String, Object?> values);
}
