import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../support/harness.dart' as base;
import 'support.dart' show TestClock, TestIds;

final class TenantModule extends SchemaModule {
  @override
  String get key => 'temporal_fixture';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'test_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'test_tenant',
      tenant: true,
      columns: [
        ...temporalColumns,
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('key', StorageType.text),
        const SchemaColumn('year', StorageType.int64),
      ],
      temporalKey: ['org_id', 'key', 'year'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
    ),
  ];
}

final class TenantRow implements TemporalRow {
  TenantRow(OrgId org)
    : data = {'org_id': org.value.toString(), 'key': 'shared', 'year': 2026};
  TenantRow.decode(this.data);
  final Map<String, Object?> data;
  @override
  String get id => data['id'] as String? ?? '';
  @override
  String get validFrom => data['valid_from'] as String? ?? '2026-01-01';
  @override
  String? get validTo => data['valid_to'] as String?;
  @override
  int get recordedAt => data['recorded_at'] as int? ?? 0;
  @override
  String? get supersededById => data['superseded_by_id'] as String?;
  @override
  int? get supersededAt => data['superseded_at'] as int?;
}

final class TenantCodec implements TemporalCodec<TenantRow> {
  @override
  String get tableName => 'test_tenant';
  @override
  Map<String, Object?> encode(TenantRow row) => {
    for (final key in ['org_id', 'key', 'year']) key: row.data[key],
  };
  @override
  TenantRow decode(Map<String, Object?> values) => TenantRow.decode(values);
}

void main() {
  for (final postgres in [false, true]) {
    test(
      '${postgres ? 'pg' : 'sqlite'} public facade enforces org scope with '
      'composite integer key',
      () async {
        final f = await (postgres
            ? base.Fixture.postgres()
            : base.Fixture.sqlite());
        try {
          final db = await f.open(
            schema: base.modules(extra: [TenantModule()]),
          );
          final clock = TestClock();
          final ids = TestIds();
          final codec = TenantCodec();
          final a = db.temporal(
            codec: codec,
            clock: clock,
            ids: ids,
            orgId: base.orgA,
          );
          final b = db.temporal(
            codec: codec,
            clock: clock,
            ids: ids,
            orgId: base.orgB,
          );
          expect(
            () => db.temporal(codec: codec, clock: clock, ids: ids),
            throwsArgumentError,
          );
          final va = await a.supersede(TenantRow(base.orgA));
          final vb = await b.supersede(TenantRow(base.orgB));
          await expectLater(
            a.supersede(TenantRow(base.orgB)),
            throwsArgumentError,
          );
          await expectLater(
            a.supersede(TenantRow(base.orgA), supersedes: [vb.id]),
            throwsA(isA<SupersedeTargetNotActive>()),
          );
          expect((await a.asOf(DateTime(2026, 2))).single.id, va.id);
          expect((await b.asOf(DateTime(2026, 2))).single.id, vb.id);
          await db.transaction(() async {
            await a.supersede(TenantRow(base.orgA), supersedes: [va.id]);
          });
          if (postgres) {
            final visible = await f.raw(
              'SELECT id FROM test_tenant',
              base.orgA,
            );
            expect(visible.any((r) => r['id'] == vb.id), isFalse);
          }
        } finally {
          await f.close();
        }
      },
    );
  }
}
