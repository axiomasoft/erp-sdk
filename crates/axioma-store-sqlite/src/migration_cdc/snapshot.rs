use super::*;
use std::collections::BTreeMap;
use std::sync::OnceLock;

/// Current version of the explicit SQLite snapshot boundary manifest.
pub const SQLITE_SNAPSHOT_BOUNDARY_VERSION: u32 = 1;

/// Exported SQLite consistent snapshot `(covered_cdc_seqs, table_rows)`.
pub type SqliteSnapshotWithBoundary = (BTreeSet<i64>, Vec<(String, Vec<Value>)>);

/// Validity status of an exported or received SQLite snapshot.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SqliteSnapshotStatus {
    /// Snapshot passed manifest, boundary-version, checkpoint, and dependency checks.
    Valid,
    /// Snapshot failed validation or was explicitly marked unusable and must not be imported.
    Unusable,
}

/// Explicit snapshot boundary manifest declaring tables, contract version, and checkpoint cursor.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SqliteSnapshotManifest {
    /// Version of the snapshot boundary contract (`SQLITE_SNAPSHOT_BOUNDARY_VERSION`).
    pub boundary_version: u32,
    /// Expected organization sync checkpoint (`sys_tenant_sync_seq.last_commit_seq`).
    pub checkpoint_seq: i64,
    /// Explicit ordered list of tables included in the snapshot.
    pub tables: Vec<String>,
}

/// Verified snapshot envelope binding manifest metadata, CDC boundary, rows, and usability status.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SqliteVerifiedSnapshot {
    /// Usability status (`Valid` until invalidated via [`Self::mark_unusable`]).
    pub status: SqliteSnapshotStatus,
    /// Explicit manifest validated before and after export.
    pub manifest: SqliteSnapshotManifest,
    /// Exact `cdc_seq` set visible inside the same WAL snapshot.
    pub covered_cdc_seqs: BTreeSet<i64>,
    /// Canonical table rows in manifest order.
    pub table_rows: Vec<(String, Vec<Value>)>,
    /// Diagnostic reason recorded when [`Self::status`] is [`SqliteSnapshotStatus::Unusable`].
    pub failure_reason: Option<String>,
}

impl SqliteVerifiedSnapshot {
    /// Marks this snapshot as unusable so subsequent import checks reject it.
    pub fn mark_unusable(&mut self, reason: impl Into<String>) {
        self.status = SqliteSnapshotStatus::Unusable;
        self.failure_reason = Some(reason.into());
    }

    /// Validates that this snapshot is usable, matches its manifest, and covers `required_tables`
    /// plus all schema and extra dependencies before import begins.
    pub fn verify_for_import(
        &self,
        required_tables: &[&str],
        extra_dependencies: &[(&str, &str)],
    ) -> Result<(), SqliteSnapshotError> {
        if self.status != SqliteSnapshotStatus::Valid {
            return Err(SqliteSnapshotError::Unusable {
                reason: self
                    .failure_reason
                    .clone()
                    .unwrap_or_else(|| "snapshot marked unusable".to_owned()),
            });
        }
        validate_snapshot_manifest(&self.manifest, extra_dependencies)?;
        let manifest_set: HashSet<&str> = self.manifest.tables.iter().map(String::as_str).collect();
        let row_names: Vec<&str> = self
            .table_rows
            .iter()
            .map(|(name, _)| name.as_str())
            .collect();
        let row_set: HashSet<&str> = row_names.iter().copied().collect();

        for required in required_tables {
            if !manifest_set.contains(required) || !row_set.contains(required) {
                return Err(SqliteSnapshotError::MissingDependency {
                    table: "<profile>".to_owned(),
                    missing_dependency: (*required).to_owned(),
                });
            }
        }
        for table in &self.manifest.tables {
            if !row_set.contains(table.as_str()) {
                return Err(SqliteSnapshotError::MissingDependency {
                    table: "<manifest>".to_owned(),
                    missing_dependency: table.clone(),
                });
            }
        }
        let expected_names: Vec<&str> = self.manifest.tables.iter().map(String::as_str).collect();
        if row_names != expected_names {
            return Err(SqliteSnapshotError::Storage {
                detail: "snapshot table_rows order/set does not match manifest".to_owned(),
            });
        }
        Ok(())
    }
}

/// Errors returned when a snapshot manifest or export fails pre-import integrity checks.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum SqliteSnapshotError {
    /// Manifest requested an unsupported boundary contract version.
    #[error("unsupported snapshot boundary version {got} (expected {expected})")]
    UnsupportedBoundaryVersion {
        /// Expected version constant.
        expected: u32,
        /// Supplied version number.
        got: u32,
    },
    /// Manifest supplied a negative checkpoint sequence.
    #[error("invalid snapshot checkpoint sequence {checkpoint_seq}: must be >= 0")]
    InvalidCheckpoint {
        /// Invalid checkpoint value.
        checkpoint_seq: i64,
    },
    /// Manifest listed the same table more than once.
    #[error("duplicate table `{table}` in snapshot manifest")]
    DuplicateTable {
        /// Repeated table name.
        table: String,
    },
    /// Manifest requested a table unsupported by the SQLite baseline snapshot reader.
    #[error("unsupported SQLite migration table `{table}`")]
    UnsupportedTable {
        /// Unsupported table name.
        table: String,
    },
    /// A required parent/profile table is absent from the snapshot manifest or payload.
    #[error(
        "incomplete snapshot manifest: table `{table}` requires missing dependency `{missing_dependency}`"
    )]
    MissingDependency {
        /// Table or logical profile declaring the dependency.
        table: String,
        /// Exact missing dependency table name.
        missing_dependency: String,
    },
    /// Observed database checkpoint did not match the manifest checkpoint in the same snapshot.
    #[error("snapshot checkpoint mismatch: expected {expected}, observed {observed}")]
    CheckpointMismatch {
        /// Expected checkpoint declared in manifest.
        expected: i64,
        /// Observed checkpoint read from `sys_tenant_sync_seq`.
        observed: i64,
    },
    /// Snapshot was previously marked unusable and cannot be imported.
    #[error("snapshot is unusable: {reason}")]
    Unusable {
        /// Diagnostic failure reason.
        reason: String,
    },
    /// Underlying SQLite read or consistency failure.
    #[error("snapshot export failed: {detail}")]
    Storage {
        /// Error detail.
        detail: String,
    },
}

