# P7 — Retroactive change playbook

Version: `it7-retroactive/1`. Owner: finance correction workflow host. Producers:
verified superseding rule versions; consumers: accountant approval и Ledger.
Норматив P7 — этот файл; основания
[01 §3.9/§6](../../plans/erp/01_Data_Model_and_Tax_Engine.md),
[finance-ledger](finance-ledger.md), ADR-005/014.

## Impact and draft

New knowledge → deterministic impact search → compared replay → corrective drafts
→ human approved → posted в открытом периоде либо denied/pending recovery.
Поиск по tax_calc_step.rule_version_id, заменённому новой версией с пересекающимся
valid interval; org isolation и authorized read обязательны. Freeze impact set:
original document/revision/rule versions, facts snapshot/hash, old/new knowledgeAt,
trace/results hashes и content fingerprint. «Как считали тогда» replay pinned
rules+saved facts обязан совпасть бит-в-бит; mismatch → stop/recovery, не корректировка
непроверенной базы. «Как должно быть» uses current selected knowledge с тем же
историческим facts basis; diff explicit. Report definition/mapping resolves на
report period, суммы по frozen version IDs.

## Approval and correction

AI готовит draft, не approve/post. Approval scoped actor/org/doc revisions/args hash
и TTL; changed content/revision/expired session → denial, regenerated comparison
и новое human approval. Closed original period НЕ пересчитывается и НЕ открывается
от изменения tax knowledge. Corrective docs (reversal + replacement) в текущем
открытом периоде со ссылками на original и reason; original entry/snapshot immutable.
Soft override/hard reopen — отдельные authorized period команды, не свойство
контент-пакета. Ledger.reverse copies original versions/rate/deltas без recalculation;
new posting uses explicitly selected knowledge. Freeze per-step idempotency keys:
restart после reversal возвращает original reversal, не второй; replacement отдельно
продолжается после сверки durable state. Partial correction видна оператору до
completion, не pretend atomic внешние этапы.

## Recovery and acceptance

Signed bad content исправляется supersedes pack, не удалением applied history.
Workflow host: change tax knowledge в hard-closed периоде → impact/draft permitted,
in-place post/recompute denied; approved correction в открытом периоде permitted.
Replay mismatch → denied approval, reconciliation по snapshots/trace. Interrupted
correction → resume по keys без второй reversal. Runtime UX/workflow donor не заявлен.
