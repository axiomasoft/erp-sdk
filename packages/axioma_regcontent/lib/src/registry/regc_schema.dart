import 'package:axioma_data/axioma_data.dart';

/// Registry/operational schema only; no production importer or trust root
/// write.
final class RegcSchemaModule extends SchemaModule {
  /// Optional forward deployment position and host bootstrap package
  /// references.
  RegcSchemaModule({this.installAt, Iterable<SchemaSeed> seeds = const []})
    : _seeds = List.unmodifiable(seeds);

  /// Host-assigned schema lane position.
  final int? installAt;
  final List<SchemaSeed> _seeds;
  @override
  String get key => 'regc';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'regc_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  List<SchemaMigration> get migrations => installAt == null
      ? []
      : [
          SchemaMigration(
            schemaVersion: installAt!,
            moduleVersion: 1,
            changes: tables.map(CreateTable.new),
          ),
        ];
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    _table('regc_package', {
      'version': 't',
      'channel': 't',
      'scope': 't',
      'content_schema_version': 'i',
      'signature_meta': 't',
      'manifest_hash': 't',
    }),
    _table(
      'regc_apply_log',
      {
        'package_id': 't',
        'applied_at': 'i',
        'sdk_version': 't',
        'items_applied': 'i',
        'golden_passed': 'b',
        'status': 't',
        'error': 't?',
        'supersedes_log_id': 't?',
      },
      refs: [
        _ref('regc_package', 'package_id'),
        _ref('regc_apply_log', 'supersedes_log_id'),
      ],
    ),
    _table(
      'regc_tuf_state',
      {
        'jurisdiction': 't',
        'channel': 't',
        'root_version': 'i',
        'targets_version': 'i',
        'snapshot_version': 'i',
        'timestamp_version': 'i',
        'trusted_metadata': 't',
        'expires_at': 'i',
      },
      indexes: [
        SchemaIndex('regc_tuf_identity', [
          'jurisdiction',
          'channel',
        ], unique: true),
      ],
    ),
    _table(
      'regc_subscription',
      {
        'org_id': 't',
        'jurisdiction': 't',
        'channel': 't',
        'entitlement_until': 'i?',
        'last_package_id': 't?',
      },
      tenant: true,
      refs: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        _ref('regc_package', 'last_package_id'),
      ],
      indexes: [
        SchemaIndex('regc_subscription_identity', [
          'org_id',
          'jurisdiction',
          'channel',
        ], unique: true),
      ],
    ),
  ]);
}

SchemaReference _ref(String table, String column) =>
    SchemaReference(table: table, columns: [column], targetColumns: ['id']);
SchemaTable _table(
  String name,
  Map<String, String> fields, {
  bool tenant = false,
  List<SchemaReference> refs = const [],
  List<SchemaIndex> indexes = const [],
}) => SchemaTable(
  name: name,
  tenant: tenant,
  columns: [
    const SchemaColumn('id', StorageType.text),
    const SchemaColumn('created_at', StorageType.int64),
    for (final e in fields.entries)
      SchemaColumn(e.key, switch (e.value[0]) {
        'i' => StorageType.int64,
        'b' => StorageType.boolean,
        _ => StorageType.text,
      }, nullable: e.value.endsWith('?')),
  ],
  references: refs,
  indexes: indexes,
);
