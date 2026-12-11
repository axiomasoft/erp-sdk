# Axioma Platform ERP SDK v2 — Architectural Audit, Extraction Matrix & Refactoring Plan

> **Document Status:** Principal Architecture Blueprint (Synced with Pre-PASS-2 Master Plan `03-EXECUTION-CARDS-PRE-PASS2.md` & Deep Research Reports `01..03`)
> **Scope:** Cross-repository audit of `erp-sdk` (`/home/vostrikov/projects/packages/erp-sdk`) and `aifina` (`/home/vostrikov/projects/aifina`, flattened root `Cargo.toml` / `crates/aifina-*` and `AGENTS.md`)
> **Target Audience:** Platform & Product Architects, Rust/Flutter/TypeScript Core Maintainers, Future Vertical Product Teams (`AiFina`, `AiResto`, `FlexCRM`, `WMS`, `HR`, OEMs)
> **Normative Alignment:** `erp-sdk/AGENTS.md`, `aifina/AGENTS.md`, `aifina/plan/00-ARCHITECTURE-OVERRIDE.md`, `aifina/plan/pre-pass2-architecture-unification/03-EXECUTION-CARDS-PRE-PASS2.md`

---

## Executive Summary

Today, **two disconnected realities** exist across the Axioma repositories:

1. **`erp-sdk` (Layer 0 repo)** is still **100% Dart/Flutter v1** (`0` Rust `.rs` files, `0` TypeScript `.ts`/`.tsx` files): 17 runtime packages (`packages/axioma_*`, ~72k lib LOC), 8 contract/dev packages (`contracts/axioma_*`, ~9.9k LOC), Drift + sqlite3 v3, `trina_grid_lean`, and `CLAUDE.md`/`README.md` still describing Serverpod/Shelf. It is explicitly excluded from `aifina` runtime builds.
2. **`aifina` (Layer 1 accounting product repo)** has already built the **actual production Rust v2 ERP platform** inside `crates/aifina-rs/` (**43 crates**, ~254k LOC of Rust + SQL, Rust Edition 2024, `rustc 1.99.1`, `#![forbid(unsafe_code)]`, `PG 19 FORCE RLS` + `SQLite 3.54 STRICT / sqlite3mc 2.7.1`, `Wasmtime =51.0.1`, `Typst 0.15.1`, `Managed Forms 2.0`, `VOPR` DST, plus Thin Flutter Native and Thin React 19 UI apps).

However, because those 43 crates evolved inside a single product monorepo, **universal platform engines are currently entangled with accounting/Russian statutory specifics** in concrete, measurable ways (e.g., `aifina-store-pg` at 37k LOC and `aifina-store-sqlite` at 58k LOC depend on 25–27 internal crates including `packs/ru/connector`; `aifina-schema-gen` uses `include_str!("../../aifina-store-pg/...")` and embeds 70+ product/RU/catering table files; `aifina-wasm-host` imports `aifina-studio` and binds `aifina-tax.wit`; `aifina-authz` and `aifina-licensing` hardcode accounting catalogs and HTTP routes).

This plan defines:
- A clean **5-tier acyclic Rust + Thin UI architecture** for `erp-sdk` v2 (`axioma-*`),
- A **crate-by-crate, symbol-level extraction matrix** covering all 43 `aifina-rs` crates,
- **Developer-grade API, SPI, and Clean Core naming standards** (0 product names, 0 country tokens),
- A **6-wave, zero-breakage extraction roadmap** that preserves `AiFina` PASS-1 velocity via the Facade Re-Export Strangler Pattern and validates the SDK by bootstrapping `AiResto` in Wave 5.

---

## 1. Current State Audit of `erp-sdk`

### 1.1 Exact Repository Structure & Stack

`erp-sdk` is a **pure Dart/Flutter pub workspace** (`pubspec.yaml`: Dart `^3.13.0`, Flutter `3.47.3` CI pin, Melos `^8.9.0`, Drift + `sqlite3` v3, `very_good_analysis ^10.3.0`). Verified file count: **`0` `.rs` files, `0` `.ts`/`.tsx` files**.

#### A. Runtime Packages (`packages/axioma_*` — 17 packages)

| Package | Lib Files / LOC | Test Files / LOC | Internal Dependencies | Role & v2 Disposition |
|---|---:|---:|---|---|
| `axioma_utils` | 15 / 1,491 | 10 / 1,399 | `axioma_contracts` | ULID, `MoneyAllocation`, `RateNano`, `Rfc8785Jcs`, clock, hashing → **Superseded by `axioma-core`** |
| `axioma_events` | 7 / 319 | 4 / 484 | `axioma_contracts`, `axioma_utils` | Event envelope, bus, journal → **Superseded by Transactional Outbox in `axioma-store-*`** |
| `axioma_core` | 27 / 4,595 | 9 / 2,983 | `axioma_contracts`, `axioma_events`, `axioma_module_api`, `axioma_utils` | `CommandBus`, DI, lifecycle, licensing state machine, security ports → **Superseded by `axioma-core` + `axioma-ports` + `axioma-licensing`** |
| `axioma_data` | 70 / 21,034 | 39 / 12,325 | `axioma_contracts`, `axioma_core`, `axioma_utils` | Drift DB, PG/SQLite dialects, RLS tools, ETL/mode migration, jobs, reporting, ext fields → **Superseded by `axioma-schema-gen` + `axioma-store-{pg,sqlite}` + `axioma-mode-migration`** |
| `axioma_authz` | 13 / 3,353 | 12 / 2,391 | `axioma_contracts`, `axioma_data`, `axioma_utils` | PDP, ABAC, RLS compiler, roles, audit obligations → **Superseded by `axioma-authz`** |
| `axioma_finance` | 14 / 6,425 | 9 / 3,223 | `axioma_contracts`, `axioma_data`, `axioma_tax`, `axioma_utils` | **PRODUCT LEAK (Accounting):** GL ledger, VAT facade/sheets, period close, FX, settlement, `CumulativeTargetPoster` → **Belongs in `AiFina` (`aifina-ledger`), NOT `erp-sdk`** |
| `axioma_tax` | 25 / 5,336 | 30 / 5,215 | `axioma_contracts`, `axioma_data`, `axioma_utils` | **PRODUCT LEAK (Tax):** Tax rule resolver, schedules, rounding, golden suites → **Belongs in `AiFina` (`aifina-tax`)** |
| `axioma_fiscal` | 12 / 8,796 | 9 / 1,741 | `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_tax`, `axioma_utils` | **COUNTRY/PRODUCT LEAK (RU 54-FZ):** KKT fiscal service + ATOL native FFI `bindings.g.dart` (`LIBFPTR_ERROR_OFD_EXCHANGE`, `VAT18_VAT20`) → **Belongs in `packs/ru-horeca` / `packs/ru`** |
| `axioma_receipt` | 3 / 460 | 2 / 337 | `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_utils` | Receipt `PrintDispatcher` → **POS/hardware domain (`AiResto` / hardware pack)** |
| `axioma_regcontent` | 14 / 5,657 | 11 / 3,193 | `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_tax`, `axioma_utils` | Signed content packs, TUF verify, KS AST evaluator → **Split: generic TUF/pack verifier in `axioma-launcher`/`axioma-marketplace`; tax packs in `aifina-tax`** |
| `axioma_plugins` | 10 / 1,035 | 4 / 1,018 | `axioma_contracts`, `axioma_core`, `axioma_module_api` | Compiled plugin registry, compat gate, kill-switch → **Superseded by `axioma-wasm-host` + `axioma-marketplace`** |
| `axioma_sync` | 5 / 981 | 5 / 994 | `axioma_contracts`, `axioma_data`, `axioma_utils` | Sync engine, HTTP transport, protocol → **Superseded by `axioma-store-{pg,sqlite}` Delta-Pull/CAS** |
| `axioma_router` | 2 / 140 | 3 / 101 | `axioma_contracts`, `axioma_core` | `IntentRouter` → **Superseded by `axioma-api` (Axum + WS `/ws/v1/intents`)** |
| `axioma_mcp` | 7 / 1,487 | 5 / 1,025 | `axioma_agentools`, `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_utils` | Dart MCP server, tool tiers, `HumanInitiator` → **Superseded by `axioma-api` (`rmcp =3.12.1`)** |
| `axioma_agentools` | 6 / 2,452 | 1 / 1,950 | `axioma_authz`, `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_utils` | `AxiomaToolCoordinator`, `FrozenPlanBounds`, PDP commit authorizer → **Superseded by `axioma-authz` + `axioma-api`** |
| `axioma_assistant` | 7 / 2,457 | 8 / 1,534 | `axioma_agentools`, `axioma_contracts`, `axioma_core`, `axioma_data`, `axioma_mcp`, `axioma_utils` | `AssistantOrchestrator`, prompt/output guards, pending actions → **Superseded by `axioma-authz` (XPIA/PII) + `axioma-licensing` (metering)** |
| `axioma_ui` | 14 / 2,425 | 7 / 833 | `axioma_contracts`, `axioma_core`, `axioma_router`, `axioma_utils` | AXF compiler/view, `AxDataGrid` over vendored `third_party/trina_grid_lean`, `chart_fl`, tokens → **Superseded by `axioma-studio` + Thin `axioma_flutter_ui` (`two_dimensional_scrollables`) + `@axioma/web-ui` (React 19)** |

#### B. Contracts, Tooling, Spikes & Documentation

- **`contracts/axioma_*` (8 packages, 9,925 src LOC):** `axioma_contracts` (29f / 2,194L, 0 deps), `axioma_ir` (3f / 3,128L, `ir_key_ledger.dart`, `ir_nodes.dart`), `axioma_module_api` (4f / 1,085L), `axioma_query_dsl` (2f / 730L), `axioma_cli` (6f / 1,006L), `axioma_dev_mcp` (2f / 895L), `axioma_dev_runtime` (3f / 878L), `axioma_dev_sdk` (1f / 9L).
- **`tools/` & `tool/`:** Custom analyzer plugin (`tools/axioma_lints`), dependency matrix verifier (`tools/dep_graph_check`), schema export (`tools/schema_export`), API surface baselines (`tools/api_baselines`, `tools/host_api_baselines`), perf harness (`tools/perf`), coverage checker (`tools/coverage`), `tool/preflight.py`, `tool/api_diff.dart`.
- **`spikes/`:** 21 historical spikes (`sp1_mcp_dart` .. `sp27_obs_sink`, `sp_ui_1_axf`).
- **`docs/` & `audits/`:** 98 ADRs (`ADR-013..ADR-110`), `versions.yaml` (8 compatibility lanes), and the comprehensive 2026-10-08 engineering audit (`audits/2026-10-08/02-findings.md`).

### 1.2 Strengths to Preserve

1. **Pure Contract Boundary Discipline:** `contracts/axioma_contracts` has zero internal dependencies and clean value types (`Money`, `BusinessDate`, `DateRange`, `Failure`, `Result`, `CommandEnvelope`, `EventEnvelope`). This exact philosophy carries into `axioma-core` + `axioma-ports`.
2. **Golden-Vector & Algorithmic Provenance:** `MoneyAllocation` (Hamilton allocation), `CumulativeTargetPoster`, `Rfc8785Jcs`, and `ir_key_ledger` are battle-tested specifications whose golden vectors must remain frozen in Rust CI.
3. **Orthogonal Version Lanes (`versions.yaml`):** Separating `sdkVersion`, `schemaVersion`, `syncProtocolVersion` (N-1), `pluginManifestVersion`, `aiToolSchemaVersion`, `hardwareDriverVersion`, `installerVersion`, and `contentPackVersion` (N-1) is best-in-class SDK release governance and should be adopted directly in v2.
4. **Machine-Checked API & Graph Governance:** `tools/api_baselines`, `tools/host_api_baselines`, `tools/dep_graph_check`, and `ADR-013..110` provide a strong cultural template for v2 `axioma-ci` gates.

### 1.3 Confirmed Structural Flaws & Coupling Issues

Grounded directly in live source files and `audits/2026-10-08/02-findings.md` (`AUD-01`..`AUD-17`):

