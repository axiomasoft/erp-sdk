import 'package:axioma_data/src/ext/index_generator.dart';

/// Storage primitives with the same representation on SQLite and PostgreSQL.
enum StorageType {
  /// UTF-8 text, including JSON and i18n payloads.
  text,

  /// Signed 64-bit integers for money, fixed-point values and UTC epoch dates.
  int64,

  /// Logical booleans mapped by Drift on each engine.
  boolean,

  /// Binary payloads.
  blob,
}

/// Typed column declaration; domain packages never import Drift.
final class SchemaColumn {
  /// Declares a column with a portable primitive and optional constant default.
  const SchemaColumn(
    this.name,
    this.type, {
    this.nullable = false,
    this.defaultValue,
    this.isUlid = false,
  });

  /// SQL identifier, or the user-facing display name on a record.
  final String name;

  /// Portable on-disk representation.
  final StorageType type;

  /// Whether SQL NULL is permitted.
  final bool nullable;

  /// Typed constant used for newly inserted rows.
  final Object? defaultValue;

  /// Whether DDL CHECK constraints enforce 26-char Crockford ULID format.
  final bool isUlid;
}

/// Composite reference; tenant references must include org_id on both sides.
final class SchemaReference {
  /// Declares an ordered composite foreign key.
  SchemaReference({
    required this.table,
    required Iterable<String> columns,
    required Iterable<String> targetColumns,
    this.deferrableInitiallyDeferred = false,
  }) : columns = List.unmodifiable(columns),
       targetColumns = List.unmodifiable(targetColumns);

  /// Target table identifier or declaration.
  final String table;

  /// Ordered columns participating in this declaration.
  final List<String> columns;

  /// Ordered referenced key columns.
  final List<String> targetColumns;

  /// Whether this foreign key uses `DEFERRABLE INITIALLY DEFERRED`.
  final bool deferrableInitiallyDeferred;
}

/// Declarative index; all identifiers are validated before SQL lowering.
final class SchemaIndex {
  /// Declares an index with immutable column ordering and optional
  /// `WHERE "<whereIsNull>" IS NULL` or validated [whereClause] predicate.
  SchemaIndex(
    this.name,
    Iterable<String> columns, {
    this.unique = false,
    this.whereIsNull,
    this.whereClause,
  }) : columns = List.unmodifiable(columns);

  /// SQL identifier, or the user-facing display name on a record.
  final String name;

  /// Ordered columns participating in this declaration.
  final List<String> columns;

  /// Whether the database enforces uniqueness.
  final bool unique;

  /// Optional column constrained by `IS NULL` in a partial index.
  final String? whereIsNull;

  /// Optional bounded partial-index predicate validated by DDL policy.
  final String? whereClause;
}

/// Typed table description lowered to private Drift TableInfo objects.
final class SchemaTable {
  /// Declares a complete table without exposing SQL or Drift types.
  SchemaTable({
    required this.name,
    required Iterable<SchemaColumn> columns,
    Iterable<String> primaryKey = const ['id'],
    this.tenant = false,
    this.financePolicy,
    Iterable<String> temporalKey = const [],
    Iterable<SchemaReference> references = const [],
    Iterable<SchemaIndex> indexes = const [],
    Iterable<String> exclusiveReferences = const [],
    Iterable<ExtIndex> extIndexes = const [],
  }) : extIndexes = List.unmodifiable(extIndexes),
       temporalKey = List.unmodifiable(temporalKey),
       columns = List.unmodifiable(columns),
       primaryKey = List.unmodifiable(primaryKey),
       references = List.unmodifiable(references),
       indexes = List.unmodifiable(indexes),
       exclusiveReferences = List.unmodifiable(exclusiveReferences);

  /// SQL identifier, or the user-facing display name on a record.
  final String name;

  /// Ordered columns participating in this declaration.
  final List<SchemaColumn> columns;

  /// Ordered primary-key column identifiers.
  final List<String> primaryKey;

  /// Fixed financial enforcement policy, lowered exclusively by data.
  final FinanceTablePolicy? financePolicy;

  /// Whether rows require org_id and database tenant protection.
  final bool tenant;

  /// Non-null text/integer business key. Empty means non-temporal.
  /// Tenant temporal keys must begin with org_id.
  final List<String> temporalKey;

  /// Foreign keys validated for organization alignment before DDL.
  final List<SchemaReference> references;

