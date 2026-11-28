import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:sp16_i18n/database.dart';
import 'package:test/test.dart';
import 'support/fixture.dart';

const ru = 'ru';
const secondLanguage = 'en';

void main() {
  // Independent executors/databases are required for the parity test.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test('content boundary rejects empty, nontext, malformed translations', () {
    for (final bad in <Object?>[
      null,
      [],
      {},
      {'en': ''},
      {'en': '  '},
      {'en': null},
      {'en': 1},
      {'en': []},
      {'en': {}},
      {'en': 'a\u0000b'},
      {"en');--": 'x'},
      {'en-GB': 'One', 'en-gb': 'Two'},
    ]) {
      expect(() => I18nDatabase.validateMap(bad), throwsFormatException);
    }
    expect(I18nDatabase.validateMap({'ru': 'Имя', 'en-GB': 'Name'}), {
      'ru': 'Имя',
      'en-gb': 'Name',
    });
  });

  for (final dialect in ['sqlite', 'postgres']) {
    group(dialect, () {
      late Fixture fixture;
      late I18nDatabase db;
      setUp(() async {
        fixture = await (dialect == 'sqlite'
            ? Fixture.sqlite()
            : Fixture.postgres());
        db = fixture.db;
        await db.initialize();
      });
      tearDown(() => fixture.close());

      test('package defaults coexist and changes maintain the index', () async {
        await db.addLanguage('en');
        final names = {'de': 'Deutsch', 'fr': 'Français', 'ru': 'Русский'};
        await db.insert('a', 'german', names, defaultLanguage: 'de');
        await db.insert('a', 'french', names, defaultLanguage: 'fr');
        await db.insert('a', 'missing_default', names, defaultLanguage: 'es');
        expect(await db.rows('en', indexed: true), [
          {'id': 'german', 'label': 'Deutsch'},
          {'id': 'french', 'label': 'Français'},
          {'id': 'missing_default', 'label': 'Русский'},
        ]);
        await db.customStatement(
          "UPDATE catalog SET default_language = 'fr' "
          "WHERE org_id = 'a' AND id = 'german'",
        );
        expect(await db.rows('en', indexed: true, equals: 'Français'), [
          {'id': 'french', 'label': 'Français'},
          {'id': 'german', 'label': 'Français'},
        ]);
        // An exact regional key works without treating format/jurisdiction as
        // fallback languages or inventing an en-GB -> en negotiation policy.
        await db.insert('a', 'regional', {
          'en-GB': 'British',
          'ru': 'Британский',
        });
        await db.addLanguage('en-GB');
        expect(await db.rows('en-GB', indexed: true, equals: 'British'), [
          {'id': 'regional', 'label': 'British'},
        ]);
        expect(await db.rows('en-gb', indexed: true, equals: 'British'), [
          {'id': 'regional', 'label': 'British'},
        ]);
      });

      test(
        'ordered fallback, missing value, tenant scope and bound search',
        () async {
          await db.addLanguage(secondLanguage);
          await db.insert('a', 'ui', {
            'en': 'Alpha',
            'de': 'Wrong',
            'ru': 'Неверно',
          }, defaultLanguage: 'de');
          await db.insert('a', 'default', {
            'de': 'Beta',
            'ru': 'Неверно',
          }, defaultLanguage: 'de');
          await db.insert('a', 'last', {'ru': 'Gamma'});
          await db.insert('a', 'missing', {'fr': 'Absent'});
          await db.insert('a', 'tie', {'en': 'Alpha'});
          await db.insert('b', 'ui', {'en': 'Foreign'});
          expect(await db.rows(secondLanguage, indexed: true), [
            {'id': 'tie', 'label': 'Alpha'},
            {'id': 'ui', 'label': 'Alpha'},
            {'id': 'default', 'label': 'Beta'},
            {'id': 'last', 'label': 'Gamma'},
            {'id': 'missing', 'label': null},
          ]);
          expect(await db.rows(secondLanguage, indexed: true, equals: 'Beta'), [
            {'id': 'default', 'label': 'Beta'},
          ]);
          expect(
            await db.rows(secondLanguage, indexed: true, equals: "' OR 1=1 --"),
            isEmpty,
          );
          expect(await db.rows(secondLanguage, indexed: true, org: 'b'), [
            {'id': 'ui', 'label': 'Foreign'},
          ]);
          expect(
            await db.rows('en-GB'),
            contains(equals({'id': 'ui', 'label': 'Wrong'})),
          );
        },
      );

      test(
        'invalid content and identifiers do not mutate stored data',
        () async {
          await db.insert('a', 'ok', {'ru': 'Имя'});
          await expectLater(
            db.insert('a', 'bad', {'ru': ''}),
            throwsFormatException,
          );
          await expectLater(db.addLanguage('bad;--'), throwsFormatException);
          expect(() => db.expression("ru' OR 1=1"), throwsFormatException);
          expect(await db.rows(ru), [
            {'id': 'ok', 'label': 'Имя'},
          ]);
        },
      );

      test(
        'second language appends on populated catalog without bearing DDL',
        () async {
          await db.addLanguage(ru);
          await db.insert('a', 'one', {'ru': 'Первый', 'en': 'First'});
          final before = await snapshot(db);
          await db.addLanguage(secondLanguage);
          expect(await snapshot(db), before);
          expect(await db.rows(secondLanguage, indexed: true), [
            {'id': 'one', 'label': 'First'},
          ]);
          expect(await db.rows(ru, indexed: true), [
            {'id': 'one', 'label': 'Первый'},
          ]);
          await db.insert('a', 'two', {
            'ru': 'Второй',
            'de': 'Zweite',
          }, defaultLanguage: 'de');
          expect(await db.rows(secondLanguage, indexed: true), [
            {'id': 'one', 'label': 'First'},
            {'id': 'two', 'label': 'Zweite'},
          ]);
          // This catalog probe is non-temporal; prove projection maintenance.
          await db.customStatement(
            'UPDATE catalog SET name_i18n = '
            '${db.isPg ? "CAST('{\"ru\":\"Изменено\",\"en\":\"Changed\"}' AS JSONB)" : "'{\"ru\":\"Изменено\",\"en\":\"Changed\"}'"} '
            "WHERE org_id = 'a' AND id = 'one'",
          );
          expect(
            await db.rows(secondLanguage, indexed: true, equals: 'Changed'),
            [
              {'id': 'one', 'label': 'Changed'},
            ],
          );
          if (!db.isPg) {
            await expectLater(
              db.customStatement(
                'ALTER TABLE catalog ADD COLUMN '
                "bad_stored TEXT GENERATED ALWAYS AS (json_extract(name_i18n, '\$.en')) STORED",
              ),
              throwsA(isA<Exception>()),
            );
          }
        },
      );
    });
  }

  test('10k rows: byte parity, unforced EXPLAIN and append index', () async {
    final sqlite = await Fixture.sqlite();
    addTearDown(sqlite.close);
    final postgres = await Fixture.postgres();
    addTearDown(postgres.close);
    final transcripts = <String, String>{};
    final evidence = <String, Object?>{};
    for (final fixture in [sqlite, postgres]) {
      final db = fixture.db;
      await db.initialize();
      await db.addLanguage(ru);
      await db.transaction(() async {
        for (var i = 0; i < 10000; i++) {
          final key = i.toString().padLeft(5, '0');
          await db.insert('a', key, {
            'ru': 'Название $key',
            if (i % 3 != 0) 'en': 'Name $key',
            if (i % 5 != 0) 'de': 'Bezeichnung $key',
          }, defaultLanguage: 'de');
        }
        for (var i = 0; i < 100; i++) {
          await db.insert('b', i.toString().padLeft(5, '0'), {
            'ru': 'Foreign',
            'en': 'Foreign',
          });
        }
        // Deliberate equal labels, accents, BMP/supplementary Unicode and NULL.
        for (final (i, value) in [
          'Alpha',
          'Alpha',
          'École',
          'Ёж',
          'Я',
          '中',
          '\uE000',
          '😀',
        ].indexed) {
          await db.insert('a', 'edge$i', {'ru': value, 'en': value});
        }
        await db.insert('a', 'missing', {'fr': 'Absent'});
      });
      await db.customStatement('ANALYZE catalog');
      final before = await snapshot(db);
      final noIndexPlan = await db.explain(secondLanguage);
      final beforeRows = await db.rows(secondLanguage, limit: 20000);
      final unindexedTiming = await measure(
        () => db.rows(secondLanguage, limit: 50),
      );
      await db.addLanguage(secondLanguage);
      await db.customStatement('ANALYZE catalog');
      expect(await snapshot(db), before);
      final ruSort = await db.explain(ru, indexed: true);
      final ruSearch = await db.explain(
        ru,
        indexed: true,
        equals: 'Название 05000',
      );
      final enSort = await db.explain(secondLanguage, indexed: true);
      final enSearch = await db.explain(
        secondLanguage,
        indexed: true,
        equals: 'Name 05000',
      );
      for (final plan in [ruSort, ruSearch]) {
        assertIndex(db, plan, 'ru');
      }
      for (final plan in [enSort, enSearch]) {
        assertIndex(db, plan, 'en');
      }
      final afterRows = await db.rows(
        secondLanguage,
        indexed: true,
        limit: 20000,
      );
      expect(afterRows, beforeRows);
      expect(afterRows.length, 10009);
      expect(afterRows.last, {'id': 'missing', 'label': null});
      expect(
        afterRows,
        isNot(contains(equals({'id': '00000', 'label': 'Foreign'}))),
      );
      expect(
        await db.rows(secondLanguage, indexed: true, equals: 'Name 05000'),
        [
          {'id': '05000', 'label': 'Name 05000'},
        ],
      );
      expect(
        await db.rows(
          secondLanguage,
          indexed: true,
          equals: 'Bezeichnung 00003',
        ),
        [
          {'id': '00003', 'label': 'Bezeichnung 00003'},
        ],
      );
      expect(
        await db.rows(secondLanguage, indexed: true, equals: 'Название 00015'),
        [
          {'id': '00015', 'label': 'Название 00015'},
        ],
      );
      final transcript = jsonEncode({
        'ru': await db.rows(ru, indexed: true, limit: 20000),
        'second': afterRows,
        'nonindexed': await db.rows('fr', limit: 20000),
      });
      final dialect = db.isPg ? 'postgres' : 'sqlite';
      transcripts[dialect] = transcript;
      evidence[dialect] = {
        'version':
            (await db
                    .customSelect(
                      db.isPg
                          ? 'SELECT version() AS v'
                          : 'SELECT sqlite_version() AS v',
                    )
                    .getSingle())
                .data,
        'plans': {
          'before_second_index': noIndexPlan,
          'ru_sort': ruSort,
          'ru_search': ruSearch,
          'second_sort': enSort,
          'second_search': enSearch,
        },
        'first_50_unindexed_us': unindexedTiming,
        'first_50_indexed_us': await measure(
          () => db.rows(secondLanguage, indexed: true, limit: 50),
        ),
        'equality_indexed_us': await measure(
          () => db.rows(secondLanguage, indexed: true, equals: 'Name 05000'),
        ),
      };
    }
    expect(transcripts['sqlite'], transcripts['postgres']);
    final bytes = utf8.encode(transcripts['sqlite']!);
    final result = {
      'rows_per_catalog': 10009,
      'foreign_org_rows': 100,
      'transcript_bytes': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
      'engines': evidence,
    };
    final output = Platform.environment['SP16_RESULTS'];
    if (output != null) {
      await File(output).parent.create(recursive: true);
      await File(output).writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(result)}\n',
      );
    }
    print('SP16 parity bytes=${bytes.length} sha256=${sha256.convert(bytes)}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}

void assertIndex(
  I18nDatabase db,
  List<Map<String, Object?>> plan,
  String profile,
) {
  final text = jsonEncode(plan);
  expect(text, contains(db.index(profile)));
  // Using a PK for org filtering followed by a sort is not success.
  expect(text, isNot(contains('USE TEMP B-TREE')));
  expect(text, isNot(contains('"Node Type":"Sort"')));
  expect(text, isNot(contains('Seq Scan')));
}

Future<Map<String, Object?>> snapshot(I18nDatabase db) async {
  final schemaSql = db.isPg
      ? "SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'journal_sentinel' ORDER BY ordinal_position"
      : "SELECT sql FROM sqlite_master WHERE name = 'journal_sentinel'";
  final rows = await db
      .customSelect(
        'SELECT org_id,id,default_language,CAST(name_i18n AS TEXT) AS payload FROM catalog ORDER BY org_id,id',
      )
      .get();
  return {
    'catalog': rows.map((r) => r.data).toList(),
    'bearing_schema': (await db.customSelect(schemaSql).get())
        .map((r) => r.data)
        .toList(),
    'bearing_rows':
        (await db.customSelect('SELECT * FROM journal_sentinel').get())
            .map((r) => r.data)
            .toList(),
  };
}

Future<Map<String, int>> measure(Future<Object?> Function() query) async {
  for (var i = 0; i < 5; i++) {
    await query();
  }
  final samples = <int>[];
  for (var i = 0; i < 30; i++) {
    final watch = Stopwatch()..start();
    await query();
    samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  return {
    'runs': samples.length,
    'p50': samples[14],
    'p95': samples[28],
    'max': samples.last,
  };
}
