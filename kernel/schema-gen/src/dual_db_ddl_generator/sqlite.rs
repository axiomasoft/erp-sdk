use super::{
    ColumnSpec, DdlCompilerHooks, DualDbDdlCompiler, LogicalType, MutabilityPolicy,
    NoopDdlCompilerHooks, SchemaGenError, TableSpec, parity,
};

impl DualDbDdlCompiler {
    /// Column declaration used for installation and additive upgrades.
    #[must_use]
    pub fn sqlite_strict_column(c: &ColumnSpec) -> String {
        let (ty_sql, collate_sql, auto_chk) = match c.ty {
            LogicalType::PrefixedUlid => (
                "TEXT",
                " COLLATE BINARY",
                Some(format!(
                    "length({0}) BETWEEN 30 AND 31 AND instr({0}, char(0)) = 0 AND \
                     ({0} GLOB '[a-z][a-z][a-z]_[0-7]*' OR {0} GLOB '[a-z][a-z][a-z][a-z]_[0-7]*') \
                     AND substr({0}, -27, 1) = '_' AND substr({0}, -26) NOT GLOB '*[^0-9A-HJKMNP-TV-Z]*'",
                    c.name
                )),
            ),
            LogicalType::MoneyMinorI64 | LogicalType::QtyMicroI64 | LogicalType::UnixEpochMsI64 => {
                ("INTEGER", "", None)
            }
            LogicalType::QtyScaled11 => (
                "TEXT",
                " COLLATE BINARY",
                Some(format!(
                    "instr(hex({0}), '00') = 0 AND length(CAST({0} AS BLOB)) = length({0}) AND ({0} = '0' OR (length({0}) BETWEEN 1 AND 28 AND substr({0}, 1, 1) BETWEEN '1' AND '9' AND {0} NOT GLOB '*[^0-9]*') OR (length({0}) BETWEEN 2 AND 29 AND substr({0}, 1, 1) = '-' AND substr({0}, 2, 1) BETWEEN '1' AND '9' AND substr({0}, 2) NOT GLOB '*[^0-9]*'))",
                    c.name
                )),
            ),
            LogicalType::BusinessDate => (
                "TEXT",
                " COLLATE BINARY",
                Some(format!(
                    "length({0}) = 10 AND date({0}, '+0 days') IS {0}",
                    c.name
                )),
            ),
            LogicalType::BoolFlag => ("INTEGER", "", Some(format!("{} IN (0, 1)", c.name))),
            LogicalType::SignedJcsText | LogicalType::SearchableJson => {
                ("TEXT", "", Some(format!("json_valid({}) = 1", c.name)))
            }
            LogicalType::CanonicalText => ("TEXT", " COLLATE BINARY", None),
            LogicalType::DigestBlob => ("BLOB", "", None),
            LogicalType::SnapshotXid => ("TEXT", "", None),
        };
        let null_sql = if c.nullable { "" } else { " NOT NULL" };
        let mut checks = Vec::new();
        if let Some(ch) = auto_chk {
            if c.nullable {
                checks.push(format!("({} IS NULL OR ({ch}))", c.name));
            } else {
                checks.push(ch);
            }
        }
        if let Some(ex) = c.extra_check {
            checks.push(ex.to_owned());
        }
        let chk_sql = if checks.is_empty() {
            String::new()
        } else {
            format!(" CHECK ({})", checks.join(" AND "))
        };
        let def_sql = c
            .default_sqlite
            .map_or(String::new(), |d| format!(" DEFAULT {d}"));
        format!(
            "{} {}{}{}{}{}",
            c.name, ty_sql, null_sql, collate_sql, def_sql, chk_sql
        )
    }

