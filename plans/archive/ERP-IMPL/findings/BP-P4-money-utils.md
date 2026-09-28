---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - "02_Codebase_Architecture.md §2.2 (contracts/values)"
  - "02_Codebase_Architecture.md §2.4.1 (axioma_utils раскладка)"
  - "02_Codebase_Architecture.md §7.3 (error handling), §7.5 (модели/Money/Decimal)"
  - "01_Data_Model_and_Tax_Engine.md §9.1 I7 (BIGINT minor, *_nano, double запрещён)"
  - "01_Data_Model_and_Tax_Engine.md §9.2 (property-тесты, округление/границы дат)"
  - "00_MASTER_PLAN_V3.md D45 (Money = amountMinor+currency, allocate largest-remainder)"
  - "00_MASTER_PLAN_V3.md D29 (ULID поверх uuid v7, выбор пакета — спайк Фазы 0)"
items: [P1.3 (заглушки contracts), P4.1 (эпик U — utils-реализация)]
---

# Blueprint: значимые типы `axioma_contracts/values` + реализация `axioma_utils`

Транскрипция замороженного канона в код-уровень. НИЧЕГО не пересматривает; единственная
blueprint-конкретизация помечена `[BP]` по тексту.

## 1. Дерево папок (до файла)

```text
contracts/axioma_contracts/                  # zero-Flutter, zero-Drift; deps: только meta (§2.2)
├── pubspec.yaml
├── lib/
│   ├── axioma_contracts.dart                # ЕДИНСТВЕННЫЙ баррел (export src/... show ...)
│   └── src/values/
│       ├── money.dart                       # Money + CurrencyMismatchError + MoneyOverflowError
│       ├── rounding_mode.dart               # enum RoundingMode (механика; policy — axioma_tax §7.5)
│       ├── ulid.dart                        # Ulid (value-тип; генератор — в utils)
│       ├── business_date.dart               # BusinessDate (календарная дата без TZ)
│       ├── date_range.dart                  # DateRange — [from,to), to эксклюзивно
│       └── quantity.dart                    # Quantity (минимальный, valueNano + unitCode)
└── test/values/                             # P1.3: smoke; P4.1: property (см. §7)

packages/axioma_utils/                       # deps: axioma_contracts, decimal, uuid|ulid (спайк Ф0), crypto
├── pubspec.yaml
├── lib/
│   ├── axioma_utils.dart                    # баррел: re-export Money/Ulid + Clock, CanonicalJson (§2.4.1)
│   └── src/
│       ├── ids/
│       │   ├── ulid_generator.dart          # UlidGenerator + UuidV7UlidGenerator + Crockford кодек
│       │   └── testing.dart                 # FixedUlidGenerator
│       ├── money/
│       │   ├── money_decimal.dart           # extension MoneyDecimal: multiplyDecimal, divRounded
│       │   ├── allocation.dart              # extension MoneyAllocation: allocate (largest-remainder)
│       │   └── rate_nano.dart               # nanoScale, applyRateNano, rateNanoFromDecimal
│       ├── time/
│       │   ├── clock.dart                   # Clock + SystemClock
│       │   └── testing.dart                 # FixedClock
│       ├── json/
│       │   └── canonical_json.dart          # CanonicalJson (facts_hash, подписи)
│       ├── crypto/
│       │   └── hashing.dart                 # sha256Hex/sha256Bytes, constantTimeEquals
│       └── logging/                         # ВНЕ этого blueprint (obs/-сублой — SP-27, U7)
└── test/
    ├── unit/
    └── property/
        ├── money_allocation_test.dart
        ├── money_arithmetic_test.dart
        └── ulid_roundtrip_test.dart
```

Слоение (канон §2.2 + §2.4.1): значимые типы живут в `axioma_contracts` (нужны сторонним
модулям, zero-deps), `axioma_utils` их **реализационно дополняет** (Decimal-мост, allocation,
генератор Ulid) и ре-экспортирует. `contracts` НИЧЕГО не импортирует из `packages/`
(линт `axioma_contracts_isolated`).

## 2. Money — `contracts/.../values/money.dart`

