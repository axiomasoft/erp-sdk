//! Product-injectable table DAG and post-cutover verification SPI traits.

use erp_sdk_ports::BoxFuture;
use erp_sdk_schema_gen::{TableSpec, compose_axioma_baseline_specs};
use erp_sdk_store_pg::PgStoreError;
use erp_sdk_store_sqlite::rusqlite::Connection;
use sqlx::PgConnection;

/// Metadata describing how a single table participates in online mode migration.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MigrationTableMeta {
    /// Physical SQL table name.
    pub table_name: String,
    /// Column name used for deterministic ULID bucket sharding (e.g. `"id"` or `"org_id"`).
    pub bucket_column: String,
    /// Tenant/org filter column name (typically `"org_id"` or `"id"` for `core_organization`).
    pub org_column: String,
    /// JSON/JSONB columns requiring canonical text normalization across PG and SQLite.
    pub json_columns: Vec<String>,
}

/// SPI supplying the ordered migration table DAG and per-table metadata for a vertical product.
pub trait MigrationTableCatalog: Send + Sync {
    /// Ordered table names in topological parent-before-child FK order.
    fn table_dag(&self) -> Vec<String>;

    /// Looks up migration metadata for `table_name`.
    fn table_meta(&self, table_name: &str) -> Option<MigrationTableMeta>;

    /// Returns the ULID bucket column for `table_name` (defaults to `"id"`).
    fn bucket_column(&self, table_name: &str) -> String {
        self.table_meta(table_name)
            .map_or_else(|| "id".to_owned(), |m| m.bucket_column)
    }
}

/// Built-in [`MigrationTableCatalog`] derived from `axioma-schema-gen` baseline platform tables.
#[derive(Debug, Clone)]
pub struct AxiomaBaselineMigrationCatalog {
    specs: Vec<TableSpec>,
}

impl AxiomaBaselineMigrationCatalog {
    /// Builds the catalog from `compose_axioma_baseline_specs()`.
    #[must_use]
    pub fn new() -> Self {
        Self {
            specs: compose_axioma_baseline_specs(),
        }
    }

    /// Builds a catalog from an explicit slice of [`TableSpec`]s.
    #[must_use]
    pub fn from_specs(specs: Vec<TableSpec>) -> Self {
        Self { specs }
    }
}

impl Default for AxiomaBaselineMigrationCatalog {
    fn default() -> Self {
        Self::new()
    }
}

impl MigrationTableCatalog for AxiomaBaselineMigrationCatalog {
    fn table_dag(&self) -> Vec<String> {
        self.specs
            .iter()
            .filter(|s| s.rls.tenant_scoped || s.rls.shared_nullable_org)
            .map(|s| s.name.to_owned())
            .collect()
    }

    fn table_meta(&self, table_name: &str) -> Option<MigrationTableMeta> {
        let spec = self.specs.iter().find(|s| s.name == table_name)?;
        let bucket_column = spec
            .primary_key
            .iter()
            .copied()
            .find(|col| *col != "org_id" && *col != "tenant_account_id")
            .or_else(|| spec.primary_key.first().copied())
            .unwrap_or("id")
            .to_owned();
        let json_columns = spec
            .columns
            .iter()
            .filter(|c| {
                matches!(
                    c.ty,
                    erp_sdk_schema_gen::LogicalType::SearchableJson
                        | erp_sdk_schema_gen::LogicalType::SignedJcsText
                )
            })
            .map(|c| c.name.to_owned())
            .collect();
        Some(MigrationTableMeta {
            table_name: spec.name.to_owned(),
            bucket_column,
            org_column: spec.rls.org_column.to_owned(),
            json_columns,
        })
    }
}

/// Structured result returned by a [`PostCutoverVerifier`].
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PostCutoverCheck {
    /// Human-readable verifier name.
    pub verifier_name: String,
    /// Number of invariants verified.
    pub invariants_checked: usize,
    /// Optional canonical summary digest (lowercase hex).
    pub summary_digest_hex: Option<String>,
}

/// Product-injectable post-cutover domain integrity check SPI (e.g. ledger balance + seals in
/// accounting products, or kitchen/POS shift integrity in hospitality products).
pub trait PostCutoverVerifier: Send + Sync {
    /// Verifies product-specific invariants on the PostgreSQL target inside the cutover TX.
    fn verify_pg<'a>(
        &'a self,
        conn: &'a mut PgConnection,
        org_id: &'a str,
    ) -> BoxFuture<'a, Result<PostCutoverCheck, PgStoreError>>;

    /// Verifies product-specific invariants on the SQLite target before un-fencing.
    fn verify_sqlite(&self, conn: &Connection, org_id: &str) -> Result<PostCutoverCheck, String>;
}

/// Default no-op [`PostCutoverVerifier`] for generic platform migrations.
#[derive(Debug, Default, Clone, Copy)]
pub struct NoopPostCutoverVerifier;

impl PostCutoverVerifier for NoopPostCutoverVerifier {
    fn verify_pg<'a>(
        &'a self,
        _conn: &'a mut PgConnection,
        _org_id: &'a str,
    ) -> BoxFuture<'a, Result<PostCutoverCheck, PgStoreError>> {
        Box::pin(async {
            Ok(PostCutoverCheck {
                verifier_name: "noop".to_owned(),
                invariants_checked: 0,
                summary_digest_hex: None,
            })
        })
    }

    fn verify_sqlite(&self, _conn: &Connection, _org_id: &str) -> Result<PostCutoverCheck, String> {
        Ok(PostCutoverCheck {
            verifier_name: "noop".to_owned(),
            invariants_checked: 0,
            summary_digest_hex: None,
        })
    }
}
