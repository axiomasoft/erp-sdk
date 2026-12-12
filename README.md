# Axioma Platform ERP SDK v2 (Rust Core)

Layer 0 product-agnostic and jurisdiction-agnostic Rust ERP SDK foundation for the **Axioma** ecosystem (`#![forbid(unsafe_code)]`, `0` float money, `0` product tokens, `0` country tokens).

## Workspace Layout

- `crates/axioma-core` — Pure Layer 0 primitives: `PrefixedUlid` + `define_typed_id!`, 3-tier `Money` / `RationalRate` / `RoundingMode` (no `Default`), exact Hamilton `MoneyAllocation`, `search_norm`, `Redacted<T>`, RFC 8785 JCS (`serde_json_canonicalizer =0.4.1`), RFC 9457 `ProblemDetails` (`urn:axioma:problem:*`), `TenantCtx`, `RingBuffer`.
- `crates/axioma-ports` — Pure Layer 0 ports (`0` `axum`/`sqlx`/`rusqlite`/`tokio`): CQRS (`CommandBus`, `SemanticQuery`, `OutboxPort`), `DualDbSqlTx`, `SanitizedDbError`, `HumanActorProof`, `SigningIntentEnvelope` / `DocumentSigningPort`, `AtcpV2Manifest` / `PackCatalogPort`, `SyncEnvelopePort`, `LicenseHwmState` / `EntitlementPort`, `PdfRenderRequest` / `DocumentRenderPort`, `FileCustodyPort`, `OcrPort`, `TabularParserPort`, `XsdValidator`, `EgressPort`, `OsSecretStorePort`, `ExternalRetentionKeyringPort`.
- `crates/axioma-authz` — Generic authorization engine: 5 SPI traits (`AbilityCatalog`, `PersonaCatalog`, `SodRuleCatalog`, `PiiPatternDetector`, `KAnonymityGuard`), generic `Pdp`, `BoundaryFreePayloadValidator`, `HumanActorProofVerifier`, XPIA 3-layer barrier (`SpotlightingEncoder`, `FrozenPlanBounds`, `TwoSessionTaintAirlock`), streaming `PiiScrubber`, `k`-anonymity guard.
- `crates/axioma-schema-gen` — Single-source Dual-DB DDL compiler (`PostgreSQL 19 / Pg18Compat FORCE RLS` <-> `SQLite 3.54+ STRICT`) + composable `SchemaModule` registry (`AxiomaCoreSchema`, `AxiomaSyncSchema`, `AxiomaEdoSchema`, `AxiomaBankingSchema`, `AxiomaIntegrationsSchema`, `BitemporalPackPinSchema`, `LeakFreeCasSchema`).
- `crates/axioma-ci` — Anti-decay CI suite: Kahn workspace DAG + `deny.toml` check, Clean Core token/boundary ban, RFC 8785 JCS 440-vector conformance gate.
- `crates/axioma-ctx` — Progressive Rust AST slicer (`syn`) emitting deterministic RFC 8785 JCS `ast-facts.json` (`build`, `verify-freshness`, `locate`, `slice`).
- `golden-vectors/` — Cross-language golden test vectors (RFC 8785 JCS, Hamilton allocation, `CumulativeTargetPoster`, Authz PDP, bitemporal).
- `legacy/dart-v1/` — Read-only archive of Dart v1 (`v1.0-dart-final`).

## Stack & Policy

- **Toolchain:** Rust Edition 2024, Cargo `resolver = "3"`, `rustc >= 1.99.1` ([rust-toolchain.toml](rust-toolchain.toml)).
- **Dependencies:** `default-features = false` everywhere ([Cargo.toml](Cargo.toml)); supply-chain bans (`chrono`, `serde_jcs 0.1`, `duckdb`, `sea-orm`, etc.) enforced in [deny.toml](deny.toml).
- **Compatibility lanes:** 8 independent version lanes in [versions.toml](versions.toml).
- **Agent laws:** [AGENTS.md](AGENTS.md), [CLAUDE.md](CLAUDE.md), [docs/adr/](docs/adr/).

## Verification

Run the workspace checks with the toolchain pinned in `rust-toolchain.toml`. Linux builds use `pkg-config` and the libxml2 development package when no vendored tarball is supplied.

```bash
cargo fmt --all -- --check
cargo clippy --workspace --locked --all-targets -- -D warnings
cargo test --workspace --locked --no-fail-fast
cargo clippy --workspace --locked --all-targets --all-features -- -D warnings
cargo test --workspace --locked --all-features --no-fail-fast
cargo run --locked -p axioma-ci -- clean-core-gate
cargo run --locked -p axioma-ci -- jcs-gate --vectors=440
cargo run --locked -p axioma-ci -- dag-gate
```

The dependency check verifies the full `Cargo.lock` reverse-dependency graph against [deny.toml](deny.toml) and scoped upstream wrappers ([ADR-112](docs/adr/ADR-112.md)). See the [acceptance report](audits/2026-12-12/acceptance.md) for the full verification protocol. The default profile tests encrypted SQLite3MC backup and recovery. The all-features build selects SQLCipher and checks that the SQLite3MC opener rejects this different codec.

Run `bash crates/axioma-schema-gen/tests/pg19.sh` with Docker to install the generated schema twice and exercise PostgreSQL 19 policies in a disposable database. See [ADR-111](docs/adr/ADR-111.md) for installation prerequisites and archive compatibility.

> Private core. Not for public distribution.
