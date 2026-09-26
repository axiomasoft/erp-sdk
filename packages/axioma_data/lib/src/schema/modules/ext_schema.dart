import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_data/src/temporal/temporal_columns.dart';

/// ext tables owned by data (canon 01 §8); behavior stays with its domain.
final class ExtSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  ExtSchemaModule({
    Iterable<SchemaSeed> seeds = const [],
    Iterable<SchemaMigration> migrations = const [],
  }) : _seeds = List.unmodifiable(seeds),
       _migrations = List.unmodifiable(migrations);
  final List<SchemaSeed> _seeds;
  final List<SchemaMigration> _migrations;
  @override
  List<SchemaMigration> get migrations => _migrations;
  @override
  String get key => 'ext';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'ext_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'ext_field_def',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('org_id', StorageType.text, nullable: true),
        const SchemaColumn('scope_key', StorageType.text),
        const SchemaColumn('entity', StorageType.text),
        const SchemaColumn('owner', StorageType.text),
        const SchemaColumn('field_key', StorageType.text),
        const SchemaColumn('value_type', StorageType.text),
        const SchemaColumn('enum_values', StorageType.text),
        const SchemaColumn('indexed', StorageType.boolean),
        const SchemaColumn('required', StorageType.boolean),
        const SchemaColumn('label_i18n', StorageType.text),
      ],
      temporalKey: ['scope_key', 'entity', 'owner', 'field_key'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
    ),

    SchemaTable(
      name: 'ext_plugin',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('plugin_key', StorageType.text),

        const SchemaColumn('version', StorageType.text),

        const SchemaColumn('min_sdk_version', StorageType.text),

        const SchemaColumn('manifest', StorageType.text),

        const SchemaColumn('status', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [
        SchemaIndex('ext_plugin_plugin_key_idx', ['plugin_key'], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ext_plugin_schema_version',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('plugin_key', StorageType.text),

        const SchemaColumn('schema_version', StorageType.int64),

        const SchemaColumn('applied_at', StorageType.int64),

        const SchemaColumn('migration_hash', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'ext_plugin',
          columns: ['plugin_key'],
          targetColumns: ['plugin_key'],
        ),
      ],
      indexes: [
        SchemaIndex('ext_plugin_schema_version_plugin_key_schema_version_idx', [
          'plugin_key',
          'schema_version',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ext_plugin_org',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('plugin_key', StorageType.text),

        const SchemaColumn('enabled', StorageType.boolean),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'ext_plugin',
          columns: ['plugin_key'],
          targetColumns: ['plugin_key'],
        ),
      ],
      indexes: [
        SchemaIndex('ext_plugin_org_org_id_plugin_key_idx', [
          'org_id',
          'plugin_key',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),
  ]);
}
