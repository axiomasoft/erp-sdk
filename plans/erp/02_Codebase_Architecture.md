---
title: "02 — Архитектура кодовой базы экосистемы Axioma"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / RegHub)
type: design-spec
status: reviewed (RV-3 2026-07-07 — правки внесены: 1 crit / 2 high / 3 med / 4 low; RV-8 2026-07-07 — contracts/ 4→5 по ADR-029-амендменту)
created: 2026-07-07
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, A1_dart_distribution, A2_marketplace_precedents, A3_declarative_ui, A4_cloud_api, A5_vault_canon_phase2, V4_phase2_verification, R6_flutter_extensibility]
tags: [axioma, codebase, monorepo, melos, serverpod, shelf, reghub, sdk, architecture]
---

# 02. Архитектура кодовой базы Axioma

> **Назначение.** Самодостаточная спецификация физической организации кода экосистемы:
> репозитории, монорепо ядра (16 пакетов + 5 публичных контрактных), правила слоёв и импортов,
> продуктовые слои AiFina/AiResto, серверные контуры, CI/релизы, конвенции.
> Документ достаточен для генерации scaffold Фазы 0 (§2.6) **без чтения переписки**.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (решения D1–D36, стек-локфайл §6,
> критпуть `utils → events → core → data → tax → finance`) и `01_Data_Model_and_Tax_Engine.md`
> (канон БД, инварианты I1–I12, ADR-014..023-drafts). Закрывает противоречия A5 C-1/C-2/C-5/C-6
> в пользу изложенного здесь. Спорные развилки — §8 «Обсуждение»; новые ADR — §9.
>
> **Ключевое решение документа (основание — A1 §2, подтверждено V4 #4):** Dart —
> source-centric, бинарной дистрибуции пакетов нет ⇒ ядро **не покидает нашу инфраструктуру
> ни в каком виде**; сторонний разработчик получает только публичные контрактные пакеты
> (contract-first, вариант (d) A1) и dev-runtime; компиляция модулей с настоящим ядром —
> только в нашем CI (RegHub). Это проектирует всю топологию ниже.

---

> **⚠ Ретро-дельта Фазы 07 (Internationalization) → `07_Internationalization.md` §10.2 (Δ02-1..5).**
> `Money` = `{amountMinor, currency}` (same-currency ops, allocate largest-remainder);
> `AxiomaContext.Session` += `LocaleContext {uiLanguage, formatLocale, jurisdiction}`; `.atcp`
> manifest += `jurisdiction` (lane/TUF per-страна); `axioma_fiscal` = `core/` (agnostic) +
> `adapters/ru_ffd/` (ФФД/АТОЛ/ОФД/tax_bridge); `TaxFacts`: «СНО» → generic `regime_code`.
> Канон дельт — 07 §10.

> **⚠ Ретро-дельта Фазы 06 (Roles & Access) → `06_Roles_and_Access.md` (D42-финал).**
> Добавлен **16-й пакет `axioma_authz`** (data-слой, вне критпути) — единый PDP
> `can(subject, action, resource, context) → Decision`; грань `Authz` — в `axioma_contracts/context/`
> (06 §5.1, «ретро-правка 02 §3.1»); хранение `authz_*` — `axioma_data` (01 §8); потребители
> (UI composition-gate, command-bus, MCP tier-gate, генерация PG-RLS, read-audit) зовут **грань
> `Authz`**, не пакет ⇒ цикла нет. Модель прав живёт ТОЛЬКО в `axioma_authz` (запрет дублирования —
> D42): `axioma_core` — PEP, не владелец модели. Открытый вопрос §8.5: общий AXF-предикат-evaluator
> (`axioma_ui` ↔ `axioma_authz`). Канон — 06 / 00 §4.

> **⚠ Ретро-дельта Фазы 08 (Reporting & Semantic Layer) → `08_Reporting_Semantic_Layer.md` §10.2 (Δ02-6).**
> `axioma_data` (§2.4.5) += сублой `reporting/` — report-engine как семантический слой
> (`metric_registry`, `query_compiler`, `rollup_builder`), экспортирует интерфейс **`SemanticQuery`
> {describe·validate·run}**. Модуль НЕ новый — 16 пакетов остаются 16 (D49/ADR-063). Существующий
> lint `axioma_no_raw_sql` (§3.2/ADR-006) = enforcement-якорь INV-SEM-1 (весь аналитический SQL —
> только в `axioma_data/lib/src/`; наружу — только `SemanticQuery`). Потребители `axioma_ui` (drill,
> INV-DRILL-1) и `axioma_mcp` (metric-tool, U3) зовут **интерфейс `SemanticQuery`**, не пакет —
> швы вниз по графу §3.1, цикла нет; нового contract-пакета нет (contracts/ = 5). `query_compiler`
> зовёт грань `Authz` (PDP-предикат в WHERE на compile-time, INV-SEM-2). Канон — 08 §2/§4.
>
> **⚠ Ретро-дельта Фазы 09 (AI Orchestration UX) → `09_AI_Orchestration_UX.md` §11.2 (Δ02-7).**
> `axioma_assistant` — сублой `orchestration/` (уточняет `orchestrator/` в таблице пакетов ниже): planner /
> router / executor / verifier / ux-state (09 §2). Модуль НЕ новый — 16 пакетов остаются 16
> (D54/ADR-068). **LLM — инжектируемая capability** (DI продуктового SDK, рос. модель ADR-004/012),
> НЕ ядро цикла → детерминированная часть оркестрации переживает офлайн (L2, 09 §7). Оркестратор —
> клиент `axioma_mcp` (tools) + граней `Authz` (06) + `SemanticQuery` (08) + `LocaleContext` (07);
> все швы вниз по графу §3.1, цикла нет; contracts/ = 5. Write AI — только через command-bus (§7.1,
> PDP инициатора). Канон — 09 §2. При расхождении текста ниже с 09 — канон 09.
>
> **⚠ Ретро-дельта Фазы 10 (Regulatory Cloud) → `10_Regulatory_Cloud.md` §12.2 (Δ02-8).**
> (1) Клиент `axioma_regcontent` (№15) += сублои **`tuf/`** (ручная минимальная верификация метаданных —
> **нет Dart-native TUF**, R8: root/timestamp/snapshot/targets, threshold, монотонность на `regc_tuf_state`)
> и **`subscription/`** (каналы stable/urgent × страна). Модуль НЕ новый (№15). (2) Публикатор
> **`axioma_regcloud`** (приватный, «Dart + инфра») формализован как сервис-конвейер: сублои `collectors/
> ingest/relevance/diff/extraction/review/packager/signer/distribution/eval/ops` (10 §2.2). **`axioma_regcloud`
> — ВНЕ клиентского графа зависимостей §3.1 и НЕ один из 16 SDK-модулей** (publisher-инфра) → **16 = 16
> сохраняется** (D60/ADR-074). Signer — python-tuf/go-tuf. Contracts/ = 5. Единственные контрактные швы
> издатель↔клиент: формат `.atcp` (01 §4), схема RuleChange (10 §4.5.1), TUF-метаданные (10 §3.1). Канон —
> 10 §2. При расхождении — 10.
>
> **⚠ Ретро-дельта Фазы 11 (Onboarding & 1C Migration) → `11_Onboarding_1C_Migration.md` §10.2 (Δ02-9).**
> (1) `axioma_data` += сублой **`import/`** (generic пайплайн `staging/normalize/mapping/reconciliation/` —
> рядом с `imp_schema.dart` §2.4). НЕ новый модуль. (2) **Source-адаптеры вендор/страно-специфичны** (1С=РФ):
> контракт **`MigrationSourceAdapter`** (в `contracts/`) + адаптеры `onec_enterprise_data`/`onec_csv_osv` —
> **страно-параметризуемый слой, как fiscal `ru_ffd`** (07 §6/D48): часть RU-обвязки продуктового слоя, НЕ
> generic-ядро; T2 = новые адаптеры, не переделка пайплайна. (3) **Onboarding-визард** — продуктовый UI
> (`aifina_app`) из словаря блоков (04 §6) + INV-EMPTY-1; AI-маппинг — ability `axioma_assistant` (09, tier ≤
> draft, human accept на post финансов). **16 = 16 сохраняется** (нового SDK-модуля нет). Contracts/ = 5
> (+интерфейс `MigrationSourceAdapter` внутри, как `SyncableEntity` §8.4). Канон — 11 §2/§3/§10. При
> расхождении — 11.

> **⚠ Ретро-дельта Фазы 12 (Observability & SLO) → `12_Observability_SLO.md` §10.2 (Δ02-10).**
> (1) `axioma_utils` += сублой **`obs/`** (структурный лог + correlation-context в Zone + span/metric-API;
> zero-dep, на дне графа — сквозная обсервабилити не создаёт обратных рёбер, аналогия `Authz`-грани). НЕ новый
> модуль. (2) `contracts/` += грань **`ObservabilitySink`/`TelemetryContext`** — абстрагирует SDK/экспортёр;
> **ядро от OTel не зависит** (официального Dart OTel SDK нет — R9; INV-OBS-7). Contracts/ = 5 (+интерфейс внутри,
> как `SyncableEntity`/`MigrationSourceAdapter` §8.4). (3) Локальный ring-buffer-синк — концерн `axioma_data`
> (telemetry-store, отдельно от бизнес-БД). (4) OTLP-экспортёр-адаптер — продуктовая проводка. (5) Command-bus
> envelope (§7.1) += `correlation_id`/`causation_id`. **16 = 16** (сублой utils + грань contracts + data-синк +
> продуктовый экспортёр + ops-конфиг — нового SDK-модуля нет). Канон — 12 §2.3/§3. При расхождении — 12.

> **⚠ Ретро-дельта Фазы 13 (Licensing & Billing) → `13_Licensing_Billing.md` §10.2 (Δ02-11).**
> (1) `axioma_core` += сублой **`licensing/`** (офлайн license-verify: parse+Ed25519-verify+fingerprint+
> state-enum; изолирован, обфусцируем отдельно от приложения). (2) `axioma_utils` += крипто-примитив
> (Ed25519 через `package:cryptography` — pure-Dart, U12 §1; RSA-легаси). (3) `contracts/` += грани
> **`LicenseVerifier`/`PaymentGateway`** — абстрагируют крипту/провайдера эквайринга (ядро от конкретного
> эквайера не зависит; contracts/ = 5, +интерфейсы внутри как `SyncableEntity`/`ObservabilitySink` §8.4).
> (4) Мост biller→caps — `axioma_ui`/`ShellCapabilities` (04 §2.1). (5) **billing-backend (эквайринг/
> settlement/payout/RegHub-биллинг) = publisher/cloud-инфра ВНЕ 16 модулей** (Serverpod-сервис, как
> `axioma_regcloud` D60 — не SDK-пакет). Отклонён `axioma_billing` #17. **16 = 16** (сублой core + примитив
> utils + грань contracts + мост ui + publisher-инфра). Канон — 13 §1/§2/§10.2. При расхождении — 13.

## 1. Топология репозиториев

### 1.1 Реестр репозиториев

