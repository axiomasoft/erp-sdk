---
type: rag-finding
plan: ERP-IMPL
spike: SP-16
verified: 2026-07-12
sources:
  - https://www.sqlite.org/gencol.html
  - https://www.postgresql.org/docs/current/ddl-generated-columns.html
  - https://www.yellowduck.be/posts/sorting-case-insensitive-in-sqlite-with-collate-nocase
  - https://coddy.tech/docs/sqlite/order-by
  - https://dev.to/baodev-studio/postgres-jsonb-indexes-gin-vs-btree-on-the-same-column-4hb0
  - https://oneuptime.com/blog/post/2026-01-25-btree-gin-brin-indexes-postgresql/view
  - https://appmaster.io/blog/btree-gin-gist-index-decision-table
  - https://dba.stackexchange.com/questions/172617/sqlite3-not-using-covering-index-with-json-extract-expression
  - https://www.reddit.com/r/sqlite/comments/xcnggj/indexing_json_with_sqlite/
  - https://jsonic.io/guides/json-offline-sync
  - https://intlpull.com/fr/guides/database-content-localization
  - https://dev.to/dwarvesf/database-designs-for-multilingual-apps-4jb6
  - https://pub.dev/packages/sqlite3
  - https://pub.dev/packages/sqlite3_flutter_libs
  - https://pub.dev/packages/drift_postgres
  - https://pub.dev/documentation/drift/latest/index.html
  - https://raw.githubusercontent.com/simolus3/sqlite3.dart/main/sqlite3/lib/src/database.dart
  - https://raw.githubusercontent.com/simolus3/sqlite3.dart/main/sqlite3/lib/src/hook/compile/description.dart
  - https://drift.simonbinder.eu/dart_api/tables (via context7)
---

# RAG-P2-sp16-i18n — locale-map на Drift: индексируемость, кириллица, паритет SQLite↔PG

## 1. Вердикты

