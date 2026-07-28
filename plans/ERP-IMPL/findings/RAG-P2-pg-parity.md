---
type: rag-finding
plan: ERP-IMPL
cluster: pg-parity (R-3)
verified: 2026-07-12
sources:
  - https://drift.simonbinder.eu/platforms/postgres/
  - https://drift.simonbinder.eu/generation_options/
  - https://drift.simonbinder.eu/testing/
  - https://drift.simonbinder.eu/sql_api/types/
  - https://drift.simonbinder.eu/tools/
  - https://pub.dev/packages/drift_postgres
  - https://pub.dev/packages/drift
  - https://pub.dev/packages/postgres
  - https://docs.github.com/actions/guides/creating-postgresql-service-containers
  - https://www.postgresql.org/docs/current/queries-order.html
  - https://sqlite.org/faq.html
  - https://database.guide/how-to-make-sqlites-like-operator-case-sensitive/
  - https://datacomy.com/sql/sqlite/division/
  - https://github.com/simolus3/drift/issues/3263
---

# RAG-P2: диалект-паритет SQLite↔PostgreSQL на Drift (риск R-3)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата проверки |
|:---|:---|:---|:---|
| drift latest = **2.34.1** (опубл. ~2026-07-07, «5 days ago») | ✅ подтверждено | pub.dev/packages/drift | 2026-07-12 |
| drift_postgres latest = **1.3.1** (опубл. ~13 мес. назад, ≈2025-06); зависит от `drift: ^2.0.0`, `postgres: ^3.0.0` | ✅ подтверждено | pub.dev/packages/drift_postgres | 2026-07-12 |
| postgres (Dart) latest = **3.5.12**; `Pool` (пулинг) встроен, `Pool.withUrl(...)` / `Pool.withEndpoints(...)` | ✅ подтверждено | pub.dev/packages/postgres | 2026-07-12 |
| Мульти-диалектная кодогенерация: в build.yaml `sql.dialects: [sqlite, postgres]` — drift выбирает SQL по диалекту рантайм-executor'а | ✅ подтверждено | drift.simonbinder.eu/generation_options | 2026-07-12 |
| `dateTime()` drift'а — SQLite-центричный (unix int / ISO-8601 text); `currentDateAndTime` генерирует `strftime(...)` → на PG рантайм-ошибка `function strftime(...) does not exist` | ✅ подтверждено | drift.simonbinder.eu/platforms/postgres; issue #3263 | 2026-07-12 |
| Официальный кросс-диалектный паттерн для дат — `DialectAwareSqlType` (PgTypes.* на PG, fallback на других) | ✅ подтверждено | drift.simonbinder.eu/platforms/postgres, sql_api/types | 2026-07-12 |
| `Migrator` API в основном SQLite-специфичен: `createAll`/создание таблиц работает на PG, **`alterTable` — нет**; drift эмулирует schemaVersion через таблицу `__schema`; для серьёзных PG-деплоев рекомендация — внешний migration-tool + `enableMigrations: false` в `PgDatabase` | ✅ подтверждено | drift.simonbinder.eu/platforms/postgres | 2026-07-12 |
| `PgDatabase.opened(session)` принимает `Pool` (Pool implements Session); `opened()` НЕ закрывает соединение при `db.close()` — пул закрывать вручную | ✅ подтверждено | drift.simonbinder.eu/platforms/postgres | 2026-07-12 |
| Тип-маппинг: `integer()`/`int64()` → PG `bigint`; `bool` → PG нативный `boolean` (в SQLite — INTEGER 0/1) | ✅ подтверждено | drift docs + pub.dev DriftSqlType | 2026-07-12 |
| `dart run drift_dev schema export path/to/database.dart --dialect postgres` — экспорт CREATE-стейтментов под PG | ✅ подтверждено | drift.simonbinder.eu/tools | 2026-07-12 |
| NULL-сортировка по умолчанию: SQLite — NULL «меньше всего» (ASC → NULLs первыми); PG — NULL «больше всего» (ASC → NULLs последними). Оба диалекта поддерживают явный `NULLS FIRST/LAST` | ✅ подтверждено | postgresql.org/docs queries-order; sqlite.org | 2026-07-12 |
| Деление на ноль: SQLite → **NULL**, PG → **ошибка** (division by zero) | ✅ подтверждено | datacomy.com, PG docs | 2026-07-12 |
| `LIKE`: SQLite по умолчанию case-insensitive для ASCII (`PRAGMA case_sensitive_like`), PG — case-sensitive (`ILIKE` для insensitive) | ✅ подтверждено | database.guide, sqlite.org | 2026-07-12 |
| Текстовая сортировка: SQLite default `BINARY` (по code point); PG — по локали/ICU БД, порядок регистра/диакритики может отличаться; детерминизм на PG — `COLLATE "C"` | ✅ подтверждено | PG docs, sqlite.org | 2026-07-12 |
| SQLite FK-констрейнты выключены по умолчанию — нужен `PRAGMA foreign_keys = ON` на каждое соединение (PG всегда enforced) | ✅ подтверждено | sqlite.org/faq | 2026-07-12 |
| GHA: сервис-контейнер `postgres:16` + health-check `pg_isready`, порт-маппинг `5432:5432`, коннект на `localhost` | ✅ подтверждено | docs.github.com service containers | 2026-07-12 |
| Обёртки PG-функций в drift_postgres тонкие; произвольные PG-функции — через `FunctionCallExpression` | ✅ подтверждено | drift.simonbinder.eu/platforms/postgres | 2026-07-12 |