1. **Complete Stack Obsolescence vs v2 Target:** `erp-sdk` has zero Rust or React code, uses Drift + `trina_grid_lean` (explicitly banned in v2), and `CLAUDE.md`/`README.md` still document Serverpod cloud and Shelf local servers—directly contradicting `erp-sdk/AGENTS.md`.
2. **Hardcoded Product Allowlist in Core Contract:**
   - `contracts/axioma_module_api/lib/src/module_manifest.dart:87` executes `if (!{'aifina', 'airesto'}.contains(entry.key))`!
   - `contracts/axioma_module_api/schema/manifest.schema.json:31-49` hardcodes `aifina` and `airesto` as closed schema keys/enums.
   - `contracts/axioma_cli/lib/src/module_tools.dart:390` scaffolds `'host': {'aifina': '>=0.1.0 <0.2.0'}`.
   - **Impact:** Impossible to build `FlexCRM`, `WMS`, or any 3rd-party ERP without patching Layer 0 SDK code.
3. **Accounting & Russian Statutory Leakage Inside Layer 0 SDK:**
   - `packages/axioma_finance` embeds GL journals, VAT book sheets (`main` / `additional_sheet`), UKD/ISF routing (`period_close.dart:696`), and `VAT_EXTRACTION_BRIDGE` (`journal.dart:21`).
   - `packages/axioma_data/lib/src/db/dialect/finance_dialect.dart:53,359` hardcodes `'PERM_ART251_INCOME_EXEMPT_NEG'` (Russian Tax Code Art. 251) into the core data dialect!
   - `packages/axioma_fiscal/lib/src/adapters/ru_ffd/drivers/atol/bindings.g.dart` embeds Russian 54-FZ ATOL FFI bindings (`LIBFPTR_ERROR_VAT18_VAT20_IN_RECEIPT`, `LIBFPTR_ERROR_INVALID_MESSAGE_FROM_OFD`).
4. **Non-Atomic Command & Idempotency Protocol (`AUD-01`, `AUD-02`):**
   - `IdempotencyMiddleware` (`packages/axioma_core/lib/src/commands/middleware/idempotency_middleware.dart:55-62`) runs `find -> next -> put` outside the handler's DB transaction and has no canonical payload fingerprint (`request_hash`). A crash after effect/before receipt allows duplicate execution; reusing a key with a different payload silently returns the stale response. *(Already solved in Rust `aifina-store-pg` via `PgCommandUnitOfWork` + `cmd_receipt` CAS + JCS fingerprint!)*
5. **Capability Escalation Leak (`AUD-05`):**
   - `OrgDataAccess.authorized` (`packages/axioma_data/lib/src/tenancy/org_data_access.dart:11,52`) restricts domain accessors but leaves `database` public, enabling `authorized.database.forOrganization(otherOrg)` to read cross-org rows and obtain `FinanceStorage`. *(Already solved in Rust via PG 19 Paired `FORCE RLS` + `TenantTx` 8-GUC prologue!)*
6. **Monolithic Private Namespace in `axioma_data` (`AUD-08`):**
   - `packages/axioma_data/lib/src/db/axioma_database.dart:25` joins 27 `part` files (28 files, 7,522 LOC) into a single Dart library mixing migrations, tenant repos, finance/tax storage, sync, durable jobs, reporting, projections, and ETL. *(Warning: `aifina-store-pg` and `aifina-store-sqlite` repeated this exact anti-pattern in Rust at 37k and 58k LOC!)*
7. **Lifecycle, Queue & CI Gaps (`AUD-03`, `AUD-04`, `AUD-06`, `AUD-07`, `AUD-09..16`):**
   - `KernelBootstrap` leaks locks on `StateError`/`ArgumentError`; `InProcessScheduler.stop()` abandons `unawaited` tasks; `AssistantOrchestrator` returns fake `queuedReconfirmation` when `queueOffline == null`; `PrintDispatcher` head-of-line blocks on revoked actors; `axioma_no_dynamic_public` misses re-exported `src/` symbols; `fx_policy_test.dart` is dropped from every CI lane; dependency matrices are duplicated across `dep_graph_check` and `axioma_lints`.
8. **Cross-Repo Naming Fragmentation:**
   - `erp-sdk` uses `axioma_*` packages and `Ax*` widgets (`AxDataGrid`).
   - `aifina` mixes `aifina-*` crates, `axioma.*` SQL schema, `axg_*` RLS policies, `.axlic` licenses, `.afpkg`/`.afmig`/`.atcp` bundles, `AFSB` IPC magic, `urn:aifina:problem:*` error URNs, `AxDataGrid` (Flutter) vs `AfDataGrid` (React) + `AfFormRenderer` (both).

---

## 2. Philosophy & Boundary of ERP SDK (5–10 Future Products)

### 2.1 The 3-Layer Platform Cascade

`erp-sdk` is **Layer 0: the Product-Agnostic ERP Platform OS**. It must support `AiFina` (Accounting/Tax), `AiResto` (Hospitality/POS/KDS), `FlexCRM` (Sales/Pipelines), `AiWMS` (Warehouse/Logistics), `AiHR` (HCM/Payroll), `AiBuild` (Construction), and external OEMs without a single `#[cfg(feature = "aifina")]` or product name in Layer 0.

```text
Layer 0: erp-sdk (axioma-* Rust Workspace + axioma_flutter_ui + @axioma/web-ui)
         0% accounting/GL · 0% HoReCa/POS · 0% CRM · 0% country law · 0% product names
   │
   ├──► Layer 1A: AiFina + AiFina SDK (Accounting, Finance, Tax, Treasury, Assets, 1C Migration)
   │      Adds: ledger, tax (+ .atcp), assets, treasury, docs, migration, crypto-gost,
   │            GlBalancePublishValidator, AifinaAbilityCatalog, AifinaSchemaModule
   │      └──► Layer 2: packs/{ru,ae,kz}, configs/{trade,marketplaces,payroll,construction,holding}
   │
   ├──► Layer 1B: AiResto + AiResto SDK (Hospitality, 120 FPS Offline POS, KDS, Hall, Delivery)
   │      Reuses: axioma-{core,ports,authz,schema-gen,store-sqlite,store-pg,org,parties,stock,studio,
   │              licensing,partners,wasm-host,launcher,api,client-bridge}, axioma_flutter_ui, @axioma/web-ui
   │      Adds: pos, kds, ttk (recipes over axioma-stock), hall, delivery,
   │            TtkRecipePublishValidator, AiRestoAbilityCatalog, AiRestoSchemaModule
   │      └──► Layer 2: packs/ru-horeca (54-FZ KKT, EGAIS, Mercury, Catering Art. 149)
   │
   ├──► Layer 1C: FlexCRM / AiWMS / AiHR / 3rd-Party OEMs
   │      Reuses Layer 0 + optional cross-vertical bridges (OpenAPI 3.1 / Standard Webhooks / FinBridge)
   └────────────────────────────────────────────────────────────────────────────────────────────
```

### 2.2 The 5-Question Boundary Law (Litmus Test)

Before any type, crate, table, or trait enters `erp-sdk`, it must pass **all five tests**:

| # | Gate | Rule | Concrete Pass / Fail Examples |
|---|---|---|---|
| 1 | **Rule of Three (`>= 3` Products)** | Will `AiFina`, `AiResto`, AND a generic `WMS`/`CRM` all use this unchanged? | **PASS:** `Money`, `PrefixedUlid`, `TenantTx`, `Pdp`, `Studio`, `Stock` (lots/FIFO), `Licensing`, `Launcher`. **FAIL:** Universal Journal (`aifina-ledger`), POS KDS (`airesto-kds`), 1C migration (`aifina-migration`). |
| 2 | **Zero-Jurisdiction Purity** | Zero country codes, statutory laws, tax forms, or national crypto/EDI protocols. | **PASS:** Generic `FileCustodyPort` WORM legal hold, generic `PiiVault` crypto-shredding, generic `CryptoProvider` trait. **FAIL:** RKN-179 act wording, INN/SNILS/BIK checksums, CAdES-E-A/GOST, MChD 003, 58n payment orders, 54-FZ KKT. |
| 3 | **Zero-Product-Noun Purity** | Zero references to `aifina`, `airesto`, `flexcrm`, `billium`, `agelto`, `ledger`, `knd`, `resto`, `payroll` in identifiers, URNs, SQL, or env vars. | **PASS:** `axioma-core`, `urn:axioma:problem:idempotency:fingerprint_mismatch`, `AXIOMA_CGROUP_LEAF_BASE`, `MutabilityPolicy::DeferredSealHeader`. **FAIL:** `MAX_GL_MINOR`, `LedgerSealedHeader`, `urn:aifina:problem:*`, `TksSubmissionProvider`. |
| 4 | **Engine vs Catalog Inversion** | If the *mechanism* is universal but the *data/rules* are product-specific → **EXTRACT the engine + ABSTRACT the catalog trait**, **KEEP the catalog in the product**. | **Engine in SDK / Catalog in Product:** `Pdp` / `AbilityCatalog`; `DualDbDdlCompiler` / `TableSpec` catalog; `EntitlementStateMachine` / `OperationClassifier`; `VoprHarness` / `WorkloadStrategy`; `ProblemDetails` / product error codes. |
| 5 | **Zero Upward Gravity** | Layer 0 (`axioma-core`, `axioma-ports`, `axioma-authz`, `axioma-schema-gen`) has **0** async runtime (`tokio`), **0** DB drivers (`sqlx`/`rusqlite`), **0** HTTP (`axum`), and `#![forbid(unsafe_code)]`. | **PASS:** `aifina-ports` std-only `BoxFuture`. **FAIL:** `aifina-wasm-host` importing `aifina-studio`; `aifina-schema-gen` doing `include_str!("../../aifina-store-pg/...")`; `aifina-store-pg` depending on `aifina-store-sqlite`. |

---

## 3. Extraction Matrix: AiFina 2.0 (`crates/aifina-rs/crates/`) → ERP SDK v2

Every one of the **43 crates** in `/home/vostrikov/projects/aifina/crates/aifina-rs/crates/` was audited at the module and symbol level. Verdicts use three canonical actions (plus `SPLIT` when a single crate cleanly separates into a platform engine and a product adapter/catalog):

- **`EXTRACT`**: Lift cleanly into `erp-sdk` (with product/country token scrub).
- **`ABSTRACT_TRAIT`**: Extract the generic engine into `erp-sdk` behind an SPI trait/macro; keep concrete product rules/catalogs/bindings in `aifina`.
- **`KEEP_IN_AIFINA`**: Accounting, tax, treasury, RU-statutory, or product-composition code that permanently remains in `aifina`.

### 3.1 Priority Extraction Candidates (7 Core Platform Domains)

