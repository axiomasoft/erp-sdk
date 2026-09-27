import 'package:axioma_data/axioma_data.dart';

/// Financial catalog; incomplete host composition fails before opening storage.
final class FinSchemaModule extends SchemaModule {
  /// Assigns an optional forward-install position on the host's schema lane.
  FinSchemaModule({this.installAt});

  /// Host-assigned version; absent for fresh databases.
  final int? installAt;
  @override
  String get key => 'fin';
  @override
  List<String> get dependencies => ['core', 'ref', 'doc', 'regc', 'tax', 'sys'];
  @override
  Set<String> get prefixes => {'fin_'};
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
      ],
      references: [_org, _tenant('fin_account', 'account_id')],
    ),
    _table(
      'fin_journal_entry',
      {
        'document_id': 't?',
        'occurred_on': 't',
        'posted_at': 'i',
        'description': 't',
        'reversal_of_id': 't?',
        'origin': 't',
        'posted_by': 't',
        'idempotency_key': 't?',
        'sequence': 'i',
        'group_count': 'i',
        'request_hash': 't',
        'functional_currency': 't',
        'classification_version': 'i',
        'exact_emissions': 't',
      },
      policy: FinanceTablePolicy.entry,
      refs: [
        _tenant('doc_document', 'document_id'),
        _tenant('fin_journal_entry', 'reversal_of_id'),
      ],
      indexes: [
        SchemaIndex('fin_entry_sequence', ['org_id', 'sequence'], unique: true),
        SchemaIndex('fin_entry_idempotency', [
          'org_id',
          'idempotency_key',
        ], unique: true),
        SchemaIndex('fin_entry_reversal', [
          'org_id',
          'reversal_of_id',
        ], unique: true),
      ],
    ),
    _table(
      'fin_journal_line',
      {
        'entry_id': 't',
        'line_no': 'i',
        'side': 't',
        'account_version_id': 't',
        'amount_minor': 'i',
        'currency': 't',
        'base_amount_minor': 'i',
        'exchange_rate_id': 't?',
        'article_id': 't?',
        'direction_id': 't?',
        'party_id': 't?',
        'tax_calculation_id': 't?',
        'ext': 't',
      },
      policy: FinanceTablePolicy.line,
      refs: [
        _tenant('fin_journal_entry', 'entry_id'),
        _tenant('fin_account_version', 'account_version_id'),
        _global('ref_currency', 'currency', 'code'),
        _global('ref_exchange_rate', 'exchange_rate_id', 'id'),
        _tenant('ref_article', 'article_id'),
        _tenant('ref_direction', 'direction_id'),
        _tenant('party_party', 'party_id'),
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
    _table(
      'fin_balance_projection',
      {
        'account_version_id': 't',
        'currency': 't',
        'analytics': 't',
        'as_of': 't',
        'balance_minor': 'i',
        'base_balance_minor': 'i',
        'watermark': 'i',
      },
      refs: [
        _tenant('fin_account_version', 'account_version_id'),
        _global('ref_currency', 'currency', 'code'),
      ],
    ),
    _table('fin_fx_revaluation', {
      'period': 't',
      'rates_snapshot': 't',
      'corrective_entry_refs': 't',
    }),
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
