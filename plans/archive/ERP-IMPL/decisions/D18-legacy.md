---
id: D18
date: 2026-07-27
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**§3 Routing мигрирован к канонической схеме** (колонки `Batch` · `Items` · `Model class/effort` · `Exec` · `Review` · `Почему`; `Items` — только id/диапазон, маршрут — ровно `<класс>/<effort>` без разметки). Старая форма (`Model/effort И/ИЛИ Tool`, всё в одной ячейке с `**жирным**` и прозой) не парсилась `task_contract.build` → падал pre-mutation-гейт КАЖДОГО item'а плана (обнаружено при первом `plan-run ERP-IMPL P8.1`). Заодно прописаны per-item ставки для P2 (раньше — прозой по списку SP-номеров) и P7 (frontier/high до детализации). Сквозные правила инструментов (RAG-гейт, docs-sync) вынесены из таблицы в текст под ней — они не маршрут item'а. Проверено: `task_contract.build/evaluate` даёт `allow` для P1.1/P2.10/P4.1/P5.3/P8.1/P8.2 и `block:ROUTE_UNDERSHOOT` при попытке исполнить P8.2 недобором класса или effort. RAG:— (repo-grounded: `packages/task/lib/task/task_contract.py` `_ROUTING_HEADER_CANDIDATES`, `_find_routing_row`, `_ROUTING_RANGE_RE`)

## Почему

Плановая таблица, которую не читает компилятор контракта, оставляет весь план без машинного routing-гейта: недобор модели на несущем срезе прошёл бы молча