#### 1. Core Primitives (`aifina-core`, `aifina-ports`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-core` (`16f / 2,377L`, 0 deps) | **Clean:** `PrefixedUlid`, `Money`, `WireMoney`, `CurrencyCode`, `RationalRate`, `RoundingMode` (no `Default`), `QtyScaled11`, `QtyMicro`, `BusinessDate`, `DateRange`, `OrgTimeZone`, `MoneyAllocation` (Hamilton), `TemporalSlice`, `ValidInterval`, RFC 8785 JCS (`serde_json_canonicalizer =0.4.1`, 440 vecs), `scan_json_strict`, `ProblemDetails`, `TenantCtx`, `ActorKind`, `UnitOfWork`, `RingBuffer`.<br>**Leaks:** (1) `define_typed_id!` in `ulid/typed_ids.rs:18` is private, forcing accounting IDs (`AccountId`, `JournalEntryId`, `TaxId`, `AssetId`, `PaymentId`) into `core`; (2) `problem/catalog.rs:8-9` hardcodes `"aifina."` / `"urn:aifina:problem:"` + ~18 accounting/RU codes (`auth.tax_hygiene_cross_inn_ban`, `ledger.unbalanced_entry`, `bank.payment_58n_invalid`, `edo.mchd_invalid_or_revoked`, `tax.ks_critical_refusal`); (3) `MAX_GL_MINOR` naming; (4) `RoundingMode::WholeUnitHalfUp` cites NK RF. | **EXTRACT + ABSTRACT_TRAIT** | `axioma-core` | 1. Export `#[macro_export] macro_rules! define_typed_id!`. Keep universal IDs (`TenantId`, `OrgId`, `PartyId`, `ActorId`, `DocumentId`, `StockId`, `CommandReceiptId`, `CustomRecordId`, `ExtensionId`, `SessionId`, `DecisionRefId`) in `axioma-core`; move `AccountId`/`JournalEntryId`/`TaxId`/`AssetId`/`PaymentId` to `aifina-core` facade.<br>2. Parameterize `ProblemCatalog` / `ProblemDetails::from_spec(&ProblemCodeSpec)` with `urn:axioma:problem:*` for ~22 platform codes; products declare their own `urn:<product>:problem:*` specs.<br>3. Rename `MAX_GL_MINOR` → `MAX_SAFE_MONEY_MINOR` (keep alias in `aifina-core`). Neutralize `WholeUnitHalfUp` doc comment. |
| `aifina-ports` (`27f / 3,177L`, deps: `core`) | **Clean:** Std-only `BoxFuture`, 0 `axum`/`sqlx`/`rusqlite`/`tokio`. Universal ports: `CommandBus`, `SemanticQuery`, `OutboxPort`, `UiSchemaProvider`, `HumanActorProof`, `ConfirmationPort` (`hitl.rs`), `FileCustodyPort`, `EgressPort`, `EntitlementPort`, `OsSecretStorePort`, `ExternalRetentionKeyringPort`, `TabularParserPort`, `OcrPort`, `XsdValidator`, `DocumentRenderPort`, `CryptoProvider`, `assistant_metering`, `ports/temporal::TemporalRepository`.<br>**Leaks:** (1) `bank.rs` (`BankConnectorPort`, `ValidatedPaymentOrder58n`, `SbpDynamicQrTicket`), `edo.rs` (`EdoProviderPort`), `tax_submission.rs` (`TaxSubmissionPort`, `EnsIonResponseXml`, `MchdAttachment`), `crypto.rs` (`GostSignerPort`, `CadesLevel`), `ports/payroll/*` (5 files); (2) `render.rs` names `StatutoryPdfRenderRequest` / `StatutoryFormTemplate`; (3) Flat `src/*.rs` mixed with nested `src/ports/*.rs`. | **SPLIT (EXTRACT + KEEP_IN_AIFINA)** | `axioma-ports` | 1. Lift the 15 universal ports into `axioma-ports` with uniform flat module layout (`temporal.rs`, not `ports/temporal.rs`).<br>2. Rename `StatutoryPdfRenderRequest` → `PdfRenderRequest`, `StatutoryFormTemplate` → `PdfTemplateSpec`; move `GostSignerPort`/`CadesLevel` out of generic `CryptoProvider` module.<br>3. Keep `bank`, `edo`, `tax_submission`, `gost`, `payroll` in `aifina-ports` (which re-exports `axioma_ports::*`). |

#### 2. AuthZ & Tenancy (`aifina-authz`, `aifina-store-pg`, `aifina-store-sqlite`, `aifina-libsqlite3-sys`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-authz` (`24f / 6,600L`, deps: `core`, `ports`) | **Clean:** `Pdp` (`<= 2 us` p99), `ZeroTtlSnapshotCache`, `BoundaryFreePayloadValidator`, `FORBIDDEN_BOUNDARY_KEYS`, `HumanActorProofVerifier`, `AiForbiddenCommitGuard`, `McpToolRegistry`, `AdaptiveSodEngine`, `DualControlStore`, `DelegationRecord`, `ThreeLayerXpiaBarrier`, `PiiScrubber`/`StreamingPiiScrubber`, `execute_fail_closed_audited_read`.<br>**Leaks:** Hardcoded 85-ability `ABILITY_CATALOG` (`ability_catalog_part_{a,b}.rs`), 8 accounting personas (`persona_registry.rs`), `SOD-01..SOD-10` + `BankAccountLatchState` (`sod_rules.rs`, `adaptive_sod/latches.rs`), `sensitive_fls.rs` (`BankStatementRow`, `JournalLineRow`, `PayrollAccrualInput`, `StickyPayrollRouter`), `bank_memo.rs`, `payroll_aggregation.rs`, RU `pii_checksums.rs`, `MCP_MIN_PAYROLL_PEOPLE`. | **ABSTRACT_TRAIT + EXTRACT** | `axioma-authz` | Invert static tables into injected catalogs/traits:<br>- `AbilityCatalog` (bitmask/key registry + `ai_forbidden` set)<br>- `PersonaCatalog` (persona specs & UI density)<br>- `SodRuleCatalog` + `SodLatchPort` (generic entity latch instead of `BankAccountLatchState`)<br>- `PiiPatternDetector` (pluggable regex/checksum detectors; RU INN/SNILS stay in `packs/ru` or `aifina-authz`)<br>- `SensitiveRowPolicy<Row>` + generic `KAnonymityGuard` (min `k` configurable; remove `BankStatementRow`/`JournalLineRow`/`Payroll*`).<br>Keep AiFina's concrete catalogs in `aifina-authz`. |
| `aifina-libsqlite3-sys` (`3f / 3,985L`, 0 deps) | Single `links = "sqlite3"` owner patch (`sqlite3mc-src =207.1.0` over SQLite `3.54.1` ChaCha20, feature `fallback-sqlcipher`). Zero product coupling. | **EXTRACT** | `axioma-libsqlite3-sys` *(package name stays `libsqlite3-sys` for `[patch.crates-io]`)* | Lift as-is; keep version `0.40.0` aligned with `rusqlite =0.43.0`. |
| `aifina-store-pg` (`185f / 37,387L`, **25 internal deps!**) | **Universal Kernel:** `TenantTx` (1-RTT 8-GUC + `pg_advisory_xact_lock_shared`), `DataPlanePoolFactory` (Odyssey/before_acquire), `PlacementRouter` (`WAIT FOR LSN`), `PerOrgTokenBucket`, `PgOutboxStore` + `PgCommandUnitOfWork` + `cmd_receipt` CAS, `RuntimeAuthorityGuard`, `PgFileCustody`, `PgPiiVaultStore`, `ResumableCasStore`/Delta-Pull sync, `control_plane` (pod placement), `authz_pg` (generic audit/8-GUC helpers), `OnlineModeMigrationOrchestrator`.<br>**Severe Coupling:** Depends on `aifina-ledger`, `aifina-tax`, `aifina-treasury`, `aifina-docs`, `aifina-migration`, `aifina-pack-ru-bank`, `aifina-pack-ru-connector`, `aifina-config-trade`, AND **`aifina-store-sqlite`** (`sqlite_pod_ops.rs`)! `authz_pg.rs` exports `EXECUTIVE_PAYROLL_ABILITY_KEY` and `query_journal_lines_fls_in_tx`; `migration/` hardcodes `MIGRATION_TABLE_DAG` and `verify_ledger_balance_and_seals_*`. | **SPLIT (EXTRACT kernel + KEEP_IN_AIFINA domain repos)** | `axioma-store-pg` + `axioma-mode-migration` | 1. Extract pure PG storage kernel into `axioma-store-pg` (deps: ONLY `axioma-{core,ports,authz,schema-gen}`).<br>2. Move `migration/` (`OnlineModeMigrationOrchestrator`, `TableMerkleVerifier`, 4s cutover, `sqlite_pod_ops`) into a dedicated **`axioma-mode-migration`** crate parameterized by `MigrationTableCatalog` + `PostCutoverVerifier` traits — permanently eliminating the `store-pg -> store-sqlite` dependency.<br>3. Keep all accounting/tax/RU repository adapters (`adapters/{coa,journal,settlement,month_close,ru_vat,...}`) in `aifina-store-pg`. |
| `aifina-store-sqlite` (`259f / 58,691L`, **27 internal deps!**) | **Universal Kernel:** `storage_safety_gate` (SMB/NFS/cloud-sync + lockfile), `os_secret_store` (5 OS backends), `three_slot_keystore` (XChaCha20-Poly1305 + Argon2id + BIP-39), `standalone_db_opener` (`sqlite3_key_v2`, `BEGIN IMMEDIATE`, `0xdead10cc` suspend), `local_authority_anchor` (`seal.jcs`), `local_vault_cas_adapter` (WORM `423`), `encrypted_vacuum_backup` (`VACUUM INTO`), `pii_vault_sqlite`, `migration_cdc`.<br>**Severe Coupling:** Contains 200+ product adapter files (`adapters/{journal,month_close,ru_regimes,ru_vat,settlement}`, `edo_repo`, `treasury`) and depends on `aifina-pack-ru-*`, `aifina-config-{marketplaces,trade}`, `aifina-crypto-gost`, `aifina-ledger`, `aifina-tax`. Hardcodes `.aifina.lock`, `.aifina.keystore`, `.aifina-backup`. | **SPLIT (EXTRACT kernel + KEEP_IN_AIFINA domain repos)** | `axioma-store-sqlite` | 1. Extract the 11 kernel modules (`storage_safety_gate` .. `three_slot_keystore` + `licensing` + `migration_cdc`) into `axioma-store-sqlite` (deps: ONLY `axioma-{core,ports,authz,schema-gen,libsqlite3-sys}`).<br>2. Parameterize file extensions/prefixes via `StorageBranding { lock_ext, keystore_ext, backup_ext }` (defaulting to `.axlock`, `.axkeystore`, `.axbak`; AiFina passes legacy `.aifina.*` for backward compat).<br>3. Keep all accounting/RU adapters in `aifina-store-sqlite`. |

#### 3. Dual-DB Schema Engine (`aifina-schema-gen`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-schema-gen` (`82f / 16,180L`, 0 Cargo deps) | **Universal Engine:** `DualDbDdlCompiler` (`dual_db_ddl_generator/{mod,postgres,sqlite}.rs`), `TableSpec`, `ColumnSpec`, `LogicalType` (12 types), `MutabilityPolicy`, `RlsConfig`, `rls_compiler.rs` (emits `axioma.install_paired_force_rls` + `axg_*` policies!), `promote_ddl.rs`, `sibling_replay.rs`, plus platform baseline tables (`rls_manifest/tables/core_and_authz.rs`, `metadata_tables/studio.rs`).<br>**Leaks & Hidden Back-Edge:**<br>1. `src/lib.rs:51-64` uses `include_str!("../../aifina-store-pg/sql/metadata/...")` and `../../aifina-store-sqlite/sql/metadata/...` — a hidden filesystem dependency bypassing Cargo DAG checks!<br>2. `MutabilityPolicy::LedgerSealedHeader` (`dual_db_ddl_generator.rs:59`) hardcodes `fin_entry_seal (org_id, entry_id)`.<br>3. ~70 files are AiFina/RU/industry tables: `universal_journal_tables`, `ru_vat_tables`, `ru_usn_tables`, `ru_tks_tables`, `ru_regimes_tables`, `payroll_tables/*` (15 files), `construction_tables`, `finbridge_tables/*`, `seller_report_tables/*`, and even **`catering_tables.rs`** (`resto_shift_report`, `resto_catering_149_status`!). | **SPLIT + ABSTRACT_TRAIT** | `axioma-schema-gen` | 1. Extract compiler engine (`dual_db_ddl_generator`, `rls_compiler`, `promote_ddl`, `sibling_replay`) + platform baseline tables (`core_organization`, `ref_direction`, `ext_identity_*`, `authz_*`, `cmd_receipt`, `sync_outbox`, `cst_*`, `studio_*`, `pii_vault_*`) into `axioma-schema-gen`.<br>2. Define `pub trait SchemaModule { fn name(&self) -> &'static str; fn tables(&self) -> Vec<TableSpec>; fn extra_guards(&self, dialect: SqlDialect) -> &'static str; }` so products compose `SchemaCompiler::new().register(AxiomaCoreSchema).register(AifinaLedgerSchema)`.<br>3. Replace `MutabilityPolicy::LedgerSealedHeader` with `MutabilityPolicy::DeferredSealHeader { seal_table: &'static str, key_columns: &'static [&'static str] }`.<br>4. Move metadata SQL guard files inside `axioma-schema-gen/sql/` (zero `../../` relative includes!).<br>5. Move all 70 product/RU/industry tables to `aifina-schema` (and `catering_tables.rs` to `packs/ru-horeca` or `aifina-bridges` catering bridge). |

