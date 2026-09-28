---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
items: [P2.17, P3.2]
canon:
  - "08 §9.2 — SP-17: metric-запрос (агрегат + multi-hop join + RLS/PDP-предикат) P95 на «журнал 100k»; rollup-материализация + инвалидация по watermark; план запроса использует индекс на SQLite И PG (паритет диалектов); держатель UV-10; вход — volume-model"
  - "00 §12.2 — Volume-model (PF-1): нормативные объёмы (микро/малый/средний × AiFina/AiResto) как ВХОД SP-14/SP-17; одна страница в mini-report SP-17"
  - "00 §12.3 UV-10 — перф SQLite metric-запросов экстраполирован, не замерен; закрытие — замер P95 SP-17; fallback уже в дизайне — rpt_rollup (D53)"
  - "Решение D7 плана ERP-IMPL — harness повторяемый (versioned tool в монорепо), НЕ one-off спайк-скрипт"
rag: findings/RAG-P2-sp17-sqlite-perf.md (прочитан; W/M/R-методика, PRAGMA-политика, rollup-паттерн, EXPLAIN-гейт — взяты оттуда как есть)
---

# BLUEPRINT: perf-harness SP-17/UV-10 (`tools/perf/`)

Повторяемый инструмент замера P95 metric-запросов семантического слоя. Живёт в монорепо
`axioma_erp_sdk` как versioned tool (D7), переиспользуется: P2.17 (спайк SP-17), P3.2/H10
(контракт test-perf-strategy), P5.2 (регрессия на живом `axioma_data`). Схема журнала здесь —
**упрощённый прототип** (префикс `fin_` совпадает с каноном, состав колонок — минимальный для
профиля запроса), НЕ канон 01 §6.

---

## 1. Дерево `tools/perf/`

```
tools/perf/
├── README.md                     # методика §4 + как читать отчёт + env-чеклист
├── pubspec.yaml                  # deps: sqlite3, args, postgres (dev: test)
├── bin/
│   ├── generator.dart            # CLI: генерация детерминированного датасета
│   └── runner.dart               # CLI: прогрев + замер + JSON-отчёт + EXPLAIN-гейт
├── lib/
│   ├── perf.dart                 # экспорт-фасад
│   └── src/
│       ├── db.dart               # PerfDb: открытие, PRAGMA-профиль, диалект-развилка
│       ├── schema.dart           # DDL + индексы (загрузка из schemas/ по диалекту)
│       ├── datagen.dart          # seed-детерминированные распределения
│       ├── bench.dart            # warmup/measure, nearest-rank перцентили
│       ├── queries.dart          # реестр профильных запросов Q1..Q5 + rollup-refresh
│       ├── explain_gate.dart     # assert «план использует индекс» SQLite/PG
│       ├── writer_load.dart      # фоновый isolate-писатель (сценарий concurrent)
│       └── report.dart           # JSON-отчёт: env + sqlite-конфиг + результаты
├── schemas/
│   ├── journal_sqlite.sql        # fin_journal_* + справочники + индексы (SQLite)
│   ├── journal_pg.sql            # то же для PostgreSQL (расходятся только типы/date())
│   └── rollup_sqlite.sql         # rpt_turnover_daily + rpt_rollup_state (WITHOUT ROWID)
├── reports/                      # выход: sp17-<date>-seed<N>-<scenario>.json (+.gitkeep)
└── test/
    ├── datagen_test.dart
    ├── bench_test.dart
    ├── explain_gate_test.dart
    └── rollup_test.dart
```

---

## 2. Генератор датасета (`bin/generator.dart` + `src/datagen.dart`)

CLI: `dart run tools/perf/bin/generator.dart --rows 100000 --seed 42 --dialect sqlite --out reports/j100k-s42.db [--orgs 5] [--branches 3] [--accounts 200] [--year 2025]`

Схема (упрощённый журнал + справочники для джойнов) — `schemas/journal_sqlite.sql`:

