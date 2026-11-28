# H10 — Test & Performance Strategy Contract

Статус: ready. Держатель: P3.2 / IT-7. Этот контракт задаёт обязательные проверки при реализации пакетов; результаты спайков остаются исходными измерениями, а не продуктовыми SLA. Основание: `plans/erp/00_MASTER_PLAN_V3.md` §12.2, `plans/erp/01_Data_Model_and_Tax_Engine.md` §9, `plans/erp/02_Codebase_Architecture.md` §2.3, `plans/erp/legacy/axioma-plan-v2.md` §4.2.

## 1. Уровни тестов × модуль

`U` — unit на чистом домене и application с fake-инфраструктурой; `P` — генеративные свойства с сохранённым seed; `G` — версионированные golden-кейсы; `C` — публичный/межпакетный contract; `E` — end-to-end сценарий с собранными зависимостями; `DB` — integration на реальных SQLite и PostgreSQL. `✓` означает обязательный уровень для затронутого поведения, `—` — уровень не требуется самим пакетом (потребитель может добавить его). Для схемы, SQL или миграций `DB` обязателен даже при зелёных unit-тестах.

| Пакет | U | P | G | C | E | DB | Предмет обязательной проверки |
|:--|:--:|:--:|:--:|:--:|:--:|:--:|:--|
| `axioma_utils` | ✓ | ✓ | — | ✓ | — | — | Money, allocation, время, canonical JSON |
| `axioma_events` | ✓ | ✓ | — | ✓ | ✓ | — | порядок доставки, отписка, изоляция подписчика |
| `axioma_core` | ✓ | — | — | ✓ | ✓ | — | context, scope, lifecycle и DI |
| `axioma_plugins` | ✓ | — | — | ✓ | ✓ | — | manifest, загрузка и unload |
| `axioma_data` | ✓ | ✓ | — | ✓ | ✓ | ✓ | схемы, temporal, semantic query, миграции |
| `axioma_sync` | ✓ | ✓ | — | ✓ | ✓ | ✓ | idempotency, replay, локальная очередь |
| `axioma_authz` | ✓ | ✓ | — | ✓ | ✓ | ✓ | PDP/RLS, deny и tenant isolation |
| `axioma_tax` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | §9.2, закон как тест, SQLite↔PG |
| `axioma_regcontent` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | валидация, golden при apply, версии правил |
| `axioma_finance` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | I1/I2/I5/I6/I9/I12, сторно и баланс |
| `axioma_router` | ✓ | — | — | ✓ | ✓ | — | маршрутизация, режимы ошибки |
| `axioma_ui` | ✓ | — | ✓ | ✓ | ✓ | — | виджеты, доступность, таблица и масштаб текста |
| `axioma_mcp` | ✓ | — | — | ✓ | ✓ | — | tool tier, PDP и ошибки на границе |
| `axioma_assistant` | ✓ | ✓ | — | ✓ | ✓ | — | trace, инъекции, подтверждение записи |
| `axioma_fiscal` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | фискальные расчёты и адаптер хранения |
| `axioma_receipt` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | чек, возврат, очередь и хранение |
| `axioma_contracts` | ✓ | — | — | ✓ | — | — | публичные типы и сериализация |
| `axioma_module_api` | ✓ | — | — | ✓ | — | — | совместимость интерфейса модуля |
| `axioma_dev_runtime` | ✓ | — | — | ✓ | ✓ | — | host ↔ plugin совместимость |
| `axioma_cli` | ✓ | — | — | ✓ | ✓ | — | команды и коды выхода |
| `axioma_dev_sdk` | ✓ | — | — | ✓ | ✓ | — | связанный набор версий пяти contracts |

Расположение тестов пакета следует §2.3: `test/unit`, `test/integration`, `test/property`, `test/golden`. Contract и E2E могут лежать в `test/integration` или общем harness, если в отчёте CI указан владелец и тестовый уровень. У публичных contracts проверяется совместимость экспорта и wire-формата; для `axioma_dev_sdk` проверяется linked-version lane.

## 2. Coverage-policy и DoD

Числовые пороги применяются к исполняемому коду `lib/`, исключая сгенерированный `*.g.dart`; охват строк считается по затронутому пакету и проверяется в CI до мержа: **≥80%** для каждого пакета, **≥90%** для `axioma_data`, `axioma_authz`, `axioma_tax`, `axioma_finance`, `axioma_fiscal`, `axioma_receipt`. Для изменённой ветви, реализующей I1–I12 или запрет доступа, требуется **100% проверенных исходов** (успех, отказ и граничный случай) по явному перечню тест-кейсов; процент строк не заменяет это требование. Пока пакет является только каркасом, числовой порог применяется при первой функциональной реализации, а не к пустому `lib/`.

