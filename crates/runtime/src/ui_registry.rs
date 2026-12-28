//! Fail-closed UI extension registry for menus, nav items, routes, search, notifications, and slots.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_authz::{ScopeGuard, ScopePolicySnapshot};
use erp_sdk_core::{
    MenuGroupDescriptor, ModuleEpochRecord, ModuleEpochStatus, ModuleId, NavigationItemDescriptor,
    NotificationTemplateDescriptor, ProblemDetails, RouteDescriptor, SearchSourceDescriptor,
    TenantCtx, TrustTier, UiSlotContribution, UiSlotDeclaration, validate_slot_id,
    validate_ui_contribution_schema,
};
use erp_sdk_ports::{SearchHit, SearchQuery, SearchSourcePort};
use serde::{Deserialize, Serialize};

/// Authorized navigation tree projected for a specific actor/session.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResolvedNavigation {
    /// Visible menu groups ordered by `(order, id)`.
    pub groups: Vec<MenuGroupDescriptor>,
    /// Visible navigation items ordered by `(group_id, order, id)`.
    pub items: Vec<NavigationItemDescriptor>,
}

struct RegisteredSearchSource {
    descriptor: SearchSourceDescriptor,
    source: Arc<dyn SearchSourcePort>,
}

/// Central registry for declarative UI extensions protected by `ModuleEpochRecord` kill-switches.
#[derive(Default)]
pub struct UiExtensionRegistry {
    groups: RwLock<BTreeMap<String, (Option<ModuleId>, MenuGroupDescriptor)>>,
    nav_items: RwLock<Vec<NavigationItemDescriptor>>,
    routes: RwLock<Vec<RouteDescriptor>>,
    search_sources: RwLock<Vec<RegisteredSearchSource>>,
    notification_templates: RwLock<BTreeMap<String, NotificationTemplateDescriptor>>,
    slot_declarations: RwLock<BTreeMap<String, UiSlotDeclaration>>,
    slot_contributions: RwLock<Vec<UiSlotContribution>>,
    module_epochs: RwLock<BTreeMap<ModuleId, ModuleEpochRecord>>,
}

