---
type: standards
project: AxiomaErpSdk
created: 2026-06-11
updated: 2026-06-11
---

# API Standards — AxiomaErpSdk

> Контракты, которым обязаны следовать модули и продукты. Нарушение любого пункта — блокер на ревью.

## 1. Стандарт модуля

```text
axioma_module_example/
├── module.json        # манифест: id, версия, совместимость SDK, права, tools
├── config.dart        # регистрация в AxiomaContext
├── mcp_tools.dart     # декларация AI-tools (+ tier каждого)
├── pubspec.yaml
└── src/
    ├── models/        # сущности (schema API)
    ├── controllers/   # доменная логика, хуки
    └── views/         # экраны на SDK UI
```

`module.json` (минимум):

```json
{
  "id": "axioma_module_loyalty",
  "version": "1.0.0",
  "sdk": ">=1.2.0 <2.0.0",
  "permissions": ["data:loyalty.*", "events:PaymentProcessed", "mcp:tier1"],
  "entry": "config.dart"
}
```

## 2. Data layer

- Только schema API / репозитории; **raw SQL запрещён** — инвариант, не рекомендация.
- Сущности модуля регистрируются явно, живут в изолированном namespace (`loyalty.card`, не `card`).
- Миграции — декларативные, через ядро; ручные ALTER запрещены.
- Финансовые сущности — отдельный класс ограничений: запись только через `Ledger.post()` ([[ADR-005 Finance Immutability]]).
- Пагинация/фильтрация/сортировка — стандартными параметрами `Pagination`, `Filter` из `axioma_utils`.

## 3. События

- Имя — `<Сущность><Глагол-прош.>Event`: `OrderCreatedEvent`, `PaymentProcessedEvent`.
- События иммутабельны, несут id-ссылки и снапшот минимально достаточных полей.
- Подписка — только через `EventBus`; прямой вызов чужих контроллеров запрещён.
- Cancellable-хуки (`OrderCreating`) отделены от информационных (`OrderCreated`).

## 4. MCP-tools

- Декларация в `mcp_tools.dart`; каждый tool: имя `<домен>_<действие>` (`finance_get_account_balance`), JSON-схема аргументов, **tier** ([[ADR-010 AI Write Tiers]]), требуемые права роли.
- Ядро валидирует аргументы и права до исполнения; результат и вызов — в audit trail.
- Resources — read-only справочники (`accounts://plan`, `menu://current`).
- Tool без схемы аргументов или без tier не регистрируется (ошибка загрузки модуля).

## 5. Сетевые API продуктов

- REST-конверт: `{ data, meta, errors[] }`; ошибки — RFC 7807-стиль (code, detail, field).
- Идентификаторы — строковые (ULID), не auto-increment.
- Денежные поля — `{ amountMinorUnits: int, currency: "RUB" }`, никогда не float ([[ADR-008 Money Type]]).
- Даты — ISO 8601 UTC; локальное время — забота представления.
- Контракт очереди синхронизации (формат `SyncItem`, идемпотентность, версионирование схемы) — [[Payment_Queue_Contract]]. Принимающая сторона поддерживает текущую и предыдущую мажорные схемы ([[ADR-009 Versioning Policy]]).

## 6. UI-контракты

- Экраны собираются на `CoreResponsiveGrid` и бизнес-виджетах `axioma_ui`; произвольная верстка вне сетки — только внутри ячейки.
- Точки встраивания (меню, контекстные действия, табы, dashboard) — регистрация через `axioma_router`, позиционирование декларативное (`anchor`, `order`).
- Модуль не переопределяет токены темы; кастомизация — через слоты и параметры виджетов.

## 7. Качество кода

- Null safety, strict analyzer; публичный API — только типизированный (никаких `dynamic` в сигнатурах).
- Каждая публичная точка расширения задокументирована dartdoc + пример.
- Conventional commits; PR описывает влияние на безопасность и финансовую модель ([[Development_Process (AxiomaErpSdk)]]).
