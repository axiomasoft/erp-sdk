import 'package:axioma_data/src/schema/schema_module.dart';

/// Versioned reporting content, append-only runs and disposable tenant caches.
final class RptSchemaModule extends SchemaModule {
  /// Optional reviewed bootstrap definitions; runtime registration validates
  /// DSL.
  RptSchemaModule();
  @override
  String get key => 'rpt';
  @override
  List<String> get dependencies => ['core', 'sys'];
  @override
  Set<String> get prefixes => {'rpt_'};
  @override
  late final List<SchemaTable> tables = [
    _content('rpt_semantic_model', [
      _text('model_key'),
      _text('base_relation'),
      _text('primary_time_dim'),
      _text('default_grouping'),
    ]),
    _content(
      'rpt_metric',
      [
        _text('metric_key'),
        _text('model_id'),
        _text('type'),
        _text('expression'),
        _text('filter_expr', nullable: true),
        _text('grain'),
        _text('currency_role'),
        const SchemaColumn('statutory_safe', StorageType.boolean),
        _text('scope_semantics'),
        const SchemaColumn('row_scoped_allowed', StorageType.boolean),
        _text('numerator_metric_id', nullable: true),
        _text('denominator_metric_id', nullable: true),
        _text('window_spec', nullable: true),
        _text('format_role'),
      ],
      references: [_ref('rpt_semantic_model', 'model_id')],
    ),
    _content(
      'rpt_dimension',
      [
        _text('dim_key'),
        _text('model_id'),
        _text('expr'),
        _text('kind'),
        _text('data_type'),
      ],
      references: [_ref('rpt_semantic_model', 'model_id')],
    ),
    SchemaTable(
      name: 'rpt_metric_dependency',
      columns: [
        _text('id'),
        _text('metric_id'),
        _text('depends_on_metric_id'),
      ],
      references: [
        _ref('rpt_metric', 'metric_id'),
        _ref('rpt_metric', 'depends_on_metric_id'),
      ],
      indexes: [
        SchemaIndex('rpt_dependency_pair', [
          'metric_id',
          'depends_on_metric_id',
        ], unique: true),
      ],
    ),
    _content('rpt_definition', [_text('report_key')]),
    SchemaTable(
      name: 'rpt_definition_line',
      columns: [
        _text('id'),
        _text('definition_id'),
        _int('line_no'),
        _text('parent_line_id', nullable: true),
        _text('label_i18n'),
        _text('sign'),
        _text('metric_key', nullable: true),
        _text('aggregation'),
      ],
      references: [_ref('rpt_definition', 'definition_id')],
    ),
    SchemaTable(
      name: 'rpt_definition_mapping',
      columns: [
        _text('id'),
        _text('definition_id'),
        _text('line_id'),
        _text('selector'),
        _int('valid_from'),
        const SchemaColumn('valid_to', StorageType.int64, nullable: true),
      ],
      references: [
        _ref('rpt_definition', 'definition_id'),
        _ref('rpt_definition_line', 'line_id'),
      ],
    ),
    _tenant('rpt_saved_view', [
      _text('owner_user_id', nullable: true),
      _text('title'),
      _text('layout'),
      _int('created_at'),
      _int('updated_at'),
    ]),
    _tenant('rpt_run', [
      _text('report_key'),
      _text('definition_version_id', nullable: true),
      _text('metric_versions'),
      _text('period'),
      _text('params'),
      _int('generated_at'),
      _int('knowledge_at'),
      _text('currency_role'),
      _text('presentation_currency', nullable: true),
      _text('fx_policy'),
      _text('result_hash'),
      _text('payload_ref'),
      _text('compiled_sql'),
    ]),
    _tenant(
      'rpt_rollup',
      [
        _text('metric_key'),
        _text('dims_hash'),
        _text('grain'),
        _text('period'),
        const SchemaColumn('value_minor', StorageType.int64, nullable: true),
        _text('currency', nullable: true),
        _int('watermark'),
        _int('built_at'),
        _text('payload'),
        _text('versions'),
      ],
      indexes: [
        SchemaIndex('rpt_rollup_key', ['org_id', 'dims_hash'], unique: true),
      ],
    ),
  ];
}

SchemaColumn _text(String name, {bool nullable = false}) =>
    SchemaColumn(name, StorageType.text, nullable: nullable);
SchemaColumn _int(String name) => SchemaColumn(name, StorageType.int64);
SchemaReference _ref(String table, String column) =>
    SchemaReference(table: table, columns: [column], targetColumns: ['id']);
SchemaTable _content(
  String name,
  List<SchemaColumn> fields, {
  List<SchemaReference> references = const [],
}) => SchemaTable(
  name: name,
  columns: [
    _text('id'),
    ...fields,
    _text('owner'),
    _int('version'),
    _text('superseded_by_id', nullable: true),
    _text('content'),
  ],
  references: references,
);
SchemaTable _tenant(
  String name,
  List<SchemaColumn> fields, {
  List<SchemaIndex> indexes = const [],
}) => SchemaTable(
  name: name,
  tenant: true,
  columns: [_text('id'), _text('org_id'), ...fields],
  references: [
    SchemaReference(
      table: 'core_organization',
      columns: ['org_id'],
      targetColumns: ['id'],
    ),
  ],
  indexes: indexes,
);
