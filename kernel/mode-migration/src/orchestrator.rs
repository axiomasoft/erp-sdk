//! Product-agnostic Online `ModeMigration` orchestrator & cutover budget controller
//! bridging [`erp_sdk_store_pg`] and [`erp_sdk_store_sqlite`] via [`MigrationTableCatalog`]
//! and [`PostCutoverVerifier`].

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Instant;

use erp_sdk_store_pg::{PgPool, PgStoreError};
use erp_sdk_store_sqlite::migration_cdc::verify_sqlite_foreign_keys;
use erp_sdk_store_sqlite::standalone_db_opener::{
    DeviceProfile, SyncProfile, open_hardened_connection_unlocked_with_hook,
};
use serde_json::Value;
use zeroize::Zeroizing;

use crate::catalog::{MigrationTableCatalog, PostCutoverCheck, PostCutoverVerifier};
use crate::digest_verifier::{TableMerkleVerifier, precompute_table_buckets};

/// Maximum tail lag rows allowed before entering the 4 s write-fenced cutover (`< 500`).
pub const CATCHUP_TAIL_MAX_ROWS: i64 = 500;
/// `3800 ms` soft abort deadline inside the 4 s cutover fence.
pub const CUTOVER_SOFT_ABORT_MS: u64 = 3_800;
/// `1500 ms` advisory lock wait timeout inside freeze.
pub const CUTOVER_LOCK_TIMEOUT_MS: i64 = 1_500;
/// `3500 ms` per-statement cap inside freeze.
pub const CUTOVER_STATEMENT_TIMEOUT_MS: i64 = 3_500;
/// `5000 ms` independent hard watchdog deadline.
pub const CUTOVER_HARD_WATCHDOG_MS: u64 = 5_000;

/// All five online migration directions supported across Cloud PG and Standalone/On-Prem SQLite.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MigrationDirection {
    /// Shared PG pod -> dedicated PG pod.
    SharedToDedicated,
    /// Dedicated PG pod -> shared PG pod.
    DedicatedToShared,
    /// PG cloud pod -> On-Prem SQLite WAL appliance.
    CloudToOnprem,
    /// On-Prem SQLite WAL appliance -> PG cloud pod.
    OnpremToCloud,
    /// Standalone desktop SQLite WAL -> PG cloud pod.
    StandaloneToCloud,
}

impl MigrationDirection {
    /// Canonical string representation for control-plane migration jobs.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::SharedToDedicated => "SHARED_TO_DEDICATED",
            Self::DedicatedToShared => "DEDICATED_TO_SHARED",
            Self::CloudToOnprem => "CLOUD_TO_ONPREM",
            Self::OnpremToCloud => "ONPREM_TO_CLOUD",
            Self::StandaloneToCloud => "STANDALONE_TO_CLOUD",
        }
    }
}

/// Physical database endpoint participating in a mode migration.
#[derive(Clone)]
pub enum MigrationEndpoint {
    /// PostgreSQL data-plane pool endpoint.
    Postgres {
        /// Primary RW pool.
        pool: PgPool,
        /// Pod identifier.
        pod_id: String,
        /// Database name.
        db_name: String,
    },
    /// Local SQLite3MC (`sqlite3mc 2.7.1`) WAL file endpoint.
    Sqlite {
        /// Path to the SQLite database file.
        db_path: PathBuf,
        /// Optional 32-byte ChaCha20-Poly1305 DEK (`None` for unencrypted test fixtures).
        dek: Option<Zeroizing<[u8; 32]>>,
    },
}

/// Consistent snapshot exported across all tables in [`MigrationTableCatalog::table_dag`].
#[derive(Debug, Clone)]
pub struct SnapshotPackage {
    /// Organization ID.
    pub org_id: String,
    /// Snapshot boundary CDC sequences covered by this snapshot.
    pub covered_cdc_seqs: BTreeSet<i64>,
    /// Table rows in DAG order with stringified integers.
    pub table_rows: Vec<(String, Vec<Value>)>,
    /// Precomputed two-phase ULID-bucket Merkle verifiers per table.
    pub verifiers: BTreeMap<String, TableMerkleVerifier>,
}

/// Final cutover verdict.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CutoverOutcome {
    /// Cutover committed atomically with matching table Merkle roots and post-cutover invariants.
    Succeeded {
        /// New monotonically incremented placement epoch.
        new_epoch: i64,
        /// Total freeze duration in milliseconds (`<= 4000 ms`).
        cutover_ms: u64,
    },
    /// Cutover aborted cleanly and rolled back without data loss.
    AbortedRolledBack {
        /// Human-readable abort reason.
        reason: String,
        /// Elapsed milliseconds prior to abort.
        elapsed_ms: u64,
    },
}

