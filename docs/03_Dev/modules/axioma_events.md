---
type: module-spec
project: AxiomaErpSdk
module: axioma_events
layer: Core
deps: [axioma_core]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_events

**Ответственность:** асинхронная шина событий на Dart `Stream` — центральный реактивный механизм платформы (ТЗ §8.3). Модули влияют на UI, аналитику, синхронизацию и AI-поведение через события, без прямых зависимостей.

## A. EventBus

```dart
abstract class CoreEvent {
  final DateTime occurredAt;
  final String sourceModule;   // кто опубликовал — для аудита
}

class EventBus {
  final _controller = StreamController<CoreEvent>.broadcast();

  Stream<T> on<T extends CoreEvent>() => _controller.stream.whereType<T>();
  void emit(CoreEvent event) => _controller.add(event);
}
```

```dart
// Оплата на точке → очередь синхронизации в AiFina
eventBus.on<PaymentProcessedEvent>().listen((event) {
  syncQueue.enqueue(SyncItem.fromPayment(event));
});
```

## B. Системные события

| Событие | Когда | Потребители |
|:---|:---|:---|
| `OrderCreatedEvent` | Открытие стола / нового заказа | KDS, статистика |
| `OrderItemAddedEvent` | Добавление блюда в заказ | Движок скидок, KDS |
| `PaymentProcessedEvent` | Успешная оплата | [[axioma_fiscal]] (ККТ), [[axioma_sync]] → [[AiFina]] |
| `TransactionPostedEvent` | Проводка в журнал | AuditTrail, отчёты |

Каталог открыт: модуль объявляет событие в своём пакете, подписчики не знают об издателе. Доступ — через `context.events` ([[axioma_core]]).

## C. Правила

- События иммутабельны (`const`-конструкторы), несут данные, а не ссылки на mutable-объекты.
- Подписчик не отменяет событие — это уведомление «после факта». Отменяемые хуки (`before*`) — lifecycle hooks в [[axioma_router]].
- Ошибка подписчика не валит издателя: bus изолирует через `onError` + лог.
- Подписки модуля снимаются автоматически при его выгрузке ([[axioma_plugins]]).

## Используют

[[AiFina]] (реакция на проводки, AI-сводки по отклонениям), [[AiResto]] (KDS, скидки, фискализация, синк); внутри SDK — практически все модули.
