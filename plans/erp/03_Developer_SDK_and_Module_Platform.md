---
title: "03 — Developer SDK и платформа сторонних модулей Axioma"
project: Axioma (AxiomaErpSdk / AiFina / AiResto / RegHub)
type: design-spec
status: reviewed (RV-4 2026-07-07 — правки внесены: 4 high / 8 med / 6 low; RV-8 2026-07-07 — contracts 4→5 донесено до 02/00, module∩PDP → 06 §6.6)
created: 2026-07-07
inputs: [00_MASTER_PLAN_V3, 01_Data_Model_and_Tax_Engine, 02_Codebase_Architecture, A1_dart_distribution, A2_marketplace_precedents, A3_declarative_ui, A4_cloud_api, A5_vault_canon_phase2, V4_phase2_verification, R6_flutter_extensibility]
tags: [axioma, developer-platform, sdk, modules, marketplace, reghub, axf, manifest, monetization]
---

# 03. Developer SDK и платформа сторонних модулей

> **Назначение.** Самодостаточная спецификация developer-платформы Axioma: что получает
> сторонний разработчик, как устроен модуль, какие точки расширения существуют, как модуль
> проходит RegHub-конвейер и как разработчик зарабатывает. По этому документу разработчик
> (и «простая модель»-исполнитель) должен понять **весь путь «идея модуля → деньги»**.
>
> **Место в каноне.** Подчиняется `00_MASTER_PLAN_V3.md` (D15 battery-included, D20 no-remote-code,
> D30 иерархия SDK, D33/D34 расширяемость и version lanes) и `02_Codebase_Architecture.md`
> (топология репо §1, contracts/ §2.2, формат пакета плагина §4.4, серверные контуры §5,
> сборочные конвейеры §6, ADR-024..031). Решения 02 здесь **канонизируются и детализируются,
> не пересматриваются**. Схемная база — `01_Data_Model_and_Tax_Engine.md` (§4 `.atcp` как
> прецедент подписанной дистрибуции, §5 `ext_field_def`/`plg_*`).
>
> **Ключевое решение документа** (развилка A1 §2, ADR-024): Dart — source-centric, бинарной
> дистрибуции пакетов не существует ⇒ «дать SDK, не раскрыв ядро» решается **contract-first**:
> разработчик получает только контрактные пакеты + `FakeAxiomaContext` + локальный dev-runtime;
> настоящее ядро компилируется с его модулем **только в CI RegHub**. Ядро не покидает нашу
> инфраструктуру ни в исходниках, ни в бинарях — техническая защита сильнее любой юридической.

---

> **⚠ Ретро-дельта Фазы 07 (Internationalization) → `07_Internationalization.md` §10.2 (Δ03-1..2).**
> Манифест контент-пакета `.atcp` += обязательное `jurisdiction`; `contentPackVersion` — per
> (jurisdiction, channel); `l10n.supported` модуля — декларация с fallback на default (не ошибка
> установки). Канон дельт — 07 §10.

## 0. Путь разработчика: «идея → деньги» за 10 шагов

Обзорная карта — детали каждого шага в разделах §1–§7.

| # | Шаг | Инструмент | Раздел |
|:--|:---|:---|:---|
| 1 | Поставить developer kit: `dart pub add axioma_dev_sdk` (одна зависимость) | pub.dev / реестр RegHub | §1 |
| 2 | Сгенерировать модуль: `axioma create module plg_<name>` | `axioma_cli` | §2.2 |
| 3 | Описать манифест: права, contributes, схема `plg_*` | `manifest.yaml` (ADR-025) | §2.1 |
| 4 | Написать логику против `AxiomaContext`, экраны — AXF-схемами | contracts + AXF | §3, §4 |
| 5 | Запустить локально: `axioma dev` (JIT dev-host, hot reload, сэмпл-данные) | `axioma_dev_runtime` | §2.3 |
| 6 | Прогнать тесты: `PluginContractTests` + свои unit на `FakeAxiomaContext` | contract kit | §2.4 |
| 7 | Сабмит исходников: `axioma submit` → RegHub | RegHub Intake | §6.1 |
| 8 | Пройти конвейер: автопроверки → two-stage AI-модерация → подпись → сборка | RegHub | §6.2–6.4 |
| 9 | Публикация в каталоге: листинг, тариф (v1 — flat / per-seat; metered — v2), канал продукта | RegHub Catalog | §6.6 |
| 10 | Деньги: клиент включает модуль per-org → entitlement → usage-леджер → **выплата минус комиссия 15% (0% до порога)** | RegHub Billing | §6.6 |

```mermaid
flowchart LR
  A["Идея"] --> B["axioma create module"]
  B --> C["Код против контрактов<br/>+ AXF-экраны"]
  C --> D["axioma dev<br/>(JIT dev-host)"]
  D --> E["Тесты<br/>(contract kit)"]
  E --> F["axioma submit<br/>→ RegHub"]
  F --> G["Автопроверки +<br/>AI-модерация 2-stage"]
  G --> H["Подпись + сборка<br/>с настоящим ядром"]
  H --> I["Каталог / entitlement<br/>per-org"]
  I --> J["💰 Выплаты<br/>(rev-share)"]
  G -- "needs-fix" --> C
```

Разработчик **никогда не видит ядро** и **никогда сам не доставляет код клиенту** — оба
инварианта обеспечены конструкцией платформы, а не запретом в договоре.

---

## 1. Иерархия SDK для разработчика

### 1.1 Три слоя — кто что видит

```mermaid
flowchart TB
  classDef priv fill:#fde8e8,stroke:#c33
  classDef pub fill:#e8f4e8,stroke:#2a7
  subgraph L1["Слой 1 — ПРИВАТНОЕ ядро (никому не выдаётся)"]
    CORE["axioma_erp_sdk: 16 пакетов axioma_*<br/>налоговый движок, темпоральные правила, Drift-схема"]:::priv
  end
  subgraph L2["Слой 2 — продуктовые SDK (приватные, BoM-авторитет)"]
    AF["aifina_sdk"]:::priv
    AR["airesto_sdk"]:::priv
  end
  subgraph L3["Слой 3 — ПУБЛИЧНЫЙ developer kit (Apache-2.0)"]
    DEV["axioma_dev_sdk (meta-пакет)<br/>= contracts + module_api + dev_runtime + cli"]:::pub
  end
  CORE --> AF
  CORE --> AR
  CORE -- "Copybara-экспорт contracts/<br/>(02 §6.2)" --> DEV
  DEV --> M["Сторонний модуль plg_*"]
  M -- "исходники → RegHub →<br/>компиляция С ЯДРОМ в нашем CI" --> AF
  M --> AR
```

| Слой | Пакеты | Видимость | Лицензия | Кто потребляет |
|:---|:---|:---|:---|:---|
| **Base AxiomaErpSdk** | 16 `axioma_*` (02 §2.4; №16 = `axioma_authz`, ретро-дельта Фазы 06) | приватный монорепо | проприетарная, **не дистрибуцируется вообще** | наши продукты, CI RegHub |
| **Продуктовый SDK** | `aifina_sdk` / `airesto_sdk` — тонкие конфигурации (D30) | приватные | проприетарная | продуктовые сборки; версия SDK — **единственное число, которое знает сторонний разработчик** (`host:` в манифесте) |
| **Developer kit** | `axioma_contracts`, `axioma_module_api`, `axioma_dev_runtime`, `axioma_cli` + meta-пакет **`axioma_dev_sdk`** | публичные | **Apache-2.0** (паттерн Sentry/Elastic, A1 §5) | сторонние разработчики + наши first-party плагины (dogfooding, 02 §4.4) |

### 1.2 Решение развилки A1: как дать SDK, не раскрыв ядро

