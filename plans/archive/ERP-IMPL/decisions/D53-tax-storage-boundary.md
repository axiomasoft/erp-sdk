---
id: D53
date: 2026-09-27
status: accepted
item: P6.1
items: [P6.1]
supersedes: []
superseded_by: null
---

## Решение

Разрешить в P6.1 недостающую интеграцию tax→data: узкий публичный порт чтения
нетемпорального налогового контента и forward-only переход прежних ref-схем
на декларации налогового модуля. `TemporalRepository.supersede/asOf` и
инварианты I3/I4/I8/I10 не менять. Принято исполнителем по делегированию владельца
2026-09-27: необходимое обоснованное решение выбирать самостоятельно, вопросы
оставлять для существенных развилок с разными продуктовыми последствиями.
Нужные чтение и миграция следуют из принятого scope P6.1; обход data или
фиктивный in-memory репозиторий не удовлетворяют его требованиям. Это не GREEN.

## Почему

P6.1 требует схемы в `axioma_tax`, чтение schedules/brackets/activity items
и темпоральные репозитории. Его Files разрешает только tax-пакет. В текущем
SDK:

- `RefSchemaModule` из data уже объявляет `ref_jurisdiction`,
  `ref_activity_set`, `ref_activity_set_item`, `ref_index_coefficient`,
  `ref_legal_source`, `ref_production_calendar`, `ref_working_week`.
  Добавление одноимённых таблиц вторым модулем отвергает `DdlPolicy`.
- Существующие ref-декларации имеют пустой `temporalKey`, int64 valid dates
  и не имеют `superseded_at`. Простое назначение ключа не делает их
  совместимыми с P5.3: `Invalid temporal column valid_from`.
  У коэффициентов отсутствует `value_minor`, у календаря — `legal_source_id`.
- `AxiomaDatabase.temporal()` предназначен только для temporalKey-таблиц.
  Его `asOf()` не читает нетемпоральные `tax_rate_schedule`, `tax_bracket`,
  элементы набора и правовые источники. В публичной data-грани нет такого
  чтения; внутренний `StorageDatabase` закрыт. `AuthzStorage.rows()` разрешает
  только `authz_*`. Reporting не является репозиторием контента резолвера.
- Публичные SchemaChange позволяют создание таблиц, добавление колонок и
  индексов; адресного перехода int64→ISO temporal ref-схем нет.

Исполнимая проба: `artifacts/P6.1/storage_boundary_probe.dart`, результат
`artifacts/P6.1/storage-boundary-probe.json`. Она проверяет реальные DdlPolicy
и RefSchemaModule; это диагностика стыка, не тест реализованного резолвера.

## Предлагаемая реализация

1. **Один владелец каждой таблицы.** `RefTaxSchemaModule` в tax предоставляет
   host-композицию с ключом `ref`: сохраняет остальные декларации существующего
   RefSchemaModule, заменяет только перечисленные налоговые ref-таблицы.
   Host выбирает этот модуль вместо прежнего RefSchemaModule; одновременно
   регистрировать оба нельзя. Зависимость `core → ref` сохраняется, data не
   импортирует tax. Формы temporal-таблиц используют `temporalColumns`,
   годовые коэффициенты — ключ `(param_key, year)` и интервал своего года;
   шкалы, брекеты и items привязаны к неизменяемым version-id владельцев.
   Колонки строго по канону; верхняя граница брекета выводится из нижней
   границы следующего, последний открыт. Не добавлять `to_minor` в БД.

2. **Узкий read-port в data.** Добавить фабрику `AxiomaDatabase.taxContent()`
   с отдельным интерфейсом чтения глобальных нетемпоральных записей:
   `schedule(id)`, `brackets(scheduleId)`, `activityItems(setVersionId)`,
   `legalSource(id)`, `jurisdictionVersion(id)` для точной исторической FK. Ответы — immutable portable column maps; domain decoding
   и строгая JSON-валидация остаются в tax. Список таблиц закрыт этими методами;
   произвольные SQL, table names, tenant-таблицы, write/delete не доступны.
   Запросы исполняются приватным Drift внутри data, порядок дочерних записей
   детерминирован. Темпоральные строки по-прежнему читаются через asOf и
   записываются только через supersede. Сборка cold/replay snapshot получает
   согласованный срез транзакцией data; на PG квалифицировать snapshot при
   конкурентном apply, не считать READ COMMITTED доказательством единого среза.

3. **Миграция без выдуманной истории.** Добавить адресную декларативную
   SchemaChange для перехода ref-таблиц. Свежая БД сразу получает новую схему;
   пустые старые scaffold-таблицы обновляются forward-only на обоих диалектах.
   При существующих строках без полного маппинга истории миграция отказывает
   до изменения данных. Не угадывать единицы прежних дат, `legal_source_id`
   или моменты замещения. Для такого развёртывания нужен отдельный явно
   предоставленный host migration; автоматический lossy conversion не входит
   в разрешение. Этот предел должен быть документирован и проверен тестом.

4. **Кэш и целостность снимка.** Сохранить CacheKey(orgId, docDate), но
   CandidateSet дополнить fingerprint всех входов, использованных при
   отборе: basis-даты, юрисдикция/спецзоны и regime, если он участвует
   в запросе. Несовпадение — miss. Applicability всегда вычисляется заново;
   replay обходит кэш. Инвалидация пакетом повышает generation, чтобы
   завершившийся старый async miss не воскресил stale candidates.
   Это уточнение к BP §6–7: одного совпадения docDate недостаточно для hit
   после фильтрации по shipment/payment и юрисдикции. Например, два чека
   одной org/docDate с разными paymentDate могут требовать разные версии.

## Адресное дополнение Files

- `packages/axioma_data/lib/src/db/axioma_database.dart`, публичный barrel;
  новый закрытый storage adapter для описанных пяти методов и snapshot;
  необходимые `db/dialect/**`, `schema/schema_module.dart`, `schema/ddl_policy.dart`,
  `migrations/**` для адресной миграции, профильные data tests.
- `packages/axioma_tax/bin/bench_resolver.dart` (уже требуется Validation,
  но отсутствует в Files), декларации зависимостей tax на принятые utils/contracts
  и соответствующий lockfile без смены версий.
- Только DTO фактов/дат/rounding metadata, необходимые для сигнатур P6.1,
  в канонических `domain/facts.dart`/`domain/rounding.dart`; арифметика
  calculate/rounding, накопители и property/golden lane остаются P6.2–P6.4.

Никаких новых пакетов, raw SQL за пределами data, изменений authz, реальных
налоговых ставок, release/push или внедрения контентного apply-конвейера.
Внешние FK (`regc_package` и прочие) требуют соответствующих host SchemaModule;
скрыто убирать ссылки ради прохождения compose нельзя.

## Приёмка

Вся Validation P6.1 плюс SQLite/PG composition, temporal read/write/replay,
чтение schedule/brackets/activity/legal-source через настоящий data-port,
fresh/empty-upgrade/populated-reject миграционные сценарии с сохранностью БД.
Кэш: одинаковые org/docDate при разных basis-дате, jurisdiction и regime;
пакет применён во время miss; replay после инвалидации; контентный снимок при
конкурентном обновлении. Проверить I10, строгий JSON decoder, tie-error,
scheme-aware activity prefix, отсутствие импорта Drift вне data.
Workspace analyze и affected data/tax tests — до scoped product commit.

После принятия: оформить ADR, адресно обновить P6.1 и продолжить тот же
durable run. Дизайн-канон и generated state вручную не переписывать.