#### 4. Studio / Managed Forms 2.0 / Zero-DDL / Promote-to-Code (`aifina-studio`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-studio` (`36f / 6,741L`, deps: `core`, `ports`, `schema-gen`) | **Already 95% Clean!** Contains `CatalogGuard` (12 components / 31 edges), `FormSession` (T0 Sync + T1 Async), `GridWindow`, `MetadataKernel` (`cst_record`, `cst_module_link`, `cst_entity_def`, `cst_field_def`), `SchemaBuilder`, `KeyLedgerReconciler`, `BundleService` (`AxiomaIrBundle`), `CustomReportCompiler`, `OverlaySandbox`, `PublishGatekeeper` (already takes `&dyn PublishGateValidator`!), `DomainCalculator` SPI trait, `axf_compiler`, `promote/*` (`CutoverVerifier`, `DualWriteRouter`, `PhysicalPackageEmitter`, `PromoteService`), `sync/ast_patcher`, `copilot/studio_vibe_agent`, `hooks/{lifecycle_runner,savepoint_hook_dispatcher}`.<br>**Minor Leaks:** (1) `personas/{chief_workbench_schema, owner_cockpit_schema, copilot_schemas}.rs` are AiFina-specific screens; (2) `hooks/lifecycle_runner.rs` uses accounting-flavored names (`PostingDelta`/`PostingLine`); (3) depends on monolithic `aifina-schema-gen`. | **EXTRACT** *(minor scrub)* | `axioma-studio` | 1. Move `personas/*` schemas into `aifina` (product layer registers screens via `UiSchemaProvider`).<br>2. Generalize `hooks::lifecycle_runner` (`PostingDelta` → `ExtensionMutationDelta`, generic `LifecycleHookPort`).<br>3. Point dependency to clean `axioma-schema-gen`.<br>4. Lift the two matching Thin UI renderer kits (`apps/aifina-client/lib/src/{grid,ui_schema,webview,extensions,renderers,shell,theme}` → `ui/flutter/axioma_flutter_ui`; `apps/aifina-web/src/{grid,ui_schema,extensions,components,shell,theme}` → `ui/web/axioma-web-ui`). |

#### 5. Licensing & Metering (`aifina-licensing`, `aifina-partners`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-licensing` (`16f / 4,298L`, deps: `core`, `ports`) | **Universal Engine:** 3-plane `.axlic` (`AxiomaEntitlementEnvelopeV1`), Ed25519 `AxlicIssuerService` + `TrustedKeyRing`, `3-of-5` hardware quorum + Shamir over `GF(2^256+297)` (`hw_quorum_shamir.rs`, `hw_probe.rs`), `MonotonicClockGuard`, crash-safe ControLLM `CreditLeaseToken` (`credit_lease.rs`), `EntitlementStateMachine` (5 states), `ThreePlaneEvaluator`, `assistant_admission`/`assistant_window`.<br>**Leaks:** (1) `op_registry.rs:41-80` hardcodes AiFina HTTP paths (`/api/v1/ledger/holding/eliminate`, `/api/v1/tax/bfo/generate`, `conf:holding_vgo`); (2) `envelope_types.rs:40-47` hardcodes `TksSubmissionProvider::{AstralOemPrimary, KonturExternFailover, OfflineXmlPdf417Only}`; (3) `OperationLicenseClass` variants mention `InstalledPackTaxCalculation`, `PlaneBCloudDownloadOrTks`, `StatutoryCompletion`. | **ABSTRACT_TRAIT + EXTRACT** | `axioma-licensing` | 1. Introduce `pub trait OperationClassifier: Send + Sync { fn classify_http(&self, method: &str, path: &str) -> OperationLicenseClass; fn classify_command(&self, cmd: &str) -> OperationLicenseClass; }`.<br>2. Replace `TksSubmissionProvider` enum in `PlaneBRegcontentV1` with generic `delivery_channel: String` + `channel_params: BTreeMap<String, String>` (keep serde backward-compat alias in `aifina`).<br>3. Rename `OperationLicenseClass` variants to domain-neutral names (`InstalledPackCompute`, `PlaneBManagedSync`, `RegulatedCompletion { slot_hint }`).<br>4. Keep `AifinaOperationClassifier` in `aifina-licensing`. |
| `aifina-partners` (`8f / 2,131L`, deps: `core`, `ports`, `licensing`) | **Universal B2B2C Multi-Org Operator Layer:** `PartnerAssertion`, `ClientHandover`, `Conveyor`, `PartnerStaffEpochCache`, `StaffEpochRevoker` (`<1000 ms`), `OklchBrandCompiler` (White-Label), `RadarProjector`. Useful for accounting firms (`AiFina`), restaurant franchise groups (`AiResto`), and 3PL/WMS operators. *(Note: `oklch_brand_compiler.rs` triggers 122 `L01` float lints in `aifina-ci` because OKLCH color math is inherently floating-point UI math, not money.)* | **EXTRACT** | `axioma-partners` | Extract as-is; isolate OKLCH math into a clearly annotated non-monetary submodule (`#[expect(clippy::float_arithmetic, reason = "perceptual OKLCH color space math, non-monetary")]`) or separate micro-crate `axioma-brand-tokens`. |

#### 6. Plugin Sandbox & Marketplace (`aifina-wasm-host`, `aifina-parser-sandbox`, `aifina-parser-worker`, `aifina-launcher`, `aifina-reghub`, `aifina-release-gate`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-wasm-host` (`12f / 2,733L`, deps: `core`, **`studio`**) | **Universal Runtime:** `WasmHostRuntime` (`HookEngine` 16 MiB/10M fuel/15 ms + `BatchEngine` 64 MiB/200M fuel/5 s), shared `1 ms` epoch ticker, `wasmparser` static policy scanner (`0` floats, `br_table <= 65_520`), AOT `.cwasm` cache (`blake3` + Ed25519 + Linux `memfd_create` seals), strict 8-interface WASI 0.2 `Linker`, `TrackingLimiter`, `run_preinstantiated_blocking`, `killswitch_hook`.<br>**Coupling Bugs:** (1) `posting_sandbox.rs:10,20` binds `contracts/wit/aifina-docs.wit` and imports `aifina_studio::hooks::lifecycle_runner` + `AccountId`; (2) `tax_pack_host.rs:15` binds `contracts/wit/aifina-tax.wit` and exports `LedgerDelta`/`TaxPackHost`. | **SPLIT (EXTRACT runtime + KEEP_IN_AIFINA WIT bindings)** | `axioma-wasm-host` | 1. Lift the 9 core runtime modules into `axioma-wasm-host` (deps: ONLY `axioma-core`, `axioma-ports` — **0 dep on `studio`**!).<br>2. Move `tax_pack_host.rs` → `aifina-tax-host`; move `posting_sandbox.rs` → `aifina-docs` (or define generic `axioma:extension@1.0` WIT in `erp-sdk/contracts/wit/`). |
| `aifina-parser-sandbox` (`16f / 3,494L`, deps: `core`, `ports`, `xml-xsd`) | **Universal OS Isolation:** Linux `bwrap` (`BWRAP_MANDATORY_ARGS`) + `seccomp` + cgroup v2 leaf, macOS Seatbelt (`MACOS_SEATBELT_PROFILE`), Windows `AppContainer` + `JobObject`, `plugin_proc` process-group kill, length-prefixed binary `ipc.rs`, `tabular_batch.rs`, `ocr_raster.rs`, `SandboxedParserHost`.<br>**Leaks:** (1) `bank_statement_worker.rs` and `atcp_archive.rs` are accounting/tax formats; (2) `AIFINA_CGROUP_LEAF_BASE` env var & `"aifina.parser.*"` error codes; (3) IPC magic `"AFSB"`. | **SPLIT + ABSTRACT_TRAIT** | `axioma-parser-sandbox` | 1. Expose pluggable `WorkerDispatchRegistry` so product workers register custom opcodes (e.g., `bank_statement`, `atcp`, `afmig`) outside the sandbox crate.<br>2. Move `bank_statement_worker.rs` & `atcp_archive.rs` to `aifina`.<br>3. Rename env var to `AXIOMA_CGROUP_LEAF_BASE` (fallback read `AIFINA_*` in transition); support `AXSB` v2 IPC magic. |
| `aifina-parser-worker` (`3f / 166L`, deps: `core`, `ports`, `parser-sandbox`, `migration`) | Thin worker binary wiring `parser-sandbox` + `aifina-migration`. | **KEEP_IN_AIFINA** *(pattern in SDK)* | `axioma-parser-sandbox` *(provides `run_worker_main(registry)`)* | Each product compiles its own minimal `*-parser-worker` binary calling `axioma_parser_sandbox::worker::run_worker_main(product_handlers)`. |
| `aifina-launcher` (`8f / 2,176L`, deps: `core`, `store-sqlite`) | 100% pure Rust `#![forbid(unsafe_code)]` 4-role Ed25519 TUF `.aup` verifier (`tough 0.24.0`) + `Slot A / Slot B` atomic updater (Win/macOS/Linux/Astra ZPS). Zero accounting logic! | **EXTRACT** | `axioma-launcher` | Parameterize by `LauncherProductSpec { product_id, binary_name, trusted_root_json, bundle_ext }` and decouple optional `store-sqlite` dep via trait/feature if only used for pre-update checkpointing. |
| `aifina-reghub` (`11f / 2,530L`, deps: `core`) | **Universal Marketplace Security Core:** `FourBarrierKillSwitchCoordinator` (`ArcSwap` + `SeqCst`, `<5 ms`), `Apps2bCircuitBreaker`, `sign_standard_webhook`/`verify_standard_webhook`, `RegHubTufRepositoryAndVerifier` (4-role offline TUF + revocations), `AfpkgModerationPipeline` (Stage A/B).<br>**RU/Product Coupling:** `mor_engine.rs`, `domain/mor_billing.rs`, `receipt_reconciler.rs` (`NpdReceiptHoldbackReconciler` — Russian self-employed NPD tax holdback + Merchant-of-Record billing). | **SPLIT (EXTRACT security/hub + KEEP_IN_AIFINA MoR billing)** | `axioma-marketplace` | Lift TUF verifier, 4-barrier Kill-Switch, Apps 2B webhooks/circuit breaker, and generalized `AxpkgModerationPipeline` into `axioma-marketplace`. Keep MoR billing & NPD receipt reconciler in `aifina-reghub-billing` (or central SaaS billing service). |
| `aifina-release-gate` (`12f / 2,846L`, deps: `ci`, `core`, `launcher`, `parser-sandbox`, `ports`, `studio`, `wasm-host`) | Automated release-gate verification suite across launcher, sandbox, WASM, and studio. | **ABSTRACT_TRAIT + EXTRACT** | `axioma-release-gate` | Extract generic platform gates (`GateCheck` trait + runner + JCS report); products register vertical release checks. |

#### 7. Deterministic Testing & Verification (`aifina-vopr`, `aifina-chaos`, `aifina-testkit`)

