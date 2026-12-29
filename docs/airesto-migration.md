# Airesto & `airesto-sdk` Migration Guide

This guide documents all Layer 1 (`axiomasoft/erp-sdk`) changes made during the SDK Platform Overhaul, confirms backwards compatibility for `airesto` and `airesto-sdk` based on a read-only audit, and defines the symmetric HoReCa upgrade blueprint for `airesto-sdk`.

## Audited Baselines & Target Pins

| Repository | Current Pin / SHA | Role |
| --- | --- | --- |
| `axiomasoft/erp-sdk` (base before overhaul) | `96b3dfade4f550abc475748fdf01e7e0c582e63c` | Layer 1 pre-overhaul baseline |
| `axiomasoft/erp-sdk` (verified Layer 1 code) | `5f9437b65a583fb82c5362cd9f6f9d2130cb0855` | Layer 1 Раздел 1 + physical dedup Stage 1 (`ff9173dc..5f9437b6`, +16,437 / -28 across 74 files) |
| `axiomasoft/airesto` | pins `erp-sdk@e7e286a0fe008f6efff1d883f8ea376602101de9` | Read-only audited consumer (15 `erp_sdk_*` crates) |
| `axiomasoft/airesto-sdk` | pins `erp-sdk@e7e286a0fe008f6efff1d883f8ea376602101de9` | Read-only audited SDK (`erp_sdk_core` only) |

> **Audit guarantee:** Neither `/home/vostrikov/projects/airesto` nor `/home/vostrikov/projects/packages/airesto-sdk` was modified during this overhaul.

---

## 1. What Was Added to `erp-sdk` (Pre-Overhaul + Раздел 1)

### Workspace Layout (Package Names Unchanged)
- `kernel/` (14 crates): `core`, `ports`, `authz`, `runtime`, `schema-gen`, `libsqlite3-sys`, `store-pg`, `store-sqlite`, `mode-migration`, `wasm-host`, `api`, `client-bridge`, `oem-runtime`, `launcher`.
- `platform/` (10 crates): `metadata`, `workflow`, `studio`, `org`, `parties`, `stock`, `analytics`, `olap`, `render`, `licensing`.
- `integrations/` (11 crates): `edo`, `banking`, `integrations`, `submission`, `ocr`, `archive`, `content-watch`, `xml-xsd`, `parser-sandbox`, `partners`, `marketplace`.
- `tooling/` (7 crates): `ci`, `ctx`, `cli`, `testkit`, `vopr`, `chaos`, `release-gate`.

### Раздел 1 Additions (`96b3dfad..71194c2c`, +5,130 / -112 lines across 31 files)