| Репозиторий | Visibility | Что живёт | Стек | Появляется |
|:---|:---|:---|:---|:---|
| **`axioma_erp_sdk`** | **приватный** | Монорепо ядра: 16 пакетов `axioma_*` + 5 публичных контрактных пакетов (`contracts/`; ADR-029-амендмент/RV-4) + lints + tools + docs/ADR + OpenAPI-спека public API | Dart (melos 7.8, pub workspace) | Фаза 0 |
| **`axioma_sdk_public`** | **публичный** (read-only зеркало) | Copybara-проекция `contracts/`: `axioma_contracts`, `axioma_module_api`, `axioma_dev_runtime`, `axioma_cli`, `axioma_dev_sdk` (meta, ADR-032) + примеры модулей + issues/дискуссии. Apache-2.0 | Dart | Этап 4 (подготовка — Фаза 0: пакеты выделены с первого дня) |
| **`aifina_app`** | приватный | Монорепо продукта: `aifina_sdk` (конфигурация, D30) + `aifina_server` (Serverpod 3) + `aifina_client` (Flutter web/mobile/desktop, он же standalone) + `aifina_plugins/*` | Dart | Этап 3 |
| **`airesto_app`** | приватный | Монорепо продукта: `airesto_sdk` + `airesto_server` (Shelf, local hub) + `airesto_pos` (Linux/Android) + `airesto_kds` + `airesto_plugins/*` | Dart | Этап 2 |
| **`reghub`** | приватный | Marketplace-core: приём → two-stage AI-модерация → internal Git → canonical build → подпись (Sigstore) → дистрибуция; **pub-совместимый реестр** (A1: санкционная необходимость, западные SaaS-реестры исключены) | свой (канон RegHub) | Этап 4 (реестр-часть может раньше) |
| **`axioma_regcloud`** | приватный | Regulatory Cloud (Этап X): Law Watch Agent, контент-сервис `.atcp`, review-UI, TUF-подпись | Dart + инфра | Этап X |

Правило видимости (A1 §5, паттерн Sentry/Elastic): ограничения — на ядре (не дистрибуцируется вообще),
**всё, что видит сторонний разработчик, — пермиссивное (Apache-2.0)**. Ядро `axioma_*` не имеет
лицензии дистрибуции: ни source-available, ни бинарной — его просто никто не получает.

### 1.2 Схема связей

```mermaid
flowchart TB
  subgraph PRIV["Приватный контур"]
    SDK["axioma_erp_sdk<br/>(16 пакетов + contracts/)"]
    FIN["aifina_app<br/>(sdk+server+client+plugins)"]
    RES["airesto_app<br/>(sdk+server+pos+kds+plugins)"]
    RH["reghub<br/>(модерация · сборка · pub-реестр)"]
    RC["axioma_regcloud<br/>(.atcp издатель)"]
  end
  subgraph PUB["Публичный контур (Apache-2.0)"]
    MIR["axioma_sdk_public<br/>(зеркало contracts/)"]
    PD["pub.dev:<br/>axioma_contracts · module_api<br/>dev_runtime · cli · dev_sdk"]
  end
  DEV["Сторонний разработчик"]

  SDK -- "git-dep по тегу sdk-vX.Y.Z<br/>(позже: реестр RegHub)" --> FIN
  SDK -- "git-dep по тегу" --> RES
  SDK -- "Copybara-экспорт по тегу" --> MIR
  MIR -- "dart pub publish" --> PD
  PD --> DEV
  DEV -- "сабмит исходников модуля" --> RH
  RH -- "собранный подписанный бандл /<br/>активация entitlement" --> FIN
  RH --> RES
  RC -- ".atcp (TUF) — данные, не код" --> FIN
  RC --> RES
```

### 1.3 Механика связей (решения)

| Стык | Механизм | Обоснование |
|:---|:---|:---|
| Внутри `axioma_erp_sdk` | pub workspace (path-резолюция), реестр не нужен | A1 §1.4(а) |
| `axioma_erp_sdk` → продукты | **git-dependency по тегу** `sdk-vX.Y.Z` (ref = тег, не ветка) — до подъёма RegHub-реестра; затем hosted-реестр RegHub (`PUB_HOSTED_URL`) | A1 §1.3: git-deps без semver-резолюции терпимы при малом числе потребителей; hosted — когда потребителей >2–3 |
| Контракты → мир | Copybara-экспорт (`origin_files` = `contracts/**`, трансформации: вырезать internal, squash) → зеркало → `dart pub publish` на pub.dev; **дубль-публикация в реестр RegHub** как санкционная страховка | A1 §4.2, §6; §8.3 здесь |
| Сторонние модули → клиенты | только через RegHub: source-сабмит → модерация → компиляция с ядром в нашем CI → подписанный артефакт → battery-included сборка / standard-образ per plan | A1 §2.4, A2 §9, A4 §4 |
| `.atcp`-контент → клиенты | TUF-канал Regulatory Cloud, полностью независим от кода (P9); подписи RegHub (Sigstore, код) и RegCloud (TUF, контент) **раздельны** | `01_…` §4; A5 e.2-4 — раздельность зафиксировать в ADR-024 |

### 1.4 Release train

| Артефакт | Каденция | Версия | Гейт |
|:---|:---|:---|:---|
| `axioma_*` (ядро) | по готовности, ~2–4 нед (minor/patch) | SemVer per-package, `melos version` (conventional commits) | CI §6.1 целиком |
| Контрактная группа (`contracts/`) | **linked-версии** (melos linked mode): 5 пакетов бампаются вместе (вкл. meta `axioma_dev_sdk` — ADR-032) | SemVer, строгий | `dart_apitool`: declared bump ≥ inferred; `--set-exit-on-missing-export` |
| `aifina_sdk` / `airesto_sdk` | **месячный train** — BoM-авторитет (A1 §3.2): пиннит точные версии контрактов и ядра | SemVer; **единственное число, которое знает сторонний разработчик** | compat-матрица «SDK × продуктовый слой» (D30) + пересборка endorsed-модулей в RegHub |
| SDK major | редко, планово | синхронный релиз с обоими продуктами в один день (ADR-009) | полный train + миграционные гайды |
| `.atcp`-контент | baseline 2 нед + urgent out-of-band | CalVer `YYYY.MM.seq`, lane `contentPackVersion` | golden-тесты пакета (вне этого train) |

Модуль третьей стороны декларирует в манифесте `host: ">=2.3.0 <3.0.0"` (диапазон продуктового SDK);
матрицу enforce'ит pub-solver + валидатор RegHub. Модуль, не собравшийся против нового train, остаётся
на предыдущей матрице (прецедент FlutterFire/Firebase BoM — A1 §3.1). Внутренняя матрица «ядро ↔
продуктовый SDK» — приватная; публикуется только строка «aifina_sdk 2.3 совместим с модулями X..Y».

---

## 2. Монорепо ядра `axioma_erp_sdk`

### 2.1 Корень

Счётчик после P1.10: **16 core + 5 contracts** (ADR-097 / ERP-IMPL D41);
AXF-evaluator размещается в utils. Tools/examples и интеграции считаются отдельно.

```text
axioma_erp_sdk/
├── pubspec.yaml            # pub workspace: workspace:[...] + секция melos: (7.8; melos.yaml НЕ существует)
├── pubspec.lock            # коммитится (единый граф резолюции)
├── analysis_options.yaml   # include: package:very_good_analysis + analyzer plugins: axioma_lints
├── versions.yaml           # реестр version lanes (D34): sdk/schema/syncProtocol/pluginManifest/
│                           #   aiToolSchema/hardwareDriver/installer/contentPack — machine-readable
├── CLAUDE.md               # для AI-агентов: инварианты I1–I12, запретные зоны, «налоговые параметры
├── AGENTS.md               #   не бывают кодом», карта пакетов, порядок чтения (Фаза 0 0.4)
├── README.md · LICENSE-notices/
├── .github/
│   ├── workflows/{ci.yaml, golden_tax.yaml, compat.yaml, api_diff.yaml, export_contracts.yaml, release.yaml}
│   └── PULL_REQUEST_TEMPLATE.md
├── contracts/              # ПУБЛИЧНАЯ группа (Apache-2.0, Copybara-экспорт) — §2.2
│   ├── axioma_contracts/
│   ├── axioma_module_api/
│   ├── axioma_dev_runtime/
│   ├── axioma_cli/
│   └── axioma_dev_sdk/     # meta-пакет: пиннит версии четырёх выше (ADR-032/RV-4, 03 §1.3)
├── packages/               # ПРИВАТНОЕ ядро: ровно 16 пакетов — §2.4
│   ├── axioma_utils/        axioma_events/     axioma_core/      axioma_plugins/
│   ├── axioma_data/         axioma_sync/       axioma_authz/     axioma_tax/
│   ├── axioma_regcontent/   axioma_finance/    axioma_router/    axioma_ui/
│   └── axioma_mcp/          axioma_assistant/  axioma_fiscal/    axioma_receipt/
├── tools/
│   ├── axioma_lints/        # custom_lint-пакет: все линты §3.2 (workspace-член, не публикуется)
│   ├── dep_graph_check/     # валидатор: pubspec-зависимости ⊆ разрешённой матрицы §3.1
│   ├── assembly/            # генератор registry.g.dart из bundle.yaml (battery-included, §6.3)
│   ├── api_baselines/       # dart_apitool extract-артефакты последнего релиза (per contract-пакет)
│   ├── copybara/            # copy.bara.sky — экспорт contracts/
│   └── schema_export/       # дамп итоговой Drift-схемы (SQLite+PG DDL) для ревью миграций
├── docs/
│   ├── adr/                 # ADR-001..023 + новые (файлы = источник истины реестра v3 §3.3)
│   ├── contracts/           # документы-контракты IT-7 (H1–H8, P1–P7, Temporal Repository Contract…)
│   ├── api/public_v1/openapi.yaml   # source of truth публичного REST API (§5.5)
│   └── dev/                 # внутренние гайды: module-template, error-handling, DI
└── examples/
    ├── example_plugin/      # эталонный плагин (собирается contract-тестами в CI)
    └── playground_app/      # мини-Flutter-приложение для ручной проверки ядра (не публикуется)
```

Melos-конфиг (в `pubspec.yaml`): скрипты `bootstrap`, `analyze`, `test:unit`, `test:sqlite`,
`test:pg`, `test:property`, `golden:tax`, `compat`, `api:diff`, `format`; каждый пакет —
`resolution: workspace`. Dart SDK ≥3.12, Flutter 3.44 (стек-локфайл v3 §6).

### 2.2 `contracts/` — публичный developer kit (5 пакетов; ADR-029-амендмент/RV-4)

Выделены с первого дня (A1 §6.3: ретрофит невозможен — dart_apitool чувствителен к экспортам).
Инвариант: **ни один пакет `contracts/` не импортирует ничего из `packages/`** (линт `axioma_contracts_isolated`).
Обратное направление разрешено: ядро реализует контракты.

| Пакет | Содержимое | Ключевые типы |
|:---|:---|:---|
| **`axioma_contracts`** | Значимые типы + корневые интерфейсы. Zero-Flutter, zero-Drift. `lib/src/`: `values/` (Money, Ulid, DateRange, Quantity), `result/` (Result, sealed Failure-таксономия §7.3), `context/` (интерфейс `AxiomaContext` и его грани: `DataAccess`, `EventBus`, `RouterRegistry`, `UiRegistry`, `McpRegistry`, `CommandBus`, `Session` (несёт `LocaleContext {uiLanguage, formatLocale, jurisdiction}` — Δ02-2), `Scheduler`, **`Authz`** (грань PDP — 06 §5.1, ретро-правка Фазы 06)), `dto/` (типизированные DTO ядровых сущностей: DocumentDto, JournalEntryDto, PartyDto…), `events/` (базовый DomainEvent, envelope), `sync/` (интерфейс `SyncableEntity` — синхронизируемость домена, поднят сюда по §8.4), `api/` (DTO публичного REST v1 — генерируются из openapi.yaml) | `AxiomaContext`, `Money`, `Ulid`, `Result<T>`, `Authz`, `SyncableEntity` |
| **`axioma_module_api`** | Контракт модуля/плагина: `plugin/` (`AxiomaPlugin`, lifecycle), `manifest/` (**нормативная схема манифеста v1** — закрывает C-6; JSON Schema + typed-парсер; поля: `plugin_key`, `version`, `host` (диапазон продуктового SDK — паттерн `engines.vscode`), `permissions` (entities/`reads:[…]`/events/tools/network), `contributes` (screens/menu/slots/fields/dashboardWidgets/reports/commands — каталог A3 §4.2), `schema` (plg_-таблицы + миграции), `pluginManifestVersion`), `contributions/` (typed-модели каждой contribution) | `AxiomaPlugin`, `PluginManifest`, `Contributes` |
| **`axioma_dev_runtime`** | In-memory реализация всех граней `AxiomaContext` (`FakeAxiomaContext`), сэмпл-данные, **contract-test suite** («плагин не нарушает инварианты» — прогоняется и у разработчика, и в RegHub Stage A), golden-харнесс, эмулятор fiscal-ответов | `FakeAxiomaContext`, `PluginContractTests` |
| **`axioma_cli`** | `axioma create module` (scaffold §7.7), `axioma manifest validate`, `axioma api-check` (dart_apitool против версии host), `axioma submit` (упаковка для RegHub) | bin/axioma.dart |
| **`axioma_dev_sdk`** | Meta-пакет (ADR-032, 03 §1.3): пиннит согласованные версии четырёх пакетов выше, ре-экспортирует баррелы; версия движется train'ом продуктового SDK — «одна зависимость» для стороннего разработчика | — (re-export) |

