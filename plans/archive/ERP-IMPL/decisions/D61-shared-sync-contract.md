---
id: D61
status: accepted
date: 2026-09-27
item: P7.4
items: [P7.4]
supersedes: []
superseded_by: null
---

## Решение

Владелец разрешил: «Да, добавить общий sync-контракт у владельца» и
«делай, если это правильное решение и не повлияет на качество».
Scope P7.4 расширен на contracts/axioma_contracts/lib/src/sync/** и
contracts/axioma_contracts/lib/axioma_contracts.dart: DTO и SyncableEntity
принадлежат contracts, sync их реэкспортирует. Канон и зависимости не меняются.

## Почему

M2.1 S2 и H9 требуют контракт у общего владельца, но он отсутствует.
Реализация в sync создала бы обратную зависимость доменных адаптеров.
Проверки: строгий roundtrip/bounds, auth tenant denial, affected contracts
и workspace analyze/dependency graph.
