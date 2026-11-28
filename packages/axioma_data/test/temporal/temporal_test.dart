// Data-owned tests inspect temporal SQL guards and concurrent transactions.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_data/src/db/dialect/fnv1a.dart';
import 'package:drift/drift.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:test/test.dart';
import 'support.dart';

Future<void> goldens(Fixture f) async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:axioma_data/axioma_data.dart'),
  );
  final input =
      jsonDecode(
            File.fromUri(
              library!.resolve('../test/temporal/golden.json'),
            ).readAsStringSync(),
          )!
          as List;
  for (final raw in input) {
    final c = object(raw);
    final key = c['name']! as String;
    final ids = <String, String>{};
    for (final op in array(c['ops']).map(object)) {
      f.clock.tick = op['tick']! as int;
      final row = await f.repo().supersede(
        Row(
          key: key,
          zone: op['jurisdiction'] as String? ?? 'RU',
          validFrom: op['from']! as String,
          validTo: op['to'] as String?,
          payload: json(op['payload'] ?? {}),
          ext: json(op['ext'] ?? {}),
        ),
        supersedes: [
          for (final id in (op['supersedes'] as List? ?? [])) ids[id]!,
        ],
      );
      ids[op['id']! as String] = row.id;
    }
    for (final check in array(c['asOfChecks']).map(object)) {
      final rows = await f.repo().asOfKey(
        [key, check['jurisdiction'] ?? 'RU'],
        DateTime.parse(check['validAt']! as String),
        knowledgeAt: check['knowledgeAt'] == null
            ? null
            : instant(check['knowledgeAt']! as int),
      );
      expect(rows.map((r) => r.id), [
        for (final id in array(check['expectIds'])) ids[id]!,
      ]);
      if (check.containsKey('rate_nano')) {
        expect(parse(rows.single.payload)['rate_nano'], check['rate_nano']);
      }
    }
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test('FNV UTF8 golden signed int4', () {
    expect(fnv1a32('hello'), 0x4f9f2cab);
    expect(fnv1a32(''), 0x811c9dc5.toSigned(32));
    expect(fnv1a32('foobar'), 0xbf9cf968.toSigned(32));
  });
  for (final postgres in [false, true]) {
    group(postgres ? 'pg' : 'sqlite', () {
      late Fixture f;
      setUp(() async {
        f = await Fixture.open(postgres: postgres);
      });
      tearDown(() => f.close());
      test('portable SP-10 goldens unchanged', () => goldens(f));
      test(
        'contract errors, interval errors, and scope errors are atomic',
        () async {
          final r = f.repo();
          final a = await r.supersede(const Row());
          final before = dump(await f.rows());
          for (final value in [
            const Row(validFrom: '2026-02-30'),
            const Row(validFrom: '2026-1-01'),
            const Row(key: ''),
            const Row(supersededAt: 1),
            const Row(supersededById: 'x'),
            const Row(validTo: '9999-12-31'),
          ]) {
            await expectLater(r.supersede(value), throwsArgumentError);
          }
          await expectLater(
            r.supersede(const Row(), supersedes: [a.id, a.id]),
            throwsArgumentError,
          );
          await expectLater(
            r.supersede(const Row(key: 'other'), supersedes: [a.id]),
            throwsA(isA<SupersedeTargetNotActive>()),
          );
          await expectLater(
            r.supersede(const Row(validTo: '2026-01-01')),
            throwsA(isA<InvalidInterval>()),
          );
          await expectLater(
            r.supersede(const Row()),
            throwsA(isA<OverlapViolation>()),
          );
          expect(dump(await f.rows()), before);
        },
      );
      test(
        'frozen/backward clock; asOf ordering and calendar components',
        () async {
          final r = f.repo();
          final a = await r.supersede(const Row());
          f.clock.tick = 0;
          final b = await r.supersede(const Row(), supersedes: [a.id]);
          expect(b.recordedAt, a.recordedAt + 1);
          expect(
            (await f.rows()).firstWhere((r) => r.id == a.id).supersededAt,
            b.recordedAt,
          );
          expect((await r.asOf(DateTime(2026, 1, 1, 0, 30))).single.id, b.id);
          expect(
            (await r.asOf(
              DateTime(2026),
              knowledgeAt: instant(100),
            )).single.id,
            a.id,
          );
          expect(
            (await r.asOf(
              DateTime(2026),
              knowledgeAt: instant(101),
            )).single.id,
            b.id,
          );
        },
      );
      test(
        'S11 nested closure is atomic and rollback restores history',
        () async {
          final r = f.repo();
          final a = await r.supersede(const Row());
          final before = dump(await f.rows());
          await expectLater(
            f.db.transaction(() async {
              await r.supersede(
                const Row(validTo: '2026-02-01'),
                supersedes: [a.id],
              );
              await r.supersede(const Row(validFrom: '2026-01-31'));
            }),
            throwsA(isA<OverlapViolation>()),
          );
          expect(dump(await f.rows()), before);
          await f.db.transaction(() async {
            await r.supersede(
              const Row(validTo: '2026-02-01'),
              supersedes: [a.id],
            );
            expect(
              (await f.repo(other: true).asOf(DateTime(2026, 3))).single.id,
              a.id,
            );
            await r.supersede(const Row(validFrom: '2026-02-01'));
          });
          for (var d = 0; d < 90; d++) {
            expect(await r.asOf(DateTime.parse(day(d))), hasLength(1));
          }
        },
      );
      test(
        'late insert failure caught inside outer transaction leaves no '
        'partial writes',
        () async {
          final r = f.repo();
          final a = await r.supersede(const Row());
          final before = dump(await f.rows());
          // Reuse an existing identity to force a database
          // failure after validation.
          f.ids.counter = 0;
          await f.db.transaction(() async {
            await expectLater(
              r.supersede(const Row(), supersedes: [a.id]),
              throwsA(anything),
            );
            expect(dump(await f.rows()), before);
            f.ids.counter = 100;
            await r.supersede(const Row(key: 'after_failure'));
          });
          expect(await f.rows(), hasLength(2));
        },
      );
      test('S9 fifty conflicting pairs on independent connections', () async {
        for (var n = 0; n < 50; n++) {
          final row = Row(key: 'race_$n');
          final initial = await f.repo().supersede(row);
          Future<Object> write({required bool other}) async {
            try {
              return await f
                  .repo(other: other)
                  .supersede(row, supersedes: [initial.id]);
            } on TemporalWriteError catch (e) {
              return e;
            }
          }

          final results = await Future.wait([
            write(other: false),
            write(other: true),
          ]);
          expect(results.whereType<Row>(), hasLength(1));
          expect(results.whereType<SupersedeTargetNotActive>(), hasLength(1));
        }
      }, timeout: const Timeout(Duration(minutes: 2)));
      if (postgres) {
        test('PG placeholders and declarative guard/role checks', () async {
          await f.db.transaction(() async {
            await f.db
                .customSelect(
                  r'SELECT pg_advisory_xact_lock($1::int4,$2::int4)',
                  variables: [const Variable<int>(1), const Variable<int>(2)],
                )
                .get();
          });
          await expectLater(
            f.db
                .customSelect(
                  'SELECT pg_advisory_xact_lock(?, ?)',
                  variables: [const Variable<int>(1), const Variable<int>(2)],
                )
                .get(),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42601'),
            ),
          );
          await f.repo().supersede(const Row());
          await expectLater(
            f.db.customStatement(
              'INSERT INTO '
              'test_temporal(id,rule_key,jurisdiction_id,valid_from,'
              'recorded_at,payload,ext) '
              "VALUES ('raw','K','RU','2026-01-01',1,'{}','{}')",
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '23P01'),
            ),
          );
          for (final sql in [
            "UPDATE test_temporal SET payload='x'",
            'DELETE FROM test_temporal',
            'UPDATE test_temporal SET recorded_at=0',
          ]) {
            await expectLater(
              f.db.customStatement(sql),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'code',
                  '42501',
                ),
              ),
            );
          }
          final role =
              (await f.db
                      .customSelect(
                        'SELECT rolsuper,rolbypassrls FROM pg_roles WHERE '
                        'rolname=current_user',
                      )
                      .get())
                  .single
                  .data;
          expect(role, {'rolsuper': false, 'rolbypassrls': false});
        });
      }
    });
  }
}