Канон: D45 (amountMinor+currency, same-currency ops), I7 (BIGINT minor, double отсутствует),
§7.3 (валютное смешение в арифметике = ошибка программиста → throw, НЕ Result; бизнес-конверсия
валют — только через явный exchange-rate сервис, D45).

```dart
import 'package:meta/meta.dart';
import 'rounding_mode.dart';

/// Денежная величина: целые минорные единицы (копейки/центы) + ISO 4217 код.
/// НЕТ double-конструкторов и toDouble() — НИКОГДА (I7, custom-lint SP-9).
@immutable
final class Money implements Comparable<Money> {
  final int amountMinor;      // int64; знак разрешён (разности, сторно) [BP-1, см. ниже]
  final String currencyCode;  // ISO 4217 alpha-3, UPPERCASE ('RUB', 'USD')

  const Money(this.amountMinor, this.currencyCode);
  const Money.zero(this.currencyCode) : amountMinor = 0;

  bool get isZero => amountMinor == 0;
  bool get isNegative => amountMinor < 0;

  // ── Same-currency арифметика (guard → throw CurrencyMismatchError) ──
  Money operator +(Money other) {
    _guardCurrency(other, '+');
    return Money(amountMinor + other.amountMinor, currencyCode);
  }

  Money operator -(Money other) {
    _guardCurrency(other, '-');
    return Money(amountMinor - other.amountMinor, currencyCode);
  }

  Money operator -() => Money(-amountMinor, currencyCode); // унарная (сторно/реверс)

  /// Умножение ТОЛЬКО на int — точное, без округления.
  /// Умножение на Decimal — extension MoneyDecimal в axioma_utils (explicit RoundingMode).
  Money operator *(int factor) => Money(amountMinor * factor, currencyCode);

  bool operator >(Money o)  { _guardCurrency(o, '>');  return amountMinor > o.amountMinor; }
  bool operator >=(Money o) { _guardCurrency(o, '>='); return amountMinor >= o.amountMinor; }
  bool operator <(Money o)  { _guardCurrency(o, '<');  return amountMinor < o.amountMinor; }
  bool operator <=(Money o) { _guardCurrency(o, '<='); return amountMinor <= o.amountMinor; }

  @override
  int compareTo(Money other) {
    _guardCurrency(other, 'compareTo');
    return amountMinor.compareTo(other.amountMinor);
  }

  // Value equality: разные валюты НЕ равны (без throw) — hashCode согласован.
  @override
  bool operator ==(Object other) =>
      other is Money &&
      other.amountMinor == amountMinor &&
      other.currencyCode == currencyCode;

  @override
  int get hashCode => Object.hash(amountMinor, currencyCode);

  @override
  String toString() => 'Money($amountMinor $currencyCode)'; // НЕ форматирование UI (это l10n-слой)

  void _guardCurrency(Money other, String op) {
    if (currencyCode != other.currencyCode) {
      throw CurrencyMismatchError(op, currencyCode, other.currencyCode);
    }
  }
}

/// §7.3: смешение валют в арифметике — ошибка программиста ⇒ Error (бросать, не ловить).
final class CurrencyMismatchError extends Error {
  final String op, left, right;
  CurrencyMismatchError(this.op, this.left, this.right);
  @override
  String toString() => 'CurrencyMismatchError: Money($left) $op Money($right)';
}

/// Переполнение int64 в промежуточных вычислениях (BigInt → int fit-check).
final class MoneyOverflowError extends Error {
  final BigInt value;
  MoneyOverflowError(this.value);
}
```

`[BP-1]` Сам value-тип — знаковый (разности, сторно, кредитовые ноты). Пример канона §7.3
«отрицательный Money в конструкторе → ArgumentError» относится к **доменным** конструкторам,
требующим неотрицательности (сумма ноги журнала и т.п.) — guard ставится на их стороне.

`rounding_mode.dart` (contracts — чтобы Rounding Contract `axioma_tax` ссылался без deps):

```dart
/// Механические режимы округления. Выбор режима/scope — политика Rounding Contract
/// (axioma_tax/domain/rounding.dart, §7.5); utils дают только механику. Дефолтов НЕТ.
enum RoundingMode { halfUp, halfEven, down, up, floor, ceiling }
```

## 3. Decimal-мост + allocation — `packages/axioma_utils/src/money/`

Правила моста (I7 + §7.5):

