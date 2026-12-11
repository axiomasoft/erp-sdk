import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;

// SQLite can read these two exact aggregate inputs from the covering index.
const _debit = "CASE WHEN side='D' THEN base_amount_minor ELSE 0 END";
const _credit = "CASE WHEN side='C' THEN base_amount_minor ELSE 0 END";

/// Isolated PoC schema, not the production financial schema or SDK API.
class PerfDb extends GeneratedDatabase {
  PerfDb(super.executor);
  static PerfDb sqlite(String path) => PerfDb(NativeDatabase(File(path)));
  static PerfDb memory() => PerfDb(NativeDatabase.memory());
  static PerfDb postgres(String url) {
    final uri = Uri.parse(url), auth = uri.userInfo.split(':');
    return PerfDb(
      PgDatabase(
        endpoint: pg.Endpoint(
          host: uri.host,
          port: uri.hasPort ? uri.port : 5432,
          database: uri.path.substring(1),
          username: Uri.decodeComponent(auth[0]),
          password: auth.length > 1 ? Uri.decodeComponent(auth[1]) : null,
        ),
        settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
      ),
    );
  }

  bool get isPg => executor.dialect == SqlDialect.postgres;
  String p(int n) => isPg ? '\$$n' : '?$n';
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  Future<List<Map<String, Object?>>> rows(
    String sql, [
    List<Object> args = const [],
  ]) async => (await customSelect(
    sql,
    variables: [
      for (final arg in args)
        if (arg is int) Variable<int>(arg) else Variable<String>(arg as String),
    ],
  ).get()).map((r) => r.data).toList();
  Future<int> scalar(String sql, [List<Object> args = const []]) async =>
      int.parse((await rows(sql, args)).single.values.first.toString());

  Future<void> configure() async {
    if (!isPg) {
      for (final sql in [
        'PRAGMA journal_mode=WAL',
        'PRAGMA synchronous=NORMAL',
        'PRAGMA cache_size=-64000',
        'PRAGMA temp_store=MEMORY',
        'PRAGMA foreign_keys=ON',
        'PRAGMA busy_timeout=5000',
        'PRAGMA optimize=0x10002',
      ]) {
        await customStatement(sql);
      }
    }
  }

  Future<void> initialize() async {
    await configure();
    // No IF NOT EXISTS: never silently reuse/overwrite an unknown dataset.
    for (final sql in [
      'CREATE TABLE perf_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      'CREATE TABLE ref_org (id BIGINT PRIMARY KEY)',
      'CREATE TABLE ref_branch (org_id BIGINT NOT NULL REFERENCES ref_org(id), id BIGINT NOT NULL, PRIMARY KEY(org_id,id))',
      'CREATE TABLE ref_account_group (id BIGINT PRIMARY KEY, label TEXT NOT NULL)',
      'CREATE TABLE ref_account (id BIGINT PRIMARY KEY, group_id BIGINT NOT NULL REFERENCES ref_account_group(id))',
      '''CREATE TABLE fin_journal_entry (id ${isPg ? 'BIGINT' : 'INTEGER'} PRIMARY KEY,
        org_id BIGINT NOT NULL, branch_id BIGINT NOT NULL, occurred_on TEXT NOT NULL,
        FOREIGN KEY(org_id,branch_id) REFERENCES ref_branch(org_id,id))''',
      '''CREATE TABLE fin_journal_line (id ${isPg ? 'BIGINT' : 'INTEGER'} PRIMARY KEY,
        entry_id BIGINT NOT NULL REFERENCES fin_journal_entry(id),
        account_id BIGINT NOT NULL REFERENCES ref_account(id), side TEXT NOT NULL CHECK(side IN ('D','C')),
        base_amount_minor BIGINT NOT NULL CHECK(base_amount_minor >= 0))''',
      '''CREATE TABLE rpt_turnover_daily (org_id BIGINT NOT NULL, branch_id BIGINT NOT NULL,
        day TEXT NOT NULL, account_id BIGINT NOT NULL, debit_minor BIGINT NOT NULL, credit_minor BIGINT NOT NULL,
        PRIMARY KEY(org_id,branch_id,day,account_id)) ${isPg ? '' : 'WITHOUT ROWID'}''',
      "CREATE TABLE rpt_rollup_state (id INTEGER PRIMARY KEY CHECK(id=1), watermark BIGINT NOT NULL, status TEXT NOT NULL)",
      "INSERT INTO rpt_rollup_state VALUES(1,0,'rebuilding')",
    ]) {
      await customStatement(sql);
    }
  }

  Future<void> indexes() async {
    await customStatement(
      'CREATE INDEX idx_je_pdp_period ON fin_journal_entry(org_id,branch_id,occurred_on,id)',
    );
    final amounts = isPg ? 'side,base_amount_minor' : '$_debit,$_credit';
    await customStatement(
      'CREATE INDEX idx_jl_cover ON fin_journal_line(entry_id,account_id,$amounts)',
    );
    await analyze();
  }

  Future<void> analyze() async {
    if (!isPg) await customStatement('PRAGMA analysis_limit=1000');
    await customStatement(isPg ? 'VACUUM ANALYZE' : 'ANALYZE');
  }

