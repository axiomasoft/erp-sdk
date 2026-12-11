import 'package:axioma_data/axioma_data.dart';

/// Financial catalog; incomplete host composition fails before opening storage.
final class FinSchemaModule extends SchemaModule {
  /// Assigns optional forward-install and P0.3 upgrade positions on the host's
  /// schema lane.
  FinSchemaModule({this.installAt, this.upgradeAt}) {
    if (upgradeAt != null &&
        (upgradeAt! < 1 || (installAt != null && upgradeAt! <= installAt!))) {
      throw ArgumentError('Finance upgrade must follow installation');
    }
  }

  /// Host-assigned installation version; absent for fresh databases.
  final int? installAt;

  /// Host-assigned schema version upgrading a pre-existing (`BASE_SHA`)
  /// finance schema to multibook, storno I3, settlement, and FX extensions.
  final int? upgradeAt;

  static const _v2AccountVersionColumns = <SchemaColumn>[
    SchemaColumn('account_class', StorageType.text, defaultValue: 'balance'),
    SchemaColumn(
      'account_kind',
      StorageType.text,
      defaultValue: 'active_passive',
    ),
    SchemaColumn('is_postable', StorageType.boolean, defaultValue: true),
    SchemaColumn(
      'disallow_negative_balance',
      StorageType.boolean,
      defaultValue: false,
    ),
    SchemaColumn('is_tax_tracked_nu', StorageType.boolean, defaultValue: false),
    SchemaColumn('fx_reval_mode', StorageType.text, defaultValue: 'none'),
    SchemaColumn('pbu18_category', StorageType.text, nullable: true),
    SchemaColumn('subkonto_schema', StorageType.text, defaultValue: '{}'),
  ];

  static const _v2JournalEntryColumns = <SchemaColumn>[
    SchemaColumn('posting_period', StorageType.text, defaultValue: ''),
    SchemaColumn('economic_date', StorageType.text, nullable: true),
    SchemaColumn('doc_signed_on', StorageType.text, nullable: true),
    SchemaColumn('tax_period_nu', StorageType.text, nullable: true),
    SchemaColumn('vat_period', StorageType.text, nullable: true),
    SchemaColumn('vat_sheet_kind', StorageType.text, nullable: true),
    SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
    SchemaColumn('posting_group_id', StorageType.text, nullable: true),
    SchemaColumn('entry_kind', StorageType.text, defaultValue: 'regular'),
    SchemaColumn(
      'recon_bridge_code',
      StorageType.text,
      defaultValue: 'IDENTICAL',
    ),
    SchemaColumn(
      'storno_mode',
      StorageType.text,
      defaultValue: 'red_negative',
    ),
    SchemaColumn('storno_scope', StorageType.text, nullable: true),
    SchemaColumn('close_run_id', StorageType.text, nullable: true),
  ];

  static const _v2JournalLineColumns = <SchemaColumn>[
    SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
    SchemaColumn('nu_amount_minor', StorageType.int64, defaultValue: 0),
    SchemaColumn('qty_micro', StorageType.int64, defaultValue: 0),
    SchemaColumn('contract_id', StorageType.text, nullable: true),
    SchemaColumn('dimension_set_id', StorageType.text, nullable: true),
    SchemaColumn('open_item_id', StorageType.text, nullable: true),
    SchemaColumn('is_red_storno', StorageType.boolean, defaultValue: false),
    SchemaColumn('storno_of_line_id', StorageType.text, nullable: true),
    SchemaColumn('recon_bridge_code', StorageType.text, nullable: true),
    SchemaColumn('pbu18_origin', StorageType.text, nullable: true),
    SchemaColumn('tax_diff_code', StorageType.text, nullable: true),
    SchemaColumn(
      'is_sensitive_entry',
      StorageType.boolean,
      defaultValue: false,
    ),
  ];

  static const _v2BalanceProjectionBookColumn = SchemaColumn(
    'book_code',
    StorageType.text,
    defaultValue: 'RSBU',
  );

  static const _v2FxRevalColumns = <SchemaColumn>[
    SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
    SchemaColumn(
      'reval_mode',
      StorageType.text,
      defaultValue: 'monetary_spot',
    ),
    SchemaColumn('total_bu_delta_minor', StorageType.int64, defaultValue: 0),
    SchemaColumn('total_nu_delta_minor', StorageType.int64, defaultValue: 0),
  ];

