//! Modular host runtime managing SemVer dependencies, Kahn topological boot ordering,
//! lifecycle transitions, DI overrides, and unified extension registries.

use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::sync::{Arc, RwLock};

use erp_sdk_authz::ModularAbilityRegistry;
use erp_sdk_core::{
    MenuGroupDescriptor, ModuleId, ModuleLifecycleState, ModuleManifest, NavigationItemDescriptor,
    NotificationTemplateDescriptor, ProblemDetails, RouteDescriptor, SearchSourceDescriptor,
    UiSlotContribution, UiSlotDeclaration,
};
use erp_sdk_ports::{
    AbilityDeclaration, CommandMiddleware, ErasedCommandHandler, ErasedQueryHandler, ErpModule,
    EventMiddleware, EventSubscriber, ModuleLifecycleCtx, ModuleRegistrar, QueryMiddleware,
    SearchSourcePort,
};
use semver::{Version, VersionReq};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::command_bus::ModularCommandBus;
use crate::di::ServiceContainer;
use crate::event_bus::{DeliveryMode, ModularEventBus};
use crate::query_bus::ModularQueryBus;
use crate::ui_registry::UiExtensionRegistry;

/// Deployment/host configuration controlling feature flags, module settings, and DI overrides.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RuntimeConfig {
    /// Global feature flag overrides (`key -> enabled`).
    #[serde(default)]
    pub feature_flags: BTreeMap<String, bool>,
    /// Per-module settings (`module_id -> { key -> value }`).
    #[serde(default)]
    pub module_settings: BTreeMap<String, BTreeMap<String, Value>>,
    /// Explicit service implementation overrides (`service_key -> impl_name`).
    #[serde(default)]
    pub service_overrides: BTreeMap<String, String>,
}

/// Health and lifecycle status snapshot for one managed module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleHealthEntry {
    /// Module identifier.
    pub id: ModuleId,
    /// SemVer module version.
    pub version: String,
    /// Current lifecycle state.
    pub state: ModuleLifecycleState,
    /// Declared capability keys.
    pub capabilities: BTreeSet<String>,
}

struct ManagedModule {
    module: Arc<dyn ErpModule>,
    state: ModuleLifecycleState,
}

struct HostRegistrar<'a> {
    module_id: ModuleId,
    abilities: &'a RwLock<ModularAbilityRegistry>,
    commands: &'a ModularCommandBus,
    queries: &'a ModularQueryBus,
    events: &'a ModularEventBus,
    ui: &'a UiExtensionRegistry,
}

