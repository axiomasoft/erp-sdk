# MASTER PLAN — Разработка экосистемы Axioma (AxiomaErpSdk + AiFina + AiResto)

> **Живой документ.** Любая модель (включая дешёвую), подхватывающая работу, начинает ЧТЕНИЕ ОТСЮДА.
> Создан: 2026-07-07 на основе глубокого анализа всех ТЗ репозитория `academici/brain`.
>
> **Дизайн-программа (канон ТЗ) завершена.** Реализация ведётся по
> `Master_Implementation_Plan (AxiomaErpSdk).md` — порядок фаз, топология репо, эпики задач.

---

## 1. Миссия экосистемы

Построить **AI-native Dart/Flutter ERP-экосистему** для МСБ — финансовый учёт (**AiFina**) + ресторанная автоматизация (**AiResto**) — на едином приватном SDK-ядре **AxiomaErpSdk**. Принцип: ядро опережает продукты; продукты — это конфигурации SDK, а не самостоятельные кодовые базы. Один Dart-код работает в любом контуре: облако (Serverpod/PostgreSQL) и коробка (Shelf/SQLite), без дублирования доменной логики.

---

## 2. Resume-протокол (если подхватываешь работу)

1. Прочитай этот файл целиком (особенно §3 «Зафиксированные решения» и §5 «Статус-борд»).
2. Найди в статус-борде первый этап со статусом `⏳ in progress` или `☐ todo`.
3. Входы каждой задачи указаны в её строке — читай ТОЛЬКО их (экономия токенов).
4. Закончил задачу → обнови статус-борд здесь же (☑ + дата).
5. Финансовые инварианты (ADR-005, ADR-008) — не обсуждаются; изменение требует явного ADR.
6. Платформа SDK-first: любая новая функциональность сначала оценивается как часть SDK, потом как часть продукта.

---

## 3. Зафиксированные решения (НЕ пересматривать без явного ADR)

| # | Решение | ADR |
|---|---|---|
| D1 | **Dart Everywhere** — один язык для backend/desktop/mobile/web. Нет PHP, нет Node. | ADR-001 |
| D2 | **Multi-Repo** — приватное ядро `axioma_erp_sdk`, продукты `aifina_app` / `airesto_app`. Пакеты `axioma_*`. | ADR-002 |
| D3 | **Dual Backend** — Serverpod 3 (облако, AiFina) + Shelf (локальный offline, AiResto). SDK абстрагирует data-layer; доменная логика работает в обоих контурах. | ADR-003 |
| D4 | **AI via MCP Only** — AI не имеет прямого доступа к БД, только через типизированные MCP-tools с tier-политикой. Anthropic = dev-only; продакшн — российские LLM (GigaChat / YandexGPT). | ADR-004, ADR-012 |
| D5 | **Finance Immutability** — двойная запись, iммутабельный `JournalEntry`, только сторно (нет физического удаления), audit trail бессрочно. | ADR-005 |
| D6 | **Plugin Isolation** — модули работают только через `AxiomaContext`; raw SQL запрещён. | ADR-006 |
| D7 | **Offline-First Sync** — SyncQueue с идемпотентными ключами, политика LWW + уведомление + история конфликтов. | ADR-007 |
| D8 | **Money Type** — только `Money` (int minor units); никаких `double` для денег. Кастомный lint SP-9 запрещает `double`. | ADR-008 |
| D9 | **Versioning Policy** — матрица совместимости SDK ↔ продукты; точка может отставать на одну мажорную версию. | ADR-009 |
| D10 | **AI Write Tiers** — Tier 0 read-only / Tier 1 draft-write (Tier 1 opt-in в AiFina) / Tier 2 operational-write с подтверждением на устройстве (AiResto). Денежные операции AI недоступны. | ADR-010 |
| D11 | **Hardware via FFI** — драйверы ККТ (АТОЛ / Штрих-М / ПИРИТ) и принтеров через `dart:ffi`. | ADR-011 |
| D12 | **Stack Lock (2026-06)** — Dart 3.12+ / Flutter 3.44 / Riverpod 3.2.1 / Drift 2.34 / melos 7.8.0 / mcp_dart 2.2.0 / go_router 17.3 / freezed 3.2.5. `melos.yaml` удалён — конфиг в корневом `pubspec.yaml`. | — |
| D13 | **AiFina: два режима деплоя** — Cloud SaaS (РФ-хостинг Docker, 152-ФЗ) и On-Premise (локальный Serverpod + Flutter Desktop). Один код, разная конфигурация `deploy_mode`. | Architecture_AiFina §1 |
| D14 | **Хранение данных в РФ** (152-ФЗ) — дефолт Yandex Cloud; Selectel / VK Cloud как альтернативы. Финансовые документы ≥ 5 лет; аудит-лог бессрочно. | ADR-003 |
| D15 | **Маркетплейс плагинов AiFina** — v1 «battery-included» (плагины в сборке клиента, активация через `plugin_manifest.json`); v2+ remote widgets. On-Premise — offline ZIP-установка. | Architecture_AiFina §6 |

