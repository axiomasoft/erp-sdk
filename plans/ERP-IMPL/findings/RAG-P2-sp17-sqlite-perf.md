---
type: rag-finding
plan: ERP-IMPL
cluster: SP-17/UV-10 — перф SQLite семантического слоя (агрегат + multi-hop join + PDP-предикат, «журнал 100k», P95)
items: [P2.17, P3.2, P5.2]
verified: 2026-07-12
tools: [perplexity-web (4 запроса), WebFetch sqlite.org (2 верификации первоисточника)]
sources:
  - https://sqlite.org/optoverview.html
  - https://sqlite.org/queryplanner.html
  - https://sqlite.org/lang_analyze.html
  - https://sqlite.org/pragma.html
  - https://sqlite.org/withoutrowid.html
  - https://sqlite.org/isolation.html
  - https://www.citusdata.com/blog/2018/10/31/materialized-views-vs-rollup-tables/
  - https://www.cs.utexas.edu/~vijay/papers/apsys17-sqlite.pdf
  - https://dataloader.substack.com/p/incremental-data-processing-the-patterns
  - https://medium.com/@aaronbannin/dbt-incremental-cookbook-d70331ef879a
  - https://www.tinybird.co/blog/roll-up-data-with-materialized-views
  - https://developer.android.com/topic/performance/sqlite-performance-best-practices
  - https://www.moss.dev/benchmarks
---

# RAG-P2: SQLite perf для семантического слоя (SP-17/UV-10, harness D7)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата проверки |
|:---|:---|:---|:---|
| SQLite исполняет джойны ТОЛЬКО как nested loops; порядок циклов + covering index решают всё на 100k–1M строк | ✅ подтверждено | sqlite.org/optoverview.html, queryplanner.html | 2026-07-12 |
| «Aggregate-before-join» (пред-агрегация fact-таблиц в CTE, затем join маленьких результатов) — главный паттерн для профиля «агрегат+джойн»; убирает row explosion | ✅ подтверждено (PPLX-синтез поверх sqlite.org) | optoverview + dba.stackexchange/288893 | 2026-07-12 |
| Covering index (join-ключ первым, затем фильтр/группировка/агрегируемая колонка) позволяет закрыть агрегат без чтения тела таблицы | ✅ подтверждено | sqlite.org/queryplanner.html | 2026-07-12 |
| `PRAGMA optimize` рекомендации: long-lived connection → `PRAGMA optimize=0x10002;` при открытии + периодически `PRAGMA optimize;`; short-lived → перед закрытием; всегда — после CREATE INDEX/schema change; analysis_limit ставится автоматически | ✅ подтверждено ПЕРВОИСТОЧНИКОМ | sqlite.org/pragma.html#pragma_optimize | 2026-07-12 |
| WITHOUT ROWID для таблицы с одиночным `INTEGER PRIMARY KEY` — **НЕТ выгоды**, обычная rowid-таблица быстрее (цитата доки). Выгода только для composite/non-integer PK при строке < ~1/20 page (~200 байт при 4KiB) | ✅ подтверждено ПЕРВОИСТОЧНИКОМ; **пример из PPLX-ответа №1 (`users` c `id INTEGER PRIMARY KEY ... WITHOUT ROWID`) — ОШИБОЧЕН, не копировать** | sqlite.org/withoutrowid.html | 2026-07-12 |
| Materialized views в SQLite нативно НЕТ; prior art = rollup-таблица + watermark + `INSERT ... ON CONFLICT DO UPDATE` (Citus-паттерн), портируется 1:1 | ✅ подтверждено | citusdata.com blog 2018 | 2026-07-12 |
| Watermark обновлять в ТОЙ ЖЕ транзакции, что и запись rollup — иначе double-processing/gaps | ✅ подтверждено | dataloader.substack + dbt cookbook | 2026-07-12 |
| Простой watermark корректен только для append-only базы; updates задним числом → compensating rows или bounded-window recompute или rebuild | ✅ подтверждено | dataloader.substack, tinybird | 2026-07-12 |
| Смена одного параметра конфига SQLite сдвигает перф до 11.8x, комбинация — до 28x → конфиг (PRAGMAs, версия, флаги компиляции) обязан быть ЧАСТЬЮ отчёта замера | ✅ подтверждено (цифры из статьи 2017 — порядок величин, не догма) | APSys'17 utexas.edu paper | 2026-07-12 |
| P95 требует ≥1000 измеренных операций на кейс (P95 от 1000 = 50 худших сэмплов); фиксированный warmup; 5+ независимых прогонов; медиана run-level P95 | ✅ подтверждено (best practice синтез) | APSys'17 + moss.dev | 2026-07-12 |
| WAL: читатели не блокируют писателя и наоборот; каждый reader — snapshot isolation на момент старта | ✅ подтверждено ПЕРВОИСТОЧНИКОМ | sqlite.org/isolation.html | 2026-07-12 |
| Долгоживущий read-tx пинит WAL → checkpoint starvation → WAL растёт неограниченно → деградация чтения. Митигация: короткие read-tx + `wal_checkpoint(RESTART/TRUNCATE)` по порогу размера `-wal` | ✅ подтверждено | sqlite.org/isolation.html + PPLX-синтез | 2026-07-12 |
| При умеренной записи и коротких read-tx добавка к read-latency от конкурентного писателя — субмиллисекундная | ⚠️ правдоподобно, численно [UNVERIFIED] — замерить сценарием B harness'а | PPLX-синтез без прямого бенча | 2026-07-12 |