```sql
CREATE TABLE ref_org      (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE ref_branch   (id INTEGER PRIMARY KEY, org_id INTEGER NOT NULL, name TEXT NOT NULL);
CREATE TABLE ref_account  (id INTEGER PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL,
                           kind TEXT NOT NULL CHECK (kind IN ('asset','liability','income','expense','equity')));
CREATE TABLE fin_journal_entry (
  id        INTEGER PRIMARY KEY,          -- монотонный (нужен watermark-паттерну)
  org_id    INTEGER NOT NULL,
  branch_id INTEGER NOT NULL,
  posted_at TEXT    NOT NULL,             -- ISO-8601 UTC
  doc_type  TEXT    NOT NULL
);
CREATE TABLE fin_journal_line (
  id           INTEGER PRIMARY KEY,       -- монотонный, append-only
  entry_id     INTEGER NOT NULL REFERENCES fin_journal_entry(id),
  account_id   INTEGER NOT NULL REFERENCES ref_account(id),
  side         TEXT    NOT NULL CHECK (side IN ('D','C')),
  amount_minor INTEGER NOT NULL,
  currency_code TEXT   NOT NULL DEFAULT 'RUB'
);
-- Индекс-стратегия из RAG §2.2 (драйвер: PDP-колонки первыми, диапазон дат последним;
-- fact: covering — join-ключ, группировка, агрегируемое):
CREATE INDEX idx_je_pdp_period ON fin_journal_entry (org_id, branch_id, posted_at);
CREATE INDEX idx_jl_cover      ON fin_journal_line  (entry_id, account_id, side, amount_minor);
```

`journal_pg.sql` — идентичен по составу; расхождения ТОЛЬКО: `INTEGER PRIMARY KEY` →
`BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`, `posted_at TEXT` → `timestamptz`. Никаких
других отличий — иначе сравнение диалектов невалидно.

```dart
// lib/src/datagen.dart
import 'dart:math';

class GenConfig {
  final int rows;        // целевое число fin_journal_line (default 100_000)
  final int seed;        // default 42; ОБЯЗАТЕЛЬНО печатается в отчёт
  final int orgs;        // default 5  — определяет селективность PDP-предиката
  final int branchesPerOrg; // default 3
  final int accounts;    // default 200
  final int year;        // default 2025 — даты равномерно по этому году
  const GenConfig({this.rows = 100000, this.seed = 42, this.orgs = 5,
      this.branchesPerOrg = 3, this.accounts = 200, this.year = 2025});
}

/// Все распределения — от ОДНОГО Random(seed), порядок вызовов фиксирован.
/// Детерминизм: same seed + same Dart SDK ⇒ побайтно одинаковый датасет
/// (SDK-версия печатается в отчёт — часть конфига).
class JournalGenerator {
  final GenConfig cfg;
  final Random _rng;
  JournalGenerator(this.cfg) : _rng = Random(cfg.seed);

  /// Скос счетов 20/80: 20% счетов получают 80% строк (RAG §2.1).
  int nextAccountId() {
    final hot = (cfg.accounts * 0.2).ceil();
    return _rng.nextDouble() < 0.8
        ? 1 + _rng.nextInt(hot)
        : 1 + hot + _rng.nextInt(cfg.accounts - hot);
  }

  /// Дата: равномерно по году (секундная гранулярность).
  DateTime nextPostedAt() => DateTime.utc(cfg.year)
      .add(Duration(seconds: _rng.nextInt(365 * 86400)));

  /// Сумма: лог-нормальная (типичный чек/проводка 100–50 000 ₽ в minor units).
  /// Box-Muller от того же _rng — без dart:math Gaussian, детерминизм сохранён.
  int nextAmountMinor() {
    final u1 = _rng.nextDouble().clamp(1e-12, 1.0), u2 = _rng.nextDouble();
    final z = sqrt(-2 * log(u1)) * cos(2 * pi * u2);
    return (exp(9.2 + 1.1 * z)).round().clamp(100, 50_000_000); // медиана ~9900 minor
  }

  /// Entry = 1..3 сбалансированные пары строк (D+C одной суммы) ⇒
  /// ~25k entries на 100k lines (в среднем 4 строки/entry — как в RAG §2.1).
  Iterable<EntryDraft> entries() sync* {
    var lineCount = 0, entryId = 0;
    while (lineCount < cfg.rows) {
      entryId++;
      final org = 1 + _rng.nextInt(cfg.orgs);
      final pairs = 1 + _rng.nextInt(3);
      final lines = <LineDraft>[
        for (var p = 0; p < pairs; p++)
          ...(() { final a = nextAmountMinor();
            return [LineDraft(nextAccountId(), 'D', a), LineDraft(nextAccountId(), 'C', a)]; })(),
      ];
      lineCount += lines.length;
      yield EntryDraft(entryId, org, 1 + _rng.nextInt(cfg.branchesPerOrg),
          nextPostedAt(), lines);
    }
  }
}
```

