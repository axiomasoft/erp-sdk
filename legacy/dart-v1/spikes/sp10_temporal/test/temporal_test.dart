import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:kiri_check/kiri_check.dart' as kiri;
import 'package:postgres/postgres.dart' as pg;
import 'package:sp10_temporal/src/database.dart';
import 'package:sp10_temporal/src/fnv1a.dart';
import 'package:sp10_temporal/temporal.dart';
import 'package:test/test.dart';
import 'package:ulid/ulid.dart';
import 'support/databases.dart';

const epoch = 1700000000000000;
DateTime instant(int tick) =>
    DateTime.fromMicrosecondsSinceEpoch(epoch + tick, isUtc: true);
String date(int day) => DateTime.utc(
  2026,
  1,
  1,
).add(Duration(days: day)).toIso8601String().substring(0, 10);
String id(int n) => Ulid.parse(n.toRadixString(16).padLeft(32, '0')).toString();
TemporalRow version({
  String key = 'K',
  String jurisdiction = 'RU',
  String from = '2026-01-01',
  String? to,
  String ext = '{}',
}) => TemporalRow(
  ruleKey: key,
  jurisdictionId: jurisdiction,
  validFrom: from,
  validTo: to,
  ext: ext,
);

Future<List<TemporalRow>> rows(TemporalDatabase db) async {
  final result = (await db.query(
    'SELECT * FROM sp_temporal_rule',
  )).map(TemporalRow.fromMap).toList();
  // Explicit canonical code-unit order: PG locale collation is not SQLite BINARY.
  result.sort((a, b) {
    var comparison = a.ruleKey.compareTo(b.ruleKey);
    if (comparison == 0)
      comparison = a.jurisdictionId.compareTo(b.jurisdictionId);
    if (comparison == 0) comparison = a.recordedAt.compareTo(b.recordedAt);
    return comparison;
  });
  return result;
}

String dump(List<TemporalRow> rows) =>
    canonicalJson(rows.map((r) => r.toMap()).toList());

/// Independent oracle: enumerate covered days, not the repository's overlap
/// expression. Dates outside the generator's range are covered by goldens.
void assertInvariants(List<TemporalRow> all) {
  final active = all.where((r) => r.supersededById == null).toList();
  for (var day = -15; day <= 60; day++) {
    final covered = <String>{};
    final when = DateTime.parse(date(day));
    for (final row in active) {
      if (!when.isBefore(DateTime.parse(row.validFrom)) &&
          (row.validTo == null ||
              when.isBefore(DateTime.parse(row.validTo!)))) {
        expect(
          covered.add('${row.ruleKey}/${row.jurisdictionId}'),
          isTrue,
          reason: 'non-overlap at ${date(day)}',
        );
      }
    }
  }
  final byId = {for (final row in all) row.id: row};
  for (final row in all) {
    var cursor = row;
    final seen = <String>{};
    while (cursor.supersededById != null) {
      expect(seen.add(cursor.id), isTrue, reason: 'acyclic');
      final next = byId[cursor.supersededById]!;
      expect(next.recordedAt, greaterThan(cursor.recordedAt));
      expect(cursor.supersededAt, next.recordedAt);
      cursor = next;
    }
  }
}