| Source Crate (Files / LOC) | Audited Live Symbols & Coupling Findings | Verdict | Target `erp-sdk` Crate | Required Refactor Before/During Lift |
|---|---|:---:|---|---|
| `aifina-vopr` (`10f / 2,293L`, deps: `core`, `ledger`, `schema-gen`, `stock`, `store-sqlite`) | **Universal DST Engine:** `SimClock` (`±30_000 ms` + HLC), `VoprSeed` (3-stream `ChaCha8Rng`), `FixedPrefixedUlidGenerator`, `SimDisk`, `DstFaultCode` (`DST-F01..DST-F15`), `SwarmWeights`, `FaultInjectionSeam`, `ddmin` trace shrinker, `CampaignConfig`/`CampaignReport`.<br>**Coupling:** `AccountingCommandStrategy`, `AccountingOp`, `ShadowOracle` (`INV-01..INV-12` GL/VAT invariants), `DialectJournalLine`/`DialectSealedEntry`, direct dep on `aifina-ledger`. | **ABSTRACT_TRAIT + EXTRACT** | `axioma-vopr` | Extract DST runtime + traits (`WorkloadStrategy<Op>`, `ShadowOracle<Op, State>`, `SimDialectBackend`) into `axioma-vopr` (0 dep on `ledger`!). Keep `AccountingCommandStrategy` + GL `ShadowOracle` in `aifina-vopr-suite`. |
| `aifina-chaos` (`9f / 1,963L`, **16 internal deps**) | **Universal Framework:** `ChaosSuiteRunner`, `ChaosScenarioPort`, `ChaosRunMode`, `ChaosSloMetrics`, `ChaosSuiteReport` (JCS integer SLOs), plus 9 platform scenarios (`F04` WAL rollback, `F06` PITR/DR, `F07` StorageSafetyGate, `F08` StaffEpoch `<1s`, `F09` Idempotency TCP drop, `F10` KillSwitch `<5ms`, `F11` Wasmtime/bwrap, `F13` 4s cutover, `F15` XPIA/Zip-bomb).<br>**Coupling:** Hardcodes `ChaosScenarioId::F01..F15` enum including 6 accounting scenarios (`F01` advance/shipment, `F02` storno ceiling, `F03` hard close, `F05` `.atcp`, `F12` 1C `000.*`, `F14` FinBridge). | **SPLIT + ABSTRACT_TRAIT** | `axioma-chaos` | Replace closed `ChaosScenarioId` enum with open `ScenarioId(&'static str)` + `ChaosSuiteBuilder`; bundle the 9 universal platform chaos probes in `axioma-chaos`, and register the 6 accounting chaos probes in `aifina-chaos-suite`. |
| `aifina-testkit` (`59f / 12,553L`, deps: `bridges`, `core`, `ports`, `ledger`, `pack-ru-connector`, `schema-gen`) | **Universal Fixtures (3 files):** `pg19.rs` (`TestPg19` `OnceLock` shared PG 19 container harness), `license.rs` (test `.axlic` builder), `posting_guest.rs` (WASM guest fixture helper).<br>**Product Scenarios (56 files):** `vat_scenario/*`, `settlement_scenario/*`, `month_close_*`, `usn_scenario`, `finbridge/*`, `tax_*`, `journal_*`. | **SPLIT (EXTRACT 3 fixtures + KEEP_IN_AIFINA 56 suites)** | `axioma-testkit` | Lift `TestPg19`, `TestLicenseBuilder`, and `TestWasmGuestBuilder` into `axioma-testkit`. Keep all accounting/tax test suites in `aifina-testkit`. |

### 3.2 Complete Audit of Remaining `aifina-rs` Crates (All 43 Accounted For)

| Source Crate (Files / LOC) | Verdict | Target `erp-sdk` Crate | Rationale & Concrete Boundary Notes |
|---|:---:|---|---|
| `aifina-org` (`31f / 6,256L`) | **EXTRACT** *(minor scrub)* | `axioma-org` | Universal L0..L3 org hierarchy, `RefDirection`, `ExtIdentityLink`/`Alias`, temporal identity merge, generic PII Vault crypto-shredding. Move RU RKN-179 destruction act wording to `packs/ru`. |
| `aifina-parties` (`8f / 942L`) | **EXTRACT** | `axioma-parties` | Universal SAP-BP party/contract/temporal attributes registry needed by Accounting, Restaurants (suppliers/guests), CRM, WMS. |
| `aifina-stock` (`6f / 1,003L`) | **EXTRACT** *(decouple 1 field)* | `axioma-stock` | FIFO/AVCO lot valuation, reserves, stocktake, shortage — directly powers `AiFina` inventory AND `AiResto` TTK kitchen stock! **Fix:** replace `Pool.account: AccountId` (`src/lib.rs:51`) with `Pool.valuation_bucket: Option<String>` (or generic `CostPoolKey`). |
| `aifina-render` (`12f / 2,387L`) | **SPLIT** | `axioma-render` | **EXTRACT:** `typst_world`, `pdfa_compiler` (PDF/A-2u/3u + `comemo::evict(0)`), `xlsx_writer` (`rust_xlsxwriter` constant-memory + formula escape + `10^15-1` guard), generic `barcodes`. **KEEP:** `art93_scan_normalizer`, `primary_forms_pdfa`, `statutory_pdf417`, `skd_pivot_xlsx`, RU `signature_guard` rules. |
| `aifina-xml-xsd` (`33f / 6,643L`) | **SPLIT** | `axioma-xml-xsd` | **EXTRACT:** `libxml2_ffi` (`<=200 LOC` + `NONET` + 0 DTD), `uppsala` shadow CI, `spreadsheet_calamine`, `zip_bomb_guard`, `transcode` (CP1251/UTF-8). **KEEP:** `afmig_unpacker`, `encoding_1c`, `enterprise_data_stream`, `iso20022_camt_pain`, `onec_osv_xlsx_normalizer`. |
| `aifina-api` (`164f / 33,196L`) | **SPLIT** | `axioma-api` | **EXTRACT:** 9-barrier Tower pipeline (`IdempotencyReplayProbe` strictly before `KillSwitchAndLicenseGate`), `IdempotencyCoordinator`, `WireSignature`, `SiblingToken`, `JcsResponse`, `WsIntentHub` (`/ws/v1/intents`), `rmcp =3.12.1` stateless MCP + Progressive Discovery, `FencedWriteRetryLayer`, `AxiomaRouterBuilder` + `OpenApi` composition. **KEEP:** accounting routes, `copilots`, `TaxHygieneArt86Guard` (mount via pluggable middleware hook!). |
| `aifina-server` (`4f / 471L`) | **EXTRACT** *(as lib)* | `axioma-server-kit` *(or `axioma-api::server`)* | Extract POSIX + Windows SCM graceful shutdown & bootstrap wiring as a reusable library; each product compiles its own `*-server` binary. |
| `aifina-client-bridge` (`66f / 15,337L`) | **SPLIT** | `axioma-client-bridge` | **EXTRACT:** FRB v2 offline lifecycle, `RustOpaque<GridSession>`, `FormSession` bridge, local SQLite keystore/backup/sync bridge. **KEEP:** accounting/tax/payroll FRB methods in product bridge crate. |
| `aifina-oem-uniffi` (`3f / 1,097L`) | **ABSTRACT_TRAIT** | `axioma-oem-runtime` | Extract UniFFI multi-thread Tokio runtime + 30s TTL watchdog (no `uniffi/tokio` deadlock); domain UDL exports stay per-product. |
| `aifina-analytics` (`30f / 3,811L`) | **SPLIT** | `axioma-analytics` | **EXTRACT:** `SemanticQuery` engine, PG 19 `ROLLUP/CUBE` compiler, `QueryCostGuard`, 16-stripe bucketed rollups. **KEEP:** OSV/BFO/DDS financial report definitions. |
| `aifina-olap` (`4f / 937L`) | **EXTRACT** | `axioma-olap` | Pure Arrow 60.2 / Parquet streaming IPC helpers (`deps: [core]`). |
| `aifina-ci` (`26f / 7,283L`) | **EXTRACT** *(config-driven)* | `axioma-ci` | Lift `L01..L17` anti-decay linter, Clean Core product/country-token ban, Canary Gate (`EXIT 11`), Zero-Skip (`EXIT 12`), `pooler_tx_lint`, JCS 440 gate, DAG verifier, H10 coverage gate; load product-specific rules/banned-token lists from `axioma-ci.toml`. |
| `aifina-ctx` (`7f / 1,002L`) | **EXTRACT** | `axioma-ctx` | Pure `syn`-based Rust AST slicer (`build`, `verify-freshness`, `locate`, `slice`). Zero product coupling. |
| `aifina-cli` (`8f / 1,090L`) | **EXTRACT** *(extensible)* | `axioma-cli` | Lift `init`, `dev`, `check`, `test`, `pack`, `publish`, `mcp dev` (12 dev tools); allow product CLI subcommands via composition. |
| **`aifina-ledger`** (`118f / 26,110L`) | **KEEP_IN_AIFINA** | — | Universal Journal (ACDOCA), CoA, multi-book, red storno, month close, PBU 18/02, FX reval, settlement — 100% Accounting domain. |
| **`aifina-tax`** (`30f / 4,592L`) & **`aifina-tax-host`** (`1f / 65L`) | **KEEP_IN_AIFINA** | — | Statutory tax engine, `.atcp` packs, tax returns — Accounting/Tax vertical (reusable by other products via `aifina-sdk` if ever needed, not Layer 0). |
| **`aifina-assets`** (`15f / 2,861L`) | **KEEP_IN_AIFINA** | — | Fixed assets, intangibles, leasing (FSBU 6/14/25/26). |
| **`aifina-treasury`** (`36f / 4,849L`) | **KEEP_IN_AIFINA** | — | Bank statements, payment orders 58n, payment calendar, cashflow forecast. |
| **`aifina-docs`** (`27f / 3,691L`) | **KEEP_IN_AIFINA** | — | Accounting primary documents (UPD, TORG-12, invoices) coupled to `ledger` + `tax`. |
| **`aifina-migration`** (`22f / 3,974L`) | **KEEP_IN_AIFINA** | — | 1C `.afmig` import & `mig_3gate_recon` (`000.* === 0`). |
| **`aifina-crypto-gost`** (`12f / 2,743L`) | **KEEP_IN_AIFINA** *(or `packs/ru`)* | — | Russian 63-FZ GOST/CryptoPro/CAdES-E-A/MChD 003 implementation of `axioma_ports::CryptoProvider`. |
| **`aifina-bridges`** (`42f / 6,486L`) | **KEEP_IN_AIFINA** | — | Product-specific ecosystem bridges (Billium FinBridge, FlexCRM, AiResto accounting export, Agelto). |
| **`aifina-qualification`** (`6f / 1,112L`) | **KEEP_IN_AIFINA** | — | AiFina product qualification/acceptance suite. |

---

## 4. Target Architecture & Developer-Grade API / Naming Conventions

### 4.1 Clean Acyclic 5-Tier Crate & UI Hierarchy (`erp-sdk` v2)

