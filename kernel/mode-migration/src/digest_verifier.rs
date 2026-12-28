//! Two-phase ULID-bucket Merkle `BLAKE3` + RFC 8785 JCS (`> 2^53` safe) verifier,
//! incremental XOR table digest (`H_table`), and PostgreSQL FK integrity verification.

use std::collections::BTreeMap;

use erp_sdk_store_pg::PgStoreError;
use serde_json::Value;
use sqlx::{PgConnection, Row};

use crate::catalog::MigrationTableCatalog;

/// Canonicalizes a row via RFC 8785 JCS (`serde_json_canonicalizer =0.4.1`) and hashes with `BLAKE3`.
///
/// Rejects ANY raw `Value::Number` fail-closed: all `i64` fields must be stringified before hashing
/// to preserve precision for integers outside the IEEE-754 safe range.
pub fn hash_canonical_row_blake3(
    table_name: &str,
    row_with_stringified_i64: &Value,
) -> Result<[u8; 32], String> {
    fn reject_numbers(v: &Value) -> Result<(), String> {
        match v {
            Value::Number(n) => Err(format!(
                "raw JSON number `{n}` forbidden: stringify i64 before JCS"
            )),
            Value::Array(a) => a.iter().try_for_each(reject_numbers),
            Value::Object(o) => o.values().try_for_each(reject_numbers),
            _ => Ok(()),
        }
    }
    reject_numbers(row_with_stringified_i64)?;
    let jcs_bytes = serde_json_canonicalizer::to_vec(row_with_stringified_i64)
        .map_err(|e| format!("JCS canonicalization failed: {e}"))?;
    let mut hasher = blake3::Hasher::new();
    hasher.update(b"axioma:jcs-v1:");
    hasher.update(table_name.as_bytes());
    hasher.update(b"\0");
    hasher.update(&jcs_bytes);
    Ok(*hasher.finalize().as_bytes())
}

/// Recursively converts all `Value::Number` nodes into `Value::String` so `to_jsonb` / SQLite JSON
/// integers (`|v| > 2^53 - 1`) canonicalize losslessly via [`hash_canonical_row_blake3`].
#[must_use]
pub fn stringify_row_numbers(v: Value) -> Value {
    match v {
        Value::Number(n) => Value::String(n.to_string()),
        Value::Array(arr) => Value::Array(arr.into_iter().map(stringify_row_numbers).collect()),
        Value::Object(map) => Value::Object(
            map.into_iter()
                .map(|(k, val)| (k, stringify_row_numbers(val)))
                .collect(),
        ),
        other => other,
    }
}

/// Deterministic ULID bucket key: first 6 chars of the ULID suffix after `'_'`.
#[must_use]
pub fn ulid_bucket_key(prefixed_ulid: &str) -> &str {
    let suffix = prefixed_ulid
        .split_once('_')
        .map_or(prefixed_ulid, |(_, u)| u);
    suffix
        .char_indices()
        .nth(6)
        .map_or(suffix, |(end, _)| &suffix[..end])
}

/// Extracts the canonical bucket key from a row JSON object using `catalog` metadata.
#[must_use]
pub fn row_bucket_key(
    catalog: &dyn MigrationTableCatalog,
    table_name: &str,
    row: &Value,
) -> String {
    let column = match table_name {
        "sys_tenant_sync_seq" => "org_id".to_owned(),
        _ => catalog.bucket_column(table_name),
    };
    let id_str = row[column.as_str()]
        .as_str()
        .or_else(|| {
            (table_name == "cmd_receipt")
                .then(|| row["idempotency_key"].as_str())
                .flatten()
        })
        .unwrap_or("000000");
    ulid_bucket_key(id_str).to_owned()
}

/// Two-phase ULID-bucket Merkle tree + `O(1)` incremental XOR digest (`H_table`).
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct TableMerkleVerifier {
    /// Table name.
    pub table_name: String,
    /// Ordered map from ULID bucket key to bucket BLAKE3 digest.
    pub bucket_digests: BTreeMap<String, [u8; 32]>,
    /// Incremental commutative XOR digest across all rows (`H_table`).
    pub xor_digest: [u8; 32],
    /// Live row count for sanity checks.
    pub row_count: usize,
}

impl TableMerkleVerifier {
    /// Creates an empty verifier for `table_name`.
    #[must_use]
    pub fn new(table_name: impl Into<String>) -> Self {
        Self {
            table_name: table_name.into(),
            bucket_digests: BTreeMap::new(),
            xor_digest: [0u8; 32],
            row_count: 0,
        }
    }

