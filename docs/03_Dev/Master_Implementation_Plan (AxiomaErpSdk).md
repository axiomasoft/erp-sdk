---
type: plan
project: AxiomaErpSdk
status: partially-superseded
tags: [axioma, implementation, roadmap, stack, dart]
created: 2026-06-13
updated: 2026-07-07
---

# Master Implementation Plan — AxiomaErpSdk

> [!warning] Superseded by plans/erp v3 в части состава и порядка (2026-07-07)
> Канон плана работ — [[00_MASTER_PLAN_V3|MASTER PLAN v3]] (`05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md`):
> **16 пакетов** (+[[axioma_tax]], +[[axioma_regcontent]], +[[axioma_authz]]),
> критпуть Этапа 1 `utils → events → core → data → tax → finance`, новые эпики TAX/AZ,
> Фаза 0 — 00 §8 (9 задач, ADR-раунд #1). Действующими остаются: Stack Lockfile (§1,
> перенесён в 00 §6) и регуляторные вердикты (§2, перенесены в 00 §10). Остальное —
> исторический слой; при конфликте канон — 00.

> Исполнимая карта работ от канона ТЗ до старта кода. Опирается на спецификации [[modules/_index|модулей]], [[Technical_Roadmap (AxiomaErpSdk)|Technical Roadmap]] и ADR-001..012. Принцип: ядро опережает продукты на этап; продукт собирается как конфигурация SDK, а не пишется с нуля.
>
> Стек верифицирован через Perplexity Web (критический путь) на 2026-06. Версии запиннены, дельты к канону зафиксированы. Детальный разбор референсов — [[Tech_Reference (AxiomaErpSdk)]].

---

## 0. Статус решений (закрыто на 2026-06-13)

| Вопрос | Статус | Решение |
|:---|:---|:---|
| 10.1/10.2 Репозиторий и доступ | ✅ | Приватный репо `axioma_erp_sdk` на личном GitHub-аккаунте, 1 разработчик. Org — позже при росте команды |
| 10.3 State management | ✅ | Riverpod 3.2.1 (stable c 2025-09) |
| 10.4 ORM | ✅ | Drift 2.34 + sqlite3 v3 |
| 10.5 MCP SDK | ✅ | `mcp_dart 2.2.0` (prod, tool-calling, OAuth2) — не `dart_mcp` (экспериментальный) |
| 10.6 ФФД | ✅ | Формат 1.2 (для ККТ существуют только 1.05/1.1/1.2; 1.3/1.4 нет — 1.4 это протокол ОФД) |
| 10.7 АТОЛ libfptr10 | ✅ | Драйвер бесплатен (deb/rpm x64/arm); платны только прошивки/лицензии ККТ. FFI свободно |
| 10.8 СБП | ✅ | Через банк-эквайер (QR+callback), не прямой НСПК |
| AI-провайдер | ✅ | Российские LLM (GigaChat/YandexGPT — оба с function-calling); Anthropic = dev-only → [[ADR-012 AI Interaction and Provider Strategy]] |
| 10.9 Хостинг 152-ФЗ | ⏳ Этап 3 | Дефолт: Yandex Cloud |
| 10.10 Serverpod vs Shelf-cloud | ⏳ до Этапа 3 | Serverpod 3 за адаптером (ADR-003) |
| Лицензирование ядра, эквайер | ⏳ | Закрытое ядро (дефолт); банк-эквайер — выбор в Этапе 2 |

---

## 1. Stack Lockfile (критический путь, 2026-06)

| Пакет / тех | Версия | Решение | Дельта к канону |
|:---|:---|:---|:---|
| Dart / Flutter | 3.12+ / 3.44 | baseline (3.x, без 4) | — |
| **melos** | 7.8.0 | взять | ⚠️ `melos.yaml` **удалён** → конфиг в корневом `pubspec.yaml` + pub workspaces |
| drift | 2.34 | взять | — |
| **sqlite3** | v3 | напрямую | `sqlite3_flutter_libs` **EOL** — не использовать |
| riverpod | 3.2.1 | взять | 3.x: retry+exp-backoff, offline-persistence → упрощает [[axioma_sync]] |
| go_router | 17.3 | взять | min Flutter 3.38 |
| very_good_analysis | 10.2 | взять | требует Dart ≥3.11 |
| freezed | 3.2.5 | взять | убраны `map/when` (pattern matching); классы abstract/sealed |
| **mcp_dart** | 2.2.0 | взять | prod, tool-calling, OAuth2/PKCE |
| serverpod | 3 «Industrial» | Этап 3, за адаптером | prod-ready, молодой |
| decimal | 3.2.4 | расчёты (налог/курс) | хранение — int minor (ADR-008); баг intl-форматирования больших дробей |
| uuid | 4.5.3 | v7 для IdempotencyKey/PK | — |
| dio | latest | взять | «back from dead», maintenance good |
| **isar** | — | ❌ **выкинуть** | автор забросил; drift/sqlite3 достаточно |
| **esc_pos_utils** | — | → `esc_pos_utils_plus` | оригинал стагнирует |
| **usb_serial** | — | → `flutter_libserialport` / `flusbserial` | legacy на Linux |

