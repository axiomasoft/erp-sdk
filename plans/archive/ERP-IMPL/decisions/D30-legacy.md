---
id: D30
date: 2026-07-28
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**Дефект канона вынесен наружу, а не обойдён локально: OQ-8 + строка `Consumed` в `## 7. Contracts`.** `commands/plan-close.md`:103 разрешает closure `🟠` при `allow`/`block:ACCEPTANCE_NOT_PUBLIC`, а `lib/task/plan_lint.py`:402-435 (`_lint_write_site_codes_44`, D91/D76) то же сочетание запрещает ERROR'ом; расхождение живёт и внутри `plan-close.md` (абзац «гейт бинарен» vs строка 103), гейт при этом **не opt-in** (Meta-поле `Closure Protocol` не проверяется, вызов `plan_lint.py`:1831). Владелец дефекта — swissknifeman `packages/task`; ERP-IMPL — потребитель, править чужой SSOT из плана-потребителя запрещено (`plan-protocol` §12 «Skills — same principle», §11). ERP-IMPL резолюции НЕ ждёт: после D29 ни один его item в это сочетание не попадает (замер `research/32 §3`: 52/62 уже `allow`/`allow`, оба исключения чинятся переездом). RAG:— (repo-grounded: `plan_lint.py:402-435,1831`; `commands/plan-close.md:94-103`; `plan-protocol` §13; прогон `task_contract.evaluate` по 62 items, `research/32 §3`)

## Почему

Дефект структурный и переживёт ERP-IMPL: в него упрётся любой кросс-репо план флота, где дом плана ≠ дом deliverables. Молчаливый локальный обход оставил бы следующему плану ту же неделю разбирательств, а «починка под себя» открыла бы дыру «мой item кросс-репо ⇒ гейт выключен»