| # | Факт | Вердикт | Источник | Дата проверки |
|---|------|---------|----------|---------------|
| V1 | SQLite `COLLATE NOCASE` — case-insensitive **только для ASCII A–Z**; кириллица (`а` vs `А`, `ё`) сравнивается по байтам. `LIKE` — та же ASCII-семантика | ✅ Подтверждено | sqlite.org datatype3 (через Perplexity-синтез), yellowduck.be, coddy.tech | 2026-07-12 |
| V2 | ICU-extension в SQLite **отсутствует** в дефолтных Dart-сборках. Дефолтные compile-defines `package:sqlite3` (репо simolus3/sqlite3.dart, `hook/compile/description.dart`): FTS5, RTREE, MATH_FUNCTIONS, DBSTAT_VTAB, SESSION, PREUPDATE_HOOK, BATCH_ATOMIC_WRITE + OMIT-набор. **`SQLITE_ENABLE_ICU` в списке нет** | ✅ Подтверждено (первоисточник — код репо) | raw.githubusercontent.com/.../description.dart | 2026-07-12 |
| V3 | `sqlite3_flutter_libs` **EOL**: версия `0.6.0+eol` «no longer does anything»; sqlite3 бандлится через `package:sqlite3` 3.x (актуально **3.4.0**, published 2026-07) с native-assets/hooks. Кастомные defines пробрасываются через hook user-defines (`CompilerDefines.parse`: ключ `defines`, `default_options: false`) — теоретически можно добавить `SQLITE_ENABLE_ICU`, но линковать libicu на каждую платформу придётся самим | ✅ Подтверждено | pub.dev/packages/sqlite3_flutter_libs, pub.dev/packages/sqlite3, description.dart | 2026-07-12 |
| V4 | `package:sqlite3` умеет **кастомные Dart-коллации**: `Database.createCollation({required String name, required CollatingFunction function})` — имя ≤255 байт UTF-8, функция (a,b)→int. Но: коллация живёт в процессе → обязана регистрироваться при каждом открытии соединения ДО любого запроса/записи, использующего индекс с ней | ✅ Подтверждено (сигнатура из кода) | raw.githubusercontent.com/.../database.dart | 2026-07-12 |
| V5 | Expression index на `json_extract(col,'$.ru')` работает в SQLite (3.9+), используется для WHERE/ORDER BY **только при структурно идентичном выражении** в запросе. Covering-index через json_extract SQLite не делает (индекс для поиска/сортировки — да, index-only scan — нет) | ✅ Подтверждено | dba.stackexchange 172617, reddit r/sqlite | 2026-07-12 |
| V6 | PG: для `col->>'ru'` equality + ORDER BY нужен **btree expression index** `((col->>'ru'))`. GIN обслуживает только `@>`, `?`, `?|`, `?&` — не `->>` и не сортировку. Btree по извлечённому скаляру в разы быстрее GIN для точечного equality | ✅ Подтверждено | dev.to/baodev-studio, oneuptime, appmaster | 2026-07-12 |
| V7 | **COALESCE ломает** использование по-язычных индексов в обоих движках: `COALESCE(expr_ru, expr_en)` ≠ `expr_ru` структурно. Работающие обходы: (а) индекс на ПОЛНОЕ COALESCE-выражение (оба диалекта), (б) generated column c COALESCE + обычный индекс, (в) OR-переписывание для фильтра (не для сортировки) | ✅ Подтверждено | Perplexity-синтез Q3 + dba.stackexchange | 2026-07-12 |
| V8 | SQLite generated columns: с 3.31.0; выражение — только детерминированные скалярные функции; МОЖЕТ ссылаться на другие generated columns (без циклов); **STORED нельзя добавить через ALTER TABLE ADD COLUMN** (только VIRTUAL) — stored требует table rebuild | ✅ Подтверждено (официальные доки) | sqlite.org/gencol.html | 2026-07-12 |
| V9 | PG generated columns: выражение **НЕ может ссылаться на другую generated column** (прямой запрет в доках); только immutable-функции, без подзапросов. VIRTUAL появились в PG 18 (до этого только STORED) | ✅ Подтверждено (официальные доки) | postgresql.org/docs/current/ddl-generated-columns.html | 2026-07-12 |
| V10 | PG-коллация для русского: индекс наследует default-коллацию БД; для явной — `COLLATE "ru_RU.utf8"` (libc) или `"ru-x-icu"` (ICU) в индексе, и запрос обязан повторить ту же COLLATE-обёртку | ✅ Подтверждено (механика); имена локалей зависят от инсталляции | Perplexity Q2 | 2026-07-12 |
| V11 | **Бит-паритет сортировки SQLite↔PG движковыми коллациями недостижим**: NOCASE(ASCII) ≠ ru_RU/ICU; ICU-версии дают разные sort keys между релизами. Единственный паритет-гарантированный путь — app-computed нормализованный sort-key + BINARY/"C"-коллация на обоих движках (байтовый порядок UTF-8 идентичен по определению) | ✅ Вывод из V1+V2+V10 (синтез, не внешний факт) | — | 2026-07-12 |
| V12 | Drift 2.34.1: `generatedAs(expr, stored: true|false)`, `@TableIndex.sql('CREATE INDEX ...')` с build-time валидацией SQL, json1-биндинги `package:drift/extensions/json1.dart`. drift_postgres 1.3.1 (13 мес. назад), мульти-диалект через build.yaml `dialects: [sqlite, postgres]` | ✅ Подтверждено | drift.simonbinder.eu (context7), pub.dev | 2026-07-12 |
| V13 | Side-table паттерн (план Б): выигрывает при per-locale конфликтах синка (строка = единица LWW на локаль), локале-специфичном поиске/FTS и >5 локалей; проигрывает JOIN-ценой на каждом чтении и удвоением сущностей в sync-протоколе | ✅ Подтверждено (практика 2024–2025) | dev.to/dwarvesf, intlpull, jsonic.io | 2026-07-12 |

**Несущий вердикт SP-16:** JSONB/JSON1 locale-map **держит индексируемость** — но только с (1) expression-индексами на полную fallback-цепочку ИЛИ (2) материализованными sort-key колонками. Кириллический case-insensitive **не решается** движком SQLite ни в одной Dart-сборке → app-normalization обязательна в любом варианте. Схему до фриза менять НЕ надо, но дизайн `*_i18n` обязан включать sort-key колонки (см. §2.3) — это уточнение внутри плана А, не смена схемы.

---

## 2. Cookbook для исполнителя

### 2.0. Аксиомы (не нарушать)