## 2. Cookbook для исполнителя

### 2.1 Чек-лист паритет-ловушек (симптом → правило кодирования)

| # | Ловушка | Симптом | ПРАВИЛО (обязательное) |
|:--|:---|:---|:---|
| 1 | DateTime | `strftime does not exist` на PG; разный формат хранения дат | **ЗАПРЕЩЕНО** `dateTime()` и `currentDateAndTime`. Все моменты времени — `int64` (millisecondsSinceEpoch UTC) через `IntColumn` + TypeConverter. Одинаковый `bigint` на обоих диалектах = бит-в-бит |
| 2 | NULL-сортировка | Голден-тест: NULL-строки в разных концах выборки | Каждый `ORDER BY` по nullable-колонке — с явным `NULLS FIRST/LAST` (drift: `OrderingTerm(..., nulls: NullsOrder.last)`); либо портируемо: `ORDER BY (col IS NULL), col` |
| 3 | Text collation | Порядок строк с кириллицей/регистром различается | **ЗАПРЕЩЕНО** `ORDER BY` по произвольному тексту. Сортировка ТОЛЬКО по ULID/id/числам/epoch-int. Если текст неизбежен: колонка PG объявляется `COLLATE "C"`, SQLite — `COLLATE BINARY`, тест-фикстуры только ASCII |
| 4 | ULID ok | — | ULID = Crockford base32, uppercase ASCII → бинарный порядок совпадает на BINARY (SQLite) и "C" (PG). ULID — канонический tie-breaker любого ORDER BY |
| 5 | LIKE | Поиск находит/не находит по регистру по-разному | **ЗАПРЕЩЕНО** голое `LIKE` в кросс-диалектном коде. Правило: `WHERE lower(col) LIKE lower(?)` (lower() есть в обоих; для не-ASCII — см. §4 UNVERIFIED) |
| 6 | Целочисленное деление | `-5/2`, `x/0`: NULL vs exception vs разное округление | **ЗАПРЕЩЕНО деление в SQL вообще.** Все денежные вычисления (int minor units) — в Dart-движке с явным банковским/half-up округлением. Если SQL-деление неизбежно: `num / NULLIF(den, 0)` + явный CAST |
| 7 | Boolean | SQLite отдаёт 0/1 (int), PG — true/false (bool) | Не сравнивать сырые row-значения в тестах — только типизированные Dart-объекты после drift-маппинга. **ЗАПРЕЩЕНО** `WHERE flag > 0` — только DSL-предикаты (`tbl.flag.equals(true)`) |
| 8 | Numeric affinity | В SQLite TEXT-колонка «глотает» числа и сортирует лексикографически | Только строгие drift-типы (`integer/int64/text/blob/real`); никаких сырых `CREATE TABLE` с нестандартными type-алиасами. Деньги — только int64, **никогда** real/numeric |
| 9 | Автоинкремент | Разные последовательности id (rowid vs identity), дырки | **ЗАПРЕЩЁН** `autoIncrement()` для бизнес-сущностей — PK только ULID (text). Тестам запрещено ассертить конкретные авто-id |
| 10 | FK enforcement | Тест на FK-violation зелёный на SQLite, красный на PG | В `MigrationStrategy.beforeOpen` для SQLite: `await customStatement('PRAGMA foreign_keys = ON')` (гейт по `executor.dialect == SqlDialect.sqlite`) |
| 11 | Агрегаты | `SUM` по bigint на PG возвращает `numeric` (может декодироваться не как int) | Каждый `SUM`/`AVG` по деньгам — явный CAST к bigint на PG (см. §4 UNVERIFIED-1) либо суммирование в Dart для критичных сумм. Голден-тест на SUM — обязателен в P2 |
| 12 | Миграции | `alterTable` молча не работает / падает на PG | Migrator — только `createAll()` (работает на обоих). ALTER-миграции: SQLite — drift Migrator; PG — экспорт схемы (`drift_dev schema export --dialect postgres`) + внешние SQL-миграции, `enableMigrations: false` |
| 13 | PG-функции | Нет typed-обёртки нужной функции | `FunctionCallExpression('fn', [args])` — но каждая такая точка = диалект-развилка, обязателен parity-тест |

