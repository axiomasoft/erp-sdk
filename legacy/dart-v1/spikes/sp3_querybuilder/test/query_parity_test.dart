import 'dart:convert';
import 'package:drift/drift.dart' hide isNull;
import 'package:sp3_querybuilder/query_builder.dart';
import 'package:sp3_querybuilder/src/data/database.dart';
import 'package:test/test.dart';
import 'support/databases.dart';

const id1 = '01ARZ3NDEKTSV4RRFFQ69G5FA1';
const id2 = '01ARZ3NDEKTSV4RRFFQ69G5FA2';
const id3 = '01ARZ3NDEKTSV4RRFFQ69G5FA3';
const id4 = '01ARZ3NDEKTSV4RRFFQ69G5FA4';
const bigMinor = 9007199254740993;

Future<void> seed(QueryDatabase db) async {
  await db.batch((b) {
    b.insertAll(db.accounts, [
      AccountsCompanion.insert(orgId: 'a', id: 'account', label: 'A account'),
      AccountsCompanion.insert(orgId: 'b', id: 'account', label: 'B account'),
    ]);
    for (final row in [
      (id1, 'Alpha', 101, 1, true),
      (id2, 'ФИРМА', -5, null, false),
      (id3, '100%_Literal', 101, 1, true),
      (id4, 'ALPHA', bigMinor, 2, true),
    ]) {
      b.insert(
        db.orders,
        OrdersCompanion.insert(
          orgId: 'a',
          id: row.$1,
          accountId: 'account',
          name: row.$2,
          nameNorm: normalizeName(row.$2),
          amountMinor: row.$3,
          createdAtEpoch: 1700000000000,
          priority: Value(row.$4),
          active: row.$5,
        ),
      );
    }
    b.insert(
      db.orders,
      OrdersCompanion.insert(
        orgId: 'b',
        id: id1,
        accountId: 'account',
        name: 'other Alpha',
        nameNorm: 'other alpha',
        amountMinor: 999,
        createdAtEpoch: 0,
        active: true,
      ),
    );
  });
}

const full = OrderQuery(select: OrderField.values, joinAccount: true);

Future<String> transcript(QueryBuilder builder) async {
  final total = await builder.totals('a');
  return jsonEncode({
    'full': await builder.run('a', full),
    'ascii': await builder.run(
      'a',
      const OrderQuery(where: [NameContains('aLPHa')]),
    ),
    'cyrillic': await builder.run(
      'a',
      const OrderQuery(where: [NameContains('фирма')]),
    ),
    'literal': await builder.run(
      'a',
      const OrderQuery(where: [NameContains('%_')]),
    ),
    'boolean': await builder.run(
      'a',
      const OrderQuery(where: [ActiveEquals(false)]),
    ),
    'page': await builder.run('a', const OrderQuery(limit: 2, offset: 1)),
    'total': {'sumMinor': total.sumMinor, 'count': total.count},
    'empty': await builder.run('missing', full),
  });
}

