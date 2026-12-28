# Airesto & `airesto-sdk` Migration Guide

This guide describes what changed in `axiomasoft/erp-sdk` during the SDK Pyramid overhaul, confirms backwards compatibility for `airesto`, and defines the symmetric upgrade blueprint for `airesto-sdk`.

## 1. What Was Added to `erp-sdk`

1. **Workspace layout reorganized into 4 folders (package names UNCHANGED!)**:
   - `kernel/` (14 crates): `core`, `ports`, `authz`, `runtime`, `schema-gen`, `libsqlite3-sys`, `store-pg`, `store-sqlite`, `mode-migration`, `wasm-host`, `api`, `client-bridge`, `oem-runtime`, `launcher`.
   - `platform/` (10 crates): `metadata`, `workflow`, `studio`, `org`, `parties`, `stock`, `analytics`, `olap`, `render`, `licensing`.
   - `integrations/` (11 crates): `edo`, `banking`, `integrations`, `submission`, `ocr`, `archive`, `content-watch`, `xml-xsd`, `parser-sandbox`, `partners`, `marketplace`.
   - `tooling/` (7 crates): `ci`, `ctx`, `cli`, `testkit`, `vopr`, `chaos`, `release-gate`.
   - Because Cargo resolves git dependencies by `[package].name` (`erp-sdk-*`, `libsqlite3-sys`), this reorganization causes **0 breaking changes** in `airesto` or `aifina`.
2. **`erp-sdk-core` (`kernel/core`)**:
   - Checked money helpers: `Money::{checked_neg, checked_mul_i64, abs_checked, checked_sum, is_zero, is_positive, is_negative}`.
   - Typed IDs: `EventId` (`evt_...`), `LeaseId` (`lse_...`).
   - New modules: `pagination`, `fencing`, `event`, `module`, `ui_ext`.
3. **`erp-sdk-ports` (`kernel/ports`, still 0 runtime/DB/HTTP deps)**:
   - New modules: `cqrs_typed`, `events`, `fencing`, `seat_lease`, `sql_batch`, `integrations` (`BillingPort`, `QuotaMeteringPort`, `NotificationPort`, `WebhookIngressPort`, `WebhookEgressPort`, `FederationBridgePort`, `SearchSourcePort`), `module` (`ErpModule`, `ModuleRegistrar`).
4. **`erp-sdk-authz` (`kernel/authz`)**:
   - New modules: `capability` (`CapabilitySet`, `ModularAbilityRegistry`), `scope_guard` (`ScopeGuard`, `ScopePolicySnapshot`, `PolicySnapshotProvider`), `snapshot_cache` (`ZeroTtlVersionedCache` with `u64` `rules_version` and manual `Default`).
5. **`erp-sdk-runtime` (`kernel/runtime`, NEW crate, 0 DB/HTTP/Tokio deps)**:
   - `ModuleHost`, `ServiceContainer` (`Config > Module > Default`), `ModularCommandBus`, `ModularQueryBus`, `ModularEventBus`, `UiExtensionRegistry`, `in_memory::*`, `block_on_sync`.
6. **`erp-sdk-metadata` (`platform/metadata`, NEW crate, 0 DB/HTTP/Tokio deps)**:
   - Declarative `CatalogSpec`, `DocumentSpec`, `AccumulationRegisterSpec`, `InfoRegisterSpec`, `CalculationRegisterSpec`, `ModuleLinkSpec`, `MetadataBundle`, typed `UiFormDocument` (`axioma.ui/v2`), `ReportSpec`, `PrintTemplateSpec`.
7. **`erp-sdk-workflow` (`platform/workflow`, NEW crate, 0 DB/HTTP/Tokio deps)**:
   - `VersionedRecord`, acyclic `ApprovalGraph` + `ApprovalInstance`, `OptionalCapabilityGuard`, `DocumentStatus`, multi-leg balanced `PostingCommitPlan` (`to_reversal`), `DocumentPostingHook`, `ScheduledJobHandler`, `PeriodCloseHook`.
8. **`erp-sdk-studio` (`platform/studio`)**:
   - Additive `AxiomaIrBundle::parse_with_allowed_worlds(bytes, allowed_worlds)` preserving original AST bytes.
9. **Reliability & CI hygiene**:
   - Replaced `saturating_add`/`saturating_sub` on minor units in `platform/licensing/src/credit_lease.rs` and `integrations/marketplace/src/domain/mor_billing.rs` with checked arithmetic.
   - Enforced zero runtime/DB/HTTP deps for `erp-sdk-ports`, `erp-sdk-metadata`, and `erp-sdk-workflow` in `tooling/ci/src/dag_gate.rs`.

## 2. Breaking Changes for `airesto`

