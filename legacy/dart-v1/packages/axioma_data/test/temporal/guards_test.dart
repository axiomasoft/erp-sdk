// These storage guard tests deliberately bypass repositories to attack SQL
// constraints. The exception applies only to this data-owned test file.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:convert';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_data/src/temporal/retry_on_busy.dart';
import 'package:drift/drift.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';
import 'support.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test(
    'busy retry restarts action, includes BUSY_SNAPSHOT, excludes domain '
    'errors',
    () async {
      for (final extended in [5, 517]) {
        var calls = 0;
        final value = await retryOnBusy(() async {
          if (++calls < 3) {
            throw sqlite.SqliteException(
              message: 'busy',
              extendedResultCode: extended,
            );
          }
          return 42;
        });
        expect(value, 42);
        expect(calls, 3);
      }
      var calls = 0;
      await expectLater(
        retryOnBusy(() async {
          calls++;
          throw const OverlapViolation('content');
        }),
        throwsA(isA<OverlapViolation>()),
      );
      expect(calls, 1);
    },
  );
  for (final postgres in [false, true]) {
    group(postgres ? 'pg' : 'sqlite', () {
      late Fixture f;
      setUp(() async {
        f = await Fixture.open(postgres: postgres);
      });
      tearDown(() => f.close());
      test(
        'late retire failure rolls back INSERT even when caught by outer '
        'transaction',
        () async {
          final a = await f.repo().supersede(const Row());
          final before = dump(await f.rows());
          if (postgres) {
            await f.baseFixture.raw(
              'CREATE FUNCTION fail_retire() RETURNS trigger '
              'LANGUAGE plpgsql AS '
              "'BEGIN RAISE EXCEPTION ''retire denied''; END'",
              null,
            );
            await f.baseFixture.raw(
              'CREATE TRIGGER reject_retire BEFORE UPDATE ON test_temporal '
              'FOR EACH ROW EXECUTE FUNCTION fail_retire()',
              null,
            );
          } else {
            await f.baseFixture.raw(
              'CREATE TRIGGER reject_retire BEFORE UPDATE ON test_temporal '
              "BEGIN SELECT RAISE(ABORT, 'retire denied'); END",
              null,
            );
          }
          await f.db.transaction(() async {
            await expectLater(
              f.repo().supersede(const Row(), supersedes: [a.id]),
              throwsA(anything),
            );
            expect(dump(await f.rows()), before);
            await f.repo().supersede(const Row(key: 'unrelated'));
          });
          expect(await f.rows(), hasLength(2));
        },
      );
      test(
        'EXPLAIN uses current and key-valid indexes; schema has no current '
        'UNIQUE',
        () async {
          final values = <String>[];
          for (var key = 0; key < 500; key++) {
            for (var interval = 0; interval < 20; interval++) {
              final from = day(interval * 2);
              final to = day(interval * 2 + 2);
              values.add(
                "('i_${key}_$interval','K$key','RU','$from','$to',1,'{}','{}')",
              );
            }
          }
          await f.baseFixture.raw(
            'INSERT INTO test_temporal '
            '(id,rule_key,jurisdiction_id,valid_from,valid_to,'
            'recorded_at,payload,ext) '
            'VALUES ${values.join(',')}',
            null,
          );
          await f.baseFixture.raw('ANALYZE test_temporal', null);
          const current =
              "SELECT * FROM test_temporal WHERE rule_key='K250' "
              "AND jurisdiction_id='RU' AND superseded_by_id IS NULL "
              "AND valid_from<='2026-01-15'";
          const history =
              "SELECT * FROM test_temporal WHERE rule_key='K250' "
              "AND jurisdiction_id='RU' AND valid_from<='2026-01-15'";
          if (postgres) {
            await f.db.transaction(() async {
              await f.db.customStatement('SET LOCAL enable_seqscan=off');
              for (final (sql, index) in [
                (current, 'test_temporal_current'),
                (history, 'test_temporal_key_valid'),
              ]) {
                final plan = await f.db
                    .customSelect('EXPLAIN (FORMAT JSON) $sql')
                    .get();
                expect(
                  jsonEncode(plan.map((r) => r.data).toList()),
                  contains(index),
                );
              }
            });
            final definitions = await f.baseFixture.raw(
              'SELECT pg_get_constraintdef(oid) AS ddl FROM pg_constraint '
              "WHERE conname='test_temporal_no_overlap'",
              null,
            );
            final ddl = definitions.single['ddl']! as String;
            expect(ddl, contains('EXCLUDE USING gist'));
            expect(ddl, contains('WHERE ((superseded_by_id IS NULL))'));
            expect(ddl, contains('DEFERRABLE'));
            final indexes = await f.baseFixture.raw(
              'SELECT indexdef FROM pg_indexes WHERE '
              "indexname='test_temporal_current'",
              null,
            );
            expect(indexes.single['indexdef'], isNot(contains('UNIQUE')));
          } else {
            for (final (sql, index) in [
              (current, 'test_temporal_current'),
              (history, 'test_temporal_key_valid'),
            ]) {
              final plan = await f.db
                  .customSelect('EXPLAIN QUERY PLAN $sql')
                  .get();
              expect(plan.map((r) => r.data['detail']).join(), contains(index));
            }
            final indexes = await f.db
                .customSelect("PRAGMA index_list('test_temporal')")
                .get();
            expect(
              indexes
                  .singleWhere((r) => r.data['name'] == 'test_temporal_current')
                  .data['unique'],
              0,
            );
          }
        },
      );
      if (postgres) {
        test(
          '23P01 maps inside supersede savepoint; outer transaction remains '
          'usable',
          () async {
            await f.repo().supersede(const Row());
            final before = dump(await f.rows());
            // An owner-installed corrupt trigger simulates a
            // guard-only conflict.
            await f.baseFixture.raw(
              'CREATE FUNCTION corrupt_key() RETURNS trigger '
              'LANGUAGE plpgsql AS '
              "'BEGIN NEW.rule_key := ''K''; RETURN NEW; END'",
              null,
            );
            await f.baseFixture.raw(
              'CREATE TRIGGER corrupt_key BEFORE INSERT ON test_temporal '
              'FOR EACH ROW EXECUTE FUNCTION corrupt_key()',
              null,
            );
            await f.db.transaction(() async {
              await expectLater(
                f.repo().supersede(const Row(key: 'otherwise_valid')),
                throwsA(
                  isA<OverlapViolation>().having(
                    (e) => e.cause,
                    'cause',
                    isA<pg.ServerException>(),
                  ),
                ),
              );
              expect(dump(await f.rows()), before);
              expect(
                await f.db
                    .customSelect('SELECT 42 AS alive')
                    .getSingle()
                    .then((r) => r.read<int>('alive')),
                42,
              );
            });
          },
        );
      }
    });
  }
}
