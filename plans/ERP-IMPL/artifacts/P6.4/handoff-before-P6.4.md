# HANDOFF — 2026-09-27 — after P6.3

**Sources of truth:** `phases/P6/P6.3.state.md`, `findings/P6.3-completion.md`, `artifacts/P6.3/validation.json`, `journal.jsonl`.

**Next:** task:plan-run ERP-IMPL P6.4

| Параметр | Значение |
|:--|:--|
| Batch | solo: P6.4 |
| Model | gpt-6-sol |
| Thinking | high |
| Context | continue-root |
| Суть | Полный property/shrinking/stateful и golden/диалектный контур; dev_seed. |

**Done:** P6.3 product `b47dc78`: exact raw accumulators, immutable journal fold, atomic tenant materialization/checkpoint, full rebuild, freshness and forward migration. D55 accepted by owner; ADR-105. Tax 95 / data 102 PASS, including 500 temporal sequences per dialect; N7 500×500 emissions, N8/N9 500 cases; T-15 SQLite/PG; workspace analyze, format and guards PASS.

**Remaining:** Authorized P6.3 scope complete. P6.4 is the recommendation for this chat and has not started. Read D54/ADR-104 and D55/ADR-105; reuse the implemented calculation and payer-state APIs. P6.4 owns the full shrinking/stateful/golden lane; do not restart P6.1–P6.3.

**Open risks:** Host ProjectionSource must provide the complete committed classified tenant journal; finance adapter and posting concurrency integration remain P7. Materialization currently replaces all rows for one org atomically; no unmeasured throughput claim. Existing installations must select rawStateUpgradeAt on their schema lane and rebuild raw values from the complete journal; truncated legacy int values cannot recover precision. No owner decision pending on D55.

**Evidence:** `artifacts/P6.3/validation.json`, `review.md`, `tested-product.json`, `findings/P6.3-completion.md`, `docs/adr/ADR-105.md`.

**Workspace:** Scoped product commit contains tax, narrow data integration, tests and ADR-105. Foreign dirty changes and existing Layout v2 migration remain. No push/release. SKM runtime is source-owned; do not recreate removed plugin caches.
