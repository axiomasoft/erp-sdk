//! `TenantTx` 1-RTT 8-GUC transaction prologue, `pg_advisory_xact_lock_shared` cutover
//! serialization, OLTP `statement_timeout <= 15000ms` cap, `axioma.assert_write_admission`
//! fencing, and post-commit WAL watermark capture.

/// Shared [`DualDbSqlTx`](erp_sdk_ports::DualDbSqlTx) SQL binding and decoding helpers.
pub mod dual_db_sql;
pub mod module_epoch;
mod prologue;
pub use axioma_tenant_pg;
pub use module_epoch::{
    APPLY_MODULE_EPOCHS_LOCAL_SQL, ERR_PLG_MODULE_EPOCH_STALE, MODULE_EPOCHS_GUC,
    apply_module_epochs_guc, encode_module_epochs_jcs, map_module_epoch_error,
};
pub use prologue::MAX_OLTP_STATEMENT_TIMEOUT_MS;
pub use prologue::MIN_OLTP_STATEMENT_TIMEOUT_MS;
pub use prologue::TenantPrologueCtx;
pub use prologue::TenantTxPrologue;
pub use prologue::canonicalize_active_persona;

use std::marker::PhantomData;

use erp_sdk_core::{PrefixedUlid, TenantCtx};
use sqlx::{PgConnection, PgPool, Postgres, Row as _, Transaction, pool::PoolConnection};

tokio::task_local! {
    static AUTHZ_VALID_UNTIL_MS: Option<i64>;
}

/// Scopes an explicit `axioma.authz_valid_until` deadline (Unix epoch ms) for write `TenantTx`s.
pub async fn with_authz_valid_until_ms<F: std::future::Future>(
    valid_until_ms: Option<i64>,
    fut: F,
) -> F::Output {
    AUTHZ_VALID_UNTIL_MS.scope(valid_until_ms, fut).await
}

/// Returns the task-local `axioma.authz_valid_until` deadline (Unix epoch ms), if scoped.
#[must_use]
pub fn current_authz_valid_until_ms() -> Option<i64> {
    AUTHZ_VALID_UNTIL_MS.try_with(|v| *v).ok().flatten()
}

pub use crate::outbox::t07_safe_chunk_rows;
use crate::pool_factory::PgStoreError;
use crate::sync::delta_pull_and_outbox::{
    SyncChangelogDraft, append_sync_changelog, bump_tenant_sync_seq,
};

/// Simple-query probe verifying that a pooled connection is outside any open transaction
/// (`now() = statement_timestamp()`) and has zero lingering `axioma.*` GUC parameters.
const CLEAN_CONNECTION_PROBE_SQL: &str = "\
SELECT (now() = statement_timestamp()) \
AND COALESCE(current_setting('axioma.tenant_id', true), '') = '' \
AND COALESCE(current_setting('axioma.org_id', true), '') = '' \
AND COALESCE(current_setting('axioma.actor_id', true), '') = '' \
AND COALESCE(current_setting('axioma.active_persona', true), '') = '' \
AND COALESCE(current_setting('axioma.visible_direction_ids', true), '') = '' \
AND COALESCE(current_setting('axioma.read_sensitive', true), '') = '' \
AND COALESCE(current_setting('axioma.sandbox', true), '') = '' \
AND COALESCE(current_setting('axioma.placement_epoch', true), '') = '' \
AND COALESCE(current_setting('axioma.authz_valid_until', true), '') = '' \
AND COALESCE(current_setting('axioma.module_epochs', true), '') = ''";

/// Verifies via Simple Query Protocol that `conn` has no open transaction and no lingering
/// `axioma.*` session or transaction-local GUC parameters prior to pool reuse or the next prologue.
pub async fn verify_connection_clean(conn: &mut PgConnection) -> Result<bool, PgStoreError> {
    let row = sqlx::raw_sql(CLEAN_CONNECTION_PROBE_SQL)
        .fetch_one(conn)
        .await
        .map_err(|e| PgStoreError::Backend(e.to_string()))?;
    Ok(row.try_get::<bool, _>(0).unwrap_or(false))
}

/// Verified typed transaction scope binding a server-authenticated [`TenantCtx`] to a
/// [`TenantPrologueCtx`] along with independent `policy_epoch`, `staff_epoch`, and optional
/// `authz_valid_until_ms` authorization deadline.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerifiedTxScope {
    prologue_ctx: TenantPrologueCtx,
    policy_epoch: u64,
    staff_epoch: u64,
    authz_valid_until_ms: Option<i64>,
}

impl VerifiedTxScope {
    /// Builds a fail-closed [`VerifiedTxScope`] from a server-verified [`TenantCtx`].
    ///
    /// Rejects uninitialized `policy_epoch == 0`, `staff_epoch == 0`, `placement_epoch < 1`,
    /// malformed identifiers/directions, or empty persona before any pool checkout.
    pub fn from_tenant_ctx(
        ctx: &TenantCtx,
        placement_epoch: i64,
        sandbox: bool,
    ) -> Result<Self, PgStoreError> {
        if ctx.policy_epoch < 1 {
            return Err(PgStoreError::InvalidPrologue(format!(
                "policy_epoch must be >= 1, got {}",
                ctx.policy_epoch
            )));
        }
        if ctx.staff_epoch < 1 {
            return Err(PgStoreError::InvalidPrologue(format!(
                "staff_epoch must be >= 1, got {}",
                ctx.staff_epoch
            )));
        }
        let prologue_ctx =
            TenantPrologueCtx::from_verified_tenant_ctx(ctx, placement_epoch, sandbox)?;
        Ok(Self {
            prologue_ctx,
            policy_epoch: ctx.policy_epoch,
            staff_epoch: ctx.staff_epoch,
            authz_valid_until_ms: current_authz_valid_until_ms(),
        })
    }

    /// Tightens the authorization expiry deadline (Unix epoch ms). Never relaxes an already
    /// tighter deadline.
    #[must_use]
    pub const fn with_authz_valid_until_ms(mut self, valid_until_ms: i64) -> Self {
        self.authz_valid_until_ms = match self.authz_valid_until_ms {
            Some(existing) if existing < valid_until_ms => Some(existing),
            _ => Some(valid_until_ms),
        };
        self
    }