Правило эволюции контрактов (A1 §2.4/§3.3): реализация контракта — **`extends` базовый класс,
а не `implements`**; добавление метода с дефолтной реализацией — minor, не breaking. Разметка:
`@experimental` (меняется без major), `@internal` (вне контракта), `@Deprecated('… removal in X')`
(живёт ≥1 minor). Deprecation extension-точек — ≥2 major (урок Odoo, A3 §4.2).

### 2.3 Стандартный скелет пакета ядра

```text
packages/axioma_<name>/
├── pubspec.yaml                 # resolution: workspace; deps строго по матрице §3.1
├── README.md                    # 1 экран: ответственность, публичная поверхность, владелец-слой
├── lib/
│   ├── axioma_<name>.dart       # ЕДИНСТВЕННЫЙ публичный баррел (export 'src/...' show …)
│   └── src/                     # всё остальное — src-private
│       ├── domain/              # чистые модели/логика: без Drift, без Flutter, без IO
│       ├── application/         # сервисы-оркестраторы, Result-границы, DI-провайдеры (di/providers.dart)
│       └── infrastructure/      # Drift-таблицы (SchemaModule), репозитории, FFI, транспорт
└── test/
    ├── unit/                    # домен + application (fake-инфраструктура)
    ├── integration/             # против реальных SQLite и PG (matrix CI)
    ├── property/                # генеративные тесты (где предписано §9.2 канона БД)
    └── golden/                  # golden-lane (tax, fiscal)
```

Отступления от трёхслойки допустимы для утилитарных пакетов (utils/events — плоские `src/<topic>/`).
UI-пакет использует `widgets/` вместо `infrastructure/`.

### 2.4 16 пакетов: внутренняя структура

#### 2.4.1 `axioma_utils` (слой core; критпуть #1)

Приватные инфраструктурные утилиты. Значимые типы (Money/Ulid) живут в **`axioma_contracts`**
(нужны сторонним модулям); utils их **реализационно дополняет** и ре-экспортирует.

```text
lib/src/
├── ids/           # UlidGenerator (поверх uuid v7 — сортируемость, D29; выбор пакета — спайк Фазы 0)
├── money/         # арифметика Money, Decimal-мост (промежуточные вычисления), allocation (распределение
│                  #   суммы по строкам без потери копеек), rate_nano-хелперы
├── time/          # Clock (инжектируемые часы — детерминизм §3.6 канона), BusinessDate, [from,to)-интервалы
├── json/          # канонизация JSON (facts_hash, подписи), безопасный парсинг
├── crypto/        # sha256-обёртки, constant-time compare (webhooks §5.6)
└── logging/       # структурный логгер, correlation id (контракт H7)
Экспорт: Ulid/Money(re-export), Clock, CanonicalJson, AxiomaLogger.
```

#### 2.4.2 `axioma_events` (критпуть #2)

```text
lib/src/
├── bus/           # EventBus-реализация (sync in-process; async fan-out), подписки, приоритеты
├── envelope/      # EventEnvelope: type (dot-иерархия 'invoice.paid'), payload, org_id, occurred_at, actor
├── registry/      # ЕДИНЫЙ реестр типов событий: из него генерятся каталог webhooks (§5.6),
│                  #   subscribedEvents-валидация манифестов и AsyncAPI-фрагмент доков (A4 §3.2)
├── journal/       # event journal lite (Этап 1.5 P2): append-only журнал критичных доменов
└── testing/       # RecordingEventBus
Экспорт: EventBus impl-фабрика, EventTypeRegistry, envelope-типы.
```

#### 2.4.3 `axioma_core` (критпуть #3) — детально

Сердце SDK: реализация `AxiomaContext`, DI, lifecycle, command bus, deploy-профили.

```text
lib/src/
├── context/
│   ├── axioma_context_impl.dart    # собирает грани из зарегистрированных сервисов
│   └── context_scope.dart          # per-org / per-session scope
├── di/
│   ├── providers.dart              # корневые Riverpod-провайдеры ядра (публикуются баррелом)
│   └── bootstrap_container.dart    # ProviderContainer для серверных процессов (без Flutter)
├── lifecycle/
│   ├── kernel_bootstrap.dart       # стадии: config → db → migrations → plugins → projections → ready
│   └── shutdown.dart
├── commands/                       # Command handler framework (Этап 1.5 P1; контракт — в contracts)
│   ├── command_bus_impl.dart       # единый write-path UI/AI/API; команды = contributions модулей
│   ├── command_registry.dart       # каталог команд ↔ MCP tools ↔ AXF actions (один реестр — A3 §4.2)
│   └── middleware/                 # PEP: permission-check ЗОВЁТ грань Authz (ctx.authz.can), audit, idempotency
│                                   #   — модель прав НЕ здесь (единый PDP в axioma_authz, D42/06 §1.1)
├── security/
│   ├── manifest_permissions.dart   # разбор permission-манифеста плагинов (PL1) → abilities каталога authz
│   └── session_impl.dart           # реализация грани Session (+ LocaleContext)
├── profiles/
│   ├── deploy_profile.dart         # standalone | localServer | cloud (D28); матрица возможностей
│   └── scheduler/                  # Scheduler-абстракция (ADR-003 amendment): in-process isolate/timer
│                                   #   (standalone) / Shelf-планировщик / Serverpod future calls
└── errors/                         # маппинг infra-исключений → Failure (§7.3)
Экспорт: kernelBootstrap, deploy-профили, command bus, providers. AxiomaContext-ИНТЕРФЕЙС — из contracts.
```

#### 2.4.4 `axioma_plugins` — детально

```text
lib/src/
├── registry/
│   ├── plugin_registry.dart        # load(): sdkConstraint/host-гейт, конфликт id = ошибка регистрации;
│   │                               #   unload(): снятие подписок/маршрутов/tools
│   └── compiled_registry.dart      # интерфейс потребления generated registry (registry.g.dart из §6.3)
├── manifest/
│   ├── manifest_loader.dart        # парсинг/валидация против схемы axioma_module_api (нормативной)
│   └── compat_gate.dart            # lane pluginManifestVersion (D34): несовместимость = disabled, не падение
├── activation/
│   ├── activation_store.dart       # ext_plugin / ext_plugin_org (канон §5.2): runtime-гейт per-org
│   └── entitlement_gate.dart       # v1: enabled-флаг; Этап 4: полная entitlement-модель RegHub (ADR-030)
├── permissions/
│   └── enforcement.dart            # deny-by-default: незаявленное в манифесте (entity/event/tool) отклоняется
└── contributions/
    └── dispatcher.dart             # раздача contributes по владельцам: screens/menu→router+ui, fields→data,
                                    #   commands→core, tools→mcp; contribution без handler'а = ошибка активации
Экспорт: PluginRegistry, activation API. Схема манифеста — НЕ здесь (она в module_api).
```

#### 2.4.5 `axioma_data` (критпуть #4) — детально

Владелец механики схемы и единственная точка SQL во всей кодовой базе.

```text
lib/src/
├── db/
│   ├── axioma_database.dart        # композитная Drift-БД: собирается из SchemaModule'ей (§2.5)
│   ├── connection/                 # NativeDatabase(SQLite: WAL, instance-lock, детект сетевой ФС)
│   │                               #   / PgDatabase (drift_postgres; риск R-3 00 §12.1 (быв. V3 R-11) — изолировать здесь)
│   └── dialect/                    # диалект-специфика: generated columns vs expression/GIN-индексы,
│                                   #   BEGIN IMMEDIATE vs advisory lock; ЕДИНСТВЕННОЕ место if(dialect)
├── schema/
│   ├── modules/                    # SchemaModule-контракт + ядровые модули схемы:
│   │   ├── core_schema.dart        #   core_/party_ (organization, user, membership, party, statuses)
│   │   ├── doc_schema.dart         #   doc_ (document, line, draft_entry, attachment)
│   │   ├── ref_schema.dart         #   ref_ (article, direction, exchange_rate)
│   │   ├── sys_schema.dart         #   sys_ (audit_record, license_state)
│   │   ├── ext_schema.dart         #   ext_ (field_def, plugin, plugin_schema_version, plugin_org)
│   │   ├── imp_schema.dart         #   imp_ (batch, row)
│   │   └── api_schema.dart         #   api_ (client, webhook_endpoint, webhook_delivery) — Этап 3, opt-in
│   └── ddl_policy.dart             # запрет runtime-DDL на ядре; политика индексов
├── migrations/
│   ├── migrator.dart               # единая упорядоченная цепочка ядра (lane schemaVersion);
│   │                               #   детерминированный порядок: топология SchemaModule × версия
│   └── plugin_migrator.dart        # независимые forward-only цепочки plg_* (ext_plugin_schema_version)
├── temporal/
│   ├── temporal_repository.dart    # supersede()/asOf() — ЕДИНСТВЕННЫЙ write-path темпоральных таблиц
│   │                               #   (канон §3.8: одна транзакция, non-overlap, superseded_by_id)
│   └── temporal_row.dart
├── repositories/                   # типизированные репозитории ядровых сущностей (реализуют DataAccess
│   └── …                           #   из contracts); org-scope зашивается здесь (I8)
├── ext/
│   ├── ext_field_registry.dart     # реестр ext_field_def; изменение → пересборка aiToolSchemaVersion
│   └── index_generator.dart        # indexed:true → generated column (SQLite) / expression-индекс (PG)
├── tenancy/                        # org-scope guard, RLS-хелперы (PG-профили)
├── projections/
│   └── projection_builder.dart     # каркас disposable-проекций (P5): watermark, rebuild, инвалидация
├── reporting/                      # report-engine = семантический слой (Δ02-6/Фаза 08, канон 08 §2/§4)
│   ├── metric_registry.dart        #   rpt_semantic_model/rpt_metric/rpt_dimension (контент-определения)
│   ├── query_compiler.dart         #   SemanticRequest → SQL; PDP-предикат Authz-грани в WHERE (INV-SEM-2)
│   ├── semantic_query.dart         #   интерфейс SemanticQuery {describe·validate·run} — ЕДИНЫЙ контракт
│   │                               #   human-drill (04 INV-DRILL-1) + MCP-tool (U3); explanation-data
│   └── rollup_builder.dart         #   rpt_rollup — материализованные hot-агрегаты (disposable P5)
└── etl/
    └── mode_migration.dart         # Drift-ETL standalone→local→cloud (M3.10): потабельно, Σд=Σк-сверка
Экспорт: AxiomaDatabase-фабрика, SchemaModule, TemporalRepository, репозитории, ProjectionBuilder,
SemanticQuery (интерфейс report-engine — Δ02-6). Drift-типы наружу НЕ экспортируются (линт: Drift —
только внутри infrastructure-слоёв пакетов схемы); аналитический SQL — только здесь (axioma_no_raw_sql).
```

