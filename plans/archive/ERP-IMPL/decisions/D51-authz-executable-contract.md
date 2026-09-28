---
id: D51
date: 2026-09-27
status: accepted
item: P5.5
items: [P5.5]
supersedes: []
superseded_by: null
---
## Решение

Согласовать исполнимый контракт P5.5: нормативный синхронный Authz с obligations,
миграция его существующего command-bus потребителя, исправление RLS lowering и
мутационного оракула M3, сравнение двух независимых версий снапшота. Владелец принял решение 2026-09-27: «Принять D51 и продолжить (рекомендуется)».
Продуктовая реализация выполняется в P5.5; само решение не означает GREEN.

## Почему

P5.5 одновременно предписывает буквальный перенос спайков и соблюдение deep-spec,
но их контракты расходятся. Plan §2 запрещает исполнителю молча разрешать конфликт
канона с кодом. Текущее Files также не включает command-bus, без которого обязательные
obligations не доходят до handler-гейта. D41 уже разрешил evaluator в utils: для его
размещения нового архитектурного решения не требуется.

## Предлагаемые адресные уточнения

### 1. Authz и PEP

Сохранить норматив `06 §5.1`: синхронные `can`, `canBatch`, `explain`,
`effectiveAbilities` и `Decision{effect, obligations, reason, trace}`. Заменить
внутреннюю предварительную грань P4.3 `Future<AuthzDecision> can({initiator,
ability, orgId, resource})`, мигрировав ВСЕ её текущие workspace-потребители
одним согласованным изменением. Не создавать второй PDP или метод can с иной
семантикой ради совместимости предварительного порта.

Command-bus получает доверенные Subject/ResourceRef/AuthzContext через типизированный
PEP-resolver. ResourceRef строится по target команды и сохранённому ресурсу;
caller payload не считается доказательством org/владения/статуса/confirmation.
Асинхронное чтение и подготовка снапшота выполняются до синхронного PDP-вызова.
Resolver/подготовка недоступны → fail closed, handler не вызывается.
После allow и до idempotency/handler PEP исполняет obligations: reasonRequired
требует непустой reason; dualControl — сохранённого подтверждения другого
уполномоченного пользователя; confirm/auditRead без подходящего исполнителя
отклоняют команду. Trace сохраняется для allow и deny; read-audit завершается
до выдачи результата чтения. UI/MCP реализации остаются за границей P5.5.

Адресное дополнение Files: `packages/axioma_core/lib/src/commands/**`,
`packages/axioma_core/lib/axioma_core.dart`, `packages/axioma_core/test/unit/**`,
`contracts/axioma_contracts/lib/axioma_contracts.dart`,
`contracts/axioma_contracts/test/**`; для уже принятого D41 —
`packages/axioma_utils/lib/src/expr/**`, экспорт utils и тесты evaluator.
Связанные декларации зависимостей/lockfile допускаются только для этих связей,
без смены принятых version pins. При необходимости подключения authz persistence
использовать существующие публичные SchemaModule/data API; новый data API требует
отдельного обоснования, raw SQL вне axioma_data не разрешается этим решением.

### 2. RLS lowering и приёмка

В `research/24 §4.1–4.2`, `BP §5` и соответствующем brief указание
«scope == TRUE → политика не генерится» заменить на:

- tenant всегда RESTRICTIVE, ENABLE + FORCE, явный TO штатной app-role;
- для каждой команды генерируется `axg_scope_<cmd>` PERMISSIVE, включая
  `TRUE` при безусловном/полностью расширенном scope и `FALSE` при отсутствии
  источников; общий permissive ALL TRUE поверх ограниченных scope запрещён;
- USING/WITH CHECK ставятся по команде; tenant несёт оба выражения;
- GUC остаются `axioma.org_id`/`axioma.user_id`, transaction-local;
  без UUID-каста. Третий GUC `axioma.cost_center` из спайка не переносится:
  subject-dependent ЦФО вне двух GUC расширяется консервативно; литеральный
  resource.cost_center остаётся компилируемым.

M3: простое удаление WITH CHECK у FOR ALL НЕ ослабляет изоляцию — PostgreSQL
использует USING как fallback. Поэтому M3 разделить: (а) удаление явного WITH CHECK
ловит catalog/CI-diff; (б) реальное ослабление `WITH CHECK (TRUE)` ловят R7/E4
на cross-org INSERT. UPDATE дополнительно зависит от SELECT/RETURNING и проверяется
с учётом этих политик, а не объявляется заведомо пропускаемым.

E4 уточнить относительно канонического суперсета: cross-org writes всегда запрещены;
точное совпадение allow/deny внутри org требуется лишь для корпуса, где весь
проверяемый предикат, включая субъектность, выражен в RLS. Общая OR-свёртка всех
источников org из §4.1 не гарантирует `PDP.deny ⇒ RLS.deny` для каждого субъекта.
Общий тест требует `PDP.allow ⇒ RLS.allow`, E5 сохраняет направленность суперсета.
Окончательное решение внутри org остаётся у PDP, как требует `06 §6.4`.

### 3. Версии снапшота

В `research/24 §3.2` и `BP §4` заменить scalar `max(orgVersion, subjectVersion)`
на stamp `(orgVersion, subjectVersion)`: cache hit только при равенстве обеих
компонент актуальному stamp. Обе версии монотонны, bump остаётся в транзакции
мутации; адресная матрица §3.3 и транзитивное замыкание §3.4 сохраняются.
Это использует уже проверенную механику SP-13 и не вводит TTL.

Контрпример исходному алгоритму: org=10, subject=1, cached=10; отзыв роли bump
subject до 2 оставляет max=10 и ошибочный cache hit. Обратный перекос счётчиков
даёт тот же дефект при org-bump. В P9 добавить оба направления и проверку нулевых
перекомпиляций незатронутых субъектов.

### 4. Подъём спайков

Сохранить golden_vectors.json побайтово, свойства/генераторы и измеряемую семантику
спайков. Разрешить адаптацию типов и проводки к уже заданному research/24/D41
контракту: immutable/value типы, sealed obligations, структурный trace и hash через
CanonicalJson, общий AST/evaluator в utils, persistable snapshot inputs.
Требование «как есть» относится к проверяемому поведению и корпусу, а не к
копированию PoC DTO с изменяемыми коллекциями и иной trace-схемой.
Различия компилятора SP-12 (per-subject scopes, имена, третий GUC) явно учитываются
при переносе на org-wide lowering; тест точного равенства PoC не заменяет E1–E5.

## Evidence и приёмка

`artifacts/P5.5/rls-spec-probe.sql` воспроизводит restrictive-only deny, исправление
PERMISSIVE TRUE и неверный оракул M3 на PostgreSQL 16. Все synthetic объекты/роль
откатываются одной транзакцией. `version-spec-probe.py` воспроизводит stale hit
при независимых счётчиках. Логи — рядом; findings/P5.5-decision-pending.md.

Первичный источник: [PostgreSQL 16 CREATE POLICY](https://www.postgresql.org/docs/16/sql-createpolicy.html):
для допуска необходима permissive policy; у ALL/UPDATE отсутствующий WITH CHECK
наследует USING. Это проверено локальным SQL-прогоном, не только документацией.

После принятия: оформить ADR реализации, синхронизировать live P5.5 carriers
с этим решением, продолжить тот же item. GREEN по-прежнему требует P1–P9,
G1–G18, E1–E5/R1–R8 и M1–M12 с уточнённым M3, AOT p99, workspace analyze,
affected tests contracts/utils/core/data/authz. Принятие D51 само по себе
не означает готовности или безопасности продуктовой реализации.