  /// Indexes created together with this table.
  final List<SchemaIndex> indexes;

  /// Deployment-time typed JSON indexes.
  final List<ExtIndex> extIndexes;

  /// Exactly one of these nullable references must be non-null.
  final List<String> exclusiveReferences;
}

/// Forward-only migration operation without a raw SQL escape hatch.
sealed class SchemaChange {
  /// Base constructor for declarative migration operations.
  const SchemaChange();
}

/// Forward-only creation of a typed table.
final class CreateTable extends SchemaChange {
  /// Creates a new table in the owning namespace.
  const CreateTable(this.table);

  /// Target table identifier or declaration.
  final SchemaTable table;
}

/// Forward-only addition of a typed column.
final class AddColumn extends SchemaChange {
  /// Appends one typed column to an existing table.
  const AddColumn(this.table, this.column);

  /// Target table identifier or declaration.
  final String table;

  /// Typed column to append to the existing table.
  final SchemaColumn column;
}

/// Forward-only creation of a typed index.
final class CreateIndex extends SchemaChange {
  /// Creates an index without rebuilding the table.
  const CreateIndex(this.table, this.index);

  /// Target table identifier or declaration.
  final String table;

  /// Index to create on the target table.
  final SchemaIndex index;
}

/// One module revision placed on the product's single schemaVersion lane.
final class SchemaMigration {
  /// Places a module revision on the host schema version lane.
  SchemaMigration({
    required this.schemaVersion,
    required this.moduleVersion,
    required Iterable<SchemaChange> changes,
  }) : changes = List.unmodifiable(changes);

  /// Position on the single host schema version lane.
  final int schemaVersion;

  /// Monotonically increasing revision within the owning module.
  final int moduleVersion;

  /// Immutable ordered forward-only operations.
  final List<SchemaChange> changes;
}

/// Typed seed row; values are bound through Drift, never interpolated.
final class SchemaSeed {
  /// Declares a parameter-bound bootstrap row.
  SchemaSeed(this.table, Map<String, Object?> values)
    : values = Map.unmodifiable(values);

  /// Target table identifier or declaration.
  final String table;

  /// Typed seed values bound as parameters.
  final Map<String, Object?> values;
}

/// Evolvable module schema boundary. All Drift and SQL mechanics live in data.
abstract base class SchemaModule {
  /// Base constructor for a host-owned composable schema.
  const SchemaModule();

  /// Stable module identifier used for dependency ordering.
  String get key;

  /// Modules that must precede this module.
  List<String> get dependencies => const [];

  /// Table namespaces owned by this module.
  Set<String> get prefixes;

  /// Complete current table declarations for fresh databases.
  List<SchemaTable> get tables;

  /// Ordered revisions used when upgrading existing databases.
  List<SchemaMigration> get migrations => const [];

  /// Bootstrap content inserted only when creating a fresh database.
  List<SchemaSeed> get seeds => const [];
}

/// Installs a JSON index during a host-owned forward migration.
final class CreateExtIndex extends SchemaChange {
  /// The host must also include the index in the complete table declaration.
  const CreateExtIndex(this.index);

  /// Portable index descriptor.
  final ExtIndex index;
}

/// Replaces the pre-registry empty P5.2 scaffold with versioned declarations.
/// Populated legacy scaffolds require an explicit host data migration.
final class UpgradeExtRegistry extends SchemaChange {
  /// Never invents temporal validity for legacy declarations.
  const UpgradeExtRegistry();
}

/// Replaces only empty legacy tax reference scaffolds during host deployment.
/// Populated legacy references require an explicit historical data mapping.
final class UpgradeTaxReferences extends SchemaChange {
  /// Keeps the set of affected tables fixed and auditable.
  const UpgradeTaxReferences();

  /// Reference tables transferred to the tax module's declarations.
  static const tables = {
    'ref_jurisdiction',
    'ref_activity_set',
    'ref_activity_set_item',
    'ref_index_coefficient',
    'ref_legal_source',
    'ref_production_calendar',
    'ref_working_week',
  };
}

/// Closed set of financial table roles, without arbitrary SQL policies.
enum FinanceTablePolicy {
  /// Immutable journal entry with deferred functional balance enforcement.
  entry,

  /// Immutable positive multi-currency legs.
  line,

  /// Immutable classified commit-prefix groups.
  group,

  /// Immutable close and reopen events.
  period,
}
