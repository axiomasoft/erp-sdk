# SP-12 — подтверждён в пределах PoC

2026-09-24. Dart 3.13.4, postgres Dart 3.5.17 (lockfile), PostgreSQL 16.14
(`postgres:16-alpine`). Изолированный пакет вне workspace; продуктовые модули не меняются.

## Результат

- 40 субъектов, 2 org, 3 таблицы × 1000 строк; seed 41488.
- 96 000 сравнений точного подмножества PDP == RLS.
- 24 000 сравнений включения PDP-allow ⊆ RLS-allow для неподдерживаемых
  предикатов; 6000 намеренных дополнительных видимых строк, окончательное решение у PDP.
- Дополнительно 80 случайных комбинаций атрибутов; seed выводится тестом,
  воспроизводится через `SP12_RANDOM_SEED`.
- Проверены tenant/ownership/cost_center/state, OR источников, безусловный источник,
  NOT над неподдерживаемым выражением, отсутствие источника/атрибутов/контекста.
- INSERT/UPDATE отвергают чужой org и смену владельца при ownership-ограничении;
  DELETE фильтрует отсутствие права. Проверки идут через отдельный LOGIN без
  SUPERUSER/BYPASSRLS и без владения таблицей.
- Реальный owner без FORCE видит чужие org, с FORCE ограничен.
- CLI `bin/ci_diff.dart` возвращает 1 при добавленной или удалённой политике, 0 после
  восстановления. Каталог сверяет также изменённый WITH CHECK, роли, ENABLE/FORCE.

## Воспроизведение

```sh
docker compose -p erp-sp12 -f docker-compose.yaml up -d --wait
dart pub get --enforce-lockfile
dart analyze --fatal-infos .
dart test --reporter expanded
dart format --output=none --set-exit-if-changed lib bin test
docker compose -p erp-sp12 -f docker-compose.yaml down -v
```

Локальный одноразовый PG слушает только 127.0.0.1:55436, использует trust для
синтетических данных. Тест создаёт собственную БД и роли, затем удаляет их.
Для другого тестового PG: `SP12_PG_URL=postgresql://user:password@host:port/database`.
CLI diff вызывается с именем БД fixture: `dart run bin/ci_diff.dart <database>`;
`expected` строится компилятором на чистой схеме до сравнения с `actual`.

## Граница и отклонения brief

Источник политик и PDP общий: `model.dart` содержит типы, AST и детерминированный
оценщик; компилятор использует его же `CompiledSource`. SP-13 будет зависеть от
этого пакета. Направление path-зависимости обращено относительно эскиза brief,
чтобы выполнить P2.12 перед P2.13 без записи в Files будущего item. Имя каталога
`sp12_rls` соответствует исполнимому item (brief использует `sp12_rls_compiler`).
Дизайн SDK и его публичные контракты этим не меняются.

Тест использует seeded Random с выводом полного контрпримера, а не shrinking:
асинхронный оракул — реальная PG-сессия и общая fixture. Никаких mock-ответов PG.
Фиксированный корпус покрывает варианты источников; случайный тест варьирует строки.

RLS — tenant точно и консервативный resource scope. Некомпилируемое под NOT/OR
расширяется целиком до TRUE, conjunction сохраняет независимые ограничения.
Отсутствие permissive-источника генерирует FALSE; безусловный источник требует
permissive TRUE (пропуск такой политики в псевдокоде §5.3 дал бы default-deny).
Tenant-предикат имеет USING и WITH CHECK. Пустой GUC после SET LOCAL нормализуется
NULLIF, чтобы отсутствие контекста не совпало с пустым идентификатором.

Граница доверия: GUC задаёт доверенный PEP внутри транзакции; RLS не удостоверяет
личность клиента с произвольным SQL. Здесь нет PEP, пула, реальных политик, делегаций,
синхронизации изменения политик или промышленного механизма доставки DDL. Идентичные
user id разных org разделены в генерации. Каталог expected должен быть защищён от
изменения в CI; fixture строит его заново, app-роль не имеет DDL-прав.

Семантика проверена по первичным источникам (и поиску Perplexity 2026-09-24):
[CREATE POLICY PostgreSQL 16](https://www.postgresql.org/docs/16/sql-createpolicy.html),
[Row security](https://www.postgresql.org/docs/16/ddl-rowsecurity.html).