impl ModuleRegistrar for HostRegistrar<'_> {
    fn register_ability(&mut self, mut ability: AbilityDeclaration) -> Result<(), ProblemDetails> {
        ability.module_id = self.module_id.clone();
        self.abilities
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ability registry poisoned",
                )
                .with_status(500)
            })?
            .register_declaration(ability)
    }

    fn register_command(
        &mut self,
        handler: Arc<dyn ErasedCommandHandler>,
    ) -> Result<(), ProblemDetails> {
        self.commands
            .register_handler(Some(self.module_id.clone()), handler)
    }

    fn register_command_middleware(&mut self, middleware: Arc<dyn CommandMiddleware>) {
        self.commands.add_middleware(middleware);
    }

    fn register_query(
        &mut self,
        handler: Arc<dyn ErasedQueryHandler>,
    ) -> Result<(), ProblemDetails> {
        self.queries
            .register_handler(Some(self.module_id.clone()), handler)
    }

    fn register_query_middleware(&mut self, middleware: Arc<dyn QueryMiddleware>) {
        self.queries.add_middleware(middleware);
    }

    fn register_event_subscriber(
        &mut self,
        subscriber: Arc<dyn EventSubscriber>,
    ) -> Result<(), ProblemDetails> {
        self.events
            .register_subscriber(Some(self.module_id.clone()), subscriber)
    }

    fn register_event_middleware(&mut self, middleware: Arc<dyn EventMiddleware>) {
        self.events.add_middleware(middleware);
    }

    fn register_menu_group(&mut self, group: MenuGroupDescriptor) -> Result<(), ProblemDetails> {
        self.ui
            .register_menu_group(Some(self.module_id.clone()), group)
    }

    fn register_nav_item(
        &mut self,
        mut item: NavigationItemDescriptor,
    ) -> Result<(), ProblemDetails> {
        item.module_id = self.module_id.clone();
        self.ui.register_nav_item(item)
    }

    fn register_route(&mut self, mut route: RouteDescriptor) -> Result<(), ProblemDetails> {
        route.module_id = self.module_id.clone();
        self.ui.register_route(route)
    }

    fn register_search_source(
        &mut self,
        mut descriptor: SearchSourceDescriptor,
        source: Arc<dyn SearchSourcePort>,
    ) -> Result<(), ProblemDetails> {
        descriptor.module_id = self.module_id.clone();
        self.ui.register_search_source(descriptor, source)
    }

    fn register_notification_template(
        &mut self,
        mut template: NotificationTemplateDescriptor,
    ) -> Result<(), ProblemDetails> {
        template.module_id = self.module_id.clone();
        self.ui.register_notification_template(template)
    }

    fn register_ui_slot_declaration(
        &mut self,
        declaration: UiSlotDeclaration,
    ) -> Result<(), ProblemDetails> {
        self.ui.register_slot_declaration(declaration)
    }

    fn register_ui_slot_contribution(
        &mut self,
        mut contribution: UiSlotContribution,
    ) -> Result<(), ProblemDetails> {
        contribution.module_id = self.module_id.clone();
        let _ = self.ui.register_slot_contribution(contribution)?;
        Ok(())
    }
}

/// Unified modular host owning registries, buses, DI container, and lifecycle state.
pub struct ModuleHost {
    host_sdk_version: Version,
    config: RuntimeConfig,
    modules: RwLock<BTreeMap<ModuleId, ManagedModule>>,
    boot_order: RwLock<Vec<ModuleId>>,
    abilities: Arc<RwLock<ModularAbilityRegistry>>,
    commands: Arc<ModularCommandBus>,
    queries: Arc<ModularQueryBus>,
    events: Arc<ModularEventBus>,
    ui: Arc<UiExtensionRegistry>,
    services: Arc<ServiceContainer>,
}

/// Builder configuring a [`ModuleHost`] before registration and boot.
pub struct ModuleHostBuilder {
    host_sdk_version: Version,
    config: RuntimeConfig,
    delivery_mode: DeliveryMode,
    pending_modules: Vec<Arc<dyn ErpModule>>,
    builtin_slots: Vec<UiSlotDeclaration>,
}

impl Default for ModuleHostBuilder {
    fn default() -> Self {
        Self::new(crate::sdk_version())
    }
}

impl ModuleHostBuilder {
    /// Creates a builder targeting `host_sdk_version`.
    #[must_use]
    pub fn new(host_sdk_version: Version) -> Self {
        Self {
            host_sdk_version,
            config: RuntimeConfig::default(),
            delivery_mode: DeliveryMode::StrictFailClosed,
            pending_modules: Vec::new(),
            builtin_slots: Vec::new(),
        }
    }

    /// Supplies deployment/host [`RuntimeConfig`].
    #[must_use]
    pub fn with_config(mut self, config: RuntimeConfig) -> Self {
        self.config = config;
        self
    }

    /// Configures event bus [`DeliveryMode`].
    #[must_use]
    pub const fn with_event_delivery_mode(mut self, mode: DeliveryMode) -> Self {
        self.delivery_mode = mode;
        self
    }

    /// Pre-registers a host-owned UI extension slot declaration.
    #[must_use]
    pub fn with_slot_declaration(mut self, slot: UiSlotDeclaration) -> Self {
        self.builtin_slots.push(slot);
        self
    }

