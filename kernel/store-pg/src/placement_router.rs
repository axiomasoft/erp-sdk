//! Generic PostgreSQL 19 / `Pg18Compat` `PlacementRouter`: L1 route hint cache
//! (`placement_epoch`), fenced write execution (`SQLSTATE 55000 AXIOMA_PLACEMENT_FENCED` rollback,
//! invalidate, reload, and bounded retry), post-commit WAL LSN watermark tracking (fail-closed on
//! LSN capture errors), and PG 19 `WAIT FOR LSN` (`MODE 'standby_replay'`) with transparent
//! primary fallback.
//!
//! Strictly PostgreSQL-only (`0 rusqlite`, `0 axioma-store-sqlite`); product control planes plug
//! in via [`PlacementLookupPort`].

mod standby;
use standby::lsn_to_u64;
pub use standby::{acquire_consistent_ro_or_primary, normalize_pg19_wal_lsn, parse_valid_pg_lsn};

use std::collections::HashMap;
use std::sync::{Arc, RwLock};

use erp_sdk_ports::BoxFuture;
use sqlx::PgPool;

use crate::pool_factory::PgStoreError;
use crate::tenant_tx::{
    TenantPrologueCtx, TenantTx, begin_read_tx_on_conn, begin_write_tx, capture_post_commit_wal_lsn,
};
use crate::token_bucket::PerOrgTokenBucket;

/// Default OLTP read-after-write `WAIT FOR LSN` timeout (`500 ms`).
pub const DEFAULT_WAIT_FOR_LSN_TIMEOUT_MS: u32 = 500;

/// Data-plane pod isolation tier.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum PodTierKind {
    /// Multi-tenant shared PostgreSQL pod (`Paired FORCE RLS` + per-org token bucket).
    SharedPod,
    /// Dedicated single-account PostgreSQL database.
    DedicatedDb,
    /// Standalone edge/desktop SQLite pod (handled outside PG kernel via `axioma-mode-migration`).
    StandaloneSqlite,
}

/// Placement freeze state mirrored from control plane.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PlacementFreezeState {
    /// Normal active read-write placement.
    Active,
    /// Write-fenced during cutover migration.
    MigratingFenced,
    /// Evacuated to another pod.
    Evacuated,
    /// Archived read-only.
    Archived,
}

impl PlacementFreezeState {
    /// Parses SQL `freeze_state` string.
    pub fn from_sql_str(s: &str) -> Result<Self, PgStoreError> {
        match s {
            "ACTIVE" => Ok(Self::Active),
            "MIGRATING_FENCED" => Ok(Self::MigratingFenced),
            "EVACUATED" => Ok(Self::Evacuated),
            "ARCHIVED" => Ok(Self::Archived),
            other => Err(PgStoreError::Backend(format!(
                "unknown placement freeze_state `{other}`"
            ))),
        }
    }
}

/// Resolved organization PostgreSQL data-plane route cached in L1.
#[derive(Debug, Clone)]
pub struct PodRoute {
    /// Organization ID (`org_...`).
    pub org_id: String,
    /// Assigned pod ID.
    pub pod_id: String,
    /// Pod tier (`SharedPod` vs `DedicatedDb`).
    pub tier_kind: PodTierKind,
    /// Database name on the pod.
    pub db_name: String,
    /// Cached placement epoch hint.
    pub placement_epoch: i64,
    /// Cached freeze state.
    pub freeze_state: PlacementFreezeState,
    /// Primary RW pool.
    pub rw_pool: PgPool,
    /// Dedicated RO standby pool (for top-level `WAIT FOR LSN`).
    pub ro_pool: PgPool,
}

/// Which physical endpoint served a consistent read request.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadRouteTarget {
    /// Served from standby replica after `WAIT FOR LSN` returned `'success'`.
    StandbyReplica,
    /// Served from primary RW endpoint after standby `timeout`, `not in recovery`, or error.
    PrimaryFallback,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum OrgWatermark {
    Lsn(String),
    ForcePrimary,
}

/// Control-plane placement lookup SPI injected into [`PlacementRouter`].
pub trait PlacementLookupPort: Send + Sync {
    /// Resolves the live PostgreSQL [`PodRoute`] for `org_id`.
    fn lookup_pod_route<'a>(
        &'a self,
        org_id: &'a str,
    ) -> BoxFuture<'a, Result<PodRoute, PgStoreError>>;
}

