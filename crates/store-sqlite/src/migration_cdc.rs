//! SQLite `STRICT` CDC capture/replay, `T07` chunked snapshot export/import (`<= 500` rows),
//! `PRAGMA foreign_key_check`, `Cloud-Offline` `409` matrix, and `sync_conflict_archive` helpers.

mod admission;
pub use admission::enable_sqlite_cdc_capture_drained;
pub use admission::promote_sqlite_local_epoch;
pub use admission::seed_sqlite_org_authority_and_epoch;
pub use admission::set_sqlite_effect_admission;
pub use admission::set_sqlite_write_fence;
mod snapshot;
pub use snapshot::SQLITE_SNAPSHOT_BOUNDARY_VERSION;
pub use snapshot::SqliteSnapshotError;
pub use snapshot::SqliteSnapshotManifest;
pub use snapshot::SqliteSnapshotStatus;
pub use snapshot::SqliteSnapshotWithBoundary;
pub use snapshot::SqliteVerifiedSnapshot;
pub use snapshot::baseline_table_dependencies;
pub use snapshot::canonical_json_columns;
pub use snapshot::export_sqlite_snapshot_with_boundary;
pub use snapshot::export_sqlite_snapshot_with_manifest;
pub use snapshot::export_sqlite_snapshot_with_manifest_and_deps;
pub use snapshot::export_sqlite_snapshot_with_sync_seq;
pub use snapshot::read_sqlite_table_bucket_rows;
pub use snapshot::read_sqlite_table_canonical_rows;
pub use snapshot::validate_snapshot_manifest;

use std::collections::{BTreeSet, HashSet};

use erp_sdk_core::ProblemDetails;
pub use erp_sdk_ports::OfflineSyncOperation;
use erp_sdk_schema_gen::{LogicalType, compose_axioma_baseline_specs};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Map, Value};

/// Maximum CDC / export batch size (`T07 <= 500` rows).
pub const SQLITE_MIGRATION_MAX_BATCH_ROWS: usize = 500;

/// Row read from `sys_migration_cdc_log`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SqliteCdcRecord {
    /// Monotonic SQLite `INTEGER PRIMARY KEY` sequence (0 `AUTOINCREMENT`).
    pub cdc_seq: i64,
    /// Organization ID.
    pub org_id: String,
    /// Table name.
    pub table_name: String,
    /// `'I'`, `'U'`, or `'D'`.
    pub op_kind: String,
    /// Primary key JSON object.
    pub pk_tuple_jcs: String,
    /// New row image JSON (stringified `i64`s).
    pub row_payload_jcs: Option<String>,
    /// Old row image JSON (stringified `i64`s).
    pub old_row_payload_jcs: Option<String>,
    /// Capture timestamp (UTC ms).
    pub recorded_at: i64,
}

/// Polls unapplied CDC entries `WHERE applied_at IS NULL ORDER BY cdc_seq ASC LIMIT <= 500`.
pub fn poll_sqlite_cdc_unapplied(
    conn: &Connection,
    org_id: &str,
    limit: usize,
) -> Result<Vec<SqliteCdcRecord>, String> {
    let capped = limit.clamp(1, SQLITE_MIGRATION_MAX_BATCH_ROWS) as i64;
    let mut stmt = conn
        .prepare(
            "SELECT cdc_seq, org_id, table_name, op_kind, pk_tuple_jcs, row_payload_jcs, old_row_payload_jcs, recorded_at
             FROM sys_migration_cdc_log
             WHERE org_id = ?1 AND applied_at IS NULL
             ORDER BY cdc_seq ASC
             LIMIT ?2",
        )
        .map_err(|e| e.to_string())?;
    let rows = stmt
        .query_map(params![org_id, capped], |r| {
            Ok(SqliteCdcRecord {
                cdc_seq: r.get(0)?,
                org_id: r.get(1)?,
                table_name: r.get(2)?,
                op_kind: r.get(3)?,
                pk_tuple_jcs: r.get(4)?,
                row_payload_jcs: r.get(5)?,
                old_row_payload_jcs: r.get(6)?,
                recorded_at: r.get(7)?,
            })
        })
        .map_err(|e| e.to_string())?;
    let mut out = Vec::new();
    for item in rows {
        out.push(item.map_err(|e| e.to_string())?);
    }
    Ok(out)
}

/// Counts unapplied CDC rows (`applied_at IS NULL`) for `org_id`.
pub fn count_sqlite_cdc_lag(conn: &Connection, org_id: &str) -> Result<i64, String> {
    conn.query_row(
        "SELECT COUNT(*) FROM sys_migration_cdc_log WHERE org_id = ?1 AND applied_at IS NULL",
        params![org_id],
        |r| r.get(0),
    )
    .map_err(|e| e.to_string())
}

