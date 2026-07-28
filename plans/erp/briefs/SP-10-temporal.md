---
type: implementation-brief
slice: SP-10 temporal-on-Drift
plan: 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md §8 (спайки), §9 (IT-1)
canon: 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md §3.2, §3.8, §3.9, §8 (индексная политика), §9
risk: high
consumers: [AiResto (05-Projects/01-Products/AiResto/plans/AIRESTO/handoff.md — критпуть S1), AiFina]
created: 2026-07-11
status: ready-for-impl
---

# SP-10 temporal-on-Drift — implementation brief

> **Что это.** Спайк риска IT-1: доказать на Drift (SQLite + PG) механику лёгкой
> битемпоральности из `01_…` §3.2/§3.8 ДО того, как эпик D (D7 `TemporalRepository`)
> и эпик T (`axioma_tax`) начнут на неё опираться. Инварианты плана (I2/I3/I4,
> конвенции §3.2) **не пересматриваются** — этот brief их операционализирует.
> Результат — PoC-пакет + mini-report «подтверждён / скорректирован» в handoff.

---

## 1. Скоуп и DoD

**Доказать (формулировка master plan §8):**

1. `supersede()` в ОДНОЙ транзакции: `BEGIN IMMEDIATE` на SQLite / advisory lock на PG.
2. Property-тест non-overlap **зелёный на SQLite и PG** — блокирующий критерий IT-1.
3. Generated-column индекс по `ext`-JSON работает на обоих диалектах (планировщик его использует).
4. «Текущий срез» — частичным индексом (`WHERE superseded_by_id IS NULL`), планировщик использует.
5. Бит-в-бит паритет SQLite↔PG на одинаковой последовательности операций.

**Дополнительно (страховка P4, `01_…` §3.2/§7.1):** на PG — generated `daterange`-колонка
STORED + `EXCLUDE USING gist` (fallback для PG<18) / `WITHOUT OVERLAPS` (PG18) — raw-вставка
пересечения мимо репозитория должна падать на constraint.

**НЕ трогать:** продуктовый код, схемы модулей, custom-lint (это SP-9). PoC живёт в
`spikes/sp10_temporal/` репо `axioma_erp_sdk`, отдельный pubspec. API-сигнатура
`TemporalRepository` из §3.8 — фиксирована, не менять.

**НЕ входит в SP-10:** латентность резолвера (SP-11), trace/расчёт (эпик T), i18n-поля (SP-16).
NFR «as-of на истории 5+ лет p99 < 100 мс» (`01_…` §9.4) — замерить опционально на 100k
синтетических версий, в DoD не входит.

---

## 2. Операционализируемые инварианты (из плана, дословно)

| Инв. | Формулировка | Как enforce'ится в PoC |
|:---|:---|:---|
| I2-дисциплина | UPDATE/DELETE на темпоральных запрещены; исключение — заполнение `superseded_by_id` и закрытие `valid_to` ТОЛЬКО внутри `supersede()` | repository-слой = единственная точка записи; PG: `REVOKE UPDATE` кроме колонок `valid_to, superseded_by_id, superseded_at` |
| I3 | non-overlap валид-интервалов **активных** версий per `(rule_key, jurisdiction_id)` | прикладная проверка в транзакции supersede + PG EXCLUDE/WITHOUT OVERLAPS как страховка |
| I4 | `recorded_at` монотонно в цепочке версий; `superseded_by_id` ацикличен | supersede(): `recorded_at = max(clock.now(), prev.recorded_at + 1µs)`; ссылка только на СВЕЖЕвставленную строку ⇒ цикл невозможен по построению; тест-обход цепочки |
| Конвенция §3.2 | `valid_from DATE NOT NULL`, `valid_to DATE NULL`, семантика `[from, to)`, NULL = открыт | предикаты as-of строго `<= validAt AND (validAt < valid_to OR valid_to IS NULL)` |
| Конвенция §3.2 | ретро-поправка = новая версия с прошлым `valid_from` и свежим `recorded_at`; старая читаема as-of-knowledge | asOf(knowledgeAt) — см. §4.3 |
| RV-1 B1 | региональный override федерального правила с тем же `rule_key`, другой `jurisdiction_id` — НЕ overlap | ключ non-overlap = пара, не один rule_key |

---

