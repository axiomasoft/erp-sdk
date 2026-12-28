# SDK Pyramid Architecture (`erp-sdk` → `aifina-sdk` / `airesto-sdk` → products)

See the full normative specification in [docs/sdk-pyramid.md](docs/sdk-pyramid.md) and the migration blueprint for `airesto` / `airesto-sdk` in [docs/airesto-migration.md](docs/airesto-migration.md).

## Workspace Layout (4 Logical Layers, Package Names Unchanged)

All 42 Cargo workspace crates are organized into four top-level directories while keeping every `[package].name` (`erp-sdk-*`, `libsqlite3-sys`) unchanged for zero breaking changes in git-dependency consumers:

```text
kernel/        (14 crates) — Foundational core, ports, authz, runtime, storage, sandbox, host transports
  core, ports, authz, runtime, schema-gen, libsqlite3-sys, store-pg, store-sqlite,
  mode-migration, wasm-host, api, client-bridge, oem-runtime, launcher

platform/      (10 crates) — Universal 1C-grade ERP domain & authoring engines
  metadata, workflow, studio, org, parties, stock, analytics, olap, render, licensing

integrations/  (11 crates) — Optional connectors, parsers & ecosystem bridges
  edo, banking, integrations, submission, ocr, archive, content-watch, xml-xsd,
  parser-sandbox, partners, marketplace

tooling/        (7 crates) — Anti-decay CI gates, AST slicer, testkit, VOPR, chaos, CLI
  ci, ctx, cli, testkit, vopr, chaos, release-gate
```

## Strict Acyclic DAG

```text
Layer 1: axiomasoft/erp-sdk (product- & jurisdiction-agnostic)
  kernel/{core,ports,authz,runtime}
  platform/{metadata,workflow,studio,org,parties,stock,analytics,olap,render,licensing}
        ▲
Layer 2: Product SDKs (zero DB/PG/server/product/tokio deps)
  axiomasoft/aifina-sdk  (contracts, metadata, domain, forms, workflow, sdk, testing, kit, client)
  axiomasoft/airesto-sdk (symmetric blueprint documented in docs/airesto-migration.md)
        ▲
Layer 3: Host Products & External Modules
  axiomasoft/aifina  (dogfoods erp-sdk-* + aifina-sdk-*)
  axiomasoft/airesto (lockstep upgrade path; 0 breaking changes in Layer 1)
```

Dependencies point strictly upward. `erp-sdk` never depends on `aifina`, `airesto`, `billium`, `tariffler`, or any country pack.
