//! Priority-ordered interceptor pipeline and base-handler override chain (`OverrideChain`)
//! with synchronous [`ModuleEpochRecord`] fail-closed revocation.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::{Arc, RwLock};

use erp_sdk_core::{ModuleEpochRecord, ModuleEpochStatus, ProblemDetails, TenantCtx};
use erp_sdk_ports::BoxFuture;

/// Execution phase of a hook inside [`InterceptorPipeline`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum HookPhase {
    /// Executed before the target handler (may mutate or reject input).
    Before,
    /// Wraps the target handler execution.
    Around,
    /// Executed after the target handler succeeds.
    After,
}

/// Pure async hook function invoked by [`InterceptorPipeline`].
pub type PipelineHook<T> = Arc<
    dyn for<'a> Fn(&'a TenantCtx, &'a mut T) -> BoxFuture<'a, Result<(), ProblemDetails>>
        + Send
        + Sync,
>;

/// Registered interceptor entry bound to an owning module for atomic revocation.
pub struct InterceptorEntry<T> {
    /// Unique interceptor identifier.
    pub id: String,
    /// Owning module ID (checked against active epochs).
    pub module_id: String,
    /// Execution phase (`Before` / `Around` / `After`).
    pub phase: HookPhase,
    /// Execution priority (lower runs first).
    pub priority: i32,
    /// Hook callback.
    pub hook: PipelineHook<T>,
}

/// Async handler function registered in [`OverrideChain`].
pub type ChainHandler<Req, Resp> =
    Arc<dyn Fn(&TenantCtx, Req) -> BoxFuture<'_, Result<Resp, ProblemDetails>> + Send + Sync>;

struct OverrideRegistration<Req, Resp> {
    override_id: String,
    module_id: String,
    priority: i32,
    replace_base: bool,
    handler: ChainHandler<Req, Resp>,
}

/// Priority-ordered `Before` / `Around` / `After` interceptor pipeline enforcing module epochs.
pub struct InterceptorPipeline<T: Send + Sync + 'static> {
    entries: RwLock<Vec<InterceptorEntry<T>>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
}

impl<T: Send + Sync + 'static> Default for InterceptorPipeline<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl<T: Send + Sync + 'static> InterceptorPipeline<T> {
    /// Creates an empty pipeline.
    #[must_use]
    pub const fn new() -> Self {
        Self {
            entries: RwLock::new(Vec::new()),
            epochs: RwLock::new(BTreeMap::new()),
        }
    }

    /// Registers a hook bound to `module_id` and sorts deterministically by `(phase, priority, id)`.
    pub fn register(&self, entry: InterceptorEntry<T>) -> Result<(), ProblemDetails> {
        let mut guard = self.entries.write().map_err(|_| lock_err())?;
        if guard.iter().any(|e| e.id == entry.id) {
            return Err(ProblemDetails::from_code(
                "axioma.runtime.duplicate_interceptor",
                format!("interceptor `{}` already registered", entry.id),
            )
            .with_status(409));
        }
        guard.push(entry);
        guard.sort_by(|a, b| {
            a.phase
                .cmp(&b.phase)
                .then_with(|| a.priority.cmp(&b.priority))
                .then_with(|| a.id.cmp(&b.id))
        });
        Ok(())
    }

    /// Updates the authoritative epoch for `module_id`; `Parked`/`SecurityRevoked` drops active hooks.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| lock_err())?;
        if let Some(prev) = epochs.get(record.module_id.as_str())
            && prev.status == ModuleEpochStatus::SecurityRevoked
        {
            return Ok(());
        }
        let revoked = record.status != ModuleEpochStatus::Active;
        let mod_id = record.module_id.as_str().to_owned();
        epochs.insert(mod_id.clone(), record);
        drop(epochs);
        if revoked {
            let mut guard = self.entries.write().map_err(|_| lock_err())?;
            guard.retain(|e| e.module_id != mod_id);
        }
        Ok(())
    }

    /// Runs all active hooks for `phase` in deterministic order.
    pub async fn run_phase(
        &self,
        phase: HookPhase,
        ctx: &TenantCtx,
        payload: &mut T,
    ) -> Result<(), ProblemDetails> {
        let hooks: Vec<PipelineHook<T>> = {
            let revoked = self.revoked_modules()?;
            let guard = self.entries.read().map_err(|_| lock_err())?;
            guard
                .iter()
                .filter(|e| e.phase == phase && !revoked.contains(&e.module_id))
                .map(|e| Arc::clone(&e.hook))
                .collect()
        };
        for hook in hooks {
            hook(ctx, payload).await?;
        }
        Ok(())
    }

    fn revoked_modules(&self) -> Result<BTreeSet<String>, ProblemDetails> {
        let epochs = self.epochs.read().map_err(|_| lock_err())?;
        Ok(epochs
            .iter()
            .filter(|(_, r)| r.status != ModuleEpochStatus::Active)
            .map(|(k, _)| k.clone())
            .collect())
    }
}

/// Priority-ordered handler override chain supporting explicit base replacement (`replace_base: true`)
/// with atomic fail-closed rollback when an overriding module is parked or revoked.
pub struct OverrideChain<Req: Send + 'static, Resp: Send + 'static> {
    base: RwLock<BTreeMap<String, ChainHandler<Req, Resp>>>,
    overrides: RwLock<BTreeMap<String, Vec<OverrideRegistration<Req, Resp>>>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
}

impl<Req: Send + 'static, Resp: Send + 'static> Default for OverrideChain<Req, Resp> {
    fn default() -> Self {
        Self::new()
    }
}