    /// Verifies each epoch independently against its own authoritative source.
    ///
    /// Numerical equality across different epoch kinds never satisfies a mismatch.
    pub fn verify_expected_epochs(
        &self,
        expected_policy_epoch: u64,
        expected_staff_epoch: u64,
        expected_placement_epoch: i64,
    ) -> Result<(), PgStoreError> {
        let expected_placement = u64::try_from(expected_placement_epoch).map_err(|_| {
            PgStoreError::PlacementFenced(format!(
                "{}: ERR_PLACEMENT_EPOCH_STALE: invalid expected placement_epoch {expected_placement_epoch}",
                self.prologue_ctx.org_id
            ))
        })?;
        let observed_placement = u64::try_from(self.prologue_ctx.placement_epoch).map_err(|_| {
            PgStoreError::PlacementFenced(format!(
                "{}: ERR_PLACEMENT_EPOCH_STALE: invalid observed placement_epoch {}",
                self.prologue_ctx.org_id, self.prologue_ctx.placement_epoch
            ))
        })?;
        let expected = axioma_tenant_core::BindingEpochs {
            binding_version: 1,
            placement_epoch: expected_placement,
            writer_epoch: expected_placement,
            policy_epoch: expected_policy_epoch,
            staff_epoch: Some(expected_staff_epoch),
            recovery_generation: None,
            venue_authority_epoch: None,
        };
        let observed = axioma_tenant_core::BindingEpochs {
            binding_version: 1,
            placement_epoch: observed_placement,
            writer_epoch: observed_placement,
            policy_epoch: self.policy_epoch,
            staff_epoch: Some(self.staff_epoch),
            recovery_generation: None,
            venue_authority_epoch: None,
        };
        // Delegate monotonic checks to the shared Tenant core, then enforce strict equality.
        if let Err(err) = axioma_tenant_core::BindingValidator::check_epochs(&expected, &observed) {
            return match err {
                axioma_tenant_core::TenantError::EpochMismatch {
                    epoch: "placement_epoch" | "writer_epoch",
                    ..
                } => Err(PgStoreError::PlacementFenced(format!(
                    "{}: ERR_PLACEMENT_EPOCH_STALE: expected placement_epoch {}, got {}",
                    self.prologue_ctx.org_id,
                    expected_placement_epoch,
                    self.prologue_ctx.placement_epoch
                ))),
                axioma_tenant_core::TenantError::EpochMismatch {
                    epoch: "policy_epoch",
                    ..
                } => Err(PgStoreError::PartnerSessionRevoked(format!(
                    "{}: stale policy_epoch: expected {}, got {}",
                    self.prologue_ctx.org_id, expected_policy_epoch, self.policy_epoch
                ))),
                axioma_tenant_core::TenantError::EpochMismatch {
                    epoch: "staff_epoch",
                    ..
                } => Err(PgStoreError::PartnerSessionRevoked(format!(
                    "{}: stale staff_epoch: expected {}, got {}",
                    self.prologue_ctx.org_id, expected_staff_epoch, self.staff_epoch
                ))),
                _ => Err(PgStoreError::PartnerSessionRevoked(err.to_string())),
            };
        }
        if self.prologue_ctx.placement_epoch != expected_placement_epoch {
            return Err(PgStoreError::PlacementFenced(format!(
                "{}: ERR_PLACEMENT_EPOCH_STALE: expected placement_epoch {}, got {}",
                self.prologue_ctx.org_id,
                expected_placement_epoch,
                self.prologue_ctx.placement_epoch
            )));
        }
        if self.policy_epoch != expected_policy_epoch {
            return Err(PgStoreError::PartnerSessionRevoked(format!(
                "{}: stale policy_epoch: expected {}, got {}",
                self.prologue_ctx.org_id, expected_policy_epoch, self.policy_epoch
            )));
        }
        if self.staff_epoch != expected_staff_epoch {
            return Err(PgStoreError::PartnerSessionRevoked(format!(
                "{}: stale staff_epoch: expected {}, got {}",
                self.prologue_ctx.org_id, expected_staff_epoch, self.staff_epoch
            )));
        }
        Ok(())
    }

    /// Returns the validated 8-GUC [`TenantPrologueCtx`] bound to this scope.
    #[must_use]
    pub const fn prologue_ctx(&self) -> &TenantPrologueCtx {
        &self.prologue_ctx
    }

    /// Returns the verified RBAC/ABAC policy epoch.
    #[must_use]
    pub const fn policy_epoch(&self) -> u64 {
        self.policy_epoch
    }

    /// Returns the verified partner/staff revocation epoch.
    #[must_use]
    pub const fn staff_epoch(&self) -> u64 {
        self.staff_epoch
    }

    /// Returns the explicit authorization expiry deadline (Unix epoch ms), if set.
    #[must_use]
    pub const fn authz_valid_until_ms(&self) -> Option<i64> {
        self.authz_valid_until_ms
    }

    /// Converts this scope into a read-only [`TenantTxPrologue`] with clamped `statement_timeout_ms`.
    #[must_use]
    pub fn to_read_prologue(&self, statement_timeout_ms: u32) -> TenantTxPrologue {
        TenantTxPrologue::read(self.prologue_ctx.clone())
            .with_statement_timeout_ms(statement_timeout_ms)
    }

    /// Converts this scope into a write [`TenantTxPrologue`] with clamped `statement_timeout_ms`.
    #[must_use]
    pub fn to_write_prologue(&self, statement_timeout_ms: u32) -> TenantTxPrologue {
        TenantTxPrologue::write(self.prologue_ctx.clone())
            .with_statement_timeout_ms(statement_timeout_ms)
    }
}

/// Owned pooled connection guarded so any drop while `open == true` (async cancellation, timeout,
/// panic, or unverified cleanup) closes and evicts the connection from the pool instead of
/// returning it in an unclear state.
struct PooledTxConn {
    conn: PoolConnection<Postgres>,
    open: bool,
}

impl Drop for PooledTxConn {
    fn drop(&mut self) {
        if self.open {
            self.conn.close_on_drop();
        }
    }
}

async fn rollback_pooled_and_verify_or_evict(
    pooled: &mut PooledTxConn,
) -> Result<(), PgStoreError> {
    if let Err(err) = sqlx::query("ROLLBACK").execute(&mut *pooled.conn).await {
        // Leave `pooled.open = true` so `Drop` evicts the connection from the pool.
        return Err(PgStoreError::Backend(err.to_string()));
    }
    match verify_connection_clean(&mut pooled.conn).await {
        Ok(true) => {
            pooled.open = false;
            Ok(())
        }
        Ok(false) => {
            // Unclear cleanup (open tx or lingering `axioma.*` GUC): evict on drop.
            Err(PgStoreError::Backend(
                "transaction rollback left unclear connection state; connection evicted from pool"
                    .to_owned(),
            ))
        }
        Err(err) => {
            // Probe failed: cleanup cannot be verified, evict on drop.
            Err(err)
        }
    }
}

enum TxConn<'a> {
    Pooled(PooledTxConn, PhantomData<&'a PgPool>),
    Borrowed(Transaction<'a, Postgres>),
}

/// Active PostgreSQL transaction scoped by the 1-RTT 8-GUC prologue (`is_local = true`).
pub struct TenantTx<'a> {
    tx: TxConn<'a>,
    prologue: TenantTxPrologue,
    authz_valid_until_ms: Option<i64>,
    pending_sync_changes: Vec<(SyncChangelogDraft, i64)>,
}

impl<'a> TenantTx<'a> {
    /// Opens a PostgreSQL transaction and executes the atomic **1-RTT** 8-GUC prologue strictly
    /// as the first statement after `BEGIN`:
    ///
    /// - Rejects invalid IDs, persona, direction scope, or `placement_epoch < 1` BEFORE pool checkout.
    /// - Rejects already-expired write `axioma.authz_valid_until` deadlines BEFORE pool checkout.
    /// - Sets all `axioma.*` GUCs via `set_config(..., true)` (0 session-level `SET`) and verifies
    ///   the bound values in the same 1 RTT.
    /// - Sets local OLTP `statement_timeout <= 15_000ms` via `set_config('statement_timeout', $10, true)`
    ///   in the **same 1 RTT**.
    /// - Acquires `pg_advisory_xact_lock_shared(hashtextextended('org:' || $2, 0))` when `$9 = true`.
    /// - On async cancellation or unclear rollback cleanup, excludes the connection from the pool
    ///   via `close_on_drop()` so the next request never inherits a prior tenant scope.
    /// - Does **not** call `axioma.assert_write_admission` inside Stmt 1 so write-admission checks
    ///   (via [`Self::assert_write_admission`] or P2.3 statement triggers) take a fresh `READ COMMITTED`
    ///   snapshot strictly AFTER lock acquisition.
    pub async fn begin(pool: &'a PgPool, prologue: TenantTxPrologue) -> Result<Self, PgStoreError> {
        let take_shared_org_lock = prologue.is_write;
        Self::begin_with_org_lock(pool, prologue, take_shared_org_lock).await
    }

