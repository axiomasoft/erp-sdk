//! Pure Layer 0/1 modular host runtime engine (`#![forbid(unsafe_code)]`, zero DB/HTTP/Tokio).
//!
//! Provides:
//! - [`ModuleHost`] lifecycle manager (SemVer deps, Kahn toposort, `register -> boot -> ready -> shutdown -> uninstall`)
//! - [`ServiceContainer`] dependency-injection container (`Config > Module > Default` precedence)
//! - [`ModularCommandBus`] & [`ModularQueryBus`] with composable middlewares (`BoundaryValidationMiddleware`,
//!   `AuthzScopeMiddleware`, `IdempotencyMiddleware`, `TracingCommandMiddleware`, `QueryAuthzMiddleware`,
//!   `QueryLimitGuardMiddleware`)
//! - [`ModularEventBus`] with wildcard topic routing, middlewares, outbox mirroring, and inbox dedup
//! - [`UiExtensionRegistry`] with fail-closed scope projection, third-party slot bans, fallback slots,
//!   search aggregation, and synchronous `ModuleEpochRecord` kill-switch
//! - Full suite of thread-safe in-memory adapters for tests, examples, and local dev harnesses.

#![forbid(unsafe_code)]

pub mod block_on;
pub mod command_bus;
pub mod di;
pub mod event_bus;
pub mod host;
pub mod in_memory;
pub mod outbox_relay;
pub mod override_chain;
pub mod query_bus;
pub mod scheduler_runtime;
pub mod ui_registry;

pub use block_on::block_on_sync;
pub use command_bus::{
    AuthzScopeMiddleware, BoundaryValidationMiddleware, IdempotencyMiddleware, ModularCommandBus,
    TracingCommandMiddleware,
};
pub use di::{OverrideSource, ServiceBindingInfo, ServiceContainer};
pub use event_bus::{DeliveryMode, ModularEventBus};
pub use host::{ModuleHealthEntry, ModuleHost, ModuleHostBuilder, RuntimeConfig};
pub use in_memory::{
    InMemoryBillingPort, InMemoryEpochGuard, InMemoryFederationBridgePort, InMemoryFileCustodyPort,
    InMemoryIdempotencyStore, InMemoryInboxPort, InMemoryLeasePort, InMemoryNotificationPort,
    InMemoryOutboxPort, InMemoryQuotaMeteringPort, InMemoryWebhookIngressPort,
};
pub use outbox_relay::{
    DurableOutboxPort, EventRelayEngine, InboxDeduplicationPort, OutboxRecord, RelayConfig,
    RelayDispatcher, RelayTickReport,
};
pub use override_chain::{
    ChainHandler, HookPhase, InterceptorEntry, InterceptorPipeline, OverrideChain, PipelineHook,
};
pub use query_bus::{ModularQueryBus, QueryAuthzMiddleware, QueryLimitGuardMiddleware};
pub use scheduler_runtime::{
    JobCallback, JobLease, JobRunRecord, JobRunStatus, MisfirePolicy, ScheduledJobSpec,
    SchedulerPort, SchedulerRuntime,
};
pub use ui_registry::{ResolvedNavigation, UiExtensionRegistry};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-runtime";

/// Runtime version used for module compatibility (independent of kit labels).
pub const SDK_VERSION: &str = env!("CARGO_PKG_VERSION");

/// New modules support this runtime and compatible patches on the same minor.
pub const DEFAULT_SDK_REQUIREMENT: &str = concat!("~", env!("CARGO_PKG_VERSION"));

/// Runtime version validated by Cargo when parsing the package manifest.
#[must_use]
#[expect(
    clippy::expect_used,
    reason = "Cargo enforces SemVer for CARGO_PKG_VERSION"
)]
pub fn sdk_version() -> semver::Version {
    semver::Version::parse(SDK_VERSION).expect("Cargo package version is valid SemVer")
}