Все 17 свойств из `01 §9.2` составляют обязательный CI-lane налогового движка; новые свойства добавляются при расширении соответствующего домена. Golden налогов живут вместе с версиями контент-пакетов и прогоняются при apply, в CI издателя — на исторической матрице. Расхождение хотя бы одного значения SQLite↔PG или trace-hash для одного и того же кейса блокирует merge независимо от процента coverage. Фискальные и финансовые golden фиксируют ожидаемые суммы в minor units и основание расчёта.

Наблюдаемость входит в DoD интеграционного сценария: проверяются структурные поля и propagation correlation/request ID, а по применимому контуру — sync batch, fiscal operation, printer job/KOT, heartbeat, SyncQueue backlog/oldest age, очередь печати, свободное место, миграция, лицензия и AI tool audit trail (`v2 §4.2`). Чувствительные значения в логах не используются как тестовый oracle.

Автоматический контроль coverage: job `coverage:H10` в
`.github/workflows/ci.yaml`, реализация и воспроизведение —
[`tools/coverage/README.md`](../../tools/coverage/README.md). Job объединяет все
test levels, сохраняет нулевые hits неиспользуемых библиотек и проверяет
неизменность исходников/lockfile. Частичный native-only запуск не принимает H10.

### Свойства налогового движка

CI воспроизводит входные данные денежного, налогового, финансового и темпорального наборов командой `AXIOMA_PROPERTY_SEED=640017 dart run melos run test:property --no-select`. PostgreSQL должен быть доступен на порте 55452. Для локальной проверки без переменной используются исходные значения seed каждого набора.

| ID | Свойство | Формулировка |
|:---|:---|:---|
| PT-1 | **Детерминизм** | ∀ (ruleset, facts): calculate() дважды → идентичный результат и trace-hash |
| PT-2 | **Диалект-паритет** | ∀ кейс: результат на SQLite-собранном ruleset == PG-собранном, бит-в-бит до копейки |
| PT-3 | **Replay** | ∀ проведённый расчёт: calculate(ruleset as-of его knowledge_at, facts из trace) == сохранённый результат |
| PT-4 | **Непрерывность шкал** | ∀ marginal schedule: f(base) непрерывна в границах brackets; f монотонно неубывающая по базе |
| PT-5 | **Switch-шкалы** | ∀ switch schedule: на границе результат меняется скачком ровно один раз; ставка до/после соответствует brackets |
| PT-6 | **Границы дат** | ∀ правило с valid_to=D: расчёт на D−1 берёт старую версию, на D — новую ([from,to) эксклюзивность); спец-кейсы 31.12→01.01 (НДС 20→22%) |
| PT-7 | **Дата-семантика** | операция с shipment=2025-12-31, payment=2026-01-05: НДС по правилам 2025, УСН по правилам 2026 |
| PT-8 | **Округление** | Σ(per-line rounding) vs per-document rounding расходится ≤ n копеек и соответствует decl. scope (включая `per_payer_period` — накопительное округление за период); идемпотентность округления |
| PT-9 | **Резолвер: детерминированность** | ∀ (date, zone, context): ровно один победитель; перестановка порядка вставки правил не меняет результат |
| PT-10 | **Резолвер: наследование зон** | правило субъекта перекрывает федеральное, муниципальное — оба; удаление муниципального возвращает субъектное |
| PT-11 | **Non-overlap** | последовательность supersede-операций (включая конкурентные) никогда не создаёт пересечения интервалов |
| PT-12 | **Накопители** | rebuild(журнал) == инкрементальное состояние `tax_payer_state`; после сторно rebuild == инкремент |
| PT-13 | **Ретро-нейтральность** | ретро-версия правила не меняет ни одного сохранённого `tax_calculation`; diff-прогон находит ровно затронутые документы |
| PT-14 | **Мультивалютный баланс** (RV-1 I-1) | ∀ entry с ногами в разных валютах: Σд=Σк держится по `base_amount_minor`; по transaction-валютам инвариант не применяется |
| PT-15 | **Сторно на version-грануле** (RV-1 I-9) | reversal копирует `account_version_id`/`tax_calculation_id` оригинала; вклад пары в `fin_balance_projection` по version_id = 0 |
| PT-16 | **Ничья специфичности** (RV-1 I-6) | два неэквивалентных правила с равным score+priority на одном `(rule_key, jurisdiction)` → резолв падает ошибкой, не выбирает молча по id; включая кросс-пакетный случай |
| PT-17 | **Свежесть накопителей** (RV-1 I-10) | calculate() с накопителем, чей watermark < позиции последнего влияющего постинга, — отклоняется до re-агрегации |