1. `Decimal`/`Rational` — ТОЛЬКО промежуточные вычисления внутри функции. Поля, DTO, БД,
   события, сигнатуры contracts — только `int` minor / `int` nano.
2. Вход границы — int, выход — int. Округление ВСЕГДА explicit (`RoundingMode` параметром).
3. `double` запрещён полностью: нет `fromDouble`, нет `toDouble` (custom-lint SP-9).
4. Ставки хранятся `*_nano` (int, масштаб 10⁻⁹); хелперы ниже — единственный путь ставка↔Decimal.

```dart
// money_decimal.dart
import 'package:decimal/decimal.dart';
import 'package:axioma_contracts/axioma_contracts.dart';

extension MoneyDecimal on Money {
  /// amountMinor × factor с явным округлением. Промежуточно — BigInt (без потери точности).
  Money multiplyDecimal(Decimal factor, RoundingMode mode) {
    final r = factor.toRational(); // точная дробь p/q; API decimal сверить при пиннинге P1.2
    final numerator = BigInt.from(amountMinor) * r.numerator;
    return Money(checkedToInt(divRounded(numerator, r.denominator, mode)), currencyCode);
  }
}

/// Округлённое целочисленное деление numerator/denominator (denominator > 0).
/// Единственная точка округления в utils — переиспользуется multiplyDecimal и applyRateNano.
BigInt divRounded(BigInt numerator, BigInt denominator, RoundingMode mode) {
  assert(denominator > BigInt.zero);
  final q = numerator ~/ denominator;          // Dart: трункация К НУЛЮ
  final r = numerator.remainder(denominator);  // знак = знак numerator
  if (r == BigInt.zero) return q;
  final neg = numerator.isNegative;
  final twiceAbsR = r.abs() << 1;
  switch (mode) {
    case RoundingMode.down:    return q;
    case RoundingMode.up:      return neg ? q - BigInt.one : q + BigInt.one;
    case RoundingMode.floor:   return neg ? q - BigInt.one : q;
    case RoundingMode.ceiling: return neg ? q : q + BigInt.one;
    case RoundingMode.halfUp:  // .5 — от нуля
      return twiceAbsR >= denominator ? (neg ? q - BigInt.one : q + BigInt.one) : q;
    case RoundingMode.halfEven: // банковское
      final cmp = twiceAbsR.compareTo(denominator);
      if (cmp > 0 || (cmp == 0 && q.isOdd)) return neg ? q - BigInt.one : q + BigInt.one;
      return q;
  }
}

int checkedToInt(BigInt v) {
  if (!v.isValidInt) throw MoneyOverflowError(v);
  return v.toInt();
}
```

```dart
// rate_nano.dart
const int nanoScale = 1000000000; // 10^9 — масштаб всех *_nano ставок (I7)

/// amountMinor × (rateNano / 10^9) → minor, explicit rounding. BigInt промежуточно.
int applyRateNano(int amountMinor, int rateNano, RoundingMode mode) =>
    checkedToInt(divRounded(
        BigInt.from(amountMinor) * BigInt.from(rateNano), BigInt.from(nanoScale), mode));

/// Decimal-ставка → int nano. НЕ округляет: потеря точности = ArgumentError
/// (округлять ставку — ответственность источника/контент-пакета, не моста).
int rateNanoFromDecimal(Decimal rate) {
  final r = (rate * Decimal.fromInt(nanoScale)).toRational();
  if (r.denominator != BigInt.one) {
    throw ArgumentError.value(rate, 'rate', 'точнее 10^-9 — потеря точности запрещена');
  }
  return checkedToInt(r.numerator);
}

Decimal rateFromNano(int rateNano) =>
    (Decimal.fromInt(rateNano) / Decimal.fromInt(nanoScale)).toDecimal(); // точная (степень 10)
```

### 3.1 allocate — largest-remainder (D45), КОД