void main() {
  for (final dialect in ['sqlite', 'postgres']) {
    group(dialect, () {
      late TestDatabase fixture;
      late QueryBuilder builder;
      setUp(() async {
        fixture = await (dialect == 'sqlite'
            ? TestDatabase.sqlite()
            : TestDatabase.postgres());
        await seed(fixture.db);
        builder = QueryBuilder(fixture.db);
      });
      tearDown(() => fixture.close());

      test(
        'projection/join, nullable ordering, ULID ties and exact values',
        () async {
          final rows = await builder.run('a', full);
          expect(rows.map((r) => r['id']), [id1, id3, id4, id2]);
          expect(rows.map((r) => r['accountLabel']), everyElement('A account'));
          expect(rows[2]['amountMinor'], bigMinor);
          expect(rows[3]['priority'], isNull);
          expect(rows[3]['active'], false);
          expect(rows[0]['createdAtEpoch'], 1700000000000);
          expect(
            (await builder.run('b', full)).single['accountLabel'],
            'B account',
          );
        },
      );

      test('AND filters and bound parameters, no SQL injection', () async {
        final rows = await builder.run(
          'a',
          const OrderQuery(
            where: [
              NameContains('alpha'),
              AmountAtLeast(102),
              ActiveEquals(true),
            ],
          ),
        );
        expect(rows, [
          {'id': id4, 'amountMinor': bigMinor},
        ]);
        expect(
          await builder.run(
            'a',
            const OrderQuery(where: [IdEquals("' OR 1=1 --")]),
          ),
          isEmpty,
        );
        expect(await builder.run("a' OR 1=1 --", full), isEmpty);
      });

      test(
        'normalized ASCII/Cyrillic and literal LIKE metacharacters',
        () async {
          expect(
            (await builder.run(
              'a',
              const OrderQuery(where: [NameContains('aLPHa')]),
            )).map((r) => r['id']),
            [id1, id4],
          );
          expect(
            (await builder.run(
              'a',
              const OrderQuery(where: [NameContains('фирма')]),
            )).single['id'],
            id2,
          );
          expect(
            (await builder.run(
              'a',
              const OrderQuery(where: [NameContains('%_')]),
            )).single['id'],
            id3,
          );
        },
      );

      test('deterministic pagination and projection without a join', () async {
        expect(
          await builder.run(
            'a',
            const OrderQuery(select: [OrderField.id], limit: 2, offset: 1),
          ),
          [
            {'id': id3},
            {'id': id4},
          ],
        );
        expect(await builder.run('missing', full), isEmpty);
      });

      test('reject invalid projection, scope and pagination', () async {
        for (final request in [
          const OrderQuery(select: []),
          const OrderQuery(select: [OrderField.id, OrderField.id]),
          const OrderQuery(select: [OrderField.accountLabel]),
          const OrderQuery(limit: 0),
          const OrderQuery(offset: -1),
        ]) {
          await expectLater(builder.run('a', request), throwsArgumentError);
        }
        await expectLater(builder.run('', full), throwsArgumentError);
      });

      test(
        'exact SUM bigint and rational average, including empty set',
        () async {
          expect(await builder.totals('a'), (
            sumMinor: bigMinor + 197,
            count: 4,
          ));
          expect(await builder.totals('b'), (sumMinor: 999, count: 1));
          expect(await builder.totals('missing'), (sumMinor: null, count: 0));
        },
      );

      test('foreign key enforcement is active', () async {
        await expectLater(
          fixture.db
              .into(fixture.db.orders)
              .insert(
                OrdersCompanion.insert(
                  orgId: 'a',
                  id: 'bad',
                  accountId: 'missing',
                  name: 'bad',
                  nameNorm: 'bad',
                  amountMinor: 1,
                  createdAtEpoch: 0,
                  active: true,
                ),
              ),
          throwsA(isA<Exception>()),
        );
      });

      test('record raw SUM/AVG and Cyrillic lower dialect behavior', () async {
        // Diagnostic SQL only, outside the DSL compiler and money API.
        final db = fixture.db;
        final aggregate =
            (await db
                    .customSelect(
                      "SELECT SUM(amount_minor) AS total, AVG(amount_minor) AS average "
                      "FROM orders WHERE org_id = 'a'",
                    )
                    .getSingle())
                .data;
        final folded =
            (await db
                    .customSelect("SELECT lower('ФИРМА') AS folded")
                    .getSingle())
                .read<String>('folded');
        print(
          '$dialect raw SUM=${aggregate['total']} '
          '(${aggregate['total'].runtimeType}), '
          'AVG=${aggregate['average']} (${aggregate['average'].runtimeType}), '
          'lower=$folded',
        );
        expect(aggregate['total'].toString(), (bigMinor + 197).toString());
        expect(folded, dialect == 'sqlite' ? 'ФИРМА' : 'фирма');
      });
    });
  }

  test('shared golden and byte-for-byte SQLite/PostgreSQL transcript', () async {
    final sqlite = await TestDatabase.sqlite();
    late String actual;
    try {
      await seed(sqlite.db);
      actual = await transcript(QueryBuilder(sqlite.db));
    } finally {
      await sqlite.close();
    }
    final postgres = await TestDatabase.postgres();
    addTearDown(postgres.close);
    await seed(postgres.db);
    expect(await transcript(QueryBuilder(postgres.db)), actual);
    // A common expected value prevents equal-but-wrong dialect implementations.
    final result = jsonDecode(actual) as Map<String, dynamic>;
    expect(result['total'], {'sumMinor': bigMinor + 197, 'count': 4});
    expect(result['boolean'], [
      {'id': id2, 'amountMinor': -5},
    ]);
    expect(result['literal'], [
      {'id': id3, 'amountMinor': 101},
    ]);
  });
}
