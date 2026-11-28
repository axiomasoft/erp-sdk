import 'package:axioma_data/src/schema/schema_module.dart';

/// ref tables owned by data (canon 01 §8); behavior stays with its domain.
final class RefSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  RefSchemaModule({Iterable<SchemaSeed> seeds = const []})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;
  @override
  String get key => 'ref';
  @override
  List<String> get dependencies => [];
  @override
  Set<String> get prefixes => {'ref_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'ref_jurisdiction',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('parent_id', StorageType.text, nullable: true),

        const SchemaColumn('kind', StorageType.text),

        const SchemaColumn('code', StorageType.text),

        const SchemaColumn('path', StorageType.text),

        const SchemaColumn('name_i18n', StorageType.text),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['parent_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_currency',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('code', StorageType.text),

        const SchemaColumn('numeric_code', StorageType.text),

        const SchemaColumn('minor_exponent', StorageType.int64),

        const SchemaColumn('rounding_mode_amount', StorageType.text),

        const SchemaColumn('rounding_mode_price', StorageType.text),

        const SchemaColumn('override_source', StorageType.text, nullable: true),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [
        SchemaIndex('ref_currency_code_idx', ['code'], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_legal_source',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('kind', StorageType.text),

        const SchemaColumn('number', StorageType.text),

        const SchemaColumn('title_i18n', StorageType.text),

        const SchemaColumn('published_at', StorageType.int64),

        const SchemaColumn('effective_at', StorageType.int64, nullable: true),

        const SchemaColumn('eo_number', StorageType.text, nullable: true),

        const SchemaColumn('url', StorageType.text, nullable: true),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_exchange_rate',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('currency_from', StorageType.text),

        const SchemaColumn('currency_to', StorageType.text),

        const SchemaColumn('rate_type', StorageType.text),

        const SchemaColumn('rate_date', StorageType.int64),

        const SchemaColumn('source', StorageType.text),

        const SchemaColumn('rate_nano', StorageType.int64),

        const SchemaColumn('method', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'ref_currency',
          columns: ['currency_from'],
          targetColumns: ['code'],
        ),

        SchemaReference(
          table: 'ref_currency',
          columns: ['currency_to'],
          targetColumns: ['code'],
        ),
      ],
      indexes: [
        SchemaIndex(
          'ref_exchange_rate_key_idx',
          ['currency_from', 'currency_to', 'rate_type', 'rate_date', 'source'],
          unique: true,
        ),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_party_status_kind',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('status_key', StorageType.text),

        const SchemaColumn('name_i18n', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [
        SchemaIndex('ref_party_status_kind_status_key_idx', [
          'status_key',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_article',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('name', StorageType.text),

        const SchemaColumn('name_sort_key', StorageType.text),

        const SchemaColumn('is_active', StorageType.boolean),

        const SchemaColumn('parent_path', StorageType.text, nullable: true),

        const SchemaColumn(
          'is_sensitive',
          StorageType.boolean,
          defaultValue: false,
        ),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('ref_article_org_id_name_sort_key_id_idx', [
          'org_id',
          'name_sort_key',
          'id',
        ]),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_direction',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('name', StorageType.text),

        const SchemaColumn('name_sort_key', StorageType.text),

        const SchemaColumn('is_active', StorageType.boolean),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('ref_direction_org_id_name_sort_key_id_idx', [
          'org_id',
          'name_sort_key',
          'id',
        ]),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'ref_industry_scheme',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('scheme_key', StorageType.text),

        const SchemaColumn('name_i18n', StorageType.text),
      ],
      references: [],
      indexes: [
        SchemaIndex('ref_industry_scheme_key_idx', [
          'scheme_key',
        ], unique: true),
      ],
    ),

    SchemaTable(
      name: 'ref_rate_source',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('source_key', StorageType.text),

        const SchemaColumn('name_i18n', StorageType.text),
      ],
      references: [],
      indexes: [
        SchemaIndex('ref_rate_source_key_idx', ['source_key'], unique: true),
      ],
    ),

    SchemaTable(
      name: 'ref_activity_set',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('set_key', StorageType.text),

        const SchemaColumn('jurisdiction_id', StorageType.text),

        const SchemaColumn('legal_source_id', StorageType.text, nullable: true),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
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
      name: 'ref_activity_set_item',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('set_id', StorageType.text),

        const SchemaColumn('scheme_id', StorageType.text),

        const SchemaColumn('code_prefix', StorageType.text),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      references: [
        SchemaReference(
          table: 'ref_activity_set',
          columns: ['set_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'ref_industry_scheme',
          columns: ['scheme_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),

    SchemaTable(
      name: 'ref_index_coefficient',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('param_key', StorageType.text),

        const SchemaColumn('year', StorageType.int64),

        const SchemaColumn('value_nano', StorageType.int64),

        const SchemaColumn('jurisdiction_id', StorageType.text),

        const SchemaColumn('legal_source_id', StorageType.text, nullable: true),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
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
      name: 'ref_production_calendar',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('jurisdiction_id', StorageType.text),

        const SchemaColumn('cal_date', StorageType.int64),

        const SchemaColumn('day_kind', StorageType.text),

        const SchemaColumn('year', StorageType.int64),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['jurisdiction_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('ref_production_calendar_key_idx', [
          'jurisdiction_id',
          'cal_date',
        ], unique: true),
      ],
    ),

    SchemaTable(
      name: 'ref_working_week',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('jurisdiction_id', StorageType.text),

        const SchemaColumn('weekday_mask', StorageType.int64),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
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