## 3. Mock vs real и диалект-паритет

Fake/mock допустимы в unit для времени, сети, принтера, LLM и отказов. Любая схема, запрос, миграция, tenant-граница, темпоральность или транзакционный инвариант дополнительно проверяется реальными SQLite и PostgreSQL в одном CI job на одном seed/фикстуре. Сравниваются нормализованные типизированные Dart-результаты и, где требуется каноном, байтовый результат; сырые типы строк драйверов и идентичность SQL-планов не являются критерием паритета. SQLite включает `foreign_keys=ON` на каждом соединении. PostgreSQL-проверка использует настоящий сервер и отдельную тестовую БД/схему; мок PostgreSQL не закрывает DB-уровень.

Обязательные сценарии: SQLite↔PG для `axioma_data` и каждого пакета с собственной схемой/SQL; I1–I12 и `01 §9.2` по их владельцам; golden-tax на обоих диалектах. Миграции проверяют соответствующий путь каждого движка, а не предполагают равенство механизмов. Планы запросов сохраняются как диагностическое evidence вместе с индексами; конкретный физический план может различаться. Паритетные ловушки §6 адресуют точки, где равный SQL-текст не гарантирует равное поведение.

## 4. Нагрузочная дисциплина и повторяемый harness

Базовый повторяемый harness SP-17: [`tools/perf/README.md`](../../tools/perf/README.md), реализация `tools/perf`, [отчёт SP-17](../../spikes/sp17_semantic_perf/README.md). Пример CLI из корня репозитория после `cd tools/perf`:

```bash
dart pub get --enforce-lockfile
dart run bin/generator.dart --rows 100000 --seed 42 --out journal.db
dart run bin/runner.dart --db journal.db --scenario warm --json warm.json
dart run bin/runner.dart --db journal.db --scenario cold --iterations 50 --json cold.json
dart run bin/runner.dart --db journal.db --scenario writer --json writer.json
dart run bin/runner.dart --db journal.db --scenario rollup --json rollup.json
```

`--rows` означает строки журнала **на организацию**; генератор создаёт две организации. Для PG используется `PERF_PG_URL` и отдельная свежая БД; полный CLI и параметры — в документации harness. Фиксируются seed (baseline 42, контрольный 43), версии SDK/движка, lockfile, CPU/governor, ОС/диск, PRAGMA, размер и селективность выборки, EXPLAIN и все sample latency. Для сравнения меняется одна ось за раз. Прогретый baseline: W=10 отброшенных, M=1000 замеров, R=5 независимых процессов; p95 — nearest-rank, отчёт — медиана пяти p95 и диапазон. Cold: M=50, W=0, каждое обращение открывает соединение; OS cache не очищается, это **connection-cold**. Writer и 10k rollup refresh измеряются отдельно, refresh — одиночная длительность, не p95. Дополнительно проверяются 1 млн строк на организацию, concurrent writer, индексный путь без planner hints и fallback на rollup.

Portable correctness CI проверяет seed/fixture, инварианты, паритет и индексный gate без нестабильного latency-assert. Численные рабочие пороги SP-17 (warm 200 мс, connection-cold 500 мс, writer 250 мс, refresh 10k ≤1 с) — **инженерные гипотезы**, не утверждённые продуктовые SLA. В SP-17 на dev-хосте baseline SQLite 100k/org дал median p95 18,780 мс; 1M/org live 299,270 мс, rollup 19,164 мс. Перенос на production-схему, мобильное железо, PDP/RLS и multi-writer требует отдельного замера; условия результата указываются в отчёте.

## 5. Volume-model

Источник расчётной модели — [`P2-volume-model.md`](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/findings/P2-volume-model.md); это оценка на одну организацию за 365 дней, **не телеметрия клиентов**. Таблица консолидирует ровно значения источника; сегмент означает интенсивность, не тариф или юридический размер компании.