---

## 4. Архитектура экосистемы — карта компонентов

### 4.1 Два контура исполнения

```
┌──────────────────────────────────────────────────────┐
│              ОБЛАКО (AiFina — Serverpod)              │
│  Flutter Web ──┐                                     │
│  Mobile iOS/Android ──┤── Serverpod ── PostgreSQL    │
│  Flutter Desktop ──┘   (multi-tenant RLS, org_id)    │
│  AI-клиенты (Claude/Cursor) ── MCP-сервер            │
│  Входящие: AiResto SyncQueue ─────────────────┐      │
└──────────────────────────────────────────────┼──────┘
                                               │
                  идемпотентные пакеты          │
                  SyncQueue (гарантия доставки)│
                                               ▼
┌──────────────────────────────────────────────────────┐
│           ЗАВЕДЕНИЕ (AiResto — Shelf)                │
│  POS Flutter Linux ──┐                               │
│  Официант Android ───┤── Shelf Server ── SQLite/PG   │
│  KDS (web) ──────────┘   (100% offline-first)        │
│  Shelf Server ── axioma_fiscal FFI ── ККТ АТОЛ       │
│  Shelf Server ── axioma_receipt ── Кухонный принтер  │
└──────────────────────────────────────────────────────┘
```

### 4.2 SDK-ядро — 13 модулей (AxiomaErpSdk)

| Слой | Модуль | Ответственность |
|:---|:---|:---|
| Core | `axioma_core` | AxiomaContext, DI (Riverpod), lifecycle, права/org/окружение |
| Core | `axioma_utils` | Money (int minor), валидаторы ИНН/БИК/ОГРН, периоды, пагинация |
| Core | `axioma_events` | EventBus — реактивная шина, изоляция ошибок подписчика |
| Core | `axioma_plugins` | PluginRegistry, `module.json`, изоляция через API контекста |
| Core | `axioma_router` | Роутинг (go_router 17.3), extension points меню/экранов/dashboard |
| Data | `axioma_data` | ORM (Drift 2.34), schema API, миграции, namespace-изолятор, запрет raw SQL |
| Data | `axioma_sync` | SyncQueue (outbox pattern), offline-first, идемпотентность, ConflictResolver |
| Finance | `axioma_finance` | Двойная запись, иммутабельный JournalEntry, Reversal.of(), VatCalculator, AuditTrail |
| Hardware | `axioma_receipt` | ESC/POS печать: чеки, кухонные талоны, денежный ящик, кириллица |
| Hardware | `axioma_fiscal` | ККТ (АТОЛ/Штрих-М/ПИРИТ), ФФД 1.2, ОФД, ShiftManager |
| UI | `axioma_ui` | Дизайн-токены, CoreResponsiveGrid, бизнес-виджеты, ExtensionSlot |
| AI | `axioma_mcp` | MCP-сервер (mcp_dart 2.2.0), ToolTier политика, McpAuditLogger |
| AI | `axioma_assistant` | InputChannel text/voice, SpeechProvider (SpeechKit gRPC), LLMProvider (GigaChat/YandexGPT), IntentRouter |

### 4.3 Граф зависимостей модулей (критический путь Этапа 1)

```
axioma_utils ──→ axioma_events ──→ axioma_core ──→ axioma_plugins
                                       │
                          ┌────────────┼─────────────┐
                          ▼            ▼              ▼
                    axioma_data  axioma_router   axioma_mcp
                          │                          │
                          ▼                          ▼
                   axioma_finance             axioma_assistant
                          │
                    axioma_sync
```

