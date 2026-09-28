---
id: D52
date: 2026-09-27
status: accepted
item: P5.6
items: [P5.6]
supersedes: []
superseded_by: null
---
## Решение

Дополнить P5.6 точной query-авторизацией в существующем PDP и разрешить
минимальную проводку reporting в data facade/dialect/exports. Не переносить
org-wide RLS-супермножество в WHERE пользовательского агрегата. Владелец принял решение 2026-09-27: «по d52 давай здесь доделаем, важно чтобы все было гибко, настраиваемо». Настройка выполняется декларативным контентом и политиками; fail-closed границы сохраняются.

## Почему

Канон `plans/erp/08_Reporting_Semantic_Layer.md` §2.2/§4.1 требует runtime
проверку abilities, точный row-scope для отчёта, org-wide/row-scoped distinction,
masking и obligations. Публичный `Authz` после D51 содержит только `can`,
`canBatch`, `explain`, `effectiveAbilities`: ни один метод не выдаёт точный scope.

Проба на текущем Pdp (`artifacts/P5.6/authz-scope-probe.dart`, результат в JSON):

- employee с `resource.created_by == subject.id`: своя строка allow,
  строка owner deny, чужая организация deny;
- type-level `can(ResourceRef(type, null, org))` даёт deny.condition из-за
  отсутствующего created_by; подставлять выдуманные атрибуты строки нельзя;
- `effectiveAbilities` содержит ability, но это лишь optimistic visibility;
- generated RLS SELECT содержит OR TRUE от owner той же организации.
  Это ожидаемая семантика D51, а не дефект RLS: tenant isolation сохранена,
  окончательная проверка ресурсов остаётся у PDP. Для агрегата такого
  супермножества недостаточно, а постфильтрация прямо запрещена P5.6.

SP-18 подтверждает SQL-инъекцию exact branch-scope, но использует отдельные
fixture grants. Его README явно исключает live PDP/cache integration, full
AXF и policy-revocation races; копирование FixtureAuthz создаст второй источник
прав вместо интеграции P5.5. Проба не демонстрирует утечку в существующем
reporting runtime: продуктового reporting ещё нет.

## Предлагаемый контракт

1. Сохранить существующие методы Authz и их семантику. В contracts добавить
   отдельный opt-in интерфейс query-авторизации (`QueryAuthz` с batch-методом),
   который реализует тот же Pdp. Вход: доверенные Subject/AuthzContext и
   множество `(ability, resourceType, orgId)` для всех отношений запроса.
   Это новая публичная возможность общей грани, а не обязанность каждого
   существующего Authz-адаптера немедленно поддержать отчётность.
2. Ответ — явный Reject либо immutable разрешение, связанное с subject/org,
   context, abilities, версиями policy snapshot и сроком делегирования.
   Разрешение содержит exact row predicates по отношениям, доказанный
   org-wide либо row-scoped охват, obligations и trace. SQL, имена физических
   таблиц и caller-provided grants в этот контракт не входят. Предикат
   передаётся закрытым сериализованным AXF AST; использовать существующий
   decoder/evaluator из utils, без нового парсера и зависимости contracts→utils.
   Маппинг resource-атрибутов на колонки принадлежит доверенному reporting
   registry. Клиент SemanticQuery не передаёт permit или predicate в запросе.
3. Query-путь частично вычисляет те же источники/политики существующего PDP:
   subject/context-условия решаются runtime, resource-условия сохраняются
   в exact residual. AND внутри источника, OR между допустимыми источниками;
   делегирование учитывает scope, срок и актуальные прямые права делеганта.
   Неизвестные атрибуты и неподдержанные residual-условия → явный Reject.
   Консервативное widening до TRUE здесь запрещено. Org-wide утверждается
   только при доказанной полноте; невозможность доказать её не повышает права.
   Эта операция уточняет сокращённое «сначала can()» из 08 §2.2/§4.1 для
   агрегатов: обычный can над выдуманным ресурсом её не заменяет.
4. SQL compiler внутри data проверяет полную выразимость residual для каждого
   отношения, добавляет tenant scope и exact predicate в WHERE до агрегации.
   Если row-policy невозможно точно применить до агрегации, run возвращает
   Reject до чтения фактов. Никаких скрытых частичных итогов: org-wide метрика
   с ограниченным scope отвергается либо использует явный row_scoped_allowed.
   Column masking выполняется в SELECT; способность читать значение и
   чувствительность не выводятся из названия колонки или caller payload.
5. Obligations выполняет доверенный PEP до выдачи результата, включая
   durable auditRead. Отсутствующий исполнитель означает Reject. Explanation
   формируется из того же выполнения; compiled SQL остаётся server-side.
   Разрешение не кэшируется между запросами. Изменение policy versions или
   истечение делегирования во время выполнения не позволяет выдать результат:
   проверка актуальности перед исполнением и перед выдачей, с закрытым отказом.
   Rollup не расширяет scope и не переиспользуется между несовместимыми правами.

## Адресное дополнение Files

Кроме текущих Files P5.6 разрешить только необходимую интеграцию:

- `contracts/axioma_contracts/lib/src/context/authz.dart`, его публичный
  экспорт и contract tests: opt-in query port и SQL-free immutable DTO;
- `packages/axioma_authz/lib/src/pdp/**`, публичный экспорт и профильные
  authz tests: реализация query port тем же PDP, reuse snapshot/evaluator;
- `packages/axioma_data/lib/axioma_data.dart`,
  `packages/axioma_data/lib/src/db/axioma_database.dart`,
  `packages/axioma_data/lib/src/db/dialect/**`: фабрика, part/import/export,
  внутреннее исполнение SQL и диалектные различия. Существующая БД закрывает
  executor приватным library boundary; нового raw-query API наружу не создавать.
- `tools/perf/bin/run.dart` и нужные reporting-файлы существующего perf harness:
  адаптация заявленной команды `--suite=reporting` к продукту P5.6. Сейчас
  существуют runner.dart/suite.dart, а заявленного run.dart нет. Старый SP-17
  остаётся baseline, его число нельзя выдать за замер нового компилятора.

Схему `rpt_*`, публичные reporting DTO, definitions-as-content, версии/as_of,
simple/cumulative/ratio/derived, joins, rollup и остальные требования P5.6
не сокращать. UI/MCP transport, statutory-контент, новые пакеты, version-pin
изменения, release и deployment в это решение не входят.

## Приёмка после согласования

В дополнение к Validation P5.6 проверить exact query-scope ↔ row-by-row can
на независимом корпусе: собственные/чужие строки одной org, две org,
несколько источников, context-only и mixed predicates, deny/unknown,
делегирование/отзыв/expiry, obligations и masking. Проверить отсутствие
чтения фактов при Reject и отказ выдачи при смене policy version.

Двухролевой PG-тест обязан отличать tenant isolation от более узкого
пользовательского scope. SQLite/PG, byte equality human/MCP, generated
rollup==direct, pinned versions/as_of и P95 остаются обязательными.
Affected contracts/authz/data tests и workspace analyze — до scoped commit.
Нынешняя диагностика не является GREEN evidence P5.6.

После принятия оформить ADR, синхронизировать live item с D52 и продолжить
тот же durable run; повторную стартовую запись для attempt 1 не добавлять.