    /// Opens a read-only transaction bound directly to a [`VerifiedTxScope`], rejecting an
    /// already-expired explicit authorization deadline before pool checkout.
    pub async fn begin_verified_read(
        pool: &'a PgPool,
        scope: &VerifiedTxScope,
        statement_timeout_ms: u32,
    ) -> Result<Self, PgStoreError> {
        let effective_scope_deadline =
            match (scope.authz_valid_until_ms, current_authz_valid_until_ms()) {
                (Some(a), Some(b)) => Some(a.min(b)),
                (Some(a), None) => Some(a),
                (None, b) => b,
            };
        if let Some(deadline_ms) = effective_scope_deadline {
            let now_ms = jiff::Timestamp::now().as_millisecond();
            if deadline_ms <= now_ms {
                return Err(PgStoreError::PartnerSessionRevoked(format!(
                    "{}: ERR_AUTHZ_VALID_UNTIL_EXPIRED: authorization deadline {} <= now {}",
                    scope.prologue_ctx.org_id, deadline_ms, now_ms
                )));
            }
        }
        Self::begin(pool, scope.to_read_prologue(statement_timeout_ms)).await
    }

    /// Opens a write transaction bound directly to a [`VerifiedTxScope`], enforcing its
    /// authorization deadline (if any) both before pool checkout and before commit.
    pub async fn begin_verified_write(
        pool: &'a PgPool,
        scope: &VerifiedTxScope,
        statement_timeout_ms: u32,
    ) -> Result<Self, PgStoreError> {
        let prologue = scope.to_write_prologue(statement_timeout_ms);
        let effective_scope_deadline =
            match (scope.authz_valid_until_ms, current_authz_valid_until_ms()) {
                (Some(a), Some(b)) => Some(a.min(b)),
                (Some(a), None) => Some(a),
                (None, b) => b,
            };
        with_authz_valid_until_ms(effective_scope_deadline, Self::begin(pool, prologue)).await
    }

    /// The migration coordinator's SQL function acquires the exclusive organization lock
    /// before touching any rows. Taking a shared lock in the prologue would require an upgrade.
    /// Opens a migration-control transaction applying the 8-GUC prologue (`is_write = true`).
    pub async fn begin_migration_control(
        pool: &'a PgPool,
        ctx: TenantPrologueCtx,
    ) -> Result<Self, PgStoreError> {
        Self::begin_with_org_lock(pool, TenantTxPrologue::write(ctx), false).await
    }

    async fn begin_with_org_lock(
        pool: &'a PgPool,
        prologue: TenantTxPrologue,
        take_shared_org_lock: bool,
    ) -> Result<Self, PgStoreError> {
        prologue.validate()?;

        let now_ms = jiff::Timestamp::now().as_millisecond();
        let timeout_ms = prologue.effective_statement_timeout_ms();
        let authz_valid_until_ms = if prologue.is_write {
            let default_until = now_ms.saturating_add(i64::from(timeout_ms));
            let effective = current_authz_valid_until_ms()
                .map_or(default_until, |explicit| explicit.min(default_until));
            if effective <= now_ms {
                return Err(PgStoreError::PartnerSessionRevoked(format!(
                    "{}: ERR_AUTHZ_VALID_UNTIL_EXPIRED: authorization deadline {} <= now {}",
                    prologue.ctx.org_id, effective, now_ms
                )));
            }
            Some(effective)
        } else {
            None
        };

        let conn = pool
            .acquire()
            .await
            .map_err(|e| PgStoreError::Backend(e.to_string()))?;

        // Guard immediately after checkout: any cancellation during BEGIN or prologue
        // leaves `open = true` so `Drop` evicts the connection from the pool.
        let mut pooled = PooledTxConn { conn, open: true };

        let begin_sql = if prologue.is_write {
            "BEGIN ISOLATION LEVEL READ COMMITTED"
        } else {
            "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY"
        };
        if let Err(err) = sqlx::query(begin_sql).execute(&mut *pooled.conn).await {
            return Err(PgStoreError::Backend(err.to_string()));
        }

        if let Err(err) =
            apply_1rtt_8guc_prologue(&mut pooled.conn, &prologue, take_shared_org_lock).await
        {
            let _ = rollback_pooled_and_verify_or_evict(&mut pooled).await;
            return Err(err);
        }

        Ok(Self {
            tx: TxConn::Pooled(pooled, PhantomData),
            prologue,
            authz_valid_until_ms,
            pending_sync_changes: Vec::new(),
        })
    }

    /// Stages a canonical delta entry to be atomically published into `sync_entity_changelog`
    /// under a freshly bumped `sys_tenant_sync_seq` as the final step of [`Self::commit`].
    pub fn stage_sync_change(&mut self, draft: SyncChangelogDraft, updated_at_ms: i64) {
        self.pending_sync_changes.push((draft, updated_at_ms));
    }

    /// Executes `axioma.assert_write_admission(org_id)` as a separate statement AFTER the 1-RTT
    /// prologue so its `READ COMMITTED` snapshot strictly follows shared `org:` lock acquisition.
    pub async fn assert_write_admission(&mut self) -> Result<(), PgStoreError> {
        let org_id = self.prologue.ctx.org_id.clone();
        sqlx::query("SELECT axioma.assert_write_admission($1)")
            .bind(&org_id)
            .execute(self.conn())
            .await
            .map_err(|e| map_sqlx_error(e, &org_id))?;
        Ok(())
    }

    /// Mutable access to the underlying `PgConnection` inside this transaction.
    pub fn conn(&mut self) -> &mut PgConnection {
        match &mut self.tx {
            TxConn::Pooled(pooled, _) => &mut pooled.conn,
            TxConn::Borrowed(tx) => tx,
        }
    }

    /// Organization ID bound to this transaction.
    #[must_use]
    pub fn org_id(&self) -> &str {
        &self.prologue.ctx.org_id
    }

    /// Returns the validated [`TenantTxPrologue`] bound to this transaction.
    #[must_use]
    pub const fn prologue(&self) -> &TenantTxPrologue {
        &self.prologue
    }

    /// Returns the effective `axioma.authz_valid_until` deadline (Unix epoch ms) for write
    /// transactions, or `None` for read-only transactions.
    #[must_use]
    pub const fn authz_valid_until_ms(&self) -> Option<i64> {
        self.authz_valid_until_ms
    }

    /// Returns whether this transaction was opened for write.
    #[must_use]
    pub const fn is_write(&self) -> bool {
        self.prologue.is_write
    }

    /// Commits the transaction atomically, bumping `sys_tenant_sync_seq` and publishing any
    /// staged delta changelog entries as the final step strictly before `COMMIT`.
    ///
    /// For write transactions, fails closed if `axioma.authz_valid_until` has expired before
    /// commit, rolling back and verifying connection cleanup (or evicting the connection on
    /// unclear cleanup).
    pub async fn commit(mut self) -> Result<(), PgStoreError> {
        let org_id = self.prologue.ctx.org_id.clone();
        if self.prologue.is_write
            && let Some(deadline_ms) = self.authz_valid_until_ms
        {
            let now_ms = jiff::Timestamp::now().as_millisecond();
            if now_ms > deadline_ms {
                let _ = self.rollback().await;
                return Err(PgStoreError::PartnerSessionRevoked(format!(
                    "{org_id}: ERR_AUTHZ_VALID_UNTIL_EXPIRED: authorization expired before commit ({now_ms} > {deadline_ms})"
                )));
            }
        }

        if self.prologue.is_write && !self.pending_sync_changes.is_empty() {
            let sync_res: Result<(), PgStoreError> = async {
                let sync_tables_installed: bool = sqlx::query_scalar(
                    "SELECT to_regclass('public.sys_tenant_sync_seq') IS NOT NULL
                        AND to_regclass('public.sync_entity_changelog') IS NOT NULL",
                )
                .fetch_one(self.conn())
                .await
                .map_err(|e| map_sqlx_error(e, &org_id))?;

                if sync_tables_installed {
                    let seq = bump_tenant_sync_seq(self.conn(), &org_id)
                        .await
                        .map_err(|e| map_sqlx_error(e, &org_id))?;
                    let pending = std::mem::take(&mut self.pending_sync_changes);
                    for (draft, ts_ms) in &pending {
                        append_sync_changelog(
                            self.conn(),
                            &org_id,
                            &draft.entity_table,
                            &draft.id,
                            seq,
                            &draft.op_kind,
                            draft.row_version,
                            &draft.payload_jcs,
                            *ts_ms,
                        )
                        .await
                        .map_err(|e| map_sqlx_error(e, &org_id))?;
                    }
                }
                Ok(())
            }
            .await;

            if let Err(err) = sync_res {
                let _ = self.rollback().await;
                return Err(err);
            }
        }

        match self.tx {
            TxConn::Pooled(mut pooled, _) => {
                match sqlx::query("COMMIT").execute(&mut *pooled.conn).await {
                    Ok(_) => {
                        pooled.open = false;
                        Ok(())
                    }
                    Err(err) => {
                        let mapped = map_sqlx_error(err, &org_id);
                        let _ = rollback_pooled_and_verify_or_evict(&mut pooled).await;
                        Err(mapped)
                    }
                }
            }
            TxConn::Borrowed(tx) => tx.commit().await.map_err(|e| map_sqlx_error(e, &org_id)),
        }
    }