## 3. Схема PoC-таблицы

Одна таблица `sp_temporal_rule` (мини-двойник `tax_rule`) + типы, дающие бит-паритет:

```
id                 TEXT PK           -- ULID (uuid v7-совместимая сортируемость, D29/ADR-023; autoincrement запрещён)
rule_key           TEXT NOT NULL
jurisdiction_id    TEXT NOT NULL     -- для таблиц без юрисдикции ключ = бизнес-ключ; в PoC всегда пара
valid_from         TEXT NOT NULL     -- ISO 'YYYY-MM-DD'; лексикографическое сравнение == хронологическое
valid_to           TEXT NULL         -- NULL = открыт; sentinel 9999-12-31 запрещён (развилка §10.6 решена: NULL)
recorded_at        INTEGER NOT NULL  -- UTC epoch МИКРОсекунды (см. ловушку Л-4)
superseded_by_id   TEXT NULL         -- FK на замещающую версию
superseded_at      INTEGER NULL      -- когда замещена (заполняется в той же транзакции, что и superseded_by_id) — см. §4.3
payload            TEXT NOT NULL     -- канонизированный JSON «тела правила»
ext                TEXT NOT NULL DEFAULT '{}'  -- JSON custom fields (для пункта DoD-3)
```

`superseded_at` — операционализация запроса §3.2 «`recorded_at ≤ K AND (superseded… > K)`»:
без него as-of-knowledge требует self-join на `recorded_at` заместителя. Это ДЕНОРМАЛИЗАЦИЯ
внутри той же транзакции supersede, не новая ось времени — инвариантов не меняет.
В mini-report зафиксировать выбор (рекомендация: колонка; альтернатива join — замерить обе).

**Индексы (политика `01_…` §8):**

```sql
CREATE INDEX sp_key_valid   ON sp_temporal_rule (rule_key, jurisdiction_id, valid_from);
CREATE INDEX sp_current     ON sp_temporal_rule (rule_key, jurisdiction_id)
                            WHERE superseded_by_id IS NULL;          -- частичный «текущий срез»
-- ext-индекс: диалект-специфично, §5
```

**PG-страховка (только PG-миграция, аддитивно — доказательство §7.2 п.3):**

```sql
ALTER TABLE sp_temporal_rule
  ADD COLUMN validity daterange GENERATED ALWAYS AS
    (daterange(valid_from::date, valid_to::date, '[)')) STORED;
CREATE EXTENSION IF NOT EXISTS btree_gist;
ALTER TABLE sp_temporal_rule ADD CONSTRAINT sp_no_overlap
  EXCLUDE USING gist (rule_key WITH =, jurisdiction_id WITH =, validity WITH &&)
  WHERE (superseded_by_id IS NULL);
```

На PG18 дополнительно попробовать `WITHOUT OVERLAPS` — в mini-report сравнить и
зафиксировать целевой вариант (managed-облака ещё живут на 16/17 ⇒ EXCLUDE — базовый путь).
Две DATE-колонки констрейнтом не покрываются — range-тип обязателен (`01_…` §3.2).

---

## 4. Алгоритм

### 4.1 `supersede()` — единственная точка записи

```dart
abstract interface class TemporalRepository<T extends TemporalRow> {
  Future<T> supersede(T newVersion, {List<String> supersedes});
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt});
}
```

Шаги (все — внутри одной транзакции; сигнатура §3.8 — фиксирована):

