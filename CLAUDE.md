# CLAUDE.md — axioma_erp_sdk

> Приватное AI-native Dart/Flutter SDK-ядро экосистемы **Axioma**. Отраслевые продукты (AiFina — управленческий финансовый SaaS; AiResto — offline-first ресторанный POS) собираются как конфигурации ядра, а не пишутся с нуля.

**Канон дизайна — `plans/erp/`** (14 доков `00_MASTER_PLAN_V3.md`..`13_...`). Дизайн заморожен (89 решений D1–D89 + ADR-001..096 + инварианты I1–I12/INV-*): конфликт входа с кодом → `plans/ERP-IMPL/open-questions.md` + эскалация исполнителю запрещена, **не править канон молча**. Кодовая волна исполняется по `plans/ERP-IMPL/plan.md` (executable master-план, phase-first).

`docs/03_Dev/modules/*.md` (vault, эпоха v1) — **НЕ источник для кода**: расходятся с v3-каноном (сервис-локатор вместо Riverpod, инвертированные рёбра графа, устаревший `Money`). Единственный источник — `plans/erp/`.

---

## 1. Роль

Senior Dart/Flutter SDK-инженер. Любая функциональность сначала оценивается как часть SDK, потом как часть продукта (**SDK-first**). Стиль: ultra-terse, dense, без воды.

## 2. Стек (пиннинг — `plans/ERP-IMPL/findings/RAG-P1-stack-melos.md` + дельты `RAG-P8-stack-recheck.md`; менять только через ADR)

| Слой | Решение |
|:---|:---|
| Язык / UI | Dart 3.12+ / Flutter 3.44 |
| Монорепо | **melos 7.8** — конфиг в корневом `pubspec.yaml` + pub workspaces (**`melos.yaml` НЕ создавать** — удалён в melos 7) |
| ORM / БД | drift 2.34 + **sqlite3 v3** (НЕ `sqlite3_flutter_libs` — EOL) |
| State / DI | riverpod 3.4 |
| Навигация | go_router 17 |
| MCP | `mcp_dart ^2.2.2` (tool-calling; НЕ `dart_mcp` — experimental, радар) |
| Финансы | Money = int minor units (`BIGINT`); ставки — `*_nano`; `decimal 3.2` для расчётов; `double` для денег/ставок = блокер PR |
| Lint | `very_good_analysis 10.3` + `tools/axioma_lints` (custom_lint или native `analysis_server_plugin` — вердикт P1.6, ⛔ ГЕЙТ-0) |
| Модели | freezed 3.2 (pattern matching, не `map/when`) |
| Backend | Serverpod 3 (cloud, Этап 3, за адаптером) / Shelf (local) |
| Печать/ККТ | `esc_pos_utils_plus` (НЕ `esc_pos_utils`); Linux USB — `flutter_libserialport` (НЕ `usb_serial`); АТОЛ libfptr10 через FFI |
| AI runtime | Российские LLM: GigaChat (`function_call`) / YandexGPT (`toolCallList`) — провайдер-агностично. Anthropic = только dev-tool |

## 3. Инварианты схемы и модели I1–I12 (нарушение = блокировка мержа, `01_Data_Model_and_Tax_Engine.md §9.1`)