### 2.2 build.yaml — мульти-диалектная кодогенерация (обязательно для всех схемных пакетов)

```yaml
targets:
  $default:
    builders:
      drift_dev:
        options:
          sql:
            dialects:
              - sqlite
              - postgres
            options:
              version: "3.34"
```

### 2.3 Версии-пины (pubspec, проверено 2026-07-12)

```yaml
dependencies:
  drift: ^2.34.1
  # только в серверных/тестовых пакетах:
  drift_postgres: ^1.3.1
  postgres: ^3.5.12
dev_dependencies:
  drift_dev: ^2.34.1   # держать в lock-step с drift
  build_runner: any     # актуальную взять из pub.dev при сетапе
```

### 2.4 Паттерн «один тест-набор × два диалекта» (Dart)

```dart
// test/parity/parity_harness.dart
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:test/test.dart';
import 'package:erp_core/database.dart'; // AppDatabase(QueryExecutor)

typedef ExecutorFactory = Future<QueryExecutor> Function();

/// Регистрирует ОДИН И ТОТ ЖЕ набор тестов под каждый диалект.
void runOnAllDialects(
  String suiteName,
  void Function(AppDatabase Function() db) body,
) {
  final factories = <String, ExecutorFactory>{
    'sqlite': () async => NativeDatabase.memory(),
    if (Platform.environment['PARITY_PG_URL'] != null)
      'postgres': () async {
        final uri = Uri.parse(Platform.environment['PARITY_PG_URL']!);
        return PgDatabase(
          endpoint: pg.Endpoint(
            host: uri.host,
            port: uri.port,
            database: _freshDbName(), // изоляция: своя БД на прогон, см. ниже
            username: uri.userInfo.split(':')[0],
            password: uri.userInfo.split(':')[1],
          ),
          settings: pg.ConnectionSettings(sslMode: pg.SslMode.disable),
          enableMigrations: true, // createAll работает на PG; ALTER — нет
        );
      },
  };

  for (final entry in factories.entries) {
    group('$suiteName [${entry.key}]', () {
      late AppDatabase db;
      setUp(() async => db = AppDatabase(await entry.value()));
      tearDown(() async => await db.close());
      body(() => db);
    });
  }
}
```

