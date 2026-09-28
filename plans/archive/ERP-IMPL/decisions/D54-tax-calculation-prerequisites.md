---
id: D54
date: 2026-09-27
status: accepted
item: P6.2
items: [P6.2, P6.3]
supersedes: []
superseded_by: null
---

## Решение

Разрешить необходимые предпосылки P6.2: перенести чистые методы
округления из P6.3, добавить узкий tenant-bound порт сохранения расчёта в data
и уточнить контракт полного снапшота/сырого накопителя и BracketApply.
Принято исполнителем 2026-09-27 по явному делегированию владельца в этой сессии: самостоятельно выбрать обоснованное решение P6.2 и продолжить реализацию.

## Почему

`dart run plans/ERP-IMPL/artifacts/P6.2/contract_probe.dart` проверяет реальные
типы/предикаты P6.1. Результат — `artifacts/P6.2/contract-probe.json`.
Это диагностика, а не реализация или GREEN evidence P6.2.

1. P6.2 прямо исключает реализацию `Rounding.apply`, но требует её вызова.
   `domain/rounding.dart` содержит только metadata; `apply/applyCumulative`
   отсутствуют. Заглушка или внутренний второй алгоритм не удовлетворят ТЗ.
2. `AxiomaDatabase` скрывает Drift. `OrgDataAccess` предоставляет parties,
   documents и transaction; taxContent — только чтение глобального контента.
   Порта записи `tax_calculation/tax_calc_step` нет; SQL вне data запрещён.
   D53 разрешал лишь интеграцию P6.1, не этот новый публичный порт.
3. Закрытый snapshot из research/31 §3.4 теряет incomeShares, activitySets,
   firstRegisteredPeriods, registeredYears, objectKind, specialZoneIds и
   paymentDueDate из действующих TaxFacts. Проба: доли 40/100 и 80/100 имеют
   одинаковую предусмотренную проекцию, но предикат >=50% даёт разные ответы.
   Данные activityCodes теперь scheme-qualified; голой строки кода мало.
4. `AccumulatorFact.valueMinor: int` не представляет `raw_ytd=10.4` из
   нормативного примера §4.3. Простое приведение к int разрушает cumulative
   rounding. `valueNano` тоже не определяет точность произвольной цепочки
   умножений и сейчас отсутствует в DTO.
5. §1.3 требует ровно одно из valueNano/schedule/formula; §1.4 требует
   `rule.schedule` для BracketApply внутри formula. P6.1 уже допускает такую
   пару и resolver проверяет равенство scheduleId. Буквальный XOR отвергнет
   нормативную формулу.

## Принятый контракт

- Реализовать `Rounding.apply/applyCumulative` в существующем rounding.dart
  поверх `divRounded`, строго по research/31 §4. `minorPerMajor` приходит
  из facts. P6.3 сохраняет проекции/rebuild и расширенную проверку накопительного
  свойства; никаких накопителей из calculate не писать.
- В data добавить `OrgDataAccess.taxCalculations` с двумя операциями:
  атомарное append(header, steps) и чтение по calculationId. Таблицы и поля
  фиксированы, org задаёт facet, не payload; header и все steps одной org.
  SQL остаётся приватным в data, maps не дают доступа к произвольной таблице.
  Tax-репозиторий кодирует result/snapshot; Clock и ID generator находятся
  только в infrastructure. Нет update/delete или смены authz-политики:
  это trusted host storage capability, как существующий forOrganization.
  Проверить rollback, foreign-document FK, foreign-org read и SQLite/PG parity.
- Ввести версию формата factsSnapshot и включить ВСЕ семантические поля
  действующего TaxFacts. ActivityCode — `{scheme, code}`, activitySets —
  version id, set key и immutable items. Сортировать незначимые коллекции,
  сохранять порядок lines. Никаких скрытых запросов при восстановлении facts.
  Зафиксировать roundtrip и чувствительность хэша к каждому значимому полю.
- Для `raw_ytd` добавить в AccumulatorFact отдельное optional поле
  `rawDecimal: String?` — точная каноническая десятичная запись в minor units;
  обычные базы и emitted остаются int minor. Сырая величина не Money и не
  округляется при сборке facts; calculate парсит её в Decimal. Для raw-метрики
  без этого значения — отказ, не fallback к усечённому valueMinor. В P6.3
  потребуется соответствующий точный носитель в projection/storage; это
  адресная поправка к формату накопителя, не право менять прочие деньги/ставки.
- Выбор вычисления: formula ИЛИ scalar valueNano ИЛИ самостоятельная schedule.
  В formula с BracketApply schedule допустима только как его операнд, id обязан
  совпасть; valueNano совместно с formula запрещён. Пустые/конфликтные формы
  отвергаются валидатором, calculate повторно проверяет инвариант.

## Адресное дополнение Files

`packages/axioma_tax/lib/src/domain/rounding.dart`, barrel и pubspec (только
прямая декларация уже закреплённого decimal без смены версии), текущие
tax model/decoder при необходимости строгой проверки instruction shape;
`packages/axioma_data/lib/src/db/axioma_database.dart`,
`lib/src/tenancy/org_data_access.dart`, отдельный tax calculation storage
adapter и соответствующие tests; ADR и адресные уточнения P6.2/P6.3/research/31.
Основные файлы calculate/facts/schedule/trace/repository/tests уже входят в P6.2.
Никаких новых пакетов, налоговых констант, release, push, consumer-repo изменений.

## Приёмка после согласования

Вся исходная Validation P6.2 плюс точные cumulative raw-входы, snapshot
roundtrip со всеми предикатами P6.1, BracketApply через resolver, атомарная
запись/readback и tenant isolation на SQLite/PG; affected tax/data tests,
format и workspace analyze. Scoped product commit только после зелёных проверок.
Продолжить тот же durable run; принятие D54 не означает закрытие P6.2 или P6.3.

Дополнение интеграции: ruleset сохраняет denomination параметров (minor/nano) и выбранные version-bound activity sets по rule.id; иначе calculate теряет информацию resolver. Это исправление потери входов, без изменения приоритета правил. MinorPerMajor обязателен при calculate, но optional при существующем resolver-only использовании TaxFacts.

Реализационные уточнения (без новых внешних действий): ADR-104 фиксирует current += current*rate для compound, локальный cursor для perLine-шкалы, одну rounding-эмиссию на документ для split-base и локальную raw/emitted-пару между правилами одного налога. Проверка формы выполняется при сборке TaxRuleset, до calculate; decoder формы JSON остаётся совместимым.
