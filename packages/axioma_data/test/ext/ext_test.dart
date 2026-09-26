import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

void main() {
  for (final postgres in [false, true]) {
    group(postgres ? 'ext PG' : 'ext SQLite', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late ExtFieldRegistry global;
      late ExtFieldRegistry registry;
      late TestClock clock;
      final date = DateTime.utc(2026, 9, 26);
      final index = ExtIndex(
        entity: 'party_party',
        owner: 'plg_demo',
        fieldKey: 'amount',
        type: ExtValueType.money,
      );
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open(
          schema: [
            for (final m in h.modules())
              if (m.key == 'core')
                const ExtIndexGenerator().apply(m, [index])
              else
                m,
          ],
        );
        clock = TestClock();
        final ids = TestIds();
        global = db.extFields(clock: clock, ids: ids);
        registry = db.extFields(clock: clock, ids: ids, orgId: h.orgA);
      });
      tearDown(() => fixture.close());
      ExtFieldDefinition declaration({
        Map<String, String> labels = const {'ru': 'Сумма'},
      }) => ExtFieldDefinition(
        entity: 'party_party',
        owner: 'plg_demo',
        fieldKey: 'amount',
        type: ExtValueType.money,
        indexed: true,
        labels: labels,
      );

      test(
        'version fingerprint, global/user visibility and historical replay',
        () async {
          final initial = await registry.schemaFingerprint(date);
          final initialVersion = await registry.aiToolSchemaVersion();
          final first = await global.declare(declaration());
          final changed = await registry.schemaFingerprint(date);
          expect(changed, isNot(initial));
          expect(await registry.aiToolSchemaVersion(), initialVersion + 1);
          await global.declare(
            declaration(labels: {'ru': 'Новая сумма'}),
            supersedes: [first.id],
          );
          expect(await registry.schemaFingerprint(date), isNot(changed));
          expect(await registry.aiToolSchemaVersion(), initialVersion + 2);
          expect(
            (await registry.asOf(
              date,
              knowledgeAt: DateTime.fromMicrosecondsSinceEpoch(
                first.recordedAt,
                isUtc: true,
              ),
            )).single.labels['ru'],
            'Сумма',
          );
          await registry.declare(
            ExtFieldDefinition(
              entity: 'party_party',
              owner: 'user',
              fieldKey: 'flag',
              type: ExtValueType.bool,
              orgId: h.orgA,
              labels: {'ru': 'Флаг'},
            ),
          );
          expect(await registry.asOf(date), hasLength(2));
          final other = db.extFields(
            clock: TestClock(),
            ids: TestIds(),
            orgId: h.orgB,
          );
          expect(await other.asOf(date), hasLength(1));
          expect(() => registry.declare(declaration()), throwsArgumentError);
          final beforeRestart = await registry.schemaFingerprint(date);
          await fixture.db!.close();
          db = await fixture.open(
            schema: [
              for (final m in h.modules())
                if (m.key == 'core')
                  const ExtIndexGenerator().apply(m, [index])
                else
                  m,
            ],
          );
          expect(
            await db
                .extFields(clock: TestClock(), ids: TestIds(), orgId: h.orgA)
                .schemaFingerprint(date),
            beforeRestart,
          );
        },
      );

      test(
        'replacement owns creation metadata even when reusing a read row',
        () async {
          final first = await global.declare(declaration());
          clock.tick += 100;
          final replacement = await global.declare(
            first,
            supersedes: [first.id],
          );
          expect(replacement.id, isNot(first.id));
          expect(replacement.createdAt, greaterThan(first.createdAt));
        },
      );

      test('typed value writes, indexed query and tenant isolation', () async {
        await global.declare(declaration());
        final party = h.id(80);
        final result = await db
            .forOrganization(h.orgA)
            .parties
            .create(
              id: party,
              kind: 'company',
              name: 'Party',
              createdAtEpoch: 0,
            );
        expect(result.isOk, isTrue);
        await registry.write(
          entity: 'party_party',
          id: party,
          values: {
            'plg_demo': {'amount': -123},
          },
          date: date,
        );
        final read = await db.forOrganization(h.orgA).parties.get(party);
        expect(read.valueOrNull!.extension, {
          'plg_demo': {'amount': -123},
        });
        expect(
          await registry.matching(
            entity: 'party_party',
            owner: 'plg_demo',
            fieldKey: 'amount',
            value: -123,
            date: date,
            pagination: Pagination(),
          ),
          [party.toString()],
        );
        final other = db.extFields(
          clock: TestClock(),
          ids: TestIds(),
          orgId: h.orgB,
        );
        expect(
          await other.matching(
            entity: 'party_party',
            owner: 'plg_demo',
            fieldKey: 'amount',
            value: -123,
            date: date,
            pagination: Pagination(),
          ),
          isEmpty,
        );
        await expectLater(
          other.write(
            entity: 'party_party',
            id: party,
            values: {
              'plg_demo': {'amount': 99},
            },
            date: date,
          ),
          throwsStateError,
        );
        await expectLater(
          registry.write(
            entity: 'party_party',
            id: party,
            values: {
              'plg_demo': {'amount': 1.2},
            },
            date: date,
          ),
          throwsArgumentError,
        );
        await expectLater(
          registry.validate('party_party', {
            'plg_demo': {'unknown': 3},
          }, date),
          throwsArgumentError,
        );
        expect(
          () => registry.declare(
            ExtFieldDefinition(
              entity: 'party_party',
              owner: 'user',
              orgId: h.orgA,
              fieldKey: 'not_deployed',
              type: ExtValueType.text,
              indexed: true,
              labels: {'ru': 'Нет'},
            ),
          ),
          throwsStateError,
        );
      });

      test('EXPLAIN uses the deployed ext index over 6000 rows', () async {
        await fixture.raw(
          'WITH RECURSIVE nums(n) AS (SELECT 1 UNION ALL '
          'SELECT n+1 FROM nums WHERE n<6000) '
          'INSERT INTO party_party '
          '(id,created_at,org_id,kind,name,name_sort_key,ext,is_active) '
          "SELECT 'seed_' || CAST(n AS TEXT),0,'${h.orgA.value}', "
          "'company','Seed','seed', "
          "'{\"plg_demo\":{\"amount\":' || CAST(n AS TEXT) "
          "|| '}}',true FROM nums",
          null,
        );
        await fixture.raw('ANALYZE', null);
        final expression = '"${index.columnName}"';
        final plan = await fixture.raw(
          '${postgres ? 'EXPLAIN' : 'EXPLAIN QUERY PLAN'} '
          'SELECT id FROM party_party WHERE $expression = 5000 '
          "AND org_id = '${h.orgA.value}'",
          h.orgA,
        );
        expect(plan.toString(), contains(index.indexName));
        if (!postgres) {
          final info = await fixture.raw(
            'PRAGMA table_xinfo(party_party)',
            null,
          );
          expect(
            info.singleWhere((r) => r['name'] == index.columnName)['hidden'],
            3,
          );
        }
      });
    });
  }
}