`bin/generator.dart` — алгоритм:

```
parse args → GenConfig
db = PerfDb.open(dialect, out)                 # PRAGMA-профиль §4 (WAL и т.д.)
db.execScript(schemas/journal_<dialect>.sql)   # схема + индексы ДО вставки — ок на 100k;
                                               # при --rows ≥ 1M индексы создавать ПОСЛЕ вставки
insert ref_org/ref_branch/ref_account          # имена детерминированы: 'Org 1', 'Acc 001'...
for batch in chunks(gen.entries(), 1000):      # батч = 1000 entries в ОДНОЙ транзакции
    BEGIN; prepared-insert entry + lines; COMMIT
PRAGMA analysis_limit=1000; ANALYZE;           # ОБЯЗАТЕЛЬНО (RAG §2.2: без статистики
                                               # планировщик промахивается на скошенных данных)
print: {seed, rows_actual, entries, dataset_checksum: SELECT COUNT(*), SUM(amount_minor)}
```

---

## 3. Раннер (`bin/runner.dart` + `src/bench.dart` + `src/queries.dart`)

CLI: `dart run tools/perf/bin/runner.dart --db reports/j100k-s42.db --dialect sqlite --scenario warm [--warmup 10] [--iterations 1000] [--queries q1,q3] --json reports/sp17-2026-07-12-seed42-warm.json`

Сценарии (все 4 нужны downstream — RAG §3): `warm` (дефолт) | `cold` (переоткрытие БД на
итерацию, iterations снизить до 50) | `writer` (фоновый isolate: батчи по 100 строк/сек в
`fin_journal_line` во время замера; лог размера `-wal` до/после, между прогонами
`PRAGMA wal_checkpoint(TRUNCATE)`) | `rollup` (замер инкрементального refresh на дельте 10k строк).

```dart
// lib/src/bench.dart — методика из RAG §2.1, W=10 / M=1000 (при op>500ms → M=200)
class BenchStats {
  final Duration p50, p95, p99;
  final int n;
  const BenchStats(this.p50, this.p95, this.p99, this.n);
}

Duration percentileNearestRank(List<Duration> sorted, double p) =>
    sorted[((p * sorted.length).ceil() - 1).clamp(0, sorted.length - 1)];

BenchStats bench(void Function() op, {int warmup = 10, int iterations = 1000}) {
  for (var i = 0; i < warmup; i++) op();                  // прогрев отбрасывается
  final samples = <Duration>[];
  final sw = Stopwatch();
  for (var i = 0; i < iterations; i++) {
    sw..reset()..start(); op(); sw.stop();
    samples.add(sw.elapsed);
  }
  samples.sort();
  return BenchStats(percentileNearestRank(samples, .50),
      percentileNearestRank(samples, .95), percentileNearestRank(samples, .99),
      samples.length);
}
```