Future<Map<String, Object?>> propertyRun(
  TemporalDatabase db,
  int seed, {
  List<int>? commands,
}) async {
  final stream = Random(seed);
  var counter = seed * 1000;
  var accepted = 0, rejected = 0;
  final outcomes = <String>[];
  for (var op = 0; op < (commands?.length ?? 120); op++) {
    final random = commands == null ? stream : Random(commands[op]);
    final key = 's${seed}_k${random.nextInt(4)}';
    final jurisdiction = 'RU-${random.nextInt(3)}';
    final repository = DriftTemporalRepository(
      db,
      key,
      jurisdiction,
      newId: () => id(++counter),
    );
    final before = await rows(db);
    final active = before
        .where(
          (r) =>
              r.ruleKey == key &&
              r.jurisdictionId == jurisdiction &&
              r.supersededById == null,
        )
        .toList();
    final replace = active.isNotEmpty && random.nextBool();
    final start = random.nextInt(45) - 10;
    final end = random.nextInt(4) == 0
        ? null
        : date(start + 1 + random.nextInt(15));
    try {
      // Frozen and backwards clocks; repository must still advance logical time.
      await withClock(
        Clock.fixed(instant(100 - op)),
        () => repository.supersede(
          version(
            key: key,
            jurisdiction: jurisdiction,
            from: date(start),
            to: end,
            ext: canonicalJson({
              'plg_x': {'field': op.isEven ? 22 : '22'},
            }),
          ),
          supersedes: replace ? active.map((r) => r.id).toList() : [],
        ),
      );
      accepted++;
      outcomes.add('accepted');
    } on OverlapViolation {
      rejected++;
      outcomes.add('overlap');
      expect(dump(await rows(db)), dump(before), reason: 'rejection is atomic');
    }
    final after = await rows(db);
    assertInvariants(after);
    for (final old in before) {
      final current = after.singleWhere((r) => r.id == old.id);
      final oldMap = old.toMap()
        ..remove('superseded_by_id')
        ..remove('superseded_at');
      final currentMap = current.toMap()
        ..remove('superseded_by_id')
        ..remove('superseded_at');
      expect(currentMap, oldMap, reason: 'append-only historical content');
    }
    // Check current == knowledge-now using a K beyond the logical watermark.
    final day = DateTime.parse(date(random.nextInt(60) - 10));
    final actual = await repository.asOfKey(day);
    expect(actual.length, lessThanOrEqualTo(1));
    expect(dump(await repository.asOfKey(day)), dump(actual));
    expect(
      dump(await repository.asOfKey(day, knowledgeAt: instant(10000))),
      dump(actual),
    );
  }
  if (commands == null) {
    expect(accepted, greaterThan(20));
    expect(rejected, greaterThan(0));
  }
  final extRows = await db.query(
    'SELECT id, ${db.extExpression} AS value '
    'FROM sp_temporal_rule WHERE ${db.extExpression} = ${db.param(1)} ORDER BY id',
    [const Variable('22')],
  );
  return {
    'seed': seed,
    'accepted': accepted,
    'rejected': rejected,
    'outcomes': outcomes,
    'rows': jsonDecode(dump(await rows(db))),
    'ext': extRows,
  };
}

Future<Map<String, Object?>> goldenRun(TemporalDatabase db) async {
  final vectors =
      jsonDecode(await File('golden/sp10.cases.json').readAsString()) as List;
  var counter = 900000000;
  final transcript = <Object?>[];
  for (final vector in vectors.cast<Map<String, dynamic>>()) {
    final key = vector['name'] as String;
    final aliases = <String, String>{};
    for (final op in (vector['ops'] as List).cast<Map<String, dynamic>>()) {
      final jurisdiction = op['jurisdiction'] as String? ?? 'RU';
      final repo = DriftTemporalRepository(
        db,
        key,
        jurisdiction,
        newId: () => id(++counter),
      );
      final row = await withClock(
        Clock.fixed(instant(op['tick'] as int)),
        () => repo.supersede(
          TemporalRow(
            ruleKey: key,
            jurisdictionId: jurisdiction,
            validFrom: op['from'] as String,
            validTo: op['to'] as String?,
            payload: canonicalJson(op['payload'] ?? {}),
            ext: canonicalJson(op['ext'] ?? {}),
          ),
          supersedes: (op['supersedes'] as List? ?? [])
              .map((alias) => aliases[alias]!)
              .toList(),
        ),
      );
      aliases[op['id'] as String] = row.id;
    }
    for (final check
        in (vector['asOfChecks'] as List).cast<Map<String, dynamic>>()) {
      final repo = DriftTemporalRepository(
        db,
        key,
        check['jurisdiction'] as String? ?? 'RU',
      );
      final selected = await repo.asOfKey(
        DateTime.parse(check['validAt'] as String),
        knowledgeAt: check['knowledgeAt'] == null
            ? null
            : instant(check['knowledgeAt'] as int),
      );
      expect(
        selected.map((r) => r.id),
        (check['expectIds'] as List).map((alias) => aliases[alias]),
        reason: key,
      );
      if (check.containsKey('rate_nano')) {
        expect(
          jsonDecode(selected.single.payload)['rate_nano'],
          check['rate_nano'],
        );
      }
      transcript.add({
        'case': key,
        'check': check,
        'rows': jsonDecode(dump(selected)),
      });
    }
  }
  return {'checks': transcript, 'rows': jsonDecode(dump(await rows(db)))};
}

