import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import 'domain.dart';

final class RegContentHost extends SchemaModule {
  @override
  String get key => 'regc';
  @override
  Set<String> get prefixes => {'regc_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'regc_package',
      columns: const [SchemaColumn('id', StorageType.text)],
    ),
  ];
}

List<SchemaModule> schema({int? upgrade, bool legacy = false}) => [
  if (legacy)
    RefSchemaModule()
  else
    RefTaxSchemaModule(
      upgradeAt: upgrade,
      seeds: [
        SchemaSeed('ref_legal_source', {
          'id': 'law',
          'created_at': 0,
          'kind': 'test',
          'number': '1',
          'title_i18n': '{}',
          'published_at': '2025-01-01',
          'effective_at': '2025-01-01',
          'eo_number': 'test',
          'url': 'https://example.invalid/law',
        }),
        SchemaSeed('ref_industry_scheme', {
          'id': 'scheme',
          'created_at': 0,
          'scheme_key': 'test',
          'name_i18n': '{}',
        }),
      ],
    ),
  CoreSchemaModule(),
  DocSchemaModule(),
  RegContentHost(),
  if (!legacy)
    TaxSchemaModule(
      installAt: upgrade,
      seeds: [
        SchemaSeed('tax_tax', {
          'id': 'test',
          'created_at': 0,
          'code': 'test',
          'name_i18n': '{}',
          'level': 'country',
          'administrator': 'test',
          'attrs': '{}',
        }),
        SchemaSeed('tax_rate_schedule', {
          'id': 'schedule',
          'created_at': 0,
          'application': 'marginal',
          'base_ref': 'turnover',
        }),
        SchemaSeed('tax_bracket', {
          'id': 'b0',
          'created_at': 0,
          'schedule_id': 'schedule',
          'seq': 0,
          'lower_minor': 0,
          'lower_param_ref': null,
          'rate_nano': 10,
          'fixed_minor': null,
          'min_minor': null,
          'max_minor': null,
        }),
        SchemaSeed('tax_bracket', {
          'id': 'b1',
          'created_at': 0,
          'schedule_id': 'schedule',
          'seq': 1,
          'lower_minor': null,
          'lower_param_ref': 'limit',
          'rate_nano': 20,
          'fixed_minor': null,
          'min_minor': null,
          'max_minor': null,
        }),
      ],
    ),
];

final class TaxFixture {
  TaxFixture(this.storage, this.db)
    : repositories = TaxTemporalRepositories(
        database: db,
        clock: TestClock(),
        ids: TestIds(),
      );
  final data.Fixture storage;
  final AxiomaDatabase db;
  final TaxTemporalRepositories repositories;
  TestClock get clock => repositories.clock as TestClock;
  TaxRuleResolver resolver({RulesetCache? cache}) => TaxRuleResolver(
    port: TaxRuleReadRepository(repositories),
    cache: cache ?? LruRulesetCache(),
    engineVersion: 'test',
    clock: clock,
  );
  Future<TaxTemporalRecord> insert(
    String table,
    Map<String, Object?> values, {
    List<String> supersedes = const [],
  }) => repositories
      .table(table)
      .supersede(
        TaxTemporalRecord({
          'created_at': 0,
          'valid_from': '2025-01-01',
          'valid_to': null,
          ...values,
        }),
        supersedes: supersedes,
      );
  Future<TaxTemporalRecord> jurisdiction(
    String path, {
    String? parent,
    String kind = 'country',
  }) => insert('ref_jurisdiction', {
    'path': path,
    'parent_id': parent,
    'kind': kind,
    'code': path,
    'name_i18n': '{}',
  });
  Future<TaxTemporalRecord> taxRule(
    String jurisdiction, {
    String key = 'rate',
    String basis = 'accrual',
    String from = '2025-01-01',
    String? to,
    int value = 10,
    String? schedule,
    String applicability = '{}',
    List<String> supersedes = const [],
  }) => insert('tax_rule', {
    'rule_key': key,
    'tax_code': 'test',
    'regime_code': null,
    'rule_kind': 'rate',
    'jurisdiction_id': jurisdiction,
    'applicability': applicability,
    'date_basis': basis,
    'value_nano': schedule == null ? value : null,
    'schedule_id': schedule,
    'formula': null,
    'rounding': '{"unit":"minor","mode":"half_even","scope":"per_document"}',
    'priority': 0,
    'legal_source_id': 'law',
    'freeze_until': null,
    'content_package_id': null,
    'valid_from': from,
    'valid_to': to,
  }, supersedes: supersedes);
  Future<TaxTemporalRecord> parameter(
    int year,
    int value, {
    List<String> supersedes = const [],
  }) => insert('ref_index_coefficient', {
    'param_key': 'limit',
    'year': year,
    'value_minor': value,
    'value_nano': null,
    'legal_source_id': 'law',
    'valid_from': '$year-01-01',
    'valid_to': '${year + 1}-01-01',
  }, supersedes: supersedes);
  Future<TaxRuleset> resolve(
    TaxRuleResolver resolver,
    String jurisdiction, {
    FactDates? on,
    DateTime? knowledgeAt,
    List<IndustryCode> codes = const [],
    Set<String> zones = const {},
  }) => resolver.resolve(
    dates: on ?? dates,
    jurisdictionId: jurisdiction,
    knowledgeAt: knowledgeAt,
    context: TaxFacts(
      orgId: 'org',
      dates: on ?? dates,
      payerKind: 'ip',
      jurisdictionId: jurisdiction,
      activityCodes: codes,
      specialZoneIds: zones,
    ),
  );
  static Future<TaxFixture> open({required bool postgres}) async {
    final fixture = await (postgres
        ? data.Fixture.postgres()
        : data.Fixture.sqlite());
    try {
      return TaxFixture(fixture, await fixture.open(schema: schema()));
    } catch (_) {
      await fixture.close();
      rethrow;
    }
  }

  Future<void> close() => storage.close();
}
