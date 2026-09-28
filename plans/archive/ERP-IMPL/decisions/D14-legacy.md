---
id: D14
date: 2026-07-27
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**`docs/03_Dev/modules/*.md` не являются источником для кодовой волны** — только `plans/erp` (D2). Модуль-доки vault'а (2026-06-11, эпоха v1) материально расходятся с каноном v3: сервис-локатор вместо Riverpod, `StreamController.broadcast` вместо реестра подписок, инвертированное ребро events→core, `Money` с `formatted()`/дефолтным half-even. Items P4.1–P4.3 несут явную строку «НЕ источник» с перечнем расхождений; судьба самих доков — OQ-4 (владелец). RAG:— (repo-grounded: `docs/03_Dev/modules/{axioma_utils,axioma_events,axioma_core}.md` vs `plans/erp/02 §2.4.1–2.4.3, §7.4`)

## Почему

Скелеты P4–P7 держали эти доки в Required Reads: исполнитель реализовал бы v1-архитектуру и прошёл собственные тесты — «зелёный, но не тот продукт»
