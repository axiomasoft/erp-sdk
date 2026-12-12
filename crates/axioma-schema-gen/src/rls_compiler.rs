//! Paired `ENABLE + FORCE RLS` SQL compiler (`axg_*` policies, `axioma.install_paired_force_rls`,
//! shared nullable-org policies, and deterministic migration compilers).

use crate::dual_db_ddl_generator::{
    DdlCompilerHooks, DialectScope, DualDbDdlCompiler, MutabilityPolicy, NoopDdlCompilerHooks,
    PgRoleNames, SchemaGenError, TableSpec,
};

/// Deterministic compiled output of a Dual-DB migration build.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RlsCompiledArtifact {
    /// Complete PostgreSQL 19.0 baseline tables + Paired `FORCE RLS` migration SQL.
    pub pg19_sql: String,
    /// Complete SQLite 3.54+ `STRICT` parity migration SQL.
    pub sqlite_sql: String,
    /// Total number of tables compiled from the single-source manifest.
    pub table_count: usize,
}

fn revoke_list(roles: PgRoleNames) -> String {
    let mut all = vec!["PUBLIC", roles.app, roles.guard];
    all.extend_from_slice(roles.revoke_extra);
    all.join(", ")
}

/// Compiles the PostgreSQL 19.0 ownership, privilege, and Paired `FORCE RLS` block for `t`
/// using default Axioma platform roles and hooks.
#[must_use]
pub fn compile_pg19_rls_block(t: &TableSpec) -> String {
    compile_pg19_rls_block_with_hooks(t, &NoopDdlCompilerHooks)
}

