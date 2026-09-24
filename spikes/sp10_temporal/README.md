# SP-10 — temporal-on-Drift

Вердикт: **подтверждён в пределах PoC** для I3/I4 и replay на SQLite и
PostgreSQL 16. Исполнимые SQL-примеры brief уточнены по результатам запуска;
сигнатуры `TemporalRepository` и канонические инварианты сохранены. Перенос
уточнений в D7 вынесен в ERP-IMPL D42, без изменения дизайн-канона.

Это самостоятельный эксперимент, не продуктовый `axioma_data`. Публичный
`asOf(validAt, knowledgeAt: ...)` возвращает срез всей таблицы; `asOfKey` —
хелпер реализации для одного ключа. Конструктор реализации связывает write-scope
с `(rule_key, jurisdiction_id)`. Входные id/recordedAt не принимаются как
сохранённая идентичность: репозиторий генерирует новую ULID и logical timestamp.
Тесты паритета инжектируют одинаковую последовательность ULID и clock.

## Воспроизведение

Из этой директории, на Dart 3.13.4 Linux x64:

```bash
dart pub get --enforce-lockfile
dart run build_runner build
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed .
PARITY_PG_URL=postgres://postgres:TEST_PASSWORD@127.0.0.1:PORT/postgres dart test --reporter expanded
```

Нужен отдельный тестовый PostgreSQL 16 с правом создавать БД и роли.
Harness создаёт новую БД, ограниченную app-роль и два независимых соединения
на каждый fixture; удаляет только созданные им объекты. БД из URL не мигрируется
и не очищается. Без URL PG-тесты падают явно. SQLite использует временный файл,
два фоновых изолята, WAL, foreign keys и `busy_timeout=5000`.

Пины: drift 2.34.4, drift_dev 2.34.5, drift_postgres 1.3.1,
sqlite3 3.6.0, postgres 3.5.17, kiri_check 1.3.1, clock 1.1.2,
ulid 2.0.1. Фактический сервер: PostgreSQL 16.14. Корневой workspace не менялся.
Схема генерируется с `dialects: [sqlite, postgres]`; PG ALTER-страховки
устанавливаются отдельно от Drift Migrator, под owner-ролью.

## Результаты и уточнения

Итоговый прогон 2026-09-24: **28 тестов PASS**; генерация, analyze,
форматирование и enforced lockfile — PASS. Канонический дамп — 264 415 байт,
SHA-256 `562465611b73c4f6162941937d2a91741f91ea941fc5a97f1c68119b0eb63e16`.
Микрозамер column/join на 100 чтений: SQLite 2144/1892 µs, PG 7174/9288 µs.

1. **Транзакция.** Drift 2.34.4 уже использует `BEGIN IMMEDIATE` в
   `Sqlite3Delegate.transactionDelegate`; ручной BEGIN не нужен. Тест удерживает
   транзакцию после SELECT, до первой записи: второй писатель ждёт, затем
   успешно продолжает. На каждом движке 20 гонок первоначальной вставки и
   20 гонок замещения дают ровно одного победителя, без SQLITE_BUSY/deadlock.
   PG применяет двухкомпонентный FNV-1a из blueprint и
   `pg_advisory_xact_lock($1::int4, $2::int4)`. Явный int4 необходим:
   drift_postgres передаёт Dart int как bigint, а двухаргументной bigint-перегрузки
   у функции нет (воспроизведён SQLSTATE 42883).

2. **PG generated range.** Буквальный `valid_from::date` из brief не допускается
   в STORED generated column: SQLSTATE 42P17. Применён immutable
   `make_date(substring(year)::int, substring(month)::int, substring(day)::int)`.
   Логические даты остаются ISO TEXT на обоих движках; NULL даёт открытый конец.
   Репозиторий отвергает неверные/неканонические даты до INSERT.

3. **Замещение и EXCLUDE.** Немедленный EXCLUDE блокирует INSERT новой версии
   до снятия старой с активного среза (23P01). Выбран
   `DEFERRABLE INITIALLY IMMEDIATE`, а внутри supersede —
   `SET CONSTRAINTS sp_no_overlap DEFERRED`. Это сохраняет INSERT-before-retire
   из brief и немедленный self-FK; к COMMIT пересечений быть не может.
   Тесты проверяют raw INSERT, частичность, ошибку на COMMIT, откат после
   поздней ошибки UPDATE и дальнейшую пригодность соединения.

4. **Knowledge-срез.** Выбрана `superseded_at` в той же транзакции, что ссылка
   на замену. LEFT JOIN на замену даёт те же результаты на пяти граничных K.
   Двухстрочный микрозамер 100 чтений служит лишь сравнением механики, не NFR.
   UTC instant хранится в INTEGER/BIGINT микросекундах; `max(now, maxActive+1µs)`
   сохраняет I4 при одинаковом или отступившем clock. Если физические часы
   отстают от logical watermark, K=`clock.now()` ещё не включает новую версию;
   равенство current и knowledge-now проверяется после watermark.