| Crate / Path | Added Capabilities |
| --- | --- |
| `platform/metadata` (`erp-sdk-metadata`) | `MetadataDiff`, `SchemaEvolutionPlan`, `diff_bundles`, `plan_evolution` (`schema_evolution.rs`); `ReferenceSpec` & `DeleteBehavior`; `NumberingSeriesSpec` & `NumberCollisionPolicy`; `CatalogHierarchyMode` (`GroupsAndItems` / `ItemsOnly`) & `owner_catalog`; `DocumentMovementsSpec`; strict AST `QueryDslSpec` (`query_dsl.rs`); `ObjectPermissionSpec` & FLS `FieldPermissionSpec` (`permissions.rs`); declarative `MetadataExtensionPatch` (`extension_patch.rs`). |
| `kernel/schema-gen` (`erp-sdk-schema-gen`) | `metadata_compiler.rs`: pure `compile_metadata_to_tables` & `compile_evolution_plan` targeting PostgreSQL 19 (`ENABLE + FORCE ROW LEVEL SECURITY`, composite hierarchy/owner/period indices) and SQLite 3.54 `STRICT` (zero `FLOAT`/`REAL`/`DOUBLE`, safe `ADD COLUMN` migrations, destructive `DROP` blocked). |
| `platform/studio` (`erp-sdk-studio`) | `application/metadata_ui_compiler.rs`: compiles `MetadataBundle` + forms + lists + reports + `MetadataExtensionPatch` into `axioma.ui/v2` schemas with `<= 9 sections / <= 128 controls` budget checks. |
| `kernel/runtime` (`erp-sdk-runtime`) | `override_chain.rs` (`OverrideChain` / `InterceptorPipeline`: prioritized `Before`/`Around`/`After` hooks, `replace_base`, fail-closed `ModuleEpoch` rollback); `outbox_relay.rs` (`DurableOutboxPort`, `InboxDeduplicationPort`, `EventRelayEngine` with lease/fencing, backoff, DLQ); `scheduler_runtime.rs` (`SchedulerPort`, `SchedulerRuntime` with distributed lease, `Skip`/`CatchUpOne`, idempotent `run_key`). Still zero `tokio`/`axum`/`sqlx`/`rusqlite` deps. |
| `kernel/wasm-host` (`erp-sdk-wasm-host`) | `contracts/wit/erp-sdk-plugin-1.0.wit`, `kernel/wasm-host/wit/erp-sdk-plugin-1.0.wit`, and `plugin_world.rs` adding the generic `erp-sdk:plugin@1.0.0` world alongside backwards-compatible `doc-posting-hook`. Zero-float `wasmparser` gate, fuel/memory limits, `ModuleEpoch` kill-switch. |
| `tooling/ci` (`erp-sdk-ci`) | Extended `dag_gate.rs` and `clean_core_gate.rs` covering all new modules and enforcing zero product/country tokens and zero DB/HTTP/async runtime leaks in pure crates. |

### Physical Deduplication Stage 1 Additions (`ff9173dc..5f9437b6`, +16,437 / -28 lines across 74 files)

| Crate / Path | Added Universal Capabilities (Available for `airesto` Deduplication) | Breaking Changes |
| --- | --- | --- |
| `kernel/authz` (`erp-sdk-authz`) | `audit_read`, `fls`, `human_actor_proof` (`GenericAiForbiddenCommitGuard`, `GenericMcpToolRegistry`), `pdp` (`parse_direction_scope`), `pii_scrubber` (`surrogates()`), `pii_vault_isolated`, `role_store`, `sod_engine`, `xpia::three_layer_xpia_barrier`. | **0** |
| `platform/org` (`erp-sdk-org`) | Universal `pii_vault` (`blind_index`, `domain_crypto`, `envelope_crypto`, `ledger_sanitizer`, `profile`, `records`, `replay_and_bundle`, `retention`, `sensitive_value`, `store_port`, `subject_payload`, `types`, `vault_orchestrator`, `vault_service`) + `adapters::evidence_files`. | **0** (not yet imported by `airesto`) |
| `platform/render` (`erp-sdk-render`) | `pivot_export`, `scan_normalizer`, extended `pdfa_compiler`, `port_adapter`, `signature_guard`. | **0** (not yet imported by `airesto`) |
| `kernel/schema-gen` (`erp-sdk-schema-gen`) | `entity_envelope` (`AxiomaEntityEnvelope`), `sync_registry`, `schemas::core::*` (`agent_tables`, `ai_chat_tables`, `assistant_metering_tables`, `metadata_tables`, `reghub_tables`, `scenario_tables`, `seat_lease_tables`, `sibling_basis`). PG19/SQLite hooks fire only on tables passing `AxiomaEntityEnvelope::validate_table`. | **0** |
| `platform/studio` (`erp-sdk-studio`) | `compat_catalog`, `ui_plugin_l1` (`ContributionRegistry::register_with_slots`), `adapters::ordered_edit` (+ generic studio adapters). | **0** |

