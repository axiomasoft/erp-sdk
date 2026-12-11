import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:semantic_perf/perf.dart';
import 'package:semantic_perf/fixture.dart';
import 'package:test/test.dart';

void main() {
  // Fixtures deliberately own distinct executors/databases.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test('nearest-rank and discarded warmup', () async {
    expect(nearestRank(List.generate(100, (i) => i + 1), .95), 95);
    var calls = 0;
    final result = await bench(
      () {
        calls++;
      },
      warmup: 10,
      iterations: 20,
    );
    expect(calls, 30);
    expect((result['samples_us'] as List).length, 20);
    expect(() => nearestRank([], .95), throwsArgumentError);
  });
  test(
    'seed determinism and changed seed, exact balanced per-org volume',
    () async {
      final checks = <String>[];
      for (final seed in [42, 42, 43]) {
        final db = PerfDb.memory();
        try {
          checks.add(
            (await generate(
                  db,
                  GenConfig(rows: 5000, seed: seed),
                ))['checksum_sha256']
                as String,
          );
          expect(
            await db.scalar('SELECT COUNT(*) FROM fin_journal_line'),
            10000,
          );
          expect(
            await db.scalar(
              "SELECT COUNT(*) FROM (SELECT entry_id FROM fin_journal_line GROUP BY entry_id HAVING SUM(CASE WHEN side='D' THEN base_amount_minor ELSE -base_amount_minor END)<>0) x",
            ),
            0,
          );
          expect(
            await db.scalar(
              'SELECT COUNT(*) FROM fin_journal_line WHERE account_id<=40',
            ),
            greaterThan(7000),
          );
          expect(
            await db.scalar(
              "SELECT COUNT(*) FROM fin_journal_entry WHERE occurred_on<'2025-01-01' OR occurred_on>='2026-01-01'",
            ),
            0,
          );
        } finally {
          await db.close();
        }
      }
      expect(checks[0], checks[1]);
      expect(checks[0], isNot(checks[2]));
    },
  );
  for (final pg in [false, true]) {
    test(
      '${pg ? 'PG' : 'SQLite'} exact large minor units and tenant FK',
      () async {
        final f = pg
            ? await PerfFixture.pgFixture()
            : PerfFixture(PerfDb.memory(), () async {});
        try {
          await generate(f.db, const GenConfig(rows: 100));
          final before = await f.db.metric();
          final prior =
              before
                  .where((r) => r['account_id'] == 1)
                  .firstOrNull?['debit_minor'] ??
              0;
          await f.db.customStatement(
            "INSERT INTO fin_journal_entry VALUES(10000,1,1,'2025-03-15')",
          );
          await f.db.customStatement(
            "INSERT INTO fin_journal_line VALUES(10000,10000,1,'D',9007199254740993),(10001,10000,2,'C',9007199254740993)",
          );
          final after = await f.db.metric();
          expect(
            after.singleWhere((r) => r['account_id'] == 1)['debit_minor'],
            (prior as int) + 9007199254740993,
          );
          await f.db.refresh();
          expect(await f.db.metric(rollup: true), after);
          await expectLater(
            f.db.customStatement(
              "INSERT INTO fin_journal_entry VALUES(10001,999,1,'2025-03-15')",
            ),
            throwsA(anything),
          );
        } finally {
          await f.close();
        }
      },
    );
    test(
      '${pg ? 'PG' : 'SQLite'} index gate, watermark, rollback, fallback, idempotence',
      () async {
        final fixture = pg
            ? await PerfFixture.pgFixture()
            : PerfFixture(PerfDb.memory(), () async {});
        final db = fixture.db;
        try {
          await generate(db, const GenConfig(rows: 20000));
          assertIndexedPlan(await db.explain(month: true), pg: pg);
          expect((await db.currentMetric()).path, 'live');
          expect(await db.refresh(), 40000);
          final original = await db.metric();
          expect(await db.metric(rollup: true), original);
          expect((await db.currentMetric()).path, 'rollup');
          expect(await db.refresh(), 0);
          expect(await db.metric(rollup: true), original);
          await generate(
            db,
            const GenConfig(rows: 10000, seed: 1042, orgs: 1),
            append: true,
          );
          expect((await db.currentMetric()).path, 'live');
          await expectLater(
            db.refresh(failBeforeWatermark: true),
            throwsStateError,
          );
          expect(
            await db.scalar('SELECT watermark FROM rpt_rollup_state'),
            40000,
          );
          expect(await db.metric(rollup: true), original);
          expect(await db.refresh(), 10000);
          expect(await db.metric(rollup: true), await db.metric());
          await db.customStatement(
            "UPDATE rpt_rollup_state SET status='rebuilding'",
          );
          expect((await db.currentMetric()).path, 'live');
          await db.customStatement(
            'DROP INDEX ${pg ? 'idx_je_pdp_period' : 'idx_jl_cover'}',
          );
          expect(() => assertIndexedPlan([], pg: pg), throwsStateError);
          final plan = await db.explain(month: true);
          expect(() => assertIndexedPlan(plan, pg: pg), throwsStateError);
          if (!pg) {
            await db.customStatement(
              'CREATE INDEX idx_jl_cover ON fin_journal_line(entry_id)',
            );
            final nonCovering = await db.explain(month: true);
            expect(
              nonCovering.toString(),
              contains('USING INDEX idx_jl_cover'),
            );
            expect(
              () => assertIndexedPlan(nonCovering, pg: false),
              throwsStateError,
            );
          }
        } finally {
          await fixture.close();
        }
      },
    );
  }
  test(
    'SQLite and PostgreSQL exact multi-hop metric and rollup parity',
    () async {
      final pg = await PerfFixture.pgFixture(), sq = PerfDb.memory();
      try {
        final a = await generate(sq, const GenConfig(rows: 20000));
        final b = await generate(pg.db, const GenConfig(rows: 20000));
        expect(a, b);
        expect(jsonEncode(await sq.metric()), jsonEncode(await pg.db.metric()));
        // The annual SQLite path partitions the caller's half-open interval.
        // Check short spans (repeated boundaries), an empty interval and a
        // non-aligned range against PostgreSQL's single live aggregation.
        for (final (from, until) in [
          ('2025-03-01', '2025-03-02'),
          ('2025-03-01', '2025-03-01'),
          ('2025-01-09', '2025-10-18'),
        ]) {
          final args = [2, 2, 3, from, until];
          expect(
            await sq.rows(sq.metricSql(), args),
            await pg.db.rows(pg.db.metricSql(), args),
          );
        }
        await sq.refresh();
        await pg.db.refresh();
        expect(
          jsonEncode(await sq.metric(rollup: true)),
          jsonEncode(await pg.db.metric(rollup: true)),
        );
      } finally {
        await sq.close();
        await pg.close();
      }
    },
  );
}
