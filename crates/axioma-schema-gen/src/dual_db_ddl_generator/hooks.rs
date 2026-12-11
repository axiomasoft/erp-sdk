//! PostgreSQL role configuration and vertical-product [`DdlCompilerHooks`] SPI.

use super::TableSpec;

/// PostgreSQL role identifiers used when emitting ownership and privilege DDL blocks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PgRoleNames {
    /// Table owner role (e.g. `"axioma_owner"`).
    pub owner: &'static str,
    /// Primary application RLS role (`"axioma_app"`).
    pub app: &'static str,
    /// Guard / ledger verification role (`"axioma_ledger_guard"`).
    pub guard: &'static str,
    /// Additional runtime/worker roles included in `REVOKE ALL` statements.
    pub revoke_extra: &'static [&'static str],
}

impl PgRoleNames {
    /// Default Axioma platform PostgreSQL roles.
    pub const AXIOMA_DEFAULT: Self = Self {
        owner: "axioma_owner",
        app: "axioma_app",
        guard: "axioma_ledger_guard",
        revoke_extra: &["axioma_runtime", "axioma_worker"],
    };
}

impl Default for PgRoleNames {
    fn default() -> Self {
        Self::AXIOMA_DEFAULT
    }
}

/// Extensibility SPI allowing vertical products to attach domain-specific constraints, RLS
/// overrides, and post-table triggers without polluting Layer 0 `axioma-schema-gen`.
pub trait DdlCompilerHooks: Send + Sync {
    /// PostgreSQL role names for `OWNER TO` and `REVOKE ALL` blocks.
    fn pg_role_names(&self) -> PgRoleNames {
        PgRoleNames::AXIOMA_DEFAULT
    }

    /// Appends extra table-level constraints inside `CREATE TABLE (...)` for PostgreSQL.
    fn append_pg_table_constraints(&self, _spec: &TableSpec, _out: &mut String) {}

    /// Appends extra table-level constraints inside `CREATE TABLE (...)` for SQLite `STRICT`.
    fn append_sqlite_table_constraints(&self, _spec: &TableSpec, _out: &mut String) {}

    /// Appends dialect-specific DDL immediately after `) STRICT;` before indexes.
    fn append_sqlite_after_table(&self, _spec: &TableSpec, _out: &mut String) {}

    /// Optional complete RLS override for special control-plane tables. Returning `true`
    /// short-circuits default RLS and trigger emission for that table.
    fn override_pg_rls(&self, _spec: &TableSpec, _out: &mut String) -> bool {
        false
    }

    /// Appends extra tenant RLS policy clauses after `CALL axioma.install_paired_force_rls(...)`.
    fn append_pg_tenant_policy(&self, _spec: &TableSpec, _out: &mut String) {}

    /// Appends extra PostgreSQL triggers/guards after standard WORM/temporal triggers.
    fn append_pg_after_triggers(&self, _spec: &TableSpec, _out: &mut String) {}

    /// Appends extra SQLite triggers/guards after standard WORM/temporal triggers.
    fn append_sqlite_after_triggers(&self, _spec: &TableSpec, _out: &mut String) {}
}

/// Default no-op [`DdlCompilerHooks`] emitting pure Axioma platform DDL.
#[derive(Debug, Default, Clone, Copy)]
pub struct NoopDdlCompilerHooks;

impl DdlCompilerHooks for NoopDdlCompilerHooks {}