```text
/home/vostrikov/projects/packages/erp-sdk/
├── Cargo.toml                              # Unified Workspace (Rust Edition 2024, resolver="3", rustc >= 1.99.1)
├── Cargo.lock
├── deny.toml                               # License allowlist + banned crates (chrono, serde_jcs, duckdb, sea-orm, ...)
├── versions.toml                           # 8 orthogonal compatibility lanes (ported from versions.yaml)
├── crates/
│   │  ── Tier 0: Pure Core & Zero-Runtime Contracts (#![forbid(unsafe_code)], 0 tokio/sqlx/rusqlite/axum) ──
│   ├── axioma-core/                        # PrefixedUlid + define_typed_id! + DeviceId + SecretToken, Money/WireMoney/CurrencyScale (0/2/3 dec),
│   │                                       # i128 checked FX/Money math + FxRate (10^-10 string wire), RationalRate, RoundingMode/RoundingPolicy,
│   │                                       # QtyScaled11/Micro, BusinessDate, MoneyAllocation, TemporalSlice, search_norm (Unicode NFC+case-fold),
│   │                                       # Redacted<T> (#[pii]), JCS (440), ProblemDetails (urn:axioma:problem:*)
│   ├── axioma-ports/                       # Std-only BoxFuture, DualDbSqlTx (SqlParam/SqlCell/SqlRow), SanitizedDbError (Zero-PII),
│   │                                       # CommandBus, SemanticQuery, OutboxPort, UiSchemaProvider, HumanActorProof, ConfirmationPort,
│   │                                       # FileCustodyPort, EgressPort, EntitlementPort + LicenseHwmState + EpochRevocationNotice,
│   │                                       # DocumentSigningPort + SignatureRestampPort + MandateVerifierPort + SigningIntentEnvelope (WYSIWYS),
│   │                                       # AtcpV2Manifest/PackCatalogPort, SyncEnvelopePort (SyncClass/SyncCursor/SyncPokeEvent/_unknown_fields),
│   │                                       # OsSecretStorePort, ExternalRetentionKeyringPort, DocumentRenderPort, TabularParserPort,
│   │                                       # OcrPort, XsdValidator, CryptoProvider, TemporalRepository
│   ├── axioma-authz/                       # Pdp, ZeroTtlSnapshotCache, BoundaryFreePayloadValidator, HumanActorProofVerifier,
│   │                                       # AdaptiveSodEngine, DualControlStore, ThreeLayerXpiaBarrier, PiiScrubber, KAnonymityGuard + Catalog SPIs
│   ├── axioma-schema-gen/                  # DualDbDdlCompiler (PG 19/Pg18Compat Paired FORCE RLS <-> SQLite 3.54 STRICT),
│   │                                       # SchemaModule SPI (Axioma{Core,Sync,Edo,Banking,Integrations}Schema), Clean Core 4 namespaces,
│   │                                       # SyncClass (A/B/C/D) tags, bitemporal reg_period_pack_pins, search_norm/_unknown_fields/pii_bidx hooks
│   │
│   │  ── Tier 1: Storage Engines & Hardened Sandboxes ──
│   ├── axioma-libsqlite3-sys/              # [package] name = "libsqlite3-sys" (sqlite3mc 2.7.1 over SQLite 3.54.1)
│   ├── axioma-store-pg/                    # TenantTx (1-RTT 8-GUC), PoolFactory, PlacementRouter, TokenBucket, SanitizedDbError,
│   │                                       # PgCommandUnitOfWork + Outbox + cmd_receipt CAS, Leak-Free HMAC CAS, PgFileCustody, PgPiiVault,
│   │                                       # late-locked sync_tenant_seq/sync_changelog kernel, direct-port lock_timeout + NOT VALID migrator
│   ├── axioma-store-sqlite/                # StorageSafetyGate, 5-OS Keyring, 3-slot Keystore, sqlite3_key_v2 Opener (BEGIN IMMEDIATE),
│   │                                       # LocalAuthorityAnchor (seal.jcs), LocalVaultCas, EncryptedVacuumBackup (VACUUM INTO),
│   │                                       # 12-step rebuild foreign_keys guard, sync_base_shadow/sync_license_hwm kernel, CDC
│   ├── axioma-mode-migration/              # OnlineModeMigrationOrchestrator, TableMerkleVerifier, 4s cutover (deps: store-pg + store-sqlite)
│   ├── axioma-wasm-host/                   # Wasmtime =51.0.1 WASI 0.2 p2 (NaN canon, Fuel+Mem+Epoch, relaxed_simd=false, cow=false,
│   │                                       # Pooling+InstancePre+release_idle_pool_memory, local HMAC-verified .cwasm cache, 0 wasi-http)
│   ├── axioma-xml-xsd/                     # libxml2 <=200 LOC (NONET, 0 DTD), uppsala shadow, calamine, zip-bomb guard, transcode
│   ├── axioma-parser-sandbox/              # OsSandboxRunner (bwrap+Landlock+seccomp / Seatbelt / Win JobObject+WFP) + WorkerDispatchRegistry
│   ├── axioma-render/                      # Isolated Typst 0.15.1 World worker pool (timeout-bounded, JSON-only) PDF/A-2u/3u + rust_xlsxwriter
│   ├── axioma-olap/                        # Arrow 60.2 / Parquet streaming IPC
│   ├── axioma-launcher/                    # 4-role Ed25519 TUF .axup verifier (tough >= 0.24.1 + key-uniqueness) + Slot A/B +
│   │                                       # rustls-platform-verifier + WYSIWYS Browser Native Messaging / 127.0.0.1 signing bridge seam
│   │
│   │  ── Tier 2: Universal ERP Platform Domains, Connectivity & Pipelines ──
│   ├── axioma-org/                         # L0..L3 Org hierarchy, RefDirection, ExtIdentityLink/Alias, party_identifiers, tax_group_memberships,
│   │                                       # entity_timezone, Data Residency Pod metadata, generic PII Vault
│   ├── axioma-parties/                     # Universal Business Partner (SAP BP), contracts, temporal legal attributes
│   ├── axioma-stock/                       # Warehouses, FIFO/AVCO lots, reserves, stocktake, shortage (0 AccountId coupling!)
│   ├── axioma-studio/                      # Managed Forms 2.0 (UiSchemaV2, Semantic UI Slots + deprecation demotion, FormSession, GridWindow,
│   │                                       # cst_*, Zero-Float CEL, OverlaySandbox, PublishGatekeeper SPI, DomainCalculator SPI, Promote-to-Code)
│   ├── axioma-licensing/                   # 3-plane .axlic (open delivery_channel), 4-layer HWM clock-rollback, staff_epoch/policy_epoch revoke,
│   │                                       # 3-of-5 Shamir HW quorum, ControLLM leases, OperationClassifier SPI
│   ├── axioma-partners/                    # Multi-org Partner/Franchise Console, StaffEpochRevoker, Handover, OKLCH White-Label
│   ├── axioma-marketplace/                 # 4-role TUF (tough >= 0.24.1) + offline attestation CAS + 4-barrier Kill-Switch (<5ms) + Apps 2B
│   ├── axioma-analytics/                   # SemanticQuery engine, PG 19 ROLLUP/CUBE compiler, QueryCostGuard
│   ├── axioma-edo/                         # Generic EDO Envelope FSM, Roaming Planner, ReceiptCutoffPolicy SPI, 2-TX Sync Worker, Offline ZIP
│   ├── axioma-banking/                     # StatementParserPort, 5-Level Dedup, OAuth Fencing, Money Execution Ban (draft-only + HumanActorProof),
│   │                                       # polymorphic BankAccountRef, BEC PayeePreflightPort, Acquiring Subset-Sum Recon
│   ├── axioma-integrations/                # Inbound Webhooks, Cursor Polling, SiblingAdmission (60s JTI + staff_epoch), Canonical JCS Fact Bus, Outbox
│   ├── axioma-archive/                     # WORM document sealing, retention horizon calculator, detached SignatureRestampPort outbox drainer
│   ├── axioma-ocr/                         # ClamAV CLEAN receipt verifier, sandboxed Docling intake, XPIA-sanitized draft persistence
│   ├── axioma-content-watch/               # Clean-room dual-reader content/regulatory watcher, polygon shadow replay, TUF release breaker
│   ├── axioma-submission/                  # Generic Fenced Claim/Send/Ack Submission FSM, ComplianceWorkflowFSM, pluggable calendar deadlines
│   │
│   │  ── Tier 3: Composable Host Transports & OEM Bridges (0 Product Routes!) ──
│   ├── axioma-api/                         # Axum 0.8 + 9-barrier Tower + OpenApiRouter (utoipa-axum) + AxiomaRouterBuilder + rmcp =3.12.1 +
│   │                                       # WS Poke Hub seam + ServerKit
│   ├── axioma-client-bridge/               # flutter_rust_bridge =2.13.0 Native kernel (GridSession, FormSession, Offline SQLite lifecycle)
│   ├── axioma-oem-runtime/                 # UniFFI =0.31.0 multi-thread Tokio runtime + 30s watchdog helper
│   │
│   │  ── Tier 4: Deterministic Verification & Developer Tooling ──
│   ├── axioma-testkit/                     # TestPg19 OnceLock harness, TestLicenseBuilder, TestWasmGuestBuilder
│   ├── axioma-vopr/                        # Single-threaded DST engine (SimClock, ChaCha8Rng, SimDisk, DST-F01..15, ddmin, SPI traits)
│   ├── axioma-chaos/                       # Open ChaosSuiteBuilder + JCS integer-SLO runner + 9 platform chaos probes
│   ├── axioma-ci/                          # Config-driven Anti-Decay CI (L01..L17, Clean Core ban, Canary EXIT 11, Zero-Skip EXIT 12, JCS 440)
│   ├── axioma-ctx/                         # syn AST slicer (build, verify-freshness, locate, slice)
│   ├── axioma-cli/                         # Developer & AI CLI + dev-mcp (12 tools)
│   └── axioma-release-gate/                # Composable release-gate framework
├── ui/
│   ├── flutter/axioma_flutter_ui/          # Thin Flutter Native Desktop/Mobile kit: AxFormRenderer, AxDataGrid (two_dimensional_scrollables),
│   │                                       # AxWebViewSlot (SEP-1865), AxHitlDrawer, AxPersonaShell, AxTheme (0% business logic, 0% Web)
│   └── web/axioma-web-ui/                  # @axioma/web-ui Thin React 19 / TS strict kit: AxFormRenderer, AxDataGrid (@tanstack/react-table v9),
│                                           # AxIframeSandboxHost, AxHitlDrawer, AxPersonaShell, applyBrandTokens, MoneyDto
├── contracts/
│   ├── wit/                                # axioma-core@1.0, axioma-extension@1.0
│   └── schemas/                            # ui-schema-v2.json, axlic-v1.json, axpkg-manifest-v1.json (0 product enums!)
├── golden-vectors/                         # Frozen RFC 8785 (440), Hamilton allocation, CumulativeTargetPoster vectors
└── legacy/
    └── dart-v1/                            # Frozen read-only archive of Dart packages/axioma_* & contracts/axioma_*
```

#### Strict Acyclicity Rules (Enforced by Kahn's Algorithm in `axioma-ci`)

- **Tier 0** crates depend ONLY on Tier 0 (`axioma-core` → `[]`; `axioma-ports` → `[core]`; `axioma-authz` → `[core, ports]`; `axioma-schema-gen` → `[core]`).
- **Tier 1** crates depend ONLY on Tier 0 (+ `libsqlite3-sys` for `store-sqlite`; `xml-xsd` for `parser-sandbox`; `store-pg` + `store-sqlite` ONLY inside `axioma-mode-migration`). **Never** `store-pg -> store-sqlite` or `wasm-host -> studio`!
- **Tier 2** crates depend ONLY on Tier 0 (+ strictly acyclic Tier 2 edges: `parties -> org`, `stock -> org, parties`, `partners -> licensing`, `marketplace -> wasm-host`, `edo/banking/archive/submission -> integrations`). **Zero** Tier 2 crate depends on `store-pg`, `store-sqlite`, or `api`!
- **Tier 3** crates compose Tiers 0–2 and expose **Builder/Registry APIs** so products inject their own routes, commands, and queries without modifying Tier 3.

### 4.2 Clean Core Law (Zero Product Names, Zero Country Tokens)

Enforced as a blocking CI rule in `axioma-ci` across 100% of `erp-sdk/crates/**`, `erp-sdk/ui/**`, and `erp-sdk/contracts/**`:

1. **Zero Product Identifiers:** Forbidden case-insensitive tokens in source, SQL, JSON schemas, error URNs, env vars, and public docs: `aifina`, `airesto`, `flexcrm`, `billium`, `agelto`, `resto_`, `afpkg`, `afmig`, `AFSB` *(except explicit legacy wire compatibility adapter in `axioma-parser-sandbox`)*, `AfForm*`, `AfDataGrid`.
2. **Zero Country / Statutory Tokens:** Forbidden tokens in Layer 0: `fns`, `knd`, `mchd`, `54fz`, `402fz`, `152fz`, `63fz`, `58n`, `nk_rf`, `rkn179`, `inn`, `snils`, `kpp`, `bik`, `usn`, `osno`, `kudir`, `pbu18`, `egais`, `ofd`, `kkt`, `astral`, `kontur`, `art251`, `art86`, `art93`.
3. **Unified Platform Branding & Wire Tokens:**

