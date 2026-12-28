# Axioma ERP SDK Pyramid (`docs/sdk-pyramid.md`)

This document specifies the 3-layer industrial extension pyramid shared across Axioma ERP products.

## 1. Layer Boundaries & Strict DAG

| Layer | Repository | Allowed Dependencies | Forbidden |
|---|---|---|---|
| **Layer 1** | `axiomasoft/erp-sdk` | Pure Rust std + pinned workspace deps | Any product (`aifina`, `airesto`), billing/tariff vendor (`billium`, `tariffler`), or country pack |
| **Layer 2** | `axiomasoft/aifina-sdk` / `axiomasoft/airesto-sdk` | `erp-sdk-{core,ports,authz,runtime,metadata,workflow}` | DB drivers (`sqlx`, `rusqlite`), HTTP servers (`axum`, `tokio`), host product crates |
| **Layer 3** | `axiomasoft/aifina` / `axiomasoft/airesto` / external modules | Layer 1 + Layer 2 | Duplicating universal Layer 1 primitives locally |

## 2. Layer 1 Directory Structure & Key Crate Responsibilities

The workspace splits its 42 crates into four directories (`kernel/`, `platform/`, `integrations/`, `tooling/`) while preserving all Cargo package names (`erp-sdk-*`, `libsqlite3-sys`):

- **`kernel/` (14 crates)**: `core`, `ports`, `authz`, `runtime`, `schema-gen`, `libsqlite3-sys`, `store-pg`, `store-sqlite`, `mode-migration`, `wasm-host`, `api`, `client-bridge`, `oem-runtime`, `launcher`.
- **`platform/` (10 crates)**: `metadata`, `workflow`, `studio`, `org`, `parties`, `stock`, `analytics`, `olap`, `render`, `licensing`.
- **`integrations/` (11 crates)**: `edo`, `banking`, `integrations`, `submission`, `ocr`, `archive`, `content-watch`, `xml-xsd`, `parser-sandbox`, `partners`, `marketplace`.
- **`tooling/` (7 crates)**: `ci`, `ctx`, `cli`, `testkit`, `vopr`, `chaos`, `release-gate`.

Core & 1C-grade engine highlights:

- **`erp-sdk-core`**:
  - `money`: exact zero-float `Money` / `WireMoney` / `FxRate` / `RationalRate` / explicit `RoundingMode`, plus checked `checked_neg`, `checked_mul_i64`, `abs_checked`, `checked_sum`, `is_zero`, `is_positive`, `is_negative` (zero `saturating_add`/`saturating_sub`).
  - `ulid`: `PrefixedUlid`, `define_typed_id!`, universal IDs including `EventId` (`evt_...`) and `LeaseId` (`lse_...`).
  - `pagination`: `CursorToken` (JCS + base64url + scope-bound `encode_scoped`/`decode_scoped`), `PageRequest`, `PageInfo`, `PageResponse<T>`, `SortField`, `SortDirection`, `Envelope<T>`, `EnvelopeMeta`.
  - `fencing`: `FencingToken`, `EpochPair`, `LeaseState`, `LeaseRecord`, `OutcomeState` (with explicit `UnknownOutcome` / `Reconciling`), `RetryClass`, integer `RetryPolicy`, `IdempotencyDecision`.
  - `event`: `EventKind` (`Domain` / `Integration`), `EventMetadata` (tenant/org/actor/correlation/causation/idempotency/policy_epoch), `EventEnvelope` (canonical JCS + strict I-JSON check), `TypedEventEnvelope<T>`.
  - `module`: `ModuleId`, `TrustTier`, `ModuleLifecycleState`, `ModuleDependency`, `FeatureFlagSpec`, `ModuleSettingSpec`, `ModuleManifest`.
  - `ui_ext`: `PlacementScope`, `AccessRequirement`, `MenuGroupDescriptor`, `NavigationItemDescriptor`, `RouteDescriptor`, `SearchSourceDescriptor`, `NotificationTemplateDescriptor`, `UiSlotDeclaration`, `UiSlotContribution`, `ModuleEpochRecord`, `ModuleEpochStatus`, `validate_slot_id`, `validate_ui_contribution_schema`.
- **`erp-sdk-ports`** (zero `axum`/`sqlx`/`rusqlite`/`tokio`/`futures`/`async-trait`):
  - `cqrs_typed`: `Command`, `CommandHandler<C>`, `ErasedCommandHandler`, `TypedCommandAdapter`, `CommandMiddleware`, `Query`, `QueryHandler<Q>`, `ErasedQueryHandler`, `TypedQueryAdapter`, `QueryMiddleware`, `TypedCommandBusExt`, `TypedSemanticQueryExt`.
  - `events`: `DomainEvent`, `IntegrationEvent`, `EventPublisher`, `EventSubscriber`, `EventMiddleware`, `EventBus`, `InboxPort`, `InboxClaimVerdict`, `topic_matches`.
  - `fencing`: `LeasePort`, `EpochGuardPort`, `IdempotencyStorePort`.
  - `seat_lease`: upstreamed `SeatLeasePort`, `SeatLeaseGrant`, `AcquireSeatRequest`, `ClientKind`, `SeatSummary`, `HwProbePort`.
  - `sql_batch`: upstreamed bounded `value_batches<const N: usize>`.
  - `integrations`: product-agnostic `BillingPort`, `QuotaMeteringPort`, `NotificationPort`, `WebhookIngressPort`, `WebhookEgressPort`, `FederationBridgePort`, `SearchSourcePort`.
  - `module`: `ErpModule`, `ModuleRegistrar`, `ModuleLifecycleCtx`, `AbilityDeclaration`, `AbilityWriteTier`, `AbilitySensitivity`.
