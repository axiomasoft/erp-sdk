import 'package:axioma_contracts/axioma_contracts.dart' show OrgId;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart';
import 'storage.dart' show RegContentHost, TaxFixture;

List<SchemaModule> payerSchema({
  int? rawUpgradeAt,
  int? installAt,
  bool legacy = false,
}) => [
  for (final module in data.modules())
    if (module.key == 'ref')
      RefTaxSchemaModule(
        seeds: [
          for (final seed in module.seeds)
            if (seed.table != 'ref_jurisdiction') seed,
        ],
      )
    else if (module.key == 'core')
      CoreSchemaModule()
    else
      module,
  RegContentHost(),
  if (legacy)
    LegacyTaxSchema()
  else
    TaxSchemaModule(rawStateUpgradeAt: rawUpgradeAt, installAt: installAt),
];

Future<void> seedPayerOrganizations(
  data.Fixture fixture,
  AxiomaDatabase db,
) async {
  final jurisdiction = await TaxFixture(fixture, db).jurisdiction('xx');
  for (final seed in data.modules().singleWhere((m) => m.key == 'core').seeds) {
    await insertSeed(
      fixture,
      SchemaSeed(seed.table, {
        ...seed.values,
        'country_jurisdiction_id': jurisdiction.id,
      }),
    );
  }
}

// The actual pre-D54 table shape, used to test a forward host migration.
final class LegacyTaxSchema extends SchemaModule {
  final TaxSchemaModule current = TaxSchemaModule();
  @override
  String get key => current.key;
  @override
  List<String> get dependencies => current.dependencies;
  @override
  Set<String> get prefixes => current.prefixes;
  @override
  List<SchemaTable> get tables => [
    for (final table in current.tables)
      if (table.name == 'tax_payer_state')
        SchemaTable(
          name: table.name,
          columns: table.columns.where((c) => c.name != 'raw_decimal'),
          primaryKey: table.primaryKey,
          tenant: table.tenant,
          references: table.references,
          indexes: table.indexes,
        )
      else
        table,
  ];
}

final class PayerJournal implements ProjectionSource {
  final Map<OrgId, List<ProjectionEvent>> events = {};
  final List<int> readsAfter = [];
  bool omitTail = false;
  bool reverse = false;
  void add(OrgId org, PayerPosting posting) => events
      .putIfAbsent(org, () => [])
      .add(ProjectionEvent(posting.position, posting.toJson()));
  @override
  Future<int> head(OrgId orgId) async =>
      events[orgId]?.lastOrNull?.sequence ?? 0;
  @override
  Future<List<ProjectionEvent>> read(
    OrgId orgId, {
    required int after,
    required int through,
  }) async {
    readsAfter.add(after);
    final result = (events[orgId] ?? [])
        .where((event) => event.sequence > after && event.sequence <= through)
        .toList();
    if (omitTail && result.isNotEmpty) result.removeLast();
    return reverse ? result.reversed.toList() : result;
  }
}