| Artifact / Surface | Legacy / Fragmented Name | Canonical `erp-sdk` v2 Standard |
|---|---|---|
| Rust crates / modules | `aifina-*` / `axioma_*` (Dart) | `axioma-<noun>` (`kebab-case`) / `axioma_<noun>` |
| Flutter & React UI components | `AxDataGrid` (Flutter) vs `AfDataGrid` / `AfFormRenderer` | Uniform **`Ax*`** across both Flutter and React (`AxFormRenderer`, `AxDataGrid`, `AxWebViewSlot`, `AxIframeSandboxHost`, `AxHitlDrawer`, `AxPersonaShell`) |
| Error codes & RFC 9457 URN | `aifina.<domain>.<reason>` / `urn:aifina:problem:...` | Platform: `axioma.<domain>.<reason>` / `urn:axioma:problem:<domain>:<reason>`<br>Product: `<product>.<domain>.<reason>` / `urn:<product>:problem:<domain>:<reason>` |
| File extensions | `.axlic`, `.afpkg`, `.aup`, `.aifina-backup`, `.aifina.lock`, `.aifina.keystore` | `.axlic` (license), `.axpkg` (extension), `.axup` (TUF update), `.axbak` (backup), `.axlock` (lock), `.axkeystore` (keystore) — with `StorageBranding` override for legacy compatibility |
| HTTP headers | `AiFina-Version`, `X-Flex-Sibling-Token`, `X-Axioma-Wire-Signature` | `Axioma-Version` (plus product header alias), `X-Axioma-Sibling-Token`, `X-Axioma-Wire-Signature`, `Idempotency-Key` |
| Env vars | `AIFINA_CGROUP_LEAF_BASE`, `AIFINA_*` | `AXIOMA_*` |
| SQL schema / RLS policies | `axioma.*`, `axioma_app`, `axg_*` | **Keep** `axioma.*`, `axioma_app`, `axg_*` (already clean!) |

### 4.3 Developer-Grade Rust API Standards (Ergonomic for `AiResto` & 3rd-Party ERPs)

1. **Internal 4-Layer Hexagonal Layout:** Every domain/platform crate follows `src/{domain,ports,application,adapters}/` (max `400` LOC target / `500` LOC hard cap per handwritten file, `#![forbid(unsafe_code)]`, `#[non_exhaustive]` on public enums & error types).
2. **One-Line Product Typed IDs (Poka-Yoke):**
   ```rust
   // Inside any product crate (e.g. airesto-pos or aifina-ledger):
   axioma_core::define_typed_id!(
       /// Restaurant table order identifier (`ord_01J...`).
       TableOrderId,
       "ord"
   );
   ```
3. **Explicit Units & Zero Hidden Defaults:**
   - Money: `Money { minor: i64, currency: CurrencyCode }` (`|minor| <= MAX_SAFE_MONEY_MINOR`), `WireMoney` for full-`i64` aggregates; wire JSON strictly `{"currency":"RUB","minor":"1250050"}` (RFC 8785 JCS, `0` floats).
   - Rates & Rounding: `RationalRate { num: i64, den: i64 }` (`den > 0`) + explicit `RoundingMode` (**never** implement `Default`).
   - Quantities & Time: `QtyScaled11(i128)`, `QtyMicro(i64)`, `BusinessDate` (`YYYY-MM-DD`, `jiff 0.2`), `*_utc_ms: i64` (**`chrono` banned workspace-wide**).
4. **Uniform Verb Lexicon Across All Crates:**
   - Reads (0 side effects): `get_<noun>`, `list_<nouns>` (cursor-paginated), `query_<view>`, `evaluate_<rule>`, `quote_<target>`.
   - Writes (strictly via `CommandBus`): `create_<noun>`, `commit_<noun>`, `post_<doc>`, `reverse_<noun>`, `supersede_<noun>`, `lock_<scope>`, `install_<bundle>`.
   - External irreversible actions (must accept `&HumanActorProof`): `submit_<artifact>`, `push_<draft>`, `revoke_<credential>`.
   - **Banned:** `process_*`, `handle_*`, `do_*`, `*Manager`, `*Helper`, `*Util`, `*Impl`, and `update_*`/`delete_*` on WORM/temporal records.
5. **Typed Composition Root Pattern (Zero God-Crates):**
   ```rust
   // Product composition binary (e.g., airesto-server/src/main.rs or aifina-server/src/main.rs):
   let router = AxiomaRouterBuilder::new(platform_cfg)
       .with_ability_catalog(Arc::new(AiRestoAbilityCatalog))
       .with_persona_catalog(Arc::new(AiRestoPersonaCatalog))
       .with_operation_classifier(Arc::new(AiRestoOperationClassifier))
       .with_publish_validator(Arc::new(TtkRecipePublishValidator))
       .with_domain_routes(airesto_api::routes())
       .with_mcp_tools(airesto_api::mcp_tools())
       .build()?;
   ```
6. **Uniform Error Contract:** Every crate error derives `thiserror::Error` and implements `axioma_core::IntoProblemDetails`, guaranteeing RFC 9457 JSON with a deterministic `code`, `type` URN, HTTP `status`, `retryable` flag, and actionable `hint` for both humans and AI agents.

---

## 5. Step-by-Step Refactoring Roadmap (Phased, Safe, Incremental)

### Core Invariant: Zero Breakage to `AiFina` PASS-1 & Lockstep With Pre-PASS-2 Master Plan

> **Execution Sequence Synchronization:** This roadmap executes in strict lockstep with `/home/vostrikov/projects/aifina/plan/pre-pass2-architecture-unification/03-EXECUTION-CARDS-PRE-PASS2.md` (Waves `P0` + `U1..U4` in `aifina` complete all Wave 0 decoupling + Portal-ready seams + `packs/ru/connector` slimming first, then Waves `E1.1`, `E2.1`, `E3.1`, `E3.2` execute Waves `1..4` below with zero cross-repo double churn).

Active `AiFina` work (`card-gate.sh`, PASS-1 stability) **must never freeze or break**. We achieve this via two strict engineering mechanisms:
1. **Decouple-in-Place First (Wave 0 / `P0.1..P0.4` + `U1..U4`):** Break hidden edges, freeze Portal-ready contracts (`DualDbSqlTx`, `SanitizedDbError`, `AtcpV2Manifest`, `SyncEnvelopePort`, `LicenseHwmState`, `SigningIntentEnvelope`), and stage `axioma-{edo,banking,integrations,archive,ocr,content-watch,submission}` inside `aifina` while all existing tests stay green.
2. **Facade Re-Export Strangler Pattern (Waves 1–4 / `E1.1..E3.2`):** When a crate lifts into `erp-sdk` (e.g., `axioma-core`), the original `aifina-core` crate in `aifina` remains in place as a **thin facade** (`pub use axioma_core::*;` + AiFina-only IDs/catalogs/adapters). All downstream `aifina` crates compile untouched without mass find-and-replace PRs!

### Wave 0 — Pre-Extraction Decoupling Inside `aifina` (PASS-1 Safe, 1–2 Weeks)

| Deliverable | Exact Files Touched in `aifina` | Verification Gate |
|---|---|---|
| **0.1 Public `define_typed_id!` & Split Problem Catalog** | `aifina-core/src/ulid/typed_ids.rs`, `problem/catalog.rs` (split `platform_catalog.rs` vs `product_catalog.rs`), alias `MAX_SAFE_MONEY_MINOR` | `card-gate.sh -p aifina-core` |
| **0.2 Break `wasm-host -> studio` & `wasm-host -> tax.wit`** | Move `aifina-wasm-host/src/tax_pack_host.rs` → `aifina-tax-host`; move `posting_sandbox.rs` → `aifina-docs` (or behind generic WIT). Remove `aifina-studio` from `aifina-wasm-host/Cargo.toml` | `card-gate.sh -p aifina-wasm-host,aifina-tax-host,aifina-docs` |
| **0.3 Fix `schema-gen` Hidden Back-Edge & Seal Enum** | Eliminate `include_str!("../../aifina-store-{pg,sqlite}/...")` in `aifina-schema-gen/src/lib.rs:51-64`; replace `LedgerSealedHeader` with `DeferredSealHeader`; introduce `SchemaModule` trait | `card-gate.sh -p aifina-schema-gen` + zero DDL diff |
| **0.4 Decouple `stock`, `authz`, `licensing`, `studio`** | `aifina-stock`: `Pool.account: AccountId` → `Option<CostPoolKey>`; `aifina-authz`: introduce `AbilityCatalog`/`PersonaCatalog`/`SodRuleCatalog` traits; `aifina-licensing`: introduce `OperationClassifier` trait; `aifina-studio`: move `personas/*` out to `aifina-api`/`aifina-docs` | `card-gate.sh -p aifina-stock,aifina-authz,aifina-licensing,aifina-studio` |
| **0.5 Split `store-pg` / `store-sqlite` Kernel Modules Internally** | Separate `kernel/` (PG 8-GUC, pool, outbox, custody, PII, sync; SQLite safety gate, keystore, opener, anchor, backup) from `adapters/` (accounting repos) and isolate `migration/` (`sqlite_pod_ops`) | `card-gate.sh -p aifina-store-pg,aifina-store-sqlite` |

### Wave 1 (`Card E1.1`) — Bootstrap `erp-sdk` v2 Workspace & Extract Tier 0 + `axioma-ci`/`axioma-ctx` (1–2 Weeks)

1. **Freeze Dart v1:** Tag `erp-sdk` as `v1.0-dart-final`, move `packages/axioma_*`, `contracts/axioma_*`, `tools/*`, `spikes/*` into `legacy/dart-v1/` (read-only), copy golden vectors into `golden-vectors/`, and replace root `README.md`/`CLAUDE.md` to reflect v2 Rust Core.
2. **Initialize Rust Workspace:** Create `erp-sdk/Cargo.toml` (Edition 2024, `rustc >= 1.99.1`, identical workspace lints & `deny.toml` CVE/license bans), `versions.toml` (8 lanes).
3. **Lift Tier 0 + CI/Ctx:** Extract `axioma-core`, `axioma-ports` (with `DualDbSqlTx`, `SanitizedDbError`, WYSIWYS signing, `AtcpV2Manifest`, `SyncEnvelopePort`, `LicenseHwmState`), `axioma-authz`, `axioma-schema-gen` (engine + `Axioma{Core,Sync,Edo,Banking,Integrations}Schema`), `axioma-ci` (with **Clean Core Ban** enabled from Day 1 + Canary `EXIT 11` + JCS 440 + Kahn DAG check), and `axioma-ctx`.
4. **AiFina Adoption (Zero-Breakage):** Pin `erp-sdk` via path or Git tag `v2.0.0-alpha.0` in flattened root `aifina/Cargo.toml`. Convert `aifina-core`, `aifina-ports`, `aifina-authz` to thin facades re-exporting `axioma_*` + AiFina-only IDs/ports/catalogs; `aifina-schema-gen` becomes a product table catalog crate calling `axioma_schema_gen::DualDbDdlCompiler`.

### Wave 2 (`Card E2.1`) — Extract Tier 1: Storage Engines & Hardened Sandboxes (2–3 Weeks)

1. **Lift Storage Kernel:** Extract `axioma-libsqlite3-sys`, `axioma-store-sqlite` (11 kernel modules + `StorageBranding` + `BEGIN IMMEDIATE`/`VACUUM INTO`/12-step guard + `sync_base_shadow`/`sync_license_hwm`), `axioma-store-pg` (kernel modules + `SanitizedDbError` + Leak-Free HMAC CAS + `sync_tenant_seq`/`sync_changelog` kernel + `lock_timeout`/`NOT VALID` migrator), and `axioma-mode-migration` (`OnlineModeMigrationOrchestrator` + `MigrationTableCatalog` SPI).
2. **Lift Sandboxes & Runtime:** Extract `axioma-wasm-host` (Wasmtime `51.0.1` deterministic pooling + local HMAC `.cwasm` cache, 0 `wasi-http`), `axioma-xml-xsd` (generic `libxml2`/`uppsala`/`calamine`/`zip_bomb_guard`), `axioma-parser-sandbox` (`OsSandboxRunner` + `WorkerDispatchRegistry`), `axioma-render` (isolated `Typst World` worker pool + `rust_xlsxwriter`), `axioma-olap`, and `axioma-launcher` (`tough >= 0.24.1` + Slot A/B + `rustls-platform-verifier` + WYSIWYS Native Messaging seam).
3. **AiFina Adoption:**
   - Point `[patch.crates-io] libsqlite3-sys` to `axioma-libsqlite3-sys`.
   - Delete duplicated kernel files from `aifina-store-pg` (~12k LOC removed) and `aifina-store-sqlite` (~10k LOC removed); re-export `axioma_store_{pg,sqlite}::*` so PASS-1 tests remain green.
   - `aifina-store-pg` drops its dependency on `aifina-store-sqlite`!