  static const _v2NewTableNames = <String>{
    'fin_period_lock',
    'fin_dimension_set',
    'fin_dimension_set_entry',
    'fin_journal_corr_pair',
    'fin_storno_ceiling',
    'fin_entry_seal',
    'fin_open_item',
    'fin_settlement_batch',
    'fin_settlement_leg',
  };

  static final _v2EntryIndexes = <SchemaIndex>[
    SchemaIndex('fin_journal_entry_org_id_book_uq', [
      'org_id',
      'id',
      'book_code',
    ], unique: true),
    SchemaIndex(
      'fin_entry_full_storno_once_uq',
      ['org_id', 'book_code', 'reversal_of_id'],
      unique: true,
      whereClause:
          "entry_kind = 'storno' AND storno_scope = 'full' "
          'AND reversal_of_id IS NOT NULL',
    ),
    SchemaIndex('fin_entry_posting_group_idx', ['org_id', 'posting_group_id']),
  ];

  SchemaTable _tableByName(String name) =>
      tables.firstWhere((t) => t.name == name);

  SchemaTable _v1InstallTable(SchemaTable table) {
    final omitCols = switch (table.name) {
      'fin_account_version' => {
        for (final c in _v2AccountVersionColumns) c.name,
      },
      'fin_journal_entry' => {
        for (final c in _v2JournalEntryColumns) c.name,
      },
      'fin_journal_line' => {
        for (final c in _v2JournalLineColumns) c.name,
      },
      'fin_balance_projection' => {_v2BalanceProjectionBookColumn.name},
      'fin_fx_revaluation' => {
        for (final c in _v2FxRevalColumns) c.name,
      },
      _ => const <String>{},
    };
    if (omitCols.isEmpty) return table;
    final omitIdx = table.name == 'fin_journal_entry'
        ? {for (final i in _v2EntryIndexes) i.name}
        : const <String>{};
    final refs = table.name == 'fin_journal_line'
        ? [
            _org,
            _tenant('fin_journal_entry', 'entry_id'),
            _tenant('fin_account_version', 'account_version_id'),
            _global('ref_currency', 'currency', 'code'),
            _global('ref_exchange_rate', 'exchange_rate_id', 'id'),
            _tenant('ref_article', 'article_id'),
            _tenant('ref_direction', 'direction_id'),
            _tenant('party_party', 'party_id'),
            _tenant('tax_calculation', 'tax_calculation_id'),
          ]
        : table.references;
    return SchemaTable(
      name: table.name,
      tenant: table.tenant,
      financePolicy: table.financePolicy,
      temporalKey: table.temporalKey,
      primaryKey: table.primaryKey,
      columns: table.columns.where((c) => !omitCols.contains(c.name)),
      references: refs,
      indexes: table.indexes.where((i) => !omitIdx.contains(i.name)),
    );
  }

