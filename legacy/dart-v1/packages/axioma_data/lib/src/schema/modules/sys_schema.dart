import 'package:axioma_data/src/schema/schema_module.dart';

/// sys tables owned by data (canon 01 §8); behavior stays with its domain.
final class SysSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  SysSchemaModule({
    Iterable<SchemaSeed> seeds = const [],
    Iterable<SchemaMigration> migrations = const [],
  }) : _seeds = List.unmodifiable(seeds),
       _migrations = List.unmodifiable(migrations);
  final List<SchemaSeed> _seeds;
  final List<SchemaMigration> _migrations;
  @override
  List<SchemaMigration> get migrations => _migrations;
  @override
  String get key => 'sys';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'sys_', 'lic_', 'org_setting'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    ...settingTables,
    projectionStateTable,
    SchemaTable(
      name: 'sys_audit_record',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('actor_kind', StorageType.text),

        const SchemaColumn('actor_id', StorageType.text),

        const SchemaColumn(
          'initiator_user_id',
          StorageType.text,
          nullable: true,
        ),

        const SchemaColumn('action', StorageType.text),

        const SchemaColumn('object_type', StorageType.text),

        const SchemaColumn('object_id', StorageType.text),

        const SchemaColumn('old_json', StorageType.text, nullable: true),

        const SchemaColumn('new_json', StorageType.text, nullable: true),

        const SchemaColumn('reason', StorageType.text, nullable: true),

        const SchemaColumn('correlation_id', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'core_user',
          columns: ['initiator_user_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('sys_audit_record_org_id_created_at_id_idx', [
          'org_id',
          'created_at',
          'id',
        ]),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'lic_state',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('lease', StorageType.text, nullable: true),

        const SchemaColumn('verification_state', StorageType.text),

        const SchemaColumn('updated_at', StorageType.int64),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [],
      exclusiveReferences: [],
    ),
  ]);
}

/// Settings metadata makes incompatible declarations fail closed on
/// reads/writes.
List<SchemaTable> get settingTables => [
  for (final tenant in [false, true])
    SchemaTable(
      name: tenant ? 'org_setting' : 'sys_setting',
      tenant: tenant,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        if (tenant) const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('key', StorageType.text),
        const SchemaColumn('value', StorageType.text),
        const SchemaColumn('value_type', StorageType.text),
        const SchemaColumn('declaration_version', StorageType.int64),
        const SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [
        if (tenant)
          SchemaReference(
            table: 'core_organization',
            columns: ['org_id'],
            targetColumns: ['id'],
          ),
      ],
      indexes: [
        SchemaIndex(tenant ? 'org_setting_key_idx' : 'sys_setting_key_idx', [
          if (tenant) 'org_id',
          'key',
        ], unique: true),
      ],
    ),
];

/// Disposable cache: payload, validity and watermark commit in one row.
SchemaTable get projectionStateTable => SchemaTable(
  name: 'sys_projection_state',
  tenant: true,
  columns: [
    const SchemaColumn('id', StorageType.text),
    const SchemaColumn('created_at', StorageType.int64),
    const SchemaColumn('org_id', StorageType.text),
    const SchemaColumn('projection_key', StorageType.text),
    const SchemaColumn('version', StorageType.int64),
    const SchemaColumn('state', StorageType.text),
    const SchemaColumn('watermark', StorageType.int64),
    const SchemaColumn('valid', StorageType.boolean),
    const SchemaColumn('updated_at', StorageType.int64),
  ],
  references: [
    SchemaReference(
      table: 'core_organization',
      columns: ['org_id'],
      targetColumns: ['id'],
    ),
  ],
  indexes: [
    SchemaIndex('sys_projection_state_key_idx', [
      'org_id',
      'projection_key',
    ], unique: true),
  ],
);
