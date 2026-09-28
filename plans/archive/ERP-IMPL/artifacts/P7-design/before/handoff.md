# HANDOFF — 2026-09-27 — after P6.4

**Sources of truth:** `phases/P6/P6.4.state.md`, `phases/P6/P6.closed.md`, `findings/P6.4-completion.md`, `artifacts/P6.4/validation.json`, `journal.jsonl`.

**Next:** design-phase: task:plan-design ERP-IMPL P7

| Параметр | Значение |
|:--|:--|
| Batch | design: P7 |
| Model | gpt-6-astra |
| Thinking | high |
| Context | continue-root |
| Суть | Детализировать скелеты P7 перед IT-5; начать с finance multi-leg и RC-контрактов, учесть D54/D55 и налоговый facts/replay контракт. |

**Done:** P6.4 product `ed4075b`: 17/17 separate properties with kiri_check, fixed seed 640017 and 500 examples/cycles, real value/command shrinking, 13 independently checked SQLite/PG golden cases, canonical amount/trace equality and negative corruption checks. Illustrative-only temporal dev seed, calendar/working week and production import guard. Tax 139 PASS; workspace analyze, scoped Melos test, format and dependency graph PASS. P6: 4/4 GREEN; eligible inline phase closure completed, phase_close_gate allow; no separately admitted audit.

**Remaining:** Authorized P6.4 scope and eligible P6 closure complete. P7 has not started; its items remain deliberate skeletons and require plan-design, never direct implementation. Next is a recommendation, outside the completed item scope; use its frontier/high route.

**Open risks:** PT-14/PT-15 — **догнать в IT-5** against actual finance Ledger/reversal adapter; current complete minimum uses real SQLite/PG data projection fixtures. Host finance adapter must provide complete committed classified journal, exact raw state and snapshots per D54/D55. Golden workflow checks ran locally; no GitHub run or branch-protection change. Seed is not regulatory content; .atcp verification/apply and production content remain later work. No residual P6 owner decision pending. Global plan-lint has two outside-P6 diagnostics: P5.3 historical write-site marker and P7.1 legacy input alias; P6 carrier/closure checks pass.

**Evidence:** `artifacts/P6.4/validation.json`, `tested-product.json`, `review.md`, `phase-close-gate.json`, golden SQLite/PG artifacts and corruption/shrinking logs; `docs/adr/ADR-104.md`, `docs/adr/ADR-105.md`.

**Workspace:** Product commit contains only the P6.4 tax test/demo lane and existing golden workflow. Foreign dirty changes and the Layout v2 migration remain. No push/release. SKM runtime remains source-owned.
