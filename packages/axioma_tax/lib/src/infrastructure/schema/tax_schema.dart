import 'package:axioma_data/axioma_data.dart';

/// Tax-owned schemas; the host supplies core/doc/ref and regc_package modules.
final class TaxSchemaModule extends SchemaModule {
  /// Optional host upgrade revision and non-temporal bootstrap content.
  TaxSchemaModule({
    Iterable<SchemaSeed> seeds = const [],
    this.installAt,
    this.rawStateUpgradeAt,
    this.windowedSliceUpgradeAt,
  }) : _seeds = List.unmodifiable(seeds) {
    if (rawStateUpgradeAt != null &&
        (rawStateUpgradeAt! < 1 ||
            (installAt != null && rawStateUpgradeAt! <= installAt!))) {
      throw ArgumentError('Raw state upgrade must follow tax installation');
    }
    if (windowedSliceUpgradeAt != null &&
        (windowedSliceUpgradeAt! < 1 ||
            (installAt != null && windowedSliceUpgradeAt! <= installAt!) ||
            (rawStateUpgradeAt != null &&
                windowedSliceUpgradeAt! <= rawStateUpgradeAt!))) {
      throw ArgumentError(
        'Windowed slice upgrade must follow prior tax migrations',
      );
    }
  }
  final List<SchemaSeed> _seeds;

  /// Revision at which these new tables are installed in an existing database.
  final int? installAt;

  /// Host schema revision adding D54's exact raw carrier to an existing tax
  /// installation. Legacy raw rows must be rebuilt, never converted from int.
  final int? rawStateUpgradeAt;

  /// Host schema revision adding `tax_rate_schedule.window_slice_spec_json` and
  /// `tax_period_lock` to an existing (`BASE_SHA`) tax installation.
  final int? windowedSliceUpgradeAt;