### Earlier Layer 1 Foundations Retained
- `erp-sdk-core`: checked money arithmetic (`checked_neg`, `checked_mul_i64`, `abs_checked`, `checked_sum`, `is_zero`/`is_positive`/`is_negative`), `EventId`, `LeaseId`, `pagination`, `fencing`, `event`, `module`, `ui_ext`.
- `erp-sdk-ports`: `cqrs_typed`, `events`, `fencing`, `seat_lease`, `sql_batch`, `integrations`, `module` (still 0 runtime/DB/HTTP deps).
- `erp-sdk-authz`: `capability`, `scope_guard`, `snapshot_cache`.
- `erp-sdk-workflow`: `VersionedRecord`, acyclic `ApprovalGraph`, `PostingCommitPlan`, `DocumentPostingHook`, `ScheduledJobHandler`, `PeriodCloseHook`.
- `erp-sdk-studio`: `AxiomaIrBundle::parse_with_allowed_worlds`.

---

## 2. Read-Only Compatibility & Breaking-Changes Audit

Audited imports across `airesto` (`crates/`, `packs/`) and `airesto-sdk` (`crates/`):
- **`airesto-sdk` imports:** `erp_sdk_core` only (`scan_json_strict`, `QtyMicro`, `TenantId`, `OrgId`, `ActorId`, `UlidError`, `define_typed_id`).
- **`airesto` imports:** `erp_sdk_authz`, `erp_sdk_banking`, `erp_sdk_core`, `erp_sdk_ctx`, `erp_sdk_licensing`, `erp_sdk_marketplace`, `erp_sdk_olap`, `erp_sdk_ports`, `erp_sdk_release_gate`, `erp_sdk_schema_gen`, `erp_sdk_store_pg`, `erp_sdk_store_sqlite`, `erp_sdk_studio`, `erp_sdk_vopr`, `erp_sdk_wasm_host` (plus `[patch.crates-io] libsqlite3-sys`).

| Audited Surface | Status in `71194c2c` | Breaking Changes |
| --- | --- | --- |
| `erp-sdk-core` | Untouched | **0** |
| `erp-sdk-ports` | Untouched | **0** |
| `erp-sdk-authz` | Untouched | **0** |
| `erp-sdk-banking`, `ctx`, `licensing`, `marketplace`, `olap`, `release-gate`, `store-pg`, `store-sqlite`, `vopr` | Untouched | **0** |
| `erp-sdk-schema-gen` | Additive (`metadata_compiler.rs`) | **0** |
| `erp-sdk-studio` | Additive (`application/metadata_ui_compiler.rs`) | **0** |
| `erp-sdk-wasm-host` | Additive (`plugin_world.rs`, `wit/erp-sdk-plugin-1.0.wit`) | **0** |
| `erp-sdk-runtime` | Additive (`override_chain`, `outbox_relay`, `scheduler_runtime`) | **0** (not yet imported by `airesto`) |
| `erp-sdk-metadata` | Extended (`schema.rs`, `forms.rs`, new modules) | **0** (not yet imported by `airesto`) |

**Total breaking changes for `airesto` and `airesto-sdk`: `0`.**

---

## 3. Lockstep `erp-sdk` Rev Bump Checklist for `airesto`

When bumping `airesto` / `airesto-sdk` from `e7e286a0fe008f6efff1d883f8ea376602101de9` to `71194c2cf7d69b6c20eb7b4ebb050790a3e800d5` (or the PR merge SHA on `main`), update in **lockstep**:
1. `airesto/Cargo.toml` — all `[workspace.dependencies]` `erp-sdk-*` entries.
2. `airesto/Cargo.toml` — `[patch.crates-io] libsqlite3-sys`.
3. `airesto/crates/analytics/Cargo.toml` — inline `erp-sdk-olap` dependency.
4. `packages/airesto-sdk/Cargo.toml` — `erp-sdk-core` (and add `erp-sdk-{ports,authz,runtime,metadata,workflow}` as the SDK expands).
5. If `aifina-test-host` is enabled in `airesto`, align its `aifina` and `aifina-sdk-contracts` pins to the same `erp-sdk` SHA.