/// Acknowledges `cdc_seqs` on SQLite source ONLY where `applied_at IS NULL`, returning the exact
/// rows newly acknowledged so source XOR digest advances strictly once per `cdc_seq`.
pub fn ack_sqlite_cdc_batch(
    conn: &Connection,
    org_id: &str,
    cdc_seqs: &[i64],
    now_ms: i64,
) -> Result<Vec<SqliteCdcRecord>, String> {
    if cdc_seqs.is_empty() {
        return Ok(Vec::new());
    }
    conn.execute_batch("BEGIN IMMEDIATE;")
        .map_err(|e| e.to_string())?;
    let mut newly_acked = Vec::new();
    let res = (|| -> Result<(), String> {
        let mut stmt = conn
            .prepare(
                "UPDATE sys_migration_cdc_log
                 SET applied_at = ?3
                 WHERE org_id = ?1 AND cdc_seq = ?2 AND applied_at IS NULL
                 RETURNING cdc_seq, org_id, table_name, op_kind, pk_tuple_jcs, row_payload_jcs, old_row_payload_jcs, recorded_at",
            )
            .map_err(|e| e.to_string())?;
        for &seq in cdc_seqs {
            if let Some(rec) = stmt
                .query_row(params![org_id, seq, now_ms], |r| {
                    Ok(SqliteCdcRecord {
                        cdc_seq: r.get(0)?,
                        org_id: r.get(1)?,
                        table_name: r.get(2)?,
                        op_kind: r.get(3)?,
                        pk_tuple_jcs: r.get(4)?,
                        row_payload_jcs: r.get(5)?,
                        old_row_payload_jcs: r.get(6)?,
                        recorded_at: r.get(7)?,
                    })
                })
                .optional()
                .map_err(|e| e.to_string())?
            {
                newly_acked.push(rec);
            }
        }
        Ok(())
    })();
    match res {
        Ok(()) => {
            conn.execute_batch("COMMIT;").map_err(|e| e.to_string())?;
            Ok(newly_acked)
        }
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK;");
            Err(e)
        }
    }
}

/// Runs `PRAGMA foreign_key_check;` on SQLite and fails closed on any referential integrity violation.
pub fn verify_sqlite_foreign_keys(conn: &Connection) -> Result<(), String> {
    let mut stmt = conn
        .prepare("PRAGMA foreign_key_check;")
        .map_err(|e| e.to_string())?;
    let violations: Vec<(String, i64, String, i64)> = stmt
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
        .map_err(|e| e.to_string())?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| e.to_string())?;
    if !violations.is_empty() {
        return Err(format!("SQLite foreign_key_check failed: {violations:?}"));
    }
    Ok(())
}

/// Enforces the `Cloud-Offline` (`sync_cursor.mode = 'CLOUD_REPLICA'`) admissibility matrix (`Material #23 §3.1`),
/// returning `409 axioma.sync.offline_authority_required` without mutating any local registers.
pub fn assert_sqlite_sync_operation_allowed(
    conn: &Connection,
    org_id: &str,
    op: OfflineSyncOperation,
) -> Result<(), ProblemDetails> {
    let mode: Option<String> = conn
        .query_row(
            "SELECT mode FROM sync_cursor WHERE org_id = ?1",
            params![org_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| {
            ProblemDetails::from_code(
                "axioma.infra.upstream_unavailable",
                format!("failed to read sync_cursor: {e}"),
            )
        })?;

    let active_mode = mode.as_deref().unwrap_or("READ_ONLY_FENCED");
    if active_mode == "READ_ONLY_FENCED" {
        return Err(ProblemDetails::from_code(
            "axioma.sys.fenced_reconciliation",
            "local instance is READ_ONLY_FENCED",
        ));
    }
    if active_mode == "CLOUD_REPLICA"
        && matches!(
            op,
            OfflineSyncOperation::FiscalNumbering
                | OfflineSyncOperation::PostDocument
                | OfflineSyncOperation::ReverseEntry
                | OfflineSyncOperation::ClosePeriod
        )
    {
        return Err(ProblemDetails::from_code(
            "axioma.sync.offline_authority_required",
            format!(
                "operation {op:?} requires Cloud-Online server authority (forbidden in CLOUD_REPLICA)"
            ),
        ));
    }
    Ok(())
}

/// Archives a draft conflict into `sync_conflict_archive` without LWW overwrite (`Material #23 §3.1`).
#[allow(clippy::too_many_arguments)]
pub fn archive_sync_conflict(
    conn: &Connection,
    org_id: &str,
    conflict_id: &str,
    idempotency_key: &str,
    target_entity_id: &str,
    local_draft_jcs: &str,
    server_authoritative_jcs: &str,
    forked_draft_id: Option<&str>,
    detected_at_ms: i64,
) -> Result<(), String> {
    conn.execute(
        "INSERT INTO sync_conflict_archive (
             org_id, conflict_id, idempotency_key, target_entity_id,
             local_draft_jcs, server_authoritative_jcs, forked_draft_id, resolved, detected_at_ms
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0, ?8)",
        params![
            org_id,
            conflict_id,
            idempotency_key,
            target_entity_id,
            local_draft_jcs,
            server_authoritative_jcs,
            forked_draft_id,
            detected_at_ms
        ],
    )
    .map_err(|e| format!("archive_sync_conflict failed: {e}"))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn offline_sync_operation_policy_blocks_authority_ops_in_cloud_replica() -> Result<(), String> {
        let conn = Connection::open_in_memory().map_err(|e| e.to_string())?;
        conn.execute_batch(
            "CREATE TABLE sync_cursor (org_id TEXT PRIMARY KEY, mode TEXT NOT NULL) STRICT;
             INSERT INTO sync_cursor (org_id, mode) VALUES ('org_01J00000000000000000000991', 'CLOUD_REPLICA');",
        )
        .map_err(|e| e.to_string())?;
        let org = "org_01J00000000000000000000991";
        assert!(
            assert_sqlite_sync_operation_allowed(&conn, org, OfflineSyncOperation::UpsertDraft)
                .is_ok()
        );
        assert!(
            assert_sqlite_sync_operation_allowed(&conn, org, OfflineSyncOperation::PostDocument)
                .is_err()
        );
        assert!(
            assert_sqlite_sync_operation_allowed(&conn, org, OfflineSyncOperation::ClosePeriod)
                .is_err()
        );
        Ok(())
    }
}
