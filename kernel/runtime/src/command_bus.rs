//! Modular command bus with handler registry, middleware pipeline, and built-in security/idempotency middlewares.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_authz::{
    BoundaryFreePayloadValidator, ModularAbilityRegistry, PolicySnapshotProvider, ScopeGuard,
};
use erp_sdk_core::{
    IdempotencyDecision, ModuleEpochRecord, ModuleEpochStatus, ModuleId, OutcomeState,
    ProblemDetails, TenantCtx, jcs_sha256_hex,
};
use erp_sdk_ports::{
    BoxFuture, CommandBus, CommandEnvelope, CommandMiddleware, CommandReceipt,
    ErasedCommandHandler, IdempotencyStorePort, NextCommand,
};

struct RegisteredCommand {
    module_id: Option<ModuleId>,
    handler: Arc<dyn ErasedCommandHandler>,
}

/// Composable [`CommandBus`] routing registered module commands through an ordered middleware chain.
#[derive(Default)]
pub struct ModularCommandBus {
    handlers: RwLock<BTreeMap<String, RegisteredCommand>>,
    middlewares: RwLock<Vec<Arc<dyn CommandMiddleware>>>,
    fallback: RwLock<Option<Arc<dyn CommandBus>>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
}

impl ModularCommandBus {
    /// Creates an empty modular command bus.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Applies an authoritative [`ModuleEpochRecord`] enforcing fail-closed command revocation.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "bus lock poisoned")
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

    /// Installs a fallback [`CommandBus`] invoked for legacy/unregistered command keys.
    pub fn set_fallback(&self, fallback: Arc<dyn CommandBus>) -> Result<(), ProblemDetails> {
        *self.fallback.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "bus lock poisoned")
                .with_status(500)
        })? = Some(fallback);
        Ok(())
    }

    /// Registers a handler optionally tagged with its owning `module_id`.
    pub fn register_handler(
        &self,
        module_id: Option<ModuleId>,
        handler: Arc<dyn ErasedCommandHandler>,
    ) -> Result<(), ProblemDetails> {
        let key = handler.command_key().to_owned();
        if key.trim().is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "command key must not be empty",
            )
            .with_status(400));
        }
        let mut map = self.handlers.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "bus lock poisoned")
                .with_status(500)
        })?;
        if let Some(existing) = map.get(&key)
            && existing.module_id != module_id
        {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!(
                    "command `{key}` is already owned by {:?}",
                    existing.module_id
                ),
            )
            .with_status(409));
        }
        map.insert(key, RegisteredCommand { module_id, handler });
        Ok(())
    }

    /// Appends a middleware to the command pipeline (executed in FIFO order).
    pub fn add_middleware(&self, mw: Arc<dyn CommandMiddleware>) {
        if let Ok(mut list) = self.middlewares.write() {
            list.push(mw);
        }
    }

    /// Removes all command handlers owned by `module_id`.
    pub fn unregister_module(&self, module_id: &ModuleId) {
        if let Ok(mut map) = self.handlers.write() {
            map.retain(|_, entry| entry.module_id.as_ref() != Some(module_id));
        }
    }

    /// Returns `true` when `command_key` has an explicitly registered handler.
    #[must_use]
    pub fn has_handler(&self, command_key: &str) -> bool {
        self.handlers
            .read()
            .is_ok_and(|map| map.contains_key(command_key))
    }

    /// Returns the declared required ability for `command_key`, if registered.
    #[must_use]
    pub fn required_ability(&self, command_key: &str) -> Option<String> {
        self.handlers
            .read()
            .ok()?
            .get(command_key)?
            .handler
            .required_ability()
            .map(ToOwned::to_owned)
    }

    /// Lists all registered command keys in sorted order.
    #[must_use]
    pub fn registered_commands(&self) -> Vec<String> {
        self.handlers
            .read()
            .map(|map| map.keys().cloned().collect())
            .unwrap_or_default()
    }

    fn execute_chain<'b>(
        &'b self,
        mws: &'b [Arc<dyn CommandMiddleware>],
        ctx: &'b TenantCtx,
        cmd: CommandEnvelope,
    ) -> BoxFuture<'b, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            if let Some((first, rest)) = mws.split_first() {
                let next: NextCommand<'b> =
                    Box::new(move |c: &'b TenantCtx, envelope: CommandEnvelope| {
                        self.execute_chain(rest, c, envelope)
                    });
                return first.intercept(ctx, cmd, next).await;
            }
            let entry = self.handlers.read().ok().and_then(|map| {
                map.get(&cmd.command_key)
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
                            "command `{}` blocked: module `{mid}` is {:?}",
                            cmd.command_key, rec.status
                        ),
                    )
                    .with_status(403));
                }
                return h.handle_erased(ctx, cmd).await;
            }
            let fallback = self.fallback.read().ok().and_then(|f| f.clone());
            if let Some(fb) = fallback {
                return fb.dispatch(ctx, cmd).await;
            }
            Err(ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("unknown command `{}`", cmd.command_key),
            )
            .with_status(404))
        })
    }
}

impl CommandBus for ModularCommandBus {
    fn dispatch<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            let mws: Vec<Arc<dyn CommandMiddleware>> = self
                .middlewares
                .read()
                .map(|g| g.clone())
                .unwrap_or_default();
            self.execute_chain(&mws, ctx, cmd).await
        })
    }
}

/// Rejects forbidden boundary keys (`org_id`, `tenant_id`, `actor_id`, etc.) inside command payloads.
pub struct BoundaryValidationMiddleware;