    /// Compiles only the `CREATE TABLE ... STRICT;` statement with vertical [`DdlCompilerHooks`].
    pub fn sqlite_table_with_hooks(
        t: &TableSpec,
        hooks: &dyn DdlCompilerHooks,
    ) -> Result<String, SchemaGenError> {
        Self::validate(t)?;
        let mut out = format!("CREATE TABLE IF NOT EXISTS {} (\n", t.name);

        for c in &t.columns {
            out.push_str(&format!("    {},\n", Self::sqlite_strict_column(c)));
        }

        out.push_str(&format!("    PRIMARY KEY ({})", t.primary_key.join(", ")));
        hooks.append_sqlite_table_constraints(t, &mut out);

        for constraint in &t.constraints {
            let clause = constraint.clause_sqlite.unwrap_or(constraint.clause_pg);
            if !clause.trim().is_empty() {
                out.push_str(&format!(",\n    CONSTRAINT {} {}", constraint.name, clause));
            }
        }

        match t.mutability {
            MutabilityPolicy::DeferredSealHeader {
                seal_table,
                key_columns,
            } if seal_table == "fin_entry_seal" && key_columns == ["org_id", "seal_entry_id"] => {
                out.push_str(
                    ",\n    CHECK (seal_entry_id = id),\
                     \n    FOREIGN KEY (org_id, seal_entry_id) \
                     REFERENCES fin_entry_seal (org_id, entry_id) DEFERRABLE INITIALLY DEFERRED",
                );
            }
            MutabilityPolicy::DeferredSealHeader {
                seal_table,
                key_columns,
            } => {
                let cols = key_columns.join(", ");
                out.push_str(&format!(
                    ",\n    CONSTRAINT fk_{n}_{seal_table}_seal FOREIGN KEY ({cols}) \
                     REFERENCES {seal_table} ({cols}) DEFERRABLE INITIALLY DEFERRED",
                    n = t.name,
                ));
            }
            MutabilityPolicy::LedgerSealedHeader => {
                out.push_str(
                    ",\n    CHECK (seal_entry_id = id),\
                     \n    FOREIGN KEY (org_id, seal_entry_id) \
                     REFERENCES fin_entry_seal (org_id, entry_id) DEFERRABLE INITIALLY DEFERRED",
                );
            }
            _ => {}
        }

        if let MutabilityPolicy::TemporalSupersedeOnly {
            valid_from_col,
            valid_to_col,
            ..
        } = t.mutability
        {
            if t.rls.tenant_scoped {
                out.push_str(&format!(
                    ",\n    CHECK ((superseded_by_id IS NULL) = (superseded_at IS NULL)),\
                     \n    CHECK ({vt} IS NULL OR {vt} > {vf}),\
                     \n    FOREIGN KEY (org_id, superseded_by_id) REFERENCES {n} (org_id, id) DEFERRABLE INITIALLY DEFERRED",
                    n = t.name,
                    vf = valid_from_col,
                    vt = valid_to_col,
                ));
            } else {
                out.push_str(&format!(
                    ",\n    CHECK ((superseded_by_id IS NULL) = (superseded_at IS NULL)),\
                     \n    CHECK ({vt} IS NULL OR {vt} > {vf}),\
                     \n    FOREIGN KEY (superseded_by_id) REFERENCES {n} (id) DEFERRABLE INITIALLY DEFERRED",
                    n = t.name,
                    vf = valid_from_col,
                    vt = valid_to_col,
                ));
            }
        }

        out.push_str("\n) STRICT;\n");
        hooks.append_sqlite_after_table(t, &mut out);
        parity::validate_sqlite_text_json_only(&out, t.name)?;
        parity::validate_no_cascade_on_synced(t, &out)?;
        Ok(out)
    }

    /// Compiles a single [`TableSpec`] into deterministic SQLite 3.54+ `STRICT` DDL using default hooks.
    pub fn compile_sqlite_strict(t: &TableSpec) -> Result<String, SchemaGenError> {
        Self::compile_sqlite_strict_with_hooks(t, &NoopDdlCompilerHooks)
    }

