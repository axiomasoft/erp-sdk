---
name: erp-sdk-primitives-curator
description: Maintain the ERP SDK catalog of shared Rust primitives when public symbols move or reusable capabilities are added.
---

# ERP SDK primitives catalog maintenance

Check the [catalog](references/primitives.md) against each owning crate's current public exports and real callers before updating a row. Remove stale paths and describe shared behavior in one sentence per entry. Add primitives that multiple crates can use, including reusable test fixtures.

Use the source for exact signatures. For cross-crate discovery, the optional workspace index supports `cargo run --locked -p erp-sdk-ctx -- build` and `cargo run --locked -p erp-sdk-ctx -- locate <symbol>`. Keep the generated index local.
