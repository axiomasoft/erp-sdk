//! Modular query bus with handler registry, middleware pipeline, authz, and limit guard.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_authz::{ModularAbilityRegistry, PolicySnapshotProvider, ScopeGuard};
use erp_sdk_core::{
    MAX_PAGE_LIMIT, ModuleEpochRecord, ModuleEpochStatus, ModuleId, ProblemDetails, TenantCtx,
};
use erp_sdk_ports::{
    BoxFuture, ErasedQueryHandler, NextQuery, QueryMiddleware, QueryPage, QueryRequest,
    SemanticQuery,
};

struct RegisteredQuery {
    module_id: Option<ModuleId>,
    handler: Arc<dyn ErasedQueryHandler>,
}

/// Composable [`SemanticQuery`] routing registered module queries through middlewares.
#[derive(Default)]
pub struct ModularQueryBus {
    handlers: RwLock<BTreeMap<String, RegisteredQuery>>,
    middlewares: RwLock<Vec<Arc<dyn QueryMiddleware>>>,
    fallback: RwLock<Option<Arc<dyn SemanticQuery>>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
}

impl ModularQueryBus {
    /// Creates an empty query bus.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Applies an authoritative [`ModuleEpochRecord`] enforcing fail-closed query revocation.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "query bus poisoned")
                .with_status(500)
        })?;
        if let Some(prev) = epochs.get(record.module_id.as_str())
            && prev.status == ModuleEpochStatus::SecurityRevoked
        {
            return Ok(());
        }
        epochs.insert(record.module_id.as_str().to_owned(), record);
        Ok(())
    }

    /// Installs a fallback [`SemanticQuery`] for unregistered view keys.
    pub fn set_fallback(&self, fallback: Arc<dyn SemanticQuery>) -> Result<(), ProblemDetails> {
        *self.fallback.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "query bus poisoned")
                .with_status(500)
        })? = Some(fallback);
        Ok(())
    }

    /// Registers a query handler optionally owned by `module_id`.
    pub fn register_handler(
        &self,
        module_id: Option<ModuleId>,
        handler: Arc<dyn ErasedQueryHandler>,
    ) -> Result<(), ProblemDetails> {
        let key = handler.view_key().to_owned();
        if key.trim().is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "query view_key must not be empty",
            )
            .with_status(400));
        }
        let mut map = self.handlers.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "query bus poisoned")
                .with_status(500)
        })?;
        if let Some(existing) = map.get(&key)
            && existing.module_id != module_id
        {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!("query `{key}` is already owned by {:?}", existing.module_id),
            )
            .with_status(409));
        }
        map.insert(key, RegisteredQuery { module_id, handler });
        Ok(())
    }

    /// Appends a middleware to the query pipeline.
    pub fn add_middleware(&self, mw: Arc<dyn QueryMiddleware>) {
        if let Ok(mut list) = self.middlewares.write() {
            list.push(mw);
        }
    }

    /// Removes all query handlers owned by `module_id`.
    pub fn unregister_module(&self, module_id: &ModuleId) {
        if let Ok(mut map) = self.handlers.write() {
            map.retain(|_, entry| entry.module_id.as_ref() != Some(module_id));
        }
    }

    /// Returns `true` when `view_key` has a registered handler.
    #[must_use]
    pub fn has_handler(&self, view_key: &str) -> bool {
        self.handlers
            .read()
            .is_ok_and(|map| map.contains_key(view_key))
    }

    /// Returns the required ability key for `view_key`, if declared.
    #[must_use]
    pub fn required_ability(&self, view_key: &str) -> Option<String> {
        self.handlers
            .read()
            .ok()?
            .get(view_key)?
            .handler
            .required_ability()
            .map(ToOwned::to_owned)
    }

    /// Lists all registered view keys in sorted order.
    #[must_use]
    pub fn registered_queries(&self) -> Vec<String> {
        self.handlers
            .read()
            .map(|map| map.keys().cloned().collect())
            .unwrap_or_default()
    }

    fn execute_chain<'b>(
        &'b self,
        mws: &'b [Arc<dyn QueryMiddleware>],
        ctx: &'b TenantCtx,
        query: QueryRequest,
    ) -> BoxFuture<'b, Result<QueryPage, ProblemDetails>> {
        Box::pin(async move {
            if let Some((first, rest)) = mws.split_first() {
                let next: NextQuery<'b> = Box::new(move |c: &'b TenantCtx, q: QueryRequest| {
                    self.execute_chain(rest, c, q)
                });
                return first.intercept(ctx, query, next).await;
            }
            let entry = self.handlers.read().ok().and_then(|map| {
                map.get(&query.view_key)
                    .map(|e| (e.module_id.clone(), Arc::clone(&e.handler)))
            });
            if let Some((owner, h)) = entry {
                if let Some(mid) = &owner
                    && let Ok(epochs) = self.epochs.read()
                    && let Some(rec) = epochs.get(mid.as_str())
                    && rec.status != ModuleEpochStatus::Active
                {
                    return Err(ProblemDetails::from_code(
                        "axioma.module.revoked",
                        format!(
                            "query `{}` blocked: module `{mid}` is {:?}",
                            query.view_key, rec.status
                        ),
                    )
                    .with_status(403));
                }
                return h.handle_erased(ctx, query).await;
            }
            let fallback = self.fallback.read().ok().and_then(|f| f.clone());
            if let Some(fb) = fallback {
                return fb.execute(ctx, query).await;
            }
            Err(ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("unknown query view `{}`", query.view_key),
            )
            .with_status(404))
        })
    }
}