```dart
// allocation.dart
extension MoneyAllocation on Money {
  /// Распределяет сумму по весам БЕЗ потери минорных единиц: Σ результата == this (инвариант).
  /// Алгоритм largest-remainder: floor-доли, затем остаток раздаётся по убыванию
  /// дробного остатка; при равенстве — меньший индекс (детерминизм, §9.2 «Округление»).
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty) throw ArgumentError('weights must be non-empty');
    if (weights.any((w) => w < 0)) throw ArgumentError('weights must be >= 0');
    final totalW = weights.fold<int>(0, (a, b) => a + b);
    if (totalW == 0) throw ArgumentError('sum of weights must be > 0');

    // Знак выносим: largest-remainder считается на |amount|, знак возвращается в конце.
    final negative = amountMinor < 0;
    final total = BigInt.from(amountMinor.abs());
    final den = BigInt.from(totalW);

    final base = List<BigInt>.filled(weights.length, BigInt.zero);
    final rem = List<BigInt>.filled(weights.length, BigInt.zero);
    var assigned = BigInt.zero;
    for (var i = 0; i < weights.length; i++) {
      final exact = total * BigInt.from(weights[i]); // числитель точной доли (exact/den)
      base[i] = exact ~/ den;                        // floor (аргументы неотрицательны)
      rem[i] = exact % den;                          // «дробная часть» × den
      assigned += base[i];
    }
    var leftover = (total - assigned).toInt();       // 0 <= leftover < weights.length

    final order = List<int>.generate(weights.length, (i) => i)
      ..sort((a, b) {
        final byRem = rem[b].compareTo(rem[a]);      // убывание остатка
        return byRem != 0 ? byRem : a.compareTo(b);  // tie-break: меньший индекс
      });
    for (var k = 0; k < leftover; k++) {
      base[order[k]] += BigInt.one;
    }

    return [
      for (var i = 0; i < weights.length; i++)
        Money(checkedToInt(negative ? -base[i] : base[i]), currencyCode),
    ];
  }

  /// Поровну на n частей (расхождение ≤ 1 минорной единицы между частями).
  List<Money> allocateEvenly(int parts) => allocate(List<int>.filled(parts, 1));
}
```

Пост-условия (property-тесты §7): `Σ == вход`; `|part_i − exact_i| < 1` минорной единицы;
нулевой вес → ровно 0; повторный вызов → идентичный список.

## 4. Ulid — contracts value + utils генератор (D29)

`contracts/.../values/ulid.dart` — только value-тип и лексикографический контракт:

```dart
import 'dart:typed_data';

/// 128-битный сортируемый идентификатор. Каноническая форма — 26 символов
/// Crockford Base32, UPPERCASE. КОНТРАКТ: лексикографический порядок строк
/// == порядок 16 байт == хронологический порядок (при v7-генерации: старшие
/// 48 бит — unix-миллисекунды и в ULID-, и в uuid-v7-раскладке).
@immutable
final class Ulid implements Comparable<Ulid> {
  final String _canonical; // 26 chars, UPPER
  const Ulid._(this._canonical);

  /// Парсинг: допускает lowercase (нормализует в UPPER); первый символ ∈ [0-7]
  /// (130-битная строка кодирует 128 бит — 2 старших бита нулевые); иначе FormatException.
  factory Ulid.parse(String text);
  factory Ulid.fromBytes(Uint8List bytes16);

  Uint8List toBytes();
  DateTime get timestamp; // старшие 48 бит → DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)

  @override String toString() => _canonical;
  @override int compareTo(Ulid other) => _canonical.compareTo(other._canonical);
  // == / hashCode — по _canonical
}
```

Crockford одной строкой: алфавит `0123456789ABCDEFGHJKMNPQRSTVWXYZ` (без I/L/O/U,
case-insensitive parse без confusables-алиасов — строгий режим); **выбор пакета
(`uuid` v7 + свой кодек vs готовый `ulid`) — спайк Фазы 0 (D29), blueprint фиксирует
контракт, не пакет**.

`packages/axioma_utils/src/ids/ulid_generator.dart`:

```dart
abstract interface class UlidGenerator {
  Ulid next();
}

/// D29: генерация поверх uuid v7 — сортируемость. 16 байт v7 кодируются Crockford as-is.
final class UuidV7UlidGenerator implements UlidGenerator {
  UuidV7UlidGenerator(this._clock);
  final Clock _clock; // ms для v7 — из инжектированных часов (детерминизм тестов)
  @override
  Ulid next() => Ulid.fromBytes(_uuidV7Bytes(_clock.nowUtc())); // импл — пакет из спайка Ф0
}

// testing.dart
final class FixedUlidGenerator implements UlidGenerator {
  FixedUlidGenerator(Iterable<Ulid> sequence); // детерминированная последовательность; исчерпание → StateError
  @override Ulid next();
}
```

