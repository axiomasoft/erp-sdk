---
name: erp-sdk-rust-executor
description: Implement Rust changes in the Axioma ERP SDK workspace, including shared primitives, CQRS wiring and PostgreSQL or SQLite adapters.
---

# ERP SDK Rust implementation

1. Read the affected crate and its callers. Look for existing SDK types, ports, DDL and fixtures before adding code. Start with the [primitives catalog](../erp-sdk-primitives-curator/references/primitives.md) and check exact exports in source.
2. Keep the platform domain product- and jurisdiction-neutral. Own shared state transitions in Rust, keep I/O in adapters and route features that use CQRS through their existing `CommandBus` or `SemanticQuery` entry points. Use workspace dependencies and respect the lints in [Cargo.toml](../../../Cargo.toml) and [clippy.toml](../../../clippy.toml).
3. Keep integer money arithmetic checked, verify currency on sums and choose `RoundingMode` explicitly. Preserve string minor units on the wire. Use the existing JCS and `ProblemDetails` implementations at the corresponding boundaries. Keep PII out of errors and telemetry.
4. For persistence changes follow the [storage guide](../../../docs/storage.md). Generate shared DDL once, preserve immutable records and use each backend's transaction and tenant-scoping conventions. Keep receipts, outbox records and domain writes in the existing unit of work.
5. Match verification to the requested scope. Start with `cargo fmt --all -- --check` and, for changed Rust crates, use `cargo check --locked -p <crate>`, `cargo clippy --locked -p <crate> --all-targets -- -D warnings` or a targeted `cargo test --locked -p <crate> <filter>` as relevant. For dependency or crate-boundary changes use the applicable `axioma-ci` gates from the [README](../../../README.md).

Consult [Rust API idioms](references/rust-idioms.md) when designing or changing public APIs.