  static const _rawColumn = SchemaColumn(
    'raw_decimal',
    StorageType.text,
    nullable: true,
  );
  static const _windowSliceSpecColumn = SchemaColumn(
    'window_slice_spec_json',
    StorageType.text,
    nullable: true,
  );
  static final _taxPeriodLockTable = SchemaTable(
    name: 'tax_period_lock',
    columns: const [
      SchemaColumn('id', StorageType.text),
      SchemaColumn('created_at', StorageType.int64),
      SchemaColumn('org_id', StorageType.text),
      SchemaColumn('tax_regime', StorageType.text),
      SchemaColumn('period_id', StorageType.text),
      SchemaColumn('lock_status', StorageType.text, defaultValue: 'OPEN'),
      SchemaColumn('base_snapshot_id', StorageType.text, nullable: true),
      SchemaColumn('lock_epoch', StorageType.int64, defaultValue: 1),
      SchemaColumn('updated_by', StorageType.text),
      SchemaColumn('updated_at', StorageType.int64),
    ],
    primaryKey: ['id'],
    temporalKey: [],
    tenant: true,
    references: [
      SchemaReference(
        table: 'core_organization',
        columns: ['org_id'],
        targetColumns: ['id'],
      ),
    ],
    indexes: [
      SchemaIndex('tax_period_lock_uq', [
        'org_id',
        'tax_regime',
        'period_id',
      ], unique: true),
    ],
  );
  @override
  String get key => 'tax';
  @override
  List<String> get dependencies => ['core', 'doc', 'ref'];
  @override
  Set<String> get prefixes => {'tax_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  List<SchemaMigration> get migrations => [
    if (installAt != null)
      SchemaMigration(
        schemaVersion: installAt!,
        moduleVersion: 1,
        changes: tables
            .where(
              (table) =>
                  windowedSliceUpgradeAt == null ||
                  table.name != 'tax_period_lock',
            )
            .map(
              (table) => CreateTable(
                rawStateUpgradeAt != null && table.name == 'tax_payer_state'
                    ? SchemaTable(
                        name: table.name,
                        columns: table.columns.where(
                          (c) => c.name != 'raw_decimal',
                        ),
                        primaryKey: table.primaryKey,
                        tenant: table.tenant,
                        references: table.references,
                        indexes: table.indexes,
                      )
                    : windowedSliceUpgradeAt != null &&
                          table.name == 'tax_rate_schedule'
                    ? SchemaTable(
                        name: table.name,
                        columns: table.columns.where(
                          (c) => c.name != 'window_slice_spec_json',
                        ),
                        primaryKey: table.primaryKey,
                        tenant: table.tenant,
                        references: table.references,
                        indexes: table.indexes,
                      )
                    : table,
              ),
            ),
      ),
    if (rawStateUpgradeAt != null)
      SchemaMigration(
        schemaVersion: rawStateUpgradeAt!,
        moduleVersion: 2,
        changes: [const AddColumn('tax_payer_state', _rawColumn)],
      ),
    if (windowedSliceUpgradeAt != null)
      SchemaMigration(
        schemaVersion: windowedSliceUpgradeAt!,
        moduleVersion: 3,
        changes: [
          const AddColumn('tax_rate_schedule', _windowSliceSpecColumn),
          CreateTable(_taxPeriodLockTable),
        ],
      ),
  ];
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'tax_tax',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('name_i18n', StorageType.text),
        const SchemaColumn('level', StorageType.text),
        const SchemaColumn('administrator', StorageType.text),
        const SchemaColumn('attrs', StorageType.text),
      ],
      primaryKey: ['code'],
      temporalKey: [],
      references: [],
      indexes: [
        SchemaIndex('tax_tax_id_idx', ['id'], unique: true),
      ],
    ),
    SchemaTable(
      name: 'tax_regime',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('name_i18n', StorageType.text),
        const SchemaColumn('payer_kinds', StorageType.text),
        const SchemaColumn(
          'experiment_until',
          StorageType.text,
          nullable: true,
        ),
        const SchemaColumn('freeze_until', StorageType.text, nullable: true),
        const SchemaColumn('compatible_with', StorageType.text),
      ],
      primaryKey: ['code'],
      temporalKey: [],
      references: [],
      indexes: [
        SchemaIndex('tax_regime_id_idx', ['id'], unique: true),
      ],
    ),
    SchemaTable(
      name: 'tax_rate_schedule',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('application', StorageType.text),
        const SchemaColumn('base_ref', StorageType.text),
        _windowSliceSpecColumn,
      ],
      primaryKey: ['id'],
      temporalKey: [],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'tax_bracket',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('schedule_id', StorageType.text),
        const SchemaColumn('seq', StorageType.int64),
        const SchemaColumn('lower_minor', StorageType.int64, nullable: true),
        const SchemaColumn('lower_param_ref', StorageType.text, nullable: true),
        const SchemaColumn('rate_nano', StorageType.int64),
        const SchemaColumn('fixed_minor', StorageType.int64, nullable: true),
        const SchemaColumn('min_minor', StorageType.int64, nullable: true),
        const SchemaColumn('max_minor', StorageType.int64, nullable: true),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      references: [
        SchemaReference(
          table: 'tax_rate_schedule',
          columns: ['schedule_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('tax_bracket_schedule_seq_idx', [
          'schedule_id',
          'seq',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'tax_rule',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('rule_key', StorageType.text),
        const SchemaColumn('tax_code', StorageType.text),
        const SchemaColumn('regime_code', StorageType.text, nullable: true),
        const SchemaColumn('rule_kind', StorageType.text),
        const SchemaColumn('jurisdiction_id', StorageType.text),
        const SchemaColumn('applicability', StorageType.text),
        const SchemaColumn('date_basis', StorageType.text),
        const SchemaColumn('value_nano', StorageType.int64, nullable: true),
        const SchemaColumn('schedule_id', StorageType.text, nullable: true),
        const SchemaColumn('formula', StorageType.text, nullable: true),
        const SchemaColumn('rounding', StorageType.text),
        const SchemaColumn('priority', StorageType.int64),
        const SchemaColumn('legal_source_id', StorageType.text),
        const SchemaColumn('freeze_until', StorageType.text, nullable: true),
        const SchemaColumn(
          'content_package_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      temporalKey: ['rule_key', 'jurisdiction_id'],
      references: [
        SchemaReference(
          table: 'tax_tax',
          columns: ['tax_code'],
          targetColumns: ['code'],
        ),
        SchemaReference(
          table: 'tax_regime',
          columns: ['regime_code'],
          targetColumns: ['code'],
        ),
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['jurisdiction_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'tax_rate_schedule',
          columns: ['schedule_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'ref_legal_source',
          columns: ['legal_source_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'regc_package',
          columns: ['content_package_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('tax_rule_jurisdiction_tax_valid_idx', [
          'jurisdiction_id',
          'tax_code',
          'valid_from',
        ]),
      ],
    ),
    SchemaTable(
      name: 'tax_deadline_rule',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('rule_key', StorageType.text),
        const SchemaColumn('tax_code', StorageType.text),
        const SchemaColumn('kind', StorageType.text),
        const SchemaColumn('formula', StorageType.text),
        const SchemaColumn('shift_policy', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: ['rule_key'],
      references: [
        SchemaReference(
          table: 'tax_tax',
          columns: ['tax_code'],
          targetColumns: ['code'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'tax_obligation',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('tax_code', StorageType.text),
        const SchemaColumn('period_key', StorageType.text),
        const SchemaColumn('due_on', StorageType.text),
        const SchemaColumn('amount_minor', StorageType.int64, nullable: true),
        const SchemaColumn('status', StorageType.text),
        const SchemaColumn(
          'deadline_rule_version_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      tenant: true,
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'tax_tax',
          columns: ['tax_code'],
          targetColumns: ['code'],
        ),
        SchemaReference(
          table: 'tax_deadline_rule',
          columns: ['deadline_rule_version_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'tax_payer_state',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('party_id', StorageType.text, nullable: true),
        const SchemaColumn('metric_key', StorageType.text),
        const SchemaColumn('period_year', StorageType.int64),
        const SchemaColumn('as_of', StorageType.text),
        const SchemaColumn('value_minor', StorageType.int64, nullable: true),
        const SchemaColumn('value_nano', StorageType.int64, nullable: true),
        _rawColumn,
        const SchemaColumn('source_watermark', StorageType.int64),
        const SchemaColumn('rebuilt_at', StorageType.int64),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      tenant: true,
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'party_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'tax_calculation',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('calculated_at', StorageType.int64),
        const SchemaColumn('engine_version', StorageType.text),
        const SchemaColumn('ruleset_knowledge_at', StorageType.int64),
        const SchemaColumn('facts_hash', StorageType.text),
        const SchemaColumn('facts_snapshot', StorageType.text),
        const SchemaColumn('document_id', StorageType.text, nullable: true),
        const SchemaColumn('total_tax_minor', StorageType.int64),
        const SchemaColumn('status', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      tenant: true,
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'doc_document',
          columns: ['org_id', 'document_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [],
    ),
    SchemaTable(
      name: 'tax_calc_step',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('calculation_id', StorageType.text),
        const SchemaColumn('seq', StorageType.int64),
        const SchemaColumn('tax_code', StorageType.text),
        const SchemaColumn('rule_version_id', StorageType.text),
        const SchemaColumn('step_kind', StorageType.text),
        const SchemaColumn('base_minor', StorageType.int64),
        const SchemaColumn('rate_nano', StorageType.int64, nullable: true),
        const SchemaColumn('result_minor', StorageType.int64),
        const SchemaColumn('bracket_id', StorageType.text, nullable: true),
        const SchemaColumn('note', StorageType.text, nullable: true),
        const SchemaColumn('legal_source_id', StorageType.text),
      ],
      primaryKey: ['id'],
      temporalKey: [],
      tenant: true,
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'tax_calculation',
          columns: ['org_id', 'calculation_id'],
          targetColumns: ['org_id', 'id'],
        ),
        SchemaReference(
          table: 'tax_tax',
          columns: ['tax_code'],
          targetColumns: ['code'],
        ),
        SchemaReference(
          table: 'tax_rule',
          columns: ['rule_version_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'tax_bracket',
          columns: ['bracket_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'ref_legal_source',
          columns: ['legal_source_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('tax_calc_step_rule_version_idx', ['rule_version_id']),
        SchemaIndex('tax_calc_step_sequence_idx', [
          'org_id',
          'calculation_id',
          'seq',
        ], unique: true),
      ],
    ),
    _taxPeriodLockTable,
  ]);
}