## 2. Cookbook для исполнителя (P2.17)

### 2.1 Harness: методика (D7 — повторяемый, не one-off)

Параметры по умолчанию (зашить как CLI-дефолты, печатать в отчёт):
- **Warmup W = 10** итераций (отбрасываются), **замер M = 1000** итераций на кейс (если один прогон запроса > 500ms — снизить до M=200, но поднять число прогонов), **R = 5** независимых прогонов процесса. Итоговый P95 = медиана из 5 run-level P95 + разброс (min/max).
- Перцентиль — nearest-rank по отсортированному списку: `sorted[ceil(p*n)-1]`.
- **Seed обязателен и печатается**: генератор датасета детерминирован (`Random(seed)`), Validation P2.17 «harness повторно запускается на новом seed» = запуск с `--seed 43` даёт свежий датасет той же формы.
- **Cold vs warm не смешивать**: warm = та же connection после warmup (дефолтная серия); cold = отдельная серия с переоткрытием БД (и это два разных числа в отчёте).

```dart
// tools/perf/lib/bench.dart
import 'dart:math';

class BenchStats {
  final Duration p50, p95, p99;
  final int n;
  BenchStats(this.p50, this.p95, this.p99, this.n);
}

Duration _pct(List<Duration> sorted, double p) =>
    sorted[((p * sorted.length).ceil() - 1).clamp(0, sorted.length - 1)];

Future<BenchStats> bench(Future<void> Function() op,
    {int warmup = 10, int iterations = 1000}) async {
  for (var i = 0; i < warmup; i++) await op();
  final samples = <Duration>[];
  final sw = Stopwatch();
  for (var i = 0; i < iterations; i++) {
    sw..reset()..start();
    await op();
    sw.stop();
    samples.add(sw.elapsed);
  }
  samples.sort();
  return BenchStats(_pct(samples, .50), _pct(samples, .95), _pct(samples, .99), samples.length);
}
```

```dart
// tools/perf/lib/datagen.dart — генератор «журнал 100k», детерминизм по seed
final rng = Random(seed); // seed из args, default 42
// Фиксировать: число org (PDP-селективность!), счётов (~200, скошенно: 20% счетов = 80% строк),
// период 12 мес равномерно, 100_000 строк journal_line при ~25_000 journal_entry.
// Вставка: батчами по 1000 в одной транзакции (иначе генерация датасета сама станет бенчем).
```

