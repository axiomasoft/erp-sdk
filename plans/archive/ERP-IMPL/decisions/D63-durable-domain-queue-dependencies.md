---
id: D63
status: accepted
date: 2026-09-27
item: P7.4
items: [P7.4]
supersedes: []
superseded_by: null
---

## Решение

В рамках разрешения владельца «делай как правильно, если надо больше работы
сделать, то делай. Мне важно качество, гибкость» добавлены необходимые прямые
рёбра receipt→data и assistant→data для actual durable очередей P7.4.
Scope включает owner graph/lint fixtures и точечное изменение канона §3.1.
Это уточняет D62: fiscal→data уже был в разрешённом транзитивном замыкании,
но receipt/assistant→data отсутствовали; эти два ребра требуют явной дельты графа.
SQL и механика persistence остаются только в data. Domain packages определяют
состояния и typed schema, используют host-scoped capabilities, не вводят второй
business write-path. Новых внешних dependencies нет.

LLM network capability добавлена отдельным AsyncLlmProvider. Существующий
синхронный LLMProvider и чужой agentools_bridge остаются совместимыми;
SynchronousLlmAdapter обеспечивает переход existing provider→async consumer.
Сетевой provider никогда не имитирует синхронный inference и не исполняет tools.

## Почему

Receipt и assistant должны сохранять immutable intent и recovery journal в одной
транзакции с tenant/CAS. Направление к data сохраняет ацикличность, ownership и
проверяемое recovery. Реэкспорты или неявные зависимости скрыли бы фактический граф.
Дельта канона требует обновления fingerprint design audit до полного GREEN item;
старый audit автоматически не переносится на этот diff.