impl<Req: Send + 'static, Resp: Send + 'static> OverrideChain<Req, Resp> {
    /// Creates an empty override chain.
    #[must_use]
    pub const fn new() -> Self {
        Self {
            base: RwLock::new(BTreeMap::new()),
            overrides: RwLock::new(BTreeMap::new()),
            epochs: RwLock::new(BTreeMap::new()),
        }
    }

    /// Registers a base handler for `key`.
    pub fn register_base(
        &self,
        key: impl Into<String>,
        handler: ChainHandler<Req, Resp>,
    ) -> Result<(), ProblemDetails> {
        let mut guard = self.base.write().map_err(|_| lock_err())?;
        guard.insert(key.into(), handler);
        Ok(())
    }

    /// Registers a prioritized override for `key` owned by `module_id`.
    /// When `replace_base` is `true`, the highest-priority active override replaces the base handler.
    pub fn register_override(
        &self,
        key: impl Into<String>,
        override_id: impl Into<String>,
        module_id: impl Into<String>,
        priority: i32,
        replace_base: bool,
        handler: ChainHandler<Req, Resp>,
    ) -> Result<(), ProblemDetails> {
        let k = key.into();
        let oid = override_id.into();
        let mid = module_id.into();
        if let Ok(epochs) = self.epochs.read()
            && let Some(rec) = epochs.get(&mid)
            && rec.status != ModuleEpochStatus::Active
        {
            return Err(ProblemDetails::from_code(
                "axioma.module.revoked",
                format!("cannot register override `{oid}` for inactive module `{mid}`"),
            )
            .with_status(403));
        }
        let mut guard = self.overrides.write().map_err(|_| lock_err())?;
        let list = guard.entry(k).or_default();
        if list.iter().any(|r| r.override_id == oid) {
            return Err(ProblemDetails::from_code(
                "axioma.runtime.duplicate_override",
                format!("override `{oid}` already registered"),
            )
            .with_status(409));
        }
        list.push(OverrideRegistration {
            override_id: oid,
            module_id: mid,
            priority,
            replace_base,
            handler,
        });
        list.sort_by(|a, b| {
            a.priority
                .cmp(&b.priority)
                .then_with(|| a.override_id.cmp(&b.override_id))
        });
        Ok(())
    }

    /// Applies a [`ModuleEpochRecord`]; revoking or parking atomically removes its overrides.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| lock_err())?;
        if let Some(prev) = epochs.get(record.module_id.as_str())
            && prev.status == ModuleEpochStatus::SecurityRevoked
        {
            return Ok(());
        }
        let mod_id = record.module_id.as_str().to_owned();
        let active = record.status == ModuleEpochStatus::Active;
        epochs.insert(mod_id.clone(), record);
        drop(epochs);
        if !active {
            let mut guard = self.overrides.write().map_err(|_| lock_err())?;
            for list in guard.values_mut() {
                list.retain(|r| r.module_id != mod_id);
            }
        }
        Ok(())
    }

    /// Dispatches `key` through the winning active override (or falls back to the base handler).
    pub async fn dispatch(
        &self,
        key: &str,
        ctx: &TenantCtx,
        req: Req,
    ) -> Result<Resp, ProblemDetails> {
        let handler = {
            let epochs = self.epochs.read().map_err(|_| lock_err())?;
            let overrides = self.overrides.read().map_err(|_| lock_err())?;
            let picked = overrides.get(key).and_then(|list| {
                list.iter()
                    .find(|r| {
                        r.replace_base
                            && epochs
                                .get(&r.module_id)
                                .is_none_or(|e| e.status == ModuleEpochStatus::Active)
                    })
                    .map(|r| Arc::clone(&r.handler))
            });
            drop(overrides);
            drop(epochs);
            match picked {
                Some(h) => h,
                None => {
                    let base = self.base.read().map_err(|_| lock_err())?;
                    base.get(key).cloned().ok_or_else(|| {
                        ProblemDetails::from_code(
                            "axioma.runtime.handler_not_found",
                            format!("no handler registered for `{key}`"),
                        )
                        .with_status(404)
                    })?
                }
            }
        };
        handler(ctx, req).await
    }
}

fn lock_err() -> ProblemDetails {
    ProblemDetails::from_code("axioma.infra.lock_poisoned", "runtime lock poisoned")
        .with_status(500)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::block_on_sync;
    use erp_sdk_core::{ActorId, ActorKind, CommandReceiptId, OrgId, SessionId, TenantId};

    fn test_ctx() -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
            active_role_id: "owner".to_owned(),
            policy_epoch: 1,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: "*".to_owned(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn override_replaces_base_and_rolls_back_on_revoke() -> Result<(), Box<dyn std::error::Error>> {
        let chain: OverrideChain<i64, i64> = OverrideChain::new();
        let ctx = test_ctx();
        chain.register_base(
            "cost.calc",
            Arc::new(|_, v| Box::pin(async move { Ok(v + 1) })),
        )?;
        assert_eq!(block_on_sync(chain.dispatch("cost.calc", &ctx, 10))?, 11);

        chain.register_override(
            "cost.calc",
            "acme.override",
            "acme.mod",
            1,
            true,
            Arc::new(|_, v| Box::pin(async move { Ok(v * 2) })),
        )?;
        assert_eq!(block_on_sync(chain.dispatch("cost.calc", &ctx, 10))?, 20);

        chain.apply_module_epoch(ModuleEpochRecord {
            module_id: erp_sdk_core::ModuleId::parse("acme.mod")?,
            generation: 2,
            status: ModuleEpochStatus::SecurityRevoked,
        })?;
        assert_eq!(block_on_sync(chain.dispatch("cost.calc", &ctx, 10))?, 11);
        Ok(())
    }
}