```
supersede(newVersion, supersedes):
  1. Захват записи:
     SQLite: открыть транзакцию как ПИСАТЕЛЬ сразу — BEGIN IMMEDIATE (ловушка Л-1)
     PG:     BEGIN; SELECT pg_advisory_xact_lock(
               hashtext(newVersion.ruleKey), hashtext(newVersion.jurisdictionId));
             -- xact-scoped: снимется на COMMIT/ROLLBACK сам; коллизия hashtext
             -- безвредна (лок грубее — корректность не страдает)
  2. active := SELECT * WHERE rule_key = :k AND jurisdiction_id = :j
                          AND superseded_by_id IS NULL
     (уже под write-локом ⇒ перечитанное не устареет до COMMIT)
  3. Валидации (нарушение ⇒ ROLLBACK + типизированная ошибка, не silent-фикс):
     a. каждый id из supersedes ∈ active            (SupersedeTargetNotActive)
     b. newVersion.validFrom < newVersion.validTo   (если valid_to != NULL) (InvalidInterval)
     c. non-overlap: интервал newVersion не пересекается ни с одним из
        (active \ supersedes) по правилу [from,to):
          overlap(a, b) := a.from < coalesce(b.to, +inf) AND b.from < coalesce(a.to, +inf)
        (OverlapViolation — это ошибка КОНТЕНТА, §3.4: не «подрезать» чужой интервал молча)
  4. recordedAt := max(clock.now(), max(active.recorded_at) + 1µs)   // I4, ловушка Л-4
  5. INSERT newVersion (id = Ulid.new(), recorded_at = recordedAt,
                        superseded_by_id = NULL, superseded_at = NULL)
  6. Для каждого old ∈ supersedes:
       UPDATE ... SET superseded_by_id = newVersion.id, superseded_at = recordedAt
       WHERE id = old AND superseded_by_id IS NULL      -- guard: affected != 1 ⇒ ROLLBACK
       -- valid_to старой версии НЕ трогаем в базовом supersede: замещение знания
       -- (ретро) сохраняет интервал; закрытие интервала — это вариант ниже
  7. COMMIT
```

**Два сценария вызова (оба через один метод, различаются данными — семантику
зафиксировать в dartdoc PoC):**

- **Закрытие интервала** («ставка X действует до D, с D — Y»): вызывающий передаёт
  `supersedes=[oldId]` и НОВУЮ версию старого правила с `valid_to = D` + отдельным
  supersede новую версию Y с `valid_from = D`. Т.е. закрытие `valid_to` — это тоже
  append новой версии строки со скорректированным интервалом, а не UPDATE интервала
  живой строки. Исключение-carve-out §3.8 («закрытие valid_to внутри supersede») в PoC
  реализовать как опциональный шаг 6b: `UPDATE old SET valid_to = :d` разрешён ТОЛЬКО
  когда старая версия одновременно получает `superseded_by_id` — проверить оба варианта,
  в mini-report рекомендовать один (критерий: replay-инвариант §3.9 п.3 не должен ломаться —
  вариант с UPDATE valid_to меняет то, что «система знала», ⇒ по умолчанию предпочесть
  чистый append; если выбран UPDATE — knowledge-срез обязан читать старый интервал
  через версию-предшественника).
- **Ретро-поправка**: новая версия с прошлым `valid_from`, свежим `recorded_at`,
  `supersedes=[oldId]`; интервалы могут совпадать — это НЕ overlap, потому что старая
  перестаёт быть активной в той же транзакции (шаг 3c исключает supersedes из проверки).

### 4.2 `asOf(validAt)` — текущее знание

```sql
SELECT * FROM sp_temporal_rule
WHERE rule_key = :k AND jurisdiction_id = :j
  AND superseded_by_id IS NULL
  AND valid_from <= :validAt
  AND (valid_to IS NULL OR :validAt < valid_to)   -- строго <: [from, to)
```

Должен ходить через частичный индекс `sp_current` (проверяется EXPLAIN-тестом О-8).

### 4.3 `asOf(validAt, knowledgeAt)` — «что система знала на K» (§3.2, кейс № 228-ФЗ)

```sql
SELECT * FROM sp_temporal_rule
WHERE rule_key = :k AND jurisdiction_id = :j
  AND recorded_at <= :K
  AND (superseded_at IS NULL OR superseded_at > :K)   -- на момент K ещё не замещена
  AND valid_from <= :validAt
  AND (valid_to IS NULL OR :validAt < valid_to)
```

Свойство: `asOf(v, knowledgeAt: now) == asOf(v)` — отдельный оракул О-5c.

---

## 5. Ext-индекс и «текущий срез» (DoD-3/DoD-4)

Семантика единая, SQL диалект-специфичен (`01_…` §5.1 п.3):

| | SQLite | PG |
|:---|:---|:---|
| Механизм | generated column + обычный индекс | expression-индекс |
| DDL | `ALTER TABLE … ADD COLUMN ext_f TEXT GENERATED ALWAYS AS (json_extract(ext, '$.plg_x.field')) VIRTUAL; CREATE INDEX … ON t(ext_f);` | `CREATE INDEX … ON t ((ext::jsonb #>> '{plg_x,field}'));` |
| Проверка | `EXPLAIN QUERY PLAN` содержит имя индекса | `EXPLAIN` показывает Index Scan (сначала `ANALYZE`; на 5 строках PG выберет seq scan — генерить ≥10k строк) |

