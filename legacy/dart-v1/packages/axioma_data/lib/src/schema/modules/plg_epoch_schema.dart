import 'package:axioma_data/src/schema/schema_module.dart';

/// Durable tenant `plg_module_epoch` fence & kill-switch schema module.
final class PlgEpochSchemaModule extends SchemaModule {
  /// Creates the plugin epoch fence schema module.
  const PlgEpochSchemaModule();

  @override
  String get key => 'plg_epoch';

  @override
  Set<String> get prefixes => const {'plg_module_epoch'};

  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'plg_module_epoch',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('module_id', StorageType.text),
        SchemaColumn('epoch', StorageType.int64, defaultValue: 0),
        SchemaColumn('kill_switched', StorageType.boolean, defaultValue: false),
        SchemaColumn('reason', StorageType.text, nullable: true),
        SchemaColumn('updated_at', StorageType.int64),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex(
          'plg_module_epoch_org_mod_uidx',
          const ['org_id', 'module_id'],
          unique: true,
        ),
      ],
    ),
  ];
}
