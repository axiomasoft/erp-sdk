---
name: erp-sdk-spec-refiner
description: Refine a proposed Rust feature or cross-crate change in ERP SDK into a source-grounded implementation plan and acceptance checks.
---

# ERP SDK Rust design

1. Identify the public Rust, API, storage or WIT contracts affected. Check the actual caller and current workspace manifests. Use the [primitives catalog](../erp-sdk-primitives-curator/references/primitives.md) to locate reusable symbols and verify them in source.
2. Describe the minimum change to the domain, ports and adapters that delivers the behavior. For larger changes, identify stages only where each can ship with a coherent contract.
3. For dual-database changes, identify the single source of schema truth, the PostgreSQL and SQLite transaction boundaries and how existing data is handled. Resolve rounding, error mapping, tenant/org scope and retry semantics wherever they affect the feature. Use the [storage guide](../../../docs/storage.md).
4. List the changed crates, symbols to reuse, observable acceptance criteria and targeted verification commands. Include production entry points and the highest-impact boundary cases. Flag decisions that change public contracts or require a compatibility lane adjustment in [versions.toml](../../../versions.toml).