    /// Compiles a single [`TableSpec`] into deterministic SQLite 3.54+ `STRICT` DDL, indexes,
    /// WORM / full-column supersede triggers, and vertical-product [`DdlCompilerHooks`].
    pub fn compile_sqlite_strict_with_hooks(
        t: &TableSpec,
        hooks: &dyn DdlCompilerHooks,
    ) -> Result<String, SchemaGenError> {
        let is_envelope = crate::entity_envelope::AxiomaEntityEnvelope::validate_table(t).is_ok();
        let raw_name = if is_envelope {
            Some(format!("_raw_{}", t.name))
        } else {
            None
        };
        let mut out = Self::sqlite_table_with_hooks(t, hooks)?;

        for idx in &t.indexes {
            let uniq = if idx.unique { "UNIQUE " } else { "" };
            let where_sql = idx
                .where_clause
                .map_or(String::new(), |w| format!(" WHERE ({w})"));
            out.push_str(&format!(
                "CREATE {uniq}INDEX IF NOT EXISTS {idx_name} ON {n} ({cols}){where_sql};\n",
                idx_name = idx.name,
                n = t.name,
                cols = idx.columns.join(", "),
            ));
        }

        match t.mutability {
            MutabilityPolicy::AppendOnlyWorm
            | MutabilityPolicy::DeferredSealHeader { .. }
            | MutabilityPolicy::LedgerSealedHeader => {
                out.push_str(&format!(
                    "CREATE TRIGGER IF NOT EXISTS trg_sqlite_worm_{n}_upd BEFORE UPDATE ON {n} \
                     BEGIN SELECT RAISE(ABORT, 'ERR_WORM_IMMUTABLE'); END;\n\
                     CREATE TRIGGER IF NOT EXISTS trg_sqlite_worm_{n}_del BEFORE DELETE ON {n} \
                     BEGIN SELECT RAISE(ABORT, 'ERR_WORM_IMMUTABLE'); END;\n",
                    n = t.name
                ));
            }
            MutabilityPolicy::TemporalSupersedeOnly {
                scope_key_col,
                valid_from_col,
                valid_to_col,
            } => {
                let col_guards: Vec<String> = t
                    .columns
                    .iter()
                    .filter(|c| c.name != "superseded_by_id" && c.name != "superseded_at")
                    .map(|c| format!("NEW.{0} IS NOT OLD.{0}", c.name))
                    .collect();
                let org_match = if t.rls.tenant_scoped {
                    "e.org_id = NEW.org_id AND "
                } else if t.rls.shared_nullable_org {
                    "e.org_id IS NEW.org_id AND "
                } else {
                    ""
                };
                let scope_match = scope_key_col
                    .split(',')
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|c| format!("e.{c} = NEW.{c}"))
                    .collect::<Vec<_>>()
                    .join(" AND ");
                out.push_str(&format!(
                    "CREATE TRIGGER IF NOT EXISTS trg_sqlite_{n}_no_overlap BEFORE INSERT ON {n} FOR EACH ROW \
                     WHEN NEW.superseded_by_id IS NULL BEGIN \
                       SELECT CASE WHEN EXISTS (\
                         SELECT 1 FROM {n} e \
                         WHERE {org_match}{scope_match} AND e.superseded_by_id IS NULL \
                           AND (e.{vt} IS NULL OR NEW.{vf} < e.{vt}) \
                           AND (NEW.{vt} IS NULL OR e.{vf} < NEW.{vt})\
                       ) THEN RAISE(ABORT, 'ERR_TEMPORAL_OVERLAP: 23P01') END; END;\n\
                     CREATE TRIGGER IF NOT EXISTS trg_sqlite_{n}_no_overlap_upd BEFORE UPDATE ON {n} FOR EACH ROW \
                     WHEN NEW.superseded_by_id IS NULL BEGIN \
                       SELECT CASE WHEN EXISTS (\
                         SELECT 1 FROM {n} e \
                         WHERE e.id <> OLD.id AND {org_match}{scope_match} AND e.superseded_by_id IS NULL \
                           AND (e.{vt} IS NULL OR NEW.{vf} < e.{vt}) \
                           AND (NEW.{vt} IS NULL OR e.{vf} < NEW.{vt})\
                       ) THEN RAISE(ABORT, 'ERR_TEMPORAL_OVERLAP: 23P01') END; END;\n\
                     CREATE TRIGGER IF NOT EXISTS trg_sqlite_{n}_supersede_only_v2 BEFORE UPDATE ON {n} FOR EACH ROW \
                     WHEN OLD.superseded_by_id IS NOT NULL OR NEW.superseded_by_id IS NULL \
                       OR NEW.superseded_by_id = OLD.id OR NEW.superseded_at IS NULL OR {guards} \
                     BEGIN SELECT RAISE(ABORT, 'ERR_TEMPORAL_UPDATE_FORBIDDEN'); END;\n\
                     CREATE TRIGGER IF NOT EXISTS trg_sqlite_worm_{n}_del BEFORE DELETE ON {n} \
                     BEGIN SELECT RAISE(ABORT, 'ERR_WORM_IMMUTABLE'); END;\n",
                    n = t.name,
                    vf = valid_from_col,
                    vt = valid_to_col,
                    guards = col_guards.join(" OR "),
                ));
            }
            MutabilityPolicy::MutableTenant { .. } => {}
        }