Кодек (эталонная семантика, если спайк выберет свой кодек поверх `uuid`):

```dart
const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

String encodeCrockford(Uint8List bytes16) {
  var v = bytes16.fold<BigInt>(BigInt.zero, (acc, b) => (acc << 8) | BigInt.from(b));
  final out = List<String>.filled(26, '0');
  for (var i = 25; i >= 0; i--) { out[i] = _alphabet[(v & BigInt.from(31)).toInt()]; v >>= 5; }
  return out.join();
}
// decode: обратная свёртка по indexOf(UPPER-нормализованный символ); длина != 26 или
// символ вне алфавита или первый символ > '7' → FormatException.
```

Заметка спайку Ф0: строгая монотонность ВНУТРИ одной миллисекунды не гарантируется spec'ом
v7 — наличие counter-бит у пакета-кандидата = критерий выбора.

## 5. Clock / BusinessDate / DateRange

`contracts/.../values/business_date.dart` + `date_range.dart` `[BP-2]`: тип `BusinessDate`
кладём в contracts (его требует `DateRange` из канонического списка values §2.2); утилиты
времени вокруг него (§2.4.1 «time/ Clock, BusinessDate, интервалы») — в utils.

```dart
/// Календарная дата без времени и TZ (валид-интервалы, периоды, даты операций).
/// TZ-семантика (P1.9-амендмент, дефолт-кандидат): бизнес-даты — в org-TZ, timestamps — UTC.
@immutable
final class BusinessDate implements Comparable<BusinessDate> {
  final int year, month, day;
  const BusinessDate(this.year, this.month, this.day);
  factory BusinessDate.parse(String yyyyMmDd);          // 'YYYY-MM-DD' | FormatException
  factory BusinessDate.ofUtc(DateTime utc);             // отбрасывает время

  BusinessDate addDays(int days);                       // через DateTime.utc (без DST-ловушек)
  int get daysSinceEpoch;                               // для интервальной арифметики
  bool isBefore(BusinessDate o); bool isAfter(BusinessDate o);
  @override int compareTo(BusinessDate o);              // (y,m,d) лексикографически
  @override String toString();                          // 'YYYY-MM-DD' (== parse round-trip)
}

/// Полуинтервал [from, to): from ВКЛЮЧИТЕЛЬНО, to ЭКСКЛЮЗИВНО, to == null → открыт (∞).
/// Семантика §9.2 «Границы дат»: valid_to = D ⇒ на D−1 действует старая версия, на D — новая.
@immutable
final class DateRange {
  final BusinessDate from;
  final BusinessDate? to;
  DateRange(this.from, this.to) {
    if (to != null && to!.compareTo(from) <= 0) throw ArgumentError('required: from < to');
  }
  bool get isOpenEnded => to == null;
  bool contains(BusinessDate d) => from.compareTo(d) <= 0 && (to == null || d.compareTo(to!) < 0);
  bool overlaps(DateRange other);        // пересечение полуинтервалов (I3 non-overlap опирается сюда)
  DateRange? intersect(DateRange other); // null если не пересекаются
}
```

`packages/axioma_utils/src/time/clock.dart` (§2.4.1: инжектируемые часы — детерминизм §3.6):

```dart
abstract interface class Clock {
  DateTime nowUtc();                              // ВСЕГДА UTC — timestamps не бывают локальными
  BusinessDate todayInOffset(Duration utcOffset); // бизнес-дата в org-TZ (MVP: fixed offset;
}                                                 //   полноценный tz — по P1.9-амендменту)

final class SystemClock implements Clock {
  const SystemClock();
  @override DateTime nowUtc() => DateTime.now().toUtc();
  @override BusinessDate todayInOffset(Duration o) => BusinessDate.ofUtc(nowUtc().add(o));
}

// testing.dart
final class FixedClock implements Clock {
  FixedClock(DateTime utc);            // ArgumentError если !utc.isUtc
  void advance(Duration d);            // сдвиг вперёд (генерация Ulid-последовательностей)
  set now(DateTime utc);
  // nowUtc()/todayInOffset() — от зафиксированного значения
}
```

