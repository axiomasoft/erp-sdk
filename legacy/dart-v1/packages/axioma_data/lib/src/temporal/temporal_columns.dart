import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:drift/drift.dart';

/// Marker consumed by axioma_no_temporal_update; the name is a lint contract.
final class Temporal {
  /// Marks a table requiring the temporal repository write path.
  const Temporal();
}

/// Canonical portable columns for domain-owned SchemaTable declarations.
const temporalColumns = <SchemaColumn>[
  SchemaColumn('id', StorageType.text),
  SchemaColumn('valid_from', StorageType.text),
  SchemaColumn('valid_to', StorageType.text, nullable: true),
  SchemaColumn('recorded_at', StorageType.int64),
  SchemaColumn('superseded_by_id', StorageType.text, nullable: true),
  SchemaColumn('superseded_at', StorageType.int64, nullable: true),
];

/// Internal Drift DSL counterpart; consumers use temporalColumns above.
mixin TemporalColumns on Table {
  /// Version identity.
  TextColumn get id => text()();

  /// Inclusive calendar boundary.
  TextColumn get validFrom => text()();

  /// Exclusive calendar boundary.
  TextColumn get validTo => text().nullable()();

  /// UTC epoch microseconds.
  IntColumn get recordedAt => integer()();

  /// Replacing identity.
  TextColumn get supersededById => text().nullable()();

  /// Replacing instant.
  IntColumn get supersededAt => integer().nullable()();
  @override
  Set<Column<Object>> get primaryKey => {id};
}