Отчёт — YAML, конфиг = часть результата (иначе невоспроизводимо, см. вердикт 28x):

```yaml
# tools/perf/reports/sp17-<date>-seed<N>.yaml
env: {cpu: ..., governor: performance, os: ..., disk: ...}
sqlite: {version: "<select sqlite_version()>", compile_options: "<PRAGMA compile_options>"}
pragmas: {journal_mode: wal, synchronous: NORMAL, cache_size: -64000, temp_store: MEMORY, foreign_keys: ON}
dataset: {seed: 42, journal_entries: 25000, journal_lines: 100000, orgs: 5, accounts: 200}
method: {warmup: 10, iterations: 1000, runs: 5, percentile: nearest-rank}
results:
  metric_query_warm: {p50_us: ..., p95_us: ..., p99_us: ...}
  metric_query_cold: {...}
  metric_query_concurrent_writer: {...}
  rollup_refresh_10k_delta: {...}
```

Пиннинг окружения перед прогоном (в README harness'а + проверка в раннере):
```bash
sudo cpupower frequency-set -g performance   # выключить scaling
# не гонять на busy system volume; ничего фонового; тот же диск между прогонами
```

**EXPLAIN QUERY PLAN — автоматический гейт**, не глазами: раннер исполняет `EXPLAIN QUERY PLAN <metric-query>` и падает, если в плане есть `SCAN journal_line` без `USING ... INDEX` (Validation P2.17 «план использует индекс» становится assert'ом). На PG аналогично: `EXPLAIN` не содержит `Seq Scan` по fact-таблице.

### 2.2 Индекс-стратегия под профиль «агрегат + multi-hop join + PDP-предикат»

Профиль: `SUM(amount_minor)` по счетам за период, journal_entry→journal_line (multi-hop через entry), PDP-предикат (`org_id`/`branch_id`) в WHERE.

```sql
-- Драйвер-таблица: PDP-колонки ПЕРВЫМИ, затем диапазон дат (range — последним в префиксе!)
CREATE INDEX idx_je_pdp_period ON journal_entry (org_id, branch_id, posted_at);
-- Fact: join-ключ первым, затем группировка, затем агрегируемое = COVERING
CREATE INDEX idx_jl_cover ON journal_line (entry_id, account_id, side, amount_minor);
```

Форма запроса — aggregate-before-join, PDP-скоуп как маленький драйвер-CTE:

```sql
WITH scoped AS (               -- PDP-предикат инжектится сюда (SP-18-стык)
  SELECT id FROM journal_entry
  WHERE org_id = ?1 AND branch_id IN (/*pdp*/) AND posted_at >= ?2 AND posted_at < ?3
)
SELECT l.account_id,
       SUM(CASE WHEN l.side='D' THEN l.amount_minor ELSE 0 END) AS debit_minor,
       SUM(CASE WHEN l.side='C' THEN l.amount_minor ELSE 0 END) AS credit_minor
FROM scoped s JOIN journal_line l ON l.entry_id = s.id
GROUP BY l.account_id;
```

Правила:
- PDP-предикат должен ложиться на ВЕДУЩИЕ колонки индекса драйвер-таблицы — иначе full scan до фильтра.
- Не оборачивать индексируемые колонки в выражения в WHERE (блокирует индекс).
- Коррелированные подзапросы-счётчики в SELECT (`(SELECT COUNT(*) ...)` на строку) — запрещены, переписывать в JOIN+GROUP BY.
- После генерации датасета и создания индексов: `PRAGMA analysis_limit=1000; ANALYZE;` — без статистики планировщик промахивается по кардинальности на скошенных данных.
- WITHOUT ROWID: **НЕ** применять к journal_entry/journal_line (int PK — выгоды нет, см. вердикт). Легально только для узких rollup-таблиц с composite PK (ниже).

### 2.3 Rollup-паттерн: rpt_rollup + watermark (Citus-паттерн, портирован)

```sql
CREATE TABLE rpt_rollup_state (
  rollup_name  TEXT PRIMARY KEY,
  watermark_id INTEGER NOT NULL DEFAULT 0,   -- монотонный id journal_line
  def_version  INTEGER NOT NULL,             -- версия определения rollup в коде
  status       TEXT NOT NULL DEFAULT 'valid',-- valid | rebuilding | invalid
  last_error   TEXT,
  refreshed_at TEXT
);

CREATE TABLE rpt_turnover_daily (
  org_id       INTEGER NOT NULL,
  account_id   INTEGER NOT NULL,
  day          TEXT    NOT NULL,             -- ISO 'YYYY-MM-DD'
  debit_minor  INTEGER NOT NULL DEFAULT 0,
  credit_minor INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (org_id, account_id, day)
) WITHOUT ROWID;  -- composite PK + строка ~40 байт < 200 байт лимита → легальный случай
```

Инкрементальный refresh — ОДНА транзакция (watermark атомарно с данными):

```sql
BEGIN IMMEDIATE;
INSERT INTO rpt_turnover_daily (org_id, account_id, day, debit_minor, credit_minor)
SELECT e.org_id, l.account_id, date(e.posted_at),
       SUM(CASE WHEN l.side='D' THEN l.amount_minor ELSE 0 END),
       SUM(CASE WHEN l.side='C' THEN l.amount_minor ELSE 0 END)
FROM journal_line l JOIN journal_entry e ON e.id = l.entry_id
WHERE l.id > (SELECT watermark_id FROM rpt_rollup_state WHERE rollup_name='turnover_daily')
GROUP BY 1, 2, 3
ON CONFLICT (org_id, account_id, day) DO UPDATE SET
  debit_minor  = debit_minor  + excluded.debit_minor,
  credit_minor = credit_minor + excluded.credit_minor;

UPDATE rpt_rollup_state
   SET watermark_id = (SELECT COALESCE(MAX(id), 0) FROM journal_line),
       refreshed_at = datetime('now'), status = 'valid'
 WHERE rollup_name = 'turnover_daily';
COMMIT;
```

Подводные камни (все — из prior art, проверено):
- `BEGIN IMMEDIATE` обязателен: MAX(id) и дельта считаются в одном снапшоте, конкурентный писатель не вклинится между SELECT и UPDATE.
- Паттерн корректен ТОЛЬКО при append-only журнале. Корректировки задним числом — как compensating rows (сторно новой строкой с новым id) → watermark остаётся валидным. Это согласуется с темпоральной моделью I3/I4 (supersede = новая строка). UPDATE-in-place строки журнала ломает rollup молча — запретить на уровне контракта.
- Rebuild-протокол: `status='rebuilding'` → `DELETE FROM rpt_turnover_daily` → полный прогон (watermark от 0, чанками) → `status='valid'`. Триггеры rebuild: `def_version` в коде ≠ в state; N подряд неудачных refresh (`status='invalid'` + last_error); обнаруженный update-in-place.
- Читатель rollup'а проверяет `status`: `!= 'valid'` → fallback на on-the-fly агрегацию по базе (медленный, но корректный путь).
- Диалект-паритет (R-3): `ON CONFLICT ... DO UPDATE` работает и в SQLite (3.24+), и в PostgreSQL — ядро паттерна переносимо. Расходятся ТОЛЬКО `date()`/`datetime('now')` (PG: `posted_at::date` / `now()`) — держать в dialect-слое axioma_data, не в общем SQL.

### 2.4 PRAGMA: перф-прогоны vs прод

| PRAGMA | Bench-профиль | Прод | Комментарий |
|:---|:---|:---|:---|
| `journal_mode=WAL` | ✅ | ✅ | единый режим везде, иначе замер нерепрезентативен |
| `synchronous=NORMAL` | ✅ | ✅ | баланс; в WAL безопасен (durability одной последней tx при power loss) |
| `cache_size=-64000` (64MB) | ✅ фикс. значение в отчёт | ✅ настраиваемо | негативное значение = KiB |
| `temp_store=MEMORY` | ✅ | ✅ | помогает GROUP BY/ORDER BY с temp-структурами |
| `foreign_keys=ON` | ✅ **как в проде** | ✅ | выключить в бенче = замерить не тот продукт |
| `optimize=0x10002` при открытии + `optimize` периодически | ✅ | ✅ | рекомендация первоисточника для long-lived connections |
| `analysis_limit=1000; ANALYZE` | ✅ после генерации данных | после миграций | |
| `synchronous=OFF` | ❌ НИКОГДА | ❌ | порча БД при сбое; исказит сравнение с продом |
| `journal_mode=MEMORY/OFF` | ❌ | ❌ | то же |
| `locking_mode=EXCLUSIVE` | ❌ | ❌ | убивает конкурентных читателей — не наш профиль |
| `mmap_size` | ⚠️ отдельная серия, если исследуем | ⚠️ | платформозависимая вариативность; выигрыш [UNVERIFIED] |

### 2.5 Сценарий B: конкурентный писатель (WAL)

- Фоновый isolate: батч-вставки в journal_line (напр. 100 строк/сек) во время замера read-P95.
- Read-tx держать КОРОТКИМИ (один запрос = одна неявная tx); долгоживущий read-tx в замере = checkpoint starvation = нерепрезентативный рост WAL.
- Раннер логирует размер `-wal` файла до/после серии; между прогонами `PRAGMA wal_checkpoint(TRUNCATE);` — нормализация состояния (иначе прогон N+1 стартует с распухшим WAL и P95 плывёт).
- Ожидание (проверить замером): добавка к P95 малая при wal_autocheckpoint (default 1000 страниц) и коротких read-tx; если WAL растёт — искать долгий снапшот.

## 3. Что это меняет для плана

**P2.17 (SP-17, несущий):**
- Deliverable-структура: `tools/perf/` = `datagen.dart` (seed CLI) + `bench.dart` + `runner.dart` + `reports/*.yaml`; `spikes/sp17_semantic_perf/` — сам metric-запрос, схема, mini-report. Методика §2.1 закрывает D7 «повторяемый harness» дословно.
- Validation «план использует индекс SQLite+PG» — автоматизировать как EXPLAIN-гейт (§2.1), не ручная проверка.
- В матрицу замеров добавить 4 кейса: warm, cold, concurrent-writer (§2.5), rollup-refresh (дельта 10k строк) — все четыре нужны downstream (SP-14/UI/cloud-ускоритель).
- rpt_rollup из §2.3 — брать как есть; `WITHOUT ROWID` ТОЛЬКО на rollup (composite PK, узкая строка), НЕ на журнал — PPLX-пример с int PK ошибочен, первоисточник однозначен.
- Конфиг-снимок (sqlite_version + compile_options + pragmas) — обязательная секция mini-report (чувствительность до 28x).

**P3.2 (test-perf-strategy контракт):**
- Секцию «нагрузочная дисциплина» наполнить из §2.1: W/M/R-числа, nearest-rank перцентиль, cold/warm-разделение, env-чеклист (governor/диск/фон), YAML-схема отчёта, «конфиг = часть результата».
- PRAGMA-политика prod-vs-bench (§2.4) — как таблица контракта; правило «foreign_keys в бенче как в проде».
- Диалект-паритет для перф: SQLite — обязательный замер, PG — информационный (тот же harness, тот же EXPLAIN-гейт, отдельные пороги).

**P5.2 (axioma_data, reporting-сублой D9, косвенно):**
- Контрактное требование append-only/compensating-rows для журнала — предусловие watermark-rollup'а (§2.3); update-in-place ломает rpt_* молча. Согласовать с TemporalRepository (supersede = новая строка → совместимо).
- `date()` vs `::date` — в dialect-слой.

## 4. [UNVERIFIED]-остатки

| Что | Почему не проверено | Как проверить позже |
|:---|:---|:---|
| Включён ли `SQLITE_ENABLE_STAT4` в bundled-сборке пакета `sqlite3`/`sqlite3_flutter_libs` (влияет на качество статистики при скошенных данных) | не проверял pub.dev/исходники сборки в этом окне | в harness: `PRAGMA compile_options;` первой строкой отчёта — самопроверка на живой сборке |
| Абсолютные P95-значения на «журнале 100k» | внешних бенчей нашего профиля нет; это и есть цель SP-17 | замер harness'ом |
| Субмиллисекундная добавка read-latency при конкурентном писателе | PPLX-синтез без первичного бенча | сценарий B (§2.5) |
| Оверхед Drift 2.34.1 (query builder + isolate port) vs сырой `sqlite3` на этом профиле | context7 не опрашивал (приоритет — окно PPLX) | harness: замерить оба пути (raw и через Drift) — разница = цена абстракции, нужна для интерпретации порога UV-10 |
| Цифры 11.8x/28x — статья 2017 г. | качественно валидно (конфиг-чувствительность), множители могли измениться | не критично; при желании — свежий бенч в окне следующей RAG-сессии |
| Выигрыш `mmap_size` на Linux desktop для read-heavy | платформозависимо, источники расходятся | отдельная серия harness'а с `mmap_size=268435456` vs 0 |

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений: WebFetch первоисточников (sqlite.org × 3, citusdata.com, moss.dev) + извлечение текста самого PDF APSys'17 (pdftotext).

| № | Утверждение (кратко) | Вердикт | Источник |
|:--|:---|:---|:---|
| 1 | WITHOUT ROWID при одиночном INTEGER PK не даёт выгоды (rowid быстрее); выгода — composite/non-integer PK при строке <~1/20 page; PPLX-пример с int PK ошибочен | ✅ ПОДТВЕРЖДЕНО первоисточником: «ordinary rowid tables will run faster in that case»; «non-integer or composite PRIMARY KEYs»; «less than about 1/20th the size of a database page». Cookbook (§2.2/§2.3) коррекцию соблюдает | sqlite.org/withoutrowid.html (WebFetch, 2026-07-12) |
| 2 | Materialized views в SQLite нет; prior art = rollup + watermark + ON CONFLICT DO UPDATE (Citus); append-only-предпосылка; ON CONFLICT переносим на PG | ✅ ПОДТВЕРЖДЕНО. Нет MV: грамматика CREATE VIEW без MATERIALIZED (lang_createview.html), omitted.html MV не упоминает. Citus-паттерн дословно: `ON CONFLICT (day, page) DO UPDATE SET views = views + EXCLUDED.views` + watermark. UPSERT: SQLite 3.24.0 (2018-06-04), «follows the syntax established by PostgreSQL» → R-3 ок. Нюанс: «в одной транзакции» и append-only-оговорка в статье Citus явно НЕ проговорены — это корректностное дополнение из вторичных источников (логически обязательное, не противоречит) | sqlite.org/lang_createview.html + omitted.html + lang_upsert.html; citusdata.com blog 2018 (WebFetch, 2026-07-12) |
| 3 | Конфиг сдвигает перф 11.8x/28x → конфиг-снимок обязателен; P95 ≥1000 измерений, warmup, 5+ прогонов, медиана run-level P95, seed, cold/warm раздельно | ⚠️ ЧАСТИЧНО: цифры и «репортить конфиг» ✅ подтверждены текстом самой статьи («…by 11.8X… up to a 28X difference»); НО методика P95 в статье ОТСУТСТВУЕТ (там «average of ten runs», без перцентилей), а moss.dev/benchmarks — маркетинговая страница vector-search движка Moss (не SQLite, не методологический канон; p95/warmup там лишь пример употребления). Правильный статус W/M/R-методики: авторский best-practice синтез, не «confirmed по источникам» — вердикт в строке 1 таблицы §1 («P95 требует ≥1000…») понизить до «⚠️ синтез, источниками не закреплён». Сама методика инженерно разумна, применять можно | pdftotext apsys17-sqlite.pdf (cs.utexas.edu) + moss.dev/benchmarks (WebFetch, 2026-07-12) |
