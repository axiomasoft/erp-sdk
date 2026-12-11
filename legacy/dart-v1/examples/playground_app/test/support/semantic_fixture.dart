import 'dart:io';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'host.dart' show uid;

List<SchemaModule> modules({Iterable<SchemaModule> extra = const []}) => [
  RefSchemaModule(
    seeds: [
      SchemaSeed('ref_jurisdiction', {
        'id': Ulid.parse(uid(10)).toString(),
        'created_at': 0,
        'parent_id': null,
        'kind': 'country',
        'code': 'RU',
        'path': 'RU',
        'name_i18n': '{"ru":"Россия"}',
        'valid_from': 0,
        'valid_to': null,
        'recorded_at': 0,
        'superseded_by_id': null,
      }),
      SchemaSeed('ref_currency', {
        'id': Ulid.parse(uid(11)).toString(),
        'created_at': 0,
        'code': 'RUB',
        'numeric_code': '643',
        'minor_exponent': 2,
        'rounding_mode_amount': 'halfEven',
        'rounding_mode_price': 'halfEven',
        'override_source': null,
      }),
    ],
  ),
  CoreSchemaModule(
    seeds: [
      for (final org in [
        OrgId(Ulid.parse(uid(1))),
        OrgId(Ulid.parse(uid(3))),
      ])
        SchemaSeed('core_organization', {
          'id': org.value.toString(),
          'created_at': 0,
          'name': 'Org',
          'country_jurisdiction_id': Ulid.parse(uid(10)).toString(),
          'functional_currency': 'RUB',
          'self_party_id': null,
          'settings': '{}',
          'period_locked_until': null,
          'deleted_at': null,
        }),
    ],
  ),
  DocSchemaModule(),
  SysSchemaModule(),
  ExtSchemaModule(
    seeds: [
      SchemaSeed('ext_plugin', {
        'id': Ulid.parse(uid(12)).toString(),
        'created_at': 0,
        'plugin_key': 'plg_demo',
        'version': '1.0.0',
        'min_sdk_version': '0.1.0',
        'manifest': '{}',
        'status': 'enabled',
      }),
    ],
  ),
  ImpSchemaModule(),
  ...extra,
];

final class Facts extends SchemaModule {
  @override
  String get key => 'playground';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'playground_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'playground_fact',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('amount', StorageType.int64),
        const SchemaColumn('occurred', StorageType.int64),
        const SchemaColumn('posted', StorageType.int64),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
    ),
  ];
  @override
  List<SchemaSeed> get seeds => [
    for (final (n, org, amount) in [(20, 1, 125), (21, 1, 275), (22, 3, 9000)])
      SchemaSeed('playground_fact', {
        'id': uid(n),
        'org_id': uid(org),
        'amount': amount,
        'occurred': 0,
        'posted': 0,
      }),
  ];
}

final class SemanticFixture {
  SemanticFixture._(this.db, this.directory, this.pdp, this.query);
  final AxiomaDatabase db;
  final Directory directory;
  final Pdp pdp;
  final SemanticQuery query;
  static Future<SemanticFixture> open() async {
    final directory = await Directory.systemTemp.createTemp('p72-semantic-');
    final db = await AxiomaDatabase.compose(
      connection: SqliteFileConnection('${directory.path}/fixture.sqlite'),
      modules: modules(extra: [Facts(), RptSchemaModule()]),
    );
    final pdp =
        Pdp(
            [const Ability('read', 'entry')],
            clock: () => 100,
            newRef: () => 'playground-query',
          )
          ..putRole(Role('owner', {'read': []}))
          ..putSubject(Subject(uid(2), uid(1), const ['owner']));
    await db.metrics.register({
      'models': [
        {
          'id': uid(100),
          'key': 'facts',
          'owner': 'core',
          'version': 1,
          'relation': 'playground_fact',
          'resourceType': 'entry',
          'readAbility': 'read',
          'timeColumn': 'occurred',
          'knowledgeColumn': 'posted',
          'attributes': <String, Object?>{},
        },
      ],
      'dimensions': <Object?>[],
      'metrics': [
        {
          'id': uid(101),
          'key': 'total',
          'owner': 'core',
          'version': 1,
          'modelId': uid(100),
          'type': 'simple',
          'expression': {'op': 'sum', 'column': 'amount'},
          'grain': 'entry',
          'currencyRole': 'functional',
          'statutorySafe': false,
          'scopeSemantics': 'row_scoped',
          'rowScopedAllowed': false,
          'formatRole': 'money',
        },
      ],
    });
    final query = db.reporting(
      authz: pdp,
      clock: FixedClock(DateTime.fromMillisecondsSinceEpoch(100, isUtc: true)),
      ids: FixedUlidGenerator([
        Ulid.parse(uid(200)),
        Ulid.parse(uid(201)),
        Ulid.parse(uid(202)),
        Ulid.parse(uid(203)),
      ]),
    );
    return SemanticFixture._(db, directory, pdp, query);
  }

  Future<void> close() async {
    await db.close();
    await directory.delete(recursive: true);
  }
}
