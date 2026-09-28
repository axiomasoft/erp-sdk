---
id: D16
date: 2026-07-27
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**Продуктовая часть Этапа 3 (AiFina) делегирована отдельному плану** `05-Projects/01-Products/AiFina/plans/2026.07.27-AIFINA` (репо `~/projects/aifina`). В ERP-IMPL P7.6 остаётся: карта вех M3.1–M3.12 как вход делегата, SDK-держатели M3.7 (`axioma_regcontent`) и M3.10 (mode-migration ETL) и гейт «ядро готово к Этапу 3». Связь оформляется как cross-plan gate (plan-protocol §11): делегат читает Status Board ERP-IMPL, донор о нём не знает и не редактируется. RAG:— (repo-grounded: `00 §9` строки M3.1–M3.12; plan-protocol §11)

## Почему

Вехи M3.3–M3.6/M3.8/M3.9/M3.11/M3.12 дают дифф в репозитории продукта, а коммит-гейт §6 требует диффа по путям `Files` item'а: закрыть их из SDK-плана физически невозможно