```dart
// lib/src/queries.dart — реестр профильных запросов. Форма — aggregate-before-join,
// PDP-скоуп как маленький драйвер-CTE (RAG §2.2). ЗАПРЕЩЕНО: коррелированные
// подзапросы в SELECT; выражения поверх индексируемых колонок в WHERE.
class PerfQuery {
  final String id, title, sql;
  final List<Object?> params;
  final String factTable; // для EXPLAIN-гейта
  const PerfQuery(this.id, this.title, this.sql, this.params,
      {this.factTable = 'fin_journal_line'});
}

final queries = <PerfQuery>[
  // Q1 — агрегат по периодам (месяц), весь журнал, БЕЗ джойна на справочник
  PerfQuery('q1', 'turnover by month', '''
    SELECT strftime('%Y-%m', e.posted_at) AS month,
           SUM(CASE WHEN l.side='D' THEN l.amount_minor ELSE 0 END) AS debit_minor,
           SUM(CASE WHEN l.side='C' THEN l.amount_minor ELSE 0 END) AS credit_minor
    FROM fin_journal_entry e JOIN fin_journal_line l ON l.entry_id = e.id
    WHERE e.posted_at >= ?1 AND e.posted_at < ?2
    GROUP BY 1 ORDER BY 1''', ['2025-01-01', '2026-01-01']),

  // Q2 — агрегат + джойн на справочник (обороты по счетам с именами)
  PerfQuery('q2', 'turnover by account + ref join', '''
    WITH agg AS (
      SELECT l.account_id,
             SUM(CASE WHEN l.side='D' THEN l.amount_minor ELSE 0 END) AS debit_minor,
             SUM(CASE WHEN l.side='C' THEN l.amount_minor ELSE 0 END) AS credit_minor
      FROM fin_journal_entry e JOIN fin_journal_line l ON l.entry_id = e.id
      WHERE e.posted_at >= ?1 AND e.posted_at < ?2
      GROUP BY l.account_id)
    SELECT a.code, a.name, a.kind, agg.debit_minor, agg.credit_minor
    FROM agg JOIN ref_account a ON a.id = agg.account_id
    ORDER BY a.code''', ['2025-01-01', '2026-01-01']),

  // Q3 — ЦЕЛЕВОЙ ПРОФИЛЬ SP-17: агрегат + multi-hop join + PDP-предикат в WHERE.
  // scoped-CTE = точка инжекта RLS-предиката run() (стык SP-18); PDP-колонки
  // ложатся на ВЕДУЩИЕ колонки idx_je_pdp_period.
  PerfQuery('q3', 'PDP-scoped turnover by account', '''
    WITH scoped AS (
      SELECT id FROM fin_journal_entry
      WHERE org_id = ?1 AND branch_id IN (?2, ?3)
        AND posted_at >= ?4 AND posted_at < ?5)
    SELECT l.account_id,
           SUM(CASE WHEN l.side='D' THEN l.amount_minor ELSE 0 END) AS debit_minor,
           SUM(CASE WHEN l.side='C' THEN l.amount_minor ELSE 0 END) AS credit_minor
    FROM scoped s JOIN fin_journal_line l ON l.entry_id = s.id
    GROUP BY l.account_id''', [1, 1, 2, '2025-01-01', '2026-01-01']),

  // Q4 — как Q3, но узкий период (месяц): интерактивный drill-кейс
  PerfQuery('q4', 'PDP-scoped, single month', /* SQL Q3 */ '''...''',
      [1, 1, 2, '2025-03-01', '2025-04-01']),

  // Q5 — тот же ответ из rpt_turnover_daily (rollup-путь; сравнение для вердикта UV-10)
  PerfQuery('q5', 'rollup read (turnover daily)', '''
    SELECT account_id, SUM(debit_minor), SUM(credit_minor)
    FROM rpt_turnover_daily
    WHERE org_id = ?1 AND day >= ?2 AND day < ?3
    GROUP BY account_id''', [1, '2025-01-01', '2026-01-01'],
      factTable: 'rpt_turnover_daily'),
];
```

