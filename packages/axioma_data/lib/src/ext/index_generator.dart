import 'package:axioma_data/src/schema/ddl_policy.dart';
import 'package:axioma_data/src/schema/schema_module.dart';

/// Portable JSON scalar types. Money uses integer minor units; dates use ISO
/// text.
enum ExtValueType {
  /// UTF-8 text.
  text,

  /// Signed int64.
  int,

  /// Signed int64 minor units.
  money,

  /// ISO calendar date.
  date,

  /// Logical boolean.
  bool,

  /// ULID reference.
  ref,

  /// One of the declared string values.
  enumeration,
}

/// Deployment-time ext index declaration; never a runtime DDL request.
final class ExtIndex {
  /// Validates each path component before SQL lowering.
  ExtIndex({
    required this.entity,
    required this.owner,
    required this.fieldKey,
    required this.type,
  }) {
    [
      entity,
      owner,
      fieldKey,
      columnName,
      indexName,
    ].forEach(const DdlPolicy().identifier);
    if (owner != 'user' && !owner.startsWith('plg_')) {
      throw ArgumentError('Invalid extension owner');
    }
  }

  /// Table containing the ext JSON object.
  final String entity;

  /// Plugin namespace or user namespace.
  final String owner;

  /// Key inside the namespace.
  final String fieldKey;

  /// Type used for both the index expression and matching queries.
  final ExtValueType type;

  /// Reserved generated column on each engine (D49 / ADR-100).
  String get columnName => 'ext_${owner}_$fieldKey';

  /// Stable index identifier on both engines.
  String get indexName => '${entity}_${columnName}_idx';
}

/// Composes indexed JSON fields into the host's complete deployment schema.
final class ExtIndexGenerator {
  /// Stateless generator; actual SQL lowering belongs to db/dialect.
  const ExtIndexGenerator();

  /// Wraps a module without changing its ownership or migration lane.
  SchemaModule apply(SchemaModule module, Iterable<ExtIndex> indexes) =>
      _IndexedModule(module, List.unmodifiable(indexes));
}

final class _IndexedModule extends SchemaModule {
  _IndexedModule(this.source, this.indexes);
  final SchemaModule source;
  final List<ExtIndex> indexes;
  @override
  String get key => source.key;
  @override
  List<String> get dependencies => source.dependencies;
  @override
  Set<String> get prefixes => source.prefixes;
  @override
  List<SchemaSeed> get seeds => source.seeds;
  @override
  List<SchemaMigration> get migrations => source.migrations;
  @override
  List<SchemaTable> get tables {
    final names = source.tables.map((t) => t.name).toSet();
    if (indexes.any((i) => !names.contains(i.entity))) {
      throw ArgumentError('Index belongs to another schema module');
    }
    return [
      for (final t in source.tables)
        SchemaTable(
          name: t.name,
          columns: t.columns,
          primaryKey: t.primaryKey,
          tenant: t.tenant,
          temporalKey: t.temporalKey,
          references: t.references,
          indexes: t.indexes,
          exclusiveReferences: t.exclusiveReferences,
          extIndexes: [
            ...t.extIndexes,
            ...indexes.where((i) => i.entity == t.name),
          ],
        ),
    ];
  }
}