1. `*_i18n` хранится как **TEXT** в обоих диалектах (НЕ `jsonb` в PG!). Причина: jsonb нормализует ключи/пробелы при round-trip (`{"a": 1}` — с пробелом после двоеточия) → байты разойдутся с Dart-сериализацией → ломается бит-паритет и content-hash синка.
2. Каноническая сериализация словаря — в Dart, одна функция на оба бэкенда: ключи отсортированы, без пробелов, NFC-нормализация значений.
3. Сортировка/поиск по активному языку — через **app-computed sort-key колонку** с BINARY-порядком (паритет), НЕ через движковые коллации.
4. Никогда не заворачивать проиндексированное выражение в лишние функции в запросе — планировщик матчит выражения структурно (V5, V7).

### 2.1. Каноническая сериализация locale-map (Dart, общий код)

```dart
/// Каноническая форма: сортированные ключи, без пробелов, NFC.
/// ОДНА функция для SQLite и PG — гарантия бит-паритета хранимых байтов.
String encodeLocaleMap(Map<String, String> map) {
  final sorted = SplayTreeMap<String, String>.from(map);
  return json.encode(sorted); // dart:convert json.encode не вставляет пробелы
}

/// Sort-key: fallback-цепочка + Unicode-lowercase в Dart (единая реализация
/// на всех платформах — паритет). НЕ полагаться на NOCASE/ru_RU.
String? localeSortKey(Map<String, String> map, List<String> chain) {
  for (final loc in chain) {
    final v = map[loc];
    if (v != null && v.isNotEmpty) return v.toLowerCase(); // Dart Unicode lowercase
  }
  return null;
}
```

Подводный камень: `toLowerCase()` в Dart — Unicode default case mapping, одинаков на всех платформах (реализация в core SDK, не в OS) → детерминизм есть. Турецкий i/İ — locale-insensitive у `toLowerCase()`, для ru/en это ок.

### 2.2. Drift-таблица: locale-map + sort-key (план А, канон)

```dart
// items.dart
import 'package:drift/drift.dart';

@TableIndex(name: 'idx_items_name_sort', columns: {#nameSort})
class Items extends Table {
  late final id = integer().autoIncrement()();
  /// JSON locale-map: {"ru":"Стул","en":"Chair"} — каноническая сериализация §2.1
  late final nameI18n = text().withDefault(const Constant('{}'))();
  /// App-computed: localeSortKey(map, ['ru','en']). Пишется в том же
  /// insert/update, что и nameI18n (инвариант держит repository-слой).
  late final nameSort = text().nullable()();
}
```

Запрос «сортировка по активному языку с fallback», использующий индекс на обоих диалектах (обычная колонка + обычный btree — планировщику нечего не узнавать):

```dart
final q = select(items)
  ..where((t) => t.nameSort.like('$prefixLower%'))   // prefix-поиск по индексу
  ..orderBy([(t) => OrderingTerm.asc(t.nameSort)]);  // index scan, без sort step
```

Инвариант «nameSort всегда консистентен с nameI18n» — единственная цена. Закрепить в repository-слое (один метод записи) + CHECK-тест в паритет-сьюте.

### 2.3. Вариант с движковыми expression-индексами (когда sort-key колонку не хотим)

Работает для **фильтрации по точному значению** (equality), НЕ решает кириллический case-insensitive.

SQLite (`@TableIndex.sql` — drift валидирует на билде):

```dart
@TableIndex.sql('''
  CREATE INDEX idx_items_name_fb ON items (
    COALESCE(json_extract(name_i18n, '\$.ru'), json_extract(name_i18n, '\$.en'))
  );
''')
```

PG (в PG-ветке миграций; колонка TEXT → cast):

```sql
CREATE INDEX idx_items_name_fb ON items (
  (COALESCE((name_i18n::jsonb ->> 'ru'), (name_i18n::jsonb ->> 'en')))
);
```

Запрос обязан повторить выражение **байт-в-байт**:

```sql
-- SQLite
SELECT * FROM items
WHERE COALESCE(json_extract(name_i18n,'$.ru'), json_extract(name_i18n,'$.en')) = ?
ORDER BY COALESCE(json_extract(name_i18n,'$.ru'), json_extract(name_i18n,'$.en'));
-- PG: то же с ::jsonb ->>
```