    /// Adds a module to be validated, topologically sorted, and registered on [`Self::build`].
    #[must_use]
    pub fn with_module(mut self, module: Arc<dyn ErpModule>) -> Self {
        self.pending_modules.push(module);
        self
    }

    /// Builds the host, validates manifests/deps/cycles, and registers all modules in topo order.
    pub fn build(self) -> Result<ModuleHost, ProblemDetails> {
        let services = Arc::new(ServiceContainer::new());
        for (key, impl_name) in &self.config.service_overrides {
            services.select_override(key.clone(), impl_name.clone())?;
        }
        let ui = Arc::new(UiExtensionRegistry::new());
        for slot in self.builtin_slots {
            ui.register_slot_declaration(slot)?;
        }
        let host = ModuleHost {
            host_sdk_version: self.host_sdk_version,
            config: self.config,
            modules: RwLock::new(BTreeMap::new()),
            boot_order: RwLock::new(Vec::new()),
            abilities: Arc::new(RwLock::new(ModularAbilityRegistry::new())),
            commands: Arc::new(ModularCommandBus::new()),
            queries: Arc::new(ModularQueryBus::new()),
            events: Arc::new(ModularEventBus::new(self.delivery_mode)),
            ui,
            services,
        };
        if !self.pending_modules.is_empty() {
            host.register_batch(self.pending_modules)?;
        }
        Ok(host)
    }
}

impl ModuleHost {
    /// Creates a new [`ModuleHostBuilder`] for `host_sdk_version`.
    #[must_use]
    pub fn builder(host_sdk_version: Version) -> ModuleHostBuilder {
        ModuleHostBuilder::new(host_sdk_version)
    }

    /// Effective compatibility target, including an explicit host override.
    #[must_use]
    pub fn sdk_version(&self) -> &Version {
        &self.host_sdk_version
    }

    /// Returns the shared modular command bus.
    #[must_use]
    pub fn command_bus(&self) -> Arc<ModularCommandBus> {
        Arc::clone(&self.commands)
    }

    /// Returns the shared modular query bus.
    #[must_use]
    pub fn query_bus(&self) -> Arc<ModularQueryBus> {
        Arc::clone(&self.queries)
    }

    /// Returns the shared modular event bus.
    #[must_use]
    pub fn event_bus(&self) -> Arc<ModularEventBus> {
        Arc::clone(&self.events)
    }

    /// Returns the shared UI extension registry.
    #[must_use]
    pub fn ui_registry(&self) -> Arc<UiExtensionRegistry> {
        Arc::clone(&self.ui)
    }

    /// Returns the shared modular ability registry.
    #[must_use]
    pub fn ability_registry(&self) -> Arc<RwLock<ModularAbilityRegistry>> {
        Arc::clone(&self.abilities)
    }

    /// Returns the shared DI service container.
    #[must_use]
    pub fn services(&self) -> Arc<ServiceContainer> {
        Arc::clone(&self.services)
    }

    /// Returns the resolved [`ModuleLifecycleCtx`] for `module_id`.
    #[must_use]
    pub fn lifecycle_ctx(&self, module_id: &ModuleId) -> ModuleLifecycleCtx {
        let mut flags = BTreeMap::new();
        if let Ok(mods) = self.modules.read()
            && let Some(m) = mods.get(module_id)
        {
            for spec in &m.module.manifest().feature_flags {
                flags.insert(spec.key.clone(), spec.default_enabled);
            }
        }
        for (k, v) in &self.config.feature_flags {
            flags.insert(k.clone(), *v);
        }
        let settings = self
            .config
            .module_settings
            .get(module_id.as_str())
            .cloned()
            .unwrap_or_default();
        ModuleLifecycleCtx {
            feature_flags: flags,
            settings,
            service_overrides: self.config.service_overrides.clone(),
        }
    }