impl CommandMiddleware for BoundaryValidationMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
        next: NextCommand<'a>,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            BoundaryFreePayloadValidator::validate_json(&cmd.payload, "")?;
            next(ctx, cmd).await
        })
    }
}

/// Fail-closed authorization middleware verifying scope, epochs, AI bans, and required ability.
pub struct AuthzScopeMiddleware {
    bus: Arc<ModularCommandBus>,
    abilities: Arc<RwLock<ModularAbilityRegistry>>,
    policy: Arc<dyn PolicySnapshotProvider>,
}

impl AuthzScopeMiddleware {
    /// Constructs a new fail-closed authorization middleware.
    #[must_use]
    pub fn new(
        bus: Arc<ModularCommandBus>,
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

impl CommandMiddleware for AuthzScopeMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
        next: NextCommand<'a>,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            let snapshot = self.policy.resolve_snapshot(ctx).await?;
            ScopeGuard::verify_isolation_and_epochs(ctx, &snapshot)?;
            if let Some(ability_key) = self.bus.required_ability(&cmd.command_key) {
                let reg = self.abilities.read().map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.infra.upstream_unavailable",
                        "ability registry poisoned",
                    )
                    .with_status(500)
                })?;
                ScopeGuard::authorize_ability(ctx, &snapshot, &ability_key, &reg)?;
            }
            next(ctx, cmd).await
        })
    }
}

/// Idempotency middleware preventing duplicate execution and blocking blind retries on unknown outcomes.
pub struct IdempotencyMiddleware {
    store: Arc<dyn IdempotencyStorePort>,
}

impl IdempotencyMiddleware {
    /// Creates an idempotency middleware backed by `store`.
    #[must_use]
    pub fn new(store: Arc<dyn IdempotencyStorePort>) -> Self {
        Self { store }
    }
}

impl CommandMiddleware for IdempotencyMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
        next: NextCommand<'a>,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            if !(16..=128).contains(&cmd.idempotency_key.len())
                || !cmd
                    .idempotency_key
                    .bytes()
                    .all(|b| (0x21..=0x7E).contains(&b))
            {
                return Err(ProblemDetails::from_code(
                    "axioma.idempotency.key_missing",
                    "Idempotency-Key must be 16..=128 printable ASCII bytes",
                )
                .with_status(400));
            }
            let payload_sha = jcs_sha256_hex(&cmd.payload).map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("failed to hash command payload: {e}"),
                )
                .with_status(400)
            })?;
            let claim = self
                .store
                .probe_or_claim(ctx, &cmd.command_key, &cmd.idempotency_key, &payload_sha)
                .await?;
            match claim.decision {
                IdempotencyDecision::ReplayConfirmed => {
                    let data = claim.stored_result.unwrap_or(serde_json::Value::Null);
                    Ok(CommandReceipt {
                        cmd_receipt_id: ctx.correlation_id.clone(),
                        status_code: 200,
                        data,
                        idempotency_replayed: true,
                    })
                }
                IdempotencyDecision::InFlightConflict { retry_after_secs } => {
                    Err(ProblemDetails::from_code(
                        "axioma.idempotency.command_in_progress",
                        format!("command is in flight; retry after {retry_after_secs}s"),
                    )
                    .with_status(409)
                    .with_retryable(true))
                }
                IdempotencyDecision::PayloadMismatchConflict => Err(ProblemDetails::from_code(
                    "axioma.idempotency.fingerprint_mismatch",
                    "Idempotency-Key reused with a different payload",
                )
                .with_status(422)),
                IdempotencyDecision::ReconciliationRequired => Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    "prior command attempt has unknown outcome; reconcile before retrying",
                )
                .with_status(409)),
                IdempotencyDecision::ExecuteFresh => {
                    let command_key = cmd.command_key.clone();
                    let idem_key = cmd.idempotency_key.clone();
                    match next(ctx, cmd).await {
                        Ok(receipt) => {
                            self.store
                                .complete(
                                    ctx,
                                    &command_key,
                                    &idem_key,
                                    &payload_sha,
                                    receipt.data.clone(),
                                )
                                .await?;
                            Ok(receipt)
                        }
                        Err(err) => {
                            if err.status == 504 || err.code.contains("unknown_outcome") {
                                let _ = self
                                    .store
                                    .mark_unknown_outcome(ctx, &command_key, &idem_key, &err.detail)
                                    .await;
                            } else if !matches!(err.status, 409)
                                || err.code != "axioma.idempotency.command_in_progress"
                            {
                                let _ = self.store.release(ctx, &command_key, &idem_key).await;
                            }
                            let _ = OutcomeState::Pending;
                            Err(err)
                        }
                    }
                }
            }
        })
    }
}

/// Structured tracing middleware logging command keys and outcomes without leaking payloads/PII.
pub struct TracingCommandMiddleware;

impl CommandMiddleware for TracingCommandMiddleware {
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
        next: NextCommand<'a>,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            let key = cmd.command_key.clone();
            let result = next(ctx, cmd).await;
            match &result {
                Ok(receipt) => {
                    tracing::debug!(
                        command_key = %key,
                        replayed = receipt.idempotency_replayed,
                        status = receipt.status_code,
                        "command completed"
                    );
                }
                Err(err) => {
                    tracing::debug!(
                        command_key = %key,
                        code = %err.code,
                        status = err.status,
                        "command rejected"
                    );
                }
            }
            result
        })
    }
}