/// L1-cached PostgreSQL placement router with fenced write retry, per-org token bucket, and
/// fail-closed post-commit WAL LSN read-after-write routing.
pub struct PlacementRouter {
    lookup: Arc<dyn PlacementLookupPort>,
    routes: RwLock<HashMap<String, PodRoute>>,
    watermarks: RwLock<HashMap<String, OrgWatermark>>,
    token_bucket: Arc<PerOrgTokenBucket>,
    wait_for_lsn_timeout_ms: u32,
}

impl PlacementRouter {
    /// Constructs a new [`PlacementRouter`] backed by `lookup` and `token_bucket`.
    #[must_use]
    pub fn new(lookup: Arc<dyn PlacementLookupPort>, token_bucket: Arc<PerOrgTokenBucket>) -> Self {
        Self {
            lookup,
            routes: RwLock::new(HashMap::new()),
            watermarks: RwLock::new(HashMap::new()),
            token_bucket,
            wait_for_lsn_timeout_ms: DEFAULT_WAIT_FOR_LSN_TIMEOUT_MS,
        }
    }

    /// Overrides the `WAIT FOR LSN` standby timeout in milliseconds.
    #[must_use]
    pub const fn with_wait_for_lsn_timeout_ms(mut self, timeout_ms: u32) -> Self {
        self.wait_for_lsn_timeout_ms = timeout_ms;
        self
    }

    /// Resolves `org_id`'s route from the L1 cache or reloads it from [`PlacementLookupPort`].
    pub async fn resolve_route(&self, org_id: &str) -> Result<PodRoute, PgStoreError> {
        if let Ok(guard) = self.routes.read()
            && let Some(cached) = guard.get(org_id)
        {
            return Ok(cached.clone());
        }
        self.reload_route(org_id).await
    }

    /// Invalidates the L1 route cache entry for `org_id`.
    pub fn invalidate_route(&self, org_id: &str) {
        if let Ok(mut guard) = self.routes.write() {
            guard.remove(org_id);
        }
    }

    /// Forces a fresh lookup from [`PlacementLookupPort`] and updates the L1 cache.
    pub async fn reload_route(&self, org_id: &str) -> Result<PodRoute, PgStoreError> {
        let route = self.lookup.lookup_pod_route(org_id).await?;
        if let Ok(mut guard) = self.routes.write() {
            guard.insert(org_id.to_owned(), route.clone());
        }
        Ok(route)
    }

    /// Records a post-commit WAL LSN watermark for `org_id` (monotonic).
    pub fn record_commit_lsn(&self, org_id: &str, lsn: Option<&str>) {
        if let Ok(mut guard) = self.watermarks.write() {
            match lsn.and_then(normalize_pg19_wal_lsn) {
                Some(norm) => {
                    let advance = match guard.get(org_id) {
                        Some(OrgWatermark::Lsn(prev)) => {
                            lsn_to_u64(&norm).unwrap_or(0) >= lsn_to_u64(prev).unwrap_or(0)
                        }
                        _ => true,
                    };
                    if advance {
                        guard.insert(org_id.to_owned(), OrgWatermark::Lsn(norm));
                    }
                }
                None => {
                    guard.insert(org_id.to_owned(), OrgWatermark::ForcePrimary);
                }
            }
        }
    }

    /// Returns the last recorded normalized WAL LSN for `org_id`, or `None` if forced to primary
    /// or not yet written in this router instance.
    #[must_use]
    pub fn watermark_lsn(&self, org_id: &str) -> Option<String> {
        self.watermarks
            .read()
            .ok()
            .and_then(|g| match g.get(org_id) {
                Some(OrgWatermark::Lsn(lsn)) => Some(lsn.clone()),
                _ => None,
            })
    }