5. **Закрытие интервала.** Рекомендован чистый append: ограниченная копия
   старого правила, затем соседняя версия. Экспериментальный флаг
   `closeHistoricalInterval` существует только для отрицательного сравнения:
   UPDATE старого valid_to уничтожает прежнее знание. В D7 этот флаг переносить
   нельзя. V-CLOSE фиксирует append-семантику.

6. **Индексы.** SQLite — generated VIRTUAL TEXT `ext_f` + btree, PG —
   expression btree по `ext::jsonb #>> '{plg_x,field}'` (brief §5).
   Число 22 и строка "22" ищутся одинаково, исходный JSON не теряет типы.
   `sp_current` расширен третьим ключом `valid_from`: WHERE остаётся
   `superseded_by_id IS NULL`, индекс не UNIQUE. EXPLAIN на 10 000 строках
   (250 ключей × 20 соседних effective-интервалов × 2 knowledge-версии), после
   ANALYZE, выбирает `sp_current` и `sp_ext` на обоих движках без planner hints.
   Это доказательство применимости, не обещание любого плана: на первоначальном
   наборе с одной активной версией/ключ SQLite предпочёл `sp_key_valid`, PG —
   частичный GiST `sp_no_overlap`. Конкурирующие индексы не удалялись.

7. **Паритет.** SQL collation PostgreSQL сортировала смешанные upper/lower-case
   ключи иначе, чем SQLite BINARY. Канонический дамп явно сортирует в Dart по
   `(rule_key, jurisdiction_id, recorded_at)` и сохраняет все значения. SHA-256
   совпадает для трёх последовательностей и всех пяти goldens; JSON-ключи
   канонизируются, данные не подменяются отдельными expected для диалектов.

8. **PG16 / PG18.** Проверенный базовый путь — частичный EXCLUDE. PG18 в этом
   прогоне не запускался; WITHOUT OVERLAPS не имеет частичного WHERE в UNIQUE
   и потому не является прямой заменой для активных версий этой схемы.
   Тонкий собственный PG-драйвер не понадобился; нужны `$n`-плейсхолдеры,
   явный int4 для advisory lock и отдельный PG DDL.

## Оракулы

| Оракул | Проверка |
|---|---|
| O-1 | kiri_check seed 241010: 4 shrinkable списка по 50–200 операций на движок; дополнительно seeds 240910/240911/240912 × 120 операций, 4 ключа × 3 юрисдикции |
| O-2 | 40 конкурентных пар на движок, независимые соединения, re-read под lock |
| O-3 | V-BOUNDARY, V-NDS-2026, ежедневный перебор трёх соседних интервалов |
| O-4 | V-RETRO, границы K до/на INSERT и supersede, сохранность прежнего payload/ext/validity |
| O-5 | Повторяемость asOfKey, ≤1 результат на ключ, current=knowledge после logical watermark; whole-table asOf отдельно |
| O-6 | Цепочки без циклов, recordedAt строго растёт, одинаковые/отступающие часы |
| O-7 | Byte-for-byte дамп и SHA-256, включая ULID, µs, JSON и ext-запрос |
| O-8 | Разбор EXPLAIN, `sp_current`/`sp_ext`, 10 000 строк на движок |
| O-9 | Raw overlap → 23P01 в PG; inactive raw INSERT разрешён; app не owner/superuser, UPDATE payload/recorded_at и DELETE → 42501; carve-out разрешён; SQLite raw-обход явно возможен |
| O-10 | V-B1: федеральная и региональная версии одновременно активны |

Seed-прогоны принимают/отклоняют соответственно 88/32, 85/35 и 88/32 операций.
Инвариант проверяется после каждой операции независимым перебором покрытых дат;
при отказе сравнивается весь снимок. Shrinking kiri_check сжимает список
детерминированных operation seeds и их значения; это не отдельный stateful runner.
O-11 (100k/p99), работа через пул соединений, другие платформы, production
миграции, RLS и пользовательский контент не проверялись.

Источники проверены 2026-09-24: установленный код Drift
`lib/src/sqlite3/database.dart`, [PG generated columns](https://www.postgresql.org/docs/16/ddl-generated-columns.html),
[PG constraints](https://www.postgresql.org/docs/16/sql-createtable.html),
[PG18 UNIQUE grammar](https://www.postgresql.org/docs/18/sql-createtable.html),
[Drift transactions](https://drift.simonbinder.eu/dart_api/transactions/).
Perplexity использован как навигация; SQL-выводы воспроизведены тестами.