**Критический путь Этапа 1:** `utils → events → core → data → finance` (финансовое ядро + инвариант-тесты).

---

## 5. Режимы развёртывания — облако vs коробка

### AiFina: Два режима (один код — разный `deploy_mode`)

| Аспект | Cloud SaaS (Режим A) | On-Premise (Режим B) |
|:---|:---|:---|
| Где запускается | РФ-хостинг Docker (152-ФЗ) | Локальный сервер/ПК клиента |
| БД | PostgreSQL (облачный Docker) | PostgreSQL (локальный Docker или системный PG) |
| Файлы (OCR, первичка) | S3-совместимое хранилище ≥ 5 лет | Локальная FS или MinIO |
| Auth | JWT + 2FA через Serverpod | JWT local-режим, без внешнего IdP |
| Маркетплейс плагинов | Скачивание из aifina.ru/marketplace | Offline ZIP в `plugins/` + POST /admin/plugins/reload |
| Лицензия | SaaS-подписка | License key (RSA offline-подпись); истечение → read-only |
| Multi-tenancy | Обязательно: RLS per org_id | Опционально: один org или несколько |
| Обновления сервера | CI/CD автоматические | `docker compose pull && docker compose up -d` или GUI-installer |

### AiResto: Локальный контур (коробочное решение)

| Аспект | Значение |
|:---|:---|
| ОС | Linux (Debian/Ubuntu) x86-64/ARM64 — приоритет; Windows 10+ — best-effort |
| БД (сервер заведения) | SQLite (MVP) / локальный PostgreSQL (сеть) |
| Backend | Dart Shelf server на устройстве-сервере в заведении |
| Клиенты | Flutter Linux (POS), Flutter Android (официант), веб-браузер (KDS, QR-меню) |
| Offline | 100% функциональности без интернета (F-OFFLINE-1) |
| Связь с облаком | SyncQueue → AiFina Serverpod, идемпотентные пакеты, at-least-once |
| Обновления | Staged OTA: скачивание в фоне, применение в не-операционное время, rollback |

### Взаимодействие Dart-клиента с базой данных

```
┌─────────────────────────────────────────────────────────────────┐
│           AiResto (коробка в заведении)                         │
│                                                                 │
│   Flutter UI ──→ axioma_data (Drift ORM)                        │
│                       │                                         │
│                   SQLite (Drift + sqlite3 v3)                   │
│                   (на Shelf-сервере, локально)                  │
│                       │                                         │
│                   axioma_sync (SyncQueue/outbox)                │
│                       │                                         │
│                       ▼ (при наличии сети)                      │
│              REST API → AiFina Serverpod (PostgreSQL)           │
└─────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────┐
│           AiFina (облако / on-premise)                          │
│                                                                 │
│   Flutter Web/Mobile/Desktop ──→ Serverpod endpoints           │
│                                      │                          │
│                               axioma_data (Drift ORM)           │
│                                      │                          │
│                               PostgreSQL                        │
│                               (RLS: org_id per row)             │
└─────────────────────────────────────────────────────────────────┘
```

**Ключевой принцип ADR-003 (Dual Backend):** `axioma_data` предоставляет единый schema API поверх Drift; модуль не знает, работает ли он с SQLite или PostgreSQL. Переключение — через конфигурацию `AxiomaContext`.

---

## 6. Детали ТЗ по проектам

### 6.1 AxiomaErpSdk — ядро платформы

**Стадия:** Канон ТЗ полный, Implementation Plan готов.
**Репозиторий:** `axioma_erp_sdk` (приватный, личный GitHub-аккаунт → Org при росте команды).
**Следующий шаг:** Фаза 0 (Setup Runbook).

**Ключевые ограничения (инварианты — нарушение блокирует мёрж):**
1. Финансовые записи append-only; правка — только сторно (ADR-005)
2. Деньги — только `Money`, minor units; `double` — lint-ошибка (ADR-008)
3. Модули — только через `AxiomaContext`; raw SQL — lint-ошибка (ADR-006)
4. AI — только через MCP с tier-политикой (ADR-004, ADR-010)
5. Ядро приватное; кастомные модули не видят закрытых алгоритмов (ADR-002)
6. Версии пинятся; мажорный релиз SDK — синхронный со всеми продуктами (ADR-009)