- **`erp-sdk-authz`**:
  - `capability`: unbounded `CapabilitySet`, `DynamicAbilitySpec`, `ModularAbilityRegistry` (removes the 128-bit `AbilityBitMask` ceiling for modular ecosystems).
  - `scope_guard`: `ScopePolicySnapshot`, `PolicySnapshotProvider`, fail-closed `ScopeGuard` verifying tenant/org, `policy_epoch` (409), `staff_epoch` (403), operational unit, persona, contour, feature flags, entitlements (402), AI bans (403), `HumanActorProof` (403), and capability presence (403).
  - `snapshot_cache`: upstreamed generic `ZeroTtlVersionedCache<K, T>`.
- **`erp-sdk-runtime`** (zero DB/HTTP/Tokio):
  - `ModuleHost` / `ModuleHostBuilder`: SemVer dependency & SDK compatibility checks, Kahn topological ordering (cycle rejection), deterministic lifecycle `Registered → Booting → Booted → Ready → ShuttingDown → Stopped → Uninstalled`, reverse-order shutdown, dependent-safe uninstall.
  - `ServiceContainer`: type-erased DI container with deterministic override precedence **`Config > Module > Default`**.
  - `ModularCommandBus` / `ModularQueryBus`: middleware pipelines (`BoundaryValidationMiddleware`, `AuthzScopeMiddleware`, `IdempotencyMiddleware`, `TracingCommandMiddleware`, `QueryAuthzMiddleware`, `QueryLimitGuardMiddleware`) + optional legacy fallback bus.
  - `ModularEventBus`: middlewares, wildcard routing, `OutboxPort` mirroring for `Integration` events, `InboxPort` per-consumer dedup, `DeliveryMode::StrictFailClosed | ContinueOnError`.
  - `UiExtensionRegistry`: fail-closed projection of menus, nav items, routes, search sources, and UI slots; enforces `allow_third_party == false` bans, deprecated slot fallback, and sticky `SecurityRevoked` kill-switch.
  - `in_memory`: full suite of thread-safe in-memory adapters for every Layer 1 port (including `UnknownOutcome` fault injection on `InMemoryBillingPort`).
- **`erp-sdk-metadata`** (`platform/metadata`, zero DB/HTTP/Tokio):
  - `schema`: declarative 1C metadata primitives (`CatalogSpec`, `DocumentSpec`, `AccumulationRegisterSpec`, `InfoRegisterSpec`, `CalculationRegisterSpec`, `ModuleLinkSpec`, `TabularSectionSpec`, `NumberingSeriesSpec`, `MetadataBundle::validate` with deterministic RFC 8785 JCS SHA-256 digest).
  - `forms`: typed Managed Forms 2.0 (`axioma.ui/v2`) AST (`UiFormDocument`, `UiNode`, `UiFieldKind`, `UiActionSpec`, `UiGridColumn`) emitting canonical JCS bytes.
  - `reporting`: declarative SKD-style `ReportSpec` and `PrintTemplateSpec`.
- **`erp-sdk-workflow`** (`platform/workflow`, zero DB/HTTP/Tokio):
  - `approval`: `VersionedRecord`, acyclic `ApprovalGraph` (3-color DFS + `ready_nodes`), `ApprovalInstance` with checked SLA deadline arithmetic and idempotent at-most-one escalation.
  - `capability_guard`: `OptionalCapabilityGuard` blocking new records when disabled while preserving historical reads.
  - `document_lifecycle`: `DocumentStatus` state machine, multi-leg balanced `PostingCommitPlan` / `LedgerLeg` (checked `i128` Debit==Credit per currency), `AccumulationDelta`, `InfoRegisterWrite`, `DocumentLinkWrite`, exact `to_reversal`, and `DocumentPostingHook`.
  - `scheduler`: `JobSchedule`, `ScheduledJobSpec`, `ScheduledJobHandler`, and `PeriodCloseHook`.
- **`erp-sdk-studio`** (`platform/studio`):
  - Additive `AxiomaIrBundle::parse_with_allowed_worlds` keeping original AST bytes unmodified for Ed25519 attestation checks while allowing product-specific WIT worlds.

## 3. Non-Negotiable Safety & Reliability Rules

1. **Fail-closed authorization:** unknown ability, missing scope, stale `policy_epoch` (409), stale `staff_epoch` (403), missing entitlement (402), and AI actor on `ai_forbidden` / `requires_human_proof` always deny.
2. **Strict tenant isolation:** every command, query, event, cursor (`CursorToken::encode_scoped`), and UI projection carries validated `TenantCtx` identity; untrusted payloads and UI schemas reject boundary keys (`org_id`, `tenant_id`, `actor_id`, `company_id`, `policy_epoch`, `placement_epoch`).
3. **Exact money:** integer ISO 4217 minor units (`i64`) with checked arithmetic only. Zero `f32`/`f64`, zero `saturating_add`/`saturating_sub` on money or credit balances.
4. **Idempotency & fencing:** mutating commands enforce payload-fingerprinted idempotency keys (`422` on reuse with different payload). Timeouts / ambiguous side effects enter `OutcomeState::UnknownOutcome` and require explicit receipt lookup reconciliation before any retry.