/// Deterministic fault injection hooks for cutover/recovery verification.
#[derive(Debug, Default, Clone)]
pub struct FaultInjectionHooks {
    /// Simulated extra delay in milliseconds injected before verifying Merkle roots.
    pub inject_cutover_delay_ms: u64,
    /// When `true`, forces a simulated Merkle root mismatch abort before commit.
    pub force_merkle_mismatch: bool,
}

/// Summary report emitted after [`OnlineModeMigrationOrchestrator`] completes a verification or run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MigrationReport {
    /// Job identifier (`job_...`).
    pub job_id: String,
    /// Organization ID.
    pub org_id: String,
    /// Direction executed.
    pub direction: MigrationDirection,
    /// Final cutover verdict.
    pub outcome: CutoverOutcome,
    /// Snapshot boundary CDC sequence count deduplicated before catchup.
    pub boundary_cdc_seqs: usize,
    /// Total CDC rows replayed across catchup + cutover.
    pub cdc_rows_replayed: usize,
    /// Result of product-supplied [`PostCutoverVerifier`].
    pub post_cutover_check: PostCutoverCheck,
}

/// Computes remaining milliseconds before `budget_ms` expires.
#[must_use]
pub fn remaining_budget_ms(started_at: Instant, budget_ms: u64) -> u64 {
    let elapsed = u64::try_from(started_at.elapsed().as_millis()).unwrap_or(u64::MAX);
    budget_ms.saturating_sub(elapsed)
}

/// Computes the capped per-statement timeout inside the cutover freeze window.
#[must_use]
pub fn statement_cap_ms(started_at: Instant, soft_abort_ms: u64) -> i64 {
    let rem = remaining_budget_ms(started_at, soft_abort_ms);
    let cap = u64::try_from(CUTOVER_STATEMENT_TIMEOUT_MS).unwrap_or(3_500);
    i64::try_from(rem.min(cap).max(1)).unwrap_or(1)
}

/// Checks whether the monotonic cutover clock reached `soft_abort_ms`.
pub fn check_cutover_deadline(started_at: Instant, soft_abort_ms: u64) -> Result<(), PgStoreError> {
    let elapsed = u64::try_from(started_at.elapsed().as_millis()).unwrap_or(u64::MAX);
    if elapsed >= soft_abort_ms {
        return Err(PgStoreError::CutoverAborted(format!(
            "cutover deadline reached: elapsed={elapsed}ms >= {soft_abort_ms}ms"
        )));
    }
    Ok(())
}

/// Product-agnostic orchestrator isolating [`erp_sdk_store_pg`] and [`erp_sdk_store_sqlite`] behind
/// [`MigrationTableCatalog`] and [`PostCutoverVerifier`] SPIs.
pub struct OnlineModeMigrationOrchestrator {
    catalog: Arc<dyn MigrationTableCatalog>,
    verifier: Arc<dyn PostCutoverVerifier>,
    soft_abort_ms: u64,
}

impl OnlineModeMigrationOrchestrator {
    /// Creates an orchestrator with explicit [`MigrationTableCatalog`] and [`PostCutoverVerifier`].
    #[must_use]
    pub fn new(
        catalog: Arc<dyn MigrationTableCatalog>,
        verifier: Arc<dyn PostCutoverVerifier>,
    ) -> Self {
        Self {
            catalog,
            verifier,
            soft_abort_ms: CUTOVER_SOFT_ABORT_MS,
        }
    }

    /// Overrides the cutover soft-abort deadline in milliseconds.
    #[must_use]
    pub const fn with_soft_abort_ms(mut self, soft_abort_ms: u64) -> Self {
        self.soft_abort_ms = soft_abort_ms;
        self
    }

    /// Returns the configured [`MigrationTableCatalog`].
    #[must_use]
    pub fn catalog(&self) -> &dyn MigrationTableCatalog {
        self.catalog.as_ref()
    }

    /// Returns the configured [`PostCutoverVerifier`].
    #[must_use]
    pub fn verifier(&self) -> &dyn PostCutoverVerifier {
        self.verifier.as_ref()
    }

    /// Builds a verified [`SnapshotPackage`] from raw stringified rows for every table in the DAG.
    pub fn build_snapshot_package(
        &self,
        org_id: impl Into<String>,
        covered_cdc_seqs: BTreeSet<i64>,
        table_rows: Vec<(String, Vec<Value>)>,
    ) -> Result<SnapshotPackage, PgStoreError> {
        let mut verifiers = BTreeMap::new();
        for (table, rows) in &table_rows {
            let v = precompute_table_buckets(self.catalog.as_ref(), table, rows)
                .map_err(PgStoreError::Backend)?;
            verifiers.insert(table.clone(), v);
        }
        Ok(SnapshotPackage {
            org_id: org_id.into(),
            covered_cdc_seqs,
            table_rows,
            verifiers,
        })
    }