**Stack Lockfile (2026-06, верифицирован Perplexity):**

| Пакет | Версия | Примечание |
|:---|:---|:---|
| Dart / Flutter | 3.12+ / 3.44 | baseline (3.x) |
| melos | 7.8.0 | конфиг в корневом `pubspec.yaml` (НЕ `melos.yaml`!) |
| drift | 2.34 | ORM + миграции |
| sqlite3 | v3 | напрямую; `sqlite3_flutter_libs` EOL — не использовать |
| riverpod | 3.2.1 | retry + exp-backoff, offline-persistence |
| go_router | 17.3 | min Flutter 3.38 |
| freezed | 3.2.5 | sealed unions; `map/when` убраны → pattern matching |
| mcp_dart | 2.2.0 | prod, tool-calling, OAuth2/PKCE |
| very_good_analysis | 10.2 | Dart ≥ 3.11 |
| uuid | 4.5.3 | v7 для IdempotencyKey/PK |
| decimal | 3.2.4 | налог/курс расчёты (хранение — int minor) |
| serverpod | 3 «Industrial» | Этап 3, за адаптером |
| esc_pos_utils_plus | latest | (НЕ `esc_pos_utils` — стагнирует) |
| flutter_libserialport | latest | Linux serial (НЕ `usb_serial`) |
| isar | ❌ | выкинуть — автор забросил |

---

### 6.2 AiFina — управленческий учёт МСБ

**Стадия:** Канон ТЗ полный (BRD v2), репозиторий `aifina_app` не создан.
**Mission:** «финансовый мозг» собственника МСБ — Cash Flow, P&L, баланс без финдиректора.
**North Star Metric:** еженедельно активные организации (≥1 операция за 7 дней).

**Приоритетные функциональные требования:**

| Группа | Ключевые Must-требования |
|:---|:---|
| **F-OPS** | Ручной ввод операции (Money, дата, категория, контрагент); импорт CSV/1C выписок Сбер/Т-Банк/Альфа; аудит-лог append-only; стorno-only без физического удаления; мультиорганизационность (RLS) |
| **F-RPT** | Cash Flow, P&L, Баланс на дату; фильтры период/org/статья; дашборд сети AiResto |
| **F-FCST** | Прогноз остатка 30 дней; push-уведомление о кассовом разрыве (порог 7 дней, настраивается) |
| **F-AI** | NL-запросы → таблица/диаграмма (Tier 0); draft-write категоризации (Tier 1, opt-in); MCP-сервер для Claude/Cursor |
| **F-OCR** | Фото/PDF накладной → карточка операции; S3/local ≥ 5 лет; постинг — только после подтверждения человеком |
| **F-INT-AIRESTO** | Приём `payment.closed`/`shift.closed` из SyncQueue AiResto; идемпотентность; совместимость N-1 schemaVersion |
| **F-EXP** | Excel/CSV; 1С-совместимый XML; полный экспорт данных организации (offboarding) |

**Платформа:** Flutter Web (основной) + Mobile кабинет собственника (iOS+Android) + Desktop (On-Premise).
**Offline:** не требуется (облачный Serverpod).
**Хранение:** РФ-серверы (152-ФЗ); финдокументы ≥ 5 лет; аудит-лог бессрочно read-only.

**Роли и AI-tier:**

| Роль | AI-доступ по умолчанию |
|:---|:---|
| Владелец / Финдир / Бухгалтер / Менеджер / Аудитор | — |
| AI-ассистент | Tier 0 (read-only), дефолт **всегда**; Tier 1 draft-write — opt-in на уровне организации |

---

### 6.3 AiResto — offline-first POS для ресторана

**Стадия:** Канон ТЗ полный (BRD v2), репозиторий `airesto_app` не создан.
**Mission:** автоматизация ресторана на Linux без Windows-лицензий; работает без интернета.

> ⚠️ **F-FISCAL — предусловие любого релиза.** Без фискализации (54-ФЗ) — незаконная деятельность клиента.

**Приоритетные функциональные требования:**