## 2. Регуляторика и интеграции

| Тема | Вердикт | Следствие |
|:---|:---|:---|
| АТОЛ libfptr10 | Драйвер бесплатен; есть Python-пример → снять сигнатуры для FFI | R-1 снижен |
| АТОЛ CI-эмулятор | Headless из коробки **нет** | свой мини-эмулятор протокола ФФД = задача Этапа 2 (R-1) |
| ФФД | Только 1.05/1.1/1.2; 1.3/1.4 для ККТ нет | канон верен, формат стабилен |
| Российские LLM | GigaChat (`function_call`, 0.065–0.65 ₽/1k), YandexGPT (`toolCallList`, ~208–1248 ₽/1M); REST, РФ без VPN | `LLMProvider`-адаптер нормализует оба |
| SpeechKit STT v3 | gRPC streaming (0.21 ₽/сек) / async (0.013 ₽/сек); нет офиц. Dart SDK | `SpeechProvider` = gRPC из proto |
| СБП | Через банк-эквайер (QR+callback) | абстракция `AcquirerProvider`; банк — выбор Этапа 2 |
| ФЗ-274 | Чек ДО оплаты в общепите с 01.03.2025 (все формы); отсрочка только по штрафам | FSM [[AiResto]]: чек существует до оплаты |

---

## 3. Карта работ — SDK Этап 1

### Граф зависимостей и критический путь

```
utils ─→ events ─→ core ─→ plugins (шаблон модуля)
                    │           │
                    ├─→ data ─→ finance          ← КРИТИЧЕСКИЙ ПУТЬ
                    ├─→ router ─→ ui v1
                    └─→ data ─→ mcp ─→ assistant (контракты)
```

Критический путь: `utils → events → core → data → finance` (финансовое ядро + инвариант-тесты — самое дорогое и рискованное). `plugins` сразу после `core` — его scaffold-шаблон разблокирует AI-генерацию остальных модулей (см. [[Development_Process (AxiomaErpSdk)]]).

### Эпики → задачи → спайки

| Эпик | Размер | Задачи | Спайк | DoD-акцент |
|:---|:---:|:---|:---|:---|
| **U `axioma_utils`** | S | U1 `Money` (int minor, half-even). U2 `Currency` (enum vs class). U3 `DatePeriod`+`quarter()`. U4 `Pagination` (page+cursor). U5 `Validators` ИНН/БИК/ОГРН | — | inv-тест #7 (запрет double) |
| **EV `axioma_events`** | S | EV1 `CoreEvent`+`EventBus` broadcast. EV2 системные события. EV3 изоляция ошибок подписчика. EV4 авто-отписка при unload | SP-6 sync/async доставка, отписка | unit EventBus |
| **C `axioma_core`** | M | C1 `AxiomaLocator` (DI на riverpod 3, scope per org/module). C2 `AxiomaContext` фасад. C3 `SdkLifecycle` FSM. C4 `BaseSdkClient`+`Authenticator`+`RateLimiter`. C5 `AxiomaConfig.fromEnvironment()` | SP-7 riverpod 3 scope-изоляция | smoke-регистрация модуля |
| **PL `axioma_plugins`** | M | PL1 `module.json` спека. PL2 `AxiomaPlugin`. PL3 `PluginRegistry` (load/unload, sdkConstraint, конфликт id). PL4 `FakeAxiomaContext`. PL5 **scaffold-шаблон** для AI-генерации | типизация `handle()` | contract-тест манифеста |
| **D `axioma_data`** | L | D1 `EntitySchema`+`Field`+`Relation`. D2 `Repository<T>`. D3 `QueryBuilder` DSL. D4 `SchemaMigration`+`SchemaBuilder`. D5 `NamespaceIsolator`. D6 insert-only constraint | SP-2 namespace-изолятор на drift; SP-3 QueryBuilder→drift; SP-9 lint raw-SQL | inv #6 (tenant); SQLite+PostgreSQL |
| **F `axioma_finance`** ⚠️ | L | F1 `Ledger.post()`. F2 `JournalEntry` (const). F3 `Reversal.of()`. F4 `AccountBalance`. F5 `VatCalculator`. F6 `ExchangeRates`/`Converter`. F7 `AuditTrail` | SP-4 НДС-округление+property; SP-5 Reversal linkage; конкурентность | inv #1 баланс, #2 immutable, #3 сторно |
| **R `axioma_router`** | M | R1 `AxiomaRouter` (go_router). R2 `MenuItem`+`MenuAnchor`. R3 `ContextAction`. R4 `HookResult`. R5 `UiRegistry` | порядок хуков | права-зависимый рендер |
| **UI `axioma_ui` v1** | M | UI1 токены (ThemeExtension). UI2 `CoreResponsiveGrid`. UI3 `ExtensionSlot`. UI4 виджеты 5-7 (`CurrencyInput`→Money). UI5 темы продуктов | golden-инфраструктура | golden всех виджетов |
| **MCP `axioma_mcp`** | M | MCP1 `AxiomaMcpServer` (mcp_dart). MCP2 `AxiomaTool`+`ToolTier`. MCP3 argsSchema. MCP4 `ToolGuard`. MCP5 `McpAuditLogger`. MCP6 базовые T0 tools | SP-1 mcp_dart PoC | inv #5 (tool без tier/схемы) |
| **AS `axioma_assistant`** (контракты) ★ | S | AS1 `InputChannel`. AS2 `SpeechProvider`. AS3 `LLMProvider`+нормализация. AS4 `IntentRouter`. AS5 `AssistantOrchestrator` | SP-8 LLMProvider адаптер | контракт-тесты; **реализации → Этап 2** |