```dart
// test/parity/orders_parity_test.dart — пример использования
void main() {
  runOnAllDialects('orders ordering', (db) {
    test('ORDER BY amount, ULID tie-breaker — детерминированный порядок', () async {
      await seedOrders(db());
      final rows = await (db().select(db().orders)
            ..orderBy([
              (t) => OrderingTerm(expression: t.amountMinor, mode: OrderingMode.desc),
              (t) => OrderingTerm(expression: t.id), // ULID — стабильный tie-breaker
            ]))
          .get();
      expect(rows.map((r) => r.id).toList(), goldenOrderIds);
    });
  });
}
```

Голден-паритет (бит-в-бит): критичные запросы дополнительно гонять через канонизатор — выборка → типизированные Dart-объекты → детерминированная JSON-сериализация (сорт ключей, int как int) → сравнение строки с golden-файлом. Один golden на оба диалекта, НЕ по одному на диалект.

```dart
// Канонизация результата для golden-сравнения
String canonical(List<Object?> rows) => const JsonEncoder.withIndent('  ')
    .convert(rows); // rows — уже Dart-типы после drift-маппинга, не сырые SQL-значения
```

Изоляция PG между прогонами: свежая БД `parity_<ulid>` на прогон (создать через служебный коннект `CREATE DATABASE`, дропнуть в tearDownAll) — дешевле и надёжнее, чем чистка таблиц. Альтернатива: schema-per-run + `SET search_path` [паттерн, не внешне верифицирован].

### 2.5 GitHub Actions — job с postgres-сервисом (P1.5 CI)

```yaml
# .github/workflows/test.yml — фрагмент job'а parity-тестов
  test-parity:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:16          # пин мажора; НЕ latest
        env:
          POSTGRES_DB: parity
          POSTGRES_USER: parity
          POSTGRES_PASSWORD: parity
        ports:
          - 5432:5432
        options: >-
          --health-cmd pg_isready
          --health-interval 10s
          --health-timeout 5s
          --health-retries 5
    env:
      PARITY_PG_URL: postgres://parity:parity@localhost:5432/parity
    steps:
      - uses: actions/checkout@v4
      - uses: dart-lang/setup-dart@v1
        with:
          sdk: stable
      - run: dart pub get
      - run: dart test test/parity --reporter expanded
```

Ключевое: коннект на `localhost:5432` (порт-маппинг), НЕ на hostname `postgres` — job идёт на runner-хосте, не в контейнере. Health-check гарантирует готовность PG до старта тестов. Без `PARITY_PG_URL` (локальный дев без PG) harness автоматически гоняет только sqlite-половину — тесты не падают.

Локальный эквивалент для разработчика:

```bash
docker run -d --name erp-parity-pg -e POSTGRES_PASSWORD=parity \
  -e POSTGRES_USER=parity -e POSTGRES_DB=parity -p 5432:5432 postgres:16
PARITY_PG_URL=postgres://parity:parity@localhost:5432/parity dart test test/parity
```

### 2.6 Пулинг на PG (серверная сторона)

```dart
final pool = pg.Pool.withEndpoints(
  [pg.Endpoint(host: 'localhost', database: 'erp', username: 'erp', password: '...')],
  settings: pg.PoolSettings(maxConnectionCount: 10),
);
final db = AppDatabase(PgDatabase.opened(pool));
// ВАЖНО: db.close() НЕ закрывает pool — закрывать оба:
await db.close();
await pool.close();
```

### 2.7 Кросс-диалектные custom-типы (если понадобится PG-нативный тип)

Канонический шаблон из доков — `DialectAwareSqlType.via`:

