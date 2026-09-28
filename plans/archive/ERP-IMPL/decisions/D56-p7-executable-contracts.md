---
id: D56
date: 2026-09-27
status: accepted
item: P7
items: [P7, P7.1, P7.2, P7.3, P7.4, P7.5, P7.6, P7.7, P7.8]
supersedes: []
superseded_by: null
---
# D56 — детализация P7 и ownership интеграционных предпосылок

**Actor:** plan-design, frontier/high; запрос владельца `task:plan-design ERP-IMPL P7`.
**Evidence:** RAG:—; `research/P7-design-rag.md`, код data/tax и канон 00/01/02.

## Решение

Развернуть восемь скелетов P7 в item contracts, сохранив ID/IT mapping и scope
замороженной программы. D25 design-before-code удовлетворяется этим проходом
для спецификаций P7; исполнение отдельно, после finish/audit и входных gates.
Это принятие проектного контракта исполнителем в рамках design-запроса, не
заявление о дополнительном owner approval реализации, release или чужих repo.

P7.1 явно включает data-owned FinanceStorage/DDL enforcement и additive
TaxResult exact emissions: существующие ports этого не дают. Считать raw по
floored trace запрещено D54; source должен сохранять classified groups с одной
effectiveDate на group (реальный PayerPosting D55). Append groups и post
атомарны под org lock с commit-order positions. Хранилище остаётся в data,
налоговая арифметика — в tax; новые пакеты/обратные зависимости не добавляются.
Подробные API/алгоритмы и ограничения — `research/P7-design.md` §2.
Reopen кодируется новой close-journal записью с linkage на закрытие, original
не мутирует; это уточнение неоднозначного поля reopened_by_id, без изменения I2/I6.

P7.3 предшествует P7.2 из-за notifications/auth prerequisites 00 §12.2.
P7.5 — SDK acceptance gate внешнего publisher; P7.4/.6/.7/.8 сохраняют внешние
milestones и требуют donor evidence. Коммит SDK не закрывает продукт/publisher.
X5 подтверждается отдельно и не блокирует разработку клиента на fixtures.

## Почему

- Finance-only Files заставили бы SQL в finance либо повторить неподтверждённый
  data boundary, уже устранённый D54/D55. Узкий source-owner port решает реальную потребность.
- EventBus/noop journal не обеспечивает recovery, monotonic timestamp/ULID
  не обеспечивает commit order, один effectiveDate на документ теряет разные годы.
- Копирование существующих H9/H10 создаёт конкурирующую нормативную версию.
- Blanket ре-дизайн всех будущих продуктов либо автоматический cross-repo exec
  не требуются: контракты и evidence gates сохраняют полный scope без ложной готовности.

## Consequences

Routing P7 определён по риску и frozen contracts: P7.1/.2/.4/.6/.8
implementation/high manual/full; P7.3 implementation/medium plan-exec/light;
P7.5 frontier/high manual/full (внешняя expert/authority приёмка);
P7.7 implementation/high manual/full. Внешние невыбранные scope decisions
остаются у своих owner plans; SDK receipts не подменяют их.

Текущий проход не меняет product code, D1–D89/ADR-001..105 канон, статусы
завершённых P1–P6/P8 или чужие изменения. Новое техническое решение
реализации записывается в ADR-106 P7.1 до кода. Whole-plan finish оценит
новый fingerprint и execution sheet; прежний audit не переносится на этот diff.