#### 2.4.6 `axioma_tax` (критпуть #5; модуль №14) — детально

```text
lib/src/
├── domain/                          # ЧИСТЫЙ слой: без БД, без clock, без IO (тривиально property-тестируем)
│   ├── model/                       #   TaxRule, RateSchedule (marginal/switch/split_base), Bracket,
│   │                                #   Jurisdiction, ActivitySet, Applicability (typed-селектор §3.4)
│   ├── calculate.dart               #   calculate({ruleset, facts}) → TaxResult — чистая функция §3.6
│   ├── facts.dart                   #   TaxFacts: суммы, {doc,shipment,payment}-даты, regime_code (Δ02-5; СНО = РФ-значение), статусы, накопители
│   ├── trace.dart                   #   EvaluationTrace: шаги, base/rate/result, legal_ref
│   ├── rounding.dart                #   Rounding Contract per-rule (T5): unit/mode/scope, Decimal→Money
│   └── schedule_eval.dart           #   три типа шкал, непрерывность/монотонность — инварианты
├── application/
│   ├── tax_rule_resolver.dart       #   TaxRuleResolver(date, jurisdiction, regime_code, context) → TaxRuleset:
│   │                                #     каскад юрисдикций по path, specificity score, as-of-knowledge
│   ├── ruleset_cache.dart           #   кэш per (org, date), инвалидация пакетом — NFR p99 <10мс (SP-11)
│   ├── obligation_generator.dart    #   tax_obligation: календарь + перенос по производственному календарю
│   ├── payer_state.dart             #   накопители tax_payer_state: инкремент + идемпотентный rebuild (T6)
│   └── explain_tax_tool.dart        #   MCP-tool 'explain_tax' (Tier 0): рендер trace (регистрируется через ctx.ai)
├── infrastructure/
│   ├── schema/tax_schema.dart       #   SchemaModule: tax_* (rule, schedule, bracket, calculation, calc_step,
│   │                                #     obligation, deadline_rule, payer_state) — канон §8
│   ├── schema/ref_tax_schema.dart   #   ref_jurisdiction, ref_activity_set(+item), ref_index_coefficient,
│   │                                #     ref_legal_source, ref_production_calendar
│   └── repositories/                #   поверх TemporalRepository из axioma_data
└── dev_seed/                        #   T8: иллюстративный мини-контент (УСН/НДС/НДФЛ) с пометкой
                                     #     «не является налоговым контентом»; боевые значения — только .atcp
test/property/                       #   ВЕСЬ набор §9.2 канона: детерминизм, диалект-паритет, replay,
                                     #     шкалы, границы дат, округление, резолвер, non-overlap, накопители
test/golden/                         #   golden-lane: кейсы бит-в-бит SQLite↔PG (блокирующий CI-гейт)
Экспорт: calculate, TaxRuleResolver, TaxFacts/TaxResult/EvaluationTrace, TaxSchemaModule.
ЗАПРЕЩЕНО (линт + ревью): любой налоговый параметр как enum/const в Dart (P1/D25).
```

#### 2.4.7 `axioma_regcontent` (модуль №15)

```text
lib/src/
├── format/        # .atcp: manifest.json-парсер, jsonl-ридеры (rules/dictionaries/golden/provenance)
├── verify/        # TUF-цепочка: root/targets/snapshot/timestamp; freeze/replay-защита
├── validate/      # schema-валидация payload (content_schema_version N-1), dry-run: non-overlap,
│                  #   диапазоны ставок, valid_from ≥ published_at, юрисдикции резолвятся; I11
├── apply/         # транзакционное применение через TemporalRepository; операционные таблицы не блокируются
├── golden/        # прогон golden-кейсов пакета ПОСЛЕ применения → regc_apply_log.golden_passed
├── registry/      # SchemaModule regc_ (package, apply_log) + репозитории
└── channel/       # HTTPS-автозагрузка / импорт файла (air-gap); staleness-баннер (данные для UI)
Экспорт: ContentPackService (verify→validate→apply→golden), RegcSchemaModule. Этап 1 — только
контракты+парсер (RC1–RC3); полная реализация — M3.7.
```

#### 2.4.8 `axioma_finance` (критпуть #6) — детально

```text
lib/src/
├── domain/
│   ├── journal.dart                # JournalEntry (header) + JournalLine (≥2 ноги) — const-объекты без
│   │                               #   сеттеров (ADR-005); Reversal.of() — сторно-нейтральность (I12)
│   ├── account.dart                # Account lineage + AccountVersion (SCD2, early binding §6.1 канона)
│   └── balance.dart                # правила агрегации по замороженным account_version_id
├── application/
│   ├── ledger.dart                 # Ledger.post() — ЕДИНСТВЕННАЯ точка создания проводок: Σд=Σк (I1),
│   │                               #   period-lock (I6), счёт в [opened,closed) (I9), версии не «текущие» (I5)
│   ├── post_simple.dart            # Ledger.postSimple(debit, credit, amount) → 2 ноги (D32; UI не усложняется)
│   ├── vat_facade.dart             # VatCalculator-ФАСАД над TaxRuleResolver+calculate: ни одной налоговой
│   │                               #   константы (DoD Этапа 1); подпись совместима со старыми вызовами
│   ├── period_close.dart           # fin_period_close FSM: soft/hard, reopen — append (F8)
│   └── fx_revaluation.dart         # контракт-заглушка FxRevaluation (F6; реализация v1.1)
├── infrastructure/
│   ├── schema/fin_schema.dart      # SchemaModule fin_: journal_entry, journal_line, account(+version),
│   │                               #   period_close, balance_projection, fx_revaluation
│   ├── repositories/
│   └── projections/balance_projection.dart   # disposable (P5), watermark-инкремент + rebuild
└── sync_adapters/                  # SyncableEntity-адаптеры финансовых сущностей (регистрируются
                                    #   продуктовой сборкой в axioma_sync — см. §8.4)
Экспорт: Ledger, VatCalculator (фасад), period close, FinSchemaModule.
```

#### 2.4.9–2.4.16 Остальные пакеты (кратко)

| Пакет | `lib/src/` | Экспортирует | Заметки |
|:---|:---|:---|:---|
| **`axioma_authz`** (№16, data-слой, вне критпути) | `pdp/` (`can/canBatch/explain/effectiveAbilities` — детерминированный алгоритм 06 §5.2, deny-overrides, тотальность), `policy/` (ABAC-предикаты на AXF-подмножестве — **общий evaluator с `axioma_ui`; размещение shared-пакета — открытый вопрос §8.5**), `roles/` (builtin+custom, delegation `expires_at`, SoD), `rls/` (компилятор PG-RLS из политик — ADR-050, CI-diff-гейт), `audit/` (read-audit obligation), `schema/authz_schema.dart` (SchemaModule `authz_*` — канон 01 §8 / 06 §2.2) | `Authz`(PDP-impl), `AuthzSchemaModule`, role/policy-репозитории | единый PDP (D42/06); зависит только от `data`; потребители (UI composition-gate, command-bus, MCP tier-gate, RLS, read-audit) зовут **грань `Authz`** из `contracts`, не пакет — цикла нет |
| **`axioma_sync`** | `queue/` (sync_outbox/inbox-репозитории, идемпотентность), `protocol/` (envelope, lane syncProtocolVersion, N-1-политика), `registry/` (SyncableEntity-адаптеры; контракт «payload с неизвестным плагином на приёмнике» — E-5), `conflict/` (LWW + история), `transport/` (HTTP/WS-клиент) | SyncEngine, SyncableEntity, SyncSchemaModule | зависит только от data (§8.4); домены подключаются адаптерами на сборке |
| **`axioma_router`** | `registry/` (RouterRegistry impl → go_router), `anchors/` (якоря меню = версионируемый контракт), `guards/` (permission-гейты навигации) | RouterRegistry-фабрика, anchor-каталог | Flutter-пакет. **Ретро-дельта Фазы 04** (`04_…` §9 D-04.8): +intent-based межмодульная навигация (Fiori semantic object+action), отделённая от внутриэкранного роутинга; +capability-gate фильтр в composition engine |
| **`axioma_ui`** | `theme/` (токены, ThemeContract), `catalog/` (~25 семантических виджетов: text/money/quantity/date/ref/enum/table/tabs…), `axf/` (парсер AXF, компилятор → reactive_forms FormGroup, rules-движок на `expressions` c whitelist-контекстом, fallback-рендер unknown-узлов), `slots/` (ExtensionSlot, реестр слотов хост-экранов), `screens/` (form/list/dashboard-шеллы) | ThemeContract, AxfRenderer, ExtensionSlot, каталог виджетов | формат AXF — ADR-028; схемы экранов = данные (`ui_screen_def`), не код. **Ретро-дельта Фазы 04** (`04_…` §9 D-04.7/9): роль = «bounded layout contract / app-shell»; ДВА реестра слотов (shell vs screen, ADR-040); `slots/` += поле `requiredCapability`; каталог виджетов+токен-ролей принадлежит host'у — модулю только выбор виджета + intent-роль (не color/px); host-owned composition engine (ADR-039). **Ретро-дельта Фазы 05** (`05_…` §2.2/§3, ADR-053/054, D43): `theme/` = `tokens/` (DTCG-JSON — source of truth значений) + `generated/` (codegen ColorScheme+`AxTokens`; ручная правка запрещена, CI-diff гейт); `catalog/table|chart|export` — фасады над `adapters/` (дефолт `trina_grid`/`fl_chart`/own CSV; Syncfusion не обязательная зависимость); kit-типы не покидают `axioma_ui` (custom-lint) |
| **`axioma_mcp`** | `server/` (mcp_dart 2.2), `tools/` (ToolRegistry: name+tier+permission+argsSchema обязательны — иначе ошибка загрузки), `audit/` (каждый вызов → sys_audit_record), `schemas/` (генерация из command registry + ext_field_def → lane aiToolSchemaVersion) | McpRegistry-фабрика, AxiomaTool | tools контрибутят модули; mcp = только инфраструктура |
| **`axioma_assistant`** | `orchestration/` (planner/router/executor/verifier/ux-state — диалоговый control-layer, Δ02-7/Фаза 09), `providers/` (адаптеры рос. LLM — ADR-004/012; LLM = инжектируемая capability, не ядро цикла), `tiers/` (enforcement Tier 0–3; Tier 1 → только draft; Tier 2/3 → `ConfirmationPackage`; money-exclusion на всех tier), `contracts/` | Assistant-контракты (Этап 1 — только контракты) | **Ретро-дельта Фазы 09** (`09_…` §2/§11.2 Δ02-7): сублой `orchestration/`; объяснимость из trace (SemanticQuery.explanation ⊕ calculate-trace ⊕ authz.explain, P10 — не из LLM); офлайн L0/L2 ladder; write только через command-bus под PDP инициатора; untrusted-boundary tool/doc-контента (09 §8) |
| **`axioma_fiscal`** | **Δ02-4/D48 — per-страна за адаптером:** `core/` (jurisdiction-agnostic чек: case-поля, `queue/` (fiscal job + uncertain-result recovery — контракт H6), диспетчеризация драйверов) + `adapters/ru_ffd/` (`drivers/` АТОЛ FFI + CI-эмулятор, lane hardwareDriverVersion; `ffd/` модели ФФД 1.2; ОФД; `tax_bridge/` regime_code/ставка чека через TaxRuleResolver — D25/V-10; enum TaxSystem/VatRate НЕ существует) | FiscalService, драйвер-контракт | зависит от tax; fiscalization ≠ e-invoicing |
| **`axioma_receipt`** | `render/` (ESC/POS, esc_pos_utils_plus), `dispatcher/` (printer dispatcher: POS не ждёт печать — D18), `templates/` | ReceiptRenderer, PrintDispatcher | |