См. спецификацию [[axioma_assistant]].

### 9 спайков риска (решать первыми в эпике)
SP-1 mcp_dart PoC · SP-2 drift namespace-изолятор · SP-3 QueryBuilder→drift · SP-4 НДС-округление+property-test · SP-5 Reversal linkage · SP-6 EventBus доставка/отписка · SP-7 riverpod 3 scope · SP-8 LLMProvider адаптер · SP-9 custom-lint double/raw-SQL.

### Сквозной Definition of Done
Сигнатуры spec реализованы, null-safe, Dartdoc · unit ≥85% (ядро) / contract+smoke (модуль) / golden (ui) · профильные инвариант-тесты ([[Test_Strategy (AxiomaErpSdk)]]) · CI: `lint strict + custom-lint → test (SQLite+PostgreSQL) → golden → compat` · conventional commits, PR с разделами безопасность/финмодель · изменение контракта → мини-RFC, новое архрешение → ADR до мёржа, docs-or-it-didn't-happen.

---

## 4. Setup Runbook (Фаза 0)

| # | Задача | Поправка W1 |
|:---|:---|:---|
| 0.1 | Приватный репо `axioma_erp_sdk` (личный аккаунт, 1 dev) | — |
| 0.2 | pub workspaces (`resolution: workspace`) + melos 7.8 конфиг **в корневом `pubspec.yaml`** | ⚠️ НЕ `melos.yaml` |
| 0.3 | Scaffold `packages/axioma_*` — **13 модулей** (+`axioma_assistant`) | — |
| 0.4 | `CLAUDE.md`+`AGENTS.md`: границы, карта запретных зон, финансовые инварианты (ADR-005) | — |
| 0.5 | CI: `lint → test (SQLite+PostgreSQL) → golden → compat` | — |
| 0.6 | `very_good_analysis 10.2` + custom-lint (запрет double денег SP-9, запрет raw SQL) | Dart ≥3.11 |
| 0.7 | pre-commit (format, analyze); SemVer + матрица совместимости (ADR-009) | — |
| 0.8 | PR-template (безопасность/финмодель); branch-правила (запрет push в main) | — |

**Done:** `dart pub get` (workspace) + `melos run test` зелёный на пустых пакетах; CI зелёный.

---

## 5. Вехи Этапов 2-4

### Этап 2 — AiResto MVP + дозревание ядра
- M2.1 [[axioma_sync]] — SyncQueue (outbox), идемпотентность, ConflictResolver (riverpod 3 retry помогает)
- M2.2 [[axioma_receipt]] — `esc_pos_utils_plus`, ESC/POS кириллица, Linux-принтер через `flutter_libserialport`
- **M2.3 [[axioma_fiscal]] ⚠️ критпуть** — АТОЛ libfptr10 FFI-spike (драйвер бесплатен), ФФД 1.2, ОФД, `ShiftManager`; **CI-эмулятор протокола = отдельная задача**
- M2.4 [[axioma_assistant]] реализации — YandexSpeechKit ASR (gRPC), GigaChat/YandexGPT `LLMProvider`, pipeline
- M2.5 AiResto app — POS, KDS, столы, меню, оплата (СБП через эквайер), фискализация, склад
- **Фиксируется [[Payment_Queue_Contract]]** — контракт очереди оплат (блокер Этапа 3) + выбор банка-эквайера