/// Compiles the PostgreSQL 19.0 ownership, privilege, and Paired `FORCE RLS` block for `t`
/// parameterized by [`DdlCompilerHooks`].
#[must_use]
pub fn compile_pg19_rls_block_with_hooks(t: &TableSpec, hooks: &dyn DdlCompilerHooks) -> String {
    let roles = hooks.pg_role_names();
    let owner = roles.owner;
    let app = roles.app;
    let guard = roles.guard;
    let revoke = revoke_list(roles);

    if t.rls.shared_nullable_org {
        let s = t.schema;
        let n = t.name;
        let own = "(SELECT axioma.current_org_id())";
        let grants = match t.mutability {
            MutabilityPolicy::MutableTenant { allow_delete: true } => {
                "SELECT, INSERT, UPDATE, DELETE"
            }
            policy if policy.is_append_only() => "SELECT, INSERT",
            _ => "SELECT, INSERT, UPDATE",
        };
        let actor = "(SELECT axioma.current_actor_id()) IS NOT NULL";
        let writer = "COALESCE((SELECT axioma.current_active_persona()), '') NOT IN ('external_auditor', 'builtin.auditor') \
                      AND NOT (SELECT axioma.is_sandbox())";
        format!(
            "ALTER TABLE {s}.{n} OWNER TO {owner};\n\
             REVOKE ALL ON TABLE {s}.{n} FROM {revoke};\n\
             GRANT {grants} ON TABLE {s}.{n} TO {app};\n\
             GRANT SELECT ON TABLE {s}.{n} TO {guard};\n\
             ALTER TABLE {s}.{n} ENABLE ROW LEVEL SECURITY;\n\
             ALTER TABLE {s}.{n} FORCE ROW LEVEL SECURITY;\n\
             DROP POLICY IF EXISTS axg_tenant ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_select ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_insert ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_update ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_delete ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_guard_tenant ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_guard_scope ON {s}.{n};\n\
             CREATE POLICY axg_tenant ON {s}.{n} AS RESTRICTIVE FOR ALL TO {app} \
             USING (org_id IS NULL OR org_id = {own}) WITH CHECK (org_id IS NOT NULL AND org_id = {own});\n\
             CREATE POLICY axg_scope_select ON {s}.{n} AS PERMISSIVE FOR SELECT TO {app} USING ({actor});\n\
             CREATE POLICY axg_scope_insert ON {s}.{n} AS PERMISSIVE FOR INSERT TO {app} \
             WITH CHECK ({actor} AND {writer});\n\
             CREATE POLICY axg_scope_update ON {s}.{n} AS PERMISSIVE FOR UPDATE TO {app} \
             USING ({actor} AND {writer} AND org_id IS NOT NULL) WITH CHECK ({actor} AND {writer} AND org_id IS NOT NULL);\n\
             CREATE POLICY axg_scope_delete ON {s}.{n} AS PERMISSIVE FOR DELETE TO {app} \
             USING ({actor} AND {writer} AND org_id IS NOT NULL);\n\
             CREATE POLICY axg_guard_tenant ON {s}.{n} AS RESTRICTIVE FOR ALL TO {guard} \
             USING (org_id IS NULL OR org_id = {own}) WITH CHECK (org_id IS NOT NULL AND org_id = {own});\n\
             CREATE POLICY axg_guard_scope ON {s}.{n} AS PERMISSIVE FOR ALL TO {guard} \
             USING ({own} IS NOT NULL) WITH CHECK (org_id IS NOT NULL AND org_id = {own});\n\
             DROP TRIGGER IF EXISTS trg_shared_global_immutable_{n} ON {s}.{n};\n\
             CREATE TRIGGER trg_shared_global_immutable_{n} BEFORE UPDATE OR DELETE ON {s}.{n} \
             FOR EACH ROW EXECUTE FUNCTION axioma.fn_guard_shared_global_row_immutable();\n"
        )
    } else if t.rls.tenant_scoped && t.rls.tenant_account_scoped {
        let s = t.schema;
        let n = t.name;
        let col = t.rls.org_column;
        let worm = t.mutability.is_append_only();
        let allow_del = matches!(
            t.mutability,
            MutabilityPolicy::MutableTenant { allow_delete: true }
        );
        let own = "(SELECT axioma.current_tenant_id())";
        let actor = "(SELECT axioma.current_actor_id()) IS NOT NULL";
        let writer = "COALESCE((SELECT axioma.current_active_persona()), '') NOT IN ('external_auditor', 'builtin.auditor') \
                      AND NOT (SELECT axioma.is_sandbox())";
        let grants = if worm {
            format!(
                "GRANT SELECT, INSERT ON TABLE {s}.{n} TO {app};\n\
                 GRANT SELECT ON TABLE {s}.{n} TO {guard};\n"
            )
        } else {
            let del = if allow_del { ", DELETE" } else { "" };
            format!(
                "GRANT SELECT, INSERT, UPDATE{del} ON TABLE {s}.{n} TO {app};\n\
                 GRANT SELECT, INSERT, UPDATE ON TABLE {s}.{n} TO {guard};\n"
            )
        };
        let (upd_using, upd_check, del_using) = if worm {
            ("FALSE".to_owned(), "FALSE".to_owned(), "FALSE".to_owned())
        } else {
            let u = format!("{actor} AND {writer}");
            let uc = format!("{col} = {own} AND {writer}");
            let d = if allow_del {
                u.clone()
            } else {
                "FALSE".to_owned()
            };
            (u, uc, d)
        };
        format!(
            "ALTER TABLE {s}.{n} OWNER TO {owner};\n\
             REVOKE ALL ON TABLE {s}.{n} FROM {revoke};\n\
             {grants}\
             ALTER TABLE {s}.{n} ENABLE ROW LEVEL SECURITY;\n\
             ALTER TABLE {s}.{n} FORCE ROW LEVEL SECURITY;\n\
             DROP POLICY IF EXISTS axg_tenant ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_select ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_insert ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_update ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_scope_delete ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_guard_tenant ON {s}.{n};\n\
             DROP POLICY IF EXISTS axg_guard_scope ON {s}.{n};\n\
             CREATE POLICY axg_tenant ON {s}.{n} AS RESTRICTIVE FOR ALL TO {app} \
             USING ({col} = {own}) WITH CHECK ({col} = {own});\n\
             CREATE POLICY axg_scope_select ON {s}.{n} AS PERMISSIVE FOR SELECT TO {app} USING ({actor});\n\
             CREATE POLICY axg_scope_insert ON {s}.{n} AS PERMISSIVE FOR INSERT TO {app} WITH CHECK ({actor} AND {writer});\n\
             CREATE POLICY axg_scope_update ON {s}.{n} AS PERMISSIVE FOR UPDATE TO {app} USING ({upd_using}) WITH CHECK ({upd_check});\n\
             CREATE POLICY axg_scope_delete ON {s}.{n} AS PERMISSIVE FOR DELETE TO {app} USING ({del_using});\n\
             CREATE POLICY axg_guard_tenant ON {s}.{n} AS RESTRICTIVE FOR ALL TO {guard} \
             USING ({col} = {own}) WITH CHECK ({col} = {own});\n\
             CREATE POLICY axg_guard_scope ON {s}.{n} AS PERMISSIVE FOR ALL TO {guard} \
             USING ({own} IS NOT NULL) WITH CHECK ({col} = {own});\n"
        )
    } else if t.rls.tenant_scoped {
        let worm = t.mutability.is_append_only();
        let allow_del = matches!(
            t.mutability,
            MutabilityPolicy::MutableTenant { allow_delete: true }
        );
        let dir_arg = t
            .rls
            .direction_column
            .map_or_else(|| "NULL".to_owned(), |c| format!("'{c}'"));
        let sens_arg = t
            .rls
            .sensitive_column
            .map_or_else(|| "NULL".to_owned(), |c| format!("'{c}'"));
        let mut policy = format!(
            "CALL axioma.install_paired_force_rls('{}', '{}', '{}', {}, {}, {}, {}, {});\n",
            t.schema,
            t.name,
            t.rls.org_column,
            dir_arg,
            sens_arg,
            worm,
            allow_del,
            t.rls.allow_in_sandbox
        );
        hooks.append_pg_tenant_policy(t, &mut policy);
        if t.rls.allow_in_sandbox
            && t.columns.iter().any(|c| c.name == "is_sandbox")
            && (t.name.starts_with("cst_")
                || t.name.starts_with("studio_")
                || t.name == "ext_physical_name_map"
                || t.name.starts_with("plg_"))
        {
            policy.push_str(&compile_studio_branch_policy(t.schema, t.name));
        }
        policy
    } else {
        format!(
            "ALTER TABLE {s}.{n} OWNER TO {owner};\n\
             REVOKE ALL ON TABLE {s}.{n} FROM {revoke};\n\
             GRANT SELECT ON TABLE {s}.{n} TO {app}, {guard};\n",
            s = t.schema,
            n = t.name
        )
    }
}