**Внимание (ловушка Л-6):** в SQLite `ALTER TABLE ADD COLUMN` допускает только **VIRTUAL**
generated column; STORED требует пересоздания таблицы. Для индекса VIRTUAL достаточно
(индекс материализует значение). План говорит «generated column (STORED)» в контексте
PG-`daterange` (§3.2) — там ADD COLUMN STORED легален; не смешивать.

Запрос-предикат для паритета: WHERE по извлечённому значению должен давать одинаковые
строки на обоих диалектах — включить в паритет-дамп (О-7) кейс с числом и строкой в ext
(json_extract возвращает типизированное значение, `#>>` — text; сравнение в Dart-слое
делать по каноническим строкам — см. Л-7).

---

## 6. Пины библиотек (проверено RAG 2026-07-11)

Базовый лок — master plan §6 (Dart 3.12+, drift 2.34, sqlite3 v3, uuid 4.5.3, drift_postgres 1.3.x). Актуальные версии pub.dev:

| Пакет | Пин | Факт | Источник |
|:---|:---|:---|:---|
| `drift` | `2.34.1` | latest 2.34.1, 2026-07-06 — совпадает с локом §6 («drift 2.34») | https://pub.dev/api/packages/drift |
| `drift_postgres` | `1.3.1` | latest 1.3.1, 2025-06-14; линия 1.3.x из лока/R-11; deps: drift ^2.0.0, postgres ^3.0.0 | https://pub.dev/api/packages/drift_postgres |
| `postgres` | `3.5.12` | latest 3.5.12, 2026-06-11 (транзитивно из drift_postgres; advisory lock — raw SQL, отдельный API не нужен) | https://pub.dev/api/packages/postgres |
| `sqlite3` | `3.3.4` | latest 3.3.4, 2026-07-01; лок §6: «sqlite3 v3, без sqlite3_flutter_libs» | https://pub.dev/api/packages/sqlite3 |
| `uuid` | `4.5.3` | latest 4.5.3, поддерживает v7 — база ULID-генерации (D29) | https://pub.dev/api/packages/uuid |
| `clock` | `1.1.2` | latest 1.1.2, 2024-10-28 — инжектируемый `clock.now()` для recorded_at (§3.8 требует clock) | https://pub.dev/api/packages/clock |
| `kiri_check` | `1.3.1` | property-based testing, интеграция с package:test; latest 1.3.1, 2026-01-26 — живой | https://pub.dev/api/packages/kiri_check |
| `glados` | ❌ не брать | property-testing альтернатива, но latest 1.1.7 от 2023-12-04 — дремлет >2 лет | https://pub.dev/api/packages/glados |

Выбор property-фреймворка (kiri_check) — решение уровня спайка; если генераторы окажутся
неудобны для интервалов дат, допустим самописный генератор поверх `package:test` +
seeded `Random` (детерминизм по сиду обязателен — оракулы должны быть воспроизводимы).
Зафиксировать выбор в mini-report — он станет прецедентом для T7/§9.2. PG в CI спайка:
контейнер `postgres:16` (базовый путь EXCLUDE) + опционально `postgres:18` (WITHOUT OVERLAPS).
[UNVERIFIED: доступность образа postgres:18 в используемом CI — проверить на месте.]

---

## 7. Известные ловушки (где предыдущие реализации ломаются)

**Л-1. Drift `transaction()` на SQLite открывает DEFERRED-транзакцию.** Высокоуровневый
API drift не даёт выбрать `BEGIN IMMEDIATE`; supersede начинается с SELECT (шаг 2) ⇒
классический read→write upgrade и `SQLITE_BUSY` при втором соединении. Решения по убыванию
предпочтительности: (а) `database.exclusively(...)` / `executor.beginExclusive()` — drift-нативно;
(б) ручной `BEGIN IMMEDIATE`/`COMMIT` через `customStatement` на выделенном executor;
(в) первым стейтментом транзакции сделать write (dummy-touch) — хрупко, не брать.
Профили §7.1 гарантируют одного писателя на файл ПО ПОСТРОЕНИЮ, но спайк обязан доказать
безопасность и при нарушении допущения (тест О-2). Выбор (а)/(б) — главный вывод mini-report.
Источники: https://sqlite.org/lang_transaction.html , https://pub.dev/documentation/drift/latest/drift/TransactionExecutor-class.html

