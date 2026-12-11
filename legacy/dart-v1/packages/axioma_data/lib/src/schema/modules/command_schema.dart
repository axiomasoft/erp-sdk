import 'package:axioma_data/src/schema/schema_module.dart';

/// Durable completion protocol, explicitly composed and migrated by the host.
final class CommandSchemaModule extends SchemaModule {
  /// Existing installations pass a host schema version at which to create it.
  CommandSchemaModule({int? installAtSchemaVersion})
    : _installAt = installAtSchemaVersion;
  final int? _installAt;
  @override
  String get key => 'command';
  @override
  List<String> get dependencies => ['core', 'sys'];
  @override
  Set<String> get prefixes => {'cmd_'};
  @override
  List<SchemaTable> get tables => [_receipt];
  @override
  List<SchemaMigration> get migrations => [
    if (_installAt case final version?)
      SchemaMigration(
        schemaVersion: version,
        moduleVersion: 1,
        changes: [CreateTable(_receipt)],
      ),
  ];

  static final _receipt = SchemaTable(
    name: 'cmd_receipt',
    tenant: true,
    columns: [
      const SchemaColumn('id', StorageType.text),
      const SchemaColumn('org_id', StorageType.text),
      const SchemaColumn('created_at', StorageType.int64),
      const SchemaColumn('command_key', StorageType.text),
      const SchemaColumn('idempotency_key', StorageType.text),
      const SchemaColumn('fingerprint', StorageType.text),
      const SchemaColumn('receipt_version', StorageType.int64),
      const SchemaColumn('state', StorageType.text),
      const SchemaColumn('result', StorageType.text, nullable: true),
    ],
    references: [
      SchemaReference(
        table: 'core_organization',
        columns: ['org_id'],
        targetColumns: ['id'],
      ),
    ],
    indexes: [
      SchemaIndex('cmd_receipt_identity', [
        'org_id',
        'command_key',
        'idempotency_key',
      ], unique: true),
    ],
  );
}