### Wave 3 (`Card E3.1`) — Extract Tier 2: Universal ERP Domains, Connectivity & Pipelines (2 Weeks)

1. **Lift Shared Domains & Connectivity:** Extract `axioma-org`, `axioma-parties`, `axioma-stock`, `axioma-studio`, `axioma-licensing`, `axioma-partners`, `axioma-marketplace` (security/TUF `tough >= 0.24.1`/KillSwitch core from `aifina-reghub`), `axioma-analytics` (`SemanticQuery` engine), plus the 7 Pre-PASS-2 universal connectivity/pipeline crates (`axioma-edo`, `axioma-banking`, `axioma-integrations`, `axioma-archive`, `axioma-ocr`, `axioma-content-watch`, `axioma-submission`).
2. **AiFina Adoption:**
   - Replace internal implementations in `aifina-{org,parties,stock,studio,licensing,partners}` and staged `crates/axioma-*` with thin product wrappers (e.g., `aifina-studio` registers `GlBalancePublishValidator` + Chief/Owner personas; `aifina-licensing` registers `AifinaOperationClassifier`; `aifina-reghub` retains MoR/NPD billing atop `axioma-marketplace`).
   - Run scoped verification gates (`check-clean-core.sh`, `cargo clippy`, `cargo test --lib`).

### Wave 4 (`Card E3.2`) — Extract Tier 3–4: Host Transports, Thin UI Renderer Kits & DST Toolkits (2–3 Weeks)

1. **Lift Transports & OEM:** Extract `axioma-api` (`AxiomaRouterBuilder` + `OpenApiRouter` + 9-barrier Tower + `rmcp` + WS Poke Hub seam + `server-kit`), `axioma-client-bridge` (FRB v2 kernel + non-blocking `StreamSink`), `axioma-oem-runtime`.
2. **Lift Verification & Dev Tools:** Extract `axioma-testkit` (`TestPg19`, `TestLicenseBuilder`), `axioma-vopr` (DST kernel + SPI traits), `axioma-chaos` (open runner + 9 platform probes), `axioma-cli`, `axioma-release-gate` (`axioma-ctx` already lifted in Wave 1).
3. **Lift Thin UI Renderer Kits:**
   - Extract `ui/flutter/axioma_flutter_ui` (`AxDataGrid`, `AxFormRenderer`, `AxWebViewSlot`, `AxHitlDrawer`, `AxPersonaShell`, `AxTheme`) from `apps/aifina-client`.
   - Extract `ui/web/axioma-web-ui` (`@axioma/web-ui`) from `apps/aifina-web`.
4. **AiFina Adoption:** `aifina-api` mounts its accounting routes onto `AxiomaRouterBuilder`/`OpenApiRouter`; `apps/aifina-client` and `apps/aifina-web` import the shared renderer kits and remove duplicated UI shell code. Tag **`erp-sdk v2.0.0-alpha.1`** (Pre-PASS-2 Ready Gate) / **`rc.1`** before Wave 5.

### Wave 5 — Bootstrap `AiResto` on Top of `erp-sdk` v2 ("Rule of Two" Validation, 2–3 Weeks)

`AiResto` serves as the **mandatory proof-of-architecture consumer** before freezing `erp-sdk v2.0.0`:

1. **Create `airesto` Workspace (`crates/airesto-rs/Cargo.toml`):**
   - Depend on `erp-sdk` `v2.0.0-rc.1` (`axioma-{core,ports,authz,schema-gen,store-sqlite,store-pg,mode-migration,org,parties,stock,studio,licensing,partners,wasm-host,launcher,api,client-bridge,vopr,ci}`) with `default-features = false` and single `[patch.crates-io] libsqlite3-sys`.
2. **Define Restaurant Domain Layer (0% platform boilerplate!):**
   - Typed IDs in 5 lines via `axioma_core::define_typed_id!`: `CheckId("chk")`, `TableOrderId("ord")`, `RecipeId("ttk")`, `KitchenTicketId("kds")`, `ShiftId("shf")`.
   - Domain crates: `airesto-pos` (120 FPS offline register), `airesto-kds` (kitchen display), `airesto-ttk` (recipes/BOMs & ingredient write-offs built directly on **`axioma-stock`** FIFO lots!), `airesto-hall`, `airesto-delivery`.
   - Country pack: `packs/ru-horeca` (54-FZ KKT fiscalization, EGAIS, Mercury, Catering VAT Art. 149 — taking `catering_tables.rs` out of AiFina!).
3. **Wire Platform SPIs:**
   - `AiRestoSchemaModule` → `axioma-schema-gen` immediately compiles **PG 19 Paired FORCE RLS + SQLite 3.54 STRICT encrypted offline POS** migrations with zero hand-written RLS!
   - `AiRestoAbilityCatalog` + `AiRestoPersonaCatalog` (Waiter, Cashier, Chef, Shift Manager, Franchise Owner) → `axioma-authz`.
   - `TtkRecipePublishValidator` (validates recipe yield/allergen/stock integrity) → `axioma-studio`.
   - `AiRestoOperationClassifier` → `axioma-licensing` (per-terminal POS slots, offline grace).
4. **Boot Thin UIs:**
   - `apps/airesto-pos` (Flutter Native Linux/Windows/iPad 120 FPS) composes `axioma_flutter_ui` + `axioma-client-bridge` + `axioma-store-sqlite` (`StorageSafetyGate` + `seal.jcs` + `Slot A/B` launcher).
   - `apps/airesto-backoffice` (React 19 Web) composes `@axioma/web-ui` + `axioma-api`.
5. **Hard Acceptance Gate:** If bootstrapping `AiResto` reveals *any* accounting assumption, leaky trait, or missing hook in `erp-sdk`, fix it in `rc.2` before cutting **`erp-sdk v2.0.0`**.

---

## 6. Risks & Anti-Patterns to Avoid

| # | Risk / Anti-Pattern | Concrete Manifestation in This Codebase | Mandatory Mitigation |
|---|---|---|---|
| 1 | **Premature Over-Abstraction ("Generic Repository Soup")** | Designing speculative traits for 1 consumer or wrapping `sqlx::Transaction`/`rusqlite::Connection` in a generic `AsyncDbTrait` that breaks Rust lifetime/borrowing ergonomics or SQLite synchronous `BEGIN IMMEDIATE` semantics. | Enforce the **Rule of Two**: every new SPI trait must have concrete signatures validated against *both* `AiFina` and `AiResto`. Keep DB transactions concrete inside each dialect adapter (`&mut TenantTx` in PG, `&LocalImmediateTx` in SQLite), never behind a lowest-common-denominator ORM trait. |
| 2 | **Multi-Repo Version Hell & Diamond Splits** | `erp-sdk`, `aifina`, and `airesto` drifting on `wasmtime`, `rusqlite`, `libsqlite3-sys`, `sqlx`, `jiff`, `arrow`, or `flutter_rust_bridge` — causing duplicate crate compilation or `links = "sqlite3"` Cargo link failure. | Maintain a single **Platform BoM** (`axioma-bom` / `versions.toml`) verified by `axioma-ci`. Publish `erp-sdk` crates as a **coordinated release train** (synchronized version across all `axioma-*` crates via private Cargo registry or locked Git tag). Run a nightly cross-repo compatibility CI matrix (`erp-sdk main` × `aifina` × `airesto`). |
| 3 | **Recreating God-Adapter Crates** | Repeating the `aifina-store-pg` (37k LOC, 25 deps) / `aifina-store-sqlite` (58k LOC, 27 deps) / `axioma_data` (`AUD-08`) pattern inside `erp-sdk`. | `axioma-store-pg` and `axioma-store-sqlite` are **strictly storage kernels** (`<= 5` internal deps, Tier 0 + `libsqlite3-sys` only). Domain repositories live inside their owning domain/product adapter crates. `axioma-ci` enforces max fan-in/fan-out limits per tier. |
| 4 | **Hidden Dependency Back-Edges** | `aifina-schema-gen/src/lib.rs:51-64` using `include_str!("../../aifina-store-pg/...")` bypasses Cargo's dependency graph; `aifina-store-pg` depending on `aifina-store-sqlite` breaks server-only builds; `aifina-wasm-host` importing `aifina-studio`. | Ban `../..` relative `include_str!` / `include_bytes!` across crate boundaries in `axioma-ci`; enforce strict 5-tier DAG via Kahn's algorithm on `cargo metadata`. |
| 5 | **Leaky Enums & Product Nouns Drifting Back into Layer 0** | Adding `OperationLicenseClass::PosFiscalPrint`, `MutabilityPolicy::LedgerSealedHeader`, `TksSubmissionProvider`, or `if !{'aifina','airesto'}` into `erp-sdk` under deadline pressure. | Blocking **`axioma-ci` Clean Core Gate** (regex + AST ban on all product names and country tokens) + `#[non_exhaustive]` on platform enums + open string/trait registries instead of closed product enums. |
| 6 | **Big-Bang Migration Breaking `AiFina` PASS-1** | Attempting to rewrite all 43 `aifina` crates' imports in a single multi-week branch while PASS-1 cards are actively landing. | Strictly follow **Wave 0 (in-place decoupling) → Facade Re-Export Strangler Pattern** (`aifina-core` re-exports `axioma-core`). Each wave lands as small, independently green PRs passing `card-gate.sh`. |
| 7 | **Feature-Flag & Binary Bloat for Edge/POS Clients** | Offline POS binary (`airesto-pos`) accidentally linking `sqlx`, `axum`, `typst`, or `libxml2` because `erp-sdk` crates enable heavy defaults. | Maintain `default-features = false` on **100%** of `[workspace.dependencies]` (matching `aifina-rs/Cargo.toml` discipline) and add a binary-size / banned-transitive-dep check (`cargo tree` gate) for offline client builds. |
| 8 | **Security Invariant Regression at Extraction Seams** | Losing `IdempotencyReplayProbe`-before-`KillSwitchAndLicenseGate` ordering when splitting `aifina-api` into `axioma-api`, or accidentally pulling `chrono` (`RUSTSEC-2026-0543`) via `rmcp/auth`, `sqlx/chrono`, or `flutter_rust_bridge/chrono`. | Preserve identical `deny.toml` (`banned_crates`), `#![forbid(unsafe_code)]`, `unwrap_used = "deny"`, `float_arithmetic = "deny"`, and run the **negative Canary Gate (`EXIT 11`)** + **Zero-Skip (`EXIT 12`)** in `erp-sdk` CI identically to `aifina`. |
| 9 | **Split-Brain Truth (Dart v1 vs Rust v2, Flutter vs React)** | Engineers or AI agents patching legacy Dart packages in `erp-sdk/packages/` or drifting `UiSchemaV2` between `axioma_flutter_ui` and `@axioma/web-ui`. | Freeze Dart v1 into `legacy/dart-v1/` in Wave 1 (read-only CODEOWNERS lock) and validate both Flutter and React renderers against the exact same JSON golden fixtures emitted by `axioma-studio`. |

---

## Summary Checklist Before Executing Wave 0

- [ ] Confirm private Cargo distribution mechanism for `erp-sdk` v2 crates (Git tag pins first during `v2.0.0-alpha.*`, private sparse registry such as Kellnr/Forgejo/Cloudsmith before `v2.0.0`).
- [ ] Approve Wave 0 decoupling PRs inside `aifina` (5 scoped, PASS-1-safe PRs with zero behavior changes).
- [ ] Cut `v1.0-dart-final` git tag on `erp-sdk` before initializing the Wave 1 Rust workspace.
- [ ] Gate `erp-sdk v2.0.0` GA strictly on **both** `AiFina` running cleanly on extracted crates AND `AiResto` bootstrapping Wave 5 with zero Layer 0 hacks.
