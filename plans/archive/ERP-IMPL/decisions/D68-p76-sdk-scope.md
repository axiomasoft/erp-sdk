---
id: D68
status: accepted
date: 2026-09-28
item: P7.6
items: [P7.6]
supersedes: []
superseded_by: null
---

# D68 — P7.6: SDK scope и отдельная внешняя приёмка

**Actor:** owner-directed, implementation/high.
**Evidence:** текущий запрос владельца `task:plan-run ERP-IMPL P7.6`,
`handoff.md`, D67; RAG:— (repository scope amendment).
Идентификатор D68 относится к ERP-IMPL; одноимённое решение дизайн-канона
о пределах импорта 1С не изменяется.

## Решение

Владелец разрешил выполнить SDK-часть P7.6 до GREEN и вынести недоступную
внешнюю приёмку в отдельный backlog. Terminal acceptance P7.6 ограничен
реализацией SDK M3.7/M3.10: RC verify/validate/apply/golden, registry,
subscription/staleness, mode-migration ETL, synthetic signed fixtures,
локальные integration tests и честный SDK readiness contract/receipt.
Реальные SP-21 vectors, production X5, независимая экспертная приёмка,
publisher→SDK clean SQLite/PG runs и AiFina M3.1–M3.12/SP-24..26/SP-30
перенесены в `docs/backlog/p76-external-acceptance.md` как deferred/unaccepted.
SDK ETL на локальных SQLite/PG fixture databases остаётся в scope; перенос
внешней приёмки не освобождает от проверки атомарности, restart, tenant
isolation, сумм, canonical hashes, exact raw и отсутствия cutover при ошибке.

## Почему

Доноры внешней приёмки недоступны, а SDK можно реализовать и проверить
независимо на synthetic fixtures. GREEN должен отражать только выполненную
работу. Проверки выбираются по риску изменения без повторных полных прогонов.

## Consequences

- Изменяется только executable acceptance P7.6 из D56/D57/D65. Канон,
  D16, ограничения D64, OQ-3, product/release gates P7.7/P7.8 сохраняются.
- Synthetic fixtures допустимы для разработки; они не являются verified
  внешним SP-21, production X5 или экспертным evidence.
- SDK readiness receipt явно отделяет SDK evidence от pending production
  и product gates. GREEN P7.6 не означает production readiness.
- Текущая provider-attested route — gpt-6-sol/high. Scoped self-check и
  affected tests обязательны; независимый review расширяется по конкретному
  риску, без циклов полного тестирования.
- Scope разрешён владельцем; execution admission пока не подтверждён.
  Новый fingerprint нельзя объявить прошедшим прежний whole-plan audit.
  Штатный `plan-work.py prepare` должен проверить admission до SDK mutations;
  его отказ не снимается этой записью. Исключение admission здесь не выдано.