DI: `Clock` — Riverpod-провайдер (`clockProvider`, override в тестах = `FixedClock`);
глобального `DateTime.now()` в коде пакетов НЕТ (custom-lint кандидат).

## 6. CanonicalJson — `packages/axioma_utils/src/json/canonical_json.dart`

Назначение: детерминированная байтовая форма JSON для `facts_hash` и подписей
(§2.4.1 json/, §7.5). Ориентир — RFC 8785 (JCS) с более строгим правилом чисел.

```dart
abstract final class CanonicalJson {
  /// Каноническая строка. Правила:
  /// 1. Ключи объектов отсортированы по байтам UTF-8 (как RFC 8785).
  /// 2. Ноль незначащих пробелов/переводов строк.
  /// 3. ЧИСЛА: только int. double/дробь → CanonicalJsonError — I7: деньги/ставки уже
  ///    int minor/nano; внешние дроби канонизируются СТРОКОЙ до входа. int → десятичная
  ///    запись без ведущих нулей и экспоненты; -0 нормализуется в 0.
  /// 4. Строки: минимальный escape (\" \\ \b \f \n \r \t; прочие control → \u00XX);
  ///    не-ASCII — сырой UTF-8 (без \uXXXX).
  /// 5. Допустимые входы: Map<String, Object?> / List / int / String / bool / null.
  ///    Всё прочее (DateTime, Money, Decimal…) → CanonicalJsonError: сериализуй в
  ///    примитивы ДО канонизации (Money → {"amountMinor": int, "currency": str}).
  /// 6. Массивы: порядок элементов сохраняется (значимый).
  static String canonicalize(Object? value);
  static Uint8List canonicalBytes(Object? value); // UTF-8 от canonicalize
}

final class CanonicalJsonError extends Error {
  final String message; final Object? offending;
  CanonicalJsonError(this.message, this.offending);
}
```

`facts_hash` (потребитель — tax-движок, подписи контент-пакетов):

```dart
// crypto/hashing.dart
String sha256Hex(Uint8List bytes);                       // package:crypto
Uint8List sha256Bytes(Uint8List bytes);
bool constantTimeEquals(List<int> a, List<int> b);       // webhooks §5.6

// употребление: factsHash = sha256Hex(CanonicalJson.canonicalBytes(facts));
```

Quantity (contracts, минимальный стаб P1.3; детализация — эпик-потребитель):

```dart
@immutable
final class Quantity {
  final int valueNano;    // количество × 10^9 (I7: double отсутствует, *_nano-паттерн)
  final String unitCode;  // код ЕИ; справочник — data-слой
  const Quantity(this.valueNano, this.unitCode);
  // +/-/compareTo — same-unit guard по образцу Money (UnitMismatchError extends Error)
}
```

## 7. Property-тесты (обязательные; каталог `test/property/`)

Раннер: `package:test` + `Random(seed)` — детерминизм CI без внешнего generативного пакета;
если Ф0/P1.2 запиннит `glados` — переписать генераторы на него, свойства НЕ менять.

```dart
// money_allocation_test.dart
import 'dart:math';
import 'package:test/test.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/axioma_utils.dart';

void main() {
  final rnd = Random(20260712); // фиксированный seed

  test('PROP: Σ allocate(weights) == вход — без потери копеек (1000 кейсов)', () {
    for (var i = 0; i < 1000; i++) {
      final amount = rnd.nextInt(1 << 31) * (rnd.nextBool() ? 1 : -1); // вкл. отрицательные
      final n = 1 + rnd.nextInt(20);
      final weights = List.generate(n, (_) => rnd.nextInt(1000));
      if (weights.every((w) => w == 0)) weights[0] = 1;
      final parts = Money(amount, 'RUB').allocate(weights);
      expect(parts.fold<int>(0, (s, p) => s + p.amountMinor), amount);
      expect(parts.length, n);
    }
  });

  test('PROP: allocate детерминирован — повтор даёт идентичный список', () { /* 2 вызова, listEquals */ });
  test('PROP: нулевой вес → ровно Money.zero', () { /* weights с нулями */ });
  test('PROP: |part_i − amount*w_i/Σw| < 1 минорной единицы', () { /* сверка с BigInt-долей */ });
  test('allocateEvenly: 100 коп / 3 = [34,33,33] (largest-remainder, tie→меньший индекс)', () {
    expect(Money(100, 'RUB').allocateEvenly(3).map((m) => m.amountMinor), [34, 33, 33]);
  });
}
```