**Л-2. PG advisory lock должен быть xact-scoped.** `pg_advisory_lock` (session-scoped) при
падении соединения из пула остаётся висеть; использовать ТОЛЬКО `pg_advisory_xact_lock`.
Ключ — `(hashtext(rule_key), hashtext(jurisdiction_id))` (двухаргументная int4-форма);
коллизии hashtext дают лишь более грубую сериализацию — это корректно, фиксируем как норму.

**Л-3. `[from, to)` — эксклюзивность правой границы.** Ошибка №1 всех effective-dating
реализаций: `<=` вместо `<` на `valid_to` ⇒ на дату смены ставки активны ОБЕ версии.
Обязательные граничные кейсы: asOf(D−1) → старая, asOf(D) → новая; спец-вектор
31.12.2025/01.01.2026 (НДС 20→22%, §9.2 «Границы дат»).

**Л-4. Drift DateTime теряет монотонность recorded_at.** Дефолтное хранение DateTime в
drift — unix-СЕКУНДЫ (или ISO-текст опцией) ⇒ две версии в одну секунду неотличимы, I4
(монотонность в цепочке) ломается. Поэтому `recorded_at`/`superseded_at` — свои
INTEGER-колонки (UTC epoch МИКРОсекунды), маппинг в Dart вручную; плюс правило шага 4
`max(now, prev+1µs)` против NTP-скачков и одинаковых тиков. TIMESTAMPTZ из конвенции §3.2 —
логический тип; физическое представление common-denominator (INTEGER µs UTC) одинаково
на обоих движках — это и даёт бит-паритет (принцип §7.2 п.1 «ничего PG-only в колонках»).
Отклонение от буквы «TIMESTAMPTZ» зафиксировать в mini-report как уточнение представления
(семантика — UTC instant — сохранена).

**Л-5. NULL `valid_to` в предикатах и констрейнтах.** (а) `:v < valid_to` при NULL даёт
NULL ⇒ строка выпадает — всегда `valid_to IS NULL OR …`; (б) составной индекс с NULL хуже
селективен — закрыто частичным индексом текущего среза (§10.6 плана); (в) в PG
`daterange(valid_from, NULL, '[)')` корректно даёт неограниченный справа интервал —
EXCLUDE это покрывает; отдельно протестировать overlap open-ended × open-ended.

**Л-6. SQLite: `ALTER TABLE ADD COLUMN … STORED` невозможен.** Только VIRTUAL; STORED —
пересоздание таблицы. Для ext-индекса достаточно VIRTUAL (§5). Также: выражение generated
column обязано быть детерминированным; `json_extract` — ок.

**Л-7. Паритет типов JSON-извлечения.** SQLite `json_extract` возвращает INTEGER/REAL/TEXT
по содержимому; PG `#>>` — всегда text, `#>` — jsonb. Сравнение результатов паритет-дампа
делать после канонизации в Dart (единый `toCanonicalString`), не по сырым значениям драйверов.
Аналогично DATE: PG-драйвер вернёт `DateTime`/`Date`, SQLite — TEXT ⇒ канонизация обязательна.

**Л-8. Non-overlap проверяется только по АКТИВНЫМ версиям, минус supersedes.** Две ошибки
наивных реализаций: (а) проверка по всем версиям — ретро-поправка с тем же интервалом
ложно падает; (б) проверка без исключения supersedes — замещение ложно падает. Шаг 3c
формализует: `active \ supersedes`.

**Л-9. Два правила одного ключа с разной applicability и пересекающимся интервалом —
ошибка контента, НЕ задача supersede** (§3.2/§3.4): supersede не пытается их «мержить»,
он падает OverlapViolation. Легитимное сосуществование — только разные `jurisdiction_id`
(RV-1 B1) — покрыть позитивным тестом.

