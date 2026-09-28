---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md §3.2 — лёгкая битемпоральность, конвенции колонок"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md §3.8 — TemporalRepository API (сигнатуры фиксированы)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md §9.1 — инварианты I3/I4"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/01_Data_Model_and_Tax_Engine.md §9.2 — property non-overlap"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/briefs/SP-10-temporal.md — целиком (схема, алгоритм, ловушки Л-1..Л-12, оракулы О-1..О-11)"
rag:
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/findings/RAG-P2-sp10-drift-temporal.md — диалект-механика, пины"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/ERP-IMPL/findings/RAG-P2-misc-packages.md — kiri_check (PBT)"
consumers: [P2.10, P5.2]
---

# Blueprint: TemporalRepository + SP-10 PoC

## 0. Развязки brief ↔ RAG (решено ДО кодинга, исполнителю не пересматривать)

| # | Вопрос | Решение | Основание |
|:--|:---|:---|:---|
| Р-1 | Ловушка Л-1 (deferred-транзакция Drift) | **ЗАКРЫТА**: drift ≥ 2.34.0 открывает `transaction()` как `BEGIN IMMEDIATE` нативно. Варианты (а)/(б) из brief §7 Л-1 не нужны; НЕ городить `customStatement('BEGIN IMMEDIATE')`. Пин + смоук-тест О-2 | RAG-sp10, CONFIRMED changelog |
| Р-2 | Пин sqlite3 | `^3.4.0` (НЕ 3.3.4 из brief §6 — brief проверялся 2026-07-11, фикс wedged connection #3830 вышел 2026-07-12) | RAG-sp10, CONFIRMED |
| Р-3 | Advisory-lock ключ | 2-int форма `(fnv1a32(rule_key), fnv1a32(jurisdiction_id))` — пара как в brief Л-2, но hash **клиентский** (серверный `hashtext()` невоспроизводим в Dart). Коллизии = более грубая сериализация, корректность не страдает | RAG-sp10 §3 |
| Р-4 | `currentSlice` | Отдельного метода в каноне §3.8 **НЕТ** — только `supersede`/`asOf`. «Текущий срез» = `asOf` без `knowledgeAt` + частичный индекс `sp_current`. Не изобретать третий метод | канон §3.8 дословно |
| Р-5 | Частичный индекс `sp_current` | **НЕ UNIQUE** (RAG-cookbook 2.4 предлагает UNIQUE — это для модели «ровно один текущий»; канон §3.2 допускает НЕСКОЛЬКО активных версий с непересекающимися интервалами — UNIQUE сломает golden V-BOUNDARY). Декларативная страховка неперекрытия — PG EXCLUDE (частичный), п.5 ниже | brief §3, О-3 |
| Р-6 | Плейсхолдеры `?` на drift_postgres | [UNVERIFIED] конвертация `?`→`$n` в customSelect — проверить смоуком в О-2; fallback: в PG-ветке писать `$1, $2` | RAG-sp10 §4 |
| Р-7 | PBT-библиотека | `kiri_check ^1.3.1` (НЕ glados — заморожен 2 года). Точные имена seed/trials-параметров — [UNVERIFIED], смотреть dartdoc перед кодингом; сид в CI фиксировать обязательно | RAG-misc §2.1 |
| Р-8 | PG18 `WITHOUT OVERLAPS` | PG18 prod-ready (CONFIRMED), но UNIQUE-констрейнт не бывает частичным ⇒ ловил бы и замещённые ретро-версии с совпадающим интервалом = ложные падения. Базовый путь — частичный EXCLUDE; WITHOUT OVERLAPS только сравнить в mini-report (ожидаемый вердикт: не подходит для этой модели) | RAG-sp10 2.6 + brief §3 |

---

## 1. Дерево `spikes/sp10_temporal/` (репо `axioma_erp_sdk`, отдельный pubspec)

```
spikes/sp10_temporal/
├── pubspec.yaml
├── build.yaml                           # multi-dialect: sqlite + postgres
├── docker-compose.yaml                  # postgres:16 (базовый) + postgres:18 (опционально, О-9/mini-report)
├── golden/
│   └── sp10.cases.json                  # V-BOUNDARY, V-RETRO, V-NDS-2026, V-B1, V-CLOSE (brief §8)
├── lib/
│   ├── sp10_temporal.dart               # экспорт-фасад
│   └── src/
│       ├── annotations.dart             # @Temporal (п.2)
│       ├── temporal_columns.dart        # mixin колонок (п.3)
│       ├── temporal_row.dart            # контракт строки
│       ├── temporal_repository.dart     # интерфейс §3.8 — ФИКСИРОВАН (п.4)
│       ├── temporal_errors.dart         # sealed-ошибки
│       ├── fnv1a.dart                   # клиентский hash для advisory lock
│       ├── db.dart                      # SpikeDb + таблица SpTemporalRules (п.3)
│       ├── drift_temporal_repository.dart  # реализация supersede/asOf (п.4)
│       └── canonical.dart               # toCanonicalString + sha256-дамп (О-7, Л-7)
├── migrations/
│   ├── sqlite/
│   │   └── 001_ext_index.sql            # generated VIRTUAL + индекс по ext-JSON (п.6)
│   └── pg/
│       ├── 001_schema.sql               # таблица + sp_key_valid + sp_current (те же, что SQLite)
│       ├── 002_overlap_guard.sql        # btree_gist + generated daterange + EXCLUDE (п.5)
│       ├── 003_ext_index.sql            # expression-индекс по ext (п.6)
│       └── 004_roles_revoke.sql         # роли migrator/app + REVOKE/GRANT carve-out (Л-12)
└── test/
    ├── harness/
    │   ├── open_sqlite.dart             # WAL + busy_timeout=5000 + FK
    │   └── open_pg.dart                 # docker PG, роли migrator/app
    ├── property_non_overlap_test.dart   # О-1 (блокирующий DoD-2)
    ├── concurrent_supersede_test.dart   # О-2 (+смоук Р-6)
    ├── golden_runner_test.dart          # О-3/О-4/О-10 — один раннер, оба диалекта
    ├── asof_properties_test.dart        # О-5 a/b/c
    ├── chain_invariants_test.dart       # О-6 (I4: монотонность, ацикличность, fake-clock)
    ├── parity_dump_test.dart            # О-7 (sha256 бит-в-бит)
    ├── explain_plan_test.dart           # О-8 (планировщик использует индексы)
    └── pg_guard_test.dart               # О-9 a-d (только PG, роль app)
```

`pubspec.yaml` (пины — Р-2, brief §6):

```yaml
name: sp10_temporal
publish_to: none
environment:
  sdk: ^3.12.0
dependencies:
  drift: ^2.34.1        # >=2.34.0 ОБЯЗАТЕЛЬНО: transaction() = BEGIN IMMEDIATE (Р-1)
  drift_postgres: ^1.3.1
  postgres: ^3.5.12
  sqlite3: ^3.4.0       # >=3.4.0 ОБЯЗАТЕЛЬНО: фикс wedged connection #3830 (Р-2)
  uuid: ^4.5.3          # v7 — база ULID-генерации (D29/ADR-023)
  clock: ^1.1.2         # инжектируемый now() — §3.8/О-6
  crypto: ^3.0.0        # sha256 паритет-дампа (О-7)
dev_dependencies:
  drift_dev: ^2.34.1
  build_runner: ^2.4.0
  test: ^1.25.0
  kiri_check: ^1.3.1    # PBT — Р-7
```

`build.yaml`:

```yaml
targets:
  $default:
    builders:
      drift_dev:
        options:
          sql:
            dialects: [sqlite, postgres]
```

---

## 2. Аннотация-маркер `@Temporal` (lib/src/annotations.dart)

```dart
/// Маркер темпоральной таблицы (канон 01 §3.2: лёгкая битемпоральность).
/// Контракт для custom-lint `no_temporal_update` (пакет SP-9 / item P2.9):
/// UPDATE/DELETE по таблицам с этой аннотацией запрещены везде, кроме
/// carve-out — тела реализации TemporalRepository.supersede() (§3.8).
class Temporal {
  const Temporal();
}

const temporal = Temporal();
```

Как её видит линт `no_temporal_update` (плотный псевдокод — сам линт пишется в SP-9, здесь только контракт):

```
для каждого вызова update(X) / delete(X) / managers.X.update|delete в AST:
  tableClass := resolved-тип аргумента X (наследник drift Table)
  if tableClass.metadata содержит ElementAnnotation типа Temporal (из axioma_data):
    enclosing := цепочка родительских деклараций вызова
    if enclosing НЕ внутри класса, реализующего TemporalRepository:   # carve-out §3.8
      report('no_temporal_update: запись в темпоральную таблицу только через supersede()')
для customStatement/customUpdate с raw SQL:
  if SQL содержит 'UPDATE|DELETE' + имя любой @Temporal-таблицы (реестр имен из аннотаций):
    report(warning)   # эвристика, точность best-effort
```

---

## 3. Drift-mixin темпоральных колонок + PoC-таблица (lib/src/temporal_columns.dart, db.dart)

Типы — по brief §3 (бит-паритет SQLite↔PG, ловушка Л-4: НЕ drift `dateTime()`):

```dart
import 'package:drift/drift.dart';

/// Темпоральные колонки канона 01 §3.2. Подмешивается в любую темпоральную таблицу.
mixin TemporalColumns on Table {
  /// ULID (uuid v7-сортируемость, D29/ADR-023); autoincrement ЗАПРЕЩЁН.
  late final id = text().named('id')();

  /// [validFrom, validTo): ISO 'YYYY-MM-DD' — лексикографическое сравнение == хронологическое.
  late final validFrom = text().named('valid_from')();

  /// NULL = открытый конец; sentinel 9999-12-31 в БД ЗАПРЕЩЁН (01 §10.6).
  late final validTo = text().nullable().named('valid_to')();

  /// UTC epoch МИКРОсекунды (Л-4: drift-DateTime хранит секунды — ломает I4).
  late final recordedAt = integer().named('recorded_at')();

  /// ULID заместившей версии; NULL = версия активна.
  late final supersededById = text().nullable().named('superseded_by_id')();

  /// Когда замещена (µs UTC, та же транзакция, что supersededById) —
  /// денормализация для as-of-knowledge (brief §3), не новая ось времени.
  late final supersededAt = integer().nullable().named('superseded_at')();

  @override
  Set<Column> get primaryKey => {id};
}
```

```dart
// db.dart — PoC-таблица (мини-двойник tax_rule, brief §3)
@temporal
@TableIndex.sql('''
  CREATE INDEX sp_key_valid
    ON sp_temporal_rule (rule_key, jurisdiction_id, valid_from);
''')
@TableIndex.sql('''
  CREATE INDEX sp_current
    ON sp_temporal_rule (rule_key, jurisdiction_id)
    WHERE superseded_by_id IS NULL;
''')
class SpTemporalRules extends Table with TemporalColumns {
  late final ruleKey = text().named('rule_key')();
  late final jurisdictionId = text().named('jurisdiction_id')();
  late final payload = text()();                                    // канонизированный JSON
  late final ext = text().withDefault(const Constant('{}'))();      // JSON custom fields (DoD-3)

  @override
  String get tableName => 'sp_temporal_rule';
}

@DriftDatabase(tables: [SpTemporalRules])
class SpikeDb extends _$SpikeDb {
  SpikeDb(super.e);
  @override
  int get schemaVersion => 1;
}
```

Внимание Р-5: `sp_current` — НЕ UNIQUE. Harness SQLite (test/harness/open_sqlite.dart, RAG 2.2):

```dart
QueryExecutor openSqlite(File file) => NativeDatabase.createInBackground(
      file,
      setup: (db) {
        db.execute('PRAGMA journal_mode = WAL;');
        db.execute('PRAGMA busy_timeout = 5000;'); // ждать писателя на BEGIN IMMEDIATE
        db.execute('PRAGMA foreign_keys = ON;');
      },
    );
```

---

## 4. TemporalRepository: интерфейс (ФИКСИРОВАН) + реализация supersede/asOf

### 4.1 Интерфейс — транскрипция канона §3.8 дословно (lib/src/temporal_repository.dart)

```dart
abstract interface class TemporalRepository<T extends TemporalRow> {
  /// Append новой версии: в ОДНОЙ транзакции (BEGIN IMMEDIATE на SQLite):
  /// 1) перечитать активные версии ключа (rule_key, jurisdiction_id), проверить non-overlap;
  /// 2) проставить superseded_by_id замещаемым версиям (если замещение);
  /// 3) вставить новую строку (recorded_at = clock.now()).
  Future<T> supersede(T newVersion, {List<String> supersedes});

  /// Срез: активные версии на дату (+ опционально as-of knowledge).
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt});
}
```

Примечания к транскрипции (НЕ правки API):
- в реализации `supersedes` получает дефолт `= const []` — требование компилятора Dart для необязательного non-nullable named, семантика не меняется;
- `asOf` в каноне без key-параметра — возвращает срез всей таблицы; per-key выборки brief §4.2/4.3 — внутренний хелпер `asOfKey(...)` реализации (для резолвера и EXPLAIN-тестов), НЕ часть замороженного API;
- `currentSlice` отдельным методом не существует (Р-4).

```dart
// temporal_row.dart — контракт строки (минимум, нужный репозиторию)
abstract interface class TemporalRow {
  String get id;               // ULID
  String get validFrom;        // ISO 'YYYY-MM-DD'
  String? get validTo;         // NULL = открыт; семантика [from, to)
  int get recordedAt;          // UTC µs
  String? get supersededById;
  int? get supersededAt;
}

// temporal_errors.dart — типизированные ошибки (brief §4.1 шаг 3: не silent-фикс)
sealed class TemporalWriteError implements Exception {
  const TemporalWriteError(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

final class SupersedeTargetNotActive extends TemporalWriteError {
  const SupersedeTargetNotActive(super.message);
}

final class InvalidInterval extends TemporalWriteError {
  const InvalidInterval(super.message);
}

/// Ошибка КОНТЕНТА (§3.2/§3.4/Л-9): пересечение не «подрезается» молча.
final class OverlapViolation extends TemporalWriteError {
  const OverlapViolation(super.message);
}

final class ConcurrentSupersede extends TemporalWriteError {
  const ConcurrentSupersede(super.message);
}
```

### 4.2 fnv1a.dart (Р-3)

```dart
/// FNV-1a 32-bit, детерминирован на клиенте (НЕ серверный hashtext()).
int fnv1a32(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toSigned(32); // pg int4 — signed
}
```

### 4.3 Реализация supersede() — оба диалекта, одна транзакция (drift_temporal_repository.dart)

```dart
final class DriftTemporalRepository
    implements TemporalRepository<SpTemporalRuleRow> {
  DriftTemporalRepository(this.db, {Clock? clock})
      : _clock = clock ?? const Clock();

  final SpikeDb db;
  final Clock _clock;

  /// Только в памяти для сравнения [from,to): NULL → «+inf». В БД sentinel запрещён.
  static const _inf = '9999-12-31';

  @override
  Future<SpTemporalRuleRow> supersede(SpTemporalRuleRow newVersion,
      {List<String> supersedes = const []}) {
    return db.transaction(() async {
      // (1) Захват записи.
      // SQLite: drift >=2.34 — транзакция УЖЕ BEGIN IMMEDIATE, write-lock взят (Р-1).
      // PG: xact-scoped advisory lock по паре ключа (Л-2, Р-3); снимется на COMMIT/ROLLBACK сам.
      if (db.executor.dialect == SqlDialect.postgres) {
        await db.customSelect(
          'SELECT pg_advisory_xact_lock(?, ?)', // Р-6: если '?' не конвертится — '$1, $2'
          variables: [
            Variable.withInt(fnv1a32(newVersion.ruleKey)),
            Variable.withInt(fnv1a32(newVersion.jurisdictionId)),
          ],
        ).get();
      }

      // (2) Перечитать активные версии ключа ПОД локом — не устареют до COMMIT.
      final active = await (db.select(db.spTemporalRules)
            ..where((t) => t.ruleKey.equals(newVersion.ruleKey))
            ..where((t) => t.jurisdictionId.equals(newVersion.jurisdictionId))
            ..where((t) => t.supersededById.isNull()))
          .get();

      // (3) Валидации: нарушение ⇒ исключение ⇒ ROLLBACK всей транзакции.
      final activeIds = {for (final a in active) a.id};
      for (final sid in supersedes) {
        if (!activeIds.contains(sid)) {
          throw SupersedeTargetNotActive('$sid не активна для ключа '
              '(${newVersion.ruleKey}, ${newVersion.jurisdictionId})');
        }
      }
      final nTo = newVersion.validTo;
      if (nTo != null && newVersion.validFrom.compareTo(nTo) >= 0) {
        throw InvalidInterval('[${newVersion.validFrom}, $nTo)');
      }
      // non-overlap по (active \ supersedes) — Л-8; [from,to): a.from < b.to && b.from < a.to
      for (final a in active.where((a) => !supersedes.contains(a.id))) {
        final overlap =
            newVersion.validFrom.compareTo(a.validTo ?? _inf) < 0 &&
                a.validFrom.compareTo(newVersion.validTo ?? _inf) < 0;
        if (overlap) {
          throw OverlapViolation(
              'new [${newVersion.validFrom},${newVersion.validTo ?? '∞'}) '
              '× active ${a.id} [${a.validFrom},${a.validTo ?? '∞'})');
        }
      }

      // (4) I4: recorded_at строго монотонно в цепочке (Л-4: max(now, prev+1µs)).
      var recordedAt = _clock.now().toUtc().microsecondsSinceEpoch;
      final maxActive =
          active.fold<int>(0, (m, a) => a.recordedAt > m ? a.recordedAt : m);
      if (recordedAt <= maxActive) recordedAt = maxActive + 1;

      // (5) INSERT новой версии. id сортируем, но НЕ ключ порядка версий (Л-10).
      final id = const Uuid().v7();
      await db.into(db.spTemporalRules).insert(SpTemporalRulesCompanion.insert(
            id: id,
            ruleKey: newVersion.ruleKey,
            jurisdictionId: newVersion.jurisdictionId,
            validFrom: newVersion.validFrom,
            validTo: Value(newVersion.validTo),
            recordedAt: recordedAt,
            payload: newVersion.payload,
            ext: Value(newVersion.ext),
          ));

      // (6) Замещаемым — superseded_by_id + superseded_at; guard от гонки.
      //     valid_to старой версии НЕ трогаем (базовый чистый append, brief §4.1;
      //     вариант 6b carve-out UPDATE valid_to — отдельная ветка эксперимента mini-report п.3).
      for (final sid in supersedes) {
        final n = await (db.update(db.spTemporalRules)
              ..where((t) => t.id.equals(sid))
              ..where((t) => t.supersededById.isNull()))
            .write(SpTemporalRulesCompanion(
          supersededById: Value(id),
          supersededAt: Value(recordedAt),
        ));
        if (n != 1) throw ConcurrentSupersede('$sid уже замещена параллельно');
      }

      return (await (db.select(db.spTemporalRules)
            ..where((t) => t.id.equals(id)))
          .getSingle());
    });
    // Ретрай SQLITE_BUSY (истёк busy_timeout): вызывающий оборачивает в retry
    // с jitter — транзакция идемпотентно повторяема, re-read (2) отсечёт проигравшего.
  }
```

### 4.4 asOf() — текущее знание и as-of-knowledge (brief §4.2/§4.3)

```dart
  @override
  Future<List<SpTemporalRuleRow>> asOf(DateTime validAt,
      {DateTime? knowledgeAt}) {
    final d = validAt.toIso8601String().substring(0, 10); // 'YYYY-MM-DD'
    if (knowledgeAt == null) {
      // Текущее знание — предикат буквально 'superseded_by_id IS NULL',
      // иначе частичный индекс sp_current не возьмётся (О-8, RAG 2.7).
      return (db.select(db.spTemporalRules)
            ..where((t) => t.supersededById.isNull())
            ..where((t) => t.validFrom.isSmallerOrEqualValue(d))
            ..where((t) =>
                t.validTo.isNull() | t.validTo.isBiggerThanValue(d))) // строго <: [from,to)
          .get();
    }
    final k = knowledgeAt.toUtc().microsecondsSinceEpoch;
    // «Что система знала на K» (§3.2, кейс № 228-ФЗ): на момент K записана и ещё не замещена.
    return (db.select(db.spTemporalRules)
          ..where((t) => t.recordedAt.isSmallerOrEqualValue(k))
          ..where((t) =>
              t.supersededAt.isNull() | t.supersededAt.isBiggerThanValue(k))
          ..where((t) => t.validFrom.isSmallerOrEqualValue(d))
          ..where((t) => t.validTo.isNull() | t.validTo.isBiggerThanValue(d)))
        .get();
  }
}
```

Ловушка Л-3 (проверяется О-3): правая граница строго `<` — `validTo.isBiggerThanValue(d)`, НЕ `>=`. Ловушка Л-5: `valid_to IS NULL OR ...` всегда первым дизъюнктом.

---

## 5. PG-страховка non-overlap (migrations/pg/002_overlap_guard.sql) — потребитель P5.2

Отдельные raw-SQL миграции: Migrator API drift — SQLite-specific (RAG CONFIRMED), drift-schema API для PG НЕ использовать (Л-11).

```sql
-- 002_overlap_guard.sql — аддитивно к 001_schema.sql (доказательство 01 §7.2 п.3)
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- generated daterange STORED поверх valid_from/valid_to (канон §3.2: range-тип обязателен,
-- две DATE-колонки констрейнтом не покрываются). NULL valid_to => открытый конец.
ALTER TABLE sp_temporal_rule
  ADD COLUMN validity daterange GENERATED ALWAYS AS
    (daterange(valid_from::date, valid_to::date, '[)')) STORED;

-- Базовый путь (PG 16/17/18): частичный EXCLUDE — только АКТИВНЫЕ версии (I3).
ALTER TABLE sp_temporal_rule ADD CONSTRAINT sp_no_overlap
  EXCLUDE USING gist (rule_key WITH =, jurisdiction_id WITH =, validity WITH &&)
  WHERE (superseded_by_id IS NULL);

-- PG18-вариант (только сравнение в mini-report п.4, НЕ базовый — Р-8):
-- UNIQUE ... WITHOUT OVERLAPS не бывает частичным ⇒ упадёт на замещённой ретро-версии
-- с совпадающим интервалом. Ожидаемый вердикт: остаёмся на частичном EXCLUDE.
-- ALTER TABLE sp_temporal_rule ADD CONSTRAINT sp_temporal_uq
--   UNIQUE (rule_key, jurisdiction_id, validity WITHOUT OVERLAPS);
```

```sql
-- 004_roles_revoke.sql — I2-дисциплина + carve-out §3.8 (Л-12: app подключается НЕ владельцем!)
CREATE ROLE sp10_app LOGIN PASSWORD 'sp10';
GRANT SELECT, INSERT ON sp_temporal_rule TO sp10_app;
REVOKE UPDATE, DELETE ON sp_temporal_rule FROM sp10_app;
GRANT UPDATE (valid_to, superseded_by_id, superseded_at) ON sp_temporal_rule TO sp10_app;
```

---

## 6. Индексы: «текущий срез» + generated по ext-JSON — оба диалекта (DoD-3/DoD-4)

«Текущий срез» — частичный индекс `sp_current` из п.3, DDL идентичен на обоих диалектах (заведён через `@TableIndex.sql`, валидируется на билде). Ext-индекс — семантика единая, DDL диалект-специфичен (01 §5.1 п.3), в per-dialect миграциях:

```sql
-- migrations/sqlite/001_ext_index.sql
-- Л-6: через ALTER TABLE только VIRTUAL (STORED = пересоздание таблицы);
-- для индекса VIRTUAL достаточно — индекс материализует значение.
ALTER TABLE sp_temporal_rule ADD COLUMN ext_f TEXT
  GENERATED ALWAYS AS (json_extract(ext, '$.plg_x.field')) VIRTUAL;
CREATE INDEX sp_ext_f ON sp_temporal_rule (ext_f);
-- В запросах ссылаться на ИМЯ колонки (ext_f = ?), не на json_extract(...) — иначе
-- планировщик может не взять индекс; отсутствующий путь → SQL NULL ⇒ искать IS NULL.
```

```sql
-- migrations/pg/003_ext_index.sql — expression-индекс, #>> всегда text (Л-7)
CREATE INDEX sp_ext_f ON sp_temporal_rule ((ext::jsonb #>> '{plg_x,field}'));
```

Паритет типов (Л-7): SQLite `json_extract` типизирован по содержимому, PG `#>>` — text ⇒ сравнение в паритет-дампе только после `toCanonicalString` (lib/src/canonical.dart), не по сырым значениям драйверов.

---

## 7. Тест-скелеты

### 7.1 О-1 property non-overlap (блокирующий DoD-2) — kiri_check stateful

```dart
// test/property_non_overlap_test.dart
import 'package:kiri_check/kiri_check.dart';
import 'package:kiri_check/stateful_test.dart';   // Behavior/Command: shrink самой последовательности
import 'package:test/test.dart';

/// Операция для генератора: ключи из 3–5 rule_key × 2–3 jurisdiction_id,
/// интервалы случайные [from,to) и open-ended, ретро (from в прошлом),
/// стыки впритык (a.to == b.from — НЕ overlap), supersedes ⊆ активных модели.
final class SupersedeOp {
  SupersedeOp(this.ruleKey, this.jurisdictionId, this.validFrom, this.validTo,
      this.supersedes);
  final String ruleKey, jurisdictionId, validFrom;
  final String? validTo;
  final List<String> supersedes;
}

/// Эталонная in-memory модель: повторяет семантику supersede (валидация Л-8).
final class TemporalModel {
  final active = <String, List<({String id, String from, String? to})>>{};
  bool wouldReject(SupersedeOp op) { /* та же проверка (active \ supersedes) */ }
  void apply(SupersedeOp op, String newId) { /* insert + перенос supersedes в замещённые */ }
}

final class TemporalBehavior extends Behavior<TemporalModel, DriftTemporalRepository> {
  // initialState() → TemporalModel(); createSystem() → свежая БД (harness, оба диалекта);
  // generateCommands() → [Action('supersede', supersedeOpArb(state), (m, sys, op) async {
  //   final expectReject = m.wouldReject(op);
  //   try { final row = await sys.supersede(toRow(op), supersedes: op.supersedes);
  //         expect(expectReject, isFalse); m.apply(op, row.id); }
  //   on OverlapViolation catch (_) { expect(expectReject, isTrue); }
  //   // инвариант ПОСЛЕ КАЖДОЙ операции + атомарность отката:
  //   await expectNonOverlapInvariant(sys.db);     // ∀ пары активных одного ключа
  //   await expectDbMatchesModel(sys.db, m);       // отклонённая операция не меняет состояние
  // })];
  // [UNVERIFIED] точные имена API kiri_check (Action/Command, seed, trials) — сверить
  // с dartdoc kiri_check 1.3.1 перед кодингом (RAG-misc §4); последовательности 50–200 операций.
}

void main() {
  // Сид фиксировать и логировать: CI-детерминизм обязателен (§9.2).
  property('О-1: последовательности supersede никогда не создают overlap', () {
    runBehavior(TemporalBehavior());
  });
}
```

### 7.2 О-2 конкурентный non-overlap (не PBT — детерминированный сценарий, 2 соединения)

```dart
// test/concurrent_supersede_test.dart
void main() {
  test('sqlite: 2 соединения на один файл, конкурентный supersede одного ключа', () async {
    // оба через openSqlite(file) — WAL + busy_timeout=5000
    final results = await Future.wait([
      guarded(() => repo1.supersede(rowA, supersedes: [v0.id])),   // пересекающиеся
      guarded(() => repo2.supersede(rowB, supersedes: [v0.id])),   // интервалы
    ]);
    // drift>=2.34: второй писатель ЖДЁТ на BEGIN IMMEDIATE (busy_timeout), затем
    // его re-read видит замещённый v0 ⇒ SupersedeTargetNotActive/ConcurrentSupersede.
    expect(results.where((r) => r.ok).length, 1);           // ровно один победитель
    expect(results.where((r) => r.err is TemporalWriteError).length, 1);
    await expectNonOverlapInvariant(db);                    // и НИКАКИХ SQLITE_BUSY-паник
  });

  test('pg: N конкурентных пар — advisory lock сериализует', () async {
    // 2 соединения (роль app), N=50 пар конфликтующих supersede;
    // заодно смоук Р-6: pg_advisory_xact_lock(?, ?) — плейсхолдеры доехали?
    // оракул: победитель на каждый конфликт ровно один, без deadlock/lost update.
  });

  test('О-6: fake-clock — два supersede в один тик, recorded_at всё равно растёт', () async {
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 1)), () async {
      final a = await repo.supersede(v1);
      final b = await repo.supersede(v2, supersedes: [a.id]);
      expect(b.recordedAt, greaterThan(a.recordedAt));      // правило max(now, prev+1µs)
    });
  });
}
```

### 7.3 О-8 планировщик использует индексы (по RAG 2.7; ≥10k строк из генератора О-1)

```dart
test('sqlite: sp_current используется', () async {
  final plan = await explainQueryPlan(db,
      "SELECT * FROM sp_temporal_rule WHERE rule_key = ? AND jurisdiction_id = ? "
      "AND superseded_by_id IS NULL");            // предикат ДОЛЖЕН вложиться в WHERE индекса
  expect(plan, contains('sp_current'));
});
test('pg: Index Scan после ANALYZE', () async {
  await db.customStatement('ANALYZE sp_temporal_rule');
  await db.transaction(() async {
    await db.customStatement('SET LOCAL enable_seqscan = off');  // малые таблицы → seqscan
    final plan = await explainJson(db, /* тот же запрос + запрос по ext-полю */);
    expect(plan, anyOf(contains('Index Scan'), contains('Bitmap Index Scan')));
  });
});
```

Остальные скелеты — по brief §8 напрямую: golden_runner_test.dart исполняет `golden/sp10.cases.json` формата `{ops: [...], asOfChecks: [{validAt, knowledgeAt?, expectIds}]}` одним раннером на обоих диалектах (векторы V-BOUNDARY/V-RETRO/V-NDS-2026/V-B1/V-CLOSE переедут в D7 как regression-suite — писать переносимо); parity_dump_test.dart — canonical dump (сортировка по `(rule_key, jurisdiction_id, recorded_at)`, `toCanonicalString`, канонизированный JSON) → sha256 SQLite == sha256 PG, расхождение = блокер; pg_guard_test.dart — О-9 a–d под ролью `sp10_app`.

---

## 8. Как использовать (привязка к items)

**P2.10 — SP-10 temporal-on-Drift (несущий спайк, IT-1):**
1. Создать `spikes/sp10_temporal/` по дереву п.1 (репо `axioma_erp_sdk` уже существует после P1.1–P1.3). Пины п.1 — обязательные, НЕ поднимать/опускать без нового RAG.
2. Порядок: п.3 (таблица+harness) → п.4 (репозиторий) → golden-раннер (О-3/О-4/О-10) → п.7.1 О-1 → п.7.2 О-2 → п.6 + п.7.3 (О-8) → п.5 + О-9 (PG-docker, роли) → О-5/О-6/О-7.
3. DoD — brief §1 (5 пунктов), полный список оракулов — brief §8. Mini-report — brief §9; пункт 1 (способ IMMEDIATE) предрешён Р-1 — фиксируется смоуком О-2, не исследованием; пункт 5 (PBT) предрешён Р-7. Эксперимент по mini-report п.3 (append vs carve-out UPDATE valid_to) — обе ветки, рекомендация по критерию replay-инварианта §3.9 п.3 (дефолт: чистый append).
4. НЕ менять: сигнатуры §3.8 (п.4.1), конвенции §3.2 (типы колонок п.3), семантику ошибок. Конфликт с планом — план главнее, фиксировать в handoff.

**P5.2 — эпик D `axioma_data` (D7 TemporalRepository):**
- `annotations.dart`, `temporal_columns.dart`, `temporal_row.dart`, `temporal_repository.dart`, `temporal_errors.dart`, `fnv1a.dart` переезжают из спайка в `axioma_data` как есть (модуль generic-реализации — параметризовать таблицей/companion по выводам mini-report).
- `migrations/pg/002+004` — шаблон PG-страховок P5.2: отдельный raw-SQL слой миграций (НЕ drift Migrator — Л-11/RAG), частичный EXCLUDE — базовый (Р-8).
- `golden/sp10.cases.json` + golden-раннер — regression-suite D7 (IT-3), переносить без переписывания.
- Контракт `@Temporal` из п.2 — вход для линта `no_temporal_update` (SP-9/P2.9): линт резолвит аннотацию из `axioma_data`.
