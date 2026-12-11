import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import '../support/harness.dart' as base;
import 'support.dart';

final class VersionedModule extends SchemaModule {
  VersionedModule({required this.current});
  final bool current;
  @override
  String get key => 'test';
  @override
  Set<String> get prefixes => {'test_'};
  @override
  List<SchemaTable> get tables => current ? TestModule().tables : [];
  @override
  List<SchemaMigration> get migrations => current
      ? [
          SchemaMigration(
            schemaVersion: 2,
            moduleVersion: 1,
            changes: [CreateTable(TestModule().tables.single)],
          ),
        ]
      : [];
}

void main() {
  test('temporal declaration rejects wrong precision and incomplete keys', () {
    const policy = DdlPolicy();
    final good = TestModule().tables.single;
    for (final key in [
      <String>['unknown'],
      ['rule_key', 'rule_key'],
      ['valid_from'],
    ]) {
      expect(
        () => policy.validateTable(
          SchemaTable(name: good.name, columns: good.columns, temporalKey: key),
          {'test_'},
        ),
        throwsStateError,
      );
    }
    expect(
      () => policy.validateTable(
        SchemaTable(
          name: good.name,
          columns: [
            for (final column in good.columns)
              if (column.name == 'recorded_at')
                const SchemaColumn('recorded_at', StorageType.text)
              else
                column,
          ],
          temporalKey: good.temporalKey,
        ),
        {'test_'},
      ),
      throwsStateError,
    );
  });
  for (final postgres in [false, true]) {
    test(
      '${postgres ? 'pg' : 'sqlite'} forward CreateTable upgrade '
      'installs temporal guards',
      () async {
        final f = await (postgres
            ? base.Fixture.postgres()
            : base.Fixture.sqlite());
        try {
          await f.open(schema: [VersionedModule(current: false)]);
          final db = await f.open(
            schema: [VersionedModule(current: true)],
            version: 2,
          );
          final repo = db.temporal(
            codec: const Codec(),
            clock: TestClock(),
            ids: TestIds(),
          );
          final a = await repo.supersede(const Row());
          final b = await repo.supersede(const Row(), supersedes: [a.id]);
          expect((await repo.asOf(DateTime(2026, 2))).single.id, b.id);
          await expectLater(
            repo.supersede(const Row()),
            throwsA(isA<OverlapViolation>()),
          );
        } finally {
          await f.close();
        }
      },
    );
  }
}