Rollup-схема и refresh — дословно RAG §2.3 (`rpt_rollup_state` + `rpt_turnover_daily`
`WITHOUT ROWID` — легально: composite PK, строка < 200 байт; на `fin_*` WITHOUT ROWID
**ЗАПРЕЩЁН** — int PK, выгоды нет). Refresh — одна `BEGIN IMMEDIATE`-транзакция,
watermark по `fin_journal_line.id` атомарно с данными, `ON CONFLICT ... DO UPDATE` (переносим
на PG). Паттерн валиден ТОЛЬКО при append-only; сценарий `rollup` раннера: догенерировать
дельту 10k строк (тем же генератором, seed+1000) → замерить refresh.

```dart
// lib/src/explain_gate.dart — Validation P2.17 «план использует индекс» = ASSERT, не глаза
class ExplainGateFailure implements Exception { final String queryId, plan; /*...*/ }

void assertIndexedPlan(PerfDb db, PerfQuery q) {
  final plan = db.explain(q.sql, q.params); // SQLite: EXPLAIN QUERY PLAN; PG: EXPLAIN
  final bad = db.dialect == Dialect.sqlite
      ? RegExp('SCAN ${q.factTable}(?!.*USING (COVERING )?INDEX)').hasMatch(plan)
      : plan.contains('Seq Scan on ${q.factTable}');
  if (bad) throw ExplainGateFailure(q.id, plan);
}
```

Главный цикл `bin/runner.dart`:

```
parse args; db = PerfDb.open(...)              # PRAGMA-профиль §4, печать sqlite_version()
                                               # + PRAGMA compile_options (снимок в отчёт)
for q in selectedQueries:
    assertIndexedPlan(db, q)                   # ГЕЙТ: fail-fast до любого замера
    rows = db.select(q.sql, q.params).length   # контроль объёма результата
    stats = bench(() => db.select(q.sql, q.params), warmup: W, iterations: M)
    results.add({query: q.id, dialect, p50_us, p95_us, p99_us, rows, iterations: M})
writeReport(json: {env, sqlite: {version, compile_options}, pragmas, dataset: {seed,...},
                   method: {warmup: W, iterations: M, run_id, scenario,
                            percentile: 'nearest-rank'}, results})
```

Один прогон = один процесс (§4). Оркестрация R=5 прогонов — снаружи (bash/CI), итоговый
P95 = **медиана из 5 run-level P95** + min/max разброс; агрегатор — 20 строк jq в README.

Формат JSON-результата (обязательные поля):

```json
{ "query": "q3", "dialect": "sqlite", "scenario": "warm",
  "p50_us": 0, "p95_us": 0, "p99_us": 0,
  "rows": 200, "iterations": 1000, "warmup": 10, "run_id": 1 }
```

---

## 4. Методика повторяемости (в README.md дословно; источник — RAG §2.1/§2.4)

1. **Seed фиксирован и печатается** в отчёт. Повторный запуск = `--seed 43` даёт свежий датасет
   той же формы (Validation P2.17). Датасет-checksum (COUNT + SUM(amount_minor)) — в отчёте.
2. **Один прогон = один процесс.** R=5 независимых прогонов; итог = медиана run-level P95.
3. **`ANALYZE` перед замером** (после генерации/индексов): `PRAGMA analysis_limit=1000; ANALYZE;`.
   Long-lived connection: `PRAGMA optimize=0x10002` при открытии.
4. **W=10 / M=1000** (nearest-rank; op > 500ms → M=200, R поднять). Cold и warm — **разные серии,
   разные числа в отчёте**, не смешивать. Статус методики: инженерный best-practice синтез
   (adversarial-verify RAG №3), не догма первоисточника.
5. **Конфиг = часть результата** (чувствительность до 28x): отчёт без `sqlite_version` +
   `compile_options` + PRAGMA-снимка + Dart SDK version + env (CPU/governor/диск/ОС) — невалиден.
   Env-пиннинг: `cpupower frequency-set -g performance`, без фоновых нагрузок, тот же диск.
6. **PRAGMA-профиль** (bench = prod): `journal_mode=WAL`, `synchronous=NORMAL`,
   `cache_size=-64000`, `temp_store=MEMORY`, `foreign_keys=ON` (как в проде!).
   **ЗАПРЕЩЕНО всегда**: `synchronous=OFF`, `journal_mode=MEMORY/OFF`, `locking_mode=EXCLUSIVE`.
   `mmap_size` — только отдельной серией.