    /// Explicitly rolls back the transaction and verifies connection cleanup.
    ///
    /// For pooled connections, if rollback fails or cleanup cannot be verified (open transaction
    /// or lingering `axioma.*` GUC), the connection is excluded from the pool via `close_on_drop()`.
    pub async fn rollback(self) -> Result<(), PgStoreError> {
        match self.tx {
            TxConn::Pooled(mut pooled, _) => rollback_pooled_and_verify_or_evict(&mut pooled).await,
            TxConn::Borrowed(tx) => tx
                .rollback()
                .await
                .map_err(|e| PgStoreError::Backend(e.to_string())),
        }
    }

    /// Executes `pg_sleep(duration_ms / 1000.0)` inside this open PostgreSQL transaction
    /// (for concurrency/noisy-neighbor, timeout-rollback, and fencing tests).
    pub async fn sleep_ms_in_tx(&mut self, duration_ms: u32) -> Result<(), PgStoreError> {
        let org_id = self.prologue.ctx.org_id.clone();
        sqlx::query("SELECT pg_sleep($1::bigint / 1000.0)")
            .bind(i64::from(duration_ms))
            .execute(self.conn())
            .await
            .map_err(|e| map_sqlx_error(e, &org_id))?;
        Ok(())
    }

    /// Tightens transaction-local `axioma.authz_valid_until` (Unix epoch ms) enforced by
    /// PostgreSQL deferred commit guard `public.fn_guard_authz_valid_until()` and pre-commit
    /// expiration checks. Never relaxes an already tighter deadline.
    pub async fn set_authz_valid_until_ms(
        &mut self,
        valid_until_ms: i64,
    ) -> Result<(), PgStoreError> {
        let tightened = match self.authz_valid_until_ms {
            Some(existing) if existing < valid_until_ms => existing,
            _ => valid_until_ms,
        };
        let org_id = self.prologue.ctx.org_id.clone();
        sqlx::query("SELECT set_config('axioma.authz_valid_until', $1, true)")
            .bind(tightened.to_string())
            .execute(self.conn())
            .await
            .map_err(|e| map_sqlx_error(e, &org_id))?;
        self.authz_valid_until_ms = Some(tightened);
        Ok(())
    }
}

/// Value of the transaction-local `axioma.authz_valid_until` GUC (Unix epoch ms) for a prologue.
///
/// Writes may not commit later than one OLTP timeout after they began, and never later than an
/// explicit authorization deadline scoped by the caller. Reads set no deadline (empty value).
pub(crate) fn authz_valid_until_setting(
    is_write: bool,
    now_ms: i64,
    timeout_ms: u32,
    explicit_until_ms: Option<i64>,
) -> String {
    if !is_write {
        return String::new();
    }
    let default_until = now_ms.saturating_add(i64::from(timeout_ms));
    explicit_until_ms
        .map_or(default_until, |explicit| explicit.min(default_until))
        .to_string()
}

/// Applies the atomic 1-RTT 8-GUC prologue (`is_local = true`), local OLTP `statement_timeout`
/// (`<= 15_000 ms`), and conditional shared `org:` transaction lock (`$9::boolean`) on an
/// already-started transaction, verifying that PostgreSQL bound every `axioma.*` GUC to the
/// validated scope in the same round trip.
pub(crate) async fn apply_1rtt_8guc_prologue(
    conn: &mut PgConnection,
    prologue: &TenantTxPrologue,
    take_shared_org_lock: bool,
) -> Result<(), PgStoreError> {
    let ctx = &prologue.ctx;
    let timeout_ms = prologue.effective_statement_timeout_ms();
    let read_sens_str = if ctx.read_sensitive { "true" } else { "false" };
    let sandbox_str = if ctx.sandbox { "true" } else { "false" };
    let epoch_str = ctx.placement_epoch.to_string();
    let timeout_str = format!("{timeout_ms}ms");
    let authz_valid_until_str = authz_valid_until_setting(
        prologue.is_write,
        jiff::Timestamp::now().as_millisecond(),
        timeout_ms,
        current_authz_valid_until_ms(),
    );

    // Single 1-RTT parameterized SELECT strictly as the first statement after BEGIN:
    //   $1..$8 = 8 canonical axioma.* local GUCs
    //   $9     = acquire the shared org lock for regular writers
    //   $10    = local OLTP statement_timeout <= 15000ms (takes effect on subsequent statements)
    //   $11    = local axioma.authz_valid_until (Unix ms) checked at COMMIT by deferred trigger
    // Also clears `axioma.module_epochs` transaction-locally (`is_local = true`) so no prior
    // session state can bleed into a transaction that has not applied module epochs.
    // `axioma.assert_write_admission` is intentionally NOT called inside this statement so its
    // READ COMMITTED snapshot is taken strictly AFTER shared lock acquisition (`P2.2 §3.3`).
    let row = sqlx::query(
        "SELECT
            set_config('statement_timeout',            $10, true),
            set_config('axioma.tenant_id',             $1, true),
            set_config('axioma.org_id',                $2, true),
            set_config('axioma.actor_id',              $3, true),
            set_config('axioma.active_persona',        $4, true),
            set_config('axioma.visible_direction_ids', $5, true),
            set_config('axioma.read_sensitive',        $6, true),
            set_config('axioma.sandbox',               $7, true),
            set_config('axioma.placement_epoch',       $8, true),
            set_config('axioma.authz_valid_until',     $11, true),
            set_config('axioma.module_epochs',         '', true),
            CASE WHEN $9::boolean THEN pg_advisory_xact_lock_shared(hashtextextended('org:' || $2, 0)) END",
    )
    .bind(&ctx.tenant_id)
    .bind(&ctx.org_id)
    .bind(&ctx.actor_id)
    .bind(&ctx.active_persona)
    .bind(&ctx.visible_direction_ids)
    .bind(read_sens_str)
    .bind(sandbox_str)
    .bind(&epoch_str)
    .bind(take_shared_org_lock)
    .bind(timeout_str)
    .bind(&authz_valid_until_str)
    .fetch_one(&mut *conn)
    .await
    .map_err(|e| map_sqlx_error(e, &ctx.org_id))?;

    let expected_bindings: [(&str, usize, &str); 10] = [
        ("axioma.tenant_id", 1, ctx.tenant_id.as_str()),
        ("axioma.org_id", 2, ctx.org_id.as_str()),
        ("axioma.actor_id", 3, ctx.actor_id.as_str()),
        ("axioma.active_persona", 4, ctx.active_persona.as_str()),
        (
            "axioma.visible_direction_ids",
            5,
            ctx.visible_direction_ids.as_str(),
        ),
        ("axioma.read_sensitive", 6, read_sens_str),
        ("axioma.sandbox", 7, sandbox_str),
        ("axioma.placement_epoch", 8, epoch_str.as_str()),
        (
            "axioma.authz_valid_until",
            9,
            authz_valid_until_str.as_str(),
        ),
        ("axioma.module_epochs", 10, ""),
    ];
    for (guc_name, col_idx, expected) in expected_bindings {
        let actual: String = row
            .try_get(col_idx)
            .map_err(|e| PgStoreError::InvalidPrologue(format!("decode {guc_name} failed: {e}")))?;
        if actual != expected {
            return Err(PgStoreError::InvalidPrologue(format!(
                "{guc_name} binding mismatch: expected `{expected}`, got `{actual}`"
            )));
        }
    }

    Ok(())
}