    /// Verifies exact table-by-table Merkle root parity across source and target verifiers
    /// within the configured cutover deadline.
    pub fn verify_cutover_merkle_parity(
        &self,
        started_at: Instant,
        source: &BTreeMap<String, TableMerkleVerifier>,
        target: &BTreeMap<String, TableMerkleVerifier>,
        hooks: &FaultInjectionHooks,
    ) -> Result<(), PgStoreError> {
        check_cutover_deadline(started_at, self.soft_abort_ms)?;
        if hooks.force_merkle_mismatch {
            return Err(PgStoreError::CutoverAborted(
                "injected Merkle root mismatch fault".to_owned(),
            ));
        }
        for table in self.catalog.table_dag() {
            let src_root = source
                .get(&table)
                .map_or([0u8; 32], TableMerkleVerifier::root_blake3);
            let dst_root = target
                .get(&table)
                .map_or([0u8; 32], TableMerkleVerifier::root_blake3);
            if src_root != dst_root {
                return Err(PgStoreError::CutoverAborted(format!(
                    "Merkle root mismatch on table `{table}`"
                )));
            }
        }
        Ok(())
    }

    /// Runs SQLite FK integrity check plus the product [`PostCutoverVerifier`] on a SQLite target.
    pub fn verify_sqlite_target(
        &self,
        db_path: &std::path::Path,
        dek: Option<&Zeroizing<[u8; 32]>>,
        org_id: &str,
    ) -> Result<PostCutoverCheck, PgStoreError> {
        let conn = match dek {
            Some(key) => open_hardened_connection_unlocked_with_hook(
                db_path,
                key,
                true,
                SyncProfile::Normal,
                DeviceProfile::Desktop,
                |_| Ok(()),
            )
            .map_err(|e| PgStoreError::Backend(e.to_string()))?,
            None => erp_sdk_store_sqlite::rusqlite::Connection::open(db_path)
                .map_err(|e| PgStoreError::Backend(e.to_string()))?,
        };
        verify_sqlite_foreign_keys(&conn).map_err(PgStoreError::CutoverAborted)?;
        self.verifier
            .verify_sqlite(&conn, org_id)
            .map_err(PgStoreError::CutoverAborted)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::{AxiomaBaselineMigrationCatalog, NoopPostCutoverVerifier};
    use crate::digest_verifier::stringify_row_numbers;

    #[test]
    fn orchestrator_verifies_merkle_parity_and_sqlite_fk_target()
    -> Result<(), Box<dyn std::error::Error>> {
        let catalog = Arc::new(AxiomaBaselineMigrationCatalog::new());
        let verifier = Arc::new(NoopPostCutoverVerifier);
        let orch = OnlineModeMigrationOrchestrator::new(catalog, verifier);

        let rows = vec![(
            "core_organization".to_owned(),
            vec![stringify_row_numbers(serde_json::json!({
                "id": "org_01J00000000000000000000001",
                "name": "Demo Org"
            }))],
        )];
        let snap = orch.build_snapshot_package(
            "org_01J00000000000000000000001",
            BTreeSet::from([1, 2]),
            rows,
        )?;
        let started = Instant::now();
        orch.verify_cutover_merkle_parity(
            started,
            &snap.verifiers,
            &snap.verifiers,
            &FaultInjectionHooks::default(),
        )?;
        assert!(
            orch.verify_cutover_merkle_parity(
                started,
                &snap.verifiers,
                &snap.verifiers,
                &FaultInjectionHooks {
                    inject_cutover_delay_ms: 0,
                    force_merkle_mismatch: true,
                },
            )
            .is_err()
        );

        let dir = tempfile::tempdir()?;
        let db = dir.path().join("target.db");
        let conn = erp_sdk_store_sqlite::rusqlite::Connection::open(&db)?;
        conn.execute_batch(
            "PRAGMA foreign_keys = ON;
             CREATE TABLE p (id TEXT PRIMARY KEY) STRICT;
             CREATE TABLE c (id TEXT PRIMARY KEY, p_id TEXT NOT NULL REFERENCES p(id)) STRICT;
             INSERT INTO p VALUES ('p1');
             INSERT INTO c VALUES ('c1', 'p1');",
        )?;
        drop(conn);
        let check = orch.verify_sqlite_target(&db, None, "org_01J00000000000000000000001")?;
        assert_eq!(check.verifier_name, "noop");
        Ok(())
    }
}