| Группа | Ключевые Must-требования |
|:---|:---|
| **F-FISCAL** | ФР через `axioma_fiscal` (АТОЛ ДТО v10+); ФФД 1.2; offline-чеки в ФН (тревога с 25-го дня); Z-отчёт; признаки расчёта; СНО (УСН/ОСНО/ПСН); **чек до оплаты ФЗ-274 с 01.03.2025**; Честный знак DataMatrix |
| **F-ORDER** | Заказ к столу / навынос / линейная касса; блюда + модификаторы; автоотправка на KDS/принтер; real-time статусы 4 состояния; стоп-лист < 1 с |
| **F-PAY** | Наличные + сдача + денежный ящик; карта через эквайринговый терминал (PCI DSS — карты только на терминале); возврат полный/частичный |
| **F-PRINT** | ESC/POS принтер (57/80 мм); кириллица UTF-8/CP866; маршрутизация по цехам (Should) |
| **F-OFFLINE** | 100% операций без интернета; локальная БД на устройстве-сервере; фоновая синхронизация |
| **F-INT-AIFINA** | Каждая закрытая оплата → SyncQueue → AiFina; гарантия доставки; без дублей (идемпотентный ключ) |

**Роли:** кассир (POS Linux), официант (Android), повар/KDS (браузер), администратор (ПК/планшет), гость (QR-браузер).

**Граничные случаи, требующие особого FSM:**
- **Повторная фискализация после сбоя** — запрещён слепой retry (риск двойного чека): обязательная проверка статуса ФР перед повтором.
- **ОФД недоступен 25+ дней** — тревога; на 30-й день ФН блокирует операции.
- **Чек до оплаты (ФЗ-274)** — состояние «чек пробит, не оплачен»; сценарий «гость ушёл» = чек коррекции.

---

## 7. Карта работ — статус-борд

### Фаза 0 — Setup Runbook (AxiomaErpSdk)

| # | Задача | Поправка / Риск | Статус |
|:---|:---|:---|:---|
| 0.1 | Создать приватный репо `axioma_erp_sdk` (личный аккаунт) | 1 dev на старте | ☐ |
| 0.2 | pub workspaces (`resolution: workspace`) + melos 7.8 конфиг в корневом `pubspec.yaml` | ⚠️ НЕ `melos.yaml` — удалён в v7 | ☐ |
| 0.3 | Scaffold `packages/axioma_*` — **13 пакетов** (включая `axioma_assistant`) | — | ☐ |
| 0.4 | `CLAUDE.md` + `AGENTS.md`: границы, карта запретных зон, финансовые инварианты (ADR-005) | Обязателен до первого AI-кода | ☐ |
| 0.5 | CI: `lint → test (SQLite+PostgreSQL) → golden → compat` | — | ☐ |
| 0.6 | `very_good_analysis 10.2` + custom-lint (запрет `double` денег SP-9, запрет raw SQL) | Dart ≥ 3.11 | ☐ |
| 0.7 | pre-commit (format, analyze); SemVer + матрица совместимости (ADR-009) | — | ☐ |
| 0.8 | PR-template (безопасность/финмодель); branch-правила (запрет push в main) | — | ☐ |

**DoD Фазы 0:** `dart pub get` (workspace) + `melos run test` зелёный на пустых пакетах; CI зелёный.

---

### Этап 1 — SDK Core (AxiomaErpSdk)

Критический путь: **utils → events → core → data → finance**.

