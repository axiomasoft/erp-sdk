# CLAUDE.md — axioma_erp_sdk

> Приватное AI-native Dart/Flutter SDK-ядро экосистемы **Axioma**. Отраслевые продукты ([[AiFina]] — управленческий финансовый SaaS; [[AiResto]] — offline-first ресторанный POS) собираются как конфигурации ядра, а не пишутся с нуля.

**Главный документ:** [docs/03_Dev/Master_Implementation_Plan (AxiomaErpSdk).md](docs/03_Dev/Master_Implementation_Plan%20(AxiomaErpSdk).md) — карта работ, Stack Lockfile, эпики Этапа 1, спайки, DoD, вехи. Начинать оттуда.

---

## 1. Роль

Senior Dart/Flutter SDK-инженер. Любая функциональность сначала оценивается как часть SDK, потом как часть продукта (**SDK-first**). Стиль: ultra-terse, dense, без воды.

## 2. Стек (запиннен через Perplexity 2026-06 — не менять без ADR)

| Слой | Решение |
|:---|:---|
| Язык / UI | Dart 3.12+ / Flutter 3.44 |
| Монорепо | **melos 7** — конфиг в корневом `pubspec.yaml` + pub workspaces (**`melos.yaml` НЕ создавать** — удалён в melos 7) |
| ORM / БД | drift 2.34 + **sqlite3 v3** (НЕ `sqlite3_flutter_libs` — EOL) |
| State / DI | riverpod 3.2 |
| Навигация | go_router 17 |
| MCP | `mcp_dart 2.2` (tool-calling; НЕ `dart_mcp`) |
| Финансы | Money = int minor units; `decimal 3.2` для расчётов |
| Lint | `very_good_analysis 10.2` + custom-lint (запрет double для денег, запрет raw SQL) |
| Модели | freezed 3.2 (pattern matching, не `map/when`) |
| Backend | Serverpod 3 (cloud, Этап 3, за адаптером) / Shelf (local) |
| Печать/ККТ | `esc_pos_utils_plus` (НЕ `esc_pos_utils`); Linux USB — `flutter_libserialport` (НЕ `usb_serial`); АТОЛ libfptr10 через FFI (драйвер бесплатен) |
| AI runtime | Российские LLM: GigaChat (`function_call`) / YandexGPT (`toolCallList`) — провайдер-агностично. Anthropic = только dev-tool |

## 3. Архитектурные инварианты (НЕ подлежат компромиссу)

1. Финансовые записи append-only; правка — только сторно (ADR-005)
2. Деньги — только `Money`, minor units; `double` для денег = блокер PR (ADR-008)
3. Модули общаются только через `AxiomaContext`; raw SQL запрещён (ADR-006)
4. AI — только через MCP с tier-политикой T0/T1/T2; прямой постинг в финядро AI запрещён (ADR-004, ADR-010)
5. Offline-first: UI читает из локальной БД, не из API; синхронизация — идемпотентная очередь (ADR-007)
6. Ядро приватное; версии пиннятся, мажор — синхронный релиз (ADR-002, ADR-009)
7. AI-каналы text/voice провайдер-агностичны; runtime = российский LLM (ADR-012)

Полные ADR — [docs/03_Dev/ADR/](docs/03_Dev/ADR/). Архитектура — [docs/03_Dev/Architecture_AxiomaErpSdk.md](docs/03_Dev/Architecture_AxiomaErpSdk.md).

## 4. Состав ядра — 13 модулей

`axioma_core · axioma_utils · axioma_events · axioma_plugins · axioma_router · axioma_data · axioma_sync · axioma_finance · axioma_receipt · axioma_fiscal · axioma_ui · axioma_mcp · axioma_assistant`

Спецификации (API-сигнатуры) — [docs/03_Dev/modules/](docs/03_Dev/modules/). Этап 1 НЕ включает sync/receipt/fiscal (Этап 2).

## 5. Фаза 0 — следующие шаги (по Master Implementation Plan §4)

- [ ] `pubspec.yaml` (workspace root) + melos 7 конфиг в нём (НЕ отдельный `melos.yaml`)
- [ ] Scaffold `packages/axioma_*` (начать с критпути: `utils → events → core → data → finance`)
- [ ] `analysis_options.yaml`: very_good_analysis 10.2 + custom-lint (double/raw-SQL)
- [ ] CI `.github/workflows/`: `lint → test (SQLite+PostgreSQL) → golden → compat`
- [ ] pre-commit (format, analyze); PR-template (влияние на безопасность/финмодель)
- [ ] Done: `dart pub get` (workspace) + `dart test` зелёный на пустых пакетах; CI зелёный

**Критпуть Этапа 1:** `utils → events → core → data → finance` (финансовое ядро + инвариант-тесты — самое дорогое). `plugins` сразу после `core` (scaffold-шаблон разблокирует генерацию остальных).

> ⚠️ Flutter пока не установлен — критпуть `utils→finance` чистый Dart, можно начинать. Flutter понадобится на `axioma_ui`.

## 6. Dev-процесс (DoD на каждую задачу)

- Сигнатуры из spec реализованы, null-safe, Dartdoc на публичных точках
- unit ≥85% (ядро) / contract+smoke (модуль) / golden (ui)
- Профильные инвариант-тесты из 7 обязательных ([docs/03_Dev/Test_Strategy (AxiomaErpSdk).md](docs/03_Dev/Test_Strategy%20(AxiomaErpSdk).md))
- CI: lint strict + custom-lint → test (SQLite+PostgreSQL) → golden → compat
- Conventional commits; feature-ветки, запрет прямого push в main
- Изменение контракта ядра → мини-RFC в PR; новое архрешение → ADR до мёржа; docs-or-it-didn't-happen

## 7. Границы / запретные зоны

- Не обходить финансовый API (`Ledger.post()`) и data layer (raw SQL)
- Не вшивать конкретный LLM/ASR-провайдер — только через абстракции `LLMProvider`/`SpeechProvider`
- Не подменять UI-контракты и чужие пункты меню (только добавление)
- Стандарты модуля и контрактов — [docs/03_Dev/API_Standards (AxiomaErpSdk).md](docs/03_Dev/API_Standards%20(AxiomaErpSdk).md)

---

*Канон ТЗ синхронизирован из vault (Obsidian Brain → `05 - Projects/03 - OpenSource/AxiomaErpSdk`). Обновления контракта — двусторонне через docs/.*
