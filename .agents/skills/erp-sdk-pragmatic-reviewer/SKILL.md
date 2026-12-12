---
name: erp-sdk-pragmatic-reviewer
description: Review an ERP SDK Rust diff for correctness, contract regressions, tenant isolation and production wiring when code review is requested.
---

# ERP SDK Rust review

Read the diff, changed code, callers and relevant tests. Use the requested scope and the current behavior of the public entry points as the review baseline.

- Check checked integer arithmetic, currency consistency, explicit rounding, wire representation and canonicalization where bytes are hashed or signed.
- Follow the real PostgreSQL and SQLite call paths. Check paired `FORCE RLS`, `TenantTx`, explicit SQLite tenant/org scope, immutable history and transaction boundaries. For retryable writes, verify receipt and outbox behavior.
- Trace registration and dispatch through the shipped constructors, buses and adapters. Check that platform APIs remain product-neutral and use existing ports and primitives.
- Assess tests by what they assert. For changed behavior, look for evidence of the success path and the failure case most likely to regress. Identify any verification gaps you encountered.

Report actionable findings in severity order. Give `file:line`, the triggering scenario and the observable impact for each finding. Use the [storage guide](../../../docs/storage.md) and [primitives catalog](../erp-sdk-primitives-curator/references/primitives.md) to verify repo-specific contracts.