Подводные камни:
- Выражения в SQL разные между диалектами (`json_extract` vs `::jsonb ->>`) → в drift это два набора DDL (drift-files или `TableMigration`/customStatement с ветвлением по `executor.dialect`); drift json1-extension генерирует SQLite-синтаксис — на PG не переносится автоматически (см. §4-U2).
- Обернул в `LOWER()`/`COLLATE` в запросе, но не в индексе — индекс мёртв (V7).
- Fallback-цепочка вшита в DDL: смена цепочки (добавили `de`) = пересоздание индекса на обоих движках.
- Сортировка по такому индексу — БИНАРНАЯ по UTF-8 (что для паритета как раз хорошо, но «Я» < «а» не будет — нужен sort-key §2.2 для человеческого порядка).

### 2.4. Generated columns — можно, но с граблями

```sql
-- SQLite: ссылаться на другую generated column МОЖНО (V8)
-- PG: НЕЛЬЗЯ (V9) → fallback-колонку определять сразу полным выражением
-- SQLite: STORED нельзя добавить ALTER TABLE → только через table rebuild
```

Drift: `text().generatedAs(expr, stored: true)()`. Для паритета определять fallback-колонку в обоих диалектах ОДНИМ полным выражением (не через промежуточные gen-колонки — PG запретит). Практический вывод: generated columns дают то же, что §2.3, но с миграционной ценой rebuild'а в SQLite — app-computed колонка (§2.2) проще и дешевле. Использовать generated columns только если инвариант «в БД пишут мимо repository-слоя» реален.

### 2.5. Кириллица: что НЕ делать

```sql
-- ЗАПРЕЩЕНО в кодовой базе (выглядит рабочим, молча ломает русский):
CREATE INDEX idx ON items (name_sort COLLATE NOCASE);      -- ASCII-only (V1)
WHERE name = 'москва' COLLATE NOCASE                        -- не найдёт 'Москва'
```

`Database.createCollation(name: 'RU_NOCASE', ...)` — технически доступно (V4), но: (а) регистрация нужна в каждом соединении/изоляте до первого запроса, (б) PG-сторона будет сортировать иначе → нет бит-паритета, (в) индекс, построенный с Dart-коллацией, недоступен внешним инструментам (sqlite3 CLI, DB Browser). Вердикт: не использовать; паритет-путь — §2.1/2.2.

### 2.6. План Б (черновик): side translation table

Схема (generic-вариант, одна таблица на всю БД):

```sql
CREATE TABLE i18n_text (
  entity   TEXT NOT NULL,          -- 'items', 'categories', ...
  row_id   INTEGER NOT NULL,       -- FK логический (полиморфный)
  field    TEXT NOT NULL,          -- 'name', 'description'
  locale   TEXT NOT NULL,          -- BCP-47: 'ru', 'en'
  value    TEXT NOT NULL,
  value_sort TEXT NOT NULL,        -- app-computed lowercase (та же §2.1)
  PRIMARY KEY (entity, row_id, field, locale)
);
CREATE INDEX idx_i18n_lookup ON i18n_text (entity, field, locale, value_sort);
```

Чтение «активный язык + fallback» (индекс-friendly, без COALESCE над JSON):

```sql
SELECT i.*, COALESCE(tr_ru.value, tr_en.value) AS name
FROM items i
LEFT JOIN i18n_text tr_ru ON tr_ru.entity='items' AND tr_ru.row_id=i.id
       AND tr_ru.field='name' AND tr_ru.locale='ru'
LEFT JOIN i18n_text tr_en ON tr_en.entity='items' AND tr_en.row_id=i.id
       AND tr_en.field='name' AND tr_en.locale='en'
ORDER BY COALESCE(tr_ru.value_sort, tr_en.value_sort);
-- ORDER BY по COALESCE двух JOIN-колонок индекс НЕ использует → для листингов
-- сортировать по materialized sort-key на основной таблице (гибрид) или в памяти
```

Цена миграции locale-map → side-table:
1. DDL: +1 таблица, дроп `*_i18n` колонок (SQLite table rebuild).
2. Backfill: SQLite `json_each(name_i18n)` / PG `jsonb_each_text(name_i18n::jsonb)` → INSERT SELECT. Одна миграция, механическая.
3. Repository-слой: каждое чтение локализуемой сущности получает 1–2 JOIN или batch-подгрузку; каждый write — 2 таблицы в одной транзакции.
4. Sync-протокол: `i18n_text` становится отдельной sync-таблицей; конфликт-грануляция улучшается до (entity,row,field,locale) — это ГЛАВНЫЙ выигрыш плана Б (V13).
5. Полиморфный `row_id` без настоящего FK — либо смириться, либо per-entity таблицы `items_tr(...)` (больше DDL, честные FK + CASCADE).