---

## 4. Symmetric HoReCa Blueprint for `airesto-sdk` (Mirroring `aifina-sdk`)

Mirror the proven 3-layer pattern now complete in `aifina-sdk`:

| Proposed `airesto-sdk` Crate | Mirrors in `aifina-sdk` | HoReCa Domain Scope |
| --- | --- | --- |
| `crates/contracts` (`airesto-sdk-contracts`) | `crates/contracts` | `RestaurantScope` v1, menu/order/visit/shift/delivery/loyalty DTOs backed by `erp-sdk-core` |
| `crates/metadata` (`airesto-sdk-metadata`) | `crates/metadata` | Fluent builders for venues, halls/tables, menus, modifiers, stop-lists, `MetadataExtensionPatch` |
| `crates/domain` (`airesto-sdk-domain`) | `crates/domain` | Typed tenant-scoped ports + atomic `DomainTx` (`MenuCatalogPort`, `OrderStorePort`, `KitchenQueuePort`, `ShiftStorePort`, `DeliveryPort`, `LoyaltyPort`, `ReceiptPrintPort`, `OutboxPublisherPort`) |
| `crates/recipes` (`airesto-sdk-recipes`) | `crates/inventory` | Tech-cards, ingredient BOM explosion, yield/waste math (`QtyMicro`, checked money), DI costing strategy |
| `crates/kitchen` (`airesto-sdk-kitchen`) | `crates/workflow` | KDS routing state machine, station load balancing, SLA timers, expediter handoff hooks |
| `crates/delivery` (`airesto-sdk-delivery`) | `crates/documents` | Delivery order lifecycle, courier assignment, zone ETA contracts, webhook inbox dedup |
| `crates/shifts` (`airesto-sdk-shifts`) | `crates/accounting` | POS cash shifts, X/Z-report balance checks, fiscalization hooks, tip/split accounting |
| `crates/forms` (`airesto-sdk-forms`) | `crates/forms` | Declarative UI schemas for POS, KDS, Waiter, and Back-Office compiled via `erp-sdk-studio` |
| `crates/sdk` (`airesto-sdk`) | `crates/sdk` | `AirestoModuleBuilder`, `AirestoHost`, `prelude`, canonical UI slots, DI overrides, `McpToolSpec` |
| `crates/testing` (`airesto-sdk-testing`) | `crates/testing` | In-memory HoReCa sandbox + backend-agnostic **`run_domain_ports_compliance_suite`** executed identically on sandbox, encrypted SQLite 3.54 `STRICT` (cold restart), and PG19 (`FORCE RLS`) |
| `crates/wasm-guest` (`airesto-sdk-wasm-guest`) | `crates/wasm-guest` | `#![no_std]` zero-float plugin SDK over `erp-sdk:plugin@1.0.0` (e.g., `pickup_counter` / promo / loyalty hooks) |
| `crates/kit` (`airesto-sdk-kit`) | `crates/kit` | Reproducible kit packager, staged installer & rollback CLI |
| `clients/airesto-sdk-client` | `clients/aifina-sdk-client` | Contract-matched HTTP client alongside `clients/airesto-sdk-dart` |

### Additional Cleanup Recommended for `airesto-sdk`
- Align `clients/airesto-sdk-dart` `RestaurantScope` prefixes (`tnt_`/`sel_`) with Rust `airesto-sdk-types` (`ten_`/`slr_`) and `contracts/restaurant-scope-v1.schema.json`.
- Replace stale `axioma-core` / `4f8a044` references in `airesto-sdk/versions.toml`, `README.md`, and `pickup-counter-kit-r5.json`.
- Adopt the exact `aifina` host composition pattern (`CompositionConfig` with `disabled_base_modules`, `service_overrides`, `module_priority`) so venues can replace pricing, delivery, or loyalty strategies without forking core.