  /// A real multi-hop path: entries -> lines -> accounts -> groups.
  String metricSql({
    bool rollup = false,
    bool month = false,
    String? predicate,
  }) {
    final where =
        predicate ?? 'e.org_id=${p(1)} AND e.branch_id IN (${p(2)},${p(3)})';
    final start = p(4), end = p(5);
    String live(String from, String until) =>
        '''SELECT l.account_id,
      CAST(SUM($_debit) AS BIGINT) AS debit_minor,
      CAST(SUM($_credit) AS BIGINT) AS credit_minor
      FROM fin_journal_entry e JOIN fin_journal_line l ON l.entry_id=e.id
      WHERE ($where) AND e.occurred_on>=$from AND e.occurred_on<$until
      GROUP BY l.account_id''';

    final String aggregates;
    if (rollup) {
      aggregates =
          '''agg AS (SELECT e.account_id,
        CAST(SUM(e.debit_minor) AS BIGINT) AS debit_minor,
        CAST(SUM(e.credit_minor) AS BIGINT) AS credit_minor
        FROM rpt_turnover_daily e WHERE ($where) AND e.day>=$start AND e.day<$end
        GROUP BY e.account_id)''';
    } else if (isPg || month) {
      aggregates = 'agg AS (${live(start, end)})';
    } else {
      // SQLite sorts live rows for GROUP BY. On a year of journal lines,
      // four smaller sorts cost less than one large sort. Each partial emits
      // at most one row per selected account, all within the same statement.
      final bounds = [
        start,
        for (var i = 1; i < 4; i++)
          'date(julianday($start) + (julianday($end) - julianday($start)) * $i / 4)',
        end,
      ];
      final parts = [
        for (var i = 0; i < bounds.length - 1; i++)
          live(bounds[i], bounds[i + 1]),
      ];
      aggregates = '''partial AS (${parts.join(' UNION ALL ')}),
        agg AS (SELECT account_id, SUM(debit_minor) AS debit_minor,
        SUM(credit_minor) AS credit_minor FROM partial GROUP BY account_id)''';
    }
    return '''WITH $aggregates
      SELECT a.id AS account_id,g.label,agg.debit_minor,agg.credit_minor
      FROM agg JOIN ref_account a ON a.id=agg.account_id
      JOIN ref_account_group g ON g.id=a.group_id ORDER BY a.id''';
  }

  List<Object> metricArgs({bool month = false}) => [
    1,
    1,
    2,
    month ? '2025-03-01' : '2025-01-01',
    month ? '2025-04-01' : '2026-01-01',
  ];

  Future<List<Map<String, Object?>>> metric({
    bool rollup = false,
    bool month = false,
  }) => rows(metricSql(rollup: rollup, month: month), metricArgs(month: month));

  Future<List<Map<String, Object?>>> explain({
    bool rollup = false,
    bool month = false,
  }) => rows(
    '${isPg ? 'EXPLAIN (FORMAT JSON)' : 'EXPLAIN QUERY PLAN'} ${metricSql(rollup: rollup, month: month)}',
    metricArgs(month: month),
  );

  /// One DB transaction for the snapshot upper bound, delta and watermark.
  /// PG's state-row lock serializes refreshers; SQLite's write-first transaction
  /// reserves the writer before the source max is read. Source is append-only.
  Future<int> refresh({bool failBeforeWatermark = false}) => transaction(
    () async {
      await customStatement(
        "UPDATE rpt_rollup_state SET status='rebuilding' WHERE id=1",
      );
      final old = await scalar(
        'SELECT watermark FROM rpt_rollup_state WHERE id=1',
      );
      final high = await scalar(
        'SELECT COALESCE(MAX(id),0) FROM fin_journal_line',
      );
      await customStatement('''INSERT INTO rpt_turnover_daily
      SELECT e.org_id,e.branch_id,e.occurred_on,l.account_id,
        SUM($_debit), SUM($_credit)
      FROM fin_journal_line l JOIN fin_journal_entry e ON e.id=l.entry_id
      WHERE l.id>$old AND l.id<=$high GROUP BY e.org_id,e.branch_id,e.occurred_on,l.account_id
      ON CONFLICT(org_id,branch_id,day,account_id) DO UPDATE SET
        debit_minor=rpt_turnover_daily.debit_minor+excluded.debit_minor,
        credit_minor=rpt_turnover_daily.credit_minor+excluded.credit_minor''');
      if (failBeforeWatermark) throw StateError('injected refresh failure');
      await customStatement(
        "UPDATE rpt_rollup_state SET watermark=$high,status='fresh' WHERE id=1",
      );
      return high - old;
    },
  );

  /// Check and read in the same snapshot, so a concurrent append cannot produce
  /// a stale successful read. Never serve an incomplete/rebuilding rollup.
  Future<({String path, List<Map<String, Object?>> rows})> currentMetric() =>
      transaction(() async {
        if (isPg)
          await customStatement(
            'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ',
          );
        final state = (await rows(
          'SELECT * FROM rpt_rollup_state WHERE id=1',
        )).single;
        final high = await scalar(
          'SELECT COALESCE(MAX(id),0) FROM fin_journal_line',
        );
        final fresh = state['status'] == 'fresh' && state['watermark'] == high;
        return (
          path: fresh ? 'rollup' : 'live',
          rows: await metric(rollup: fresh),
        );
      });
}

void assertIndexedPlan(
  List<Map<String, Object?>> plan, {
  required bool pg,
  bool rollup = false,
}) {
  final text = plan.toString();
  if (rollup) {
    if (!(text.contains('rpt_turnover_daily_pkey') ||
        text.contains('USING PRIMARY KEY')))
      throw StateError('Missing rollup index: $text');
  } else {
    // Acceptance is an unforced indexed tenant/period access path. PostgreSQL
    // can cost a hash join + sequential line scan below random index probes;
    // preserve that plan rather than disabling seqscan to manufacture parity.
    for (final index in [
      'idx_je_pdp_period',
      if (!pg) 'USING COVERING INDEX idx_jl_cover',
    ]) {
      if (!text.contains(index)) throw StateError('Missing $index: $text');
    }
  }
}