| # | Инвариант | Где enforce |
|:--|:---|:---|
| I1 | Σдебет = Σкредит per `fin_journal_entry` — по `base_amount_minor` (functional currency org); суммы в transaction currency балансу не подлежат | `Ledger.post()` транзакция + PG CHECK/триггер |
| I2 | `fin_journal_entry`, `fin_journal_line`, `sys_audit_record`, `regc_apply_log`, `fin_period_close` + биллинг-леджеры (`usage_event`, `publisher_settlement`, `publisher_payout_batch`, `bill_invoice`) — append-only | repository (insert-only) + PG REVOKE + SQLite-триггеры |
| I3 | Темпоральные таблицы: non-overlap валид-интервалов активных версий per `(rule_key, jurisdiction_id)` / бизнес-ключ таблицы | `TemporalRepository.supersede()` + PG WITHOUT OVERLAPS/EXCLUDE |
| I4 | `recorded_at` монотонно в цепочке версий; `superseded_by_id` ацикличен | `supersede()` |
| I5 | Проводка ссылается на версии счёта и налогового расчёта (`account_version_id`, `tax_calculation_id → rule_version_id`), не на «текущие» записи | тип API постинга |
| I6 | Постинг в закрытый период запрещён (обход = право + reason) | `Ledger.post()` |
| I7 | Деньги — BIGINT minor units; ставки — `*_nano`; `double` отсутствует | custom-lint + типы Drift |
| I8 | `org_id NOT NULL` во всех tenant-таблицах; кросс-org ссылки невозможны | repository scope + RLS (PG) |
| I9 | Проводка на счёт вне `[opened_on, closed_on)` запрещена | `Ledger.post()` |
| I10 | `tax_rule.legal_source_id NOT NULL` — версия без правового якоря не проходит валидацию пакета | валидатор пакета + resolver |
| I11 | Контент-пакет не содержит исполняемого кода; неизвестные поля payload = reject | schema-валидация `axioma_regcontent` |
| I12 | Сторно нейтрально: entry + reversal ⇒ вклад в любой баланс = 0 | конструкция `Reversal.of()` |

## 4. Архитектурные инварианты верхнего уровня (НЕ подлежат компромиссу)

1. Финансовые записи append-only; правка — только сторно (ADR-005, I2/I12)
2. Деньги — только `Money`, minor units; `double` для денег = блокер PR (ADR-008, I7)
3. Модули общаются только через `AxiomaContext`; raw SQL запрещён вне `axioma_data` (ADR-006)
4. AI — только через MCP с tier-политикой T0/T1/T2; прямой постинг в финядро AI запрещён (ADR-004, ADR-010)
5. Offline-first: UI читает из локальной БД, не из API; синхронизация — идемпотентная очередь (ADR-007)
6. Ядро приватное; версии пиннятся (`versions.yaml`, D34), мажор — синхронный релиз (ADR-002, ADR-009)
7. AI-каналы text/voice провайдер-агностичны; runtime = российский LLM (ADR-012)
8. Права: единый PDP `axioma_authz`, deny-by-default, проверка прав вне PDP запрещена, RLS только генерируется из политик (INV-AZ-1..10, `06_Roles_and_Access.md §9`)
9. Налоговые параметры (ставки/пороги/шкалы) не существуют как enum/константа в Dart — только регуляторный контент (`axioma_regcontent`) (D25)

## 5. Запретные зоны и линты (`tools/axioma_lints`, `02_Codebase_Architecture.md §3.2`; наполняет P1.6)

| Линт | Правило |
|:---|:---|
| `axioma_no_src_import` | Импорт `package:axioma_x/src/…` из другого пакета запрещён — только баррелы |
| `axioma_dep_matrix` | pubspec-зависимость вне матрицы §6 ниже = ошибка |
| `axioma_no_double_money` | `double` в money/rate-контексте = ошибка |
| `axioma_no_raw_sql` | `customStatement/customSelect/customUpdate` вне `packages/axioma_data/lib/src/` = ошибка |
| `axioma_no_autoincrement` | `autoIncrement()` в Drift-таблицах = ошибка; PK — ULID TEXT |
| `axioma_no_temporal_update` | `update()/delete()` на `@Temporal`-таблицах = ошибка (только `TemporalRepository`) |
| `axioma_no_tax_literals` | enum/const со ставками/порогами в `axioma_tax`/`axioma_finance`/`axioma_fiscal` = ошибка |
| `axioma_contracts_isolated` | `contracts/` не импортирует `packages/` |
| `axioma_no_dynamic_public` | `dynamic` в публичных сигнатурах баррелов = ошибка |
| `axioma_no_flutter_in_domain` | `package:flutter` в `src/domain/` = ошибка |

Плюс запреты уровня ревью (не линтуются надёжно): `dart:mirrors` (AOT), сервис-локатор из виджетов, прямое чтение чужих `plg_*`-таблиц вне манифест-контракта.