### 2.5 SchemaModule: композиция схемы из пакетов

Bounded context владеет своими таблицами (префикс = контекст, канон §1.1), но БД одна.
Механика:

1. `axioma_data` определяет контракт `SchemaModule` (список Drift-таблиц + упорядоченные
   миграционные шаги + опциональный seed + декларируемые индексы).
2. Каждый доменный пакет экспортирует свой SchemaModule (`TaxSchemaModule`, `FinSchemaModule`,
   `AuthzSchemaModule` для `authz_*`…).
3. Продуктовая сборка передаёт список модулей в `AxiomaDatabase.compose([...])`;
   мигратор строит единую цепочку: топологический порядок пакетов (§3.1) × локальная версия модуля;
   итоговая версия схемы — lane `schemaVersion` (одно число, в `versions.yaml`).
4. Плагины (`plg_*`) — **отдельные** forward-only цепочки через `plugin_migrator`
   (реестр `ext_plugin_schema_version`), не входят в schemaVersion ядра.
5. `tools/schema_export` дампит полный DDL (оба диалекта) в артефакт CI — ревью миграций по diff.

Так выполняется D31 (Drift — единственный владелец) без свала всех таблиц в один пакет.

### 2.6 Чек-лист scaffold Фазы 0 (для модели-исполнителя)

| Шаг | Что сгенерировать | Критерий |
|:---|:---|:---|
| 1 | Корень §2.1: pubspec workspace (**16 packages + 5 contracts = 21 публикуемый пакет; итог workspace-членов = 21 + `tools/*` (axioma_lints, dep_graph_check) + `examples/*` — «21 член» ранее не сходился, арифметика исправлена PF-1**) + melos-секция + analysis_options + versions.yaml | `dart pub get` резолвит workspace |
| 2 | 5 пакетов `contracts/` со скелетами §2.2 (интерфейсы-заглушки, пустые схемы; `axioma_dev_sdk` — re-export) | `melos run analyze` зелёный |
| 3 | 16 пакетов `packages/` (вкл. `axioma_authz` — №16) по скелету §2.3 (пустые баррелы, README, test-заглушка) | `melos run test:unit` зелёный на пустых пакетах |
| 4 | `tools/axioma_lints` с линтами §3.2 (минимум: no_double_money, no_raw_sql, no_autoincrement, no_src_import, no_temporal_update) + `tools/dep_graph_check` с матрицей §3.1 | линты ловят нарушения на фикстурах |
| 5 | CLAUDE.md/AGENTS.md: инварианты I1–I12, критпуть, «налоговые параметры не бывают кодом», карта §2 | — |
| 6 | CI-workflows §6.1 (лейны-заглушки golden/compat допустимы как no-op с TODO) | CI зелёный |
| 7 | ADR-раунд #1: файлы ADR-019/020/022/023 (принято) + 013–017 (drafted) + заголовки 024–031 (§9; PF-1: было «024–030» — ADR-031 терялся) в `docs/adr/` | реестр = файлы |

DoD Фазы 0 (мастер-план §8) выполняется этим списком полностью.

---

## 3. Слои и правила зависимостей

### 3.1 Нормативный граф пакетов

```mermaid
flowchart BT
  classDef pub fill:#e8f4e8,stroke:#2a7
  CON["axioma_contracts"]:::pub
  MAPI["axioma_module_api"]:::pub
  DRT["axioma_dev_runtime"]:::pub

  UT["axioma_utils"] --> CON
  EV["axioma_events"] --> UT
  CO["axioma_core"] --> EV
  CO --> MAPI
  PL["axioma_plugins"] --> CO
  PL --> MAPI
  DA["axioma_data"] --> CO
  SY["axioma_sync"] --> DA
  AZ["axioma_authz"] --> DA
  TX["axioma_tax"] --> DA
  RC["axioma_regcontent"] --> TX
  FI["axioma_finance"] --> TX
  RO["axioma_router"] --> CO
  UI["axioma_ui"] --> RO
  UI --> CO
  MC["axioma_mcp"] --> CO
  AS["axioma_assistant"] --> MC
  AS --> DA
  FS["axioma_fiscal"] --> TX
  RE["axioma_receipt"] --> CO
  RE --> DA
  MAPI --> CON
  DRT --> MAPI
```

Таблица разрешённых зависимостей (enforce — `tools/dep_graph_check`, запуск в CI;
транзитивные ниже по графу разрешены автоматически):

| Пакет | Может зависеть от | Слой (ADR-022) |
|:---|:---|:---|
| `axioma_contracts` | — (только 3rd-party: meta, freezed, decimal) | public |
| `axioma_module_api` | contracts | public |
| `axioma_dev_runtime` | contracts, module_api | public |
| `axioma_cli` | contracts, module_api (+3rd-party CLI-утилиты из allowlist) | public (PF-1: строка отсутствовала в графе) |
| `axioma_dev_sdk` | contracts, module_api, dev_runtime, cli — **meta re-export, пиннит версии четырёх** (ADR-032) | public (PF-1: строка отсутствовала в графе) |
| `axioma_utils` | contracts | core |
| `axioma_events` | utils | core |
| `axioma_core` | events, utils, module_api | core |
| `axioma_plugins` | core, module_api | core |
| `axioma_router` | core | core |
| `axioma_data` | core | data |
| `axioma_sync` | data | data |
| `axioma_authz` | data | data (ADR-048/D42; №16) |
| `axioma_tax` | data | tax |
| `axioma_regcontent` | tax, data | tax |
| `axioma_finance` | tax, data | finance |
| `axioma_fiscal` | tax, core | hardware |
| `axioma_receipt` | core, data (P7.4 durable print queue) | hardware |
| `axioma_ui` | router, core | UI/AI |
| `axioma_mcp` | core | UI/AI |
| `axioma_assistant` | mcp, core, data (P7.4 durable pending proposals) | UI/AI |

Критпуть Этапа 1 читается по графу: `utils → events → core → data → tax → finance` ✓ (D24).
`axioma_authz` — параллельная ветвь после `data`, вне критпути (00 §4.2); зависит только от `data`,
а его потребители (core/command-bus, router-guards, ui, mcp) не импортируют пакет, а зовут **грань
`Authz`** из `contracts` — поэтому цикла `core → authz → data → core` НЕТ (тот же приём, что для
`SyncableEntity`, §8.4).
Горизонтальные связи между доменами — только через события (`axioma_events`) или command bus,
никогда прямым импортом (канон Architecture §4). Уточнение позиции `axioma_sync` — §8.4.

### 3.2 Import-правила и custom lints (`tools/axioma_lints`)

| Линт | Правило | Источник |
|:---|:---|:---|
| `implementation_imports` (стандартный) + `axioma_no_src_import` | Импорт `package:axioma_x/src/…` из другого пакета запрещён; только баррелы | A1 §6.3 |
| `axioma_dep_matrix` | pubspec-зависимость вне матрицы §3.1 = ошибка (дублирует dep_graph_check на уровне IDE) | ADR-022 |
| `axioma_no_double_money` | `double` в любом money/rate-контексте = ошибка | ADR-008 / I7 |
| `axioma_no_raw_sql` | `customStatement/customSelect/customUpdate` вне `packages/axioma_data/lib/src/` = ошибка | ADR-006 |
| `axioma_no_autoincrement` | `autoIncrement()` в Drift-таблицах = ошибка; PK — ULID TEXT | D29 / ADR-023 |
| `axioma_no_temporal_update` | `update()/delete()` на таблицах, помеченных `@Temporal` = ошибка (только TemporalRepository) | канон §3.8 |
| `axioma_no_tax_literals` | enum/const со ставками/порогами в `axioma_tax`/`axioma_finance`/`axioma_fiscal` = ошибка (эвристика: числовые const с имёнами `*rate*/*vat*/*threshold*` + запрет enum `VatRate/TaxSystem` по имени) | P1 / D25 |
| `axioma_contracts_isolated` | пакеты `contracts/` не импортируют `packages/` | §2.2 |
| `axioma_no_dynamic_public` | `dynamic` в публичных сигнатурах баррелов = ошибка | API_Standards |
| `axioma_no_flutter_in_domain` | `package:flutter` в `src/domain/` любого пакета = ошибка | §2.3 |

Плюс запреты уровня ревью (не линтуются надёжно): `dart:mirrors` (AOT), сервис-локатор из виджетов,
прямое чтение чужих `plg_*`-таблиц (манифест-контракт `reads:` — enforcement в рантайме PluginRegistry).

### 3.3 Public API surface пакетов

Правило: **баррел = контракт**; всё вне баррела — приватно; dart_apitool диффает баррелы.
Для контрактной группы — строгий SemVer; для пакетов ядра потребители — только наши продукты,
допускается `--ignore-requiredness` и свободный `@experimental`.

| Пакет | Экспортируется | Явно src-private |
|:---|:---|:---|
| contracts | всё (это и есть контракт) | — |
| utils | Ulid, Money-хелперы, Clock, CanonicalJson, логгер | генераторы, внутренние кодеки |
| events | EventBus, EventTypeRegistry, envelope | реализация fan-out |
| core | kernelBootstrap, DeployProfile, CommandBus, providers, Scheduler | context-impl, middleware |
| plugins | PluginRegistry, activation API | enforcement, dispatcher |
| data | AxiomaDatabase.compose, SchemaModule, TemporalRepository, репозитории-интерфейсы, ProjectionBuilder | Drift-таблицы, dialect-слой, миграторы |
| sync | SyncEngine, SyncableEntity (интерфейс — re-export из `contracts`, §8.4) | транспорт, конфликт-резолюция |
| authz | Authz (PDP-impl), AuthzSchemaModule, role/policy-репозитории | RLS-компилятор, evaluator, кэш решений |
| tax | calculate, TaxRuleResolver, TaxFacts/Result/Trace, TaxSchemaModule | внутренности резолвера, кэш |
| regcontent | ContentPackService, RegcSchemaModule | TUF-механика, парсеры |
| finance | Ledger (post/postSimple), VatCalculator-фасад, PeriodClose, FinSchemaModule | схема, проекции |
| router | RouterRegistry, каталог якорей | go_router-обвязка |
| ui | ThemeContract, AxfRenderer, ExtensionSlot, каталог виджетов | компилятор AXF, rules-движок |
| mcp | McpRegistry, AxiomaTool | сервер, аудит |
| assistant | контракты оркестратора, tier-политика | провайдеры LLM |
| fiscal | FiscalService, контракт драйвера | FFI, ФФД-кодеки |
| receipt | ReceiptRenderer, PrintDispatcher | ESC/POS |

### 3.4 Эволюция контрактов

- `dart_apitool` в CI (§6.1): `extract` на каждом релизе → `tools/api_baselines/`; `diff` в PR —
  «declared bump ≥ inferred bump» — блокирующий гейт для `contracts/` и продуктовых SDK.
- Разметка `@experimental` / `@internal` / `@visibleForTesting` / `@Deprecated` обязательна;
  политика удаления: deprecate → ≥1 minor → удаление в major (контракты), extension-точки — ≥2 major.
- Реализуемые потребителями интерфейсы (AxiomaPlugin, драйверы) — только abstract **class**
  c `extends`-эволюцией; `interface`/`implements`-контракты — лишь там, где реализуем только мы.

---

## 4. Продуктовые слои

### 4.1 `aifina_sdk` / `airesto_sdk` — тонкие пакеты-конфигурации (D30)

Содержат ТОЛЬКО конфигурацию: продуктовый код не переопределяет ядро. Структура (идентична обоим):

