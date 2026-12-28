//! Universal module/plugin lifecycle and registration contracts (`Layer 0`).

use std::collections::BTreeMap;
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::BoxFuture;
use crate::cqrs_typed::{
    CommandMiddleware, ErasedCommandHandler, ErasedQueryHandler, QueryMiddleware,
};
use crate::events::{EventMiddleware, EventSubscriber};
use crate::integrations::SearchSourcePort;
use erp_sdk_core::{
    MenuGroupDescriptor, ModuleId, ModuleManifest, NavigationItemDescriptor,
    NotificationTemplateDescriptor, ProblemDetails, RouteDescriptor, SearchSourceDescriptor,
    UiSlotContribution, UiSlotDeclaration,
};

/// Write-risk tier for a dynamically registered module ability.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AbilityWriteTier {
    /// Read-only operation.
    Read = 0,
    /// Reversible draft or operational write.
    DraftWrite = 1,
    /// Committed state mutation.
    CommitWrite = 2,
    /// Irreversible external/financial/security operation.
    Critical = 3,
}

/// Data sensitivity classification for a dynamically registered module ability.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AbilitySensitivity {
    /// Non-sensitive operational metadata.
    Public = 0,
    /// Internal business data.
    Internal = 1,
    /// Confidential financial or personal data.
    Confidential = 2,
    /// Highly restricted executive/payroll/key material.
    Restricted = 3,
}

/// Declarative ability metadata registered by a module without coupling `ports` to `authz`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AbilityDeclaration {
    /// Unique ability key (e.g. `"credit_limit.policy.write"`).
    pub key: String,
    /// Owning module identifier.
    pub module_id: ModuleId,
    /// Write risk tier.
    pub write_tier: AbilityWriteTier,
    /// Sensitivity classification.
    pub sensitivity: AbilitySensitivity,
    /// When `true`, `ActorKind::Ai` is strictly forbidden from invoking this ability.
    pub ai_forbidden: bool,
    /// When `true`, a verified `HumanActorProof` is required.
    pub requires_human_proof: bool,
    /// Operator-facing description.
    pub description: String,
}

/// Read-only lifecycle context provided to [`ErpModule`] hooks.
#[derive(Debug, Clone, Default)]
pub struct ModuleLifecycleCtx {
    /// Resolved feature flag values keyed by flag name.
    pub feature_flags: BTreeMap<String, bool>,
    /// Resolved settings scoped to the current module.
    pub settings: BTreeMap<String, Value>,
    /// Named service override selections configured by the host.
    pub service_overrides: BTreeMap<String, String>,
}

/// Extension registration surface passed to [`ErpModule::register`].
pub trait ModuleRegistrar {
    /// Declares a module-owned authorization ability.
    fn register_ability(&mut self, ability: AbilityDeclaration) -> Result<(), ProblemDetails>;
    /// Registers an erased/typed command handler.
    fn register_command(
        &mut self,
        handler: Arc<dyn ErasedCommandHandler>,
    ) -> Result<(), ProblemDetails>;
    /// Registers a command pipeline middleware.
    fn register_command_middleware(&mut self, middleware: Arc<dyn CommandMiddleware>);
    /// Registers an erased/typed query handler.
    fn register_query(
        &mut self,
        handler: Arc<dyn ErasedQueryHandler>,
    ) -> Result<(), ProblemDetails>;
    /// Registers a query pipeline middleware.
    fn register_query_middleware(&mut self, middleware: Arc<dyn QueryMiddleware>);
    /// Registers an event subscriber.
    fn register_event_subscriber(
        &mut self,
        subscriber: Arc<dyn EventSubscriber>,
    ) -> Result<(), ProblemDetails>;
    /// Registers an event bus middleware.
    fn register_event_middleware(&mut self, middleware: Arc<dyn EventMiddleware>);
    /// Registers a top-level navigation menu group.
    fn register_menu_group(&mut self, group: MenuGroupDescriptor) -> Result<(), ProblemDetails>;
    /// Registers a navigation menu item.
    fn register_nav_item(&mut self, item: NavigationItemDescriptor) -> Result<(), ProblemDetails>;
    /// Registers a client/UI route binding.
    fn register_route(&mut self, route: RouteDescriptor) -> Result<(), ProblemDetails>;
    /// Registers a global search source descriptor and runtime provider.
    fn register_search_source(
        &mut self,
        descriptor: SearchSourceDescriptor,
        source: Arc<dyn SearchSourcePort>,
    ) -> Result<(), ProblemDetails>;
    /// Registers a notification template descriptor.
    fn register_notification_template(
        &mut self,
        template: NotificationTemplateDescriptor,
    ) -> Result<(), ProblemDetails>;
    /// Declares a new UI extension slot owned by the host or module.
    fn register_ui_slot_declaration(
        &mut self,
        declaration: UiSlotDeclaration,
    ) -> Result<(), ProblemDetails>;
    /// Mounts a declarative UI contribution into a declared slot.
    fn register_ui_slot_contribution(
        &mut self,
        contribution: UiSlotContribution,
    ) -> Result<(), ProblemDetails>;
}

/// Universal ERP module / plugin trait managed by the host lifecycle engine.
///
/// Lifecycle sequence: `register` -> `boot` -> `ready` -> `shutdown` -> `uninstall`.
pub trait ErpModule: Send + Sync {
    /// Returns the immutable declarative manifest for this module.
    fn manifest(&self) -> &ModuleManifest;

    /// Declares abilities, commands, queries, events, navigation, routes, and UI slots.
    fn register(&self, registrar: &mut dyn ModuleRegistrar) -> Result<(), ProblemDetails>;

    /// Initializes internal module state after all dependencies have registered.
    fn boot<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }

    /// Signals readiness after all dependencies have booted.
    fn ready<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }

    /// Gracefully stops background work (called in reverse dependency order).
    fn shutdown<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }

    /// Cleans up module metadata upon explicit uninstall (after shutdown).
    fn uninstall<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }
}