impl SemanticQuery for ModularQueryBus {
    fn execute<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>> {
        Box::pin(async move {
            let mws: Vec<Arc<dyn QueryMiddleware>> = self
                .middlewares
                .read()
                .map(|g| g.clone())
                .unwrap_or_default();
            self.execute_chain(&mws, ctx, query).await
        })
    }
}

/// Fail-closed query authorization middleware.
pub struct QueryAuthzMiddleware {
    bus: Arc<ModularQueryBus>,
    abilities: Arc<RwLock<ModularAbilityRegistry>>,
    policy: Arc<dyn PolicySnapshotProvider>,
}

impl QueryAuthzMiddleware {
    /// Constructs a new query authorization middleware.
    #[must_use]
    pub fn new(
        bus: Arc<ModularQueryBus>,
        abilities: Arc<RwLock<ModularAbilityRegistry>>,
        policy: Arc<dyn PolicySnapshotProvider>,
    ) -> Self {
        Self {
            bus,
            abilities,
            policy,
        }
    }
}

impl QueryMiddleware for QueryAuthzMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
        next: NextQuery<'a>,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>> {
        Box::pin(async move {
            let snapshot = self.policy.resolve_snapshot(ctx).await?;
            ScopeGuard::verify_isolation_and_epochs(ctx, &snapshot)?;
            if let Some(ability_key) = self.bus.required_ability(&query.view_key) {
                let reg = self.abilities.read().map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.infra.upstream_unavailable",
                        "ability registry poisoned",
                    )
                    .with_status(500)
                })?;
                ScopeGuard::authorize_ability(ctx, &snapshot, &ability_key, &reg)?;
            }
            next(ctx, query).await
        })
    }
}

/// Enforces bounded query limits (`1..=max_limit`).
pub struct QueryLimitGuardMiddleware {
    max_limit: u32,
}

impl QueryLimitGuardMiddleware {
    /// Creates a limit guard capped at [`MAX_PAGE_LIMIT`].
    #[must_use]
    pub fn new(max_limit: u32) -> Self {
        Self {
            max_limit: max_limit.clamp(1, MAX_PAGE_LIMIT),
        }
    }
}

impl Default for QueryLimitGuardMiddleware {
    fn default() -> Self {
        Self::new(MAX_PAGE_LIMIT)
    }
}

impl QueryMiddleware for QueryLimitGuardMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
        next: NextQuery<'a>,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>> {
        Box::pin(async move {
            if query.limit == 0 || query.limit > self.max_limit {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!(
                        "query limit {} must be in 1..={}",
                        query.limit, self.max_limit
                    ),
                )
                .with_status(400));
            }
            next(ctx, query).await
        })
    }
}