**Л-10. ULID не заменяет recorded_at.** id сортируем по времени генерации, но порядок
версий определяется ТОЛЬКО `recorded_at`/цепочкой `superseded_by_id` — при ретро-вставках
порядок id и порядок валидности расходятся by design. Ни один запрос не должен `ORDER BY id`
для временной семантики.

**Л-11. drift_postgres — молодой слой (риск R-11 master plan §6).** Известные трения:
multi-module + `.drift`-файлы, частичное покрытие PG-операторов; миграции — своим слоем
(D31/ADR-020, `enableMigrations: false` на Serverpod-стороне). PG-DDL страховок (§3)
писать raw `customStatement` в PG-профиле миграций, не через drift-schema API. Если спайк
упрётся в блокер drift_postgres — это ровно тот сигнал, ради которого спайк существует:
зафиксировать в mini-report contingency «тонкий свой PG-слой».

**Л-12. `REVOKE UPDATE` per-column.** PG позволяет `REVOKE UPDATE` на таблицу +
`GRANT UPDATE (valid_to, superseded_by_id, superseded_at)` роли SDK — но это работает
только если PoC подключается НЕ суперюзером/владельцем таблицы. В docker-тесте завести
две роли: migrator (owner) и app (ограниченная) — иначе страховка «проверена» вхолостую.

---

## 8. Тест-оракулы (обязаны существовать; все — на ОБОИХ диалектах, если не сказано иное)

**О-1. Property: non-overlap под последовательными операциями (DoD-2, блокирующий).**
Генератор: случайные последовательности 50–200 операций supersede над 3–5 `rule_key` ×
2–3 `jurisdiction_id`; интервалы — случайные `[from, to)` и open-ended, включая ретро
(valid_from в прошлом) и стыки впритык (`a.to == b.from` — НЕ overlap). Инвариант после
каждой операции: ∀ пары активных версий одного `(rule_key, jurisdiction_id)` интервалы
не пересекаются. Отклонённые операции (OverlapViolation) не меняют состояние (проверка
атомарности отката). Сид фиксируем/логируем.

**О-2. Конкурентный non-overlap (§9.2 «включая конкурентные»).**
PG: 2 соединения, N попыток одновременного supersede одного ключа с пересекающимися
интервалами → ровно один победитель на конфликт, итог без overlap, без deadlock/lost update.
SQLite: 2 изолята/соединения на один файл (+`busy_timeout`) → второй писатель ждёт или
получает управляемую ошибку, но НИКОГДА не создаёт overlap и не падает на upgrade-deadlock
(доказательство выбора Л-1). Оракул: итоговое состояние + отсутствие SQLITE_BUSY-паник.

**О-3. Границы дат `[from, to)` (golden, §9.2 «Границы дат»).**
Голден-вектор V-BOUNDARY: v1 `{from: 2019-01-01, to: 2026-01-01}` → supersede v2
`{from: 2026-01-01, to: null}`. Оракулы: `asOf(2025-12-31)` = v1; `asOf(2026-01-01)` = v2;
`asOf(2018-12-31)` = ∅. Дополнительно стык trio: три версии впритык — ровно один победитель
на каждую дату диапазона (перебор по дням — дешёвый full-scan оракул).

**О-4. Ретро-поправка + knowledge-срез (golden, кейс § 228-ФЗ).**
V-RETRO: t0 — insert v1 `{from: 2026-01-01, to: null}`; t1 — ретро-supersede v2
`{from: 2026-01-01, to: null, supersedes: [v1]}`. Оракулы:
(a) `asOf(2026-03-01)` = v2 (текущее знание);
(b) `asOf(2026-03-01, knowledgeAt: между t0 и t1)` = v1 — «что система знала»;
(c) `asOf(2026-03-01, knowledgeAt: до t0)` = ∅;
(d) строка v1 физически не изменена, кроме `superseded_by_id`/`superseded_at` (снапшот
колонок до/после — оракул append-only дисциплины).

**О-5. Свойства asOf.**
(a) детерминизм: два вызова подряд → идентичный результат;
(b) ∀ (validAt): |результат per ключ| ≤ 1 при непересекающихся интервалах;
(c) `asOf(v, knowledgeAt: now)` == `asOf(v)` — на всём состоянии из О-1.