| Эпик | Размер | Ключевые задачи | Спайки риска | Статус |
|:---|:---:|:---|:---|:---|
| **U `axioma_utils`** | S | U1 `Money` (int minor, half-even); U2 `Currency`; U3 `DatePeriod`+`quarter()`; U4 Pagination (page+cursor); U5 Validators ИНН/БИК/ОГРН | — | ☐ |
| **EV `axioma_events`** | S | EV1 `CoreEvent`+`EventBus` broadcast; EV2 системные события; EV3 изоляция ошибок подписчика; EV4 авто-отписка при unload | SP-6 sync/async доставка | ☐ |
| **C `axioma_core`** | M | C1 `AxiomaLocator` (DI Riverpod 3, scope per org/module); C2 `AxiomaContext` фасад; C3 `SdkLifecycle` FSM; C4 `BaseSdkClient`+`Authenticator`; C5 `AxiomaConfig.fromEnvironment()` | SP-7 Riverpod 3 scope-изоляция | ☐ |
| **PL `axioma_plugins`** | M | PL1 `module.json` спека; PL2 `AxiomaPlugin`; PL3 `PluginRegistry`; PL4 `FakeAxiomaContext`; **PL5 scaffold-шаблон** (разблокирует AI-генерацию остальных модулей) | — | ☐ |
| **D `axioma_data`** | L | D1 `EntitySchema`+`Field`+`Relation`; D2 `Repository<T>`; D3 `QueryBuilder` DSL; D4 `SchemaMigration`; D5 `NamespaceIsolator`; D6 insert-only constraint | SP-2 namespace-изолятор на Drift; SP-3 QueryBuilder→Drift; SP-9 custom-lint | ☐ |
| **F `axioma_finance`** ⚠️ | L | F1 `Ledger.post()`; F2 `JournalEntry` (const); F3 `Reversal.of()`; F4 `AccountBalance`; F5 `VatCalculator`; F6 `ExchangeRates`/`Converter`; F7 `AuditTrail` | SP-4 НДС-округление; SP-5 Reversal linkage | ☐ |
| **R `axioma_router`** | M | R1 `AxiomaRouter` (go_router); R2 `MenuItem`+`MenuAnchor`; R3 `ContextAction`; R4 `HookResult`; R5 `UiRegistry` | — | ☐ |
| **UI `axioma_ui` v1** | M | UI1 токены (ThemeExtension); UI2 `CoreResponsiveGrid`; UI3 `ExtensionSlot`; UI4 виджеты (вкл. `CurrencyInput`→Money); UI5 темы продуктов | golden-инфраструктура | ☐ |
| **MCP `axioma_mcp`** | M | MCP1 `AxiomaMcpServer` (mcp_dart); MCP2 `AxiomaTool`+`ToolTier`; MCP3 argsSchema; MCP4 `ToolGuard`; MCP5 `McpAuditLogger`; MCP6 базовые Tier 0 tools | SP-1 mcp_dart PoC | ☐ |
| **AS `axioma_assistant`** (контракты) | S | AS1 `InputChannel`; AS2 `SpeechProvider`; AS3 `LLMProvider`+нормализация; AS4 `IntentRouter`; AS5 `AssistantOrchestrator` | SP-8 LLMProvider адаптер | ☐ |

**9 спайков риска (решать первыми):**
- SP-1 mcp_dart PoC
- SP-2 Drift namespace-изолятор
- SP-3 QueryBuilder→Drift
- SP-4 НДС-округление + property-test
- SP-5 Reversal linkage
- SP-6 EventBus доставка/отписка
- SP-7 Riverpod 3 scope-изоляция
- SP-8 LLMProvider адаптер (GigaChat + YandexGPT)
- SP-9 custom-lint запрет `double`/raw-SQL

**Сквозной DoD Этапа 1:** сигнатуры spec реализованы, null-safe, Dartdoc · unit ≥ 85% (ядро) / contract+smoke (модуль) / golden (ui) · профильные инвариант-тесты · CI: `lint strict + custom-lint → test (SQLite+PostgreSQL) → golden → compat`.

---

### Этап 2 — AiResto MVP + дозревание ядра

| Веха | Состав | Критический путь | Статус |
|:---|:---|:---|:---|
| **M2.1 `axioma_sync`** | SyncQueue (outbox), идемпотентность, ConflictResolver (Riverpod 3 retry) | Разблокирует offline AiResto | ☐ |
| **M2.2 `axioma_receipt`** | `esc_pos_utils_plus`, ESC/POS кириллица, Linux-принтер через `flutter_libserialport` | — | ☐ |
| **M2.3 `axioma_fiscal`** ⚠️ КРИТПУТЬ | АТОЛ libfptr10 FFI-spike (драйвер бесплатен); ФФД 1.2; ОФД; `ShiftManager`; **CI-эмулятор протокола = отдельная задача** | **Блокирует релиз AiResto** | ☐ |
| **M2.4 `axioma_assistant` реализации** | YandexSpeechKit ASR (gRPC, 0.21 ₽/сек), GigaChat `function_call` / YandexGPT `toolCallList`, pipeline | — | ☐ |
| **M2.5 AiResto app** | POS, KDS, столы, меню, оплата (СБП через эквайер), фискализация, склад (simple) | Требует M2.1–M2.4 | ☐ |
| **Payment_Queue_Contract** | Контракт очереди оплат AiResto→AiFina (блокер Этапа 3) + выбор банка-эквайера | **Блокирует Этап 3** | ☐ |

