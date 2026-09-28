---
id: D55
date: 2026-09-27
status: accepted
item: P6.3
items: [P6.3]
supersedes: []
superseded_by: null
---

## Решение

Принято владельцем 2026-09-27 в текущей сессии: «Принять D55 и продолжить».

Разрешить узкую data-интеграцию P6.3: tenant-bound порт записи/чтения
`tax_payer_state` и его атомарное соединение с существующим ProjectionBuilder.
Точный `rawDecimal` уже принят D54; повторного решения по арифметике нет.

## Почему

`artifacts/P6.3/contract_probe.dart` проверяет действующие декларации и APIs.
`OrgDataAccess.taxCalculations` работает только с `tax_calculation` и
`tax_calc_step`. `ProjectionBuilder` хранит JSON в `sys_projection_state`,
но не материализует `tax_payer_state`. Drift приватен, SQL вне data запрещён.
Одного нового репозитория в tax недостаточно для записи требуемой таблицы.

D54 разрешил конкретный новый append/read-порт расчётов и exact raw-носитель
для P6.3; нового публичного порта замены строк накопителя в нём нет.
Исходный Files P6.3 также не включает data. Это адресное дополнение контракта,
а не разрешение на произвольные репозитории или пересмотр D54.

## Предлагаемый исполнимый контракт

1. `OrgDataAccess.taxPayerStates` — trusted host capability, недоступная на
   authorized user facet, по образцу taxCalculations. Org определяется facet.
   Новый data-класс `TaxPayerStateStorage`: чтение строк своей организации и
   замена её disposable materialization. Фиксированная таблица/поля, проверка
   tenant payload и composite party FK; SQL/Drift остаются внутри data.
2. Tax `PayerStateRepository` использует существующий ProjectionBuilder:
   одна внешняя транзакция, его существующий org/key lock, catch-up или полный
   rebuild из нуля, затем запись tax_payer_state перед commit. Ошибка любой
   строки откатывает также checkpoint. Raw/emitted — части одного события и
   одного атомарно сохраняемого fold; эмиссия читается из журнала, не выводится
   заново из округлённой базы.
3. Журнал приходит через существующий host-owned ProjectionSource; позиции
   проверяет data. Tax adapter передаёт позицию в чистый reducer и проверяет
   org. Effective date выбирает год, новая позиция применяется и при ретро-дате.
   Повторное уведомление читает только неприменённый хвост. Привязка проводок
   будущего finance к metric deltas остаётся его интеграцией, налоговые ставки
   и политики классификации в projector не зашиваются.
4. Накопитель хранит базу/emitted как int minor, raw как nullable canonical
   `raw_decimal` TEXT (D54), без усечения. Tax schema получает AddColumn на
   host-assigned schemaVersion для существующей установки; старые raw-строки
   без точного значения должны быть перестроены из журнала, не преобразованы
   из усечённого int. Финансовая история и сохранённые расчёты не изменяются.
5. Сохранённая позиция изменения метрики и подтверждённая полнота обработки
   журнала различаются: старые facts не получают свежий watermark автоматически.
   При сборке facts из полностью обработанного snapshot можно подтвердить
   покрытие каждой выбранной метрики до checkpoint, включая no-op события.
   requiredWatermark относится только к влияющим на выбранные метрики постингам.
   calculate сохраняет проверку КАЖДОЙ метрики, а не max(sourceWatermark).

## Адресное дополнение Files

- `packages/axioma_data/lib/src/repositories/tax_payer_state.dart` (новый);
- data `axioma_data.dart`, `db/axioma_database.dart`, `tenancy/org_data_access.dart`
  только для экспорта/подключения нового порта;
- tax `infrastructure/schema/tax_schema.dart` только raw_decimal и его миграция;
- tax barrel, application/payer_state.dart, infrastructure/repositories,
  unit/property tests, уже относящиеся к deliverables P6.3.

Общий ProjectionBuilder не переписывается. Нет новых пакетов, authz-политик,
release/push, изменений consumer-репозиториев или производственного контента.

## Приёмка после согласования

Исходная Validation P6.3: N7–N9 минимум 500 воспроизводимых кейсов, серии
минимум 500 эмиссий с ретро-вставками, duplicate/storno/rebuild и T-15.
Дополнительно SQLite/PG: точный roundtrip, restart/catch-up, rollback пары
и checkpoint при ошибке, tenant isolation и foreign-party FK, миграция
существующей схемы, факт freshness после ретро. Affected tax/data tests,
format и workspace analyze. Product commit только после зелёных проверок.