### Этап 3 — AiFina MVP + cloud
- M3.1 multi-tenant data (`TenantIsolator`, RLS) · M3.2 Serverpod 3 за адаптером (решение до старта) · M3.3 банк-импорт адаптеры (Сбер/Тинькофф/ВТБ) · M3.4 AiFina app (dashboard, P&L/CashFlow, бюджеты, консолидация, AI-сводки T0/T1) · хостинг 152-ФЗ

### Этап 4 — Platform Expansion
Маркетплейс модулей · white-label · UI factory · **TTS (голос-ответ)** · AI-оркестратор

**Критпуть экосистемы:** Фаза0 → `finance`(Э1) → `fiscal` FFI-spike(Э2, блокер) → [[Payment_Queue_Contract|контракт очереди]](Э2) → Serverpod-решение → Э3.

---

## 6. Риски

Реестр рисков (R-1..R-8, вероятность × влияние, митигации) вынесен в отдельный документ — [[Risk_Register (AxiomaErpSdk)]]. Спайки риска Этапа 1 (SP-1..9) — в §3 выше.

---

## 7. Открытые вопросы (остаточные)

Блокеры закрыты (см. §0). Остаются нестрочные:
- Хостинг 152-ФЗ (Этап 3): Selectel / Yandex Cloud / VK Cloud — дефолт Yandex Cloud
- Serverpod vs Shelf-облако: финальное решение до Этапа 3 (ADR-003)
- Лицензирование ядра: закрытое / source-available / partner
- Second maintainer (bus factor R-7)
- Банк-эквайер для СБП (Этап 2)
- OTA-обновления офлайн-POS: механизм, канал, rollback (Этап 2)

---

## 8. Завершение работ на основной ветке

Актуализация 2026-11-28 по рабочему дереву phase/canonical-json-ci и независимым ревью Astra и Gemini 4 Neon. Разделы 0–7 описывают историю разработки. Продуктовые интеграции и архив ERP-IMPL имеют собственные контракты приёмки.

1. **CanonicalJson.** Подтвердить корректность UTF-8 порядка ключей, сериализации, контрактов trace/hash и эффект оптимизации одним и тем же бенчмарком (checksum, медиана трёх запусков до/после). Дважды запустить `bash tools/ci/phase_fast.sh` и один раз `bash tools/ci/phase_full.sh`. Последняя команда охватывает пакет utils.
2. **Инварианты денег, налога и хранилища.** Проверить существующие свойства Money.allocate, включая int64, квоту и знак. Выполнить четыре package suites через `dart run melos run test:property --no-select` с воспроизводимым seed, обе DB lanes и golden-tax. На одинаковом входе сравнить суммы и хеши SQLite и PostgreSQL. Проверить отрицательный контроль и возможность воспроизвести упавший пример.
3. **Semantic query, SP-17.** В tools/perf с закреплённым графом создать исходные данные generator.dart (100000 строк на организацию, seed 42). Сначала снять исходные warm/cold/writer/rollup. Для warm сравнить медианы p95 пяти процессов (W10/M1000). Для cold использовать M50, для writer и rollup отдельные свежие копии. По измерениям улучшить горячий путь, проверить эквивалентность результатов и индексный план, повторить тот же протокол и сверить с опубликованным SP-17. Цель warm Q3 — медиана p95 до 18,780 мс включительно при прежних контрольной сумме, количестве строк, SQL-результатах и индексном пути. Для остальных сценариев привести диапазоны и проверить рабочие бюджеты H10 §4.
4. **Schema export.** Заменить заглушку CI выгрузкой DDL из реально созданных SQLite и PostgreSQL для полного состава SDK. Проверить идентичность повторных выгрузок, наличие ограничений и политик, изменение diff при изменении схемы. Сохранить оба SQL и diff как CI artifact, вывести диалектные изменения относительно базы PR в комментарии.
5. **Приёмка SDK.** Установить Flutter 3.47.3 и использовать lockfile. Проверить строгий анализ всего workspace, формат, dependency matrix, lint fixtures, host и module API, unit, contracts, SQLite, PG, property, golden, native/wasm. Уже включённый H10 должен пройти для всех 21 пакета с порогами из docs/contracts/test-perf-strategy.md. Исправить ошибки в проверках и реализации с сохранением порогов. Перенести необходимые PT и CLI fixtures из внешнего архива в репозиторий. Проверить в чистом checkout без локальных планов, на точном lockfile.
6. **Интеграция.** Сохранить незакоммиченный SDK и согласовать изменения с origin/main. Удалить физический файл завершённого рабочего плана и временные артефакты, обновить ссылки. Проверить интеграционную ревизию и GitHub Actions. Слить в main, сверить локальный и удалённый SHA, удалить вошедшие рабочие ветки. Архитектурные источники и ранее архивированный ERP-IMPL сохраняют собственный жизненный цикл.

---

*Создан 2026-06-13 на основе верификации стека через Perplexity Web (критический путь). Следующий review — после Фазы 0 (создание репозитория).*