/// Opens a write transaction with 1-RTT 8-GUC prologue (`$9 = true`, shared `org:` lock) followed
/// by a separate `axioma.assert_write_admission(org_id)` check whose snapshot follows lock acquisition.
///
/// On `SQLSTATE 55000` (`AXIOMA_PLACEMENT_FENCED`), rolls back immediately and returns
/// [`PgStoreError::PlacementFenced`].
pub async fn begin_write_tx<'a>(
    pool: &'a PgPool,
    ctx: &TenantPrologueCtx,
) -> Result<TenantTx<'a>, PgStoreError> {
    begin_write_tx_with_timeout(pool, ctx, MAX_OLTP_STATEMENT_TIMEOUT_MS).await
}

/// Opens a fenced write transaction with an explicit OLTP `statement_timeout_ms` (clamped `<= 15_000 ms`).
pub async fn begin_write_tx_with_timeout<'a>(
    pool: &'a PgPool,
    ctx: &TenantPrologueCtx,
    statement_timeout_ms: u32,
) -> Result<TenantTx<'a>, PgStoreError> {
    let prologue =
        TenantTxPrologue::write(ctx.clone()).with_statement_timeout_ms(statement_timeout_ms);
    let mut tenant_tx = TenantTx::begin(pool, prologue).await?;
    if let Err(err) = tenant_tx.assert_write_admission().await {
        let _ = tenant_tx.rollback().await;
        return Err(err);
    }
    Ok(tenant_tx)
}

/// Opens a read-only transaction (`BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY`) with 1-RTT
/// 8-GUC prologue (`$9 = false`).
pub async fn begin_read_tx<'a>(
    pool: &'a PgPool,
    ctx: &TenantPrologueCtx,
) -> Result<TenantTx<'a>, PgStoreError> {
    begin_read_tx_with_timeout(pool, ctx, MAX_OLTP_STATEMENT_TIMEOUT_MS).await
}

/// Opens a read-only transaction with an explicit OLTP `statement_timeout_ms` (clamped `<= 15_000 ms`).
pub async fn begin_read_tx_with_timeout<'a>(
    pool: &'a PgPool,
    ctx: &TenantPrologueCtx,
    statement_timeout_ms: u32,
) -> Result<TenantTx<'a>, PgStoreError> {
    let prologue =
        TenantTxPrologue::read(ctx.clone()).with_statement_timeout_ms(statement_timeout_ms);
    TenantTx::begin(pool, prologue).await
}

/// Applies the 1-RTT 8-GUC prologue on an already-checked-out connection entering
/// `BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY` (used after `WAIT FOR LSN` on a standby).
pub async fn begin_read_tx_on_conn<'c>(
    conn: &'c mut PgConnection,
    ctx: &TenantPrologueCtx,
) -> Result<TenantTx<'c>, PgStoreError> {
    use sqlx::Connection as _;
    let prologue = TenantTxPrologue::read(ctx.clone());
    prologue.validate()?;
    let mut tx = conn
        .begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY")
        .await
        .map_err(|e| PgStoreError::Backend(e.to_string()))?;

    if let Err(err) = apply_1rtt_8guc_prologue(&mut tx, &prologue, false).await {
        let _ = tx.rollback().await;
        return Err(err);
    }

    Ok(TenantTx {
        tx: TxConn::Borrowed(tx),
        prologue,
        authz_valid_until_ms: None,
        pending_sync_changes: Vec::new(),
    })
}

/// Captures the normalized post-commit WAL insert LSN watermark (`axioma.wal_insert_end_lsn()`).
///
/// MUST be invoked strictly AFTER `COMMIT` so the commit WAL record is included in the watermark.
pub async fn capture_post_commit_wal_lsn(rw_pool: &PgPool) -> Result<String, PgStoreError> {
    let lsn: String = sqlx::query_scalar("SELECT axioma.wal_insert_end_lsn()::text")
        .fetch_one(rw_pool)
        .await
        .map_err(|e| PgStoreError::Backend(e.to_string()))?;
    Ok(lsn)
}

/// Captures the normalized post-commit WAL insert LSN watermark on an already-committed connection.
pub(crate) async fn capture_post_commit_wal_lsn_on_conn_impl(
    conn: &mut PgConnection,
) -> Result<String, PgStoreError> {
    let lsn: String = sqlx::query_scalar("SELECT axioma.wal_insert_end_lsn()::text")
        .fetch_one(conn)
        .await
        .map_err(|e| PgStoreError::Backend(e.to_string()))?;
    Ok(lsn)
}

