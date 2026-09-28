---
id: D49
date: 2026-09-26
status: accepted
item: P5.4
items: [P5.4]
supersedes: []
superseded_by: null
---
## Решение

P5.4: оба диалекта используют STORED generated column, производную от
namespaced JSON ext, и обычный индекс по ней. PostgreSQL expression-index
из исходного ТЗ заменён: EXPLAIN под штатной application role с FORCE RLS
на 6000 строках воспроизводимо выбирает Seq Scan для JSON extraction/cast.
На SQLite прежний generated-column путь сохраняется. Все query predicates
используют ту же типизированную generated column. Индексы устанавливаются
только host-owned схемой/миграциями, не при tenant runtime registration.

Владелец 2026-09-26 делегировал выбор исполнителю: «на твое усмотрение,
ищи идельное решение, мне важно качество и без костылей». Выбран вариант
без LEAKPROOF-функций и нового требования superuser для их определения.
Детали и границы: `docs/adr/ADR-100.md`.

## Почему

PostgreSQL выполняет условия RLS перед non-leakproof predicates. JSON parsing
и извлечение/cast в прежнем выражении препятствуют индексному поиску под RLS.
Проверка только superuser EXPLAIN скрыла бы деградацию реального приложения.
Generated columns дают typed scalar predicate, сохраняя RLS и штатные операторы.
Физическая колонка не является самостоятельным custom field: источник значения
остаётся только ext JSON; менять её непосредственно нельзя.

Первичные источники: PostgreSQL 16 CREATE FUNCTION / CREATE POLICY:
https://www.postgresql.org/docs/16/sql-createfunction.html
https://www.postgresql.org/docs/16/sql-createpolicy.html

## Последствия

Этот source record адресно меняет PG index lowering в P5.4; дизайн-канон
`plans/erp/*` не переписывается. Данные остаются TEXT JSON с одинаковой
канонизацией на обоих движках. SQLite добавляет STORED columns через полный
migration rebuild; PG — через host migration. Оба пути сохраняют бизнес-строки.
При shared-schema PG одинаковая indexed user key имеет один deployment type;
несовместимая tenant-декларация отвергается до записи.