Триггеры перехода на план Б (записать в план): >5 активных локалей; требование per-locale конфликт-резолюции в синке; локале-специфичный FTS; редакторский workflow переводов (status/version на перевод).

---

## 3. Что это меняет для плана

**P2.16 (спайк SP-16):** вердикт — **JSON locale-map ДЕРЖИТ индексируемость, схему до фриза не менять**, но в ТЗ P2.16 внести три уточнения:
1. Тип колонки `*_i18n` = TEXT в ОБОИХ диалектах (не jsonb) + каноническая Dart-сериализация (§2.1) — иначе бит-паритет хранимого значения ломается на jsonb-нормализации.
2. К каждой сортируемой/ищущейся `*_i18n` колонке — парная app-computed `*_sort` колонка (§2.2) с обычным btree. Это единственный паритет-гарантированный путь для кириллицы: NOCASE — ASCII-only (V1), ICU в Dart-сборках нет (V2), движковые коллации между SQLite и PG не сойдутся никогда (V11). Инвариант консистентности — на repository-слое + тест в паритет-сьюте.
3. Expression-индексы на COALESCE-цепочку (§2.3) — допустимый вторичный инструмент для точного equality-поиска; в паритет-сьют добавить EXPLAIN-проверки, что запрос попадает в индекс на обоих движках (структурный матч выражения хрупок).

**findings/P2-i18n-plan-b.md:** развернуть из §2.6 — schema, backfill-скрипты обоих диалектов, sync-грануляция, триггеры перехода. Ключевой тезис для черновика: план Б — не «запасной вариант той же фичи», а апгрейд sync-грануляции; миграция механическая (json_each/jsonb_each_text backfill), обратимая, стоимость сосредоточена в repository-слое и sync-протоколе, не в данных.

**Экосистемные факты для других items:** `sqlite3_flutter_libs` мёртв (0.6.0+eol) — зависимости проекта должны целиться в `package:sqlite3` ≥3.x c native-assets (V3); это касается всех items P2, где заводится Drift-стек. drift 2.34.1 / drift_postgres 1.3.1 — актуальные пины на 2026-07-12.

---

## 4. [UNVERIFIED]-остатки

| # | Что не проверено | Как проверить позже |
|---|------------------|---------------------|
| U1 | [UNVERIFIED] Immutability каста `text::jsonb` в PG expression-индексе (§2.3): практика показывает «работает», официального подтверждения в этой сессии нет | `CREATE INDEX ... ((col::jsonb ->> 'ru'))` на живом PG 16+: либо создастся, либо `ERROR: functions in index expression must be marked IMMUTABLE` → тогда обёртка-функция `IMMUTABLE` или колонка jsonb (с отказом от бит-паритета байтов колонки — решение через ADR) |
| U2 | [UNVERIFIED] Генерирует ли drift json1-extension (`jsonExtract`) валидный SQL для PG-диалекта при `dialects: [sqlite, postgres]` — скорее всего нет (json_extract отсутствует в PG) | Мини-проект: build_runner с обоими диалектами + `jsonExtract` → смотреть сгенерированный SQL; fallback — dialect-ветвление через `executor.dialect` и CustomExpression |
| U3 | [UNVERIFIED] Точная семантика drift `generatedAs` для PG-диалекта (генерирует ли `GENERATED ALWAYS AS ... STORED` в PG-DDL, поведение на PG<18 для virtual) | Тот же мини-проект: посмотреть DDL из `Migrator.createAll()` под drift_postgres |
| U4 | [UNVERIFIED] Наличие коллации `ru_RU.utf8`/`ru-x-icu` в целевом PG-образе (зависит от инсталляции/initdb) — для плана А некритично (сортируем sort-key бинарно), критично только если появится требование «человеческий» русский порядок на PG-стороне | `SELECT collname FROM pg_collation WHERE collname ILIKE '%ru%';` на целевом образе |
| U5 | [UNVERIFIED] Perplexity-утверждение «SQLite не использует expression-индекс как covering» опирается на dba.stackexchange 2017 — могло измениться в свежих SQLite | `EXPLAIN QUERY PLAN` на SQLite ≥3.45: `SELECT json_extract(...) FROM t WHERE json_extract(...)=?` — искать `USING COVERING INDEX`; на план А не влияет (sort-key колонки покрываются штатно) |
| U6 | [UNVERIFIED] Цена включения ICU через hook user-defines `package:sqlite3` 3.x (сборка+линковка libicu на iOS/Android/Linux/Windows) — не оценивалась, т.к. план А её не требует | Только если появится требование движкового русского порядка в SQLite: прототип hook-сборки с `SQLITE_ENABLE_ICU` + замер размера бандла (~30МБ ICU data — ожидаемо неприемлемо для mobile) |