  @override
  String get key => 'fin';
  @override
  List<String> get dependencies => ['core', 'ref', 'doc', 'regc', 'tax', 'sys'];
  @override
  Set<String> get prefixes => {'fin_'};
  @override
  List<SchemaMigration> get migrations => [
    if (installAt != null)
      SchemaMigration(
        schemaVersion: installAt!,
        moduleVersion: 1,
        changes: [
          for (final table in tables)
            if (upgradeAt == null || !_v2NewTableNames.contains(table.name))
              CreateTable(upgradeAt == null ? table : _v1InstallTable(table)),
        ],
      ),
    if (upgradeAt != null)
      SchemaMigration(
        schemaVersion: upgradeAt!,
        moduleVersion: 2,
        changes: [
          for (final col in _v2AccountVersionColumns)
            AddColumn('fin_account_version', col),
          CreateTable(_tableByName('fin_period_lock')),
          CreateTable(_tableByName('fin_dimension_set')),
          CreateTable(_tableByName('fin_dimension_set_entry')),
          for (final col in _v2JournalEntryColumns)
            AddColumn('fin_journal_entry', col),
          for (final idx in _v2EntryIndexes)
            CreateIndex('fin_journal_entry', idx),
          for (final col in _v2JournalLineColumns)
            AddColumn('fin_journal_line', col),
          CreateTable(_tableByName('fin_journal_corr_pair')),
          CreateTable(_tableByName('fin_storno_ceiling')),
          CreateTable(_tableByName('fin_entry_seal')),
          CreateTable(_tableByName('fin_open_item')),
          CreateTable(_tableByName('fin_settlement_batch')),
          CreateTable(_tableByName('fin_settlement_leg')),
          const AddColumn(
            'fin_balance_projection',
            _v2BalanceProjectionBookColumn,
          ),
          for (final col in _v2FxRevalColumns)
            AddColumn('fin_fx_revaluation', col),
        ],
      ),
  ];
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    _table(
      'fin_account',
      {
        'code': 't',
        'kind': 't',
        'currency': 't',
        'opened_on': 't',
        'closed_on': 't?',
      },
      refs: [_global('ref_currency', 'currency', 'code')],
      indexes: [
        SchemaIndex('fin_account_code', ['org_id', 'code'], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_account_version',
      tenant: true,
      temporalKey: ['org_id', 'account_id'],
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('account_id', StorageType.text),
        const SchemaColumn('name_i18n', StorageType.text),
        const SchemaColumn('parent_path', StorageType.text),
        const SchemaColumn(
          'account_class',
          StorageType.text,
          defaultValue: 'balance',
        ),
        const SchemaColumn(
          'account_kind',
          StorageType.text,
          defaultValue: 'active_passive',
        ),
        const SchemaColumn(
          'is_postable',
          StorageType.boolean,
          defaultValue: true,
        ),
        const SchemaColumn(
          'disallow_negative_balance',
          StorageType.boolean,
          defaultValue: false,
        ),
        const SchemaColumn(
          'is_tax_tracked_nu',
          StorageType.boolean,
          defaultValue: false,
        ),
        const SchemaColumn(
          'fx_reval_mode',
          StorageType.text,
          defaultValue: 'none',
        ),
        const SchemaColumn('pbu18_category', StorageType.text, nullable: true),
        const SchemaColumn(
          'subkonto_schema',
          StorageType.text,
          defaultValue: '{}',
        ),
      ],
      references: [_org, _tenant('fin_account', 'account_id')],
    ),
    SchemaTable(
      name: 'fin_period_lock',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text),
        SchemaColumn('period_id', StorageType.text),
        SchemaColumn('lock_status', StorageType.text, defaultValue: 'OPEN'),
        SchemaColumn('lock_epoch', StorageType.int64, defaultValue: 1),
        SchemaColumn(
          'dual_control_reopen_token',
          StorageType.text,
          nullable: true,
        ),
        SchemaColumn('updated_by', StorageType.text),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_org],
      indexes: [
        SchemaIndex('fin_period_lock_uq', [
          'org_id',
          'book_code',
          'period_id',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_dimension_set',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('canonical_blake3_hex', StorageType.text),
        SchemaColumn('dims_jcs', StorageType.text),
      ],
      references: [_org],
      indexes: [
        SchemaIndex('fin_dim_set_hash_uq', [
          'org_id',
          'canonical_blake3_hex',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_dimension_set_entry',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('dimension_set_id', StorageType.text),
        SchemaColumn('dim_key', StorageType.text),
        SchemaColumn('dim_value', StorageType.text),
      ],
      references: [_org, _tenant('fin_dimension_set', 'dimension_set_id')],
      indexes: [
        SchemaIndex('fin_dim_set_entry_uq', [
          'org_id',
          'dimension_set_id',
          'dim_key',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_journal_entry',
      tenant: true,
      financePolicy: FinanceTablePolicy.entry,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('document_id', StorageType.text, nullable: true),
        SchemaColumn('occurred_on', StorageType.text),
        SchemaColumn('posting_period', StorageType.text, defaultValue: ''),
        SchemaColumn('economic_date', StorageType.text, nullable: true),
        SchemaColumn('doc_signed_on', StorageType.text, nullable: true),
        SchemaColumn('tax_period_nu', StorageType.text, nullable: true),
        SchemaColumn('vat_period', StorageType.text, nullable: true),
        SchemaColumn('vat_sheet_kind', StorageType.text, nullable: true),
        SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
        SchemaColumn('posting_group_id', StorageType.text, nullable: true),
        SchemaColumn('entry_kind', StorageType.text, defaultValue: 'regular'),
        SchemaColumn(
          'recon_bridge_code',
          StorageType.text,
          defaultValue: 'IDENTICAL',
        ),
        SchemaColumn(
          'storno_mode',
          StorageType.text,
          defaultValue: 'red_negative',
        ),
        SchemaColumn('storno_scope', StorageType.text, nullable: true),
        SchemaColumn('close_run_id', StorageType.text, nullable: true),
        SchemaColumn('posted_at', StorageType.int64),
        SchemaColumn('description', StorageType.text),
        SchemaColumn('reversal_of_id', StorageType.text, nullable: true),
        SchemaColumn('origin', StorageType.text),
        SchemaColumn('posted_by', StorageType.text),
        SchemaColumn('idempotency_key', StorageType.text, nullable: true),
        SchemaColumn('sequence', StorageType.int64),
        SchemaColumn('group_count', StorageType.int64),
        SchemaColumn('request_hash', StorageType.text),
        SchemaColumn('functional_currency', StorageType.text),
        SchemaColumn('classification_version', StorageType.int64),
        SchemaColumn('exact_emissions', StorageType.text),
      ],
      references: [
        _org,
        _tenant('doc_document', 'document_id'),
        _tenant('fin_journal_entry', 'reversal_of_id'),
      ],
      indexes: [
        SchemaIndex('fin_entry_sequence', ['org_id', 'sequence'], unique: true),
        SchemaIndex('fin_entry_idempotency', [
          'org_id',
          'idempotency_key',
        ], unique: true),
        SchemaIndex(
          'fin_entry_full_storno_once_uq',
          ['org_id', 'book_code', 'reversal_of_id'],
          unique: true,
          whereClause:
              "entry_kind = 'storno' AND storno_scope = 'full' "
              'AND reversal_of_id IS NOT NULL',
        ),
        SchemaIndex('fin_entry_posting_group_idx', [
          'org_id',
          'posting_group_id',
        ]),
      ],
    ),
    SchemaTable(
      name: 'fin_journal_line',
      tenant: true,
      financePolicy: FinanceTablePolicy.line,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
        SchemaColumn('line_no', StorageType.int64),
        SchemaColumn('side', StorageType.text),
        SchemaColumn('account_version_id', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
        SchemaColumn('currency', StorageType.text),
        SchemaColumn('base_amount_minor', StorageType.int64),
        SchemaColumn('nu_amount_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('qty_micro', StorageType.int64, defaultValue: 0),
        SchemaColumn('exchange_rate_id', StorageType.text, nullable: true),
        SchemaColumn('article_id', StorageType.text, nullable: true),
        SchemaColumn('direction_id', StorageType.text, nullable: true),
        SchemaColumn('party_id', StorageType.text, nullable: true),
        SchemaColumn('contract_id', StorageType.text, nullable: true),
        SchemaColumn('dimension_set_id', StorageType.text, nullable: true),
        SchemaColumn('open_item_id', StorageType.text, nullable: true),
        SchemaColumn('tax_calculation_id', StorageType.text, nullable: true),
        SchemaColumn(
          'is_red_storno',
          StorageType.boolean,
          defaultValue: false,
        ),
        SchemaColumn('storno_of_line_id', StorageType.text, nullable: true),
        SchemaColumn('recon_bridge_code', StorageType.text, nullable: true),
        SchemaColumn('pbu18_origin', StorageType.text, nullable: true),
        SchemaColumn('tax_diff_code', StorageType.text, nullable: true),
        SchemaColumn(
          'is_sensitive_entry',
          StorageType.boolean,
          defaultValue: false,
        ),
        SchemaColumn('ext', StorageType.text),
      ],
      references: [
        _org,
        SchemaReference(
          table: 'fin_journal_entry',
          columns: ['org_id', 'entry_id', 'book_code'],
          targetColumns: ['org_id', 'id', 'book_code'],
        ),
        _tenant('fin_account_version', 'account_version_id'),
        _global('ref_currency', 'currency', 'code'),
        _global('ref_exchange_rate', 'exchange_rate_id', 'id'),
        _tenant('ref_article', 'article_id'),
        _tenant('ref_direction', 'direction_id'),
        _tenant('party_party', 'party_id'),
        _tenant('fin_dimension_set', 'dimension_set_id'),
        _tenant('fin_journal_line', 'storno_of_line_id'),
        _tenant('tax_calculation', 'tax_calculation_id'),
      ],
      indexes: [
        SchemaIndex('fin_line_order', [
          'org_id',
          'entry_id',
          'line_no',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_journal_corr_pair',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('debit_line_id', StorageType.text),
        SchemaColumn('credit_line_id', StorageType.text),
        SchemaColumn('base_amount_minor', StorageType.int64),
        SchemaColumn(
          'is_intra_synthetic',
          StorageType.boolean,
          defaultValue: false,
        ),
      ],
      references: [
        _org,
        _tenant('fin_journal_entry', 'entry_id'),
        _tenant('fin_journal_line', 'debit_line_id'),
        _tenant('fin_journal_line', 'credit_line_id'),
      ],
      indexes: [
        SchemaIndex('fin_corr_pair_entry_idx', ['org_id', 'entry_id']),
      ],
    ),
    SchemaTable(
      name: 'fin_storno_ceiling',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('orig_line_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text),
        SchemaColumn('cum_amount_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('cum_base_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('cum_nu_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('cum_qty_micro', StorageType.int64, defaultValue: 0),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_org, _tenant('fin_journal_line', 'orig_line_id')],
      indexes: [
        SchemaIndex('fin_storno_ceiling_orig_uq', [
          'org_id',
          'orig_line_id',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_entry_seal',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text),
        SchemaColumn('sealed_at', StorageType.int64),
      ],
      references: [_org, _tenant('fin_journal_entry', 'entry_id')],
      indexes: [
        SchemaIndex('fin_entry_seal_entry_uq', [
          'org_id',
          'entry_id',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_open_item',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('item_kind', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('line_id', StorageType.text),
        SchemaColumn('account_version_id', StorageType.text),
        SchemaColumn('party_id', StorageType.text, nullable: true),
        SchemaColumn('contract_id', StorageType.text, nullable: true),
        SchemaColumn(
          'agency_principal_party_id',
          StorageType.text,
          nullable: true,
        ),
        SchemaColumn('currency', StorageType.text),
        SchemaColumn('economic_date', StorageType.text),
        SchemaColumn(
          'fx_settlement_mode',
          StorageType.text,
          defaultValue: 'STANDARD',
        ),
        SchemaColumn('vat_rate_code', StorageType.text, nullable: true),
        SchemaColumn('orig_amount_minor', StorageType.int64),
        SchemaColumn('orig_bu_base_minor', StorageType.int64),
        SchemaColumn('orig_nu_base_minor', StorageType.int64),
        SchemaColumn('orig_vat_minor', StorageType.int64),
        SchemaColumn('open_amount_minor', StorageType.int64),
        SchemaColumn('open_bu_base_minor', StorageType.int64),
        SchemaColumn('open_nu_base_minor', StorageType.int64),
        SchemaColumn('open_vat_minor', StorageType.int64),
        SchemaColumn('status', StorageType.text, defaultValue: 'OPEN'),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [
        _org,
        _tenant('fin_journal_entry', 'entry_id'),
        _tenant('fin_journal_line', 'line_id'),
        _tenant('fin_account_version', 'account_version_id'),
        _tenant('party_party', 'party_id'),
        _tenant('party_party', 'agency_principal_party_id'),
        _global('ref_currency', 'currency', 'code'),
      ],
      indexes: [
        SchemaIndex('fin_open_item_party_contract_idx', [
          'org_id',
          'party_id',
          'contract_id',
          'status',
        ]),
        SchemaIndex('fin_open_item_entry_idx', ['org_id', 'entry_id']),
      ],
    ),
    SchemaTable(
      name: 'fin_settlement_batch',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('batch_kind', StorageType.text),
        SchemaColumn('settlement_mode', StorageType.text),
        SchemaColumn('effective_date', StorageType.text),
        SchemaColumn('journal_entry_id', StorageType.text, nullable: true),
        SchemaColumn('reversed_batch_id', StorageType.text, nullable: true),
        SchemaColumn('idempotency_key', StorageType.text, nullable: true),
        SchemaColumn('posted_by', StorageType.text),
        SchemaColumn('reason', StorageType.text, nullable: true),
      ],
      references: [
        _org,
        _tenant('fin_journal_entry', 'journal_entry_id'),
        _tenant('fin_settlement_batch', 'reversed_batch_id'),
      ],
      indexes: [
        SchemaIndex('fin_settlement_batch_idem_uq', [
          'org_id',
          'idempotency_key',
        ], unique: true),
        SchemaIndex(
          'fin_settlement_batch_rev_uq',
          ['org_id', 'reversed_batch_id'],
          unique: true,
          whereClause: 'reversed_batch_id IS NOT NULL',
        ),
      ],
    ),
    SchemaTable(
      name: 'fin_settlement_leg',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('batch_id', StorageType.text),
        SchemaColumn('open_item_id', StorageType.text),
        SchemaColumn('leg_role', StorageType.text),
        SchemaColumn('delta_amount_minor', StorageType.int64),
        SchemaColumn('delta_bu_base_minor', StorageType.int64),
        SchemaColumn('delta_nu_base_minor', StorageType.int64),
        SchemaColumn('delta_vat_minor', StorageType.int64),
      ],
      references: [
        _org,
        _tenant('fin_settlement_batch', 'batch_id'),
        _tenant('fin_open_item', 'open_item_id'),
      ],
      indexes: [
        SchemaIndex('fin_settlement_leg_batch_idx', ['org_id', 'batch_id']),
        SchemaIndex('fin_settlement_leg_item_idx', ['org_id', 'open_item_id']),
      ],
    ),
    _table(
      'fin_posting_group',
      {'entry_id': 't', 'sequence': 'i', 'effective_date': 't', 'payload': 't'},
      policy: FinanceTablePolicy.group,
      refs: [_tenant('fin_journal_entry', 'entry_id')],
      indexes: [
        SchemaIndex('fin_group_sequence', ['org_id', 'sequence'], unique: true),
        SchemaIndex('fin_group_entry', ['org_id', 'entry_id', 'sequence']),
      ],
    ),
    _table(
      'fin_period_close',
      {
        'period_end': 't',
        'kind': 't',
        'closed_by': 't',
        'closed_at': 'i',
        'reopened_by_id': 't?',
      },
      policy: FinanceTablePolicy.period,
      refs: [_tenant('fin_period_close', 'reopened_by_id')],
      indexes: [
        SchemaIndex('fin_reopen_once', [
          'org_id',
          'reopened_by_id',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fin_balance_projection',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        _v2BalanceProjectionBookColumn,
        SchemaColumn('account_version_id', StorageType.text),
        SchemaColumn('currency', StorageType.text),
        SchemaColumn('analytics', StorageType.text),
        SchemaColumn('as_of', StorageType.text),
        SchemaColumn('balance_minor', StorageType.int64),
        SchemaColumn('base_balance_minor', StorageType.int64),
        SchemaColumn('watermark', StorageType.int64),
      ],
      references: [
        _org,
        _tenant('fin_account_version', 'account_version_id'),
        _global('ref_currency', 'currency', 'code'),
      ],
    ),
    SchemaTable(
      name: 'fin_fx_revaluation',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text, defaultValue: 'RSBU'),
        SchemaColumn('period', StorageType.text),
        SchemaColumn(
          'reval_mode',
          StorageType.text,
          defaultValue: 'monetary_spot',
        ),
        SchemaColumn('rates_snapshot', StorageType.text),
        SchemaColumn('corrective_entry_refs', StorageType.text),
        SchemaColumn(
          'total_bu_delta_minor',
          StorageType.int64,
          defaultValue: 0,
        ),
        SchemaColumn(
          'total_nu_delta_minor',
          StorageType.int64,
          defaultValue: 0,
        ),
      ],
      references: [_org],
    ),
  ]);
}

final _org = SchemaReference(
  table: 'core_organization',
  columns: ['org_id'],
  targetColumns: ['id'],
);
SchemaReference _tenant(String table, String column) => SchemaReference(
  table: table,
  columns: ['org_id', column],
  targetColumns: ['org_id', 'id'],
);
SchemaReference _global(String table, String column, String target) =>
    SchemaReference(table: table, columns: [column], targetColumns: [target]);
SchemaTable _table(
  String name,
  Map<String, String> fields, {
  FinanceTablePolicy? policy,
  List<SchemaReference> refs = const [],
  List<SchemaIndex> indexes = const [],
}) => SchemaTable(
  name: name,
  tenant: true,
  financePolicy: policy,
  columns: [
    const SchemaColumn('id', StorageType.text),
    const SchemaColumn('created_at', StorageType.int64),
    const SchemaColumn('org_id', StorageType.text),
    for (final e in fields.entries)
      SchemaColumn(
        e.key,
        e.value.startsWith('i') ? StorageType.int64 : StorageType.text,
        nullable: e.value.endsWith('?'),
      ),
  ],
  references: [_org, ...refs],
  indexes: indexes,
);
