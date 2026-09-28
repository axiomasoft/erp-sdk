---
type: rag-finding
plan: ERP-IMPL
spike: SP-10
topic: temporal-on-Drift — supersede-транзакция, non-overlap, generated/partial индексы, PG-страховки
verified: 2026-07-12
sources:
  - https://pub.dev/packages/drift/changelog
  - https://pub.dev/packages/sqlite3/changelog
  - https://pub.dev/packages/drift
  - https://pub.dev/packages/drift_postgres
  - https://pub.dev/packages/postgres
  - https://drift.simonbinder.eu/dart_api/transactions/
  - https://drift.simonbinder.eu/dart_api/tables/
  - https://drift.simonbinder.eu/platforms/vm/
  - https://drift.simonbinder.eu/platforms/postgres/
  - https://github.com/simolus3/drift/issues/3794
  - https://github.com/simolus3/drift/issues/3830
  - https://www.postgresql.org/about/news/postgresql-18-released-3142/
  - https://www.postgresql.org/support/versioning/
  - https://sqlite.org/gencol.html
  - https://sqlite.org/json1.html
---

# RAG-P2-sp10 — temporal-on-Drift (SP-10)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата |
|:---|:---|:---|:---|
| drift latest = **2.34.1** (MIT, verified publisher) | ✅ CONFIRMED | pub.dev/packages/drift | 2026-07-12 |
| **drift 2.34.0: `transaction()` теперь открывается через `BEGIN IMMEDIATE`** — нативно, без workaround | ✅ CONFIRMED (changelog, дословно: «Use `BEGIN IMMEDIATE` to start transactions») | pub.dev/packages/drift/changelog | 2026-07-12 |
| До 2.34 drift использовал deferred BEGIN; ручной `customStatement('BEGIN IMMEDIATE')` ломал стрим-апдейты и был единственным обходом | ✅ CONFIRMED (docs + issue #3794) | drift.simonbinder.eu/dart_api/transactions + github #3794 | 2026-07-12 |
| **sqlite3 3.4.0 (опубликован 2026-07-12): «Reset statements after `execute` and `select`»** — фикс «wedged connection» после SQLITE_BUSY_SNAPSHOT при statement cache (issue #3830); бандлит SQLite **3.53.3** | ✅ CONFIRMED (changelog) | pub.dev/packages/sqlite3/changelog | 2026-07-12 |
| `busy_timeout` НЕ спасает от lock-upgrade race deferred-транзакций и от SQLITE_BUSY_SNAPSHOT — SQLite не ретраит upgrade; помогает только ожиданию на `BEGIN IMMEDIATE` | ✅ CONFIRMED (семантика SQLite + issue-тред) | github #3794, sqlite.org | 2026-07-12 |
| WAL: много читателей, **ровно один писатель**; drift рекомендует WAL для мульти-изолятов | ✅ CONFIRMED | drift.simonbinder.eu/platforms/vm | 2026-07-12 |
| **PostgreSQL 18 выпущен 2025-09-25, supported (EOL 2030-11), prod-ready** | ✅ CONFIRMED | postgresql.org/about/news/postgresql-18-released-3142, /support/versioning | 2026-07-12 |
| PG18: `PRIMARY KEY (key, valid_range WITHOUT OVERLAPS)` / `UNIQUE (... WITHOUT OVERLAPS)`; колонка — range/multirange; пустые range запрещены; под капотом GiST, нужен `btree_gist` для скалярных `=` | ✅ CONFIRMED | postgresql.org + rockdata.net | 2026-07-12 |
| PG16/17 fallback: `EXCLUDE USING gist (key WITH =, valid_range WITH &&)` + `CREATE EXTENSION btree_gist` | ✅ CONFIRMED (классический паттерн) | red-gate.com, postgresql docs | 2026-07-12 |
| SQLite generated columns с 3.31; **STORED индексируется обычным индексом, VIRTUAL — expression-индексом; планировщик использует индекс, если предикат матчит имя колонки** (или точное выражение) | ✅ CONFIRMED | sqlite.org/gencol.html | 2026-07-12 |
| SQLite: `ALTER TABLE ADD COLUMN` **нельзя** для STORED (только VIRTUAL); generated column не может быть в PRIMARY KEY, без DEFAULT, выражение детерминированное | ✅ CONFIRMED | sqlite.org/gencol.html | 2026-07-12 |
| `json_extract`: отсутствующий путь / JSON null → SQL NULL; `col = ?` не матчит NULL (нужен `IS NULL`); аффинность берётся из декларации колонки, не из выражения | ✅ CONFIRMED | sqlite.org/json1.html, gencol.html | 2026-07-12 |
| Drift DSL: `generatedAs(expr, stored: true)`; партиальный индекс — `@TableIndex.sql('CREATE INDEX ... WHERE ...')` (валидируется на билде); табличные ограничения — `customConstraints` | ✅ CONFIRMED | drift.simonbinder.eu/dart_api/tables | 2026-07-12 |
| drift_postgres latest = **1.3.1 (~13 мес., середина 2025)**, зависит от postgres ^3.0.0; postgres latest = **3.5.12** | ✅ CONFIRMED | pub.dev | 2026-07-12 |
| **Migrator API drift — SQLite-specific**; для PG официальная рекомендация — отдельный инструмент миграций (drift лишь ведёт `__schema`) | ✅ CONFIRMED | drift.simonbinder.eu/platforms/postgres | 2026-07-12 |
| `pg_advisory_xact_lock`: transaction-scoped, авто-release на commit/rollback, безопасен при PgBouncer transaction pooling; `hashtext()` — 32-бит (коллизии), лучше 2-int форма `(namespace, key)` или клиентский 64-бит hash | ✅ CONFIRMED | postgresql.org docs + практика | 2026-07-12 |
| Мульти-диалект: `build.yaml → drift_dev.options.sql.dialects: [sqlite, postgres]` | ✅ CONFIRMED | drift.simonbinder.eu/platforms/postgres | 2026-07-12 |

**Gates decision:** drift ≥ 2.34.0 (BEGIN IMMEDIATE из коробки — убирает целый пласт работы в P2.10) · sqlite3 ≥ 3.4.0 (иначе прод-класс бага wedged connection) · PG18 доступен, но drift_postgres/Migrator диктуют отдельные SQL-миграции для PG-страховок (P5.2).

## 2. Cookbook для исполнителя

### 2.1 Пины версий (pubspec.yaml)

```yaml
dependencies:
  drift: ^2.34.1          # >=2.34.0 ОБЯЗАТЕЛЬНО: transaction() = BEGIN IMMEDIATE
  sqlite3: ^3.4.0         # >=3.4.0 ОБЯЗАТЕЛЬНО: reset statements on error path (фикс #3830)
  drift_postgres: ^1.3.1
  postgres: ^3.5.12

dev_dependencies:
  drift_dev: ^2.34.1
  build_runner: ^2.4.0
```

```yaml
# build.yaml — мульти-диалектная генерация
targets:
  $default:
    builders:
      drift_dev:
        options:
          sql:
            dialects:
              - sqlite
              - postgres
```

### 2.2 Открытие SQLite: WAL + busy_timeout

```dart
QueryExecutor openSqlite(File file) {
  return NativeDatabase.createInBackground(
    file,
    setup: (db) {
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA busy_timeout = 5000;'); // ждать писателя на BEGIN IMMEDIATE, не падать сразу
      db.execute('PRAGMA foreign_keys = ON;');
    },
    // readPool: 4, // опционально: пул read-изолятов, безопасно при WAL
  );
}
```

Подводный камень: `busy_timeout` работает ТОЛЬКО потому, что drift ≥ 2.34 берёт write-lock сразу на `BEGIN IMMEDIATE`. На deferred-транзакциях (drift < 2.34) upgrade-гонка давала мгновенный SQLITE_BUSY, timeout не помогал. НЕ городить ручной `customStatement('BEGIN IMMEDIATE')` — уже не нужно и ломает stream-батчинг drift.

### 2.3 Drift-таблица с temporal-колонками

```dart
class TaxRules extends Table {
  late final id = integer().autoIncrement()();
  late final businessKey = text()();                 // например 'vat:ru:standard'
  // Полуинтервал [validFrom, validTo): validTo IS NULL = открытый конец
  late final validFrom = dateTime()();
  late final validTo = dateTime().nullable()();
  late final recordedAt = dateTime()();              // bitemporal: когда записано
  late final supersededById =
      integer().nullable().references(TaxRules, #id)();
  late final ext = text().withDefault(const Constant('{}'))(); // JSON extension bag
}
```

Камень (PG-паритет): `dateTime()` drift на PG не рекомендован (docs platforms/postgres) — для PG-пути либо `PgTypes.timestampWithTimezone` через `DialectAwareSqlType`, либо хранить epoch-микросекунды `int64` (проще для бит-в-бит паритета: деньги уже int minor units — время тоже int).

### 2.4 Индексы: partial «текущий срез» + generated по JSON

```dart
// Партиальный УНИКАЛЬНЫЙ индекс: ровно один текущий срез на business_key.
// Это и есть декларативный non-overlap-инвариант «текущего», работает на ОБОИХ диалектах.
@TableIndex.sql('''
  CREATE UNIQUE INDEX tax_rules_current
    ON tax_rules (business_key)
    WHERE superseded_by_id IS NULL;
''')
// Покрывающий индекс темпоральных выборок "as of T"
@TableIndex.sql('''
  CREATE INDEX tax_rules_validity
    ON tax_rules (business_key, valid_from);
''')
class TaxRules extends Table { /* как выше */ }
```

Generated-колонка по JSON ext — SQLite DDL (в `.drift`-файле или миграции, НЕ через Dart `generatedAs` с `CustomExpression` — сырой SQL не переносим между диалектами):

```sql
-- SQLite: при CREATE TABLE можно STORED; через ALTER — ТОЛЬКО VIRTUAL
ALTER TABLE tax_rules ADD COLUMN rate_ppm INTEGER
  GENERATED ALWAYS AS (CAST(json_extract(ext, '$.rate_ppm') AS INTEGER)) VIRTUAL;
CREATE INDEX tax_rules_rate ON tax_rules (rate_ppm);
```

Камни SQLite generated-по-JSON:
- планировщик использует индекс, когда WHERE ссылается на ИМЯ колонки (`rate_ppm = ?`); запрос через `json_extract(...)` или `->>` может НЕ взять индекс — в запросах использовать только колонку;
- отсутствующий путь / JSON null → SQL NULL; `= ?` NULL не находит — искать `IS NULL`;
- аффинность задаёт декларация (`INTEGER`) — строка `"123"` в JSON коэрцится, нечисловая строка останется TEXT: валидировать ext на записи;
- generated нельзя в PRIMARY KEY, нельзя DEFAULT, выражение только детерминированное (json_* — ок).

Для чисто-Dart-выражений (не JSON) DSL-вариант переносим:

```dart
late final area = integer().generatedAs(length * width, stored: true)();
```

### 2.5 supersede() — одна транзакция, оба диалекта

```dart
const _kAdvisoryNsTemporal = 0x54454D50; // 'TEMP' — namespace advisory-локов

int _key32(String businessKey) {
  // Детерминированный 32-бит hash на клиенте (НЕ hashtext() сервера — его не воспроизвести в Dart).
  // FNV-1a 32-bit:
  var h = 0x811c9dc5;
  for (final c in businessKey.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toSigned(32); // pg int4 — signed
}

Future<int> supersede({
  required TaxRule current,
  required TaxRulesCompanion next,
  required DateTime effectiveFrom, // = new.validFrom = old.validTo (смежные полуинтервалы [))
}) {
  return transaction(() async {
    // (1) drift >=2.34: на SQLite транзакция УЖЕ BEGIN IMMEDIATE — write-lock взят, писатель один.
    //     На PG сериализуем конкурентов по бизнес-ключу advisory-локом (auto-release на COMMIT/ROLLBACK):
    if (executor.dialect == SqlDialect.postgres) {
      await customSelect(
        'SELECT pg_advisory_xact_lock(?, ?)',
        variables: [
          Variable.withInt(_kAdvisoryNsTemporal),
          Variable.withInt(_key32(current.businessKey)),
        ],
      ).get();
    }

    // (2) Re-read ВНУТРИ транзакции: убедиться, что срез всё ещё текущий (защита от гонки).
    final fresh = await (select(taxRules)
          ..where((t) => t.id.equals(current.id))
          ..where((t) => t.supersededById.isNull()))
        .getSingleOrNull();
    if (fresh == null) {
      throw StateError('Concurrent supersede: ${current.businessKey}#${current.id}');
    }
    if (!effectiveFrom.isAfter(fresh.validFrom)) {
      throw ArgumentError('effectiveFrom must be > current.validFrom (non-empty interval)');
    }

    // (3) Вставить новую версию.
    final newId = await into(taxRules).insert(next.copyWith(
      businessKey: Value(fresh.businessKey),
      validFrom: Value(effectiveFrom),
      validTo: const Value(null),
      recordedAt: Value(DateTime.now().toUtc()),
      supersededById: const Value(null),
    ));

    // (4) Закрыть старую: valid_to = effectiveFrom (смежность => нет ни дыры, ни overlap).
    await (update(taxRules)..where((t) => t.id.equals(fresh.id))).write(
      TaxRulesCompanion(
        validTo: Value(effectiveFrom),
        supersededById: Value(newId),
      ),
    );
    return newId;
  });
}
```

Гарантии non-overlap — три слоя:
1. **прикладной**: supersede — единственная точка записи, old.validTo := new.validFrom, полуинтервалы `[)`;
2. **декларативный кросс-диалектный**: partial UNIQUE `WHERE superseded_by_id IS NULL` (2.4) — двух «текущих» не бывает физически;
3. **PG-страховка**: EXCLUDE / WITHOUT OVERLAPS (2.6) — исторические интервалы тоже не пересекаются.

Ретрай SQLITE_BUSY (таймаут всё же истёк): обернуть вызов в retry с jitter, транзакция целиком идемпотентно повторяема (re-read на шаге 2 отсечёт проигравшего).

### 2.6 PG-страховка: DDL (отдельная SQL-миграция, НЕ drift Migrator)

```sql
-- 0) расширение (нужно и для EXCLUDE, и для WITHOUT OVERLAPS — скалярный '=' в GiST)
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1) generated-колонка диапазона по valid_from/valid_to (PG12+, STORED)
--    NULL valid_to => открытый конец (upper = NULL = +infinity в range-семантике)
ALTER TABLE tax_rules
  ADD COLUMN validity tstzrange
  GENERATED ALWAYS AS (tstzrange(valid_from, valid_to, '[)')) STORED;

-- 2а) PG 16/17 (и работает на 18): запрет пересечений интервалов per business_key
ALTER TABLE tax_rules
  ADD CONSTRAINT tax_rules_no_overlap
  EXCLUDE USING gist (business_key WITH =, validity WITH &&);

-- 2б) PG 18: нативный темпоральный uniqueness (альтернатива 2а, если min-версия = 18)
-- ALTER TABLE tax_rules
--   ADD CONSTRAINT tax_rules_temporal_uq
--   UNIQUE (business_key, validity WITHOUT OVERLAPS);
-- Требования: range-тип, НЕпустые диапазоны (empty && empty = false — запрещено конструкцией).

-- 3) партиальный уникальный индекс «текущего среза» — тот же, что на SQLite
CREATE UNIQUE INDEX IF NOT EXISTS tax_rules_current
  ON tax_rules (business_key) WHERE superseded_by_id IS NULL;
```

Рекомендация: писать **2а (EXCLUDE)** как базовую страховку — работает на 16/17/18; `WITHOUT OVERLAPS` включать, только когда min supported PG = 18. Семантически 2а ≡ 2б.

### 2.7 Тест: планировщик использует индекс

```dart
// SQLite — EXPLAIN QUERY PLAN, колонка 'detail'
test('sqlite: partial index used for current slice', () async {
  final rows = await db.customSelect(
    'EXPLAIN QUERY PLAN '
    'SELECT * FROM tax_rules WHERE business_key = ? AND superseded_by_id IS NULL',
    variables: [Variable.withString('vat:ru:standard')],
  ).get();
  final plan = rows.map((r) => r.data['detail'] as String).join('\n');
  expect(plan, contains('USING INDEX tax_rules_current')); // SEARCH ... USING [COVERING] INDEX
});
```

Камни: предикат запроса обязан ВЛОЖИТЬСЯ в WHERE индекса — писать буквально `superseded_by_id IS NULL` (не `= NULL`, не через COALESCE). Для generated-колонки — искать `SEARCH tax_rules USING INDEX tax_rules_rate (rate_ppm=?)`.

```dart
// PostgreSQL — EXPLAIN, колонка 'QUERY PLAN'
test('pg: exclusion/temporal index used', () async {
  // на маленьких таблицах PG предпочтёт seqscan — выключаем в рамках транзакции
  await db.transaction(() async {
    await db.customStatement('SET LOCAL enable_seqscan = off');
    final rows = await db.customSelect(
      "EXPLAIN SELECT * FROM tax_rules "
      "WHERE business_key = 'vat:ru:standard' AND validity @> now()",
    ).get();
    final plan = rows.map((r) => r.data['QUERY PLAN'] as String).join('\n');
    expect(plan, contains('Index Scan')); // gist-индекс от EXCLUDE-constraint
  });
});
```

Ещё страховка-тест инварианта (оба диалекта): вставить второй «текущий» срез тем же business_key напрямую `into().insert()` → ожидать исключение constraint violation от `tax_rules_current`.

## 3. Что это меняет для плана

**P2.10 (спайк supersede/temporal на Drift):**
- Ручной `BEGIN IMMEDIATE` через customStatement из ТЗ ВЫЧЕРКНУТЬ — drift 2.34.0 (changelog, дословно) открывает все `transaction()` как `BEGIN IMMEDIATE`. Вместо этого: пин `drift >=2.34.0` в lockfile + smoke-тест конкурентных транзакций.
- Жёсткий пин `sqlite3 >=3.4.0` (вышел 2026-07-12): до него errored cached statement перманентно клинил соединение (SQLITE_BUSY_SNAPSHOT wedge, issue #3830) — прод-класс риска для offline-first POS-сценария AiResto. До поднятия — обход `cachePreparedStatements: false`.
- `busy_timeout = 5000` в setup обязателен — теперь он реально работает (ожидание на BEGIN IMMEDIATE).
- supersede() по сниппету 2.5: advisory lock — только PG-ветка, 2-int форма `(ns, fnv1a32(key))`, не `hashtext()`; на SQLite сериализацию даёт сам BEGIN IMMEDIATE.
- Partial UNIQUE `WHERE superseded_by_id IS NULL` — единый кросс-диалектный инвариант «один текущий срез», заводить сразу в P2.10, не откладывать до P5.
- Generated-колонки по JSON ext: держать в per-dialect DDL (`json_extract` SQLite vs `->>`/jsonb PG расходятся) — это ограничение бит-в-бит паритета: паритет по ДАННЫМ, DDL индексов диалектно-специфичен.

**P5.2 (PG-страховка non-overlap):**
- PG18 выпущен (2025-09-25) и prod-ready, но базовой страховкой делать `EXCLUDE USING gist` (2.6/2а) — покрывает 16/17/18; `WITHOUT OVERLAPS` — опция при min=18.
- PG DDL (extension, generated tstzrange, EXCLUDE) вести в отдельных SQL-миграциях: Migrator API drift — SQLite-specific (официальные docs), drift_postgres 1.3.1 не обновлялся ~13 мес.
- В тестах паритета: PG-тест EXPLAIN с `SET LOCAL enable_seqscan = off`, SQLite — `EXPLAIN QUERY PLAN` (сниппет 2.7).

## 4. [UNVERIFIED]-остатки

- **Плейсхолдеры `?` в `customSelect`/`customStatement` на drift_postgres**: конвертирует ли drift `?` → `$n` для PG-бэкенда в кастомных запросах — в доках не найдено. Проверить смоук-тестом `SELECT pg_advisory_xact_lock(?, ?)` на живом PG; если нет — писать `$1, $2` в PG-ветке.
- **Совместимость drift_postgres 1.3.1 ↔ drift 2.34.x**: pub.dev не показал верхний constraint на drift. Проверить: `dart pub add drift_postgres` в монорепо — резолвится ли без даунгрейда drift.
- **Нарратив issues #3794/#3830** (даты филинга, детали расследования, «POS-outage» коммент) — из Perplexity-синтеза; сами фиксы подтверждены независимо changelog'ами drift 2.34.0 и sqlite3 3.4.0. При споре — открыть issue-URL напрямую.
- **`generatedAs(..., stored: true)` при multi-dialect генерации**: какой DDL drift_dev эмитит для PG — проверить schema dump (`dart run drift_dev schema dump`) после P2.10-прототипа.
- **Реальное использование gist-индекса EXCLUDE-констрейнта для lookup «as of T»** на боевых объёмах — planner cost может выбрать seqscan; проверить EXPLAIN ANALYZE на ≥10k строк, при необходимости отдельный btree `(business_key, valid_from)`.
- **PG18 `WITHOUT OVERLAPS` через `ALTER TABLE ADD CONSTRAINT UNIQUE`** (не только в CREATE TABLE) — синтаксис из вторичного источника; проверить на pg18-контейнере перед включением в миграцию.

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений: WebFetch прямых страниц (pub.dev changelogs, postgresql.org, drift.simonbinder.eu, github issue) — не полагаясь на исходный Perplexity-синтез. Ни одно утверждение не опровергнуто.

| № | Утверждение (кратко) | Вердикт | Источник (проверен 2026-07-12) |
|:--|:---|:---|:---|
| 1 | drift 2.34.0 (latest 2.34.1): `transaction()` = `BEGIN IMMEDIATE` нативно | ✅ ПОДТВЕРЖДЕНО — changelog 2.34.0 дословно: «Use `BEGIN IMMEDIATE` to start transactions»; latest = 2.34.1 | pub.dev/packages/drift/changelog (прямой fetch) |
| 2 | sqlite3 3.4.0 (2026-07-12) фиксит wedged connection после SQLITE_BUSY_SNAPSHOT (#3830); бандлит SQLite 3.53.3 | ✅ ПОДТВЕРЖДЕНО — changelog 3.4.0: «Reset statements after `execute` and `select`» + «Update SQLite to 3.53.3»; опубликован «7 hours ago»; issue #3830 (closed) описывает именно перманентный 517-клин при statement cache, root cause = «sqlite3 throws without resetting statements on error paths» | pub.dev/packages/sqlite3/changelog + github.com/simolus3/drift/issues/3830 (прямые fetch) |
| 3 | PG18 released 2025-09-25, supported до 2030, WITHOUT OVERLAPS в PK/UNIQUE; range-тип, btree_gist, пустые range запрещены | ✅ ПОДТВЕРЖДЕНО — релиз-анонс: 2025-09-25, temporal constraints через WITHOUT OVERLAPS (PK/UNIQUE) + PERIOD (FK); versioning-таблица: EOL 2030-11-14, current minor 18.4. Docs sql-createtable: «must have a range or multirange type. Empty ranges/multiranges are not permitted». Уточнение: btree_gist нужен для НЕ-overlaps (скалярных) колонок констрейнта — «the expected way to use this feature» | postgresql.org/about/news/postgresql-18-released-3142 + /support/versioning + /docs/18/sql-createtable.html |
| 4 | PG16/17 fallback `EXCLUDE USING gist (key WITH =, validity WITH &&)` + btree_gist ≡ WITHOUT OVERLAPS | ✅ ПОДТВЕРЖДЕНО — сильнее, чем red-gate: сами PG18-доки: «UNIQUE (id, valid_at WITHOUT OVERLAPS) behaves like EXCLUDE USING GIST (id WITH =, valid_at WITH &&)» — эквивалентность заявлена первичным источником | postgresql.org/docs/18/sql-createtable.html |
| 5 | Migrator API — SQLite-specific; PG DDL отдельными миграциями; drift_postgres 1.3.1 ~13 мес; postgres 3.5.12 живой | ✅ ПОДТВЕРЖДЕНО — drift docs дословно: «Most parts of the `Migrator` API are SQLite-specific», «recommended approach for now is to export your drift schema and then use dedicated migration tools for PostgreSQL», drift ведёт `__schema`. pub.dev: drift_postgres 1.3.1 «Published 13 months ago», deps `drift: ^2.0.0` / `postgres: ^3.0.0`; postgres 3.5.12 «Published 31 days ago» | drift.simonbinder.eu/platforms/postgres + pub.dev/packages/drift_postgres + pub.dev/packages/postgres |

Побочный результат по [UNVERIFIED] §4: constraint drift_postgres 1.3.1 на drift = `^2.0.0` (виден на pub.dev) — верхнего пина нет, drift 2.34.x резолвится без даунгрейда; смоук `dart pub add` остаётся желательным, но риск снят.