```text
aifina_sdk/
├── pubspec.yaml                 # ПИННИТ ТОЧНЫЕ версии ядра и контрактов (BoM-авторитет, A1 §3.2)
├── lib/
│   ├── aifina_sdk.dart
│   └── src/
│       ├── modules.dart         # compile-time список SchemaModule'ей и модулей ядра продукта
│       ├── plugins.dart         # список first-party плагинов продукта (регистрация в registry)
│       ├── di.dart              # DI-бандл: List<Override> aifinaOverrides(DeployProfile) —
│       │                        #   подмена реализаций под standalone/local/cloud
│       ├── theme.dart           # тема (ThemeContract axioma_ui)
│       ├── mcp_toolset.dart     # какие MCP-tools включены + tier-политика продукта
│       ├── feature_flags.dart
│       └── deploy/              # профили: standalone.dart / local_server.dart / cloud.dart (D28)
└── test/compat/                 # smoke: сборка против текущего ядра (compat-lane D30 гоняет и в CI ядра)
```

Матрица модулей ядра по продуктам:

| Модуль | aifina_sdk | airesto_sdk | Модуль | aifina_sdk | airesto_sdk |
|:---|:---:|:---:|:---|:---:|:---:|
| utils/events/core/plugins | ✓ | ✓ | finance | ✓ | опц. (не в POS-профиле MVP) |
| data/authz | ✓ | ✓ | router/ui | ✓ | ✓ |
| sync | ✓ (AiResto-sync, mode-migration) | ✓ (LAN-hub) | mcp/assistant | ✓ | ✓ |
| tax | ✓ | ✓ (regime_code/ставка чека) | fiscal | — | ✓ |
| regcontent | ✓ | ✓ | receipt | — | ✓ |

Будущая вертикаль = ещё один такой пакет (`aistroy_sdk`) + вертикальные плагины; ядро не форкается.
Правило продвижения (D30): логика, понадобившаяся 2+ SDK, поднимается в base через ADR-заявку.

### 4.2 Репозиторий `aifina_app` (pub workspace + melos)

```text
aifina_app/
├── pubspec.yaml                     # workspace; ядро — git-deps по тегу sdk-vX.Y.Z (§1.3)
├── packages/
│   ├── aifina_sdk/                  # §4.1
│   ├── aifina_server/               # Serverpod 3 — §5.2
│   ├── aifina_client/               # Flutter: web/mobile/desktop; desktop + DeployProfile.standalone =
│   │   ├── lib/src/features/…      #   один процесс с embedded-ядром и SQLite (M3.9)
│   │   └── lib/src/bootstrap/       #   выбор профиля, ProviderScope(overrides: aifinaOverrides(profile))
│   ├── aifina_shared/               # генерируемый Serverpod-клиент + client-server DTO (typed RPC)
│   └── aifina_plugins/
│       ├── plg_recurring/           # структура плагина — §4.4
│       └── plg_…/
├── installers/                      # M3.9: deb/rpm/msi, instance-lock, SQLCipher, VACUUM INTO-бэкап
├── bundles/                         # bundle.yaml per сборка (§6.3): набор плагинов + профиль
└── tools/ · docs/
```

### 4.3 Репозиторий `airesto_app`

```text
airesto_app/
├── packages/
│   ├── airesto_sdk/                 # §4.1 (+ POS-профили, station hardware profiles — P4/H5)
│   ├── airesto_server/              # Shelf local hub — §5.4 (authority node D17)
│   ├── airesto_pos/                 # Flutter Linux/Android POS
│   ├── airesto_kds/                 # кухонный дисплей
│   └── airesto_plugins/plg_…/
├── bundles/ · installers/           # образ POS + staged OTA (Release_and_Distribution §3)
└── tools/ · docs/
```

### 4.4 Пакет плагина (единый формат — и наших, и сторонних)

```text
plg_<name>/                          # например plg_salary; package name: <product>_plugin_<name>
├── pubspec.yaml                     # deps: ТОЛЬКО axioma_contracts + axioma_module_api (+3rd-party
│                                    #   из allowlist RegHub). Для сторонних ядро недоступно физически.
├── manifest.yaml                    # нормативная схема axioma_module_api (ADR-025): plugin_key, host,
│                                    #   permissions{entities, reads:[…], events, tools, network},
│                                    #   contributes{screens, menu, slots, fields, commands, reports…}
├── lib/
│   ├── plg_<name>.dart              # export: единственный класс Plugin implements/extends AxiomaPlugin
│   └── src/{domain,application}/    # логика против AxiomaContext; своих Drift-таблиц НЕТ в types ядра —
│                                    #   plg_-таблицы декларируются в manifest.schema + миграции jsonl/dart
├── axf/                             # AXF-схемы экранов (данные, не код — A3 §6)
├── migrations/                      # forward-only цепочка plg_ (plugin_migrator)
└── test/                            # на axioma_dev_runtime: FakeAxiomaContext + PluginContractTests
```

Наши first-party плагины разрабатываются в том же формате (dogfooding контрактов): если контрактов
не хватило нашему плагину — их не хватит и стороннему.

---

## 5. Серверная архитектура

### 5.1 Два серверных контура + standalone, один сервисный слой (D28)

```mermaid
flowchart LR
  subgraph CLOUD["AiFina cloud (Serverpod 3)"]
    EP["Endpoints (typed RPC)<br/>для first-party клиентов"]
    REL["Relic routes /api/v1/**<br/>REST для интеграций"]
  end
  subgraph LOCAL["AiResto local (Shelf)"]
    SR["shelf_router /api/v1/**<br/>тот же контракт"]
    WS["WebSocket/gRPC LAN"]
  end
  SVC["Domain services ядра<br/>(AxiomaContext → Drift)<br/>ОДИН слой, оба контура"]
  EP --> SVC
  REL --> SVC
  SR --> SVC
  WS --> SVC
  SVC --> DB[("PG (cloud/local)<br/>SQLite (standalone/local)")]
```

Инвариант (A4 §2.2): endpoints и REST-роуты — **тонкие**; вся логика — в сервисах SDK, иначе
контракты разъезжаются. Standalone AiFina — тот же сервисный слой in-process, без HTTP вообще.

### 5.2 `aifina_server` (Serverpod 3, линия 3.4.x за адаптером)

```text
aifina_server/
├── config/ (generator.yaml, passwords via secret volume — не в образ)
├── lib/src/
│   ├── endpoints/                   # first-party RPC: ПЛОСКИЕ endpoint-классы по доменам
│   │   ├── documents_endpoint.dart  #   (finance_, documents_, reports_, sync_…) — §8.2
│   │   └── …                        #   каждый метод = вызов command bus / domain service
│   ├── api_v1/                      # Relic-роуты публичного REST (§5.5): тонкие адаптеры
│   │   └── … (за собственным тонким слоем: Relic молод — A4 §1.6)
│   ├── auth/                        # serverpod_auth_core: JWT+scopes; наш issuer:
│   │   ├── integration_clients.dart #   api_client (hashed secret, allowedScopes) → issueToken
│   │   └── scopes.dart              #   'tenant:{orgId}:{resource}.{action}', 'module:{id}:*'
│   ├── webhooks/                    # delivery engine поверх future calls (таймер) + своя state machine
│   ├── bootstrap.dart               # ProviderContainer(overrides: aifinaOverrides(cloud)) + kernelBootstrap
│   └── models/                      # YAML-модели Serverpod: ТОЛЬКО его внутренние нужды;
│                                    #   любая модель над нашими таблицами: managedMigration: false
├── migrations/                      # ТОЛЬКО внутренние таблицы Serverpod (см. 5.3)
└── deploy/ (Dockerfile multi-stage: generate → AOT; роли monolith/maintenance/serverless)
```

Serverpod-модули (механизм `--template module`) — для серверных половин **плагинов** (namespace
`client.modules.<nickname>.*`, таблицы с префиксом plg_) — см. §8.2.

### 5.3 Владение схемой: подтверждено (V4 #12) — норматив

| Факт | Статус | Следствие |
|:---|:---|:---|
| Миграции Serverpod применяются только с `--apply-migrations` | ✅ подтверждено docs 3.3 (V4, прицельная перепроверка после ложного опровержения) | app-контейнеры стартуют без флага — схему не трогают никогда |
| Per-table `managedMigration: false` — официальный опт-аут | ✅ подтверждено | любые Serverpod-модели над нашими таблицами — только с этим флагом |
| Внутренние таблицы Serverpod обязательны (sessions/auth, future calls, storage, health) | ⚠️ нюанс | выделенная PG-схема **`serverpod_internal`**; мигрируется его maintenance-job'ом в CD (`--role maintenance --apply-migrations`), отдельным deployment'ом |
| Repair-миграции пытаются удалять «чужие» таблицы | ⚠️ нюанс (V4) | repair — только вручную, с ревью SQL; в runbook (Этап 3) |

**Порядок деплоя (норматив, в CD):** (1) Drift-миграции Axioma → (2) maintenance-job Serverpod
(serverpod_internal) → (3) rollout app-подов. Формулировка мастер-плана «`enableMigrations: false`»
уточняется до фактической механики выше — правка формулировки D31/ADR-020 при ADR-раунде, суть решения
(«два владельца схемы запрещены») не меняется.

### 5.4 `airesto_server` (Shelf; authority node ресторана)

```text
airesto_server/lib/src/
├── main.dart                        # AOT-бинарь; systemd-unit; kernelBootstrap(localServer)
├── http/                            # shelf_router: /api/v1 (паритетный сабсет контракта §5.5),
│                                    #   LAN-auth (JWT local), device trust (H3)
├── realtime/                        # WebSocket: KDS/POS-подписки; печать через dispatcher
├── sidecars/                        # supervisor subprocess+gRPC: драйверы ККТ/принтеров (R6 §1.2c)
├── scheduler/                       # Shelf-планировщик (Scheduler-абстракция core)
└── sync/                            # маршрутизация SyncQueue точка↔облако (переживает оффлайн)
```

Общий доменный код между контурами = сами пакеты ядра: оба сервера — это «kernelBootstrap + транспорт».
Никакого серверного кода в ядре, никакой доменной логики в серверах.

### 5.5 Публичное REST API v1 (из A4, норматив)

| Аспект | Решение |
|:---|:---|
| Контракт | **OpenAPI 3.1 — source of truth**: `docs/api/public_v1/openapi.yaml` в репо ядра; из него — DTO в `axioma_contracts` (генерация), docs, contract-тесты. serverpod_openapi/swagger — НЕ основа |
| Транспорт | cloud: Relic-роуты `/api/v1/**`; local: shelf_router — один контракт, два адаптера |
| Версионирование | path-based `/api/v1`; изменения только аддитивные; preview — заголовок `X-Api-Preview`; deprecation ≥6–12 мес + `X-Deprecation-Notice` |
| Ошибки | RFC 9457 problem details + trace id; конверт `{data, meta, errors[]}` (API_Standards) |
| Auth | API keys per-integration per-tenant (hashed, scoped, ротация) → обмен на короткоживущий JWT (issuer поверх serverpod_auth_core token manager); scopes `tenant:{orgId}:{resource}.{action}` + `module:{id}:*`; OAuth2 CC — v1.1 |
| Идемпотентность | заголовок `Idempotency-Key` обязателен на мутациях финансовых документов (маппится на `fin_journal_entry.idempotency_key`) |
| Rate limiting | token bucket per key + per tenant, in-app middleware (Redis в cloud, память в local); без выделенного gateway до второго независимого публичного сервиса |
| Tenant-контекст | явный, из claims токена; скрытого «current tenant» для third-party нет |

### 5.6 Webhooks (Standard Webhooks 1.0 — принять дословно; V4 #18)

- Заголовки `webhook-id`/`-timestamp`/`-signature`; HMAC-SHA256 над `msg_id.timestamp.payload`;
  ротация — список версионированных подписей; секреты `whsec_`, constant-time compare (`axioma_utils/crypto`).
