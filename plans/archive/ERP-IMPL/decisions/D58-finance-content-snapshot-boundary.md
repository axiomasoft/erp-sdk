---
id: D58
date: 2026-09-27
status: accepted
item: P7.1
items: [P7.1]
supersedes: []
superseded_by: null
---

## Решение

Принято исполнителем по явному делегированию владельца 2026-09-27:
«d58, если можешь найти решение без меня, то делай. мне важно качество, гибность».
Адресно уточнить P7.1 dossier §2.3:
согласованный immutable snapshot налогового контента закрепляется ДО write
transaction Ledger; внутри org-lock resolver использует только этот snapshot,
а финансовые facts/accumulators собираются заново до committed head H.

## Исполнимый свидетель

`artifacts/P7.1/transaction_contract_probe.dart` вызывает настоящий
TaxRuleReadRepository/TaxRuleResolver на SQLite и PG. Вне транзакции resolve
успешен; прототип с заранее закреплённым CandidateSet также резолвит внутри
write transaction на обеих БД. Прямой существующий resolver внутри
AxiomaDatabase.transaction — StateError:
`Content snapshot requires an outer transaction`. JSON сохранён рядом.

AxiomaDatabase.taxContentSnapshot требует outermost transaction. В PG он
открывает REPEATABLE READ READ ONLY. TaxRuleReadRepository.read безусловно
использует этот порт. P7 dossier §2.3 требует resolve после org-lock/period/
document/account reads и catch-up, внутри той же write transaction/connection.
READ ONLY несовместим с последующей записью, а смена isolation после queries
не является допустимым исправлением PG. Существующий integration/storage_test
отдельно проверяет отказ вложенного snapshot.

## Принятый контракт

1. Host собирает подготовительный контекст документа (dates, jurisdiction,
   regime, special zones) и immutable CandidateSet через существующий read port
   в его согласованном snapshot. Пользователь не передаёт ruleset/deltas.
2. Finance-owned локальный TaxRuleReadPort выдаёт только закреплённый CandidateSet;
   проверяет совпадение dates/fingerprint/jurisdiction/regime/zones/knowledgeAt.
   Resolver использует отдельный пустой cache на операцию и явный knowledgeAt;
   live cache не подменяет pinned content. IO/network внутри порта отсутствуют.
3. Затем Ledger начинает write transaction, org-lock, проверяет текущие права,
   idempotency и document revision/hash. Изменившийся prepared context даёт
   ConflictFailure до записи; никакого молчаливого нового resolve с другими датами.
4. Catch-up и сбор facts по H происходят под org-lock. Закреплены только версии
   контента, не значения накопителей. Resolver применяет applicability к свежим
   facts; calculate вызывается один раз. Snapshot+trace+exact emissions+groups+
   legs+audit сохраняются в одной write transaction как требует P7.1.
5. Публикация новой версии контента после pin не меняет правила данной операции.
   Исторический replay использует saved knowledgeAt/facts. Повтор idempotency
   возвращает сохранённый результат после текущей авторизации.
6. Не меняются taxContentSnapshot, его read-only/outermost гарантии, tax formulas,
   factsSnapshot v1, trace hash, shared abstract contracts или write atomicity.
   Finance adapter и тесты остаются в уже объявленных Files P7.1; новые public
   методы в data/tax не требуются.

## Почему

Это изменение явно заданного порядка и требования same-connection в dossier
§2.3, а не выбор private имени файла. Plan §2 запрещает самовольно менять
замороженный входной контракт при конфликте реализации. Skill task:plan-run
требует сохранять public contract boundaries. Исходный канон не изменён.

## Обязательные проверки

SQLite/PG: publisher меняет контент между pin и commit → использованы pinned
версии; concurrent post обновляет head до org-lock → facts пересобраны по новому H;
изменившийся документ/контекст → rollback; stale facts → refusal; replay после
supersede → byte-identical totals/trace. Вся исходная Validation P7.1 обязательна,
включая actual Ledger PT-14/PT-15 (500 cases, seed 710017) на обеих БД.

Принятие D58 не закрывает P7.1 и не разрешает внешние product/release действия.