    /// Validates, topologically sorts, and registers a batch of modules atomically.
    pub fn register_batch(
        &self,
        batch: Vec<Arc<dyn ErpModule>>,
    ) -> Result<Vec<ModuleId>, ProblemDetails> {
        let mut all_manifests: BTreeMap<ModuleId, ModuleManifest> = self
            .modules
            .read()
            .map_err(|_| lock_err())?
            .iter()
            .map(|(id, m)| (id.clone(), m.module.manifest().clone()))
            .collect();
        let mut new_by_id: BTreeMap<ModuleId, Arc<dyn ErpModule>> = BTreeMap::new();

        for module in batch {
            let manifest = module.manifest().clone();
            manifest.validate()?;
            if !manifest.is_compatible_with_sdk(&self.host_sdk_version)? {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!(
                        "module `{}` requires SDK `{}`, host is `{}`",
                        manifest.id, manifest.sdk_version_req, self.host_sdk_version
                    ),
                )
                .with_status(422));
            }
            // Transitional diagnostics for manifests that also accept the next minor.
            let current = self.sdk_version();
            if let Some(minor) = current.minor.checked_add(1)
                && manifest.is_compatible_with_sdk(&Version::new(current.major, minor, 0))?
            {
                tracing::warn!(module = %manifest.id, requirement = %manifest.sdk_version_req,
                    host = %current, "module accepts a future SDK minor, narrow its SDK requirement");
            }
            if all_manifests.contains_key(&manifest.id) || new_by_id.contains_key(&manifest.id) {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    format!("duplicate module id `{}`", manifest.id),
                )
                .with_status(409));
            }
            all_manifests.insert(manifest.id.clone(), manifest.clone());
            new_by_id.insert(manifest.id, module);
        }

        let order = topo_sort_modules(&all_manifests)?;
        let mut newly_registered = Vec::new();
        for id in &order {
            if let Some(module) = new_by_id.remove(id) {
                let mut registrar = HostRegistrar {
                    module_id: id.clone(),
                    abilities: &self.abilities,
                    commands: &self.commands,
                    queries: &self.queries,
                    events: &self.events,
                    ui: &self.ui,
                };
                module.register(&mut registrar)?;
                self.modules.write().map_err(|_| lock_err())?.insert(
                    id.clone(),
                    ManagedModule {
                        module,
                        state: ModuleLifecycleState::Registered,
                    },
                );
                newly_registered.push(id.clone());
            }
        }
        *self.boot_order.write().map_err(|_| lock_err())? = order;
        Ok(newly_registered)
    }

    /// Boots all `Registered` / `Stopped` modules in topological dependency order.
    pub async fn boot_all(&self) -> Result<(), ProblemDetails> {
        let order = self.boot_order.read().map_err(|_| lock_err())?.clone();
        for id in order {
            let (module, should_boot) = {
                let mut mods = self.modules.write().map_err(|_| lock_err())?;
                let Some(entry) = mods.get_mut(&id) else {
                    continue;
                };
                if !matches!(
                    entry.state,
                    ModuleLifecycleState::Registered | ModuleLifecycleState::Stopped
                ) {
                    (Arc::clone(&entry.module), false)
                } else {
                    entry.state = entry.state.transition_to(ModuleLifecycleState::Booting)?;
                    (Arc::clone(&entry.module), true)
                }
            };
            if !should_boot {
                continue;
            }
            let ctx = self.lifecycle_ctx(&id);
            match module.boot(&ctx).await {
                Ok(()) => {
                    if let Some(entry) = self.modules.write().map_err(|_| lock_err())?.get_mut(&id)
                    {
                        entry.state = entry.state.transition_to(ModuleLifecycleState::Booted)?;
                    }
                }
                Err(err) => {
                    if let Some(entry) = self.modules.write().map_err(|_| lock_err())?.get_mut(&id)
                    {
                        entry.state = ModuleLifecycleState::Failed;
                    }
                    return Err(err);
                }
            }
        }
        Ok(())
    }

    /// Marks all `Booted` modules `Ready` in topological order.
    pub async fn ready_all(&self) -> Result<(), ProblemDetails> {
        let order = self.boot_order.read().map_err(|_| lock_err())?.clone();
        for id in order {
            let module = {
                let mods = self.modules.read().map_err(|_| lock_err())?;
                match mods.get(&id) {
                    Some(entry) if entry.state == ModuleLifecycleState::Booted => {
                        Arc::clone(&entry.module)
                    }
                    _ => continue,
                }
            };
            let ctx = self.lifecycle_ctx(&id);
            match module.ready(&ctx).await {
                Ok(()) => {
                    if let Some(entry) = self.modules.write().map_err(|_| lock_err())?.get_mut(&id)
                    {
                        entry.state = entry.state.transition_to(ModuleLifecycleState::Ready)?;
                    }
                }
                Err(err) => {
                    if let Some(entry) = self.modules.write().map_err(|_| lock_err())?.get_mut(&id)
                    {
                        entry.state = ModuleLifecycleState::Failed;
                    }
                    return Err(err);
                }
            }
        }
        Ok(())
    }

    /// Gracefully shuts down all running modules in reverse dependency order.
    pub async fn shutdown_all(&self) -> Result<(), ProblemDetails> {
        let mut order = self.boot_order.read().map_err(|_| lock_err())?.clone();
        order.reverse();
        for id in order {
            let module = {
                let mut mods = self.modules.write().map_err(|_| lock_err())?;
                let Some(entry) = mods.get_mut(&id) else {
                    continue;
                };
                if !matches!(
                    entry.state,
                    ModuleLifecycleState::Ready
                        | ModuleLifecycleState::Booted
                        | ModuleLifecycleState::Failed
                ) {
                    continue;
                }
                entry.state = entry
                    .state
                    .transition_to(ModuleLifecycleState::ShuttingDown)?;
                Arc::clone(&entry.module)
            };
            let ctx = self.lifecycle_ctx(&id);
            module.shutdown(&ctx).await?;
            if let Some(entry) = self.modules.write().map_err(|_| lock_err())?.get_mut(&id) {
                entry.state = entry.state.transition_to(ModuleLifecycleState::Stopped)?;
            }
        }
        Ok(())
    }

    /// Uninstalls a `Stopped`/`Registered`/`Failed` module if no other module depends on it.
    pub async fn uninstall(&self, module_id: &ModuleId) -> Result<(), ProblemDetails> {
        let module = {
            let mods = self.modules.read().map_err(|_| lock_err())?;
            let entry = mods.get(module_id).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.resource.not_found",
                    format!("module `{module_id}` not found"),
                )
                .with_status(404)
            })?;
            if !entry
                .state
                .can_transition_to(ModuleLifecycleState::Uninstalled)
            {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    format!("module `{module_id}` must be stopped before uninstall"),
                )
                .with_status(409));
            }
            for (other_id, other) in mods.iter() {
                if other_id != module_id
                    && other
                        .module
                        .manifest()
                        .dependencies
                        .iter()
                        .any(|d| !d.optional && &d.module_id == module_id)
                {
                    return Err(ProblemDetails::from_code(
                        "axioma.conflict.revision_mismatch",
                        format!("cannot uninstall `{module_id}`: required by `{other_id}`"),
                    )
                    .with_status(409));
                }
            }
            Arc::clone(&entry.module)
        };
        let ctx = self.lifecycle_ctx(module_id);
        module.uninstall(&ctx).await?;
        self.commands.unregister_module(module_id);
        self.queries.unregister_module(module_id);
        self.events.unregister_module(module_id);
        self.ui.unregister_module(module_id);
        if let Ok(mut abilities) = self.abilities.write() {
            abilities.unregister_module(module_id);
        }
        self.modules
            .write()
            .map_err(|_| lock_err())?
            .remove(module_id);
        self.boot_order
            .write()
            .map_err(|_| lock_err())?
            .retain(|id| id != module_id);
        Ok(())
    }

    /// Returns the lifecycle state of `module_id`.
    #[must_use]
    pub fn module_state(&self, module_id: &ModuleId) -> Option<ModuleLifecycleState> {
        self.modules
            .read()
            .ok()?
            .get(module_id)
            .map(|entry| entry.state)
    }

    /// Synchronously applies a [`ModuleEpochRecord`] across UI registry, command bus,
    /// query bus, and event bus so a revoked module is fenced everywhere immediately.
    pub fn apply_module_epoch(
        &self,
        record: erp_sdk_core::ModuleEpochRecord,
    ) -> Result<(), ProblemDetails> {
        self.ui_registry().apply_module_epoch(record.clone())?;
        self.command_bus().apply_module_epoch(record.clone())?;
        self.query_bus().apply_module_epoch(record.clone())?;
        self.event_bus().apply_module_epoch(record)?;
        Ok(())
    }

    /// Returns health/lifecycle report entries for all managed modules in boot order.
    #[must_use]
    pub fn health_report(&self) -> Vec<ModuleHealthEntry> {
        let Ok(mods) = self.modules.read() else {
            return Vec::new();
        };
        let Ok(order) = self.boot_order.read() else {
            return Vec::new();
        };
        order
            .iter()
            .filter_map(|id| {
                let entry = mods.get(id)?;
                let m = entry.module.manifest();
                Some(ModuleHealthEntry {
                    id: m.id.clone(),
                    version: m.version.clone(),
                    state: entry.state,
                    capabilities: m.capabilities.clone(),
                })
            })
            .collect()
    }
}