void main() {
  // Every fixture deliberately owns separate executors/connections.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test('FNV-1a lock identity is stable signed int4', () {
    expect(fnv1a32('hello'), 0x4f9f2cab);
    expect(fnv1a32(''), 0x811c9dc5.toSigned(32));
  });
  for (final postgres in [false, true]) {
    final dialect = postgres ? 'pg' : 'sqlite';
    kiri.property('$dialect O-1 kiri_check shrinkable operation sequences', () {
      kiri.forAll(
        kiri.list(
          kiri.integer(min: 0, max: 2147483647),
          minLength: 50,
          maxLength: 200,
        ),
        (commands) async {
          final fixture = await Fixture.open(postgres);
          try {
            await propertyRun(fixture.db, 241010, commands: commands);
          } finally {
            await fixture.close();
          }
        },
        seed: 241010,
        maxExamples: 4,
      );
    });
    group(dialect, () {
      late Fixture fixture;
      setUp(() async {
        fixture = await Fixture.open(postgres);
      });
      tearDown(() => fixture.close());

      test('public asOf returns all keys and jurisdictions', () async {
        final a = DriftTemporalRepository(fixture.db, 'A', 'RU');
        final b = DriftTemporalRepository(fixture.db, 'B', 'RU-73');
        await withClock(Clock.fixed(instant(0)), () async {
          await a.supersede(version(key: 'A'));
          await b.supersede(version(key: 'B', jurisdiction: 'RU-73'));
        });
        final slice = await a.asOf(DateTime.utc(2026, 2, 1));
        expect(slice.map((r) => r.ruleKey).toSet(), {'A', 'B'});
        expect(
          (await a.asOf(
            DateTime.utc(2026, 2, 1),
            knowledgeAt: instant(0),
          )).map((r) => r.ruleKey).toSet(),
          {'A', 'B'},
        );
        expect(
          await a.asOf(DateTime.utc(2026, 2, 1), knowledgeAt: instant(-1)),
          isEmpty,
        );
      });

      test('O-3/O-4/O-10 portable goldens and historical replay', () async {
        await goldenRun(fixture.db);
      });

      test(
        'O-1/O-5/O-6 seeded non-overlap, rollback, time and chain properties',
        () async {
          for (final seed in [240910, 240911, 240912]) {
            final result = await propertyRun(fixture.db, seed);
            print(
              '$dialect seed=$seed accepted=${result['accepted']} rejected=${result['rejected']}',
            );
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );

      test(
        'O-2 concurrent insert and supersede on independent connections',
        () async {
          for (var attempt = 0; attempt < 20; attempt++) {
            final key = 'race$attempt';
            final a = DriftTemporalRepository(fixture.db, key, 'RU');
            final b = DriftTemporalRepository(fixture.peer, key, 'RU');
            Future<Object> run(
              DriftTemporalRepository repo,
              List<String> targets,
            ) async {
              try {
                return await repo.supersede(
                  version(key: key),
                  supersedes: targets,
                );
              } on TemporalException catch (error) {
                return error;
              }
            }

            final insert = await Future.wait([run(a, []), run(b, [])]);
            expect(insert.whereType<TemporalRow>(), hasLength(1));
            expect(insert.whereType<OverlapViolation>(), hasLength(1));
            final original = insert.whereType<TemporalRow>().single;
            final replace = await Future.wait([
              run(a, [original.id]),
              run(b, [original.id]),
            ]);
            expect(replace.whereType<TemporalRow>(), hasLength(1));
            expect(replace.whereType<SupersedeTargetNotActive>(), hasLength(1));
            assertInvariants(await rows(fixture.db));
          }
        },
      );

      test(
        'O-6 frozen clock advances by one microsecond; invalid targets and dates rollback',
        () async {
          final repo = DriftTemporalRepository(fixture.db, 'K', 'RU');
          await withClock(Clock.fixed(instant(0)), () async {
            final original = await repo.supersede(version());
            final next = await repo.supersede(
              version(),
              supersedes: [original.id],
            );
            expect(next.recordedAt, original.recordedAt + 1);
            final before = dump(await rows(fixture.db));
            for (final targets in [
              [original.id],
              ['missing'],
              [next.id, next.id],
            ]) {
              await expectLater(
                repo.supersede(version(), supersedes: targets),
                throwsA(isA<SupersedeTargetNotActive>()),
              );
            }
            for (final candidate in [
              version(to: '2026-01-01'),
              version(to: '2025-01-01'),
              version(from: '2026-02-30'),
              version(from: '2026-1-01'),
            ]) {
              await expectLater(
                repo.supersede(candidate, supersedes: [next.id]),
                throwsA(isA<InvalidInterval>()),
              );
            }
            expect(dump(await rows(fixture.db)), before);
          });
        },
      );

      test('O-3 adjacent trio has exactly one result every day', () async {
        final repo = DriftTemporalRepository(fixture.db, 'K', 'RU');
        for (var part = 0; part < 3; part++) {
          await repo.supersede(
            version(from: date(part * 10), to: date((part + 1) * 10)),
          );
        }
        for (var day = 0; day < 30; day++) {
          final found = await repo.asOfKey(DateTime.parse(date(day)));
          expect(found, hasLength(1));
          expect(found.single.validFrom, date(day ~/ 10 * 10));
        }
        expect(await repo.asOfKey(DateTime.parse(date(30))), isEmpty);
      });

      test('knowledge column and successor join agree (bounded comparison)', () async {
        final db = fixture.db;
        final repo = DriftTemporalRepository(db, 'K', 'RU');
        final first = await withClock(
          Clock.fixed(instant(0)),
          () => repo.supersede(version()),
        );
        await withClock(
          Clock.fixed(instant(10)),
          () => repo.supersede(version(), supersedes: [first.id]),
        );
        for (final tick in [-1, 0, 5, 10, 11]) {
          final joined = await db.query(
            'SELECT old.id FROM sp_temporal_rule old '
            'LEFT JOIN sp_temporal_rule successor ON old.superseded_by_id = successor.id '
            "WHERE old.rule_key = 'K' AND old.jurisdiction_id = 'RU' "
            'AND old.recorded_at <= ${db.param(1)} '
            'AND (successor.recorded_at IS NULL OR successor.recorded_at > ${db.param(1)}) '
            "AND old.valid_from <= '2026-03-01' "
            "AND (old.valid_to IS NULL OR '2026-03-01' < old.valid_to)",
            [Variable(epoch + tick)],
          );
          expect(
            joined.map((r) => r['id']),
            (await repo.asOfKey(
              DateTime.utc(2026, 3, 1),
              knowledgeAt: instant(tick),
            )).map((r) => r.id),
          );
        }
        for (final useJoin in [false, true]) {
          final timer = Stopwatch()..start();
          for (var iteration = 0; iteration < 100; iteration++) {
            await db.query(
              'SELECT old.id FROM sp_temporal_rule old '
              '${useJoin ? 'LEFT JOIN sp_temporal_rule successor ON old.superseded_by_id = successor.id ' : ''}'
              "WHERE old.rule_key = 'K' AND old.jurisdiction_id = 'RU' "
              'AND old.recorded_at <= ${db.param(1)} '
              'AND (${useJoin ? 'successor.recorded_at' : 'old.superseded_at'} IS NULL '
              'OR ${useJoin ? 'successor.recorded_at' : 'old.superseded_at'} > ${db.param(1)}) '
              "AND old.valid_from <= '2026-03-01' "
              "AND (old.valid_to IS NULL OR '2026-03-01' < old.valid_to)",
              [const Variable(epoch + 5)],
            );
          }
          timer.stop();
          print(
            '$dialect knowledge ${useJoin ? 'join' : 'column'}: '
            '${timer.elapsedMicroseconds} us / 100 reads (two-row microbaseline)',
          );
        }
      });

      test('late failure after INSERT rolls back the whole supersede', () async {
        final db = fixture.db;
        final repo = DriftTemporalRepository(db, 'K', 'RU');
        final first = await repo.supersede(version());
        final before = dump(await rows(db));
        if (postgres) {
          final owner = fixture.owner!;
          await owner.customStatement(
            '''CREATE FUNCTION sp_fail_update() RETURNS trigger
            LANGUAGE plpgsql AS 'BEGIN RAISE EXCEPTION ''injected update failure''; END' ''',
          );
          await owner.customStatement(
            'CREATE TRIGGER sp_fail_update BEFORE UPDATE ON '
            'sp_temporal_rule FOR EACH ROW EXECUTE FUNCTION sp_fail_update()',
          );
        } else {
          await db.customStatement(
            "CREATE TRIGGER sp_fail_update BEFORE UPDATE ON "
            "sp_temporal_rule BEGIN SELECT RAISE(ABORT, 'injected update failure'); END",
          );
        }
        await expectLater(
          repo.supersede(version(), supersedes: [first.id]),
          throwsA(anything),
        );
        expect(dump(await rows(db)), before);
      });

      test(
        'append close preserves replay; optional UPDATE close demonstrably loses it',
        () async {
          for (final mutateOld in [false, true]) {
            final key = 'close_$mutateOld';
            final repo = DriftTemporalRepository(
              fixture.db,
              key,
              'RU',
              closeHistoricalInterval: mutateOld,
            );
            final first = await withClock(
              Clock.fixed(instant(0)),
              () => repo.supersede(version(key: key)),
            );
            await withClock(
              Clock.fixed(instant(10)),
              () => repo.supersede(
                version(key: key, to: '2026-02-01'),
                supersedes: [first.id],
              ),
            );
            final past = await repo.asOfKey(
              DateTime.utc(2026, 3, 1),
              knowledgeAt: instant(5),
            );
            expect(past.length, mutateOld ? 0 : 1);
          }
        },
      );

      test(
        'O-8 planner chooses current and ext indexes on 10000 rows',
        () async {
          await indexOracle(fixture);
        },
      );

      test('O-9 raw overlap, partial exclusion, and restricted role', () async {
        final db = fixture.db;
        final repo = DriftTemporalRepository(db, 'K', 'RU');
        final first = await repo.supersede(version());
        Future<void> raw(
          String rawId, {
          String? replacement,
        }) => db.customStatement(
          'INSERT INTO sp_temporal_rule '
          '(id, rule_key, jurisdiction_id, valid_from, recorded_at, payload, '
          'superseded_by_id, superseded_at) VALUES '
          "(${db.param(1)}, 'K', 'RU', '2026-01-01', 1, '{}', ${db.param(2)}, ${db.param(3)})",
          [rawId, replacement, replacement == null ? null : first.recordedAt],
        );
        if (postgres) {
          final role = (await db.query(
            'SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user',
          )).single;
          expect(role, {'rolsuper': false, 'rolbypassrls': false});
          expect(
            (await db.query(
              "SELECT tableowner = current_user AS owns FROM pg_tables WHERE tablename = 'sp_temporal_rule'",
            )).single['owns'],
            false,
          );
          await expectLater(
            raw('raw_active'),
            throwsA(
              isA<pg.ServerException>().having(
                (e) => e.code,
                'SQLSTATE',
                '23P01',
              ),
            ),
          );
          await raw('raw_retired', replacement: first.id);
          for (final sql in [
            "UPDATE sp_temporal_rule SET payload = '{}'",
            'DELETE FROM sp_temporal_rule',
            "UPDATE sp_temporal_rule SET recorded_at = 0",
          ]) {
            await expectLater(
              db.customStatement(sql),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'SQLSTATE',
                  '42501',
                ),
              ),
            );
          }
          await db.customStatement(
            "UPDATE sp_temporal_rule SET valid_to = '2026-03-01', "
            "superseded_by_id = '${first.id}', superseded_at = ${first.recordedAt} "
            "WHERE id = 'raw_retired'",
          );
          expect(
            (await rows(db)).singleWhere((r) => r.id == 'raw_retired').validTo,
            '2026-03-01',
          );
        } else {
          await expectLater(
            repo.supersede(version()),
            throwsA(isA<OverlapViolation>()),
          );
          await raw('raw_active');
          expect(
            await repo.asOfKey(DateTime.utc(2026, 2, 1)),
            hasLength(2),
            reason:
                'SQLite raw SQL deliberately bypasses repository protection',
          );
        }
      });

      if (postgres) {
        test(
          'brief DDL text::date fails immutability; immediate EXCLUDE rejects insert-first',
          () async {
            final db = fixture.owner!;
            await expectLater(
              db.customStatement(
                'ALTER TABLE sp_temporal_rule ADD COLUMN '
                "bad_validity daterange GENERATED ALWAYS AS (daterange(valid_from::date, valid_to::date, '[)')) STORED",
              ),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'SQLSTATE',
                  '42P17',
                ),
              ),
            );
            final repo = DriftTemporalRepository(fixture.db, 'K', 'RU');
            await repo.supersede(version());
            await expectLater(
              db.transaction(() async {
                await db.customStatement(
                  "INSERT INTO sp_temporal_rule (id, rule_key, jurisdiction_id, valid_from, recorded_at, payload) "
                  "VALUES ('immediate', 'K', 'RU', '2026-01-01', 1, '{}')",
                );
              }),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'SQLSTATE',
                  '23P01',
                ),
              ),
            );
            // A late deferred constraint failure also rolls back and leaves the
            // connection usable, including removal of any transactional lock.
            await expectLater(
              db.transaction(() async {
                await db.customStatement(
                  'SET CONSTRAINTS sp_no_overlap DEFERRED',
                );
                await db.customStatement(
                  "INSERT INTO sp_temporal_rule (id, rule_key, jurisdiction_id, valid_from, recorded_at, payload) "
                  "VALUES ('deferred', 'K', 'RU', '2026-01-01', 1, '{}')",
                );
              }),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'SQLSTATE',
                  '23P01',
                ),
              ),
            );
            expect(await rows(db), hasLength(1));
          },
        );
      } else {
        test(
          'NativeDatabase transaction reserves writer lock before first write',
          () async {
            final entered = Completer<void>(), release = Completer<void>();
            final held = fixture.db.transaction(() async {
              await fixture.db.query('SELECT 1');
              entered.complete();
              await release.future;
            });
            await entered.future;
            var completed = false;
            final pending = DriftTemporalRepository(fixture.peer, 'K', 'RU')
                .supersede(version())
                .then((row) {
                  completed = true;
                  return row;
                });
            try {
              await Future<void>.delayed(const Duration(milliseconds: 100));
              expect(
                completed,
                false,
                reason: 'IMMEDIATE already holds the writer reservation',
              );
            } finally {
              release.complete();
            }
            await held;
            await pending;
          },
        );
      }
    });
  }

  test(
    'O-7 SHA-256 byte parity: three property seeds, all goldens, numeric/string ext',
    () async {
      final transcripts = <String>[];
      for (final postgres in [false, true]) {
        final fixture = await Fixture.open(postgres);
        try {
          final result = <Object?>[];
          for (final seed in [240910, 240911, 240912]) {
            result.add(await propertyRun(fixture.db, seed));
          }
          result.add(await goldenRun(fixture.db));
          transcripts.add(canonicalJson(result));
        } finally {
          await fixture.close();
        }
      }
      expect(
        transcripts[1] == transcripts[0],
        true,
        reason:
            'Canonical bytes differ; SQLite SHA=${sha256.convert(utf8.encode(transcripts[0]))}, '
            'PG SHA=${sha256.convert(utf8.encode(transcripts[1]))}',
      );
      final digest = sha256.convert(utf8.encode(transcripts[0])).toString();
      print(
        'SP10 parity sha256=$digest bytes=${utf8.encode(transcripts[0]).length}',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> indexOracle(Fixture fixture) async {
  final db = fixture.db;
  // 250 keys × 20 adjacent effective periods × 2 knowledge versions = 10000.
  // Both old and current knowledge retain the same effective intervals.
  // Active versions are inserted first to satisfy the immediate self-FK.
  await db.transaction(() async {
    for (var generation = 1; generation >= 0; generation--) {
      for (var chunk = 0; chunk < 50; chunk++) {
        final values = <String>[];
        for (var offset = 0; offset < 100; offset++) {
          final n = chunk * 100 + offset;
          final key = n ~/ 20;
          final period = n % 20;
          values.add(
            "('idx_${n}_$generation','idx$key','RU','${date(period * 10)}','${date((period + 1) * 10)}',"
            "$generation,${generation == 1 ? 'NULL,NULL' : "'idx_${n}_1',1"},"
            "'{}','{\"plg_x\":{\"field\":\"value_${n}_$generation\"}}')",
          );
        }
        await db.customStatement(
          'INSERT INTO sp_temporal_rule '
          '(id,rule_key,jurisdiction_id,valid_from,valid_to,recorded_at,superseded_by_id,superseded_at,payload,ext) '
          'VALUES ${values.join(',')}',
        );
      }
    }
  });
  await (fixture.owner ?? db).customStatement('ANALYZE sp_temporal_rule');
  for (final entry in {
    'sp_current':
        "SELECT * FROM sp_temporal_rule WHERE rule_key = 'idx123' "
        "AND jurisdiction_id = 'RU' AND superseded_by_id IS NULL "
        "AND valid_from <= '2026-01-01' AND (valid_to IS NULL OR '2026-01-01' < valid_to)",
    'sp_ext':
        "SELECT * FROM sp_temporal_rule WHERE ${db.extExpression} = 'value_123_1'",
  }.entries) {
    final plan = await db.query(
      '${db.isPostgres ? 'EXPLAIN (FORMAT JSON)' : 'EXPLAIN QUERY PLAN'} ${entry.value}',
    );
    final encoded = jsonEncode(plan);
    if (db.isPostgres) {
      void visit(Object? node, List<Map> matches) {
        if (node is String) {
          visit(jsonDecode(node), matches);
        }
        if (node is List) {
          for (final child in node) {
            visit(child, matches);
          }
        }
        if (node is Map) {
          if (node['Index Name'] == entry.key &&
              [
                'Index Scan',
                'Bitmap Index Scan',
                'Index Only Scan',
              ].contains(node['Node Type'])) {
            matches.add(node);
          }
          if (node.containsKey('Plan')) visit(node['Plan'], matches);
          if (node.containsKey('Plans')) visit(node['Plans'], matches);
        }
      }

      final matches = <Map>[];
      for (final row in plan) {
        for (final value in row.values) {
          visit(value, matches);
        }
      }
      expect(matches, isNotEmpty, reason: encoded);
    } else {
      expect(
        plan.any(
          (r) => (r['detail'] as String).contains('USING INDEX ${entry.key}'),
        ),
        true,
        reason: encoded,
      );
    }
    print('${db.isPostgres ? 'pg' : 'sqlite'} ${entry.key}: $encoded');
    expect(await db.query(entry.value), hasLength(1));
  }
}