    /// Executes a fenced PostgreSQL write closure with per-org token bucket admission,
    /// automatic single-retry on `PlacementFenced` (invalidate + reload), and fail-closed WAL LSN
    /// watermark recording after commit.
    pub async fn execute_fenced_write<T, F>(
        &self,
        ctx: &TenantPrologueCtx,
        mut op: F,
    ) -> Result<T, PgStoreError>
    where
        F: for<'a> FnMut(&'a mut TenantTx<'_>) -> BoxFuture<'a, Result<T, PgStoreError>>,
    {
        for attempt in 0..2 {
            let route = if attempt == 0 {
                self.resolve_route(&ctx.org_id).await?
            } else {
                self.reload_route(&ctx.org_id).await?
            };
            if route.freeze_state != PlacementFreezeState::Active {
                self.invalidate_route(&ctx.org_id);
                return Err(PgStoreError::PlacementFenced(format!(
                    "org `{}` placement freeze_state is {:?}",
                    ctx.org_id, route.freeze_state
                )));
            }
            let _permit = if route.tier_kind == PodTierKind::SharedPod {
                Some(
                    self.token_bucket
                        .acquire_shared_pod_slot(
                            &ctx.org_id,
                            crate::token_bucket::HARD_MAX_WAIT_MS_PER_ORG,
                        )
                        .await?,
                )
            } else {
                None
            };
            let mut tx = match begin_write_tx(&route.rw_pool, ctx).await {
                Ok(tx) => tx,
                Err(PgStoreError::PlacementFenced(_)) if attempt == 0 => {
                    self.invalidate_route(&ctx.org_id);
                    continue;
                }
                Err(err) => return Err(err),
            };
            let result = match op(&mut tx).await {
                Ok(val) => val,
                Err(PgStoreError::PlacementFenced(_)) if attempt == 0 => {
                    let _ = tx.rollback().await;
                    self.invalidate_route(&ctx.org_id);
                    continue;
                }
                Err(err) => {
                    let _ = tx.rollback().await;
                    return Err(err);
                }
            };
            tx.commit().await?;
            let post_lsn = capture_post_commit_wal_lsn(&route.rw_pool).await.ok();
            self.record_commit_lsn(&ctx.org_id, post_lsn.as_deref());
            return Ok(result);
        }
        Err(PgStoreError::PlacementFenced(format!(
            "org `{}` placement remained fenced after reload",
            ctx.org_id
        )))
    }

    /// Executes a read-after-write consistent read using `WAIT FOR LSN` on the standby pool
    /// with transparent primary fallback.
    pub async fn execute_consistent_read<T, F>(
        &self,
        ctx: &TenantPrologueCtx,
        op: F,
    ) -> Result<(T, ReadRouteTarget), PgStoreError>
    where
        F: for<'a> FnOnce(&'a mut TenantTx<'_>) -> BoxFuture<'a, Result<T, PgStoreError>>,
    {
        let route = self.resolve_route(&ctx.org_id).await?;
        let force_primary = self
            .watermarks
            .read()
            .ok()
            .is_some_and(|g| matches!(g.get(&ctx.org_id), Some(OrgWatermark::ForcePrimary)));
        let required_lsn = if force_primary {
            None
        } else {
            self.watermark_lsn(&ctx.org_id)
        };
        let (mut conn, target) = if force_primary {
            let c = route
                .rw_pool
                .acquire()
                .await
                .map_err(|e| PgStoreError::Backend(e.to_string()))?;
            (c, ReadRouteTarget::PrimaryFallback)
        } else {
            acquire_consistent_ro_or_primary(
                &route.ro_pool,
                &route.rw_pool,
                required_lsn.as_deref(),
                self.wait_for_lsn_timeout_ms,
            )
            .await?
        };
        let mut tx = begin_read_tx_on_conn(&mut conn, ctx).await?;
        let out = op(&mut tx).await?;
        tx.commit().await?;
        Ok((out, target))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn freeze_state_and_lsn_validation_enforce_invariants() -> Result<(), Box<dyn std::error::Error>>
    {
        assert_eq!(
            PlacementFreezeState::from_sql_str("ACTIVE")?,
            PlacementFreezeState::Active
        );
        assert_eq!(
            PlacementFreezeState::from_sql_str("MIGRATING_FENCED")?,
            PlacementFreezeState::MigratingFenced
        );
        assert!(PlacementFreezeState::from_sql_str("BOGUS").is_err());

        assert_eq!(
            normalize_pg19_wal_lsn("0/1a2b3c").as_deref(),
            Some("0/1A2B3C")
        );
        assert!(parse_valid_pg_lsn("0/1A2B3C; DROP TABLE x").is_none());
        Ok(())
    }
}