Разбор вариантов (A1 §2.2, подтверждено V4 #4 — состояние Dart 3.12):

| Вариант | Вердикт | Почему |
|:---|:---|:---|
| (b) Source-available ядро под BUSL/EULA | ❌ массово | юр. защита в РФ-реалиях слаба; ядро утечёт. Допустимо точечно для стратегических партнёров под NDA — отдельным договором, не каналом платформы |
| (c) Обфускация Dart-исходников | ❌ | нет тулинга, ломает analyzer/отладку, обратимо; ни один серьёзный вендор так не делает |
| (a) Facade-пакеты + линковка у нас | ✅ как механика | facade→impl подменяется в сборочном CI (dependency_overrides/workspace) |
| **(d) Contract-first: модуль знает только контракты** | ✅ **основной путь (ADR-024)** | прецеденты: VS Code (`vscode.d.ts` — только типы), федеративные плагины Flutter (platform_interface); канон «плагины только через AxiomaContext» уже это предполагает |

**Итог = (d) + (a):** публичны только контракты; реализация линкуется в CI RegHub при сборке
дистрибутива (battery-included v1 это гарантирует архитектурно). Чувствительные вычисления
в cloud-режиме дополнительно остаются server-side (третий рубеж).

### 1.3 Что конкретно получает разработчик

| Пакет | Содержимое | Что даёт |
|:---|:---|:---|
| **`axioma_contracts`** | `AxiomaContext` и его грани (DataAccess, EventBus, CommandBus, RouterRegistry, UiRegistry, McpRegistry, Session, Scheduler), значимые типы (Money, Ulid, Result/Failure), DTO ядровых сущностей, DTO REST v1 | компилироваться против платформы, не имея её |
| **`axioma_module_api`** | `AxiomaPlugin` + lifecycle, **нормативная схема `manifest.yaml`** (ADR-025, JSON Schema + typed-парсер), typed-модели contributions | декларировать модуль |
| **`axioma_dev_runtime`** | `FakeAxiomaContext` (in-memory реализация всех граней), сэмпл-данные, `PluginContractTests`, golden-харнесс, эмулятор fiscal-ответов, **dev-host приложение** (§2.3) | запускать и тестировать локально без ядра |
| **`axioma_cli`** | `axioma create module` / `dev` / `manifest validate` / `api-check` (dart_apitool против версии host) / `submit` | весь DX-цикл из терминала |
| **`axioma_dev_sdk`** *(новое, ADR-032)* | meta-пакет: пиннит согласованные версии четырёх пакетов выше, ре-экспортирует баррелы | «одна зависимость» = одна версия kit'а; версия dev_sdk движется синхронно с train продуктового SDK |

Правило эволюции контрактов (02 §3.4): abstract class + `extends`, `@experimental`/`@internal`/
`@Deprecated`, dart_apitool-гейт «declared bump ≥ inferred». Deprecation extension-точек ≥2 major.

### 1.4 Канал дистрибуции и лицензия (норматив)

- **Канал — dual (02 §8.3C):** pub.dev = primary DX-канал (docs, semver, zero-auth);
  **pub-совместимый реестр RegHub — обязательный дубль** (санкционная страховка A1 §1;
  западные SaaS-реестры исключены). Публикация — одним шагом релизного workflow (02 §6.2).
- **Зеркало `axioma_sdk_public`** — единая точка issues/примеров; read-only (PR не принимаются).
- **Лицензия developer kit — Apache-2.0**; ядро проприетарно и недистрибуцируемо;
  юридический слой маркетплейса — **RegHub Developer Agreement** (право платформы собирать,
  подписывать, распространять и отзывать; rev-share; модерация) — аналог App Store Developer
  Agreement, к лицензии кода отношения не имеет.

---

## 2. Анатомия модуля

### 2.1 `manifest.yaml` — полная спека (нормативная схема ADR-025)

Один нормативный формат (закрывает C-6 из A5): схема живёт в `axioma_module_api`,
версионируется lane `pluginManifestVersion` (D34). RegHub `module.yaml` = **надмножество**
(marketplace-метаданные: листинг, цена, категория, ai_review_profile) поверх этой схемы.

```yaml
# manifest.yaml — модуль складского учёта (полный пример)
manifestVersion: 1                    # lane pluginManifestVersion (D34)

plugin_key: plg_wms                   # неймспейс: таблицы plg_wms_*, ext.plg_wms, id contributions
name: { ru: "Склад WMS", en: "WMS Warehouse" }
version: 1.2.0                        # SemVer модуля
publisher: acme-soft                  # id вендора в RegHub (verified publisher)

# --- Совместимость (version lanes) ---
host: ">=2.3.0 <3.0.0"                # диапазон ПРОДУКТОВОГО SDK (aifina_sdk) — паттерн engines.vscode
targets: [aifina]                     # продукты: aifina | airesto | оба
profiles: [standalone, localServer, cloud]   # деплой-профили, где модуль работает (D28)

# --- Права (deny-by-default: незаявленное отклоняется рантаймом) ---
permissions:
  entities:                           # свои сущности (только plg_wms_*)
    - plg_wms_warehouse
    - plg_wms_goods_receipt
  reads: [doc_document, party_party, ref_article]    # чтение ЧУЖИХ сущностей — явный контракт
  writes_via_commands: [core.saveDocument]           # запись в ядро — только через command bus
  events:
    subscribe: [document.posted, party.changed]
    emit: [plg_wms.receipt.posted]                   # свои события — в своём неймспейсе
  tools: [plg_wms.stock_level]                       # MCP tools (Tier декларируется в contributes)
  network:                                            # сеть — whitelist доменов (паттерн Figma);
    allowedDomains: []                                #   пусто = сети нет вообще (дефолт)

# --- Схема данных (D33/ADR-017) ---
schema:
  tables_prefix: plg_wms_             # enforce: только свой префикс
  migrations: migrations/             # независимая forward-only цепочка (ext_plugin_schema_version)
  ext_fields:                         # вклад в ext-поля ядровых сущностей → ext_field_def
    - { entity: party_party, field_key: default_warehouse, value_type: ref,
        ref_entity: plg_wms_warehouse, indexed: true,
        label: { ru: "Склад по умолчанию" } }

# --- Contributions (каталог §3; декларация ≠ активация — паттерн VS Code) ---
contributes:
  screens:
    - { id: plg_wms.goods_receipt_form, axf: axf/goods_receipt_form.axf.yaml,
        entity: plg_wms_goods_receipt }
    - { id: plg_wms.goods_receipt_list, axf: axf/goods_receipt_list.axf.yaml,
        entity: plg_wms_goods_receipt }
  menu:
    - { id: plg_wms.menu_receipts, label: { ru: "Приёмки" }, parent: core.menu_warehouse,
        screen: plg_wms.goods_receipt_list, sequence: 20, permission: plg_wms.receipt.read }
  slots:
    - { id: plg_wms.party_stock_tab, target: core.party_form#plugin_tabs,
        kind: tab, title: { ru: "Складские остатки" }, axf: axf/party_stock_tab.axf.yaml }
  dashboardWidgets:
    - { id: plg_wms.low_stock, size: { colSpan: 2, rowSpan: 1 },
        dataSource: plg_wms.lowStockQuery, refresh: 15m }
  reports:
    - { id: plg_wms.stock_report, report_key: plg_wms.stock,
        paramsAxf: axf/stock_report_params.axf.yaml, exportFormats: [xlsx, pdf] }
  commands:
    - { id: plg_wms.postGoodsReceipt, permission: plg_wms.receipt.post,
        params: schemas/post_receipt.schema.json, mcpTool: { tier: 1 } }
    - { id: plg_wms.lowStockQuery, permission: plg_wms.receipt.read,
        params: schemas/low_stock.schema.json, mcpTool: { tier: 0 } }

# --- Локализация ---
l10n:
  default: ru
  supported: [ru, en]
  dir: l10n/                          # ARB-файлы; ключи в неймспейсе plg_wms.*

# --- Зависимости ---
dependencies:                         # 3rd-party только из allowlist RegHub (Stage A проверяет)
  collection: ^1.19.0
  # ядро НЕ указывается: axioma_dev_sdk — dev-зависимость, реальное ядро линкует CI RegHub
```

Правила манифеста (сводно):

| Правило | Enforcement |
|:---|:---|
| Все id contributions — `<plugin_key>.<localId>` | валидатор манифеста |
| Contribution без handler'а в коде = ошибка активации | `PluginRegistry` (02 §2.4.4) |
| Незаявленная entity/event/tool = отказ в рантайме | deny-by-default enforcement |
| `host`-несовместимость = модуль **disabled, не падение** | compat_gate, lane `pluginManifestVersion` |
| Таблицы только `plg_<key>_*`; чужие `plg_*` невидимы | Stage A линт + рантайм namespace-изоляция (01 §5.2) |
| `plugin_key` **глобально уникален**; резервируется RegHub за verified publisher при первой публикации (иначе два вендора коллидят по `plg_<key>_*` в общем образе плана) | RegHub Intake (§6.1) + Stage A |
| Локаль вне `l10n.supported` → **fallback на `l10n.default`, не ошибка установки** (Δ03-2, 07 §10.2) | рантайм l10n-резолвер + contract kit §2.4 |
| permissions минимальны; расширение прав = новое ревью | политика RegHub §6.3 |

> **Дыры манифеста (RV-4 b → ADR-раунд #2, амендмент ADR-025; маркер PF-1, 00 §8 п. 0.10):**
> (1) **dual-target `host`** — модуль, работающий и в AiFina, и в AiResto, не может выразить два
> host-диапазона одним полем; нужна форма `host: {aifina: ^…, airesto: ^…}` либо per-product запись;
> (2) **cross-module dependency co-solve** — `dependencies` резолвятся per-модуль, но два модуля в
> одном образе плана могут требовать несовместимые версии 3rd-party; правило совместного резолва
> (и кто проигрывает при конфликте) не определено. До закрытия амендмента — не реализовывать.

### 2.2 Структура папок модуля (канон 02 §4.4, расширено)

```text
plg_wms/                              # package name: aifina_plugin_wms
├── pubspec.yaml                      # deps: axioma_dev_sdk (dev) + allowlist 3rd-party
├── manifest.yaml                     # §2.1
├── lib/
│   ├── plg_wms.dart                  # export: единственный класс WmsPlugin extends AxiomaPlugin
│   └── src/
│       ├── domain/                   # чистая логика (без Flutter/IO)
│       ├── application/              # command handlers, сервисы против AxiomaContext
│       └── contributions.dart        # регистрация handlers ↔ contributes (1:1)
├── axf/                              # AXF-схемы экранов (данные, не код — §4)
│   ├── goods_receipt_form.axf.yaml
│   └── …
├── migrations/                       # forward-only цепочка plg_wms (0001_init.dart, …)
├── schemas/                          # JSON Schema параметров команд
├── l10n/                             # ARB: plg_wms_ru.arb, plg_wms_en.arb
├── test/
│   ├── contract_test.dart            # PluginContractTests (обязателен — гоняется и в RegHub Stage A)
│   └── unit/                         # свои тесты на FakeAxiomaContext
└── README.md · CHANGELOG.md · LICENSE
```

Наши first-party плагины используют **тот же формат** (dogfooding): если контрактов не хватило
нашему плагину — их не хватит и стороннему.

### 2.3 DX-цикл: scaffold → локальный запуск → тесты → публикация

| Фаза | Команда | Что происходит |
|:---|:---|:---|
| **Scaffold** | `axioma create module plg_wms` | генерация структуры §2.2 + валидный минимальный манифест + пример экрана AXF + contract-тест + PR-чек-лист (02 §7.7) |
| **Локальный запуск** | `axioma dev` | поднимает **dev-host**: JIT Flutter-приложение из `axioma_dev_runtime` — шелл ядра (меню, навигация, AXF-рендерер, слоты) поверх `FakeAxiomaContext` с сэмпл-данными; модуль подключён path-зависимостью ⇒ **полный hot reload**; contributions модуля появляются в живом UI |
| **Тесты** | `axioma test` (обёртка `dart test`) | `PluginContractTests` («модуль не нарушает инварианты»: permissions соблюдены, contributions ↔ handlers 1:1, миграции forward-only, AXF валиден) + unit разработчика на `FakeAxiomaContext` |
| **Проверка совместимости** | `axioma api-check --host 2.3` | dart_apitool: модуль использует только API, существующее в заявленном диапазоне `host` |
| **Публикация** | `axioma submit` | упаковка исходников + manifest → RegHub Intake (§6.1); дальше конвейер §6 |

Ограничение честно фиксируем: dev-host — это **шелл на fake-реализации**, не настоящее ядро
(проведение документов, налоговый движок — заглушки с декларированным поведением). Полная
проверка против настоящего ядра происходит в RegHub CI (детонация в тест-инстансе, §6.2) —
и её результаты (логи, скриншоты, трейсы падений) возвращаются разработчику. Развилка
«dev-host vs полноценный эмулятор» — §9.1.

### 2.4 Contract kit: что проверяет `PluginContractTests`

1. Манифест валиден против нормативной схемы; все ссылки (axf/, schemas/, migrations/) резолвятся.
2. `register(ctx)` регистрирует ровно заявленное; попытка незаявленного — тест падает.
3. Deny-by-default: обращение к незаявленной entity/event/tool на `FakeAxiomaContext` → `PermissionFailure`.
4. Миграции применяются на чистую in-memory БД; повторное применение идемпотентно; только `plg_<key>_*`.
5. AXF-схемы компилируются рендерером; unknown-узлов нет; все `action.command` существуют в contributes.
6. Команды с `mcpTool` имеют полную argsSchema + permission + tier (иначе ошибка загрузки — канон axioma_mcp).
7. Деактивация: `unload()` снимает всё; данные `plg_*` не трогаются (D33).

---

## 3. Каталог extension points

Философия (A3 §4.1, VS Code contribution points): декларация в манифесте ≠ активация кода;
конечный типизированный каталог; стабильные ID; **host владеет рендером и размещением**.
Никакого xpath (анти-Odoo), никакого рисования в чужом дереве (все 6 прецедентов A2).

| # | Точка | Контракт (декларация → runtime) | Пример декларации |
|:--|:---|:---|:---|
| 1 | **`screens`** | AXF-схема экрана (файл в пакете) + entity; при активации схема попадает в `ui_screen_def`, маршрут — через `ctx.router` | `{ id: plg_wms.goods_receipt_form, axf: axf/….yaml, entity: plg_wms_goods_receipt }` |
| 2 | **`menu`** | пункт в merged-реестре навигации: `parent` = якорь ядра (версионируемый контракт axioma_router) или пункт своего модуля; `sequence` — детерминированный порядок; host строит меню сам | `{ id: plg_wms.menu_receipts, parent: core.menu_warehouse, screen: …, sequence: 20, permission: … }` |
| 3 | **`slots`** | вклад (tab / section / widget) в **именованный слот** хост-экрана (`core.party_form#plugin_tabs`, `#header.after`, `#ext_fields` — из опубликованного реестра 04 §4.1 `publishSlot`; **не** `#footer.actions`); реестр слотов публикуется ядром (два реестра: shell-slot + screen-slot, 04 §1.1) и версионируется; `visibleIf` — AXF-правило | `{ id: plg_wms.party_stock_tab, target: core.party_form#plugin_tabs, kind: tab, axf: … }` |
| 4 | **`fields`** (custom fields) | декларация → запись в **`ext_field_def`** (ADR-017, owner=`plg_<key>`); данные — в `ext.plg_<key>` ядровой таблицы; стандартные формы рендерят авто-слот `ext_fields` (merge-модель Frappe); `indexed: true` → генерируемый индекс; изменение реестра пересобирает `aiToolSchemaVersion` — формы, QueryBuilder и MCP-схемы согласованы автоматически. **Тот же механизм** обслуживает пользовательские поля (owner=`user`) — один пайплайн для модулей и «добавить реквизит» без кода | `{ entity: party_party, field_key: default_warehouse, value_type: ref, indexed: true, label: {…} }` |
| 5 | **`dashboardWidgets`** | виджет грид-дашборда: размер (colSpan/rowSpan), `dataSource` = command/query из contributes, refresh-политика; тело — AXF-фрагмент или widgetType из каталога axioma_ui; пользователь включает виджеты сам | `{ id: plg_wms.low_stock, size: {colSpan: 2}, dataSource: plg_wms.lowStockQuery, refresh: 15m }` |
| 6 | **`reports`** | `report_key` → интеграция с `rpt_definition` (канон 01 §6); форма параметров — тот же AXF-рендерер; exportFormats | `{ id: plg_wms.stock_report, report_key: plg_wms.stock, paramsAxf: …, exportFormats: [xlsx] }` |
| 7 | **`commands`** (command handlers) | регистрация handler'а в command bus через `ctx`; `params` = JSON Schema; `permission` обязателен; **единый write-path**: UI-actions (AXF), автоматизации и AI зовут одни и те же команды | `{ id: plg_wms.postGoodsReceipt, permission: plg_wms.receipt.post, params: …, mcpTool: {tier: 1} }` |
| 8 | **MCP tools** | `mcpTool: {tier: 0|1|2}` на команде — команда экспонируется как MCP tool **из того же реестра** (канон «AI только через MCP»); tier-политика: 0 = read/explain, 1 = пишет только в draft, 2 = операция с подтверждением; tool без схемы/tier не регистрируется; каждый вызов — в `sys_audit_record` | см. commands |
| 9 | **События** | `events.subscribe` — подписка на dot-типы из `EventTypeRegistry` (валидируется при загрузке); `events.emit` — свои типы в своём неймспейсе, попадают в единый реестр → доступны другим модулям, webhooks (§5.6 02) и AI; lifecycle-хуки `before*` — отменяемые (канон axioma_router) | `subscribe: [document.posted]`, handler в `handle(eventType, ctx)` |

Правила каталога: deprecated-слот/якорь живёт ≥2 major (урок Odoo); удаление/подмена чужих
пунктов запрещены; порядок вкладов детерминирован (по id модуля) — нет «гонки меню».

> **Дыра точки №9 (RV-4 b → ADR-раунд #2, амендмент ADR-025; маркер PF-1, 00 §8 п. 0.10):**
> события, которые модуль `emit`'ит, потребляются ДРУГИМИ модулями, но **versioning payload'а
> inter-module событий не определён** — эмиттер меняет схему payload и молча ломает подписчиков.
> Нужен payload-schema в `EventTypeRegistry` + semver-правило (breaking = новый dot-тип).

---

## 4. Декларативные формы (AXF)

### 4.1 Формат (ADR-028, из A3)

**AXF (Axioma Form)** — собственный формат схемы экранов: YAML для авторинга (в пакете модуля),
канонический JSON — в БД (`ui_screen_def`), под подпись и доставку. **6 примитивов**:

| Примитив | Описывает | Анти-паттерн, который закрывает |
|:---|:---|:---|
| `screen` | kind (form/list/board/dashboard) + биндинг к сущности + регионы | — |
| `field` | **всё поле одним узлом**: binding + widget + label + validation + rules | анти-1С: реквизит + элемент + ПутьКДанным + строковый обработчик (4+ сущности на поле, замедление 2–4×) |
| `section` | лэйаут: группы, вкладки, колонки, именованные слоты | анти-Odoo-xpath |
| `table` | табличная часть (one2many → FormArray): колонки-fields, inline-edit, агрегаты | — |
| `action` | декларативная ссылка на command handler (+confirm/enabledIf/onSuccess) | код в схеме запрещён |
| `rule` | именованные visibleIf/readonlyIf/requiredIf/compute **с явными deps** | анти-Odoo: размазанные выражения + «фантомные поля» |

Механика: типы/валидация полей стандартных сущностей приходят из EntitySchema + `ext_field_def` —
схема формы их **не дублирует**, только переопределяет представление (merge-модель Frappe,
порядок: EntitySchema → ext_field_def → AXF → user-оверлей). Выражения — пакет `expressions`
(expression-only, без statements), контекст — whitelist (`record.*`, `row.*`, `user.*`,
`env.today`, чистые функции `sum/round/lookup`). Побочные эффекты — только `action`.

### 4.2 Рендерер (`axioma_ui/axf/`)

| Слой AXF | Runtime |
|:---|:---|
| screen | маршрут (ctx.router) + репозиторий сущности; merge меты полей |
| field/table/section | компилятор AXF → FormGroup/FormArray (**reactive_forms 18.x** — движок состояния) + семантические виджеты каталога axioma_ui (~25 типов: text/money/quantity/date/ref/enum/table/tabs…) |
| rules | dependency-граф по `deps` → подписки на control-стримы; evaluator `expressions` |
| actions | диспетчер → command bus → handler модуля; тот же command = MCP tool |
| validation | required/min/max/pattern — локально из меты; доменная — в command handler (single source of truth — домен) |
| **fallback** | неизвестный узел → плейсхолдер + телеметрия; неизвестный action → disabled-кнопка; **экран живёт** (урок Shopify Shop app) |

### 4.3 Пример полной формы

Эталонный пример «Приёмка товара» (`plg_wms.goods_receipt_form`) — канонизирован в A3 §6.2
и входит в шаблон `axioma create module`. Ключевые фрагменты (полный текст — A3):

```yaml
axf: 1
screen:
  id: plg_wms.goods_receipt_form
  kind: form
  entity: plg_wms_goods_receipt
  title: { ru: "Приёмка товара", en: "Goods Receipt" }
layout:
  - section:
      id: header
      columns: 2
      children:
        - field: { id: date, bind: doc_date, widget: date, required: true }
        - field: { id: supplier, bind: supplier_id, widget: ref,
                   refEntity: party_party, refFilter: "record.is_supplier == true" }
        - field: { id: po_ref, bind: purchase_order_id, widget: ref,
                   refEntity: plg_wms_purchase_order, rules: [visible_if_po] }
  - tabs:
      id: body
      pages:
        - page:
            id: lines_page
            title: { ru: "Товары" }
            children:
              - table:
                  id: lines
                  bind: lines
                  columns:
                    - field: { id: qty, bind: qty, widget: quantity, min: 0.001 }
                    - field: { id: price, bind: price, widget: money }
                    - field: { id: amount, bind: amount, widget: money,
                               readonly: true, compute: line_amount }
                  footer: [ { label: {ru: "Итого"}, expr: "sum(lines[].amount)" } ]
        - page:
            id: extra_page
            children:
              - slot: { id: ext_fields }      # авто-рендер ext_field_def (user + plg_*)
              - slot: { id: plugin_tabs }     # слот для вкладок ДРУГИХ модулей
  - section:
      id: footer.actions
      children:
        - action_button: { action: save }
        - action_button: { action: post, role: primary }   # intent-роль, не visual-проп (D-04.3); «≤1 primary» enforce'ит блок action-bar (04 §6.2, 05 §7.4)
rules:
  - rule: { id: visible_if_po, deps: [record.receipt_kind],
            visibleIf: "record.receipt_kind == 'by_order'" }
  - rule: { id: line_amount, scope: lines, deps: [row.qty, row.price],
            compute: "round(row.qty * row.price, 2)" }
actions:
  - action: { id: save, command: core.saveDocument }
  - action: { id: post, command: plg_wms.postGoodsReceipt,
              confirm: { ru: "Провести приёмку?" },
              enabledIf: "record.status == 'draft'",
              onSuccess: [ { do: notify, message: {ru: "Проведено"} }, { do: close } ] }
```

### 4.4 Путь к визуальному конструктору (v2+): что закладываем сейчас

Формат уже готов к конструктору (чек-лист A3 §5 — стоит ~0 сейчас, дорого ретрофитить):

1. **Стабильные opaque ID** каждого узла — биндинги и слоты адресуются только по ID.
2. Типизированные узлы, не markup; каталог типов узлов отделён от инстансов (панель свойств
   строится из каталога — паттерн Budibase).
3. Разнесённые неймспейсы узла: `props / binding / validation / layout / rules / editor`.
4. Условия — данные или помеченные строки-выражения (конструктор правил сможет их собирать).
5. `schemaVersion` (`axf: 1`) + миграции формата + fallback unknown-узлов с первого дня.
6. `editor`-неймспейс (locked, palette-группа) — игнорируется рантаймом.

Сам конструктор (drag-and-drop над AXF, как FlutterFlow = редактор над YAML-схемой) — **после
стабилизации AXF v1**; user-оверрайды представления — отдельный оверлей-слой, НЕ правка схемы модуля.

### 4.5 Анти-1С: наш ответ на сложность конструктора форм

| Боль 1С (R4/A3 §3.2) | Ответ AXF |
|:---|:---|
| Поле = 4+ сущности (реквизит, элемент, ПутьКДанным, строковый обработчик) | поле = **один узел**, где рядом type/binding/label/visible/validate |
| Строковая магия (`УстановитьДействие("ИмяПроцедуры")`) — не рефакторится, инструментально слепа | actions — только ссылки на **зарегистрированные** команды; валидируется при активации и в contract-тестах |
| Программное добавление поля = метапрограмма над деревом элементов | `ext_field_def`-декларация: поле появляется на форме автоматически (авто-слот) |
| Асинхронная клиент-серверная модель форм — замедление разработки 2–4× | schema-driven: разработчик описывает бизнес-сценарий, весь async — внутри рендерера |
| Что 1С делает правильно: жёсткие рамки → единообразный UI | сохраняем: только семантический каталог виджетов, только слоты, только каталог actions — «несвободный», но простой DSL |

---

## 5. Серверная логика модулей

### 5.1 Модель исполнения по контурам (ADR-027, из A4)

Три официальных типа серверных расширений v1 + матрица доступности:

| Тип | Где исполняется | Канал к ядру | Standalone AiFina | Local server (AiResto/AiFina) | Cloud AiFina | Offline |
|:---|:---|:---|:---:|:---:|:---:|:---:|
| **Compiled module** (основной) — серверная половина плагина = Serverpod module (namespace `client.modules.<plugin>.*`) / Shelf-mount; клиентская — в AOT-сборке клиента | в AOT-сборке (RegHub CI; cloud: **standard-образ per plan**, не per-tenant — анти-Odoo.sh) | AxiomaContext in-process | ✅ (единственный процесс) | ✅ | ✅ | ✅ |
| **Script** (dart_eval EVC: формулы, валидации, прайс-правила) | интерпретатор in-process; компиляция в байткод при публикации в RegHub | **узкий типизированный биндинг** (не полный AxiomaContext); бюджеты CPU/памяти; permission default-deny | ✅ (включая mobile) | ✅ | ✅ | ✅ |
| **External service** (Shopify-модель: сервис разработчика на его инфраструктуре) | у разработчика | Public REST `/api/v1` (scoped API key → JWT) + webhooks (Standard Webhooks 1.0) | ❌ | ⚠️ только при онлайне; входящих callbacks в LAN нет | ✅ | ❌ |
| Sidecar-процесс (subprocess+gRPC) | отдельный процесс на машине | gRPC localhost | ✅ (драйверы оборудования) | ✅ | ⚠️ v2+ (контейнер-изоляция) | ✅ |
| WASM-функция | sandbox in-process | подготовленный вход → декларативный выход | 🔬 R&D-трек (триггер: зрелый wasmtime-биндинг Dart / dart2wasm вне браузера) | 🔬 | 🔬 | 🔬 |

Инвариант (R6): compile-time типы идентичны во всех режимах; сетевые деградируют изящно;
ни один тип не требует динамической загрузки кода в AOT-образ.

> **Дыра манифеста (RV-4 open, ADR-025):** тип серверного расширения (compiled / script /
> external / sidecar / wasm) **не декларируется** в §2.1 — значит `profiles` нечем валидировать
> против этой матрицы (напр., `external service` физически несовместим со `standalone`; `sidecar`
> в cloud — только v2+). Нужно поле `serverExtensions:` + Stage-A-правило «`profiles` ⊆ профили,
> где работает заявленный серверный тип».

**Почему compiled module in-process, а не песочница (осознанное отличие от Figma-принципа):**
безопасность обеспечивается **пайплайном**, а не рантаймом — модерация RegHub + сборка у нас +
узкий API (raw SQL статически линтуется при приёме) + подпись артефакта. Код становится частью
нашего подписанного дистрибутива, а не грузится в рантайме. По мере роста риска в cloud —
вынос плагина в `spawnUri`+AOT isolate / subprocess (v2+, техника R6).

### 5.2 Безопасность/песочница по типам

| Тип | Trust boundary | Механизмы |
|:---|:---|:---|
| Compiled module | модерация + подпись + узкий API | Stage A/B RegHub (§6.2), запрещённые API (§5.3), deny-by-default permissions, namespace `plg_*`, аудит command bus |
| Script | **рантайм** | dart_eval permission-система (fs/network/process — выключены вовсе), лимит инструкций/времени/памяти, вход JSON → **декларативные операции** на выход (паттерн Shopify Functions: скрипт не мутирует состояние напрямую), **вне налогового контура** (D26: налоговый контент — только `.atcp`-данные; D25: без enum/const-ставок) |
| External service | scoped API key | scopes `tenant:{orgId}:{resource}.{action}` + `module:{id}:*`, rate limit per key/tenant, `Idempotency-Key` на мутациях, thin-payload webhooks |
| Sidecar | процессная изоляция | supervisor lifecycle, gRPC-контракт, seccomp/cgroups (cloud v2+) |

### 5.3 Что модулю запрещено (enforcement: Stage A линты + рантайм)

1. **Raw SQL** (`customStatement/…`) — только Repository API AxiomaContext (урок WordPress: 97% уязвимостей).
2. **Чужие `plg_*`-таблицы** — невидимы; ядровые сущности — только по `reads:`/командам.
3. **`dart:ffi`, `Process.*`, `dart:mirrors`, platform channels, `Isolate.spawn*`** — забанены для сторонних модулей (FFI — прерогатива ядра/сайдкаров).
4. **Прямая сеть** (`dart:io` sockets/HttpClient) — только HTTP-клиент из ctx с `network.allowedDomains` манифеста; пустой whitelist = сети нет.
5. **Налоговые параметры кодом** — ставки/пороги как const/enum отклоняются (P1/D25); налоговый контент — только `.atcp`.
6. **UI вне слотов/каталога** — рисование в дереве рендера ядра невозможно (AXF + слоты); прямые Flutter-виджеты модуля — только внутри своих экранов из семантического каталога.
7. **Зависимости вне allowlist** RegHub (dependency policy + CVE-скан).
8. **Обфускация/кодогенерация в сабмите** — исходники должны быть читаемы модерацией (правило 1С:Фреш).
9. Long-running фоновые задачи мимо `Scheduler`-абстракции; блокировка hot-path (проведение документа/чека) на I/O.

---

## 6. RegHub-конвейер: от сабмита до денег

### 6.1 Полный пайплайн

```mermaid
sequenceDiagram
  autonumber
  participant D as Разработчик
  participant I as RegHub Intake
  participant A as Stage A (детерминированные проверки)
  participant B as Stage B (AI-ревью + человек)
  participant G as Internal Git + Build
  participant C as Catalog / Entitlement
  participant K as Клиент (org)
  D->>I: axioma submit (ZIP исходников + manifest)
  I->>I: Quarantine (изолированное хранилище, без сети к продуктам)
  I->>A: структурная валидация module.yaml/manifest.yaml
  A->>A: lint (запрещённые API §5.3) · secret scan · deps allowlist/CVE ·<br/>api-compat (dart_apitool против host) · PluginContractTests на dev_runtime ·<br/>сборка с ядром + ДЕТОНАЦИЯ в тест-инстансе (эталонная БД)
  A-->>D: needs-fix (отчёт с логами) — при провале
  A->>B: passed → LLM-ревью по композитным профилям
  B->>B: base-security + language-dart + product-{aifina} + category-профили;<br/>tiered escalation: payment/filesystem/webhooks → ВСЕГДА человек
  B-->>D: needs-fix / manual-review / reject
  B->>G: approved → commit в internal Git (канонический источник)
  G->>G: Canonical Release Build: компиляция с настоящим ядром ·<br/>SLSA L2+ provenance · SBOM · подпись Sigstore/cosign
  G->>C: артефакт → Catalog (listing, версия, compatibility, канал)
  K->>C: включить модуль (тариф) → entitlement per-org
  C->>K: cloud: активация в standard-образе плана; on-prem: подписанный бандл
  K-->>D: 💰 usage-леджер → settlement → выплата
```

Инвариант (ADR RegHub-002): клиент **никогда** не устанавливает то, что разработчик загрузил
напрямую — только канонический release-артефакт, собранный и подписанный платформой.

### 6.2 Автопроверки (Stage A) — детально

| Проверка | Инструмент | Провал = |
|:---|:---|:---|
| Манифест против нормативной схемы; ссылки резолвятся | `axioma manifest validate` | reject автоматом |
| Запрещённые API (§5.3), raw SQL, банованные импорты | custom-lint пакет (тот же `axioma_lints`-набор, публичная подгруппа) | reject |
| Secret scanning, вредоносные паттерны | детекторы Stage A | reject + флаг вендора |
| Dependency policy: allowlist + CVE + лицензионная совместимость | SBOM-скан | needs-fix |
| API-compat: используемая поверхность ⊆ заявленный `host`-диапазон | dart_apitool | needs-fix |
| Contract-тесты | `PluginContractTests` на dev_runtime | needs-fix |
| **Сборка с настоящим ядром** + миграции на эталонную БД + smoke contributions | CI RegHub (первый контакт кода с ядром) | needs-fix |
| **Детонация**: прогон в изолированном тест-инстансе с телеметрией (сеть, fs, аномалии) | песочница-VM (паттерн VS Code Marketplace) | manual-review |

### 6.3 AI-модерация two-stage (Stage B, ADR RegHub-003)

- **AI-first, человек по эскалации** (развилка — §9.2): LLM-ревью по композитным профилям
  (`base-security-policy + language-policy-dart + product-policy-aifina + category-policy-*`);
  вердикты `approved / needs-fix / manual-review / reject`.
- **Tiered escalation (модель Chrome Web Store):** категории `payment`, `filesystem`,
  `webhooks`, доступ к финансовым сущностям (`reads: fin_*`) — **всегда человек**.
- Обновления версий проходят конвейер целиком (анти-WordPress: там аудируется только приём);
  дифф-ревью ускоряет Stage B (LLM получает diff + прошлый вердикт).
- Расширение permissions между версиями = обязательный manual-review.
- SLA-цель v1: Stage A — минуты (автоматика); Stage B — ≤2 рабочих дней; эскалация — ≤5.

### 6.4 Сборка и доставка (battery-included v1)

| Контур | Механика доставки | Обновление | Rollback |
|:---|:---|:---|:---|
| **Cloud AiFina** | модуль входит в **standard-образ per plan** (02 §6.3); включение per-org — `ext_plugin_org.enabled` (entitlement-гейт) | новый train → пересборка образов; org получает новую версию с rollout'ом плана | откат образа плана (канареечный rollout); данные `plg_*` не мигрируются назад — миграции forward-only, rollback = предыдущий код против той же схемы (N-1 совместимость обязательна для миграций модуля) |
| **On-prem / local server** | подписанный бандл-инсталлятор (bundle.yaml с pin по хэшу артефактов RegHub); **offline ZIP** для air-gapped — verify подписи локально (механика как `.atcp`-импорт файлом) | staged OTA (Release_and_Distribution §3) / ручной импорт | локальный rollback предыдущей версии бандла (штатный механизм OTA) |
| **Standalone AiFina** | новый модуль = обновление приложения (инсталлятор = конкретный bundle) | автообновление/ручное | предыдущий инсталлятор |

### 6.5 Версионирование модуля vs платформы (N-1 политика)

| Ось | Правило |
|:---|:---|
| Версия модуля | SemVer; миграции `plg_*` — forward-only; версия N кода обязана работать со схемой, созданной N-1 (окно для rollback) |
| Совместимость с платформой | `host: ">=2.3 <3.0"` — диапазон продуктового SDK; **месячный release train** aifina_sdk (BoM): RegHub автоматически пересобирает endorsed-модули против нового train; собравшиеся помечаются совместимыми, упавшие остаются на предыдущей матрице + уведомление автору (лечим Odoo-боль «порт под каждый мажор» автоматизацией) |
| Манифест | lane `pluginManifestVersion`: несовместимость = модуль **disabled, не падение** (D34) |
| SDK major | редко, планово; deprecated контракты живут ≥1 minor, extension-точки ≥2 major; миграционные гайды — часть релиза |
| Клиентская матрица | cloud-инстанс не активирует модуль, чей `host` не покрывает версию образа; compat-матрица публикуется machine-readable (02 §6.4) |

### 6.6 Монетизация

| Аспект | Решение v1 | Прецедент |
|:---|:---|:---|
| Биллинг | **только через платформу** (RegHub = merchant of record) — расширение без платформенного биллинга не монетизируется напрямую | урок VS Code (0% → экосистема «расширение = воронка в чужой SaaS»); Figma MoR |
| Комиссия | **15%**, льготный тир **0% до 1 млн ₽ lifetime-выручки вендора** (агрегируется per-vendor) — раскачка экосистемы | коридор 15–20% (A2: Shopify 0%/$1M→15%, Atlassian 17%, Figma 15%); Odoo 30%/Инфостарт 40% — рыночная дыра, которую занимаем |
| Тарификация модуля | **v1 — flat recurring / per-seat**; **metered / hybrid base+metered — v2** (§8 явно откладывает metered-биллинг в v2); метрики usage — только из утверждённого каталога платформы; **capped amount** с одобрением клиента + предупреждение «approaching cap» (реал-тайм-начисление vs суточный `usage_rollup` — окно перерасхода закрывать на гейте, F-13) | A4 §5.2, Shopify |
| Entitlement | «включён» ≠ «оплачен»: события биллинга двигают state machine `tenant_module_entitlement` (pending/active/suspended/uninstalled); runtime-гейт — `ext_plugin_org.enabled` (v1, ADR-030); offline/boxed-отзыв — grace + read-only (аналогия лицензии ADR-018) | A4 §5.1 |
| Usage-леджер | immutable `usage_event` → `usage_rollup_daily` у нас (dual-write: платёжный провайдер — «execution backend», не система записи); расчёт доли вендора — из нашего леджера | A4 §5.2 |
| Выплаты | субледжер `publisher_settlement` → `publisher_payout_batch`: gross → комиссия платформы → процессинг → налоги → net; выплаты — ежемесячно, порог вывода | A4 §5.1 |
| РФ-процессинг | сплит/агентский эквайринг — **закрыто F-13 → `13_…` §5.2** (UV-2 ✅, U12 LIVE 2026-07-08): agent-схема, платформа=MoR, **ЮKassa «Сплитование»** дефолт / **Т-Банк Т-Касса** опция; true multi-merchant split deferred (per-vendor KYC); операционная валидация — SP-31; механика entitlement/леджера от провайдера не зависит | A4 §5.2; 13 §5.2 |
| Продажа «в составе плана» | поддерживается той же entitlement-моделью (модуль включён планом → settlement по внутренней цене) | Odoo-урок |
| Юридика | RegHub Developer Agreement: право build/sign/distribute/revoke, rev-share, модерация, ответственность за данные | App Store DA |

> **Дыра entitlement-FSM (RV-4 c → ADR-раунд #2, амендмент ADR-030; маркер PF-1, 00 §8 п. 0.10):**
> state machine `tenant_module_entitlement` (pending/active/suspended/uninstalled) **не имеет
> состояния `security-revoked`** — kill switch §7.5 сегодня выражается только биллинговым
> `suspended`, что смешивает «не оплатил» (grace + read-only) и «модуль опасен» (немедленная
> нейтрализация без grace). Нужно отдельное терминальное/карантинное состояние с собственной
> политикой переходов.

---

## 7. Безопасность платформы

### 7.1 Permissions-модель модуля (сводно)

Deny-by-default на **всех** уровнях — одна философия сквозь стек (A5 e.3):

```mermaid
flowchart LR
  M["manifest.yaml<br/>(декларация)"] --> RA["RegHub Stage A<br/>(статическая проверка:<br/>код ⊆ декларация)"]
  RA --> RB["Stage B<br/>(семантика: права обоснованы?)"]
  RB --> RT["Runtime enforcement<br/>(PluginRegistry: незаявленное<br/>= PermissionFailure)"]
  RT --> AU["Аудит<br/>(command bus + MCP →<br/>sys_audit_record)"]
```

| Плоскость | Гранулярность | Гейт |
|:---|:---|:---|
| Данные | `entities` (свои) / `reads:` (чужие, поимённо) / запись — только команды | Repository API + рантайм |
| События | subscribe/emit по типам из реестра | EventTypeRegistry при загрузке |
| AI | tools + tier (0/1/2); Tier 1 пишет только в draft | McpRegistry + аудит |
| Сеть | `allowedDomains` whitelist (показывается клиенту в листинге — паттерн Figma) | ctx-HTTP-клиент |
| UI | только заявленные слоты/якоря; permission на каждом пункте меню/команде | dispatcher contributions |
| Пользовательские права | permissions модуля (`plg_wms.receipt.post`) встраиваются в RBAC ядра; админ org настраивает роли | security ядра |

> **Correlation (D76/12 §3, маркер PF-1):** envelope command-bus (единый write-path №7 §3) несёт
> **`correlation_id`** — обязательное поле; команда без него отклоняется (INV-OBS-1). Через него
> линкуются `sys_audit_record`/`authz_read_audit` (`authz_trace_ref`) и telemetry-span (`obs_*`).
> Канон — `12_Observability_SLO.md` §3.

### 7.2 Изоляция данных

- Namespace `plg_<key>_*`: чужие таблицы модулей невидимы физически (01 §5.2); ядровые — через
  Repository API с org-scope (RLS в PG-профилях). **Доступ модуля к ядровым данным = пересечение
  заявленных `reads:`/команд манифеста и PDP-решения инициатора вызова** (06/ADR-010: «права
  модуля/AI ⊆ прав вызывающего принципала») — Repository API, MCP-tool и slot-`visibleIf` применяют
  org-scope **и** row-level PDP пользователя, иначе Tier-0 tool читал бы строки мимо ABAC
  (норматив стыковки `manifest ∩ PDP(subject)` — 06 §6.6; закрыт RV-8).
- `ext`-ключи неймспейсятся (`ext.plg_wms`); реестр `ext_field_def` фиксирует owner.
- Деактивация/отзыв модуля **не удаляет данные** (финансовая история может ссылаться) —
  таблицы помечаются orphaned; физическая очистка — только явной операцией администратора с экспортом (D33).
- Секреты конфигурации модуля per-org — encrypted envelope в `tenant_module_config`,
  изолированы от других модулей и ядра (A4 §5.1).

### 7.3 Подпись и цепочка доверия

Две **раздельные** инфраструктуры подписи (ADR-024; развилка A5 e.2-4 решена в пользу раздельности):

| Канал | Что подписывается | Схема | Верификация |
|:---|:---|:---|:---|
| **Код** (модули, бандлы) | canonical release-артефакты RegHub | **Sigstore/cosign** keyless + SLSA L2+ provenance + SBOM | CI продукта при включении в bundle (pin по хэшу); инсталлятор/OTA при установке; air-gapped ZIP — cosign verify офлайн-бандлом ключей |
| **Контент** (`.atcp`) | налоговые правила/справочники — данные, не код | **TUF** (root offline, threshold-подпись, timestamp против freeze/replay) — канон 01 §4.2 | `axioma_regcontent` |

Аргумент раздельности: контент ≠ код (разные издатели, каденции, threat-модели); компрометация
одного канала не роняет второй. Общее — только дисциплина key ceremony (offline root, план
ротации/компрометации; bus factor 1 честно фиксируется с датой пересмотра, как в ADR-016).
Цепочка доверия кода: разработчик (сабмит) → RegHub (модерация = гарантия качества) →
подпись артефакта (гарантия происхождения: «собрано платформой из одобренного источника») →
verify на каждом потребителе. Разработчик **не имеет** ключей подписи — нечему утекать.

> **Дыра air-gap-верификации (RV-4 e → ADR-раунд #2, амендмент ADR-034; маркер PF-1, 00 §8 п. 0.10):**
> Sigstore **keyless** предполагает онлайн-инфраструктуру (Fulcio/Rekor OIDC + transparency log) —
> для air-gapped/standalone «cosign verify офлайн-бандлом» в keyless-режиме не работает честно.
> Решение амендмента: **key-based cosign** (долгоживущий ключ платформы, офлайн-дистрибуция
> публичной части) либо приватный Sigstore-инстанс; выбрать и зафиксировать процедуру ротации.

### 7.4 Ревью-политика

- Безопасность = свойство **пайплайна+рантайма**, ревью = свойство **качества** (разделение труда — Figma).
- Каждая версия проходит конвейер (не только первая — анти-WordPress).
- Verified publisher: юрлицо/самозанятость проверены до первой публикации; бейдж в каталоге.
- Категории повышенного риска (payment/filesystem/webhooks/fin_*) — обязательный человек (§6.3).
- Программа «endorsed»-модулей (аналог Built for Shopify): повышенная планка → приоритет в каталоге.

### 7.5 Инцидент-протокол: kill switch модуля

Прецедент — block list VS Code Marketplace (дистанционное удаление у всех) + server-side kill
switch секций Shopify:

| Шаг | Механика | Латентность |
|:---|:---|:---|
| 1. Триггер | жалоба / телеметрия / CVE зависимости / компрометация вендора | — |
| 2. Suspend листинга | модуль исчезает из каталога; новые включения невозможны | немедленно |
| 3. Kill switch | RegHub публикует запись в **revocation list**; cloud: `ext_plugin_org.enabled=false` всем org (миграции/данные не трогаются) | cloud: минуты |
| 4. Доставка отзыва on-prem/standalone | revocation list едет каналами sync/OTA/лицензии; офлайн-инсталляции — при следующем контакте (grace-политика ADR-030: read-only функции модуля до подтверждения) | часы–дни |
| 5. Коммуникация | уведомление затронутым org + вендору; статус-страница платформы | ≤24 ч |
| 6. Пост-обработка | forensics по provenance (SLSA: какой сабмит, какой билд); needs-fix вендору или перманентный бан; blameless-постмортем пайплайна («почему модерация пропустила») | — |

Деактивация kill switch'ем подчиняется D33: данные клиента сохраняются; клиент может
экспортировать; восстановление — новой одобренной версией.

> **Дыра kill switch (RV-4 c → ADR-раунд #2, амендмент ADR-036; маркер PF-1, 00 §8 п. 0.10):**
> `ext_plugin_org.enabled=false` **не нейтрализует код** — compiled module остаётся в общем
> AOT-образе плана и потенциально достижим (регистрация contributions — единственный барьер).
> Для скомпрометированного модуля этого мало: нужен путь «пересборка образа плана без модуля»
> (латентность? кто триггерит?) + связка с состоянием `security-revoked` (амендмент ADR-030,
> §6.6). До закрытия — kill switch честно документируется как «деактивация, не удаление кода».

---

## 8. Roadmap платформы

| Версия | Содержание | Критерии перехода к следующей |
|:---|:---|:---|
| **v1 — Battery-included** (Этап 4, D15) | contract-first developer kit (pub.dev + реестр RegHub); CLI + dev-host + contract kit; каталог extension points §3; AXF-формы (schema-in-package); серверные типы: compiled module + script + external service; RegHub-конвейер §6 (per-plan образы, подписанные бандлы, offline ZIP); entitlement per-org; биллинг v1 (flat/per-seat) | → v2, когда: (1) AXF v1 стабилен ≥2 release train без breaking; (2) ≥10 сторонних модулей прошли конвейер end-to-end (включая ≥1 платный с выплатой); (3) канал доставки `ui_screen_def` с подписью/кэшем/rollback спроектирован (ADR); (4) измеренный спрос: ≥3 кейса «нужно обновить экран без релиза приложения» |
| **v2 — Server-driven UI** (D20) | тот же AXF доставляется с сервера: обновление форм/отчётов/дашбордов без пересборки клиента; обязательный локальный кэш + подписанные бандлы схем + откат; сторе-комплаенс (данные, не код — проходит политики Apple/Google); metered-биллинг + визуальный конструктор AXF (beta) | → v3, когда: (1) появился спрос на per-tenant изоляцию серверных плагинов (enterprise) ИЛИ зрелый WASM-рантайм для Dart (триггер A4: сопровождаемый wasmtime-биндинг / официальный dart2wasm вне браузера); (2) экономика маркетплейса оправдывает контейнерную инфраструктуру (≥N платящих enterprise-org) |
| **v3 — Расширенный shell (desktop/web)** | изолированное исполнение: `spawnUri`+AOT isolate / subprocess+gRPC для плагинов повышенного риска в cloud; per-tenant кастомные сборки как enterprise-опция с явной ценой; WASM-функции (если триггер сработал); полноценный визуальный конструктор форм поверх AXF; SDUI-поверхности на вторых рендер-целях | — |

Ни один переход не меняет контракт разработчика: манифест, AXF и AxiomaContext — те же;
меняется только канал доставки и степень изоляции. Это главная гарантия платформы:
**модуль, написанный под v1, работает в v2/v3 без переписывания.**

---

## 9. Обсуждение — развилки

### 9.1 Dev-runtime: JIT dev-host vs полноценный эмулятор ядра

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. **JIT dev-host на FakeAxiomaContext** (`axioma dev`) — **рекомендация v1** | hot reload; ядро не выдаётся даже в бинарях; дёшево (dev_runtime и так нужен для тестов); детерминированные fake-ответы = стабильные тесты | не настоящее ядро: проведение/налоги — заглушки; расхождение fake↔real ловится только в RegHub CI |
| B. Эмулятор = AOT-бинарь настоящего ядра с demo-данными («Axioma Dev Simulator») | максимальная точность локальной проверки; меньше итераций needs-fix | выдаём ядро в бинаре (AOT-бинарь реверсится хуже исходников, но это уже утечка поверхности); лицензия/анти-копирование; тяжёлая сборка per-train |
| C. Cloud dev-sandbox: RegHub поднимает разработчику эфемерный инстанс с настоящим ядром | точность B без выдачи бинаря; телеметрия для модерации «бесплатно» | инфраструктурная стоимость; latency dev-цикла; требует зрелого RegHub |

**Рекомендация: A сейчас, C — v2+** (эфемерный sandbox как платная/партнёрская фича). B — не
делать: единственный сценарий, при котором ядро покидает инфраструктуру. Пересмотр — если
метрика «доля сабмитов, падающих только на этапе сборки с ядром» превысит ~30% (сигнал, что
fake недостаточно точен — сначала докручивать контрактность fake, потом думать о C).

### 9.2 Модерация: люди vs AI-first

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. Ручное ревью каждой версии (App Store-модель) | максимум доверия | не масштабируется при solo/малой команде; SLA дни-недели; экономика не сходится на 15% комиссии |
| B. **AI-first + tiered escalation** — **рекомендация (канон RegHub ADR-003)** | SLA минуты-дни; масштаб; детерминированный Stage A ловит 80% формальных проблем | LLM-пропуски (митигируется: Stage A — жёсткий гейт, песочница-детонация, категории риска — всегда человек, каждая версия через конвейер) |
| C. Только автоматика + постфактум по жалобам (Odoo-модель) | нулевая стоимость | доказанный провал (WordPress 97%, Odoo) — отвергнуть |

Ключевое отличие от «чистого AI»: безопасность НЕ возлагается на модерацию — её несут
пайплайн (сборка у нас, подпись) и рантайм (deny-by-default, узкий API). Модерация отвечает
за качество и злонамеренность, и её ошибка не даёт модулю больше прав, чем заявлено.

### 9.3 Открывать ли developer kit на pub.dev (vs только реестр RegHub)

Решено в 02 §8.3 (dual, pub.dev primary) — здесь фиксируем оставшийся нюанс: **что именно** публично.

| Вариант | Плюсы | Минусы |
|:---|:---|:---|
| A. **Все 4+1 пакета публичны с первого дня Этапа 4** — рекомендация | максимальный DX и доверие (docs на pub.dev); контракты не содержат ноу-хау (интерфейсы + типы); ранняя обратная связь по API | публикация фактически необратима; контракты обязаны быть зрелыми (митигируется: до Этапа 4 всё «варится» приватно; публикация — после ≥2 внутренних train'ов dogfooding на first-party плагинах) |
| B. Публичны contracts/module_api; dev_runtime/cli — только через реестр RegHub после регистрации вендора | воронка регистраций; kit «по приглашению» | искусственное трение до того, как разработчик дал нам хоть что-то; dev_runtime без секретов — прятать нечего |
| C. Всё только в реестре RegHub | контроль | убивает discoverability и низкий порог входа — главные активы против 1С |

**Рекомендация: A**, с гейтом зрелости: публикация на pub.dev — только после того, как
все first-party плагины Этапа 3 живут на этих контрактах без `dependency_overrides` в ядро.

### 9.4 Комиссия и льготный порог

15% / 0% до 1 млн ₽ lifetime (§6.6) — стартовая точка, не догма. Альтернативы: 20% без
льготного тира (проще учёт, хуже воронка); 0% первый год всем (агрессивный запуск, риск
прецедента «бесплатно навсегда»). Порог и ставка — параметры Developer Agreement, пересмотр
по метрикам воронки Этапа 4; менять можно только вперёд по календарю (grandfathering
опубликованных модулей на 12 мес — доверие вендоров дороже маржи).

### 9.5 Serverpod module как обязательная форма серверной половины

02 §8.2C рекомендует «плагины с серверной половиной = Serverpod modules». Нюанс для сторонних:
генерация module-скелета требует Serverpod-тулинга, которого нет в публичном kit'е.
Решение: `axioma create module --with-server` генерирует **наш** шаблон серверной половины
(endpoint-классы против контрактов); превращение в Serverpod module (пары `_server`/`_client`,
`serverpod generate`) выполняет **RegHub CI при сборке** — разработчик Serverpod не видит.
Если это окажется хрупким (спайк Этапа 4) — fallback: серверная половина = plain-классы,
маунтится ядром без Serverpod-модульности (namespace обеспечим роутингом). Зафиксировать
результат спайка амендментом к ADR-027.

---

## 10. Проекты ADR (продолжение нумерации за 02 §9)

| ADR | Решение (одной строкой) | Основание |
|:---|:---|:---|
| **ADR-032 Developer Kit Umbrella** | Meta-пакет `axioma_dev_sdk` (5-й в contracts/): пиннит согласованные версии contracts/module_api/dev_runtime/cli, версия движется train'ом продуктового SDK; публикация всех пакетов kit'а на pub.dev + реестр RegHub после гейта зрелости (§9.3A) | §1.3–1.4; 02 §8.3 |
| **ADR-033 Dev Host & Local Run** | Локальный запуск модулей = JIT dev-host из `axioma_dev_runtime` (`axioma dev`): шелл ядра на FakeAxiomaContext + сэмпл-данные + hot reload; эмулятор с настоящим ядром НЕ выдаётся (единственная утечка ядра); cloud dev-sandbox — v2+ | §2.3; §9.1 |
| **ADR-034 RegHub Dart Pipeline v1** | Конвейер §6.1–6.4 как норматив: Quarantine → Stage A (линты запрещённых API, contract kit, сборка с ядром, детонация) → Stage B (AI-first + tiered escalation, категории риска — человек) → Sigstore-подпись + SLSA provenance → доставка (per-plan образы / подписанные бандлы / offline ZIP) → rollback N-1; каждая версия — через конвейер | §6; A2 (VS Code/1С:Фреш); RegHub ADR-001..005 |
| **ADR-035 Module Monetization** | Биллинг только через платформу (RegHub = merchant of record); комиссия 15%, 0% до 1 млн ₽ lifetime per-vendor; 4 стратегии тарификации из каталога платформы; capped amount; usage-леджер наш (dual-write); settlement-субледжер; RF-процессинг — **закрыто F-13 → 13 §5.2** (ЮKassa «Сплитование»/Т-Банк, agent-схема; ADR-035-финал = D87); grandfathering при смене условий | §6.6; §9.4; A2 §8; A4 §5; 13 §5 |
| **ADR-036 Module Kill Switch** | Revocation list RegHub: suspend листинга → дистанционная деактивация (`ext_plugin_org.enabled=false`) cloud-минуты / on-prem-через sync-каналы с grace read-only; данные не удаляются (D33); forensics по SLSA provenance; постмортем пайплайна обязателен | §7.5; A2 (VS Code block list) |
| **ADR-037 Module Prohibited APIs** | Нормативный список запретов §5.3 (raw SQL, чужие plg_*, ffi/process/mirrors/isolate-spawn, прямая сеть, налоговые литералы, UI вне слотов, deps вне allowlist, обфускация) — enforce: публичная подгруппа axioma_lints + Stage A + рантайм | §5.3; A2 §6 (WordPress-цифры) |
| **ADR-038 Platform Roadmap Gates** | Критерии переходов v1→v2→v3 из §8 как измеримые гейты; инвариант «контракт разработчика не меняется между версиями платформы» | §8 |

Амендменты существующих: ADR-027 (+результат спайка §9.5 по серверной половине сторонних
модулей), ADR-030 (+grace/read-only протокол kill switch §7.5), ADR-025 (+поля `l10n`,
`profiles`, `network.allowedDomains`, `writes_via_commands`, `requiresCapability`, typed
target-класс в нормативную схему манифеста §2.1; +правило глобальной уникальности `plugin_key`;
+декларация типа серверного расширения `serverExtensions:` — см. открытый пункт RV-4),
**ADR-029 Repo Topology (02 §9): `contracts/` 4→5 пакетов** (+`axioma_dev_sdk` meta-пакет,
ADR-032) — «20 членов»→21; согласованные правки 02 §1/§2.1/§2.2/§2.6/§6.2 и реестра 00 §3.3
**внесены RV-8** (2026-07-07).

> **Ретро-амендменты из Фазы 04** (`04_…` §9, D-04.x — источник дельт, здесь не дублируется):
> §3 каталог extension points += typed target-класс на каждый contribution-тип + опц.
> `requiresCapability` (D-04.1) и явное «определение артефакта ≠ размещение», поле = `ext_field_def`-
> оверлей (D-04.2); §4 AXF += узел принимает **intent-роль, не color/style/px**, `density` — режим
> оболочки, форма без бизнес-кода → command-bus (D-04.3); §5.3/ADR-037 += запрет **hardcoded visual
> value** (D-04.4); §6.2 Stage-A += линт `no-hardcoded-visual` + валидаторы «блоки ⊆ словарь» (D-04.5);
> §2.4 contract kit += «AXF без visual literal», «action-bar ≤1 primary», «блоки ⊆ словарь» (D-04.6).
> ADR-025 дополнительно += `requiresCapability`, typed target-класс.

---

## 11. Провенанс

| Раздел | Основные источники |
|:---|:---|
| §0–1 Иерархия SDK, contract-first, лицензии, каналы | A1 §1 (реестры, санкционный фильтр), §2 (варианты a–d, VS Code/федеративный прецедент), §5 (Sentry/Elastic: SDK всегда пермиссивный); V4 #4 (source-centric подтверждён на Dart 3.12); 02 §1.1, §2.2, §8.3, ADR-024; D30 |
| §2 Анатомия модуля, манифест, DX | 02 §4.4 (формат пакета), §7.7 (шаблон), ADR-025; A5 C-6 (унификация трёх форматов манифеста), b.2 (дыры: CLI/testing kit/доки — закрыты здесь); A3 §4.2 (contributes); R6 §1.2f (JIT hot reload — dev-only); A2 §4 (`engines.vscode` → `host`) |
| §3 Extension points | A3 §4 (каталог, VS Code contribution points, слоты vs xpath); 01 §5 (`ext_field_def`, ADR-017); канон axioma_router/ui/mcp (через A5 b.1); A2 §1 (Shopify targets) |
| §4 AXF | A3 §1 (reactive_forms — V4 #19), §3 (уроки Odoo/1С/Frappe/Salesforce/Retool/JSONForms), §5 (чек-лист конструктора), §6 (пример формы, принципы); 02 ADR-028; R4 (1С-боли) |
| §5 Серверная логика | A4 §4 (типы a–d, dart_eval 10–50x — V4 #10, WASM R&D — V4 #15, Shopify Functions), §6.1 (матрица); A2 §9.2 (маршрутизация по доверию); 02 §8.2, ADR-027; R6 §1 (AOT-ограничения) |
| §6 RegHub-конвейер, монетизация | Канон RegHub (стадии, ADR-001..006 — через A5 §c); A2 §4 (VS Code: подпись+детонация+block list), §2 (1С:Фреш аудит), §8 (rev-share коридор 15–20%, V4 #16/#17), TL;DR-6 (биллинг обязателен); A4 §5 (entitlement/usage/settlement); 02 §6.3 (battery-included, per-plan образы) |
| §7 Безопасность | A2 §5–6 (Figma «песочница vs ревью», WordPress 97%), §4 (block list); 01 §4.2 (TUF `.atcp`), §5.2 (namespace-изоляция); A5 e.2-4 (раздельность подписей → ADR-024); D33 (данные не удаляются) |
| §8 Roadmap | D15/D20 (v1 battery-included → v2 server-driven); A3 §2 (SDUI-статус 2026 — свой рендерер); A4 §4.1 (WASM-триггер); R6 §1.3 (три уровня расширяемости) |
| §9–10 Развилки/ADR | A5 e.2-1/-2/-5/-6 (все дыры developer-платформы получили решение или ADR-проект); 02 §8–9 (нумерация ADR продолжена с 032) |

> Все несущие внешние факты верифицированы адверсариально в `research/V4_phase2_verification.md`
> (2026-07-07): source-centric Dart (#4), dart_eval-ниша (#10), rev-share прецеденты (#16–17),
> Standard Webhooks (#18). Бывший `[UNVERIFIED]` РФ-провайдер сплит-эквайринга (§6.6, ADR-035) —
> **закрыт F-13 (UV-2 ✅) → 13 §5.2**: ЮKassa «Сплитование» (дефолт) / Т-Банк, agent-схема, RegHub=MoR.

---

*Создан 2026-07-07 (Фаза 2 дизайн-программы). Следующий шаг: ADR-раунд #2 (02 §9 + §10 здесь) →
эпики developer-платформы в статус-борд Этапа 4 (CLI, dev-host, contract kit, docs-портал,
compat-матрица «SDK × plugin» — дыры A5 b.2 заведены явно) → спайки: серверная половина
сторонних модулей (§9.5), AXF-компилятор (SP-UI-1 из A3).*