```dart
const durationType = DialectAwareSqlType<Duration>.via(
  fallback: _FallbackDurationType(),               // sqlite: integer микросекунды
  overrides: {SqlDialect.postgres: DurationType()}, // pg: interval
);
// В таблице: Column<Duration> get d => customType(durationType)();
```

Для ERP-канона это **эскейп-хэтч, не дефолт**: PG-нативные типы (uuid, interval, timestamptz) ломают бит-в-бит паритет представления. Дефолт — общий наименьший знаменатель: int64/text/blob.

## 3. Что это меняет для плана

- **P2.2 (диалект-абстракция / executor layer):** заложить `build.yaml` с `dialects: [sqlite, postgres]` во все схемные пакеты сразу (ретрофит = полная регенерация). Конструктор каждой БД — `AppDatabase(QueryExecutor)` (инъекция executor'а — предусловие parity-harness). `beforeOpen`-хук с PRAGMA-гейтом по `SqlDialect`. Правила §2.1 (#1 dateTime-запрет, #6 no-SQL-division, #9 no-autoIncrement) — в кодинг-гайд исполнителя P2 как lint-checklist.
- **P2.3 (голден-тесты паритета):** брать harness §2.4 как есть: параметризация по фабрике executor'ов, один golden на оба диалекта, канонизация через типизированные Dart-объекты (не сырые row). Обязательные голдены: ORDER BY nullable + NULLS-политика, ULID-порядок, SUM/AVG по money-колонкам (ловушка #11), LIKE-поиск, FK-violation (ловушка #10). PG-половина скипается без `PARITY_PG_URL`.
- **P1.5 (CI):** job §2.5 — postgres:16, pg_isready, `PARITY_PG_URL`. Матрицу по диалектам НЕ делать через `strategy.matrix` — оба диалекта в одном job'е (harness сам параметризует), иначе golden-сравнение «sqlite vs pg в одном прогоне» невозможно.
- **Все схемные items P5+ (журнал, налоговый движок, справочники):** миграционная стратегия раздваивается — это надо зафиксировать до первой ALTER-миграции: SQLite (клиент, offline) — drift Migrator step-by-step; PG (сервер) — `enableMigrations: false` + внешние SQL-миграции, генерируемые из `dart run drift_dev schema export --dialect postgres`. `__schema`-эмуляция drift'а не годится для multi-node. Кандидат на мини-ADR в P5.
- **Темпоральный налоговый движок / money:** правило «вычисления только в Dart, SQL — только хранение и выборка» становится жёстким инвариантом (ловушки #6, #11): периодные расчёты не полагаются на SQL-агрегаты без CAST-обвязки и parity-теста.

## 4. [UNVERIFIED]-остатки

1. **[UNVERIFIED] `SUM(bigint)` на PG возвращает `numeric`** (и как его декодирует postgres 3.5.x — как `String`/Decimal/int?) — в этой сессии не проверено на источнике. Знание PG-канона говорит «numeric», что сломало бы типовой паритет с SQLite (там int). Проверка: одноразовый spike-тест в P2.3 — `SELECT SUM(amount_minor) FROM t` на обоих диалектах, посмотреть runtimeType. До проверки — правило #11 (CAST/суммировать в Dart) считать обязательным.
2. **[UNVERIFIED] Округление целочисленного деления с отрицательными операндами** (`-5/2`): предположительно оба усечение к нулю (= -2), но источник это не покрыл. Нерелевантно, пока действует запрет SQL-деления (#6); если запрет ослабят — проверить микротестом на обоих.
3. **[UNVERIFIED] `lower()` для кириллицы в SQLite** — без ICU-расширения SQLite складывает регистр только ASCII; на PG `lower('Ф')='ф'`. Значит правило #5 (`lower(col) LIKE lower(?)`) бит-в-бит НЕ гарантирует для кириллицы. Проверка: parity-тест с кириллической фикстурой в P2.3. Если разойдётся — case-folding делать в Dart (нормализованная shadow-колонка `name_norm`, заполняемая приложением).
4. **[UNVERIFIED] Точная семантика `sql.options.version: "3.34"`** при мульти-диалектной генерации (влияет ли sqlite-version-опция на PG-ветку SQL) — из доков неясно; проверить на сгенерированном коде в P2.2, вопрос косметический.
5. **[UNVERIFIED] schema-per-run изоляция PG-тестов** (`CREATE SCHEMA` + `search_path` c drift_postgres) — паттерн из общей практики, с drift не верифицирован; рекомендованный в §2.4 database-per-run проще и точно работает.
6. drift **2.34.1** свежий (≈5 дней): changelog на ломающие изменения против доков не сверял — при сетапе P2 прогнать `dart pub outdated` и глянуть CHANGELOG 2.34.x; drift_postgres 1.3.1 объявляет `drift: ^2.0.0`, конфликт маловероятен.

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений (WebFetch первичных источников, без повторения исходных запросов).

| # | Утверждение (кратко) | Вердикт | Источник (независимая проверка) |
|:--|:---|:---|:---|
| 1 | drift 2.34.1 (~2026-07-07); drift_postgres 1.3.1 (≈2025-06, drift ^2.0.0, postgres ^3.0.0); postgres 3.5.12 со встроенным Pool | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/packages/{drift, drift_postgres, postgres} (2026-07-12): drift 2.34.1 «5 days ago»; drift_postgres 1.3.1 «13 months ago», deps drift ^2.0.0 + postgres ^3.0.0; postgres 3.5.12 «31 days ago», Pool.withUrl + pool-настройки |
| 2 | Мульти-диалектная генерация через build.yaml `sql.dialects: [sqlite, postgres]`; SQL выбирается по диалекту рантайм-executor'а | ✅ ПОДТВЕРЖДЕНО | WebFetch drift.simonbinder.eu/generation_options/ (2026-07-12): опция `dialects` (список вместо `dialect`), «the right SQL will be chosen at runtime»; поддержка postgres/mariadb помечена in-progress |
| 3 | dateTime()/currentDateAndTime SQLite-центричны → strftime(...) на PG = рантайм-ошибка; обход PgTypes.*/DialectAwareSqlType | ✅ ПОДТВЕРЖДЕНО | WebFetch drift.simonbinder.eu/platforms/postgres/ (2026-07-12): «Most of the date time APIs (like currentDateAndTime) will not work with PostgreSQL», рекомендованы PgTypes.timestamp*/DialectAwareSqlType; github.com/simolus3/drift/issues/3263: ошибка `function strftime(unknown, timestamp with time zone) does not exist` при withDefault(currentDateAndTime) |
| 4 | Migrator SQLite-специфичен: createAll на PG работает, alterTable — нет; schemaVersion через таблицу __schema; прод-PG — внешние миграции + enableMigrations:false | ✅ ПОДТВЕРЖДЕНО | WebFetch drift.simonbinder.eu/platforms/postgres/ (2026-07-12): «methods like alterTable will only work with SQLite»; __schema-таблица для версии; для деплоев — «existing migration management tool» + enableMigrations: false в PgDatabase |
| 5 | NULL-сортировка: SQLite ASC → NULLs первыми, PG ASC → NULLs последними; оба поддерживают NULLS FIRST/LAST | ✅ ПОДТВЕРЖДЕНО | WebFetch postgresql.org/docs/current/queries-order.html (2026-07-12): «null values sort as if larger than any non-null value» → ASC = NULLS LAST по умолчанию, синтаксис NULLS {FIRST|LAST}; sqlite.org/lang_select.html: NULL сортируются первыми при ASC, NULLS FIRST/LAST в грамматике ordering-term |

Итог: 5/5 подтверждено, опровержений нет. Примечание: точная дата публикации drift_postgres 1.3.1 на pub.dev дана как «13 months ago» → ≈июнь 2025, совпадает с заявленным ≈2025-06.