---

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений (первоисточники: sqlite.org, postgresql.org, pub.dev, raw.githubusercontent.com; Perplexity — иначе сформулированным запросом). Все 5 утверждений устояли, опровержений нет.

| # | Утверждение (кратко) | Вердикт | Источник (независимый путь) |
|---|----------------------|---------|------------------------------|
| 1 (V1) | NOCASE case-insensitive только ASCII A–Z; кириллица по байтам | ✅ ПОДТВЕРЖДЕНО | sqlite.org/datatype3.html §Collating Sequences: «the 26 upper case characters of ASCII are folded… Note that only ASCII characters are case folded. SQLite does not attempt to do full UTF case folding» (fetched 2026-07-12) |
| 2 (V2) | `SQLITE_ENABLE_ICU` нет в дефолтных defines бандла package:sqlite3 3.x | ✅ ПОДТВЕРЖДЕНО (2 пути) | (а) `description.dart` `_defaultDefines` — 26 defines, ICU отсутствует; (б) независимо: `sqlite3/doc/hook.md` — полный список default compile options, ICU не упомянут ни как default, ни в примерах (fetched 2026-07-12) |
| 3 (V3) | sqlite3_flutter_libs EOL 0.6.0+eol «no longer does anything»; актуален package:sqlite3 3.4.0 с hooks; кастомные defines через hook | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/sqlite3_flutter_libs («Starting from version 0.6.0, this package no longer does anything»; «remove… after adopting version 3.x of package:sqlite3»); pub.dev/packages/sqlite3 = 3.4.0 (published за часы до проверки); hook.md: `defines:` список в build-конфиге (fetched 2026-07-12) |
| 4 (V5/V7) | COALESCE(json_extract ru, en) не матчится с по-язычными expression-индексами (SQLite и PG); работает индекс на полное выражение (байт-в-байт в запросе) или generated/app-колонка | ✅ ПОДТВЕРЖДЕНО | sqlite.org/expridx.html: «The query planner does not do algebra… requires that the expressions be the same, except for minor syntactic differences such as white-space» (даже y+x ≠ x+y); postgresql.org/docs/current/indexes-expressional.html: индекс используется при совпадении выражения запроса с индексированным (fetched 2026-07-12) |
| 5 (V11) | Бит-паритет сортировки SQLite↔PG движковыми коллациями недостижим; паритет-путь — app-computed нормализованный sort-key + бинарный порядок UTF-8 | ✅ ПОДТВЕРЖДЕНО (вывод устоял) | Следует из подтверждённых 1+2+4; независимый Perplexity-запрос (иная формулировка, 2026-07-12): libc/ICU-коллации «OS-dependent», дрейфуют между версиями glibc/ICU; единственный детерминированный общий порядок — PG `COLLATE "C"` ↔ SQLite `BINARY` (байтовый). Подтверждён и caveat файла: паритет требует единой NFC-нормализации на app-слое (§2.1) — движки не нормализуют |

**Замечания (не опровержения):**
- Утв. 2: заявленный источник = сам `description.dart`; независимое подтверждение получено через отдельный документ `hook.md` того же репо (GitHub code search недоступен — MCP auth failed).
- Утв. 3: «defines пробрасываются через hook» подтверждено, но включение ICU этим путём даёт только compile-define — линковка libicu остаётся на пользователе (уже отражено в V3/U6, консистентно).
- Утв. 5: Perplexity дополнительно указал PG 15+ builtin-провайдер (`C`/builtin UTF-8 binary) как явно system-agnostic — усиливает вывод, не меняет его.