impl SqliteSnapshotError {
    /// Any error from manifest validation or snapshot export leaves the snapshot unusable.
    #[must_use]
    pub const fn status(&self) -> SqliteSnapshotStatus {
        SqliteSnapshotStatus::Unusable
    }

    /// Returns the exact missing dependency table name when the failure is [`Self::MissingDependency`].
    #[must_use]
    pub fn missing_dependency(&self) -> Option<&str> {
        match self {
            Self::MissingDependency {
                missing_dependency, ..
            } => Some(missing_dependency.as_str()),
            _ => None,
        }
    }
}

/// Returns the sorted direct baseline SQLite table dependencies (`FOREIGN KEY` and
/// `DeferredSealHeader`) declared for `table_name`.
#[must_use]
pub fn baseline_table_dependencies(table_name: &str) -> Vec<String> {
    static DEPS: OnceLock<BTreeMap<String, BTreeSet<String>>> = OnceLock::new();
    let map = DEPS.get_or_init(|| {
        let mut out: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
        for spec in compose_axioma_baseline_specs() {
            let entry = out.entry(spec.name.to_owned()).or_default();
            for constraint in &spec.constraints {
                let clause = constraint.clause_sqlite.unwrap_or(constraint.clause_pg);
                for parent in parse_fk_referenced_tables(clause) {
                    if parent != spec.name {
                        entry.insert(parent);
                    }
                }
            }
            if let axioma_schema_gen::MutabilityPolicy::DeferredSealHeader { seal_table, .. } =
                spec.mutability
                && seal_table != spec.name
            {
                entry.insert(seal_table.to_owned());
            }
        }
        out
    });
    map.get(table_name)
        .map(|set| set.iter().cloned().collect())
        .unwrap_or_default()
}

fn parse_fk_referenced_tables(clause: &str) -> Vec<String> {
    let bytes = clause.as_bytes();
    let mut parents = Vec::new();
    let mut i = 0;
    let mut in_single_quote = false;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b'\'' {
            in_single_quote = !in_single_quote;
            i += 1;
            continue;
        }
        if in_single_quote {
            i += 1;
            continue;
        }
        if b == b'-' && bytes.get(i + 1) == Some(&b'-') {
            i += 2;
            while i < bytes.len() && bytes[i] != b'\n' {
                i += 1;
            }
            continue;
        }
        if b == b'/' && bytes.get(i + 1) == Some(&b'*') {
            i += 2;
            while i + 1 < bytes.len() && !(bytes[i] == b'*' && bytes[i + 1] == b'/') {
                i += 1;
            }
            i = (i + 2).min(bytes.len());
            continue;
        }
        let prev_is_ident = i > 0 && (bytes[i - 1].is_ascii_alphanumeric() || bytes[i - 1] == b'_');
        if !prev_is_ident
            && i + 10 <= bytes.len()
            && clause[i..i + 10].eq_ignore_ascii_case("references")
            && (i + 10 == bytes.len()
                || !(bytes[i + 10].is_ascii_alphanumeric() || bytes[i + 10] == b'_'))
        {
            i += 10;
            while i < bytes.len() && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if let Some((mut ident, next)) = read_sql_ident(clause, i) {
                i = next;
                while i < bytes.len() && bytes[i].is_ascii_whitespace() {
                    i += 1;
                }
                if i < bytes.len() && bytes[i] == b'.' {
                    i += 1;
                    while i < bytes.len() && bytes[i].is_ascii_whitespace() {
                        i += 1;
                    }
                    if let Some((table_ident, after_table)) = read_sql_ident(clause, i) {
                        ident = table_ident;
                        i = after_table;
                    }
                }
                if !ident.is_empty() {
                    parents.push(ident);
                }
                continue;
            }
        }
        i += 1;
    }
    parents
}

fn read_sql_ident(sql: &str, start: usize) -> Option<(String, usize)> {
    let bytes = sql.as_bytes();
    if start >= bytes.len() {
        return None;
    }
    if bytes[start] == b'"' {
        let mut i = start + 1;
        let mut out = String::new();
        while i < bytes.len() {
            if bytes[i] == b'"' {
                if i + 1 < bytes.len() && bytes[i + 1] == b'"' {
                    out.push('"');
                    i += 2;
                } else {
                    return Some((out, i + 1));
                }
            } else {
                let ch = sql[i..].chars().next()?;
                out.push(ch);
                i += ch.len_utf8();
            }
        }
        return None;
    }
    let mut i = start;
    while i < bytes.len() && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
        i += 1;
    }
    if i == start {
        None
    } else {
        Some((sql[start..i].to_owned(), i))
    }
}

