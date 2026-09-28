---
id: D62
status: accepted
date: 2026-09-27
item: P7.4
items: [P7.4]
supersedes: []
superseded_by: null
---

## Решение

Владелец разрешил явно объявить lower-layer зависимости:
«делай как правильно, если надо больше работы сделать, то делай.
Мне важно качество, гибкость».
Sync объявляет contracts/utils/data; fiscal и receipt — data/contracts/utils
в дополнение к существующим зависимостям. Допускаются только рёбра из
транзитивного замыкания принятой матрицы, проверяемого deps:check.
SQL/Drift mechanics остаются в data; domain packages используют typed schema
и host storage capabilities. Новых внешних библиотек и reverse dependencies нет.

## Почему

Dart depend_on_referenced_packages требует прямого объявления фактически
использованных библиотек. Искусственные реэкспорты и callback-only persistence
ухудшили бы ownership и типизацию. Явный нижележащий import сохраняет ацикличность
и даёт конкретные durable adapters для реальных потребителей.