**О-6. I4: монотонность и ацикличность.**
После О-1-прогона: ∀ цепочка `superseded_by_id`: recorded_at строго возрастает вдоль
цепочки; обход от любой версии достигает активной ≤ N шагов (N = длина цепочки, детект
цикла). Спровоцировать «одинаковый тик»: заморозить fake-clock (`package:clock`,
`withClock`) на двух supersede подряд → recorded_at всё равно строго возрастает (правило
`max(now, prev+1µs)` из §4.1 шаг 4).

**О-7. Бит-в-бит паритет SQLite↔PG (DoD-5).**
Один и тот же сид О-1 + все golden-векторы прогнать на обоих движках; канонический дамп
(строки, отсортированные по (rule_key, jurisdiction_id, recorded_at); значения через единый
`toCanonicalString`; JSON — канонизированный) → sha256 совпадает. Расхождение = блокер спайка.

**О-8. Планировщик использует индексы (DoD-3, DoD-4).**
На ≥10k строк (генератор из О-1, увеличенный):
(a) SQLite `EXPLAIN QUERY PLAN` запроса §4.2 содержит `sp_current`; запроса по ext-полю —
содержит ext-индекс;
(b) PG после `ANALYZE`: `EXPLAIN (FORMAT JSON)` тех же запросов содержит Index Scan /
Bitmap Index Scan по соответствующему индексу. Тест парсит план, а не «просто выполняется».

**О-9. PG-страховка ловит raw-обход (аддитивность §7.2 п.3).** Только PG:
(a) сырой INSERT пересекающейся активной версии мимо репозитория → ошибка EXCLUDE-constraint;
(b) тот же INSERT версии с `superseded_by_id != NULL` → проходит (constraint частичный);
(c) под ролью app: `UPDATE payload` → отказ (REVOKE), `UPDATE valid_to/superseded_by_id/superseded_at` → допущен (carve-out §3.8);
(d) симметричный кейс (a) на SQLite движком НЕ ловится — тест фиксирует, что ловит
repository (одна линия защиты — осознанно, ADR-015/§7.2 п.5).

**О-10. RV-1 B1 позитив.** Federal `{rule_key: K, jurisdiction: RU}` и региональный
`{rule_key: K, jurisdiction: RU-73}` с пересекающимися интервалами сосуществуют активными —
supersede не падает; `asOf` per-ключ возвращает по одной строке на юрисдикцию.

**О-11. (Опционально, вне DoD) NFR-замер.** 100k версий, 5 лет истории: p99 `asOf` <
100 мс (`01_…` §9.4) — число в mini-report как baseline для SP-11/IT-3.

### Golden-векторы (файл `spikes/sp10_temporal/golden/sp10.cases.json`)

Минимум: V-BOUNDARY (О-3), V-RETRO (О-4), V-NDS-2026 (31.12.2025→01.01.2026, 20→22% —
двойник кейса §9.2/§9.3), V-B1 (О-10), V-CLOSE (закрытие интервала по выбранному в §4.1
варианту — вектор фиксирует выбранную семантику для IT-3). Формат: `{ops: […], asOfChecks:
[{validAt, knowledgeAt?, expectIds}]}` — исполняются одним раннером на обоих диалектах;
эти же векторы переезжают в D7 (IT-3) как regression-suite — писать переносимо.

---

## 9. Выход спайка (mini-report, master plan §9 IT-1)

Обязательные пункты вердикта «подтверждён/скорректирован»:

1. Способ IMMEDIATE-транзакции в Drift (Л-1: exclusively vs raw BEGIN IMMEDIATE) — выбранный,
   с измеренным поведением под конкуренцией.
2. `superseded_at`-колонка vs join — выбранный вариант as-of-knowledge (+ след в схему D7).
3. Семантика «закрытия интервала» (§4.1: чистый append vs carve-out UPDATE valid_to) —
   рекомендация для ADR-014-финализации.
4. EXCLUDE (PG16) vs WITHOUT OVERLAPS (PG18) — целевой констрейнт.
5. Property-фреймворк (kiri_check vs самопис) — прецедент для T7.
6. Блокеры/трения drift_postgres (R-11) — сработал ли contingency.
7. Все оракулы О-1..О-10: зелёные/красные, сиды, числа О-11 (если мерили).

Статус-борд master plan §8 (строка SP-10) обновить в конце итерации; конфликт входов с
планом — план главнее, конфликт зафиксировать в handoff.