/// Validates an explicit snapshot manifest (version, checkpoint, uniqueness, table support, and
/// required baseline + extra dependencies) before any snapshot rows are exported or imported.
pub fn validate_snapshot_manifest(
    manifest: &SqliteSnapshotManifest,
    extra_dependencies: &[(&str, &str)],
) -> Result<(), SqliteSnapshotError> {
    if manifest.boundary_version != SQLITE_SNAPSHOT_BOUNDARY_VERSION {
        return Err(SqliteSnapshotError::UnsupportedBoundaryVersion {
            expected: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
            got: manifest.boundary_version,
        });
    }
    if manifest.checkpoint_seq < 0 {
        return Err(SqliteSnapshotError::InvalidCheckpoint {
            checkpoint_seq: manifest.checkpoint_seq,
        });
    }
    let mut seen: HashSet<&str> = HashSet::with_capacity(manifest.tables.len());
    for table in &manifest.tables {
        if !seen.insert(table.as_str()) {
            return Err(SqliteSnapshotError::DuplicateTable {
                table: table.clone(),
            });
        }
        sqlite_table_select_and_bools(table).map_err(|_| {
            SqliteSnapshotError::UnsupportedTable {
                table: table.clone(),
            }
        })?;
    }
    let mut extras_by_table: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    for &(table, dep) in extra_dependencies {
        if table != dep {
            extras_by_table.entry(table).or_default().insert(dep);
        }
    }
    for table in &manifest.tables {
        for dep in baseline_table_dependencies(table) {
            if !seen.contains(dep.as_str()) {
                return Err(SqliteSnapshotError::MissingDependency {
                    table: table.clone(),
                    missing_dependency: dep,
                });
            }
        }
        if let Some(extras) = extras_by_table.get(table.as_str()) {
            for &dep in extras {
                if !seen.contains(dep) {
                    return Err(SqliteSnapshotError::MissingDependency {
                        table: table.clone(),
                        missing_dependency: dep.to_owned(),
                    });
                }
            }
        }
    }
    Ok(())
}

/// Exports a single consistent WAL snapshot validated against an explicit manifest using baseline
/// schema dependencies. Fails before forming any snapshot result on missing dependencies or
/// checkpoint mismatch.
pub fn export_sqlite_snapshot_with_manifest(
    conn: &Connection,
    org_id: &str,
    manifest: &SqliteSnapshotManifest,
) -> Result<SqliteVerifiedSnapshot, SqliteSnapshotError> {
    export_sqlite_snapshot_with_manifest_and_deps(conn, org_id, manifest, &[])
}

/// Exports a single consistent WAL snapshot validated against an explicit manifest plus
/// caller-supplied `(table, required_parent)` dependency edges.
pub fn export_sqlite_snapshot_with_manifest_and_deps(
    conn: &Connection,
    org_id: &str,
    manifest: &SqliteSnapshotManifest,
    extra_dependencies: &[(&str, &str)],
) -> Result<SqliteVerifiedSnapshot, SqliteSnapshotError> {
    validate_snapshot_manifest(manifest, extra_dependencies)?;
    let table_refs: Vec<&str> = manifest.tables.iter().map(String::as_str).collect();
    let ((covered_cdc_seqs, table_rows), observed_seq) =
        export_sqlite_snapshot_with_sync_seq(conn, org_id, &table_refs)
            .map_err(|detail| SqliteSnapshotError::Storage { detail })?;
    if observed_seq != manifest.checkpoint_seq {
        return Err(SqliteSnapshotError::CheckpointMismatch {
            expected: manifest.checkpoint_seq,
            observed: observed_seq,
        });
    }
    Ok(SqliteVerifiedSnapshot {
        status: SqliteSnapshotStatus::Valid,
        manifest: manifest.clone(),
        covered_cdc_seqs,
        table_rows,
        failure_reason: None,
    })
}

/// Exports a single consistent WAL snapshot of `tables` along with the exact `cdc_seq` set visible
/// inside that same snapshot (establishing a lossless boundary across concurrent writes).
pub fn export_sqlite_snapshot_with_boundary(
    conn: &Connection,
    org_id: &str,
    tables: &[&str],
) -> Result<SqliteSnapshotWithBoundary, String> {
    export_snapshot(conn, org_id, tables, |_| Ok(())).map(|(snapshot, ())| snapshot)
}

/// Exports the organization sync cursor from the same WAL snapshot as the rows and CDC boundary.
pub fn export_sqlite_snapshot_with_sync_seq(
    conn: &Connection,
    org_id: &str,
    tables: &[&str],
) -> Result<(SqliteSnapshotWithBoundary, i64), String> {
    export_snapshot(conn, org_id, tables, |tx| {
        tx.query_row(
            "SELECT COALESCE((SELECT last_commit_seq FROM sys_tenant_sync_seq WHERE org_id = ?1), 0)",
            [org_id],
            |r| r.get(0),
        )
    })
}