/// Emits the restrictive `studio_branch` sandbox isolation policy for Studio and promoted tables.
#[must_use]
pub fn compile_studio_branch_policy(schema: &str, table: &str) -> String {
    format!(
        "DROP POLICY IF EXISTS studio_branch ON {schema}.{table};\n\
         CREATE POLICY studio_branch ON {schema}.{table} AS RESTRICTIVE FOR ALL TO axioma_app \
         USING (is_sandbox = (SELECT axioma.is_sandbox())) \
         WITH CHECK (is_sandbox = (SELECT axioma.is_sandbox()));\n"
    )
}

/// PostgreSQL prerequisites for the default role names. Run as the database
/// installer before applying the generated baseline to an empty database.
pub const PG19_PREREQUISITES: &str = include_str!("../sql/pg19_prerequisites.sql");

/// Compiles a deterministic PostgreSQL 19.0 migration from `specs` using default Axioma hooks.
pub fn compile_all_pg19_migration(specs: &[TableSpec]) -> Result<String, SchemaGenError> {
    compile_all_pg19_migration_with_hooks(specs, &NoopDdlCompilerHooks)
}

/// Compiles a deterministic PostgreSQL 19.0 migration from `specs` using custom [`DdlCompilerHooks`].
pub fn compile_all_pg19_migration_with_hooks(
    specs: &[TableSpec],
    hooks: &dyn DdlCompilerHooks,
) -> Result<String, SchemaGenError> {
    let mut out = String::from(
        "-- =============================================================================\n\
         -- AUTO-GENERATED BY `axioma-schema-gen` — DO NOT HAND-EDIT!\n\
         -- Axioma Platform ERP SDK — Baseline Tables & Paired ENABLE + FORCE RLS\n\
         -- Single-Source Parity: `PG 19.0` === `SQLite 3.54+ STRICT` (`T01..T14`)\n\
         -- =============================================================================\n\n\
         BEGIN;\n\n",
    );

    for spec in specs
        .iter()
        .filter(|s| s.dialect_scope != DialectScope::SqliteOnly)
    {
        out.push_str(&format!("-- Table: {}.{}\n", spec.schema, spec.name));
        out.push_str(&DualDbDdlCompiler::compile_pg19_with_hooks(spec, hooks)?);
        out.push('\n');
    }

    out.push_str("COMMIT;\n");
    Ok(out)
}

/// Compiles a deterministic SQLite 3.54+ `STRICT` migration from `specs` using default Axioma hooks.
pub fn compile_all_sqlite_migration(specs: &[TableSpec]) -> Result<String, SchemaGenError> {
    compile_all_sqlite_migration_with_hooks(specs, &NoopDdlCompilerHooks)
}

/// Compiles a deterministic SQLite 3.54+ `STRICT` migration from `specs` using custom [`DdlCompilerHooks`].
pub fn compile_all_sqlite_migration_with_hooks(
    specs: &[TableSpec],
    hooks: &dyn DdlCompilerHooks,
) -> Result<String, SchemaGenError> {
    let mut out = String::from(
        "-- =============================================================================\n\
         -- AUTO-GENERATED BY `axioma-schema-gen` — DO NOT HAND-EDIT!\n\
         -- Axioma Platform ERP SDK — Baseline Tables SQLite 3.54+ STRICT (`T01..T14`)\n\
         -- =============================================================================\n\n\
         PRAGMA foreign_keys = ON;\nPRAGMA recursive_triggers = ON;\n\n",
    );

    for spec in specs
        .iter()
        .filter(|s| s.dialect_scope != DialectScope::PostgresOnly)
    {
        out.push_str(&format!("-- Table: {}\n", spec.name));
        out.push_str(&DualDbDdlCompiler::compile_sqlite_strict_with_hooks(
            spec, hooks,
        )?);
        out.push('\n');
    }

    Ok(out)
}
