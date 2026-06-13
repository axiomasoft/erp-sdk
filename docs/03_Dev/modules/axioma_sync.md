---
type: module-spec
project: AxiomaErpSdk
module: axioma_sync
layer: Data
deps: [axioma_core, axioma_data, axioma_events]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_sync

**Ответственность:** идемпотентная передача накопленных offline-транзакций в облако. Главный маршрут: локальный контур [[AiResto]] → облачный контур [[AiFina]]. Решение: [[ADR-007 Offline-First Sync]].

## A. SyncQueue

```dart
class SyncQueue {
  Future<void> enqueue(SyncItem item);      // добавить (persist в локальную БД)
  Future<List<SyncItem>> dequeueAll();      // забрать пакет на отправку
  Future<void> markSynced(String itemId);   // подтвердить доставку
  Future<void> retry(String itemId);        // повторить с backoff при ошибке
}
```

Очередь персистентна ([[axioma_data]]): перезагрузка кассы не теряет неотправленные оплаты. Наполнение — реактивно, из событий:

```dart
eventBus.on<PaymentProcessedEvent>().listen((event) {
  syncQueue.enqueue(SyncItem.fromPayment(event));
});
```

## B. Идемпотентность

```dart
class SyncItem {
  final String idempotencyKey;   // uuid, фиксируется при enqueue
  final String entityType;       // 'payment', 'order', 'stock_movement'
  final Map<String, dynamic> payload;
  final int attempt;
}
```

`idempotencyKey` — защита от дублей: повторная отправка после обрыва сети не создаёт вторую проводку на принимающей стороне. Приёмник ([[AiFina]]) хранит окно обработанных ключей и отвечает идемпотентно.

## C. SyncStrategy

```dart
abstract class SyncStrategy {
  Duration get batchInterval;            // как часто отправлять пакеты
  int get batchSize;
  bool shouldSyncNow(ConnectivityState s);
}
```

Стратегия подменяема per-workspace: POS шлёт пакетами при появлении сети, фоновые справочники — по расписанию. Транспорт — поверх `BaseSdkClient` ([[axioma_core]]): auth, rate limiting, retry уже решены там.

## D. ConflictResolver

```dart
abstract class ConflictResolver {
  Resolution resolve(SyncConflict c);   // base / local / remote
}

class LastWriteWinsResolver implements ConflictResolver {
  @override
  Resolution resolve(SyncConflict c) {
    final r = c.local.updatedAt.isAfter(c.remote.updatedAt)
        ? Resolution.keepLocal(c) : Resolution.keepRemote(c);
    eventBus.emit(SyncConflictResolvedEvent(c, r));   // уведомление, не молчание
    return r;
  }
}
```

Default — last-write-wins **плюс обязательное уведомление**: конфликт логируется и показывается пользователю/администратору, а не растворяется тихо. Финансовые записи не конфликтуют by design — журнал append-only ([[axioma_finance]]), сторно вместо правок.

## E. Направления

| Поток | Содержимое |
|:---|:---|
| [[AiResto]] → [[AiFina]] | оплаты, выручка смен, складские движения |
| [[AiFina]] → [[AiResto]] | справочники: контрагенты, план счетов, цены |

[[AiFina]] — принимающая сторона основного потока: очередь живёт на точке, облако подтверждает приём.

## Используют

[[AiResto]] (источник, очередь на точке), [[AiFina]] (приёмник + распространение справочников).
