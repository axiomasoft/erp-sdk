import 'package:axioma_data/axioma_data.dart';

/// Replacement ref composition: tax owns its references, other tables are
/// reused.
final class RefTaxSchemaModule extends SchemaModule {
  /// Use instead of RefSchemaModule. Seeds may contain only non-temporal rows.
  RefTaxSchemaModule({Iterable<SchemaSeed> seeds = const [], this.upgradeAt})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;

  /// Optional host schema revision upgrading empty prior ref scaffolds.
  final int? upgradeAt;
  @override
  String get key => 'ref';
  @override
  Set<String> get prefixes => {'ref_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  List<SchemaMigration> get migrations => [
    if (upgradeAt != null)
      SchemaMigration(
        schemaVersion: upgradeAt!,
        moduleVersion: 1,
        changes: [const UpgradeTaxReferences()],
      ),
  ];
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    ...RefSchemaModule().tables.where(
      (t) => !UpgradeTaxReferences.tables.contains(t.name),
    ),
    SchemaTable(
      name: 'ref_jurisdiction',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('parent_id', StorageType.text, nullable: true),
        const SchemaColumn('kind', StorageType.text),
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('path', StorageType.text),
        const SchemaColumn('name_i18n', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: ['path'],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['parent_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'ref_legal_source',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('kind', StorageType.text),
        const SchemaColumn('number', StorageType.text),
        const SchemaColumn('title_i18n', StorageType.text),
        const SchemaColumn('published_at', StorageType.text),
        const SchemaColumn('effective_at', StorageType.text),
        const SchemaColumn('eo_number', StorageType.text),
        const SchemaColumn('url', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'ref_activity_set',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('set_key', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: ['set_key'],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'ref_activity_set_item',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('set_id', StorageType.text),
        const SchemaColumn('scheme', StorageType.text),
        const SchemaColumn('code_prefix', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      references: [
        SchemaReference(
          table: 'ref_activity_set',
          columns: ['set_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'ref_industry_scheme',
          columns: ['scheme'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('ref_activity_set_item_key_idx', [
          'set_id',
          'scheme',
          'code_prefix',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'ref_index_coefficient',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('param_key', StorageType.text),
        const SchemaColumn('year', StorageType.int64),
        const SchemaColumn('value_nano', StorageType.int64, nullable: true),
        const SchemaColumn('value_minor', StorageType.int64, nullable: true),
        const SchemaColumn('legal_source_id', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: ['param_key', 'year'],
      references: [
        SchemaReference(
          table: 'ref_legal_source',
          columns: ['legal_source_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'ref_production_calendar',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('jurisdiction_id', StorageType.text),
        const SchemaColumn('cal_date', StorageType.text),
        const SchemaColumn('day_kind', StorageType.text),
        const SchemaColumn('year', StorageType.int64),
        const SchemaColumn('legal_source_id', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: ['jurisdiction_id', 'cal_date'],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['jurisdiction_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'ref_legal_source',
          columns: ['legal_source_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'ref_working_week',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('jurisdiction_id', StorageType.text),
        const SchemaColumn('weekday_mask', StorageType.int64),
      ],
      primaryKey: ['id'],
      temporalKey: ['jurisdiction_id'],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['jurisdiction_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),
  ]);
}
