---
type: architecture
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-06-13
---

# Architecture — AxiomaErpSdk

> Приватное Dart/Flutter SDK-ядро экосистемы Axioma. Принцип **SDK-first**: сначала определяются ядро, контракты и механизмы расширения — потом продукты. Любая функциональность сначала оценивается как часть SDK, затем как часть продукта.

## 1. Пять слоёв платформы

| Слой | Содержание | Модули |
|:---|:---|:---|
| **Core** | AxiomaContext, DI, event bus, плагины, роутинг, extension points | `axioma_core`, `axioma_utils`, `axioma_events`, `axioma_plugins`, `axioma_router` |
| **Data** | Сущности, schema API, миграции, синхронизация | `axioma_data`, `axioma_sync` |
| **Finance** | Двойная запись, проводки, аудит, ограничения финансовых изменений | `axioma_finance` |
| **UI** | Сетка, виджеты, экранные контракты, фабрика интерфейсов | `axioma_ui` |
| **AI** | MCP-сервер, AI-tools, контракты вызова, права AI; клиентский AI-помощник (ввод text/voice, ASR, LLM) | `axioma_mcp`, `axioma_assistant` |

Аппаратный под-слой (`axioma_receipt`, `axioma_fiscal`) формально относится к Data/Core-инфраструктуре, но выделен отдельно из-за FFI-специфики ([[ADR-011 Hardware via FFI]]).

Продукты различаются **только** доменной настройкой, отраслевыми модулями и поверхностным UX — фундаментальные механизмы переиспользуются.

## 2. Контекст ядра — AxiomaContext

Единая точка доступа модуля к системе ([[ADR-006 Plugin Isolation]]):

```dart
abstract class AxiomaContext {
  RouterRegistry get router;        // страницы, extension points
  UiRegistry get ui;                // menu/actions, dashboard widgets
  DataLayer get data;               // schema API, репозитории
  EventBus get events;              // публикация / подписка
  McpRegistry get ai;               // регистрация AI-tools
  ServiceLocator get services;      // доменные сервисы
  Session get session;              // пользователь, права, организация, окружение
}
```

Модуль не импортирует внутренности ядра — всё через контекст. Это удерживает единые стандарты безопасности, расчётов и UI-поведения.

## 3. Структура репозитория ядра

```text
axioma_erp_sdk/
├── lib/
│   ├── sdk.dart            # barrel: core + data + finance
│   ├── ui.dart             # barrel: UI-kit
│   ├── mcp.dart            # barrel: AI-слой
│   └── src/
│       ├── core/           # context, DI, lifecycle, client framework
│       ├── events/         # event bus
│       ├── plugins/        # plugin registry, манифесты
│       ├── router/         # роутинг, extension points
│       ├── data/           # schema API, модели, миграции
│       ├── sync/           # очередь синхронизации
│       ├── finance/        # двойная запись, аудит
│       ├── receipt/        # ESC/POS
│       ├── fiscal/         # ККТ (FFI)
│       ├── ui/             # токены, grid, бизнес-виджеты
│       └── mcp/            # MCP-сервер, tools registry
├── test/
└── pubspec.yaml
```

Спецификации: [[05 - Projects/03 - OpenSource/AxiomaErpSdk/docs/03_Dev/modules/_index|modules/]].

## 4. Граф зависимостей модулей

```mermaid
flowchart BT
    utils[axioma_utils]
    core[axioma_core]
    events[axioma_events] --> core
    data[axioma_data] --> core
    data --> utils
    finance[axioma_finance] --> data
    finance --> utils
    sync[axioma_sync] --> data
    sync --> events
    plugins[axioma_plugins] --> core
    plugins --> events
    router[axioma_router] --> core
    receipt[axioma_receipt] --> core
    fiscal[axioma_fiscal] --> core
    fiscal --> events
    ui[axioma_ui] --> router
    mcp[axioma_mcp] --> plugins
    mcp --> data
    assistant[axioma_assistant] --> mcp
    assistant --> core
```

Правило: стрелки только вверх по слоям (UI/AI → Core), горизонтальные связи — через события, не прямые импорты.

## 5. Контуры исполнения

| Контур | Продукт | Backend | БД | Особенности |
|:---|:---|:---|:---|:---|
| **Cloud** | [[AiFina]] | Serverpod | PostgreSQL | Multi-tenant, приёмная сторона синхронизации |
| **Local** | [[AiResto]] | Shelf | SQLite / локальный PostgreSQL | 100% offline, FFI-железо, исходящая очередь |

SDK абстрагирует data layer и события так, что доменная логика модуля исполняется одинаково в обоих контурах ([[ADR-003 Dual Backend Serverpod-Shelf]]). Поток данных между контурами — только через идемпотентную очередь ([[ADR-007 Offline-First Sync]]).

```mermaid
flowchart LR
    subgraph Заведение [AiResto — заведение]
        POS[POS Flutter Linux] --> LS[Shelf local server]
        W[Официант mobile] --> LS
        KDS[KDS web] --> LS
        LS --> FFI[axioma_fiscal FFI → ККТ]
        LS --> Q[SyncQueue]
    end
    subgraph Облако [AiFina — cloud]
        SP[Serverpod] --> PG[(PostgreSQL)]
        OWNER[Кабинет собственника web/mobile] --> SP
    end
    Q -- "идемпотентные пакеты" --> SP
    AI[LLM-агенты] -- MCP --> LS
    AI -- MCP --> SP
```

## 6. AI-слой

MCP — единственный канал AI-доступа ([[ADR-004 AI via MCP Only]]); запись — по уровням ([[ADR-010 AI Write Tiers]]). Каждый модуль привозит свои tools в `mcp_tools.dart`; ядро отвечает за схемы, права, аудит и исполнение. Сама платформа проектируется под разработку AI-агентами — регламенты в [[Development_Process (AxiomaErpSdk)]].

## 7. Архитектурные инварианты (не подлежат компромиссу)

1. Финансовые записи append-only; правка — только сторно ([[ADR-005 Finance Immutability]])
2. Деньги — только `Money`, minor units ([[ADR-008 Money Type]])
3. Модули — только через `AxiomaContext`; raw SQL запрещён ([[ADR-006 Plugin Isolation]])
4. AI — только через MCP с tier-политикой ([[ADR-004 AI via MCP Only]], [[ADR-010 AI Write Tiers]])
5. Ядро приватное; кастомные модули не видят закрытых алгоритмов ([[ADR-002 Multi-Repo and Naming]])
6. Версии пинятся; мажор — синхронный релиз ([[ADR-009 Versioning Policy]])