7. **ЗАПРЕЩЕНО менять между сравниваемыми прогонами** (иначе сравнение недействительно):
   seed/rows/схему/индексы, PRAGMA-профиль, версию sqlite3-пакета и Dart SDK, W/M/R,
   текст SQL запросов, машину/диск/governor. Меняется РОВНО одна ось эксперимента.
8. Сценарий `writer`: короткие read-tx; лог размера `-wal` до/после;
   `wal_checkpoint(TRUNCATE)` между прогонами — иначе P95 прогона N+1 плывёт.

---

## 5. ЧЕРНОВИК volume-model (страница mini-report SP-17; держатель 00 §12.2)

Все числа — **[UNVERIFIED-assumption — калибровка SP-14/CD]** (customer discovery + телеметрия
пилотов). Строки/год; journal lines = проводочные строки после разложения документа/чека.

| Сегмент | Продукт | Сущность | Строк/год | Обоснование оценки |
|:--|:--|:--|--:|:--|
| Микро (ИП, ≤5 чел) | AiFina | fin_journal_entry | 3–8k | 10–30 операций/день [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Микро | AiFina | fin_journal_line | 10–25k | ~3 строки/entry [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Малый (5–25 чел) | AiFina | fin_journal_entry | 20–50k | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Малый | AiFina | fin_journal_line | 60–150k | **≈ базлайн «журнал 100k»** [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Средний (25–100 чел) | AiFina | fin_journal_entry | 100–300k | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Средний | AiFina | fin_journal_line | 300k–1M | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Микро (1 точка) | AiResto | чек (→ entry) | 30–80k | 100–250 чеков/день [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Микро | AiResto | fin_journal_line | 100–300k | ~3–4 строки/чек (выручка/НДС/оплата) [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Малый (1–3 точки) | AiResto | чек | 100–300k | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Малый | AiResto | fin_journal_line | 300k–1M | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Средний (3–10 точек) | AiResto | чек | 0.5–1.5M | [UNVERIFIED-assumption — калибровка SP-14/CD] |
| Средний | AiResto | fin_journal_line | 1.5–4M | [UNVERIFIED-assumption — калибровка SP-14/CD] |

Следствия: «журнал 100k» покрывает микро/малый AiFina-год и микро-AiResto-квартал; для
AiResto-малого и всего среднего сегмента ОБЯЗАТЕЛЬНЫ дополнительные точки замера
`--rows 300000` и `--rows 1000000` (harness параметризован — это и есть смысл D7).

---

## 6. Вердикт UV-10 из harness

Порог интерактивности (рабочий, канон числа не фиксирует):
**T_warm = 200ms P95 warm, T_cold = 500ms P95 cold** на reference-железе (desktop Linux, SSD) —
[UNVERIFIED-assumption — утвердить в mini-report SP-17].

Процедура (по каждой точке volume-model: rows ∈ {100k, 300k, 1M} × dialect):

```
1. generator --rows N --seed 42  → runner (warm, cold, writer)  [+ прогон seed 43 — контроль]
2. если P95(q3, warm) ≤ T_warm И P95(q3, writer) ≤ T_warm×1.25:
       ВЕРДИКТ: on-the-fly агрегация достаточна на объёме N;
       rpt_rollup (D53) остаётся fallback-дизайном, в v1 НЕ включается для N
3. иначе:
       ВЕРДИКТ: нужен rpt_rollup на объёме N;
       обязательная проверка: P95(q5) ≤ T_warm  И  rollup-refresh(дельта 10k) ≤ 1s
       (иначе — эскалация в план: rollup не спасает, пересмотр за пределами SP-17)
4. mini-report: таблица «объём × сценарий × P95 → вердикт» + конфиг-снимок + volume-model (§5)
   → закрытие UV-10 в 00 §12.3 (замер есть, экстраполяция снята)
```

Дополнительно в mini-report: разница P95(q3 raw sqlite3) vs через Drift — цена абстракции
(UNVERIFIED-остаток RAG §4), нужна для интерпретации порога.

---

## 7. Тест-скелеты (`tools/perf/test/`)

```dart
// datagen_test.dart
void main() {
  test('same seed → идентичный датасет (checksum)', () {
    final a = checksumOf(generate(GenConfig(rows: 5000, seed: 42)));
    final b = checksumOf(generate(GenConfig(rows: 5000, seed: 42)));
    expect(a, b); // COUNT + SUM(amount_minor) + SUM(account_id*id)
  });
  test('другой seed → другой датасет той же формы', () {
    // checksum различается; rows_actual в пределах rows..rows+5; orgs/accounts те же
  });
  test('скос счетов: топ-20% счетов держат ≥70% строк', () {});
  test('даты в пределах года; entry сбалансирован (ΣD == ΣC per entry)', () {});
}

// bench_test.dart
void main() {
  test('nearest-rank: p95 из 100 отсортированных = 95-й элемент (index 94)', () {});
  test('warmup-итерации не попадают в samples', () {
    // op-счётчик: вызовов == warmup + iterations; stats.n == iterations
  });
}

// explain_gate_test.dart
void main() {
  test('q1..q5 проходят гейт на сгенерированной БД (seed 42, rows 20k)', () {});
  test('DROP INDEX idx_jl_cover → гейт кидает ExplainGateFailure для q3', () {});
}

// rollup_test.dart
void main() {
  test('инкрементальный refresh == полный пересчёт (дельта 10k, seed+1000)', () {});
  test('watermark == MAX(fin_journal_line.id) после refresh; повторный refresh — no-op', () {});
  test('status=rebuilding → читатель обязан fallback на on-the-fly путь', () {});
}
```

---

## 8. Как использовать (привязка к items)

**P2.17 (SP-17, несущий):** создать `tools/perf/` по дереву §1 (репо к этому моменту существует
— P1.1–P1.3). Порядок: schema+datagen (§2) → bench+queries+explain-гейт (§3) → сценарии
warm/cold/writer/rollup → прогоны по процедуре §6 (rows 100k обязательно; 300k/1M — по бюджету
времени, иначе зафиксировать как остаток). Deliverable: код harness + `reports/*.json` +
mini-report SP-17 = вердикт-таблица §6 + volume-model §5 + конфиг-снимок. EXPLAIN-гейт — это
Validation-пункт P2.17 «план использует индекс SQLite+PG», выполненный как assert. Прогон на
PG — информационный (тот же harness, `--dialect pg`, `journal_pg.sql`); если PG-инфры в окне
нет — пометить остатком, не блокер.

**P3.2 / H10 (контракт test-perf-strategy):** секцию «нагрузочная дисциплина» контракта
транскрибировать из §4 этого blueprint (W/M/R-числа, nearest-rank, cold/warm-разделение,
env-чеклист, «конфиг = часть результата», PRAGMA-таблица prod-vs-bench, ban-list §4 п.7).
Harness `tools/perf/` указать в контракте как НОРМАТИВНЫЙ инструмент перф-замеров SDK (D7).

**D7 (harness не one-off):** `tools/perf/` коммитится в монорепо с тестами §7 в общем CI
(тесты — да; сами бенч-прогоны в CI НЕ гонять — среда нестабильна, п.5 §4). Повторные
потребители: P5.2 (регрессия на живом `axioma_data`: заменить упрощённую схему §2 на реальную
`fin_*` — реестр `queries.dart` и bench/gate/report не меняются), SP-14 (совмещаемый датасет),
SP-18 (scoped-CTE в q3 — готовая точка инжекта RLS-предиката).

**Границы:** упрощённая схема §2 — НЕ канон 01 §6 (не копировать в `axioma_data`);
пороги §6 и все числа §5 — рабочие assumptions до калибровки; методика W/M/R — синтез
(adversarial-verify RAG №3), менять можно только через правку этого blueprint + контракта P3.2.