---

### Этап 3 — AiFina MVP + Cloud

| Веха | Состав | Статус |
|:---|:---|:---|
| M3.1 Multi-tenant data | `TenantIsolator`, RLS per `org_id`, PG RLS | ☐ |
| M3.2 Serverpod 3 за адаптером | Финальное решение до старта (ADR-003) | ☐ |
| M3.3 Банк-импорт адаптеры | CSV/1C Сбер / Т-Банк / Альфа | ☐ |
| M3.4 AiFina app | Dashboard P&L/CashFlow, бюджеты, консолидация AiResto, AI-сводки T0/T1, OCR | ☐ |
| M3.5 Хостинг 152-ФЗ | Yandex Cloud Docker (дефолт); at-rest AES-256, TLS | ☐ |
| M3.6 AiFina On-Premise | Flutter Desktop + docker compose installer + offline license key RSA | ☐ |

---

### Этап 4 — Platform Expansion

| Веха | Статус |
|:---|:---|
| Маркетплейс плагинов AiFina (battery-included v1) | ☐ |
| Plugin isolation (isolate-sandbox) + ADR-011 Plugin Isolation | ☐ |
| TTS голос-ответ (`axioma_assistant`) | ☐ |
| AI-оркестратор (multi-agent) | ☐ |
| White-label / UI factory | ☐ |
| RegHub — маркетплейс Dart/Flutter-плагинов для экосистемы | ☐ |

---

## 8. Открытые вопросы (нестрочные, не блокируют Этапы 1–2)

| Вопрос | Дефолт / Направление | Целевой этап |
|:---|:---|:---|
| Хостинг 152-ФЗ: Selectel / Yandex Cloud / VK Cloud | Yandex Cloud | Этап 3 |
| Serverpod vs Shelf-облако для AiFina | Serverpod 3 за адаптером (ADR-003) | До старта Этапа 3 |
| Лицензирование ядра: closed / source-available / partner | Закрытое (дефолт) | Открытый вопрос |
| Second maintainer (bus factor R-7) | — | Этап 2+ |
| Банк-эквайер для СБП (AiResto) | Через банк-эквайер (QR+callback) | Этап 2 |
| OTA-обновления offline-POS: механизм, канал, rollback | Staged OTA (ADR-009) | Этап 2 |
| Домен AiFina | finup.ru / aicount.ru / fimo.ru / фимо.рф | До создания репо `aifina_app` |
| Remote widgets для плагинов AiFina v2+ | v1 battery-included; v2 remote widgets / iframe | Этап 4 |

---

## 9. Регуляторика и интеграции — ключевые вердикты

| Тема | Вердикт | Следствие |
|:---|:---|:---|
| 54-ФЗ / ФЗ-274 | Чек ДО оплаты в общепите с 01.03.2025 (все формы); ФСМ AiResto: чек существует до оплаты | FSM F-FISCAL-9 |
| ФФД | Только 1.05 / 1.1 / 1.2 для ККТ; 1.3/1.4 — нет (для ККТ нет, 1.4 = протокол ОФД) | Канон ФФД 1.2 верен |
| АТОЛ libfptr10 | Драйвер **бесплатен** (deb/rpm x64/arm); платны прошивки/лицензии ККТ; FFI свободно | R-1 риск снижен |
| CI-эмулятор АТОЛ | Headless из коробки **нет** → свой мини-эмулятор протокола ФФД | Отдельная задача M2.3 |
| GigaChat | `function_call`, 0.065–0.65 ₽/1k токенов, REST, РФ без VPN | `LLMProvider`-адаптер |
| YandexGPT | `toolCallList`, ~208–1248 ₽/1M токенов, REST, РФ без VPN | `LLMProvider`-адаптер |
| YandexSpeechKit STT v3 | gRPC streaming (0.21 ₽/сек) / async (0.013 ₽/сек); нет офиц. Dart SDK → `SpeechProvider` = gRPC из proto | M2.4 |
| СБП | Через банк-эквайер (QR+callback); абстракция `AcquirerProvider` | Выбор банка — Этап 2 |
| 152-ФЗ | ПД в РФ; хранение на РФ-серверах; дефолт Yandex Cloud | Этап 3 |
| Честный знак | Разрешительный режим: онлайн-проверка ГИС МТ + офлайн-кэш; скан DataMatrix; розлив/в составе — вне режима | F-FISCAL-8 |
| ЕГАИС | Вне MVP; целевой этап: v1.1+ (после обкатки без алкоголя) | Вне скоупа v1 |