fn lock_err() -> ProblemDetails {
    ProblemDetails::from_code("axioma.infra.upstream_unavailable", "module host poisoned")
        .with_status(500)
}

fn topo_sort_modules(
    manifests: &BTreeMap<ModuleId, ModuleManifest>,
) -> Result<Vec<ModuleId>, ProblemDetails> {
    let mut in_degree: BTreeMap<ModuleId, usize> =
        manifests.keys().map(|id| (id.clone(), 0)).collect();
    let mut dependents: BTreeMap<ModuleId, Vec<ModuleId>> = BTreeMap::new();

    for (id, manifest) in manifests {
        for dep in &manifest.dependencies {
            match manifests.get(&dep.module_id) {
                Some(target) => {
                    let target_ver = target.parsed_version()?;
                    let req = VersionReq::parse(&dep.version_req).map_err(|e| {
                        ProblemDetails::from_code(
                            "axioma.validation.invalid_payload",
                            format!("invalid dependency versionReq: {e}"),
                        )
                        .with_status(400)
                    })?;
                    if !req.matches(&target_ver) {
                        return Err(ProblemDetails::from_code(
                            "axioma.validation.invalid_payload",
                            format!(
                                "module `{id}` requires `{} {}`, found `{}`",
                                dep.module_id, dep.version_req, target_ver
                            ),
                        )
                        .with_status(422));
                    }
                    if let Some(deg) = in_degree.get_mut(id) {
                        *deg += 1;
                    }
                    dependents
                        .entry(dep.module_id.clone())
                        .or_default()
                        .push(id.clone());
                }
                None if dep.optional => {}
                None => {
                    return Err(ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        format!(
                            "module `{id}` requires missing dependency `{}`",
                            dep.module_id
                        ),
                    )
                    .with_status(422));
                }
            }
        }
    }

    let mut queue: VecDeque<ModuleId> = in_degree
        .iter()
        .filter(|(_, deg)| **deg == 0)
        .map(|(id, _)| id.clone())
        .collect();
    let mut ordered = Vec::with_capacity(manifests.len());
    while let Some(id) = queue.pop_front() {
        ordered.push(id.clone());
        if let Some(children) = dependents.get(&id) {
            for child in children {
                if let Some(deg) = in_degree.get_mut(child) {
                    *deg -= 1;
                    if *deg == 0 {
                        queue.push_back(child.clone());
                    }
                }
            }
        }
    }
    if ordered.len() != manifests.len() {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "cyclic module dependency graph rejected",
        )
        .with_status(422));
    }
    Ok(ordered)
}