| Продукт | Сегмент | Журнал, строк/год | Чеки, строк/год | Метрики, строк/год |
|:--|:--|--:|--:|--:|
| AiFina | микро | 1 920 | 0 | 4 380 |
| AiFina | малый | 19 200 | 0 | 13 140 |
| AiFina | средний | 192 000 | 0 | 43 800 |
| AiResto | микро | 32 400 | 10 800 | 8 760 |
| AiResto | малый | 162 000 | 54 000 | 21 900 |
| AiResto | средний | 648 000 | 216 000 | 65 700 |

В `P2-volume-model.md` приведены формулы первичных событий, множитель чувствительности для числа чеков и строк на событие и перевод baseline 100k в месяцы/годы каждого сегмента. Отчёт о нагрузке указывает сегмент и отклонение от этой модели; перед продуктовым NFR модель сверяется с телеметрией пилотов. `org_id` остаётся частью ключа/выборки, деньги — в integer minor units.

## 6. Паритет-ловушки SQLite↔PostgreSQL

Источник списка — [`RAG-P2-pg-parity.md` §2.1](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/findings/RAG-P2-pg-parity.md). Каждая из 13 строк имеет назначенный тестовый уровень и пакет-владельца. `DB` означает одну фикстуру на реальных двух движках; `P` — генеративные варианты поверх неё, `C` — публичное поведение на границе пакета. Открытых ловушек **без назначенного тестового уровня нет**; назначение ещё не доказывает, что тест уже реализован.

| # | Ловушка | Уровень теста / проверяемый случай | Владелец-пакет |
|--:|:--|:--|:--|
| 1 | DateTime | DB+C: epoch UTC round-trip, запрет `strftime` | `axioma_data` |
| 2 | NULL-сортировка | DB: nullable ORDER BY с явным порядком | `axioma_data` |
| 3 | Text collation | DB: порядок ASCII и явная политика для кириллицы | `axioma_data` |
| 4 | ULID ok | DB+P: одинаковый tie-breaker при перестановках | `axioma_data` |
| 5 | LIKE | DB: ASCII и кириллица через нормализованную колонку | `axioma_data` |
| 6 | Целочисленное деление | U+P+DB: округление в Dart, запрет SQL-деления и ноль | `axioma_finance` |
| 7 | Boolean | DB: typed mapping и предикат `equals(true)` | `axioma_data` |
| 8 | Numeric affinity | DB: строгие типы, BIGINT minor units, отказ неверного типа | `axioma_data` |
| 9 | Автоинкремент | DB+C: бизнес-PK ULID, отсутствие зависимости от rowid | `axioma_data` |
| 10 | FK enforcement | DB: чужой org/FK отвергается на обоих движках | `axioma_data` |
| 11 | Агрегаты | DB+G: SUM/AVG minor units и одинаковый типизированный итог | `axioma_data` |
| 12 | Миграции | DB+C: create и ALTER-путь каждого движка | `axioma_data` |
| 13 | PG-функции | DB+C: каждая диалектная функция даёт равный результат | `axioma_data` |

Для #5 текущий SQLite без ICU не складывает регистр кириллицы так же, как PostgreSQL: тест должен использовать нормализованное значение, а не объявлять `lower()` универсальным. Для #11 SP-3 уже показал различие сырых SUM/AVG; проверяется нормализованный Dart-результат. Уровни таблицы становятся обязательными при реализации соответствующего SQL/пакета.

## 7. IT7 lifecycle

Contract version: `it7-test-strategy/1`. Sole owner H10: SDK validation maintainer.
Producer: affected package/product implementer; consumer: CI/release reviewer.
Declared scenario → pinned fixture/build/environment → executed → PASS/FAIL →
accepted only with current evidence; missing/stale evidence is unaccepted,
not PASS. Failure → repair owning behavior and rerun affected checks; historical
foreign baseline is identified separately. Fake/emulator success does not accept
physical HIL, real restore or 16h soak; raw logs/build/device identities and
actual elapsed intervals accompany the product receipt. Unknown benchmark
calibration does not create a production SLO.
Acceptance: reviewer rejects unit-only tenant/schema proof, emulator-only hardware
proof, and two-minute replacement of long-shift soak. v2 §12 contract/replay/chaos/
soak/golden/migration/installer/HIL apply to their product boundaries; chaos includes
LAN split/clock skew/cloud loss, installer includes failed rollback. Current
it7-review is a documentation self-check, not execution of those runtime tests.