    /// Recomputes one bucket digest from row hashes sorted by raw 32-byte value.
    pub fn recompute_bucket(&mut self, bucket_key: &str, sorted_row_hashes: &[[u8; 32]]) {
        if sorted_row_hashes.is_empty() {
            self.bucket_digests.remove(bucket_key);
            return;
        }
        let mut hasher = blake3::Hasher::new();
        hasher.update(b"axioma:bucket-v1:");
        hasher.update(self.table_name.as_bytes());
        hasher.update(b":");
        hasher.update(bucket_key.as_bytes());
        for h in sorted_row_hashes {
            hasher.update(h);
        }
        self.bucket_digests
            .insert(bucket_key.to_owned(), *hasher.finalize().as_bytes());
    }

    /// Commutatively toggles `row_hash` into `xor_digest`.
    pub fn xor_toggle_row(&mut self, row_hash: &[u8; 32]) {
        for (acc, b) in self.xor_digest.iter_mut().zip(row_hash.iter()) {
            *acc ^= *b;
        }
    }

    /// Computes the final table Merkle root `BLAKE3` across all ordered buckets.
    #[must_use]
    pub fn root_blake3(&self) -> [u8; 32] {
        let mut hasher = blake3::Hasher::new();
        hasher.update(b"axioma:table-root-v1:");
        hasher.update(self.table_name.as_bytes());
        for (k, v) in &self.bucket_digests {
            hasher.update(k.as_bytes());
            hasher.update(v);
        }
        *hasher.finalize().as_bytes()
    }
}

/// Precomputes ULID-bucket digests, `xor_digest`, and `row_count` for `rows`.
pub fn precompute_table_buckets(
    catalog: &dyn MigrationTableCatalog,
    table_name: &str,
    rows: &[Value],
) -> Result<TableMerkleVerifier, String> {
    let mut verifier = TableMerkleVerifier::new(table_name);
    let mut buckets: BTreeMap<String, Vec<[u8; 32]>> = BTreeMap::new();

    for row in rows {
        let h = hash_canonical_row_blake3(table_name, row)?;
        verifier.xor_toggle_row(&h);
        verifier.row_count += 1;
        let bkey = row_bucket_key(catalog, table_name, row);
        buckets.entry(bkey).or_default().push(h);
    }

    for (bkey, mut hashes) in buckets {
        hashes.sort_unstable();
        verifier.recompute_bucket(&bkey, &hashes);
    }
    Ok(verifier)
}

/// Verifies that no unvalidated (`convalidated = false`) foreign-key constraints exist in `public`
/// on the target PostgreSQL database.
pub async fn verify_pg_referential_integrity(conn: &mut PgConnection) -> Result<(), PgStoreError> {
    let invalid = sqlx::query(
        "SELECT conname::text AS name
         FROM pg_constraint c
         JOIN pg_namespace n ON n.oid = c.connamespace
         WHERE n.nspname = 'public' AND c.contype = 'f' AND NOT c.convalidated",
    )
    .fetch_all(conn)
    .await
    .map_err(|e| PgStoreError::Backend(format!("verify_pg_referential_integrity: {e}")))?;

    if !invalid.is_empty() {
        let names: Vec<String> = invalid
            .iter()
            .filter_map(|r| r.try_get::<String, _>("name").ok())
            .collect();
        return Err(PgStoreError::CutoverAborted(format!(
            "unvalidated foreign-key constraints detected on target: {}",
            names.join(", ")
        )));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::AxiomaBaselineMigrationCatalog;

    #[test]
    fn merkle_verifier_is_order_independent_and_rejects_raw_numbers()
    -> Result<(), Box<dyn std::error::Error>> {
        let catalog = AxiomaBaselineMigrationCatalog::new();
        let row_raw = serde_json::json!({"id": "doc_01J00000000000000000000001", "minor": 12500});
        assert!(hash_canonical_row_blake3("doc_document", &row_raw).is_err());

        let r1 = stringify_row_numbers(
            serde_json::json!({"id": "doc_01J00000000000000000000001", "minor": 9_007_199_254_740_993_i64}),
        );
        let r2 = stringify_row_numbers(
            serde_json::json!({"id": "doc_01J00000000000000000000002", "minor": 42}),
        );
        let v_fwd = precompute_table_buckets(&catalog, "doc_document", &[r1.clone(), r2.clone()])?;
        let v_rev = precompute_table_buckets(&catalog, "doc_document", &[r2, r1])?;
        assert_eq!(v_fwd.root_blake3(), v_rev.root_blake3());
        assert_eq!(v_fwd.xor_digest, v_rev.xor_digest);
        assert_eq!(v_fwd.row_count, 2);
        assert_eq!(ulid_bucket_key("doc_01JABC99999999999999999999"), "01JABC");
        Ok(())
    }
}
