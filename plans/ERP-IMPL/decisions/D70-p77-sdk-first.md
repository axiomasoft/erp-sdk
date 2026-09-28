---
id: D70
status: accepted
date: 2026-09-28
item: P7.7
items: [P7.7]
supersedes: []
superseded_by: null
---

# D70 — P7.7: сначала SDK, внешняя приёмка отдельно

**Actor:** owner-directed scope clarification during admitted P7.7 run.
**Evidence:** владелец: «приемки пока не будет, надо сначала разработать этот пакет».
Route уже подтверждён provider-thread-state, gpt-6-sol/high; durable start до SDK writes.

## Решение

Executable scope P7.7 ограничен разработкой SDK support export/redaction,
локальными fault tests, repeatable soak/restore collectors и offline verifier
полного productionization evidence. Terminal GREEN относится только к этой
SDK-реализации и её локальным проверкам. Доступность законченных продуктовых
сборок не является условием разработки SDK. R1–R5/F1–F5, SP-28/SP-29 на реальных
builds, 16h hardware soak и actual product restore остаются deferred/unaccepted
в docs/contracts/productionization-acceptance.md и artifacts/P7.7/evidence.json.
Verifier обязан отвергать pending manifest; его ожидаемый exit 1 — локальная
проверка защиты от ложной приёмки, а не GREEN production evidence.

## Почему

Владелец явно отложил приёмку и поручил сначала разработать пакет. Локальное
SDK tooling можно завершить без выдуманных product builds и hardware receipts;
отложенные gates сохраняются и не засчитываются разработческими fixtures.

## Consequences

Уточняется только executable scope/acceptance P7.7, заданный D56/D65;
дизайн-канон, D16/D64/D68/OQ-3, consent, два redaction pass и production/release
boundaries сохраняются. Числовые SLO не вводятся без замера/owner decision.
SDK-only GREEN не удовлетворяет внешним prerequisite gates P7.8 и не разрешает
чужие repos, hardware operations, keys/payments/deploy/push/upload. Whole-plan
admission GREEN прошлого fingerprint не объявляется актуальным после D70;
перед следующим execution нужен штатный admission текущего fingerprint.