/// Maps a raw [`sqlx::Error`] into a canonical [`PgStoreError`] wrapped through
/// [`erp_sdk_ports::SanitizedDbError`] so zero raw PostgreSQL `DETAIL`/`HINT` or row values leak.
pub fn map_sqlx_error(err: sqlx::Error, org_id: &str) -> PgStoreError {
    if let sqlx::Error::Database(ref db_err) = err {
        let code = db_err.code();
        let msg = crate::kernel::sanitized_error::scrub_pg_driver_message(db_err.message());
        if code.as_deref() == Some("42501") {
            return PgStoreError::RlsViolation(format!("{org_id}: {msg}"));
        }
        if code.as_deref() == Some("23514") && msg.contains("I3_INVALID_STORNO_TARGET") {
            return PgStoreError::InvalidStornoTarget;
        }
        if let Some(stale) = module_epoch::map_module_epoch_error(&msg, org_id) {
            return stale;
        }
        if code.as_deref() == Some("55000")
            && (msg.contains("ERR_WORM_IMMUTABLE") || msg.contains("ERR_TEMPORAL_UPDATE_FORBIDDEN"))
        {
            return PgStoreError::WormImmutable(format!("{org_id}: {msg}"));
        }
        if msg.contains("ERR_AUTHZ_VALID_UNTIL_EXPIRED") {
            return PgStoreError::PartnerSessionRevoked(format!("{org_id}: {msg}"));
        }
        if msg.contains("WRITER_SUPERSEDED_BY_RECOVERY") {
            return PgStoreError::WriterSuperseded(format!("{org_id}: {msg}"));
        }
        if msg.contains("AXIOMA_AUTHORITY_FENCED") {
            return PgStoreError::AuthorityFenced(format!("{org_id}: {msg}"));
        }
        if code.as_deref() == Some("55000")
            || msg.contains("AXIOMA_PLACEMENT_FENCED")
            || msg.contains("ERR_WRITE_FENCE_CLOSED")
            || msg.contains("ERR_PLACEMENT_EPOCH_STALE")
        {
            return PgStoreError::PlacementFenced(format!("{org_id}: {msg}"));
        }
    }
    let sanitized = crate::kernel::sanitize_sqlx_error_without_sql(&err);
    PgStoreError::Backend(sanitized.to_string())
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;
    use std::time::Duration;

    use erp_sdk_core::{
        ActorId, ActorKind, CommandReceiptId, OrgId, SessionId, TenantCtx, TenantId,
    };
    use erp_sdk_schema_gen::PG19_PREREQUISITES;
    use erp_sdk_testkit::TestPg19;
    use sqlx::postgres::PgPoolOptions;

    use super::*;
    use crate::pool_factory::{DataPlanePoolFactory, PoolFactoryConfig, PoolProfile};

    fn make_tenant_ctx(
        tenant_id: &str,
        org_id: &str,
        actor_id: &str,
        role: &str,
        epochs: (u64, u64),
        visible_direction_ids: &str,
        read_sensitive: bool,
    ) -> Result<TenantCtx, Box<dyn std::error::Error>> {
        let (policy_epoch, staff_epoch) = epochs;
        Ok(TenantCtx {
            tenant_id: TenantId::parse(tenant_id)?,
            org_id: OrgId::parse(org_id)?,
            actor_id: ActorId::parse(actor_id)?,
            actor_kind: ActorKind::Human,
            session_id: SessionId::parse("ses_01J00000000000000000000001")?,
            active_role_id: role.to_owned(),
            policy_epoch,
            staff_epoch,
            correlation_id: CommandReceiptId::parse("cmd_01J00000000000000000000001")?,
            visible_direction_ids: visible_direction_ids.to_owned(),
            read_sensitive,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        })
    }

    #[test]
    fn verified_tx_scope_binds_typed_ctx_and_rejects_single_field_mutations()
    -> Result<(), Box<dyn std::error::Error>> {
        let dir_a = "dir_01J00000000000000000000011";
        let dir_b = "dir_01J00000000000000000000022";

        let ctx_a = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            "org_01J0000000000000000000000A",
            "usr_01J00000000000000000000001",
            "builtin.chief_accountant",
            (6, 9),
            dir_a,
            true,
        )?;
        let ctx_b = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            "org_01J0000000000000000000000B",
            "usr_01J00000000000000000000002",
            "builtin.owner",
            (6, 9),
            dir_b,
            false,
        )?;

        let scope_a = VerifiedTxScope::from_tenant_ctx(&ctx_a, 4, false)?;
        let scope_b = VerifiedTxScope::from_tenant_ctx(&ctx_b, 4, false)?;
        assert_eq!(
            scope_a.prologue_ctx().org_id,
            "org_01J0000000000000000000000A"
        );
        assert_eq!(scope_a.prologue_ctx().active_persona, "chief_accountant");
        assert_eq!(scope_a.prologue_ctx().visible_direction_ids, dir_a);
        assert!(scope_a.prologue_ctx().read_sensitive);
        assert_eq!(
            scope_b.prologue_ctx().org_id,
            "org_01J0000000000000000000000B"
        );
        assert_eq!(scope_b.prologue_ctx().active_persona, "owner");
        assert!(!scope_b.prologue_ctx().read_sensitive);

        // Exact epochs match; mutating one epoch at a time fails with the specific cause.
        scope_a.verify_expected_epochs(6, 9, 4)?;
        assert!(matches!(
            scope_a.verify_expected_epochs(6, 9, 5),
            Err(PgStoreError::PlacementFenced(_))
        ));
        assert!(matches!(
            scope_a.verify_expected_epochs(7, 9, 4),
            Err(PgStoreError::PartnerSessionRevoked(_))
        ));
        assert!(matches!(
            scope_a.verify_expected_epochs(6, 10, 4),
            Err(PgStoreError::PartnerSessionRevoked(_))
        ));

        // Numerical equality across different epoch kinds does not mask a stale epoch.
        let older_ctx_a = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            "org_01J0000000000000000000000A",
            "usr_01J00000000000000000000001",
            "builtin.chief_accountant",
            (4, 4),
            dir_a,
            true,
        )?;
        let older_scope_a = VerifiedTxScope::from_tenant_ctx(&older_ctx_a, 4, false)?;
        assert!(matches!(
            older_scope_a.verify_expected_epochs(6, 9, 4),
            Err(PgStoreError::PartnerSessionRevoked(_))
        ));

        // Single-field invalid mutations fail closed before any pool checkout.
        let mut bad_policy = ctx_a.clone();
        bad_policy.policy_epoch = 0;
        assert!(matches!(
            VerifiedTxScope::from_tenant_ctx(&bad_policy, 4, false),
            Err(PgStoreError::InvalidPrologue(_))
        ));

        let mut bad_staff = ctx_a.clone();
        bad_staff.staff_epoch = 0;
        assert!(matches!(
            VerifiedTxScope::from_tenant_ctx(&bad_staff, 4, false),
            Err(PgStoreError::InvalidPrologue(_))
        ));

        assert!(matches!(
            VerifiedTxScope::from_tenant_ctx(&ctx_a, 0, false),
            Err(PgStoreError::InvalidPrologue(_))
        ));

        let mut bad_role = ctx_a.clone();
        bad_role.active_role_id.clear();
        assert!(matches!(
            VerifiedTxScope::from_tenant_ctx(&bad_role, 4, false),
            Err(PgStoreError::InvalidPrologue(_))
        ));

        let mut bad_dir = ctx_a.clone();
        bad_dir.visible_direction_ids = "not_a_dir".to_owned();
        assert!(matches!(
            VerifiedTxScope::from_tenant_ctx(&bad_dir, 4, false),
            Err(PgStoreError::InvalidPrologue(_))
        ));

        // Empty visible_direction_ids stays empty (least-privilege) and never expands to "*".
        let mut empty_dir = ctx_a.clone();
        empty_dir.visible_direction_ids.clear();
        let empty_scope = VerifiedTxScope::from_tenant_ctx(&empty_dir, 4, false)?;
        assert_eq!(empty_scope.prologue_ctx().visible_direction_ids, "");

        // Authorization deadline can only be tightened, never relaxed.
        let tightened = scope_a
            .with_authz_valid_until_ms(5_000)
            .with_authz_valid_until_ms(9_000);
        assert_eq!(tightened.authz_valid_until_ms(), Some(5_000));
        let tighter = tightened.with_authz_valid_until_ms(3_000);
        assert_eq!(tighter.authz_valid_until_ms(), Some(3_000));

        Ok(())
    }

    #[tokio::test]
    async fn i5_typed_scope_cancel_timeout_pool_reuse_and_authz_expiry()
    -> Result<(), Box<dyn std::error::Error>> {
        let database = "axioma_c06_i5_test";
        let password = "axioma-c06-i5-pass";
        let server = TestPg19::start("c06-i5", database, password)
            .map_err(|e| format!("TestPg19::start failed: {e}"))?;

        let admin_url = server.url(database, password);
        let deadline = std::time::Instant::now() + Duration::from_secs(30);
        let admin_pool = loop {
            match PgPoolOptions::new()
                .max_connections(2)
                .connect(&admin_url)
                .await
            {
                Ok(pool) => break pool,
                Err(_) if std::time::Instant::now() < deadline => {
                    tokio::time::sleep(Duration::from_millis(200)).await;
                }
                Err(e) => return Err(format!("connect admin pool failed: {e}").into()),
            }
        };

        let roles_sql = format!(
            "DO $$
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_owner') THEN CREATE ROLE axioma_owner; END IF;
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_app') THEN CREATE ROLE axioma_app; END IF;
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_ledger_guard') THEN CREATE ROLE axioma_ledger_guard; END IF;
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_runtime') THEN
                    CREATE ROLE axioma_runtime LOGIN PASSWORD '{password}' IN ROLE axioma_app;
                END IF;
                IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_worker') THEN
                    CREATE ROLE axioma_worker LOGIN PASSWORD '{password}' IN ROLE axioma_app;
                END IF;
            END
            $$;"
        );
        sqlx::raw_sql(sqlx::AssertSqlSafe(roles_sql))
            .execute(&admin_pool)
            .await?;
        sqlx::raw_sql(PG19_PREREQUISITES)
            .execute(&admin_pool)
            .await?;

        // Install a paired FORCE RLS table enforcing org_id + direction_id + is_sensitive.
        sqlx::raw_sql(
            "CREATE TABLE public.i5_primary_docs (
                id TEXT PRIMARY KEY,
                org_id TEXT NOT NULL,
                direction_id TEXT NOT NULL,
                is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
                amount_minor BIGINT NOT NULL
            );
            CALL axioma.install_paired_force_rls(
                'public', 'i5_primary_docs', 'org_id', 'direction_id', 'is_sensitive',
                FALSE, FALSE, FALSE
            );",
        )
        .execute(&admin_pool)
        .await?;

        let org_a = "org_01J0000000000000000000000A";
        let org_b = "org_01J0000000000000000000000B";
        let dir_a_allowed = "dir_01J00000000000000000000011";
        let dir_a_forbidden = "dir_01J00000000000000000000012";
        let dir_b_only = "dir_01J00000000000000000000021";

        sqlx::query(
            "INSERT INTO public.i5_primary_docs (id, org_id, direction_id, is_sensitive, amount_minor)
             VALUES
                ('doc_a_summary',   $1, $3, FALSE, 150000),
                ('doc_a_sensitive', $1, $3, TRUE,  990000),
                ('doc_a_other_dir', $1, $4, FALSE, 250000),
                ('doc_b_summary',   $2, $5, FALSE, 770000)",
        )
        .bind(org_a)
        .bind(org_b)
        .bind(dir_a_allowed)
        .bind(dir_a_forbidden)
        .bind(dir_b_only)
        .execute(&admin_pool)
        .await?;

        // Single-connection pool (`max_connections = 1`) guarantees all sequential operations
        // contend on the exact same pool slot to test reuse vs eviction.
        let runtime_dsn = format!(
            "postgres://axioma_runtime:{password}@127.0.0.1:{}/{database}",
            server.port()
        );
        let pool = DataPlanePoolFactory::connect(&PoolFactoryConfig {
            dsn: runtime_dsn,
            profile: PoolProfile::HttpOltp,
            max_connections: 1,
            acquire_timeout_ms: 5_000,
            enable_migrations: false,
        })
        .await?;

        let owner_a_ctx = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            org_a,
            "usr_01J00000000000000000000001",
            "builtin.owner",
            (6, 9),
            dir_a_allowed,
            false,
        )?;
        let chief_a_ctx = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            org_a,
            "usr_01J00000000000000000000002",
            "builtin.chief_accountant",
            (6, 9),
            dir_a_allowed,
            true,
        )?;
        let user_b_ctx = make_tenant_ctx(
            "ten_01J00000000000000000000001",
            org_b,
            "usr_01J00000000000000000000003",
            "builtin.owner",
            (6, 9),
            dir_b_only,
            false,
        )?;

        let owner_a_scope = VerifiedTxScope::from_tenant_ctx(&owner_a_ctx, 4, false)?;
        let chief_a_scope = VerifiedTxScope::from_tenant_ctx(&chief_a_ctx, 4, false)?;
        let user_b_scope = VerifiedTxScope::from_tenant_ctx(&user_b_ctx, 4, false)?;

        // 1. I5: Owner opens summary in A; forbidden sensitive/other-direction/B primary docs are hidden.
        {
            let mut tx =
                TenantTx::begin_verified_read(&pool, &owner_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            let visible_ids: Vec<String> =
                sqlx::query_scalar("SELECT id FROM public.i5_primary_docs ORDER BY id")
                    .fetch_all(tx.conn())
                    .await?;
            assert_eq!(visible_ids, vec!["doc_a_summary".to_owned()]);
            tx.commit().await?;
        }

        // 2. I5: Chief accountant posts in allowed direction of A; forbidden direction fails with RLS 42501.
        {
            let mut tx_bad = TenantTx::begin_verified_write(
                &pool,
                &chief_a_scope,
                MAX_OLTP_STATEMENT_TIMEOUT_MS,
            )
            .await?;
            let rls_err = sqlx::query(
                "INSERT INTO public.i5_primary_docs (id, org_id, direction_id, is_sensitive, amount_minor)
                 VALUES ('doc_a_forbidden_write', $1, $2, FALSE, 100)",
            )
            .bind(org_a)
            .bind(dir_a_forbidden)
            .execute(tx_bad.conn())
            .await
            .map_err(|e| map_sqlx_error(e, org_a));
            assert!(matches!(rls_err, Err(PgStoreError::RlsViolation(_))));
            tx_bad.rollback().await?;

            let mut tx_ok = TenantTx::begin_verified_write(
                &pool,
                &chief_a_scope,
                MAX_OLTP_STATEMENT_TIMEOUT_MS,
            )
            .await?;
            sqlx::query(
                "INSERT INTO public.i5_primary_docs (id, org_id, direction_id, is_sensitive, amount_minor)
                 VALUES ('doc_a_chief_posted', $1, $2, FALSE, 50000)",
            )
            .bind(org_a)
            .bind(dir_a_allowed)
            .execute(tx_ok.conn())
            .await?;
            tx_ok.commit().await?;
        }

        // 3. I5: Async cancellation mid-query in A -> connection is evicted (`close_on_drop`),
        //    and the next raw connection before B's prologue has zero A parameters and a fresh PID.
        let pid_before_cancel: i32;
        {
            let mut tx_a =
                TenantTx::begin_verified_read(&pool, &owner_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            pid_before_cancel = sqlx::query_scalar("SELECT pg_backend_pid()")
                .fetch_one(tx_a.conn())
                .await?;
            let cancelled =
                tokio::time::timeout(Duration::from_millis(120), tx_a.sleep_ms_in_tx(5_000)).await;
            assert!(cancelled.is_err(), "expected async cancellation timeout");
            // `tx_a` drops here while `open == true` -> `close_on_drop()` evicts the connection.
        }
        {
            let mut raw = pool.acquire().await?;
            assert!(
                verify_connection_clean(&mut raw).await?,
                "connection after async cancel must have zero lingering axioma.* GUCs"
            );
            let pid_after_cancel: i32 = sqlx::query_scalar("SELECT pg_backend_pid()")
                .fetch_one(&mut *raw)
                .await?;
            assert_ne!(
                pid_after_cancel, pid_before_cancel,
                "cancelled connection must be excluded from pool"
            );
        }

        // 4. I5: PostgreSQL `statement_timeout` (57014) in A -> explicit rollback verifies cleanup;
        //    dropping without rollback evicts the connection.
        {
            let mut tx_to = TenantTx::begin_verified_read(&pool, &owner_a_scope, 100).await?;
            let to_err = tx_to.sleep_ms_in_tx(500).await;
            assert!(to_err.is_err(), "expected PG statement_timeout");
            tx_to.rollback().await?;

            let mut raw = pool.acquire().await?;
            assert!(
                verify_connection_clean(&mut raw).await?,
                "connection after statement_timeout + rollback must be clean before next prologue"
            );
        }
        {
            let pid_before_to_drop: i32;
            {
                let mut tx_to_drop =
                    TenantTx::begin_verified_read(&pool, &owner_a_scope, 100).await?;
                pid_before_to_drop = sqlx::query_scalar("SELECT pg_backend_pid()")
                    .fetch_one(tx_to_drop.conn())
                    .await?;
                let to_err = tx_to_drop.sleep_ms_in_tx(500).await;
                assert!(to_err.is_err(), "expected PG statement_timeout before drop");
                // Drop without explicit rollback -> `PooledTxConn::drop` evicts via `close_on_drop`.
            }
            let mut raw = pool.acquire().await?;
            assert!(
                verify_connection_clean(&mut raw).await?,
                "connection after statement_timeout + drop must be clean before next prologue"
            );
            let pid_after_to_drop: i32 = sqlx::query_scalar("SELECT pg_backend_pid()")
                .fetch_one(&mut *raw)
                .await?;
            assert_ne!(
                pid_after_to_drop, pid_before_to_drop,
                "timed-out connection dropped without rollback must be evicted from pool"
            );
        }

        // 5. Unclear cleanup (session-level GUC persisted on the connection before rollback) ->
        //    rollback detects lingering `axioma.org_id` and evicts the connection from the pool.
        let pid_dirty: i32;
        {
            {
                let mut raw = pool.acquire().await?;
                sqlx::query("SELECT set_config('axioma.org_id', $1, false)")
                    .bind(org_a)
                    .execute(&mut *raw)
                    .await?;
            }
            let mut tx_dirty =
                TenantTx::begin_verified_read(&pool, &owner_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            pid_dirty = sqlx::query_scalar("SELECT pg_backend_pid()")
                .fetch_one(tx_dirty.conn())
                .await?;
            let rb = tx_dirty.rollback().await;
            assert!(
                rb.is_err(),
                "rollback must report unclear cleanup when session-level GUC remains"
            );
        }
        {
            let mut raw = pool.acquire().await?;
            assert!(verify_connection_clean(&mut raw).await?);
            let pid_clean: i32 = sqlx::query_scalar("SELECT pg_backend_pid()")
                .fetch_one(&mut *raw)
                .await?;
            assert_ne!(
                pid_clean, pid_dirty,
                "connection with unclear cleanup must be evicted from pool"
            );
        }

        // 6. I5: Issue B through the same pool -> sees only B, zero leakage from A.
        {
            let mut tx_b =
                TenantTx::begin_verified_read(&pool, &user_b_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            let bound_org: String = sqlx::query_scalar("SELECT axioma.current_org_id()")
                .fetch_one(tx_b.conn())
                .await?;
            assert_eq!(bound_org, org_b);
            let visible_b: Vec<String> =
                sqlx::query_scalar("SELECT id FROM public.i5_primary_docs ORDER BY id")
                    .fetch_all(tx_b.conn())
                    .await?;
            assert_eq!(visible_b, vec!["doc_b_summary".to_owned()]);
            tx_b.commit().await?;
        }

        // 7. I5: Expired authorization deadline cancels write AND read before checkout AND write
        //    before commit; re-reading in a fresh context confirms 0 effects, then retry with valid
        //    deadline commits.
        let expired_scope = chief_a_scope
            .clone()
            .with_authz_valid_until_ms(jiff::Timestamp::now().as_millisecond() - 1_000);
        let pre_checkout_read_err =
            TenantTx::begin_verified_read(&pool, &expired_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                .await;
        assert!(matches!(
            pre_checkout_read_err,
            Err(PgStoreError::PartnerSessionRevoked(_))
        ));
        let pre_checkout_err =
            TenantTx::begin_verified_write(&pool, &expired_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                .await;
        assert!(matches!(
            pre_checkout_err,
            Err(PgStoreError::PartnerSessionRevoked(_))
        ));

        {
            let mut tx_exp = TenantTx::begin_verified_write(
                &pool,
                &chief_a_scope,
                MAX_OLTP_STATEMENT_TIMEOUT_MS,
            )
            .await?;
            sqlx::query(
                "INSERT INTO public.i5_primary_docs (id, org_id, direction_id, is_sensitive, amount_minor)
                 VALUES ('doc_a_expired_write', $1, $2, FALSE, 42000)",
            )
            .bind(org_a)
            .bind(dir_a_allowed)
            .execute(tx_exp.conn())
            .await?;
            // Simulate authorization expiring before commit.
            tx_exp
                .set_authz_valid_until_ms(jiff::Timestamp::now().as_millisecond() - 500)
                .await?;
            let commit_err = tx_exp.commit().await;
            assert!(matches!(
                commit_err,
                Err(PgStoreError::PartnerSessionRevoked(_))
            ));
        }

        // Re-read in fresh context: expired write was rolled back (0 effects).
        {
            let mut tx_reread =
                TenantTx::begin_verified_read(&pool, &chief_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            let count_expired: i64 = sqlx::query_scalar(
                "SELECT count(*) FROM public.i5_primary_docs WHERE id = 'doc_a_expired_write'",
            )
            .fetch_one(tx_reread.conn())
            .await?;
            assert_eq!(count_expired, 0);
            tx_reread.commit().await?;
        }

        // Retry in fresh valid context succeeds and is visible on re-read.
        {
            let fresh_scope = chief_a_scope
                .clone()
                .with_authz_valid_until_ms(jiff::Timestamp::now().as_millisecond() + 10_000);
            let mut tx_retry =
                TenantTx::begin_verified_write(&pool, &fresh_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            sqlx::query(
                "INSERT INTO public.i5_primary_docs (id, org_id, direction_id, is_sensitive, amount_minor)
                 VALUES ('doc_a_retry_ok', $1, $2, FALSE, 42000)",
            )
            .bind(org_a)
            .bind(dir_a_allowed)
            .execute(tx_retry.conn())
            .await?;
            tx_retry.commit().await?;

            let mut tx_verify =
                TenantTx::begin_verified_read(&pool, &chief_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            let count_retry: i64 = sqlx::query_scalar(
                "SELECT count(*) FROM public.i5_primary_docs WHERE id = 'doc_a_retry_ok'",
            )
            .fetch_one(tx_verify.conn())
            .await?;
            assert_eq!(count_retry, 1);
            tx_verify.commit().await?;
        }

        // 8. Empty visible_direction_ids stays least-privilege (0 rows visible under FORCE RLS).
        {
            let mut empty_dir_ctx = owner_a_ctx.clone();
            empty_dir_ctx.visible_direction_ids.clear();
            let empty_dir_scope = VerifiedTxScope::from_tenant_ctx(&empty_dir_ctx, 4, false)?;
            let mut tx_empty = TenantTx::begin_verified_read(
                &pool,
                &empty_dir_scope,
                MAX_OLTP_STATEMENT_TIMEOUT_MS,
            )
            .await?;
            let visible_empty: Vec<String> =
                sqlx::query_scalar("SELECT id FROM public.i5_primary_docs ORDER BY id")
                    .fetch_all(tx_empty.conn())
                    .await?;
            assert!(
                visible_empty.is_empty(),
                "empty visible_direction_ids must never expand to all directions"
            );
            tx_empty.commit().await?;
        }

        // 9. Rollback/compatibility check: legacy `begin_read_tx` and new `begin_verified_read`
        //    produce identical scope bindings and visibility on the same input, and committed
        //    effects remain readable via the compatible adapter.
        {
            let mut tx_legacy = begin_read_tx(&pool, owner_a_scope.prologue_ctx()).await?;
            let legacy_org: String = sqlx::query_scalar("SELECT axioma.current_org_id()")
                .fetch_one(tx_legacy.conn())
                .await?;
            let legacy_rows: Vec<String> =
                sqlx::query_scalar("SELECT id FROM public.i5_primary_docs ORDER BY id")
                    .fetch_all(tx_legacy.conn())
                    .await?;
            tx_legacy.commit().await?;

            let mut tx_new =
                TenantTx::begin_verified_read(&pool, &owner_a_scope, MAX_OLTP_STATEMENT_TIMEOUT_MS)
                    .await?;
            let new_org: String = sqlx::query_scalar("SELECT axioma.current_org_id()")
                .fetch_one(tx_new.conn())
                .await?;
            let new_rows: Vec<String> =
                sqlx::query_scalar("SELECT id FROM public.i5_primary_docs ORDER BY id")
                    .fetch_all(tx_new.conn())
                    .await?;
            tx_new.commit().await?;

            assert_eq!(legacy_org, new_org);
            assert_eq!(legacy_rows, new_rows);
            assert_eq!(
                legacy_rows,
                vec![
                    "doc_a_chief_posted".to_owned(),
                    "doc_a_retry_ok".to_owned(),
                    "doc_a_summary".to_owned(),
                ]
            );
        }

        pool.close().await;
        admin_pool.close().await;
        Ok(())
    }
}