**ZERO breaking changes.**
- Every struct-literal type used by `airesto` (`TableSpec`, `TenantPrologueCtx`, `AxlicIssueParams`, `ClockAnchorCheckInput`, `PluginSlotState::Active`, `MeteringIntent`, `DetectedPiiSpan`, `ShiftCandidate`, `ArrowRollupPlan`, `InputLimits`) is untouched.
- Every exhaustively-matched enum (`IdempotentClaimOutcome`, `ClockGuardVerdict`, `HwQuorumVerdict`, `OlapError`) is untouched.
- Every implemented trait (`DdlCompilerHooks`, `PublishGateValidator`, `PiiPatternDetector`) and re-exported port (`CommandBus`, `SemanticQuery`, `OutboxPort`, `HumanActorProof`) is untouched.
- `erp_sdk_banking::acquiring::reconciliation_engine` exports are untouched.

## 3. Lockstep `erp-sdk` Rev Bump Checklist for `airesto`

Because `airesto` asserts exact `TypeId` parity across `airesto-core`, `erp-sdk-core`, and `airesto-sdk-types` (and optionally pulls `aifina-*` via `aifina-test-host`), bump `erp-sdk` rev in **lockstep** across all 4 locations:

1. `airesto/Cargo.toml` — `[workspace.dependencies]` `erp-sdk-*` entries.
2. `airesto/Cargo.toml` — `[patch.crates-io] libsqlite3-sys`.
3. `airesto/crates/analytics/Cargo.toml` — inline `erp-sdk-olap` dependency.
4. `packages/airesto-sdk/Cargo.toml` — `erp-sdk-core` (plus new `erp-sdk-{ports,authz,runtime}`).
5. If `aifina-test-host` feature is enabled in `airesto`, align its `aifina` and `aifina-sdk-contracts` revs to the matching `erp-sdk` commit SHA.

## 4. Symmetric `airesto-sdk` Blueprint (Mirroring `aifina-sdk`)

Split the monolithic `packages/airesto-sdk/crates/types` crate cleanly while keeping `airesto-sdk-types` as a backwards-compatible re-export facade:

| New Crate | Mirrors in `aifina-sdk` | Responsibilities |
|---|---|---|
| `crates/contracts` (`airesto-sdk-contracts`) | `crates/contracts` | Pure DTOs (`RestaurantScope` v1, `PickupProjectV2`, menu/order/visit/shift/delivery/loyalty contracts, docs/MCP indexes) backed by `erp-sdk-core`. |
| `crates/metadata` (`airesto-sdk-metadata`) | `crates/metadata` | Fluent builders for HoReCa catalogs, kitchen/bar documents, stop-list & inventory registers, and `ModuleLink`s over `erp-sdk-metadata`. |
| `crates/domain` (`airesto-sdk-domain`) | `crates/domain` | Typed ports for menu/recipes/tech-cards, halls/tables, kitchen stations, orders/checks, shifts, delivery, and loyalty. |
| `crates/forms` (`airesto-sdk-forms`) | `crates/forms` | Typed Managed Forms 2.0 builders for POS, KDS, Waiter, and Back-Office screens. |
| `crates/workflow` (`airesto-sdk-workflow`) | `crates/workflow` | Order/shift lifecycle hooks, approval DAGs, posting/deduction plans, and scheduled jobs over `erp-sdk-workflow`. |
| `crates/sdk` (`airesto-sdk`) | `crates/sdk` | `AirestoModuleBuilder` & `AirestoHost` wrapping `erp-sdk-runtime::ModuleHost`; canonical slots (`order.pickup.fields`, hall/KDS/waiter slots, `app:resto_core`, `mod:resto_*`); 5-tuple `RestaurantScope` helpers; typed facades for billing, quotas, notifications, storage, and sibling federation. |
| `crates/testing` (`airesto-sdk-testing`) | `crates/testing` | `TestHost`, in-memory restaurant sandbox, `RestaurantCtxFixture`, manifest/event/authz/idempotency/slot conformance assertions, and a reference `pickup_counter` module example using `airesto:orders/order-hook@1.0.0`. |
| `crates/kit` (`airesto-sdk-kit`) | `crates/kit` | Move `kit*.rs` out of `crates/types` into a dedicated library + CLI binary. |
| `clients/airesto-sdk-client` | `clients/aifina-sdk-client` | Rust HTTP contract client matching `airesto`'s scope headers and `Idempotency-Key` rules, alongside `clients/airesto-sdk-dart`. |

### Additional Drift Fix Recommended in `airesto-sdk`
- Align `clients/airesto-sdk-dart` `RestaurantScope` prefixes (`tnt_`/`sel_`) with Rust `airesto-sdk-types` (`ten_`/`slr_`) and JSON Schema `contracts/restaurant-scope-v1.schema.json`.
- Update stale `axioma-core` / `4f8a044` metadata in `airesto-sdk/versions.toml`, `README.md`, and `pickup-counter-kit-r5.json`.