impl UiExtensionRegistry {
    /// Creates an empty registry.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    fn is_module_active(&self, module_id: &ModuleId) -> bool {
        let Ok(epochs) = self.module_epochs.read() else {
            return false;
        };
        epochs
            .get(module_id)
            .is_none_or(|e| e.status == ModuleEpochStatus::Active)
    }

    /// Applies a monotonic module epoch update; `SecurityRevoked` is permanently sticky.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.module_epochs.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "ui registry poisoned")
                .with_status(500)
        })?;
        let next_gen = record.generation.max(1);
        let merged = match epochs.get(&record.module_id) {
            Some(prev)
                if prev.status == ModuleEpochStatus::SecurityRevoked
                    || record.status == ModuleEpochStatus::SecurityRevoked =>
            {
                ModuleEpochRecord {
                    module_id: record.module_id.clone(),
                    generation: prev.generation.max(next_gen),
                    status: ModuleEpochStatus::SecurityRevoked,
                }
            }
            Some(prev) if next_gen < prev.generation => prev.clone(),
            Some(prev) => ModuleEpochRecord {
                module_id: record.module_id.clone(),
                generation: prev.generation.max(next_gen),
                status: record.status,
            },
            None => ModuleEpochRecord {
                module_id: record.module_id.clone(),
                generation: next_gen,
                status: record.status,
            },
        };
        epochs.insert(record.module_id, merged);
        Ok(())
    }

    /// Registers a top-level menu group.
    pub fn register_menu_group(
        &self,
        module_id: Option<ModuleId>,
        group: MenuGroupDescriptor,
    ) -> Result<(), ProblemDetails> {
        if group.id.trim().is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "menu group id must not be empty",
            )
            .with_status(400));
        }
        self.groups
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .insert(group.id.clone(), (module_id, group));
        Ok(())
    }

    /// Registers a navigation item.
    pub fn register_nav_item(&self, item: NavigationItemDescriptor) -> Result<(), ProblemDetails> {
        if !item.route_path.starts_with('/') {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("nav item `{}` routePath must start with `/`", item.id),
            )
            .with_status(400));
        }
        self.nav_items
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .push(item);
        Ok(())
    }

    /// Registers a UI route descriptor.
    pub fn register_route(&self, route: RouteDescriptor) -> Result<(), ProblemDetails> {
        if !route.path.starts_with('/') {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("route `{}` path must start with `/`", route.id),
            )
            .with_status(400));
        }
        self.routes
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .push(route);
        Ok(())
    }

    /// Registers a global search source and its runtime provider.
    pub fn register_search_source(
        &self,
        descriptor: SearchSourceDescriptor,
        source: Arc<dyn SearchSourcePort>,
    ) -> Result<(), ProblemDetails> {
        self.search_sources
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .push(RegisteredSearchSource { descriptor, source });
        Ok(())
    }

    /// Registers a notification template descriptor.
    pub fn register_notification_template(
        &self,
        template: NotificationTemplateDescriptor,
    ) -> Result<(), ProblemDetails> {
        self.notification_templates
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .insert(template.key.clone(), template);
        Ok(())
    }

    /// Declares a host or module UI extension slot contract.
    pub fn register_slot_declaration(
        &self,
        declaration: UiSlotDeclaration,
    ) -> Result<(), ProblemDetails> {
        validate_slot_id(&declaration.slot_id)?;
        if let Some(fb) = &declaration.fallback_slot_id {
            validate_slot_id(fb)?;
        }
        self.slot_declarations
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .insert(declaration.slot_id.clone(), declaration);
        Ok(())
    }

    /// Validates and mounts a [`UiSlotContribution`], enforcing third-party slot bans and
    /// deprecated-slot fallback routing. Returns the effective mounted slot ID.
    pub fn register_slot_contribution(
        &self,
        mut contribution: UiSlotContribution,
    ) -> Result<String, ProblemDetails> {
        validate_slot_id(&contribution.slot_id)?;
        validate_ui_contribution_schema(&contribution.ui_schema)?;

        let effective_slot = {
            let decls = self.slot_declarations.read().map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?;
            let decl = decls.get(&contribution.slot_id).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("undeclared UI slot `{}`", contribution.slot_id),
                )
                .with_status(400)
            })?;
            if !decl.allow_third_party && contribution.trust_tier != TrustTier::FirstParty {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.permission_denied",
                    format!(
                        "slot `{}` is closed to third-party extensions",
                        contribution.slot_id
                    ),
                )
                .with_status(403));
            }
            if decl.deprecated
                && let Some(fb) = &decl.fallback_slot_id
            {
                fb.clone()
            } else {
                contribution.slot_id.clone()
            }
        };

        contribution.slot_id = effective_slot.clone();
        self.slot_contributions
            .write()
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    "ui registry poisoned",
                )
                .with_status(500)
            })?
            .push(contribution);
        Ok(effective_slot)
    }

    /// Removes all UI extensions registered by `module_id`.
    pub fn unregister_module(&self, module_id: &ModuleId) {
        if let Ok(mut g) = self.groups.write() {
            g.retain(|_, (owner, _)| owner.as_ref() != Some(module_id));
        }
        if let Ok(mut g) = self.nav_items.write() {
            g.retain(|i| &i.module_id != module_id);
        }
        if let Ok(mut g) = self.routes.write() {
            g.retain(|r| &r.module_id != module_id);
        }
        if let Ok(mut g) = self.search_sources.write() {
            g.retain(|s| &s.descriptor.module_id != module_id);
        }
        if let Ok(mut g) = self.notification_templates.write() {
            g.retain(|_, t| &t.module_id != module_id);
        }
        if let Ok(mut g) = self.slot_contributions.write() {
            g.retain(|c| &c.module_id != module_id);
        }
    }

    /// Projects authorized navigation groups and items for `ctx`/`snapshot` (fail-closed).
    #[must_use]
    pub fn resolve_navigation(
        &self,
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
    ) -> ResolvedNavigation {
        let mut groups: Vec<MenuGroupDescriptor> = self
            .groups
            .read()
            .map(|g| {
                g.values()
                    .filter(|(owner, desc)| {
                        owner.as_ref().is_none_or(|m| self.is_module_active(m))
                            && ScopeGuard::authorize_access(ctx, snapshot, &desc.access).is_ok()
                    })
                    .map(|(_, desc)| desc.clone())
                    .collect()
            })
            .unwrap_or_default();
        groups.sort_by(|a, b| a.order.cmp(&b.order).then_with(|| a.id.cmp(&b.id)));

        let mut items: Vec<NavigationItemDescriptor> = self
            .nav_items
            .read()
            .map(|list| {
                list.iter()
                    .filter(|item| {
                        self.is_module_active(&item.module_id)
                            && ScopeGuard::authorize_access(ctx, snapshot, &item.access).is_ok()
                    })
                    .cloned()
                    .collect()
            })
            .unwrap_or_default();
        items.sort_by(|a, b| {
            a.group_id
                .cmp(&b.group_id)
                .then_with(|| a.order.cmp(&b.order))
                .then_with(|| a.id.cmp(&b.id))
        });

        ResolvedNavigation { groups, items }
    }

    /// Projects authorized routes for `ctx`/`snapshot`.
    #[must_use]
    pub fn resolve_routes(
        &self,
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
    ) -> Vec<RouteDescriptor> {
        self.routes
            .read()
            .map(|list| {
                list.iter()
                    .filter(|route| {
                        self.is_module_active(&route.module_id)
                            && ScopeGuard::authorize_access(ctx, snapshot, &route.access).is_ok()
                    })
                    .cloned()
                    .collect()
            })
            .unwrap_or_default()
    }

    /// Projects active, authorized, deterministically sorted contributions for `slot_id`.
    #[must_use]
    pub fn resolve_slot(
        &self,
        slot_id: &str,
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
    ) -> Vec<UiSlotContribution> {
        let max_items = self
            .slot_declarations
            .read()
            .ok()
            .and_then(|d| d.get(slot_id).map(|s| s.max_contributions))
            .unwrap_or(0);
        let mut out: Vec<UiSlotContribution> = self
            .slot_contributions
            .read()
            .map(|list| {
                list.iter()
                    .filter(|c| {
                        c.slot_id == slot_id
                            && self.is_module_active(&c.module_id)
                            && ScopeGuard::authorize_access(ctx, snapshot, &c.access).is_ok()
                    })
                    .cloned()
                    .collect()
            })
            .unwrap_or_default();
        out.sort_by_key(|c| (c.trust_tier, c.priority, c.id.clone()));
        if max_items > 0 {
            out.truncate(max_items);
        }
        out
    }

    /// Queries all active, authorized [`SearchSourcePort`]s and returns merged ranked hits.
    pub async fn search(
        &self,
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
        query: &SearchQuery,
    ) -> Result<Vec<SearchHit>, ProblemDetails> {
        let sources: Vec<Arc<dyn SearchSourcePort>> = self
            .search_sources
            .read()
            .map(|list| {
                list.iter()
                    .filter(|s| {
                        self.is_module_active(&s.descriptor.module_id)
                            && ScopeGuard::authorize_access(ctx, snapshot, &s.descriptor.access)
                                .is_ok()
                    })
                    .map(|s| Arc::clone(&s.source))
                    .collect()
            })
            .unwrap_or_default();

        let mut hits = Vec::new();
        for src in sources {
            hits.extend(src.search(ctx, query).await?);
        }
        hits.sort_by(|a, b| b.rank.cmp(&a.rank).then_with(|| a.key.cmp(&b.key)));
        let cap = usize::try_from(query.limit.clamp(1, 50)).unwrap_or(50);
        hits.truncate(cap);
        Ok(hits)
    }
}
