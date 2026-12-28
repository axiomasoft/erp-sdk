# Axioma Platform ERP SDK v2 (Rust Core)

Layer 0 product-agnostic and jurisdiction-agnostic Rust ERP SDK foundation for the **Axioma** ecosystem (`#![forbid(unsafe_code)]`, `0` float money, `0` product tokens, `0` country tokens).

## Workspace Layout

See [ARCHITECTURE.md](ARCHITECTURE.md), [docs/sdk-pyramid.md](docs/sdk-pyramid.md), and [docs/airesto-migration.md](docs/airesto-migration.md) for the full 3-layer SDK pyramid specification.

- `crates/core` — Pure Layer 0 primitives: `PrefixedUlid` + `define_typed_id!` (`EventId`, `LeaseId`, etc.), 3-tier `Money` (checked arithmetic incl. `checked_neg`, `checked_mul_i64`, `abs_checked`, `checked_sum`) / `RationalRate` / `RoundingMode` (no `Default`), exact Hamilton `MoneyAllocation`, `search_norm`, `Redacted<T>`, RFC 8785 JCS (`serde_json_canonicalizer =0.4.1`), RFC 9457 `ProblemDetails` (`urn:axioma:problem:*`), `TenantCtx`, `RingBuffer`, `pagination`, `fencing`, `event`, `module`, `ui_ext`.
- `crates/ports` — Pure Layer 0 ports (`0` `axum`/`sqlx`/`rusqlite`/`tokio`): CQRS (`CommandBus`, `SemanticQuery`, `OutboxPort`, `cqrs_typed`), `events` (`EventBus`, `InboxPort`), `fencing` (`LeasePort`, `EpochGuardPort`, `IdempotencyStorePort`), `seat_lease`, `sql_batch`, `integrations` (`BillingPort`, `QuotaMeteringPort`, `NotificationPort`, `Webhook*Port`, `FederationBridgePort`, `SearchSourcePort`), `module` (`ErpModule`, `ModuleRegistrar`), `DualDbSqlTx`, `SanitizedDbError`, `HumanActorProof`, `SigningIntentEnvelope` / `DocumentSigningPort`, `AtcpV2Manifest` / `PackCatalogPort`, `SyncEnvelopePort`, `LicenseHwmState` / `EntitlementPort`, `PdfRenderRequest` / `DocumentRenderPort`, `FileCustodyPort`, `OcrPort`, `TabularParserPort`, `XsdValidator`, `EgressPort`, `OsSecretStorePort`, `ExternalRetentionKeyringPort`.
- `crates/authz` — Generic authorization engine: 5 SPI traits (`AbilityCatalog`, `PersonaCatalog`, `SodRuleCatalog`, `PiiPatternDetector`, `KAnonymityGuard`), generic `Pdp`, scalable `CapabilitySet` / `ModularAbilityRegistry`, fail-closed `ScopeGuard` / `PolicySnapshotProvider`, `ZeroTtlVersionedCache`, `BoundaryFreePayloadValidator`, `HumanActorProofVerifier`, XPIA 3-layer barrier (`SpotlightingEncoder`, `FrozenPlanBounds`, `TwoSessionTaintAirlock`), streaming `PiiScrubber`, `k`-anonymity guard.
- `crates/runtime` — Pure Layer 0/1 modular host runtime (`0` DB/HTTP/Tokio): `ModuleHost` / `ModuleHostBuilder` (SemVer deps, Kahn toposort, `register -> boot -> ready -> shutdown -> uninstall`), `ServiceContainer` (`Config > Module > Default`), `ModularCommandBus` / `ModularQueryBus` with middleware pipelines, `ModularEventBus` (outbox mirror + inbox dedup), `UiExtensionRegistry` (fail-closed projection + sticky kill-switch), and `in_memory` stubs.
- `crates/schema-gen` — Single-source Dual-DB DDL compiler (`PostgreSQL 19 / Pg18Compat FORCE RLS` <-> `SQLite 3.54+ STRICT`) + composable `SchemaModule` registry (`AxiomaCoreSchema`, `AxiomaSyncSchema`, `AxiomaEdoSchema`, `AxiomaBankingSchema`, `AxiomaIntegrationsSchema`, `BitemporalPackPinSchema`, `LeakFreeCasSchema`).
- `crates/ci` — Anti-decay CI suite: Kahn workspace DAG + `deny.toml` check, Clean Core token/boundary ban, RFC 8785 JCS 440-vector conformance gate.
- `crates/ctx` — Progressive Rust AST slicer (`syn`) emitting deterministic RFC 8785 JCS `ast-facts.json` (`build`, `verify-freshness`, `locate`, `slice`).
- `golden-vectors/` — Cross-language golden test vectors (RFC 8785 JCS, Hamilton allocation, `CumulativeTargetPoster`, Authz PDP, bitemporal).
- `contracts/wit/` — Versioned WebAssembly component interfaces.
- `ui/` — Thin Flutter Native and React renderers.