        if t.rls.shared_nullable_org {
            // A new name installs the stronger trigger even on a previously migrated DB.
            // REPLACE may delete a conflicting row without running DELETE triggers.
            let same_key = t
                .primary_key
                .iter()
                .map(|column| format!("e.{column} IS NEW.{column}"))
                .collect::<Vec<_>>()
                .join(" AND ");
            let delete_guard = if matches!(
                t.mutability,
                MutabilityPolicy::MutableTenant { allow_delete: true }
            ) {
                "OLD.org_id IS NULL"
            } else {
                "1"
            };
            out.push_str(&format!(
                "CREATE TRIGGER IF NOT EXISTS trg_sqlite_shared_global_{n}_upd_v2 BEFORE UPDATE ON {n} FOR EACH ROW \
                 WHEN OLD.org_id IS NULL OR NEW.org_id IS NOT OLD.org_id BEGIN SELECT RAISE(ABORT, 'ERR_SHARED_GLOBAL_ROW_IMMUTABLE'); END;\n\
                 CREATE TRIGGER IF NOT EXISTS trg_sqlite_shared_global_{n}_del_v2 BEFORE DELETE ON {n} FOR EACH ROW \
                 WHEN {delete_guard} BEGIN SELECT RAISE(ABORT, 'ERR_SHARED_GLOBAL_ROW_IMMUTABLE'); END;\n\
                 CREATE TRIGGER IF NOT EXISTS trg_sqlite_shared_global_{n}_ins BEFORE INSERT ON {n} FOR EACH ROW \
                 WHEN EXISTS (SELECT 1 FROM {n} e WHERE {same_key} AND (e.org_id IS NULL OR e.org_id IS NOT NEW.org_id)) \
                 BEGIN SELECT RAISE(ABORT, 'ERR_SHARED_GLOBAL_ROW_IMMUTABLE'); END;\n",
                n = t.name
            ));
        }

        hooks.append_sqlite_after_triggers(t, &mut out);
        if let Some(ref raw) = raw_name {
            out = out.replace(
                &format!("TABLE IF NOT EXISTS {}", t.name),
                &format!("TABLE IF NOT EXISTS {raw}"),
            );
            out = out.replace(&format!("ON {}", t.name), &format!("ON {raw}"));
            out = out.replace(&format!("FROM {}", t.name), &format!("FROM {raw}"));
            crate::entity_envelope::AxiomaEntityEnvelope::append_sqlite_isolated_view(t, &mut out);
        }
        parity::validate_sqlite_text_json_only(&out, t.name)?;
        parity::validate_no_cascade_on_synced(t, &out)?;
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::super::{
        ColumnSpec, DialectScope, DualDbDdlCompiler, LogicalType, MutabilityPolicy, RlsConfig,
        SyncClass, TableSpec,
    };

    fn shared_nullable_catalog() -> TableSpec {
        TableSpec {
            schema: "public",
            name: "ref_shared_catalog",
            columns: vec![
                ColumnSpec::not_null("id", LogicalType::PrefixedUlid),
                ColumnSpec::nullable("org_id", LogicalType::PrefixedUlid),
            ],
            primary_key: vec!["id"],
            mutability: MutabilityPolicy::MutableTenant { allow_delete: true },
            rls: RlsConfig::shared_nullable_org(),
            indexes: vec![],
            sync_class: SyncClass::ClassCMasterData,
            dialect_scope: DialectScope::DualDb,
            constraints: vec![],
        }
    }

    #[test]
    fn sqlite_shared_nullable_org_freezes_org_id_on_update() -> Result<(), String> {
        let sql = DualDbDdlCompiler::compile_sqlite_strict(&shared_nullable_catalog())
            .map_err(|e| e.to_string())?;
        let update = sql
            .split("trg_sqlite_shared_global_")
            .nth(1)
            .ok_or_else(|| "missing shared-nullable update trigger".to_owned())?;
        if !update.contains("BEFORE UPDATE") || !update.contains("NEW.org_id IS NOT OLD.org_id") {
            return Err(format!(
                "SQLite allows promoting or moving org_id; PG WITH CHECK does not:\n{update}"
            ));
        }
        let delete = sql
            .split("trg_sqlite_shared_global_")
            .nth(2)
            .ok_or_else(|| "missing shared-nullable delete trigger".to_owned())?;
        if !delete.contains("OLD.org_id IS NULL") || delete.contains("NEW.org_id") {
            return Err(
                "tenant-owned shared rows must stay deletable; only global rows are frozen"
                    .to_owned(),
            );
        }
        Ok(())
    }
}