- Payload — **thin** (id + минимум), детали — через API (меньше утечек в финансовой системе).
- Механика доставки: таблицы `api_webhook_endpoint` / `api_webhook_delivery`
  (SchemaModule `api_schema`, Этап 3); future calls — только таймер; retry/backoff/DLQ/auto-disable —
  наша state machine; admin-replay из DLQ.
- Каталог событий генерится из `EventTypeRegistry` (`axioma_events`) — один источник для шины,
  webhooks и MCP.
- Режимы: cloud — полноценно; local server — только исходящие при онлайне (очередь переживает
  оффлайн); standalone — нет (события уходят через sync в облако).

---

## 6. Сборочные конвейеры

### 6.1 CI ядра (стадии; всё до publish — на каждый PR, selective по `melos --diff`)

| # | Лейн | Содержание | Гейт |
|:--|:---|:---|:---|
| 1 | `lint` | format check → analyze (very_good_analysis 10.2) → custom_lint (§3.2) → dep_graph_check | блокирующий |
| 2 | `test:unit` | unit + property-тесты (domain-слои; §9.2 канона для tax) | блокирующий |
| 3 | `test:matrix` | интеграционные на **SQLite и PG** (services: postgres); TemporalRepository, миграции, ext-индексы | блокирующий |
| 4 | `golden:tax` | golden-кейсы налогового движка: результат **бит-в-бит SQLite↔PG** | **блокирующий** (DoD Этапа 1) |
| 5 | `compat` | сборка `aifina_sdk`/`airesto_sdk` (по тегу их последнего релиза) против текущего ядра + их smoke (матрица «SDK × продуктовый слой», D30) | блокирующий на release-ветке |
| 6 | `api:diff` | dart_apitool против `tools/api_baselines`: contracts — строгий; ядро — `--ignore-requiredness` | блокирующий для contracts |
| 7 | `contract:plugin` | `examples/example_plugin` собирается и проходит PluginContractTests на dev_runtime | блокирующий |
| 8 | `schema:export` | дамп DDL обоих диалектов → артефакт; diff к базовой ветке в комментарий PR | информирующий |

### 6.2 Релиз ядра и экспорт контрактов

По тегу `sdk-vX.Y.Z`: полный CI → `melos version` уже проставил версии/CHANGELOG (conventional
commits; contracts — linked) → Copybara-экспорт `contracts/` в `axioma_sdk_public` (squash) →
`dart pub publish` пяти контрактных пакетов (pub.dev + реестр RegHub) → генерация compat-строки
(«aifina_sdk A.B ↔ модули X..Y») в release notes → обновление `tools/api_baselines`.

### 6.3 Battery-included: кто и где собирает клиентские бандлы

Модель (A2 §9: «1С-merge, перенесённый в compile-time»; A4 §4.2: standard-образы per plan):

1. **Декларация**: `bundles/<name>/bundle.yaml` в продукт-репо — профиль деплоя + список плагинов
   (наши — path/git; сторонние — подписанные артефакты RegHub c pin по хэшу).
