---
id: D74
status: accepted
date: 2026-09-28
item: P8.1
items: [P8.1]
supersedes: []
superseded_by: null
---

# D74 — missing Task repeat admission scope

## Решение

Владелец явно разрешил исправить owning Task package и довести отдельный повтор
P8.1 до результата сообщением «исправь и доделывай!!!!» от 2026-09-28 после
эскалации findings/2026-09-28-P81-repeat-admission-conflict.md. Разрешён новый
owner-bound repeat admission terminal solo item: отдельный attempt/run,
неизменные исторические outcomes, текущие design/route/authority/input gates.
Конкретный grant repeat-admission/v1 связывается отдельным accepted D75.
Продукт ERP и отложенная внешняя приёмка исключены. D73 сохранён.

## Почему

Штатный prepare после N1 и нового GREEN выявил отсутствующий API:
BATCH_STALE / TERMINAL_EVIDENCE_REQUIRED. Исправление производится в источнике
Task, доставляется штатным plugin add и проверяется до повторного prepare.
Нельзя расширять D72, подменять historical terminal evidence или обходить gates.