```dart
// money_arithmetic_test.dart
void main() {
  test('PROP: ассоциативность (a+b)+c == a+(b+c); коммутативность a+b == b+a', () { /* seed-цикл */ });
  test('PROP: a + zero == a; a - a == zero; -(-a) == a', () { /* … */ });
  test('разные валюты: + / - / compareTo → CurrencyMismatchError', () {
    expect(() => Money(1, 'RUB') + Money(1, 'USD'), throwsA(isA<CurrencyMismatchError>()));
  });
  test('PROP: multiplyDecimal(halfUp) vs (halfEven) расходятся ТОЛЬКО на .5-границе', () { /* … */ });
  test('PROP: applyRateNano идемпотентен по повтору; Σ(per-line) vs per-doc ≤ n единиц (§9.2)', () { /* … */ });
}
```

```dart
// ulid_roundtrip_test.dart
void main() {
  test('PROP: round-trip parse(toString()) == identity; fromBytes(toBytes()) == identity', () { /* … */ });
  test('PROP: lowercase-парсинг нормализуется; toString() всегда UPPER 26 chars', () { /* … */ });
  test('PROP: порядок строк == порядок байт == хронология (FixedClock.advance)', () {
    // clock = FixedClock(t0); gen = UuidV7UlidGenerator(clock);
    // цикл: id = gen.next(); clock.advance(1ms) → список строго возрастает и как строки, и как байты
  });
  test('невалид: длина != 26, символ вне алфавита, первый символ > 7 → FormatException', () { /* … */ });
}
```

CanonicalJson (в `test/unit/`): одинаковые map при разном порядке вставки → идентичные байты;
double на входе → `CanonicalJsonError`; вложенные структуры; `-0`-нормализация.

## 8. Как использовать (привязка к items ERP-IMPL)

| Item | Что берётся из blueprint |
|:--|:--|
| **P1.3** (scaffold 16+5) | Файлы §1 (дерево) + типы §2/§4/§5/§6 в `contracts/axioma_contracts/lib/src/values/` — контрактные типы просты, класть СРАЗУ ЦЕЛИКОМ по сигнатурам (не UnimplementedError-стабы: код в §2 готов к копированию). Баррел экспортирует: `Money`, `RoundingMode`, `Ulid`, `BusinessDate`, `DateRange`, `Quantity`, ошибки. utils-пакет в P1.3 — пустой скелет §2.3 (папки + баррел) |
| **P4.1** (эпик U) | Полная реализация `packages/axioma_utils/src/{ids,money,time,json,crypto}` по §3–§6 + property-тесты §7. `logging/` и obs/-сублой — НЕ отсюда (SP-27). Внимание: Files-список P4.1 — `packages/axioma_utils/**`; property-тесты contracts-значений класть в utils/test (contracts — dev-dep) либо эскалировать расширение Files на `contracts/axioma_contracts/test/**` |
| **P2 спайк Ф0** | §4: выбор пакета Ulid (`uuid` v7 + кодек §4 vs `ulid`); критерий — монотонность внутри ms. Контракт (26-char Crockford UPPER, лексикографика == байты) заморожен здесь |
| **P1.9/P1.10** | `RoundingMode` — вход амендмента rounding ruble/kopek→major/minor; TZ-семантика (§5) — дефолт-кандидат org-TZ/UTC |
| Потребители | `axioma_tax`: Rounding Contract поверх `RoundingMode`+`divRounded`; `axioma_data`: Ulid PK (D29); tax facts_hash: `CanonicalJson`+`sha256Hex` |

Запреты (нарушение = блок мержа): `double` где угодно в этих пакетах (I7, SP-9);
импорт `packages/` из `contracts/` (`axioma_contracts_isolated`); неявное округление
(любой Decimal→int путь проходит `divRounded` с явным `RoundingMode`); `DateTime.now()`
мимо `Clock`.