fn export_snapshot<T>(
    conn: &Connection,
    org_id: &str,
    tables: &[&str],
    read_cursor: impl FnOnce(&rusqlite::Transaction<'_>) -> rusqlite::Result<T>,
) -> Result<(SqliteSnapshotWithBoundary, T), String> {
    let tx = rusqlite::Transaction::new_unchecked(conn, rusqlite::TransactionBehavior::Deferred)
        .map_err(|e| format!("BEGIN DEFERRED snapshot failed: {e}"))?;
    let covered = tx
        .prepare("SELECT cdc_seq FROM sys_migration_cdc_log WHERE org_id = ?1")
        .and_then(|mut stmt| stmt.query_map([org_id], |r| r.get(0))?.collect())
        .map_err(|e| e.to_string())?;
    let mut table_rows = Vec::with_capacity(tables.len());
    for &table in tables {
        let rows = read_sqlite_table_canonical_rows(&tx, org_id, table)?;
        table_rows.push((table.to_owned(), rows));
    }
    let cursor = read_cursor(&tx).map_err(|e| e.to_string())?;
    tx.commit().map_err(|e| e.to_string())?;
    Ok(((covered, table_rows), cursor))
}

fn sqlite_table_select_and_bools(table_name: &str) -> Result<(String, HashSet<String>), String> {
    match table_name {
        "sys_outbox" => Ok((
            "SELECT event_id, org_id, topic, payload_jcs, status, occurred_at_ms, created_at_ms, tx_xid \
             FROM sys_outbox WHERE org_id = ?1 ORDER BY event_id ASC"
                .to_owned(),
            HashSet::new(),
        )),
        "sync_entity_changelog" => Ok((
            "SELECT org_id, entity_table, id, server_commit_seq, op_kind, row_version, payload_jcs, updated_at_ms \
             FROM sync_entity_changelog WHERE org_id = ?1 ORDER BY id ASC"
                .to_owned(),
            HashSet::new(),
        )),
        "sys_external_effect_intent" => Ok((
            "SELECT org_id, cmd_id, idempotency_key, effect_seq, placement_epoch, writer_epoch, \
                    gateway_kind, payload_jcs, state, external_receipt_ref, updated_at_ms \
             FROM sys_external_effect_intent WHERE org_id = ?1 ORDER BY cmd_id ASC"
                .to_owned(),
            HashSet::new(),
        )),
        "custody_blob" => Ok((
            "SELECT org_id, blob_ref, sha256_hex, content_type, size_bytes, payload_bytes, \
                    hold_mode, retain_until_epoch_secs, created_at \
             FROM custody_blob WHERE org_id = ?1 ORDER BY blob_ref ASC"
                .to_owned(),
            HashSet::new(),
        )),
        other => {
            let specs = compose_axioma_baseline_specs();
            let spec = specs
                .into_iter()
                .find(|s| s.name == other && (s.rls.tenant_scoped || s.rls.shared_nullable_org))
                .ok_or_else(|| format!("unsupported SQLite migration table `{other}`"))?;
            let cols_csv: String = spec
                .columns
                .iter()
                .filter(|c| {
                    !(spec.name == "core_organization"
                        && matches!(c.name, "placement_epoch" | "write_fence_state"))
                })
                .map(|c| c.name)
                .collect::<Vec<_>>()
                .join(", ");
            let order_csv = spec.primary_key.join(" ASC, ");
            let bool_cols: HashSet<String> = spec
                .columns
                .iter()
                .filter(|c| c.ty == LogicalType::BoolFlag)
                .map(|c| c.name.to_owned())
                .collect();
            Ok((
                format!(
                    "SELECT {cols_csv} FROM {} WHERE {} = ?1 ORDER BY {order_csv} ASC",
                    spec.name, spec.rls.org_column
                ),
                bool_cols,
            ))
        }
    }
}

/// Canonical text representation of JSON columns shared by snapshot, CDC and digest readers.
pub fn canonical_json_columns(
    table: &str,
    row: &mut Value,
    sqlite_text: bool,
) -> Result<(), String> {
    use std::{collections::BTreeMap, sync::OnceLock};
    static COLUMNS: OnceLock<BTreeMap<&str, Vec<&str>>> = OnceLock::new();
    let tables = COLUMNS.get_or_init(|| {
        compose_axioma_baseline_specs()
            .into_iter()
            .map(|spec| {
                (
                    spec.name,
                    spec.columns
                        .iter()
                        .filter(|col| col.ty == LogicalType::SearchableJson)
                        .map(|col| col.name)
                        .collect(),
                )
            })
            .collect()
    });
    for col in tables.get(table).into_iter().flatten() {
        if let Some(value) = row.get_mut(*col)
            && !value.is_null()
        {
            let text = if sqlite_text {
                let raw = value
                    .as_str()
                    .ok_or_else(|| format!("{table}.{col}: expected JSON text"))?;
                let parsed: Value = serde_json::from_str(raw).map_err(|e| e.to_string())?;
                axioma_core::canonicalize_jcs_string(&parsed)
            } else {
                axioma_core::canonicalize_jcs_string(value)
            }
            .map_err(|e| e.to_string())?;
            *value = Value::String(text);
        }
    }
    Ok(())
}

/// Reads all rows for `org_id` from `table_name` with all `INTEGER`s stringified and bools normalized.
pub fn read_sqlite_table_canonical_rows(
    conn: &Connection,
    org_id: &str,
    table_name: &str,
) -> Result<Vec<Value>, String> {
    let (sql, bool_cols) = sqlite_table_select_and_bools(table_name)?;
    canonical_rows(conn, table_name, &sql, &bool_cols, [org_id])
}

/// Reads only the requested Merkle buckets, using the migration catalog's bucket column.
pub fn read_sqlite_table_bucket_rows(
    conn: &Connection,
    org_id: &str,
    table_name: &str,
    bucket_column: &str,
    buckets: &[String],
) -> Result<Vec<Value>, String> {
    let (select, bool_cols) = sqlite_table_select_and_bools(table_name)?;
    let column = bucket_column.replace('"', "\"\"");
    let sql = format!(
        "SELECT t.* FROM ({select}) t
         WHERE COALESCE(substr(t.\"{column}\", instr(t.\"{column}\", '_') + 1, 6), '000000')
               IN (SELECT value FROM json_each(?2))"
    );
    let keys = serde_json::to_string(buckets).map_err(|e| e.to_string())?;
    canonical_rows(conn, table_name, &sql, &bool_cols, [org_id, &keys])
}

fn canonical_rows(
    conn: &Connection,
    table_name: &str,
    sql: &str,
    bool_cols: &HashSet<String>,
    bindings: impl rusqlite::Params,
) -> Result<Vec<Value>, String> {
    let mut stmt = conn.prepare(sql).map_err(|e| e.to_string())?;
    let col_names: Vec<String> = stmt.column_names().map(str::to_owned).collect();
    let mut out = Vec::new();
    let mut rows = stmt.query(bindings).map_err(|e| e.to_string())?;
    while let Some(row) = rows.next().map_err(|e| e.to_string())? {
        let mut obj = Map::new();
        for (idx, col) in col_names.iter().enumerate() {
            let val_ref = row.get_ref(idx).map_err(|e| e.to_string())?;
            let json_val = match val_ref {
                rusqlite::types::ValueRef::Null => Value::Null,
                rusqlite::types::ValueRef::Integer(i) => {
                    if bool_cols.contains(col.as_str()) {
                        Value::Bool(i != 0)
                    } else {
                        Value::String(i.to_string())
                    }
                }
                rusqlite::types::ValueRef::Real(_) => {
                    return Err(format!("L01 forbidden REAL column `{table_name}.{col}`"));
                }
                rusqlite::types::ValueRef::Text(b) => {
                    Value::String(String::from_utf8_lossy(b).into_owned())
                }
                rusqlite::types::ValueRef::Blob(b) => {
                    Value::String(format!("\\x{}", hex::encode(b)))
                }
            };
            obj.insert(col.clone(), json_val);
        }
        let mut row = Value::Object(obj);
        canonical_json_columns(table_name, &mut row, true)?;
        out.push(row);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use rusqlite::functions::FunctionFlags;

    #[test]
    fn sync_cursor_and_exported_rows_share_the_cdc_snapshot()
    -> Result<(), Box<dyn std::error::Error>> {
        let file = tempfile::NamedTempFile::new()?;
        let db = Connection::open(file.path())?;
        let writer = Connection::open(file.path())?;
        db.execute_batch(
            "PRAGMA journal_mode = WAL;
             PRAGMA trusted_schema = ON;
             CREATE TABLE sys_tenant_sync_seq(org_id TEXT PRIMARY KEY, last_commit_seq INTEGER);
             INSERT INTO sys_tenant_sync_seq VALUES ('source', 17), ('sibling', 40);
             CREATE VIEW sys_migration_cdc_log AS
                 SELECT org_id, advance_writer(last_commit_seq) AS cdc_seq FROM sys_tenant_sync_seq;
             CREATE VIEW sys_outbox AS SELECT org_id, 'evt' AS event_id, 'sync' AS topic,
                 '{}' AS payload_jcs, 'PENDING' AS status, last_commit_seq AS occurred_at_ms,
                 0 AS created_at_ms, 0 AS tx_xid FROM sys_tenant_sync_seq;",
        )?;
        db.create_scalar_function(
            "advance_writer",
            1,
            FunctionFlags::SQLITE_UTF8,
            move |ctx| {
                writer.execute(
                    "UPDATE sys_tenant_sync_seq SET last_commit_seq = 18 WHERE org_id = 'source'",
                    [],
                )?;
                ctx.get::<i64>(0)
            },
        )?;

        let ((covered, tables), seq) =
            export_sqlite_snapshot_with_sync_seq(&db, "source", &["sys_outbox"])?;
        assert_eq!(covered, BTreeSet::from([17]));
        assert_eq!(tables[0].1.len(), 1);
        assert_eq!(tables[0].1[0]["occurred_at_ms"], "17");
        assert_eq!(seq, 17);
        let latest: i64 = db.query_row(
            "SELECT last_commit_seq FROM sys_tenant_sync_seq WHERE org_id = 'source'",
            [],
            |r| r.get(0),
        )?;
        assert_eq!(latest, 18);
        let (_, empty_seq) = export_sqlite_snapshot_with_sync_seq(&db, "absent", &[])?;
        assert_eq!(empty_seq, 0);
        Ok(())
    }

    #[test]
    fn boundary_only_export_works_without_a_sync_cursor_table()
    -> Result<(), Box<dyn std::error::Error>> {
        let db = Connection::open_in_memory()?;
        db.execute_batch(
            "CREATE TABLE sys_migration_cdc_log(org_id TEXT, cdc_seq INTEGER);
                          INSERT INTO sys_migration_cdc_log VALUES ('source', 8);",
        )?;
        assert_eq!(
            export_sqlite_snapshot_with_boundary(&db, "source", &[])?,
            (BTreeSet::from([8]), vec![])
        );
        assert!(export_sqlite_snapshot_with_sync_seq(&db, "source", &[]).is_err());
        assert!(db.is_autocommit());
        Ok(())
    }

    fn setup_h13_db(path: &std::path::Path) -> Result<Connection, Box<dyn std::error::Error>> {
        let db = Connection::open(path)?;
        let specs = compose_axioma_baseline_specs();
        let ddl = axioma_schema_gen::compile_all_sqlite_migration(&specs)?;
        db.execute_batch(&ddl)?;
        db.execute_batch(
            "PRAGMA foreign_keys = ON;
             CREATE TABLE IF NOT EXISTS sys_tenant_sync_seq (
                 org_id TEXT PRIMARY KEY,
                 last_commit_seq INTEGER NOT NULL
             ) STRICT;
             CREATE TABLE IF NOT EXISTS sys_migration_cdc_log (
                 cdc_seq INTEGER PRIMARY KEY,
                 org_id TEXT NOT NULL,
                 table_name TEXT NOT NULL,
                 op_kind TEXT NOT NULL,
                 pk_tuple_jcs TEXT NOT NULL,
                 row_payload_jcs TEXT,
                 old_row_payload_jcs TEXT,
                 recorded_at INTEGER NOT NULL,
                 applied_at INTEGER
             ) STRICT;",
        )?;
        Ok(db)
    }

    fn restore_archive_snapshot_to_separate_db(
        restored: &Connection,
        snapshot: &SqliteVerifiedSnapshot,
    ) -> Result<(), Box<dyn std::error::Error>> {
        snapshot.verify_for_import(
            &[
                "core_organization",
                "doc_archive_manifest",
                "doc_archive_artifact",
            ],
            &[],
        )?;
        let rows_by_table: BTreeMap<&str, &[Value]> = snapshot
            .table_rows
            .iter()
            .map(|(name, rows)| (name.as_str(), rows.as_slice()))
            .collect();

        let tx = restored.unchecked_transaction()?;
        for row in rows_by_table["core_organization"] {
            tx.execute(
                "INSERT INTO core_organization (
                     id, created_at, name, country_jurisdiction_id, functional_currency,
                     self_party_id, org_kind, tenant_account_id, placement_epoch,
                     write_fence_state, settings, period_locked_until, deleted_at,
                     entity_timezone, region_pod, search_norm, _unknown_fields
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, 1, 'ACTIVE', ?9, ?10, ?11, ?12, ?13, ?14, ?15)",
                params![
                    row["id"].as_str(),
                    row["created_at"].as_str().ok_or("created_at")?.parse::<i64>()?,
                    row["name"].as_str(),
                    row["country_jurisdiction_id"].as_str(),
                    row["functional_currency"].as_str(),
                    row["self_party_id"].as_str(),
                    row["org_kind"].as_str(),
                    row["tenant_account_id"].as_str(),
                    row["settings"].as_str(),
                    row["period_locked_until"].as_str().map(str::parse::<i64>).transpose()?,
                    row["deleted_at"].as_str().map(str::parse::<i64>).transpose()?,
                    row["entity_timezone"].as_str(),
                    row["region_pod"].as_str(),
                    row["search_norm"].as_str(),
                    row["_unknown_fields"].as_str(),
                ],
            )?;
        }
        for row in rows_by_table["doc_archive_manifest"] {
            tx.execute(
                "INSERT INTO doc_archive_manifest (
                     org_id, id, document_id, manifest_jcs, manifest_blake3, retain_until, created_at_ms
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    row["org_id"].as_str(),
                    row["id"].as_str(),
                    row["document_id"].as_str(),
                    row["manifest_jcs"].as_str(),
                    row["manifest_blake3"].as_str(),
                    row["retain_until"].as_str(),
                    row["created_at_ms"].as_str().ok_or("created_at_ms")?.parse::<i64>()?,
                ],
            )?;
        }
        for row in rows_by_table["doc_archive_artifact"] {
            tx.execute(
                "INSERT INTO doc_archive_artifact (
                     org_id, id, manifest_id, filename, blob_ref, sha256_hex, size_bytes
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    row["org_id"].as_str(),
                    row["id"].as_str(),
                    row["manifest_id"].as_str(),
                    row["filename"].as_str(),
                    row["blob_ref"].as_str(),
                    row["sha256_hex"].as_str(),
                    row["size_bytes"]
                        .as_str()
                        .ok_or("size_bytes")?
                        .parse::<i64>()?,
                ],
            )?;
        }
        tx.execute(
            "INSERT INTO sys_tenant_sync_seq (org_id, last_commit_seq) VALUES (?1, ?2)",
            params![
                rows_by_table["core_organization"][0]["id"].as_str(),
                snapshot.manifest.checkpoint_seq
            ],
        )?;
        tx.commit()?;
        Ok(())
    }

    #[test]
    fn h13_manifest_rejects_missing_dependency_and_restores_42_then_applies_43_once()
    -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let source_path = dir.path().join("source.db");
        let restore_path = dir.path().join("restored.db");
        let source = setup_h13_db(&source_path)?;

        let org = "org_01J00000000000000000000042";
        let manifest_id = "man_01J00000000000000000000042";
        let doc_id = "doc_01J00000000000000000000042";
        let art42 = "art_01J00000000000000000000042";
        let art43 = "art_01J00000000000000000000043";
        let sha42 = "a".repeat(64);
        let sha43 = "b".repeat(64);
        let blake42 = "c".repeat(64);
        let blob42 = format!("vault://sha256/{sha42}");
        let blob43 = format!("vault://sha256/{sha43}");

        source.execute(
            "INSERT INTO core_organization (
                 id, created_at, name, country_jurisdiction_id, functional_currency,
                 org_kind, placement_epoch, write_fence_state, settings, entity_timezone,
                 search_norm, _unknown_fields
             ) VALUES (?1, 1700000000000, 'Acme', 'RU', 'RUB', 'LEGAL_ENTITY', 1, 'ACTIVE', '{}', 'UTC', 'acme', '{}')",
            params![org],
        )?;
        source.execute(
            "INSERT INTO doc_archive_manifest (
                 org_id, id, document_id, manifest_jcs, manifest_blake3, retain_until, created_at_ms
             ) VALUES (?1, ?2, ?3, '{\"v\":1}', ?4, '2030-12-31', 1700000000042)",
            params![org, manifest_id, doc_id, blake42],
        )?;
        source.execute(
            "INSERT INTO doc_archive_artifact (
                 org_id, id, manifest_id, filename, blob_ref, sha256_hex, size_bytes
             ) VALUES (?1, ?2, ?3, 'page1.pdf', ?4, ?5, 1024)",
            params![org, art42, manifest_id, blob42, sha42],
        )?;
        source.execute(
            "INSERT INTO sys_tenant_sync_seq (org_id, last_commit_seq) VALUES (?1, 42)",
            params![org],
        )?;
        source.execute(
            "INSERT INTO sys_migration_cdc_log (
                 cdc_seq, org_id, table_name, op_kind, pk_tuple_jcs, row_payload_jcs, recorded_at, applied_at
             ) VALUES (42, ?1, 'doc_archive_artifact', 'I', '{\"id\":\"art_01J00000000000000000000042\"}', '{}', 1700000000042, 1700000000042)",
            params![org],
        )?;

        let full_tables = vec![
            "core_organization".to_owned(),
            "doc_archive_manifest".to_owned(),
            "doc_archive_artifact".to_owned(),
        ];
        let manifest_42 = SqliteSnapshotManifest {
            boundary_version: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
            checkpoint_seq: 42,
            tables: full_tables.clone(),
        };

        // 1. Export verified snapshot at seq 42 and compare with legacy reader on exact same input.
        let snap_42 = export_sqlite_snapshot_with_manifest(&source, org, &manifest_42)?;
        assert_eq!(snap_42.status, SqliteSnapshotStatus::Valid);
        assert_eq!(snap_42.covered_cdc_seqs, BTreeSet::from([42]));
        let legacy_refs: Vec<&str> = full_tables.iter().map(String::as_str).collect();
        let ((legacy_covered, legacy_rows), legacy_seq) =
            export_sqlite_snapshot_with_sync_seq(&source, org, &legacy_refs)?;
        assert_eq!(legacy_seq, 42);
        assert_eq!(snap_42.covered_cdc_seqs, legacy_covered);
        assert_eq!(snap_42.table_rows, legacy_rows);

        // 2. Append seq 43 on source.
        let row43_json = serde_json::json!({
            "org_id": org,
            "id": art43,
            "manifest_id": manifest_id,
            "filename": "page2.pdf",
            "blob_ref": blob43,
            "sha256_hex": sha43,
            "size_bytes": "2048"
        })
        .to_string();
        source.execute(
            "INSERT INTO doc_archive_artifact (
                 org_id, id, manifest_id, filename, blob_ref, sha256_hex, size_bytes
             ) VALUES (?1, ?2, ?3, 'page2.pdf', ?4, ?5, 2048)",
            params![org, art43, manifest_id, blob43, sha43],
        )?;
        source.execute(
            "UPDATE sys_tenant_sync_seq SET last_commit_seq = 43 WHERE org_id = ?1",
            params![org],
        )?;
        source.execute(
            "INSERT INTO sys_migration_cdc_log (
                 cdc_seq, org_id, table_name, op_kind, pk_tuple_jcs, row_payload_jcs, recorded_at, applied_at
             ) VALUES (43, ?1, 'doc_archive_artifact', 'I', '{\"id\":\"art_01J00000000000000000000043\"}', ?2, 1700000000043, NULL)",
            params![org, row43_json],
        )?;

        // 3. Checkpoint 42 export now fails because source moved to 43.
        let err_ckpt = export_sqlite_snapshot_with_manifest(&source, org, &manifest_42)
            .expect_err("checkpoint mismatch must fail");
        assert_eq!(err_ckpt.status(), SqliteSnapshotStatus::Unusable);
        assert_eq!(
            err_ckpt,
            SqliteSnapshotError::CheckpointMismatch {
                expected: 42,
                observed: 43,
            }
        );

        // 4. Trial profile drops required parent `doc_archive_manifest` -> exact dependency error before export.
        let incomplete_manifest = SqliteSnapshotManifest {
            boundary_version: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
            checkpoint_seq: 43,
            tables: vec![
                "core_organization".to_owned(),
                "doc_archive_artifact".to_owned(),
            ],
        };
        let err_missing = export_sqlite_snapshot_with_manifest(&source, org, &incomplete_manifest)
            .expect_err("missing dependency must abort snapshot");
        assert_eq!(err_missing.status(), SqliteSnapshotStatus::Unusable);
        assert_eq!(
            err_missing.missing_dependency(),
            Some("doc_archive_manifest")
        );

        // 5. Mark a copy unusable and verify import gate rejects it.
        let mut bad_copy = snap_42.clone();
        bad_copy.mark_unusable(err_missing.to_string());
        let err_unusable = bad_copy
            .verify_for_import(&legacy_refs, &[])
            .expect_err("unusable snapshot must not be imported");
        assert_eq!(err_unusable.status(), SqliteSnapshotStatus::Unusable);

        // 6. Restore the previous verified snapshot (seq 42) onto a separate database and verify parity.
        let restored = setup_h13_db(&restore_path)?;
        restore_archive_snapshot_to_separate_db(&restored, &snap_42)?;
        verify_sqlite_foreign_keys(&restored)?;
        let restored_at_42 = export_sqlite_snapshot_with_manifest(&restored, org, &manifest_42)?;
        assert_eq!(restored_at_42.table_rows, snap_42.table_rows);
        assert_eq!(
            restored_at_42.manifest.checkpoint_seq,
            snap_42.manifest.checkpoint_seq
        );

        // 7. Apply tail CDC seq 43 exactly once; second ack returns empty and row count stays 2.
        let tail = poll_sqlite_cdc_unapplied(&source, org, 10)?;
        assert_eq!(tail.len(), 1);
        assert_eq!(tail[0].cdc_seq, 43);
        let acked_first = ack_sqlite_cdc_batch(&source, org, &[43], 1700000000099)?;
        assert_eq!(acked_first.len(), 1);
        let acked_second = ack_sqlite_cdc_batch(&source, org, &[43], 1700000000100)?;
        assert!(acked_second.is_empty());

        let payload: Value = serde_json::from_str(
            tail[0]
                .row_payload_jcs
                .as_deref()
                .ok_or("missing payload")?,
        )?;
        restored.execute(
            "INSERT INTO doc_archive_artifact (
                 org_id, id, manifest_id, filename, blob_ref, sha256_hex, size_bytes
             ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                payload["org_id"].as_str(),
                payload["id"].as_str(),
                payload["manifest_id"].as_str(),
                payload["filename"].as_str(),
                payload["blob_ref"].as_str(),
                payload["sha256_hex"].as_str(),
                payload["size_bytes"]
                    .as_str()
                    .ok_or("size_bytes")?
                    .parse::<i64>()?,
            ],
        )?;
        restored.execute(
            "UPDATE sys_tenant_sync_seq SET last_commit_seq = 43 WHERE org_id = ?1",
            params![org],
        )?;
        restored.execute(
            "INSERT INTO sys_migration_cdc_log (
                 cdc_seq, org_id, table_name, op_kind, pk_tuple_jcs, row_payload_jcs, recorded_at, applied_at
             ) VALUES (43, ?1, 'doc_archive_artifact', 'I', '{\"id\":\"art_01J00000000000000000000043\"}', ?2, 1700000000043, 1700000000099)",
            params![org, row43_json],
        )?;
        verify_sqlite_foreign_keys(&restored)?;

        let manifest_43 = SqliteSnapshotManifest {
            boundary_version: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
            checkpoint_seq: 43,
            tables: full_tables,
        };
        let source_at_43 = export_sqlite_snapshot_with_manifest(&source, org, &manifest_43)?;
        let restored_at_43 = export_sqlite_snapshot_with_manifest(&restored, org, &manifest_43)?;
        assert_eq!(restored_at_43.table_rows, source_at_43.table_rows);
        assert_eq!(restored_at_43.table_rows[2].1.len(), 2);
        Ok(())
    }

    #[test]
    fn manifest_validation_checks_version_checkpoint_duplicates_and_extra_deps() {
        let base = SqliteSnapshotManifest {
            boundary_version: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
            checkpoint_seq: 0,
            tables: vec!["core_organization".to_owned()],
        };
        assert!(validate_snapshot_manifest(&base, &[]).is_ok());

        let bad_ver = SqliteSnapshotManifest {
            boundary_version: SQLITE_SNAPSHOT_BOUNDARY_VERSION + 1,
            ..base.clone()
        };
        assert_eq!(
            validate_snapshot_manifest(&bad_ver, &[]),
            Err(SqliteSnapshotError::UnsupportedBoundaryVersion {
                expected: SQLITE_SNAPSHOT_BOUNDARY_VERSION,
                got: SQLITE_SNAPSHOT_BOUNDARY_VERSION + 1,
            })
        );

        let bad_ckpt = SqliteSnapshotManifest {
            checkpoint_seq: -1,
            ..base.clone()
        };
        assert_eq!(
            validate_snapshot_manifest(&bad_ckpt, &[]),
            Err(SqliteSnapshotError::InvalidCheckpoint { checkpoint_seq: -1 })
        );

        let dup = SqliteSnapshotManifest {
            tables: vec![
                "core_organization".to_owned(),
                "core_organization".to_owned(),
            ],
            ..base.clone()
        };
        assert_eq!(
            validate_snapshot_manifest(&dup, &[]),
            Err(SqliteSnapshotError::DuplicateTable {
                table: "core_organization".to_owned(),
            })
        );

        let unsupported = SqliteSnapshotManifest {
            tables: vec!["nonexistent_table".to_owned()],
            ..base.clone()
        };
        assert_eq!(
            validate_snapshot_manifest(&unsupported, &[]),
            Err(SqliteSnapshotError::UnsupportedTable {
                table: "nonexistent_table".to_owned(),
            })
        );

        let missing_extra =
            validate_snapshot_manifest(&base, &[("core_organization", "sys_outbox")]);
        assert_eq!(
            missing_extra,
            Err(SqliteSnapshotError::MissingDependency {
                table: "core_organization".to_owned(),
                missing_dependency: "sys_outbox".to_owned(),
            })
        );

        let missing_root = SqliteSnapshotManifest {
            tables: vec!["doc_archive_manifest".to_owned()],
            ..base
        };
        assert_eq!(
            validate_snapshot_manifest(&missing_root, &[]),
            Err(SqliteSnapshotError::MissingDependency {
                table: "doc_archive_manifest".to_owned(),
                missing_dependency: "core_organization".to_owned(),
            })
        );
        assert_eq!(
            baseline_table_dependencies("doc_archive_artifact"),
            vec!["doc_archive_manifest".to_owned()]
        );
        assert_eq!(
            parse_fk_referenced_tables(
                "FOREIGN KEY (org_id, id) REFERENCES public.\"doc_archive_manifest\" (org_id, id) -- REFERENCES ignored /* REFERENCES also_ignored */"
            ),
            vec!["doc_archive_manifest".to_owned()]
        );
    }
}
