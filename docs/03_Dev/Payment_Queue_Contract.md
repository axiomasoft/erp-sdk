---
type: contract
project: AxiomaErpSdk
status: active
tags: [axioma, sync, idempotency, payment-queue, contract]
created: 2026-06-22
updated: 2026-06-22
---

# Payment Queue Contract — AxiomaErpSdk

> Единый источник истины по контракту очереди синхронизации оплат: формат
> `SyncItem`, гарантия идемпотентности, версионирование схемы. Поток —
> локальный контур [[AiResto]] → облачный контур [[AiFina]].
> Архитектурное решение: [[ADR-007 Offline-First Sync]]. Реализация очереди и
> стратегий — модуль [[axioma_sync]]. Сетевой конверт — [[API_Standards (AxiomaErpSdk)]] §5.

> [!warning] Блокер Этапа 3
> Контракт **фиксируется в Этапе 2** (M2.5 [[Master_Implementation_Plan (AxiomaErpSdk)]])
> и является блокером старта облака AiFina. До фиксации формат `SyncItem` ниже —
> рабочая спецификация, требующая согласования (см. §5 «Открытые вопросы»).

## 1. Формат `SyncItem`

Канонический транспортный конверт элемента очереди:

| Поле | Тип | Назначение |
|:---|:---|:---|
| `idempotencyKey` | `String` (uuid v7) | Уникальный ключ операции, фиксируется при `enqueue`. Защита от дублей |
| `schemaVersion` | `int` | Мажорная версия схемы `payload` ([[ADR-009 Versioning Policy]]) |
| `type` | `String` | Тип сущности: `payment`, `order`, `stock_movement` |
| `payload` | `Map<String, dynamic>` | Снапшот данных операции |
| `occurredAt` | `DateTime` (ISO 8601 UTC) | Момент исходного события на точке |

```dart
class SyncItem {
  final String idempotencyKey;   // uuid v7, фиксируется при enqueue
  final int schemaVersion;       // мажорная версия схемы payload
  final String type;             // 'payment' | 'order' | 'stock_movement'
  final Map<String, dynamic> payload;
  final DateTime occurredAt;     // ISO 8601 UTC
}
```

Денежные поля внутри `payload` — `{ amountMinorUnits: int, currency: "RUB" }`,
никогда не float ([[ADR-008 Money Type]]).

## 2. Идемпотентность

- `idempotencyKey` фиксируется один раз при `enqueue` и не меняется между ретраями.
- Повторная отправка после обрыва сети **не создаёт вторую проводку** на
  принимающей стороне.
- Приёмник ([[AiFina]]) хранит окно обработанных ключей и отвечает идемпотентно
  на повторы.
- Элемент удаляется из очереди только после подтверждения (`markSynced`); ошибки —
  `retry` с экспоненциальной задержкой.

## 3. Версионирование схемы

- `schemaVersion` — мажорная версия формата `payload`.
- Принимающая сторона поддерживает **текущую и предыдущую** мажорные схемы
  ([[ADR-009 Versioning Policy]]).
- Несовместимая версия — явная ошибка приёмника, элемент не теряется (остаётся в
  очереди до апдейта приёмника или ручного разбора).

## 4. Гарантии доставки и конфликты

- At-least-once доставка + идемпотентный приём = эффективно exactly-once на стороне [[AiFina]].
- Конфликты: базовая стратегия last-write-wins + **обязательное уведомление**
  администратора (не тихое поглощение). Детали резолвера — [[axioma_sync]] §D.
- Финансовые записи **не конфликтуют by design**: журнал append-only
  ([[ADR-005 Finance Immutability]]), сторно вместо правок.

## 5. Открытые вопросы

> [!todo] Согласовать при фиксации контракта (Этап 2)
> До рефакторинга формат `SyncItem` был описан в 3 местах с расхождениями.
> Канон выше принят как **суперсет** (`API_Standards §5` + `axioma_sync §B`),
> но требует подтверждения семантики:
> - **`type` vs `entityType`** — имя поля типа сущности. Канон: `type` (по `API_Standards`).
> - **`attempt`** — счётчик попыток ретрая (был в `axioma_sync §B`). Является ли
>   частью транспортного контракта или внутренним полем очереди? Сейчас вынесен в
>   реализацию очереди (`axioma_sync`), не в конверт. Подтвердить.
> - Точная JSON-схема `payload` по каждому `type` — задача Этапа 2.

## Тестирование

Контракт-тест `SyncItem schemaVersion` + integration-тест идемпотентности
(повторная доставка одного `idempotencyKey` не дублирует данные) — см.
[[Test_Strategy (AxiomaErpSdk)]].

## Связи

- [[ADR-007 Offline-First Sync]] — архитектурное решение
- [[axioma_sync]] — реализация очереди, стратегий, резолвера
- [[API_Standards (AxiomaErpSdk)]] — сетевой конверт и версионирование
- [[Master_Implementation_Plan (AxiomaErpSdk)]] — фиксация в Этапе 2 (блокер Этапа 3)