---

## 10. Риски и митигации (топ-5)

| Риск | Вероятность | Влияние | Митигация |
|:---|:---:|:---:|:---|
| R-1 АТОЛ FFI spike провалится / требует Windows SDK | Средняя | Высокое | Ранний SP-spike; Python-пример АТОЛ как референс для FFI-сигнатур; CI-эмулятор ФФД-протокола |
| R-2 Serverpod 3 «Industrial» — молодой (Этап 3) | Средняя | Высокое | За адаптером (ADR-003); решение зафиксировать до старта Этапа 3 |
| R-3 Drift + PostgreSQL совместимость на всех платформах | Низкая | Среднее | SP-2/SP-3 спайки Этапа 1; CI на SQLite + PostgreSQL параллельно |
| R-7 Bus factor = 1 разработчик | Высокая | Высокое | `AGENTS.md` + `CLAUDE.md` с картой запретных зон; инвариант-тесты как «живая документация» |
| R-8 Российские LLM API — изменения условий | Средняя | Среднее | `LLMProvider`-абстракция: провайдер заменяется без правки домена |

---

## 11. Синергии продуктов

```
AxiomaErpSdk (ядро, приватное)
    │
    ├──→ AiResto (операционный контур)
    │         │
    │         └──→ payment.closed / shift.closed
    │                    ↓ SyncQueue (гарантия доставки)
    └──→ AiFina (управленческий контур) ←──────────────┘
              │
              ├── Консолидация выручки сети AiResto
              ├── OCR первичка → проводки
              └── Банк-импорт → управленческий учёт

Bundle AiFina + AiResto = единое коммерческое предложение
(Reference.md в AxiomaErpSdk)

RegHub = маркетплейс Dart/Flutter-плагинов для экосистемы
(канал дистрибуции: POS-модули, интеграции с оборудованием,
 финансовые адаптеры)
```

---

## 12. Структура репозиториев и папок

```
axioma_erp_sdk/          ← приватное ядро
  packages/
    axioma_core/
    axioma_utils/
    axioma_events/
    axioma_plugins/
    axioma_router/
    axioma_data/
    axioma_sync/
    axioma_finance/
    axioma_receipt/
    axioma_fiscal/
    axioma_ui/
    axioma_mcp/
    axioma_assistant/
  CLAUDE.md              ← границы для AI-агентов
  AGENTS.md              ← карта запретных зон + инварианты
  pubspec.yaml           ← workspace root (melos 7 конфиг здесь)

aifina_app/              ← продукт AiFina
  packages/              ← sub-пакеты (symlink → axioma_erp_sdk)
  aifina_server/         ← Serverpod (Cloud + On-Premise)
  aifina_client/         ← Flutter (web + mobile + desktop)
  aifina_plugins/        ← официальные плагины marketplace

airesto_app/             ← продукт AiResto
  packages/              ← sub-пакеты
  airesto_server/        ← Shelf (локальный контур)
  airesto_client/        ← Flutter (Linux POS + Android офиц.)
```

---

*Документ создан 2026-07-07 на основе глубокого анализа всех ТЗ репозитория `academici/brain`: AiResto BRD v2, AiFina BRD v2, Architecture_AiFina, Architecture_AiResto, Architecture_AxiomaErpSdk, Master_Implementation_Plan (AxiomaErpSdk), AxiomaErpSdk.md, AiFina.md, AiResto.md. Формат адаптирован по образцу `plans/flex/00_MASTER_PLAN.md`.*