## Stack & Policy

- **Toolchain:** Rust Edition 2024, Cargo `resolver = "3"`, `rustc >= 1.99.1` ([rust-toolchain.toml](rust-toolchain.toml)).
- **Dependencies:** `default-features = false` everywhere ([Cargo.toml](Cargo.toml)); supply-chain bans (`chrono`, `serde_jcs 0.1`, `duckdb`, `sea-orm`, etc.) enforced in [deny.toml](deny.toml).
- **Compatibility lanes:** 8 independent version lanes in [versions.toml](versions.toml).
- **Project skills:** [.agents/skills](.agents/skills) covers Rust implementation, review, design and primitive reuse.

Platform domains stay product- and jurisdiction-neutral. Keep database and transport dependencies in adapters and business logic in Rust. Route application writes through `CommandBus` and reads through `SemanticQuery` where the feature uses CQRS.

Keep money in integer minor units with checked arithmetic, currency validation and an explicit `RoundingMode`. The wire format uses a decimal string for `minor`. Use the shared RFC 8785 JCS functions for canonical JSON and `ProblemDetails` for public errors. Reuse shared primitives and pinned libraries before adding infrastructure.

## Verification

Run the workspace checks with the toolchain pinned in `rust-toolchain.toml`. Linux builds use `pkg-config` and the libxml2 development package when no vendored tarball is supplied.

```bash
cargo fmt --all -- --check
cargo clippy --workspace --locked --all-targets -- -D warnings
cargo test --workspace --locked --no-fail-fast
cargo clippy --workspace --locked --all-targets --all-features -- -D warnings
cargo test --workspace --locked --all-features --no-fail-fast
cargo run --locked -p erp-sdk-ci -- clean-core-gate
cargo run --locked -p erp-sdk-ci -- jcs-gate --vectors=440
cargo run --locked -p erp-sdk-ci -- dag-gate
cargo deny --locked check
```

CI runs the same commands as a job graph: a quality gate (actionlint, zizmor, formatting and the `axioma-ci` gates), then both workspace feature sets, `cargo deny` and the PostgreSQL 19 check in parallel, then the required `CI gate`. Start it manually with `workflow_dispatch`; set `deep` to also scan for unused dependencies with `cargo machete`.

The dependency check verifies the full `Cargo.lock` reverse-dependency graph against [deny.toml](deny.toml), including the explicit list of upstream wrappers for `chrono` and `serde_yaml`. The default profile tests encrypted SQLite3MC backup and recovery. The all-features build selects SQLCipher and checks that the SQLite3MC opener rejects this different codec.

Run `bash crates/schema-gen/tests/pg19.sh` with Docker to install the generated schema twice and exercise PostgreSQL 19 policies in a disposable database. See the [storage guide](docs/storage.md) for installation prerequisites, tenant isolation and archive recovery.

> Private core. Not for public distribution.
