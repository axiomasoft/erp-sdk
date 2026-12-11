// Keep independently inspectable setup and mutation steps in security tests.
// ignore_for_file: cascade_invocations
import 'dart:math';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import '../support/harness.dart' as h;

String uid(int n) => n.toString().padLeft(26, '0');
final String modelId = uid(1000);
final String dimensionId = uid(2000);
final String totalId = uid(3000);
final orgA = h.orgA.value.toString();
final orgB = h.orgB.value.toString();

final class FactSchema extends SchemaModule {
  FactSchema({this.rows = 30, this.seed = 42});
  final int rows;
  final int seed;
  @override
  String get key => 'facts';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'fact_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'fact_entry',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('created_by', StorageType.text),
        const SchemaColumn('amount', StorageType.int64),
        const SchemaColumn('occurred', StorageType.int64),
        const SchemaColumn('posted', StorageType.int64),
        const SchemaColumn('bucket', StorageType.int64),
        const SchemaColumn('sequence', StorageType.int64),
        const SchemaColumn('currency', StorageType.text),
        const SchemaColumn('category_id', StorageType.text),
        const SchemaColumn('state', StorageType.text, nullable: true),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('fact_cover', [
          'org_id',
          'occurred',
          'created_by',
          'amount',
        ]),
        SchemaIndex('fact_sequence', ['org_id', 'sequence'], unique: true),
      ],
    ),
    SchemaTable(
      name: 'fact_category',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('label', StorageType.text),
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
  List<Map<String, Object?>> get facts {
    final random = Random(seed);
    return [
      for (var org = 0; org < 2; org++)
        for (var i = 0; i < rows; i++)
          {
            'id': uid(10000 + org * rows + i),
            'org_id': org == 0 ? orgA : orgB,
            'created_by': i.isEven ? 'alice' : 'bob',
            'amount': random.nextInt(100000) - 10000,
            'occurred': i,
            'posted': i < rows - 1 ? 10 : 200,
            'bucket': i ~/ 10,
            'sequence': i + 1,
            'currency': i.isEven ? 'RUB' : 'USD',
            'category_id': uid(9000 + org * 2 + i % 2),
            'state': i % 3 == 0 ? null : 'posted',
          },
    ];
  }

  @override
  List<SchemaSeed> get seeds => [
    for (var org = 0; org < 2; org++)
      for (var i = 0; i < 2; i++)
        SchemaSeed('fact_category', {
          'id': uid(9000 + org * 2 + i),
          'org_id': org == 0 ? orgA : orgB,
          'label': i == 0 ? 'A' : 'B',
        }),
    for (final row in facts) SchemaSeed('fact_entry', row),
  ];
}

Map<String, Object?> metric(
  String key,
  int id, {
  String type = 'simple',
  Map<String, Object?>? expression,
  Map<String, Object?> extra = const {},
}) => {
  'id': uid(id),
  'key': key,
  'owner': 'core',
  'version': 1,
  'modelId': modelId,
  'type': type,
  'expression': expression ?? {'op': 'sum', 'column': 'amount'},
  'grain': 'entry',
  'currencyRole': 'functional',
  'statutorySafe': false,
  'scopeSemantics': 'row_scoped',
  'rowScopedAllowed': false,
  'formatRole': 'money',
  ...extra,
};
Map<String, Object?> bundle() => {
  'models': [
    {
      'id': modelId,
      'key': 'journal',
      'owner': 'core',
      'version': 1,
      'relation': 'fact_entry',
      'resourceType': 'entry',
      'readAbility': 'entry.read',
      'timeColumn': 'occurred',
      'knowledgeColumn': 'posted',
      'defaultGrouping': ['currency'],
      'attributes': {
        'resource.created_by': 'created_by',
        'resource.amount_minor': 'amount',
        'resource.state': 'state',
      },
      'joins': [
        {
          'targetModel': uid(1001),
          'localColumn': 'category_id',
          'targetColumn': 'id',
        },
      ],
    },
    {
      'id': uid(1001),
      'key': 'category',
      'owner': 'core',
      'version': 1,
      'relation': 'fact_category',
      'resourceType': 'category',
      'readAbility': 'category.read',
      'attributes': <String, Object?>{},
    },
  ],
  'dimensions': [
    for (final (key, col, kind, type, index, model) in [
      ('bucket', 'bucket', 'time', 'int64', 0, modelId),
      ('currency', 'currency', 'categorical', 'text', 1, modelId),
      ('category', 'label', 'categorical', 'text', 2, uid(1001)),
      ('creator', 'created_by', 'categorical', 'text', 3, modelId),
    ])
      {
        'id': uid(2000 + index),
        'key': key,
        'owner': 'core',
        'version': 1,
        'modelId': model,
        'column': col,
        'kind': kind,
        'dataType': type,
      },
  ],
  'metrics': [
    metric('total', 3000),
    metric('count', 3001, expression: {'op': 'count'}),
    metric(
      'average',
      3002,
      type: 'ratio',
      expression: {},
      extra: {
        'numerator': uid(3000),
        'denominator': uid(3001),
        'formatRole': 'quantity',
      },
    ),
    metric(
      'doubled',
      3003,
      type: 'derived',
      expression: {'op': 'add', 'left': uid(3000), 'right': uid(3000)},
    ),
    metric(
      'running',
      3004,
      type: 'cumulative',
      extra: {
        'window': {'dimension': 'bucket', 'preceding': null},
      },
    ),
    metric('org_total', 3005, extra: {'scopeSemantics': 'org_wide'}),
    metric(
      'opt_total',
      3006,
      extra: {'scopeSemantics': 'org_wide', 'rowScopedAllowed': true},
    ),
    metric('masked', 3007, extra: {'valueAbility': 'entry.amount.read'}),
    metric('transaction_total', 3008, extra: {'currencyRole': 'transaction'}),
  ],
};
Pdp pdp({int Function()? clock}) {
  var refs = 0;
  final p = Pdp(
    [
      const Ability('entry.read', 'entry'),
      const Ability('category.read', 'category'),
      const Ability('entry.amount.read', 'entry'),
    ],
    clock: clock ?? () => 100,
    newRef: () => 'query-${++refs}',
  );
  p.putRole(
    Role('owner', {
      'entry.read': [],
      'category.read': [],
      'entry.amount.read': [],
    }),
  );
  p.putRole(
    Role('employee', {
      'entry.read': [
        const Binary('eq', Attr('resource.created_by'), Attr('subject.id')),
      ],
      'category.read': [],
    }),
  );
  for (final org in [orgA, orgB]) {
    p.putSubject(Subject('alice', org, const ['employee']));
    p.putSubject(Subject('boss', org, const ['owner']));
  }
  return p;
}

ActorContext actor({
  String user = 'alice',
  String? org,
  String channel = 'ui',
}) => ActorContext(
  Subject(user, org ?? orgA, const []),
  AuthzContext(channel: channel),
);
SemanticRequest request({
  List<String> metrics = const ['total'],
  List<String> group = const [],
  int asOf = 100,
  List<Map<String, Object?>> filters = const [],
  Map<String, String> versions = const {},
  String currencyRole = 'functional',
}) => SemanticRequest.fromJson({
  'metrics': metrics,
  'groupBy': group,
  'filters': filters,
  'timeRange': [0, 1000000],
  'asOf': asOf,
  'versions': versions,
  'currencyRole': currencyRole,
});
