---
type: module-spec
project: AxiomaErpSdk
module: axioma_fiscal
layer: Hardware
deps: [axioma_core, axioma_events]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_fiscal

**Ответственность:** абстракция ККТ (54-ФЗ) — единый интерфейс фискального регистратора, драйверы вендоров через `dart:ffi`. Без этого модуля [[AiResto]] непродаваем в РФ. Нативная печать чека выполняет сама ККТ — [[axioma_receipt]] остаётся для нефискальной печати.

> Детали API вендорских драйверов уточняются research'ем — см. [[ADR-011 Hardware via FFI]]. Спека фиксирует контракт SDK, не байт-протоколы.

## A. FiscalDevice

```dart
abstract class FiscalDevice {
  Future<void> openShift(Cashier cashier);
  Future<FiscalResult> registerReceipt(FiscalReceipt receipt);
  Future<XReport> xReport();
  Future<ZReport> closeShift();          // Z-отчёт, закрытие смены
  Future<FnStatus> fnStatus();           // состояние фискального накопителя
}
```

Драйверы: **АТОЛ** (`libfptr10` через `dart:ffi`), **Штрих-М**, **ПИРИТ** — нативные .so/.dll биндятся в изолированном isolate, падение драйвера не валит кассу.

## B. Регистрация чека

```dart
final receipt = FiscalReceipt(
  type: FiscalType.income,            // приход / возврат прихода / коррекция
  taxSystem: TaxSystem.usnIncome,     // СНО фиксируется на чек
  items: order.items.map((i) => FiscalItem(
    name: i.title, price: i.price, qty: i.qty,
    vat: VatRate.vat20,
    paymentSubject: PaymentSubject.commodity,   // ФФД 1.2: тег 1212
    paymentMethod: PaymentMethod.fullPayment,   // ФФД 1.2: тег 1214
  )),
  payments: [FiscalPayment.card(order.total)],
);
final result = await device.registerReceipt(receipt);  // ФД, ФП, QR
```

Триггер — `PaymentProcessedEvent` ([[axioma_events]]): оплата прошла → чек регистрируется автоматически; продуктовый код фискализацию не вызывает напрямую.

## C. ФФД 1.2

Обязательные теги маппятся типами, не «магическими числами»: признак предмета расчёта (1212), признак способа расчёта (1214), маркировка (1163 — `FiscalItem.markingCode` для маркируемых товаров). Поддерживаемые СНО — enum `TaxSystem`; чек с позициями разных СНО разбивается на два фискальных документа автоматически.

## D. Офлайн-фискализация и ошибки ФН

ККТ легально работает без ОФД до **30 календарных дней** — чеки копятся в ФН и уходят при восстановлении связи. Обязанность SDK — мониторинг, не паника:

```dart
final status = await device.fnStatus();
// status.unsentDocuments  — чеки в ФН, не переданные в ОФД
// status.daysOffline      — дней без связи (порог тревоги: 25)
// status.memoryUsedPct    — заполнение ФН
```

| Состояние | Реакция SDK |
|:---|:---|
| ФН заполняется (>90%) | событие `FnNearCapacityEvent`, баннер кассиру |
| 25+ дней без ОФД | `OfdOfflineCriticalEvent`, пуш администратору |
| 30 дней без ОФД | ККТ блокирует регистрацию — SDK переводит кассу в режим «только пречеки» с явным предупреждением |
| Ошибка регистрации | retry не выполняется автоматически (риск двойного чека) — оператору диалог с диагностикой |

## E. Отчёты

`xReport()` — без гашения, в любой момент смены; `closeShift()` — Z-отчёт, гашение, эмитит `ShiftClosedEvent` → выручка смены уходит в [[axioma_sync]] → [[AiFina]].

## Используют

[[AiResto]] — кассовый контур POS. [[AiFina]] не использует (приём данных о выручке — через [[axioma_sync]]).
