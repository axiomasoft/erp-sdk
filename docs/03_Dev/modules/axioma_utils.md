---
type: module-spec
project: AxiomaErpSdk
module: axioma_utils
layer: Core
deps: []
created: 2026-06-11
updated: 2026-06-11
---

# axioma_utils

**Ответственность:** примитивы без бизнес-логики — деньги, периоды, пагинация, валидаторы РФ-реквизитов. Ноль зависимостей, подключается везде.

## A. Money

Все суммы платформы — `int` в минорных единицах (копейки). `double` для денег запрещён lint-правилом на CI. Решение: [[ADR-008 Money Type]].

```dart
class Money {
  final int amountMinorUnits;   // 99900 = 999,00 ₽
  final Currency currency;
  const Money({required this.amountMinorUnits, required this.currency});

  Money operator +(Money other);     // throw при разных валютах
  Money operator -(Money other);
  Money operator *(Decimal factor);  // банковское округление half-even
  String formatted();                // "1 234,56 ₽"
}
```

Конвертация между валютами — не здесь, а в [[axioma_finance]] (CurrencyConverter с курсом на дату): `Money` намеренно не знает о курсах.

## B. DatePeriod

```dart
final q1 = DatePeriod.quarter(year: 2026, quarter: 1);  // 2026-01-01..2026-03-31
final shift = DatePeriod(from: opening, to: closing);   // кассовая смена

q1.contains(date); q1.overlaps(other); q1.splitByMonth();
```

Единый тип для отчётных периодов, смен, бюджетных интервалов — сравнение «факт/план» в [[AiFina]] оперирует одинаковыми периодами с данными из [[AiResto]].

## C. Pagination

```dart
class Pagination {
  final int page;        // 1-based
  final int perPage;     // default 50, max 200
  final String? cursor;  // keyset-режим для больших выборок
}
```

Принимается всеми list-методами репозиториев [[axioma_data]] и MCP-tools чтения.

## D. Validators

```dart
Validators.inn('7743013901');     // true — 10/12 знаков + контрольные числа
Validators.bik('044525225');      // true
Validators.ogrn('1027700132195'); // true — ОГРН/ОГРНИП
```

Используются формами документов [[axioma_ui]] (контрагент, организация) и импортом справочников; невалидный реквизит блокируется до записи в data layer.

## Используют

[[AiFina]], [[AiResto]]; внутри SDK — [[axioma_finance]] (Money), [[axioma_data]] (Pagination), [[axioma_ui]] (форматирование, маски ввода).