2. **Генерация**: `tools/assembly/registry_gen.dart` → `registry.g.dart` (compile-time список
   `AxiomaPlugin`-инстансов + SchemaModule'ей плагинов) — динамической загрузки нет (R6/D20).
3. **Сборка**: CI продукта (v1 — GitHub Actions продукт-репо; Этап 4 — конвейер RegHub):
   verify подписей сторонних артефактов → компиляция server-образа и клиентских бинарей →
   подпись сборки → публикация.
4. **Раскладка cloud**: небольшой набор **standard-образов per plan** (все модули плана в сборке;
   включение per-org — `ext_plugin_org.enabled`), НЕ per-tenant (анти-Odoo.sh); кастомная
   per-tenant сборка — платная enterprise-опция.
5. **Раскладка standalone/on-prem**: инсталлятор = конкретный bundle; новый плагин у клиента =
   обновление приложения (AiFina Architecture §6 — подтверждается).
6. Sandbox-канал вне пересборки: только **script-тип** (dart_eval EVC, узкий биндинг, бюджеты,
   вне налогового контура — A4 §4.3/канон §10.2C) и **данные/DSL** (AXF, правила).

### 6.4 Версионирование

- **SemVer per-package** + `melos version`; продуктовый SDK = BoM (пиннит точные версии).
- **Version lanes (D34)** — файл `versions.yaml` в корне ядра: `sdkVersion, schemaVersion,
  syncProtocolVersion, pluginManifestVersion, aiToolSchemaVersion, hardwareDriverVersion,
  installerVersion, contentPackVersion`; каждый lane — отдельный gate (реализации гейтов:
  plugins/compat_gate, sync/protocol, regcontent/validate, data/migrator…).
- **Матрица ADR-009** генерится из workspace-графа при релизе (практика Firebase) в
  `docs/compat_matrix.md` + machine-readable JSON для installer'а/OTA.
- N-1-политики: sync-протокол (облако принимает N−1), контент-пакеты (SDK принимает мажор схемы
  контента N и N−1), манифест плагинов (несовместимость ⇒ disabled, не падение).

---

## 7. Конвенции кода

### 7.1 Нейминг

- Пакеты: `axioma_<module>`; плагины: package `<product>_plugin_<name>`, `plugin_key`/таблицы — `plg_<name>`.
- Таблицы: `<context>_<entity>` (префикс = bounded context, канон §1.1); Drift-классы `TaxRuleTable` → row `TaxRuleRow`.
- Команды: `<Domain><Verb>Command` (`DocumentPostCommand`), id в contributions — `<plugin_key>.<localId>`.
- Запрещены имена-шум: `Manager`, `Helper`, `Util(s)` в доменных классах; `Service` — только application-слой.
- События: dot-иерархия строк `'document.posted'`, константы в реестре событий, не magic strings по коду.
- Файлы: snake_case, один публичный класс на файл в domain; barrel — только корневой `axioma_<name>.dart` (внутренних barrel'ов в `src/` нет — dart_apitool и tree-shaking дружелюбнее).

### 7.2 Файловая организация

Скелет §2.3 обязателен. `src/domain` — без Flutter/Drift/IO (линт §3.2); `src/application` —
Result-граница + провайдеры; `src/infrastructure` — Drift/FFI/транспорт. Тестовые дублёры живут
в пакете-владельце контракта (`testing/`-подпапка src, экспорт через `axioma_<name>.dart` show —
или в dev_runtime, если контракт публичный).

### 7.3 Error handling (решение)

**Гибрид: typed Result для бизнес-исходов, исключения для багов и инфраструктуры.**

| Класс ситуации | Механизм | Примеры |
|:---|:---|:---|
| Ожидаемый бизнес-отказ (вызывающий обязан обработать) | `Result<T>` c sealed `Failure`-таксономией из `axioma_contracts`: `ValidationFailure`, `PermissionFailure`, `PeriodClosedFailure`, `ConflictFailure`, `ContentPackRejected`, `PluginIncompatible`, `NotFoundFailure` | `Ledger.post()`, command handlers, `ContentPackService.apply()` |
| Нарушение инварианта (баг — «не должно случиться») | `InvariantViolation extends Error` — бросать, не ловить; падение процесса лучше тихой порчи финансовых данных | Σд≠Σк после всех проверок; пересечение темпоральных интервалов |
| Инфраструктурный сбой | исключение внутри infrastructure; на границе application маппится в `InfraFailure` (retryable-флаг) | обрыв PG, файл занят |
| Ошибка программиста (контракт API) | `ArgumentError`/`StateError` — бросать | отрицательный Money в конструкторе |

Правила: публичные методы application-слоя возвращают `Future<Result<T>>`; `catch (e)` без типа
запрещён (лечится линтом `avoid_catches_without_on_clauses`); Failure несёт машинный `code`
(стабильный, попадает в RFC 9457-ответ REST и в MCP-ошибки — одна таксономия на все поверхности).

### 7.4 DI: Riverpod 3 (единственный механизм; get_it не используется)

- Провайдеры модуля — `src/application/di/providers.dart`, экспортируются баррелом; зависимости
  только через `ref.watch`, никаких глобальных синглтонов.
- Продуктовая сборка = `List<Override>` из `<product>_sdk/di.dart` (per DeployProfile);
  тесты — точечные overrides + `axioma_dev_runtime`.
- Серверы/standalone без Flutter — один `ProviderContainer` на процесс (`bootstrap_container.dart`);
  per-request scope не плодим (сервисы stateless, org-scope — параметр Session/контекста).
- Виджеты не тянут инфраструктуру напрямую: UI → провайдер application-сервиса → домен.

### 7.5 Модели

- Значимые типы/DTO/события/Failure — **freezed 3.2.5** (sealed unions приветствуются).
- Drift-row классы — генерат Drift; **не** носятся выше infrastructure: мапперы row↔domain в
  infrastructure пакета-владельца.
- JSON: `json_serializable` только в contracts/DTO; канонизация — `CanonicalJson` (хэши, подписи).
- Деньги/ставки: `Money`/`*_nano` типы всюду; преобразование Decimal→Money — только через
  Rounding Contract (`axioma_tax/domain/rounding.dart`).

### 7.6 Документация

- Dartdoc обязателен на каждый экспортируемый символ contracts/ и продуктовых SDK: 1 строка
  назначения + пример использования + `@see` на ADR/канон-раздел.
- Пакеты ядра: dartdoc на баррел-экспорты; `///` c «зачем», не «что» (writing-style канон).
- README пакета: 1 экран (ответственность, слой, публичная поверхность, что запрещено).
- ADR — в `docs/adr/`, файлы = реестр; шаблон MADR-lite (Context/Decision/Consequences/Status).

### 7.7 Шаблон нового модуля/плагина

`axioma create module plg_<name>` генерирует структуру §4.4 + чек-лист в PR-шаблоне:

1. `manifest.yaml` валиден (ADR-025), permissions минимальны, `reads:` явные.
2. SchemaModule/миграции plg_ — forward-only; ext-поля задекларированы в contributions.fields.
3. Провайдеры + регистрация в register(ctx); contribution ↔ handler 1:1.
4. Тесты: PluginContractTests зелёные на dev_runtime; свои unit ≥ домен.
5. AXF-схемы экранов проходят валидатор; нет UI вне слотов/каталога.
6. dartdoc публичной поверхности; CHANGELOG-запись (conventional commits).

Новый модуль **ядра** (редкое событие, ADR-обязательное): скелет §2.3 + строка в матрице §3.1 +
SchemaModule + запись в CLAUDE.md/AGENTS.md.

---

## 8. Обсуждение — развилки

### 8.1 Организация продуктовых репо: monorepo per product vs альтернативы

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Супер-монорепо (ядро + оба продукта в `axioma_erp_sdk`) | атомарные изменения ядро+продукт; один CI; workspace без git-deps; удобно solo+AI | ломает D2 (Multi-Repo, ADR-002); смешивает release train ядра и продуктов; клон/CI тяжелеют; при найме подрядчика на продукт придётся выдать всё |
| B. **Монорепо per product** (`aifina_app`, `airesto_app` — workspace из sdk+server+client+plugins), ядро отдельно — **рекомендация** | соответствует D2 и v3 §4.3; продукт атомарен внутри себя (server+client+shared меняются вместе); граница ядра = git-tag — дисциплина версий (BoM) появляется рано, а не «потом» | межрепный стык ядро↔продукт: несинхронные изменения требуют релиза тега ядра (митигируется: до Этапа 3 допустим `ref: main` в dev-ветках, теги — для main) |
| C. Polyrepo per component (aifina_server, aifina_client — отдельные репо) | независимые команды/CD | у нас нет независимых команд; DTO/контракты клиент-сервер рвутся; максимум git-оверхеда |

**Рекомендация: B.** Пересмотр в сторону A только если git-deps-трение станет измеримо доминировать
в итерациях IT-8/IT-10 (стоп-правило: >20% PR продуктов требуют парного PR ядра).

### 8.2 Serverpod modules vs плоские endpoints

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Всё — Serverpod modules (и first-party домены) | namespace-изоляция, «модульно» | модуль = пара `_server`/`_client`-пакетов + generate-цикл на каждый домен; наши домены и так изолированы пакетами SDK; YAML-модели Serverpod дублируют наши DTO |
| B. Всё — плоские endpoints | минимум церемоний | серверные половины плагинов теряют namespace/клиент-генерацию; коллизии имён с ростом маркетплейса |
| C. **Гибрид** — рекомендация: first-party = плоские endpoint-классы по доменам (тонкие, зовут command bus); **плагины с серверной половиной = Serverpod modules** (namespace `client.modules.<plugin>.*`, префикс таблиц plg_, `managedMigration: false`) | каждой задаче свой инструмент; совпадает с A4 §1.1 («modules = ровно наша battery-included модель») | два стиля в одном сервере (митигируется: генератор шаблона плагина выдаёт module-скелет автоматически) |

**Рекомендация: C.** Зафиксировать в ADR-027 вместе с типами серверных расширений (A4 §4.4).

### 8.3 Где живёт публичный developer SDK

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Только pub.dev + публичное GitHub-зеркало | максимальный DX (docs, semver, zero-auth), бесплатный CDN, доверие | публикация необратима (unpublish ограничен); зависимость от Google-инфраструктуры (низкий риск: чтение публичное) |
| B. Только реестр RegHub | полный контроль, отзывность, единый канал с модулями | трение для разработчика (token, PUB_HOSTED_URL) до того, как он что-то нам дал; хуже discoverability |
| C. **Dual: pub.dev — primary DX-канал, реестр RegHub — обязательный дубль** — рекомендация | DX + санкционная/операционная страховка (A1: свой реестр всё равно строится для приёма модулей); RegHub-реестр сразу получает боевой трафик | двойная публикация (автоматизируется в §6.2 одним шагом) |

**Рекомендация: C.** Зеркало-репо `axioma_sdk_public` — единая точка issues/докметации; исходники
контрактов там read-only (PR не принимаются, contributions — через RegHub-процесс).

### 8.4 Позиция `axioma_sync`: generic data-слой vs finance-aware

Граф v3 §4.2 рисует ребро `finance → sync`, а слои D30 помещают sync в data-слой — ниже finance.
Развилка: (а) sync зависит от finance (знает финансовые payload'ы) — тогда sync выше finance и
критпуть искажается; (б) **sync зависит только от data**, доменные сущности подключаются
`SyncableEntity`-адаптерами, которые экспортирует пакет-владелец домена (`finance/sync_adapters/`),
а связывает продуктовая сборка (`<product>_sdk/modules.dart`) — рекомендация. Плюсы (б): слой D30
соблюдён; sync переиспользуем для плагинных данных (E-5) без роста зависимостей; finance не знает
про транспорт. Минус: адаптеры finance физически лежат в пакете finance, но тип `SyncableEntity` —
из sync ⇒ finance получает dev-зависимость на sync-интерфейс. Решение минусу: интерфейс
`SyncableEntity` поднимается в `axioma_contracts` (он и так нужен сторонним плагинам). **Принять (б)**;
поправить стрелку в v3 §4.2 при ADR-раунде (правка косметическая, критпуть не меняется).

### 8.5 Размещение общего AXF-предикат-evaluator (решено — RV-3 F2)

**Решение P1.10 / ERP-IMPL D41 / ADR-097: вариант B.** Общий AST/evaluator
AXF-подмножества — `axioma_utils/src/expr/`, без UI, PDP, policy vocabulary и I/O.
UI/authz используют единственную реализацию по существующему направлению зависимостей.
Contracts не импортирует и не реэкспортирует utils; 16 core + 5 contracts.
Реализация — P5.5, не P4.1. Ниже сохранены основания выбора и отвергнутые варианты.

06 §4.4 требует, чтобы evaluator AXF-подмножества (тот же компонент, что валидатор форм
`axioma_ui`) исполнял ABAC-предикаты **внутри `axioma_authz`**. Но `axioma_authz` — data-слой,
`axioma_ui` — слой UI/AI (выше по графу §3.1): `authz → ui` невозможно без инверсии слоёв и цикла,
а дублирование evaluator'а нарушает D42 («один язык политик, запрет дублирования логики прав»).
Развилка размещения общего evaluator:

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Новый пакет `axioma_expr` на core-слое (ниже data и ui) | оба (`ui`, `authz`) зависят вниз; чистый слой | +1 пакет (станет 17) — правит счётчики §2.1/§2.6/00 Фаза 0.3 |
| B. В `axioma_utils` (уже core-слой, ре-экспорт из contracts) | без нового пакета | «expression-движок» тяжеловат для utils; размывает ответственность |
| C. Интерфейс evaluator в `axioma_contracts` + реализация в utils | contracts-чистота (только контракт) + impl ниже | две сущности на одну способность |

06 §4.4 формулирует «shared-пакет **уровня contracts**», что буквально = zero-logic (§2.2) и
для evaluator'а с логикой не подходит. Формулировка уточнена ADR-097: приватная реализация
в utils, публичные contracts остаются без неё. `axioma_authz` и `axioma_ui` НЕ реализуют
evaluator дважды. Итог раунда #2 — 16 core, новый пакет не требуется.

---

## 9. Проекты ADR-024+ (кратко; принять ADR-раундом #2, Фаза 0/IT-0+)

| ADR | Решение (одной строкой) | Основание |
|:---|:---|:---|
| **ADR-024 Contract-First Public SDK** | Ядро не дистрибуцируется ни в каком виде; публичны только `axioma_contracts`/`module_api`/`dev_runtime`/`cli` (Apache-2.0); сборка сторонних модулей с ядром — только в CI RegHub; contracts/ изолированы линтом; подписи кода (Sigstore/RegHub) и контента (TUF/RegCloud) раздельны | A1 §2/§5/§6; V4 #4; A5 e.2-1/-4 — **ключевой ADR фазы 2** |
| **ADR-025 Plugin Manifest Schema v1** | Единая нормативная схема манифеста в `axioma_module_api` (плагин-контракт + contributes-каталог + permissions); lane `pluginManifestVersion` версионирует её; RegHub `module.yaml` = надмножество (marketplace-метаданные); три старых формата — superseded | A5 C-6; A3 §4 |
| **ADR-026 Public API v1** | REST `/api/v1` на Relic/shelf поверх одного сервисного слоя; OpenAPI 3.1 — source of truth; API keys→JWT + scopes; Standard Webhooks 1.0; Idempotency-Key; RFC 9457 | A4 §2–3, §6.2 |
| **ADR-027 Server Extension Types** | Три официальных типа v1: compiled module (осн.; Serverpod module для плагинов — §8.2C) / external service / script (dart_eval, вне налогового контура); cloud — standard-образы per plan; WASM — R&D-триггер | A4 §4; A2 §9.2 |
| **ADR-028 AXF Format v1** | 6 примитивов (screen/field/section/table/action/rule), YAML→JSON канон, `expressions`-evaluator c whitelist, merge EntitySchema→ext_field_def→AXF→user-оверлей, fallback, schemaVersion; хранение `ui_screen_def` | A3 §3.6, §5–6 |
| **ADR-029 Repo Topology & Release Train** | Реестр репо §1.1; монорепо per product (§8.1B); git-deps по тегам → реестр RegHub; Copybara-экспорт; месячный train продуктовых SDK (BoM); dual-publish контрактов (§8.3C). **Амендмент (03 §10/RV-4, внесён RV-8):** `contracts/` = 5 пакетов (+meta `axioma_dev_sdk`, ADR-032); 21 публикуемый пакет (16+5), workspace-членов больше — tools/examples (PF-1) | A1 §3–4, §6 |
| **ADR-030 Module Entitlement** | v1: runtime-гейт = `ext_plugin_org.enabled`; Этап 4: entitlement-модель RegHub (tenant_module_entitlement, config, usage, settlement) маппится на этот гейт; offline/boxed-отзыв — grace + read-only по аналогии ADR-018 | A4 §5; A5 e.2-3 |
| **ADR-031 Error Handling Policy** | Result/Failure-таксономия §7.3 как контракт (единые codes для REST/MCP/UI) | §7.3 |

Правки существующего канона при том же раунде: Architecture_AxiomaErpSdk §3 (barrel-монолит →
16 пакетов, C-1/C-2), Architecture_AiFina §2/§5–6 (раскладка репо, marketplace = витрина RegHub,
C-5/C-8), формулировка D31 (уточнение §5.3), стрелка sync в v3 §4.2 (§8.4).
**Интеграция Фазы 06 (RV-3):** §3.1-граф += `axioma_authz` (data-слой) + грань `Authz` в
`contracts` (06 §5.1); `axioma_core` перестаёт владеть моделью прав (PEP, зовёт грань — §2.4.3);
единый PDP — только `axioma_authz` (D42). Размещение общего AXF-evaluator — §8.5 / ADR-097 (utils, ERP-IMPL D41).

---

## 10. Провенанс

| Раздел | Основные источники |
|:---|:---|
| §1 Топология, лицензии, release train | A1 §1 (реестры, санкционный фильтр), §2 (contract-first — фундамент), §3 (BoM/Firebase/Flutter), §4 (Copybara, melos), §5 (Sentry/Elastic-паттерн лицензий); V4 #1–6 (подтверждения); v3 D2/D30/ADR-009 |
| §2 Монорепо, пакеты | v3 §4 (16 модулей вкл. `axioma_authz` №16, критпуть), §6 (стек-локфайл), §8 Фаза 0; `01_…` §3 (tax), §4 (regcontent), §5 (ext/плагины), §8 (перечень таблиц); A5 (a) (слои, AxiomaContext, C-1); A3 §4.2/§6 (contributions, AXF); R6 §2.2 (registry+manifest) |
| §3 Слои/линты/поверхности | v3 D6/D8/D25/D29/D31 (запреты — канон); A1 §3.3 (dart_apitool, аннотации, extends-правило); A5 (a.3) (граница публичного API — дыра, закрыта §3.3) |
| §4 Продуктовые слои | v3 D28/D30, §4.3, §5; A5 C-3/C-5; R6 §3 (standalone), §5 (RustDesk/AppFlowy) |
| §5 Сервер | A4 §1 (Serverpod modules, auth, future calls, миграции — V4 #12/#13 подтверждены), §2 (REST-топология), §3 (Standard Webhooks — V4 #18), §5 (entitlement); R6 §4 (Shelf) |
| §6 CI/сборки | v3 §8 Фаза 0 (0.5–0.7); A1 §3–4 (api-diff, release train, экспорт); A2 §9 (battery-included = compile-time merge; VS Code-пайплайн подписи), A4 §4.2 (standard-образы per plan, анти-Odoo.sh) |
| §7 Конвенции | API_Standards (через A5 d.1); канон vault (writing-style, naming); ADR-008; A3 §6 (AXF-данные) |
| §8–9 Развилки/ADR | A5 §e (противоречия C-1..C-8, развилки e.2-1..8 — все получили решение или ADR-проект); A1 §6.2; A2 §9.2; A4 §6.2 |

> Все внешние технические факты, на которых стоят решения (source-centric Dart, managedMigration,
> melos 7/workspaces, dart_apitool, Standard Webhooks, dart_eval-ниша), верифицированы
> адверсариально в `research/V4_phase2_verification.md` (2026-07-07). Непроверенное в источниках
> помечено там же ([UNVERIFIED]: NORA-реестр, лимиты OnePub Pro, версия flutter_duit) — ни одно
> не является несущим для настоящего документа.

---

*Создан 2026-07-07 (Фаза 2 дизайн-программы). Следующий шаг: ADR-раунд (§9) → scaffold Фазы 0
по чек-листу §2.6 → спайки SP-1..SP-11.*