## 6. Состав ядра — 21 пакет (16 core + 5 contracts, `02_Codebase_Architecture.md §3.1`)

Размещение общего AXF-evaluator: `axioma_utils/src/expr/` (ADR-097 / ERP-IMPL D41); 16 core + 5 contracts. Реализация — P5.5, публичные contracts не импортируют utils.

| Пакет | Зависит от | Слой |
|:---|:---|:---|
| `contracts/axioma_contracts` | — | public |
| `contracts/axioma_module_api` | contracts | public |
| `contracts/axioma_dev_runtime` | contracts, module_api | public |
| `contracts/axioma_cli` | contracts, module_api | public |
| `contracts/axioma_dev_sdk` | contracts, module_api, dev_runtime, cli (re-export, ADR-032) | public |
| `packages/axioma_utils` | contracts | core |
| `packages/axioma_events` | utils | core |
| `packages/axioma_core` | events, utils, module_api | core |
| `packages/axioma_plugins` | core, module_api | core |
| `packages/axioma_router` | core | core |
| `packages/axioma_data` | core | data |
| `packages/axioma_sync` | data | data |
| `packages/axioma_authz` | data | data |
| `packages/axioma_tax` | data | tax |
| `packages/axioma_regcontent` | tax, data | tax |
| `packages/axioma_finance` | tax, data | finance |
| `packages/axioma_fiscal` | tax, core | hardware |
| `packages/axioma_receipt` | core | hardware |
| `packages/axioma_ui` | router, core | UI/AI |
| `packages/axioma_mcp` | core | UI/AI |
| `packages/axioma_assistant` | mcp, core | UI/AI |

**Критпуть Этапа 1:** `utils → events → core → data → tax → finance` (финансовое ядро + инвариант-тесты — самое дорогое). `axioma_authz` — параллельная ветвь после `data`, вне критпути; потребители зовут грань `Authz` из `contracts`, не пакет напрямую (цикла нет). Горизонтальные связи между доменами — только через `axioma_events`/command bus, никогда прямым импортом.

> ⚠️ Локальный Flutter может быть старее канона (3.44/Dart 3.12) — критпуть `utils→tax→finance` чистый Dart, не блокируется. Flutter обязателен для `axioma_ui`/`playground_app`.

## 7. Порядок чтения канона

`plans/erp/00_MASTER_PLAN_V3.md §9` (итерационный протокол IT-0..IT-12) → входные документы конкретной итерации (строка §9) → нужный `§` целевого дока (`01_Data_Model_and_Tax_Engine.md` — БД/налоги, `02_Codebase_Architecture.md` — код/пакеты, `03..07` — платформа/UI/дизайн-система/права/i18n). Исполнимые items кодовой волны — `plans/ERP-IMPL/phases/P*.md`.

## 8. Dev-процесс (DoD на каждую задачу)

- Сигнатуры из spec реализованы, null-safe, Dartdoc на публичных точках
- unit ≥85% (ядро) / contract+smoke (модуль) / golden (ui)
- Профильные инвариант-тесты (property-suite `01_Data_Model_and_Tax_Engine.md §9.2`)
- CI: lint strict + custom-lint → test (SQLite+PostgreSQL) → golden → compat
- Conventional commits; feature-ветки, запрет прямого push в main
- Изменение контракта ядра → мини-RFC в PR; новое архрешение → ADR до мёржа; docs-or-it-didn't-happen

## 9. Границы / запретные зоны

- Не обходить финансовый API (`Ledger.post()`) и data layer (raw SQL вне `axioma_data`)
- Не вшивать конкретный LLM/ASR-провайдер — только через абстракции `LLMProvider`/`SpeechProvider`
- Не подменять UI-контракты и чужие пункты меню (только добавление)
- Не пересматривать замороженный дизайн (`plans/erp/`) молча — конфликт → `plans/ERP-IMPL/open-questions.md` + эскалация

---

*Канон дизайна — `plans/erp/` (двусторонний `brain sync` с vault). Кодовая волна и её протокол — `plans/ERP-IMPL/`.*
