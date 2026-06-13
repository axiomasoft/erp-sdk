---
type: module-spec
project: AxiomaErpSdk
module: axioma_finance
layer: Finance
deps: [axioma_core, axioma_utils, axioma_data, axioma_events]
created: 2026-06-11
updated: 2026-06-11
---

# axioma_finance

**Ответственность:** финансовое ядро — двойная запись, иммутабельность проводок, мультивалютность, НДС, audit trail. Догмы из ТЗ §11 обеспечиваются API, а не рекомендациями. Решение: [[ADR-005 Finance Immutability]].

## A. Ledger — единственная точка входа

```dart
final entry = await ledger.post(JournalEntry(
  id: uuid(),
  postedAt: clock.now(),
  debitAccountId: 'cash.main',
  creditAccountId: 'revenue.kitchen',
  amount: Money(amountMinorUnits: 152000, currency: Currency.rub),
  referenceId: order.id,          // ссылка на исходный документ
));
```

`Ledger.post()` валидирует баланс (дебет = кредит), пишет AuditTrail, эмитит `TransactionPostedEvent` ([[axioma_events]]). Других способов создать проводку нет — модуль физически не может обойти двойную запись (ТЗ §11.1, §20.1).

## B. JournalEntry — иммутабельность

```dart
class JournalEntry {
  final String id;
  final DateTime postedAt;
  final String debitAccountId;
  final String creditAccountId;
  final Money amount;
  final String? description;
  final String? referenceId;

  const JournalEntry({...});   // только const-конструктор, нет сеттеров
}
```

`UPDATE`/`DELETE` для финансовых записей запрещены на уровне [[axioma_data]] (insert-only сущность). Исправление — только сторно:

```dart
final (storno, correction) = Reversal.of(entry, reason: 'Ошибка кассира, смена №42');
await ledger.post(storno);       // оригинал остаётся в журнале навсегда
await ledger.post(correction);
```

## C. AccountBalance

```dart
final balance = await ledger.balanceOf('cash.main', at: DateTime.now());
// Money — агрегат по журналу; кэш инвалидируется TransactionPostedEvent
```

Остаток — производная от журнала, не отдельно хранимое мутабельное число: расхождение «остаток ≠ сумма проводок» невозможно.

## D. MultiCurrency

```dart
final rate = await exchangeRates.at(Currency.usd, Currency.rub, date: doc.date);
final converted = converter.convert(price, to: Currency.rub, rate: rate);
// rate фиксируется на дату документа и сохраняется в проводке
```

Курс — с фиксацией на дату/время: пересчёт задним числом не меняет исторические проводки.

## E. VatCalculator

```dart
final vat = VatCalculator.of(TaxRule.vat20).extract(grossAmount); // 20%
// Ставки: 0% / 10% / 20%; расчёт от gross и от net, банковское округление
```

## F. AuditTrail (ТЗ §11.3)

```dart
class AuditRecord {
  final String actorId;        // кто инициировал
  final DateTime at;           // когда
  final String module;         // какой модуль
  final String objectRef;      // какой объект затронут
  final String reason;         // основание корректировки
  const AuditRecord({...});    // иммутабельный, insert-only
}
```

Пишется автоматически каждым `ledger.post()` и каждым сторно; обязателен и для AI-инициированных операций ([[axioma_mcp]] передаёт actor + tool как основание).

## Используют

[[AiFina]] (основной учёт, консолидация, план счетов), [[AiResto]] (проведение оплат смены в журнал). Общее ядро = ресторанный и управленческий контуры не спорят на уровне данных (ТЗ §11.4).
