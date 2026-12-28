//! Owned Dual-DB DDL compiler from [`erp_sdk_metadata::MetadataBundle`] and
//! [`erp_sdk_metadata::SchemaEvolutionPlan`] to PostgreSQL 19 (FORCE RLS + InitPlan)
//! and SQLite 3.54 `STRICT` tables (strictly zero `FLOAT`/`REAL`/`DOUBLE`).

use erp_sdk_metadata::{
    AccumulationRegisterSpec, CalculationRegisterSpec, CatalogHierarchyMode, CatalogSpec,
    DeleteBehavior, DocumentSpec, FieldSpec, FieldType, InfoRegisterSpec, MetadataBundle,
    SchemaChange, SchemaEvolutionPlan, TabularSectionSpec,
};
use thiserror::Error;

/// Errors emitted when compiling metadata bundles or evolution plans into Dual-DB DDL.
#[derive(Debug, Error)]
pub enum MetadataCompilerError {
    /// Metadata bundle validation failed before DDL generation.
    #[error("metadata validation failed: {0}")]
    InvalidMetadata(String),
    /// Destructive schema evolution was requested without explicit migration opt-in.
    #[error("destructive schema change forbidden: {0}")]
    DestructiveChangeForbidden(String),
    /// Identifier contains disallowed characters or exceeds PostgreSQL 63-byte limit.
    #[error("invalid SQL identifier `{0}`")]
    InvalidIdentifier(String),
}

/// Owned Dual-DB column specification (no `&'static` leak required).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DualDbColumnSpec {
    /// Lowercase ASCII snake_case SQL column identifier.
    pub name: String,
    /// PostgreSQL 19 column type.
    pub pg_type: String,
    /// SQLite 3.54 STRICT column type (`INTEGER`, `TEXT`, or `BLOB` only).
    pub sqlite_type: String,
    /// Whether `NOT NULL` is enforced.
    pub not_null: bool,
    /// Optional safe literal SQL default expression.
    pub default_sql: Option<String>,
    /// Whether this column is part of the primary key.
    pub primary_key: bool,
    /// Optional target table name for referential integrity hints.
    pub references_table: Option<String>,
    /// Referential delete policy.
    pub on_delete: DeleteBehavior,
}

/// Owned secondary index specification.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DualDbIndexSpec {
    /// Deterministic index name (`<= 63` bytes).
    pub name: String,
    /// Ordered column names.
    pub columns: Vec<String>,
    /// Whether uniqueness is enforced within `(tenant_id, org_id, ...)`.
    pub unique: bool,
}

/// Owned Dual-DB table specification compiled from a metadata object.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DualDbTableSpec {
    /// Logical metadata entity key (e.g. `"trade.receipt"`).
    pub entity_key: String,
    /// Deterministic physical table name (`<= 63` bytes, `ext_*` namespace).
    pub physical_name: String,
    /// Table columns including mandatory `tenant_id` and `org_id`.
    pub columns: Vec<DualDbColumnSpec>,
    /// Composite/secondary indexes.
    pub indexes: Vec<DualDbIndexSpec>,
    /// Whether paired `ENABLE + FORCE ROW LEVEL SECURITY` policies are emitted on PG19.
    pub force_rls: bool,
    /// Whether write-admission and CDC trigger scaffolding is emitted on SQLite STRICT.
    pub sqlite_cdc_trigger: bool,
}

/// Single deterministic migration step emitted from a [`SchemaEvolutionPlan`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SqlMigrationStep {
    /// Human-readable description of the step.
    pub description: String,
    /// Idempotent PostgreSQL 19 DDL statement(s).
    pub pg_sql: String,
    /// Idempotent SQLite 3.54 STRICT DDL statement(s).
    pub sqlite_sql: String,
}

impl DualDbTableSpec {
    /// Renders PostgreSQL 19 `CREATE TABLE`, indexes, and paired `ENABLE + FORCE RLS` policies.
    pub fn render_pg19_sql(&self) -> Result<String, MetadataCompilerError> {
        validate_sql_ident(&self.physical_name)?;
        let mut out = String::new();
        out.push_str("SET LOCAL lock_timeout = '2s';\n");
        out.push_str(&format!(
            "CREATE TABLE IF NOT EXISTS {} (\n",
            self.physical_name
        ));
        let mut pk_cols = Vec::new();
        let mut col_lines = Vec::with_capacity(self.columns.len() + 1);
        for col in &self.columns {
            validate_sql_ident(&col.name)?;
            if col.primary_key {
                pk_cols.push(col.name.as_str());
            }
            let null_kw = if col.not_null { " NOT NULL" } else { "" };
            let def_kw = col
                .default_sql
                .as_deref()
                .map_or_else(String::new, |d| format!(" DEFAULT {d}"));
            let fk_kw = col
                .references_table
                .as_deref()
                .map(|target| {
                    let act = match col.on_delete {
                        DeleteBehavior::Restrict => "RESTRICT",
                        DeleteBehavior::SetNull => "SET NULL",
                        DeleteBehavior::CascadeWithinOwner => "CASCADE",
                    };
                    format!(" REFERENCES {target}(id) ON DELETE {act}")
                })
                .unwrap_or_default();
            col_lines.push(format!(
                "  {} {}{}{}{}",
                col.name, col.pg_type, null_kw, def_kw, fk_kw
            ));
        }
        if !pk_cols.is_empty() {
            col_lines.push(format!("  PRIMARY KEY ({})", pk_cols.join(", ")));
        }
        out.push_str(&col_lines.join(",\n"));
        out.push_str("\n);\n");
        for idx in &self.indexes {
            validate_sql_ident(&idx.name)?;
            let uniq = if idx.unique { "UNIQUE " } else { "" };
            out.push_str(&format!(
                "CREATE {uniq}INDEX IF NOT EXISTS {} ON {} ({});\n",
                idx.name,
                self.physical_name,
                idx.columns.join(", ")
            ));
        }
        if self.force_rls {
            out.push_str(&format!(
                "ALTER TABLE {} ENABLE ROW LEVEL SECURITY;\n",
                self.physical_name
            ));
            out.push_str(&format!(
                "ALTER TABLE {} FORCE ROW LEVEL SECURITY;\n",
                self.physical_name
            ));
            out.push_str(&format!(
                "CREATE POLICY {t}_tenant_isolation ON {t} USING (tenant_id = (SELECT axioma.current_tenant_id()) AND org_id = (SELECT axioma.current_org_id())) WITH CHECK (tenant_id = (SELECT axioma.current_tenant_id()) AND org_id = (SELECT axioma.current_org_id()));\n",
                t = self.physical_name
            ));
        }
        Ok(out)
    }

    /// Renders SQLite 3.54 `STRICT` `CREATE TABLE`, indexes, and CDC/admission triggers.
    pub fn render_sqlite_strict_sql(&self) -> Result<String, MetadataCompilerError> {
        validate_sql_ident(&self.physical_name)?;
        let mut out = String::new();
        out.push_str(&format!(
            "CREATE TABLE IF NOT EXISTS {} (\n",
            self.physical_name
        ));
        let mut pk_cols = Vec::new();
        let mut col_lines = Vec::with_capacity(self.columns.len() + 1);
        for col in &self.columns {
            validate_sql_ident(&col.name)?;
            if matches!(
                col.sqlite_type.as_str(),
                "FLOAT" | "REAL" | "DOUBLE" | "NUMERIC"
            ) {
                return Err(MetadataCompilerError::InvalidMetadata(format!(
                    "floating-point SQLite type `{}` forbidden on `{}.{}`",
                    col.sqlite_type, self.physical_name, col.name
                )));
            }
            if col.primary_key {
                pk_cols.push(col.name.as_str());
            }
            let null_kw = if col.not_null { " NOT NULL" } else { "" };
            let def_kw = col.default_sql.as_deref().map_or_else(String::new, |d| {
                let sq_def = if col.sqlite_type == "INTEGER" && d.eq_ignore_ascii_case("FALSE") {
                    "0"
                } else if col.sqlite_type == "INTEGER" && d.eq_ignore_ascii_case("TRUE") {
                    "1"
                } else {
                    d
                };
                format!(" DEFAULT {sq_def}")
            });
            let fk_kw = col
                .references_table
                .as_deref()
                .map(|target| {
                    let act = match col.on_delete {
                        DeleteBehavior::Restrict => "RESTRICT",
                        DeleteBehavior::SetNull => "SET NULL",
                        DeleteBehavior::CascadeWithinOwner => "RESTRICT",
                    };
                    format!(" REFERENCES {target}(id) ON DELETE {act}")
                })
                .unwrap_or_default();
            col_lines.push(format!(
                "  {} {}{}{}{}",
                col.name, col.sqlite_type, null_kw, def_kw, fk_kw
            ));
        }
        if !pk_cols.is_empty() {
            col_lines.push(format!("  PRIMARY KEY ({})", pk_cols.join(", ")));
        }
        out.push_str(&col_lines.join(",\n"));
        out.push_str("\n) STRICT;\n");
        for idx in &self.indexes {
            validate_sql_ident(&idx.name)?;
            let uniq = if idx.unique { "UNIQUE " } else { "" };
            out.push_str(&format!(
                "CREATE {uniq}INDEX IF NOT EXISTS {} ON {} ({});\n",
                idx.name,
                self.physical_name,
                idx.columns.join(", ")
            ));
        }
        if self.sqlite_cdc_trigger {
            out.push_str(&format!(
                "CREATE TRIGGER IF NOT EXISTS trg_{t}_write_guard BEFORE INSERT ON {t} WHEN NEW.tenant_id = '' OR NEW.org_id = '' BEGIN SELECT RAISE(ABORT, 'tenant_context_required'); END;\n",
                t = self.physical_name
            ));
            out.push_str(&format!(
                "CREATE TRIGGER IF NOT EXISTS trg_{t}_cdc_insert AFTER INSERT ON {t} BEGIN SELECT 1; END;\n",
                t = self.physical_name
            ));
        }
        Ok(out)
    }
}

/// Deterministically derives a safe physical table name (`<= 63` bytes) from a dotted entity key.
#[must_use]
pub fn physical_table_name(entity_key: &str) -> String {
    let mut cleaned = String::with_capacity(entity_key.len() + 4);
    cleaned.push_str("ext_");
    for ch in entity_key.chars() {
        if ch.is_ascii_lowercase() || ch.is_ascii_digit() || ch == '_' {
            cleaned.push(ch);
        } else {
            cleaned.push('_');
        }
    }
    if cleaned.len() <= 63 {
        return cleaned;
    }
    let hash = fnv1a_64_hex(entity_key.as_bytes());
    cleaned.truncate(54);
    cleaned.push('_');
    cleaned.push_str(&hash[..8]);
    cleaned
}

fn fnv1a_64_hex(bytes: &[u8]) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{hash:016x}")
}

fn index_name(table: &str, suffix: &str) -> String {
    let raw = format!("idx_{table}_{suffix}");
    if raw.len() <= 63 {
        return raw;
    }
    let hash = fnv1a_64_hex(raw.as_bytes());
    let mut trimmed = raw;
    trimmed.truncate(54);
    trimmed.push('_');
    trimmed.push_str(&hash[..8]);
    trimmed
}

/// Validates a lowercase ASCII SQL identifier (`[a-z][a-z0-9_]{0,62}`).
pub fn validate_sql_ident(ident: &str) -> Result<(), MetadataCompilerError> {
    let mut chars = ident.chars();
    let Some(first) = chars.next() else {
        return Err(MetadataCompilerError::InvalidIdentifier(ident.to_owned()));
    };
    if ident.len() > 63
        || !first.is_ascii_lowercase()
        || !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_')
    {
        return Err(MetadataCompilerError::InvalidIdentifier(ident.to_owned()));
    }
    Ok(())
}

/// Compiles a validated [`MetadataBundle`] into owned Dual-DB table specifications.
pub fn compile_metadata_to_tables(
    bundle: &MetadataBundle,
) -> Result<Vec<DualDbTableSpec>, MetadataCompilerError> {
    bundle
        .validate()
        .map_err(|e| MetadataCompilerError::InvalidMetadata(e.detail))?;
    let mut tables = Vec::new();
    for cat in &bundle.catalogs {
        compile_catalog(cat, bundle, &mut tables)?;
    }
    for doc in &bundle.documents {
        compile_document(doc, bundle, &mut tables)?;
    }
    for reg in &bundle.accumulation_registers {
        tables.push(compile_accum_register(reg)?);
    }
    for reg in &bundle.info_registers {
        tables.push(compile_info_register(reg)?);
    }
    for reg in &bundle.calculation_registers {
        tables.push(compile_calc_register(reg)?);
    }
    Ok(tables)
}

/// Compiles a [`SchemaEvolutionPlan`] into ordered safe Dual-DB migration steps.
pub fn compile_evolution_plan(
    plan: &SchemaEvolutionPlan,
) -> Result<Vec<SqlMigrationStep>, MetadataCompilerError> {
    plan.validate_safety()
        .map_err(|e| MetadataCompilerError::DestructiveChangeForbidden(e.detail))?;
    let target_tables = compile_metadata_to_tables(&plan.target)?;
    let mut steps = Vec::new();

    for change in &plan.diff.changes {
        match change {
            SchemaChange::AddEntity { entity_key, .. } => {
                if let Some(tbl) = target_tables.iter().find(|t| &t.entity_key == entity_key) {
                    steps.push(SqlMigrationStep {
                        description: format!("create table for `{entity_key}`"),
                        pg_sql: tbl.render_pg19_sql()?,
                        sqlite_sql: tbl.render_sqlite_strict_sql()?,
                    });
                }
            }
            SchemaChange::AddField { owner, field } => {
                let table = physical_table_name(owner);
                let col = field_to_column(field, true, None);
                validate_sql_ident(&table)?;
                validate_sql_ident(&col.name)?;
                let def_pg = safe_default_for_add(&field.field_type, false);
                let def_sq = safe_default_for_add(&field.field_type, true);
                steps.push(SqlMigrationStep {
                    description: format!("add column `{}.{}`", owner, field.key),
                    pg_sql: format!(
                        "SET LOCAL lock_timeout = '2s';\nALTER TABLE {table} ADD COLUMN IF NOT EXISTS {} {} DEFAULT {def_pg};\n",
                        col.name, col.pg_type
                    ),
                    sqlite_sql: format!(
                        "ALTER TABLE {table} ADD COLUMN {} {} DEFAULT {def_sq};\n",
                        col.name, col.sqlite_type
                    ),
                });
            }
            SchemaChange::AddIndex { owner, field_key } => {
                let table = physical_table_name(owner);
                validate_sql_ident(&table)?;
                validate_sql_ident(field_key)?;
                let idx = index_name(&table, field_key);
                steps.push(SqlMigrationStep {
                    description: format!("add index on `{owner}.{field_key}`"),
                    pg_sql: format!(
                        "CREATE INDEX IF NOT EXISTS {idx} ON {table} (tenant_id, org_id, {field_key});\n"
                    ),
                    sqlite_sql: format!(
                        "CREATE INDEX IF NOT EXISTS {idx} ON {table} (tenant_id, org_id, {field_key});\n"
                    ),
                });
            }
            SchemaChange::AddTabularSection { owner, section } => {
                let section_key = format!("{owner}.{}", section.key);
                if let Some(tbl) = target_tables.iter().find(|t| t.entity_key == section_key) {
                    steps.push(SqlMigrationStep {
                        description: format!("create tabular section table `{section_key}`"),
                        pg_sql: tbl.render_pg19_sql()?,
                        sqlite_sql: tbl.render_sqlite_strict_sql()?,
                    });
                }
            }
            SchemaChange::WidenField {
                owner,
                field_key,
                to: FieldType::Text { max_len },
                ..
            } => {
                let table = physical_table_name(owner);
                validate_sql_ident(&table)?;
                validate_sql_ident(field_key)?;
                steps.push(SqlMigrationStep {
                    description: format!("widen text field `{owner}.{field_key}` to {max_len}"),
                    pg_sql: format!(
                        "SET LOCAL lock_timeout = '2s';\nALTER TABLE {table} ALTER COLUMN {field_key} TYPE TEXT;\n"
                    ),
                    sqlite_sql: "-- SQLite STRICT TEXT column already unbounded\n".to_owned(),
                });
            }
            SchemaChange::WidenField { .. } => {
                steps.push(SqlMigrationStep {
                    description: "compatible widening requires no DDL rewrite".to_owned(),
                    pg_sql: String::new(),
                    sqlite_sql: String::new(),
                });
            }
            SchemaChange::DropEntity { entity_key, .. }
            | SchemaChange::DropField {
                owner: entity_key, ..
            }
            | SchemaChange::DropTabularSection {
                owner: entity_key, ..
            }
            | SchemaChange::IncompatibleFieldType {
                owner: entity_key, ..
            }
            | SchemaChange::RequireField {
                owner: entity_key, ..
            } => {
                if !plan.allow_destructive {
                    return Err(MetadataCompilerError::DestructiveChangeForbidden(
                        entity_key.clone(),
                    ));
                }
            }
        }
    }
    Ok(steps)
}

fn base_columns() -> Vec<DualDbColumnSpec> {
    vec![
        col_text_pk("id"),
        col_text_nn("tenant_id"),
        col_text_nn("org_id"),
        DualDbColumnSpec {
            name: "version".to_owned(),
            pg_type: "BIGINT".to_owned(),
            sqlite_type: "INTEGER".to_owned(),
            not_null: true,
            default_sql: Some("1".to_owned()),
            primary_key: false,
            references_table: None,
            on_delete: DeleteBehavior::Restrict,
        },
        DualDbColumnSpec {
            name: "created_at_ms".to_owned(),
            pg_type: "BIGINT".to_owned(),
            sqlite_type: "INTEGER".to_owned(),
            not_null: true,
            default_sql: Some("0".to_owned()),
            primary_key: false,
            references_table: None,
            on_delete: DeleteBehavior::Restrict,
        },
        DualDbColumnSpec {
            name: "updated_at_ms".to_owned(),
            pg_type: "BIGINT".to_owned(),
            sqlite_type: "INTEGER".to_owned(),
            not_null: true,
            default_sql: Some("0".to_owned()),
            primary_key: false,
            references_table: None,
            on_delete: DeleteBehavior::Restrict,
        },
    ]
}

fn col_text_pk(name: &str) -> DualDbColumnSpec {
    DualDbColumnSpec {
        name: name.to_owned(),
        pg_type: "TEXT".to_owned(),
        sqlite_type: "TEXT".to_owned(),
        not_null: true,
        default_sql: None,
        primary_key: true,
        references_table: None,
        on_delete: DeleteBehavior::Restrict,
    }
}

fn col_text_nn(name: &str) -> DualDbColumnSpec {
    DualDbColumnSpec {
        name: name.to_owned(),
        pg_type: "TEXT".to_owned(),
        sqlite_type: "TEXT".to_owned(),
        not_null: true,
        default_sql: None,
        primary_key: false,
        references_table: None,
        on_delete: DeleteBehavior::Restrict,
    }
}

fn col_text_opt(name: &str) -> DualDbColumnSpec {
    DualDbColumnSpec {
        name: name.to_owned(),
        pg_type: "TEXT".to_owned(),
        sqlite_type: "TEXT".to_owned(),
        not_null: false,
        default_sql: None,
        primary_key: false,
        references_table: None,
        on_delete: DeleteBehavior::Restrict,
    }
}

fn field_to_column(
    field: &FieldSpec,
    force_nullable: bool,
    on_delete_override: Option<DeleteBehavior>,
) -> DualDbColumnSpec {
    let (pg_type, sqlite_type) = match &field.field_type {
        FieldType::Text { .. }
        | FieldType::BusinessDate
        | FieldType::Enum { .. }
        | FieldType::Reference { .. }
        | FieldType::JsonObject
        | FieldType::QtyScaled11 => ("TEXT", "TEXT"),
        FieldType::Money | FieldType::QtyMicro | FieldType::TimestampMs | FieldType::Int64 => {
            ("BIGINT", "INTEGER")
        }
        FieldType::Bool => ("BOOLEAN", "INTEGER"),
    };
    DualDbColumnSpec {
        name: field.key.clone(),
        pg_type: pg_type.to_owned(),
        sqlite_type: sqlite_type.to_owned(),
        not_null: field.required && !force_nullable,
        default_sql: None,
        primary_key: false,
        references_table: None,
        on_delete: on_delete_override.unwrap_or(DeleteBehavior::Restrict),
    }
}

fn safe_default_for_add(ft: &FieldType, sqlite: bool) -> &'static str {
    match ft {
        FieldType::Money | FieldType::QtyMicro | FieldType::TimestampMs | FieldType::Int64 => "0",
        FieldType::Bool => {
            if sqlite {
                "0"
            } else {
                "FALSE"
            }
        }
        FieldType::JsonObject => "'{}'",
        _ => "''",
    }
}

fn compile_catalog(
    cat: &CatalogSpec,
    bundle: &MetadataBundle,
    out: &mut Vec<DualDbTableSpec>,
) -> Result<(), MetadataCompilerError> {
    let table = physical_table_name(&cat.key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(col_text_nn("code"));
    columns.push(col_text_nn("label"));
    let mut indexes = vec![DualDbIndexSpec {
        name: index_name(&table, "org_code"),
        columns: vec![
            "tenant_id".to_owned(),
            "org_id".to_owned(),
            "code".to_owned(),
        ],
        unique: true,
    }];
    if cat.hierarchical || cat.hierarchy_mode != CatalogHierarchyMode::None {
        columns.push(col_text_opt("parent_id"));
        columns.push(DualDbColumnSpec {
            name: "is_group".to_owned(),
            pg_type: "BOOLEAN".to_owned(),
            sqlite_type: "INTEGER".to_owned(),
            not_null: true,
            default_sql: Some("FALSE".to_owned()),
            primary_key: false,
            references_table: None,
            on_delete: DeleteBehavior::Restrict,
        });
        indexes.push(DualDbIndexSpec {
            name: index_name(&table, "parent"),
            columns: vec![
                "tenant_id".to_owned(),
                "org_id".to_owned(),
                "parent_id".to_owned(),
            ],
            unique: false,
        });
    }
    if cat.owner_catalog.is_some() {
        columns.push(col_text_nn("owner_id"));
        indexes.push(DualDbIndexSpec {
            name: index_name(&table, "owner"),
            columns: vec![
                "tenant_id".to_owned(),
                "org_id".to_owned(),
                "owner_id".to_owned(),
            ],
            unique: false,
        });
    }
    append_fields_and_indexes(
        &cat.key,
        &table,
        &cat.fields,
        bundle,
        &mut columns,
        &mut indexes,
    );
    out.push(DualDbTableSpec {
        entity_key: cat.key.clone(),
        physical_name: table.clone(),
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    });
    for sec in &cat.tabular_sections {
        out.push(compile_tabular_section(&cat.key, &table, sec, bundle)?);
    }
    Ok(())
}

fn compile_document(
    doc: &DocumentSpec,
    bundle: &MetadataBundle,
    out: &mut Vec<DualDbTableSpec>,
) -> Result<(), MetadataCompilerError> {
    let table = physical_table_name(&doc.key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(col_text_nn("doc_number"));
    columns.push(col_text_nn("economic_date"));
    columns.push(col_text_nn("status"));
    let mut indexes = vec![
        DualDbIndexSpec {
            name: index_name(&table, "org_num"),
            columns: vec![
                "tenant_id".to_owned(),
                "org_id".to_owned(),
                "doc_number".to_owned(),
            ],
            unique: true,
        },
        DualDbIndexSpec {
            name: index_name(&table, "econ_date"),
            columns: vec![
                "tenant_id".to_owned(),
                "org_id".to_owned(),
                "economic_date".to_owned(),
            ],
            unique: false,
        },
    ];
    append_fields_and_indexes(
        &doc.key,
        &table,
        &doc.header_fields,
        bundle,
        &mut columns,
        &mut indexes,
    );
    out.push(DualDbTableSpec {
        entity_key: doc.key.clone(),
        physical_name: table.clone(),
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    });
    for sec in &doc.tabular_sections {
        out.push(compile_tabular_section(&doc.key, &table, sec, bundle)?);
    }
    Ok(())
}

fn compile_tabular_section(
    parent_key: &str,
    parent_table: &str,
    sec: &TabularSectionSpec,
    bundle: &MetadataBundle,
) -> Result<DualDbTableSpec, MetadataCompilerError> {
    let entity_key = format!("{parent_key}.{}", sec.key);
    let table = physical_table_name(&entity_key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(DualDbColumnSpec {
        name: "parent_id".to_owned(),
        pg_type: "TEXT".to_owned(),
        sqlite_type: "TEXT".to_owned(),
        not_null: true,
        default_sql: None,
        primary_key: false,
        references_table: Some(parent_table.to_owned()),
        on_delete: DeleteBehavior::CascadeWithinOwner,
    });
    columns.push(DualDbColumnSpec {
        name: "line_no".to_owned(),
        pg_type: "INTEGER".to_owned(),
        sqlite_type: "INTEGER".to_owned(),
        not_null: true,
        default_sql: None,
        primary_key: false,
        references_table: None,
        on_delete: DeleteBehavior::Restrict,
    });
    let mut indexes = vec![DualDbIndexSpec {
        name: index_name(&table, "parent_line"),
        columns: vec![
            "tenant_id".to_owned(),
            "org_id".to_owned(),
            "parent_id".to_owned(),
            "line_no".to_owned(),
        ],
        unique: true,
    }];
    append_fields_and_indexes(
        &entity_key,
        &table,
        &sec.fields,
        bundle,
        &mut columns,
        &mut indexes,
    );
    Ok(DualDbTableSpec {
        entity_key,
        physical_name: table,
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    })
}

fn compile_accum_register(
    reg: &AccumulationRegisterSpec,
) -> Result<DualDbTableSpec, MetadataCompilerError> {
    let table = physical_table_name(&reg.key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(col_text_nn("source_document_id"));
    columns.push(col_text_nn("economic_date"));
    columns.push(col_text_nn("direction"));
    for f in reg.dimensions.iter().chain(reg.resources.iter()) {
        columns.push(field_to_column(f, false, None));
    }
    let indexes = vec![DualDbIndexSpec {
        name: index_name(&table, "date_doc"),
        columns: vec![
            "tenant_id".to_owned(),
            "org_id".to_owned(),
            "economic_date".to_owned(),
            "source_document_id".to_owned(),
        ],
        unique: false,
    }];
    Ok(DualDbTableSpec {
        entity_key: reg.key.clone(),
        physical_name: table,
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    })
}

fn compile_info_register(reg: &InfoRegisterSpec) -> Result<DualDbTableSpec, MetadataCompilerError> {
    let table = physical_table_name(&reg.key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(col_text_nn("effective_date"));
    if reg.bitemporal {
        columns.push(DualDbColumnSpec {
            name: "known_at_ms".to_owned(),
            pg_type: "BIGINT".to_owned(),
            sqlite_type: "INTEGER".to_owned(),
            not_null: true,
            default_sql: Some("0".to_owned()),
            primary_key: false,
            references_table: None,
            on_delete: DeleteBehavior::Restrict,
        });
    }
    for f in reg.dimensions.iter().chain(reg.attributes.iter()) {
        columns.push(field_to_column(f, false, None));
    }
    let indexes = vec![DualDbIndexSpec {
        name: index_name(&table, "effective"),
        columns: vec![
            "tenant_id".to_owned(),
            "org_id".to_owned(),
            "effective_date".to_owned(),
        ],
        unique: false,
    }];
    Ok(DualDbTableSpec {
        entity_key: reg.key.clone(),
        physical_name: table,
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    })
}

fn compile_calc_register(
    reg: &CalculationRegisterSpec,
) -> Result<DualDbTableSpec, MetadataCompilerError> {
    let table = physical_table_name(&reg.key);
    validate_sql_ident(&table)?;
    let mut columns = base_columns();
    columns.push(col_text_nn("source_document_id"));
    columns.push(col_text_nn("action_period_start"));
    columns.push(col_text_nn("action_period_end"));
    columns.push(col_text_opt("base_period_start"));
    columns.push(col_text_opt("base_period_end"));
    columns.push(DualDbColumnSpec {
        name: "is_storno".to_owned(),
        pg_type: "BOOLEAN".to_owned(),
        sqlite_type: "INTEGER".to_owned(),
        not_null: true,
        default_sql: Some("FALSE".to_owned()),
        primary_key: false,
        references_table: None,
        on_delete: DeleteBehavior::Restrict,
    });
    for f in reg.dimensions.iter().chain(reg.resources.iter()) {
        columns.push(field_to_column(f, false, None));
    }
    let indexes = vec![DualDbIndexSpec {
        name: index_name(&table, "period"),
        columns: vec![
            "tenant_id".to_owned(),
            "org_id".to_owned(),
            "action_period_start".to_owned(),
            "action_period_end".to_owned(),
        ],
        unique: false,
    }];
    Ok(DualDbTableSpec {
        entity_key: reg.key.clone(),
        physical_name: table,
        columns,
        indexes,
        force_rls: true,
        sqlite_cdc_trigger: true,
    })
}

fn append_fields_and_indexes(
    entity_key: &str,
    table: &str,
    fields: &[FieldSpec],
    bundle: &MetadataBundle,
    columns: &mut Vec<DualDbColumnSpec>,
    indexes: &mut Vec<DualDbIndexSpec>,
) {
    for f in fields {
        let on_delete = bundle
            .reference_specs
            .get(&format!("{entity_key}.{}", f.key))
            .map(|r| r.on_delete);
        columns.push(field_to_column(f, false, on_delete));
        if f.indexed || f.unique {
            indexes.push(DualDbIndexSpec {
                name: index_name(table, &f.key),
                columns: vec!["tenant_id".to_owned(), "org_id".to_owned(), f.key.clone()],
                unique: f.unique,
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use erp_sdk_metadata::{
        AccessRequirement, BalanceGuardMode, NumberCollisionPolicy, NumberResetScope,
        NumberingSeriesSpec, plan_evolution,
    };

    #[test]
    fn compiles_dual_db_ddl_with_rls_strict_and_zero_floats()
    -> Result<(), Box<dyn std::error::Error>> {
        let bundle = MetadataBundle {
            catalogs: vec![CatalogSpec {
                key: "trade.item".to_owned(),
                label: "Item".to_owned(),
                hierarchical: true,
                hierarchy_mode: CatalogHierarchyMode::GroupsAndItems,
                owner_catalog: None,
                code_length: 16,
                fields: vec![FieldSpec {
                    key: "title".to_owned(),
                    label: "Title".to_owned(),
                    field_type: FieldType::Text { max_len: 120 },
                    required: true,
                    indexed: true,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                tabular_sections: vec![],
                numbering: None,
                access: AccessRequirement::authenticated(),
            }],
            documents: vec![DocumentSpec {
                key: "trade.order".to_owned(),
                label: "Order".to_owned(),
                numbering: Some(NumberingSeriesSpec {
                    prefix: "ORD-".to_owned(),
                    gapless: true,
                    reset_scope: NumberResetScope::Yearly,
                    min_width: 6,
                    per_org_scope: true,
                    collision_policy: NumberCollisionPolicy::Reject,
                }),
                header_fields: vec![FieldSpec {
                    key: "total".to_owned(),
                    label: "Total".to_owned(),
                    field_type: FieldType::Money,
                    required: true,
                    indexed: false,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                tabular_sections: vec![TabularSectionSpec {
                    key: "lines".to_owned(),
                    label: "Lines".to_owned(),
                    fields: vec![FieldSpec {
                        key: "qty".to_owned(),
                        label: "Qty".to_owned(),
                        field_type: FieldType::QtyMicro,
                        required: true,
                        indexed: false,
                        unique: false,
                        readonly: false,
                        sensitive: false,
                    }],
                    min_rows: 1,
                    max_rows: Some(100),
                }],
                posts_to_ledger: true,
                target_registers: vec![],
                movements: None,
                required_capability: None,
                print_templates: vec![],
                access: AccessRequirement::authenticated(),
            }],
            accumulation_registers: vec![AccumulationRegisterSpec {
                key: "trade.stock".to_owned(),
                label: "Stock".to_owned(),
                kind: erp_sdk_metadata::AccumulationKind::Balances,
                balance_guard: BalanceGuardMode::ForbidNegative,
                dimensions: vec![],
                resources: vec![FieldSpec {
                    key: "qty".to_owned(),
                    label: "Qty".to_owned(),
                    field_type: FieldType::QtyMicro,
                    required: true,
                    indexed: false,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
            }],
            ..MetadataBundle::default()
        };

        let tables = compile_metadata_to_tables(&bundle)?;
        assert_eq!(tables.len(), 4);
        for tbl in &tables {
            let pg = tbl.render_pg19_sql()?;
            let sq = tbl.render_sqlite_strict_sql()?;
            assert!(pg.contains("ENABLE ROW LEVEL SECURITY"));
            assert!(pg.contains("FORCE ROW LEVEL SECURITY"));
            assert!(pg.contains("axioma.current_org_id()"));
            assert!(sq.contains("STRICT;"));
            for banned in ["FLOAT", "REAL", "DOUBLE"] {
                assert!(!pg.contains(banned), "PG DDL contained {banned}");
                assert!(!sq.contains(banned), "SQLite DDL contained {banned}");
            }
        }

        // Additive evolution succeeds; dropping a field without opt-in fails closed.
        let mut v2 = bundle.clone();
        v2.catalogs[0].fields.push(FieldSpec {
            key: "barcode".to_owned(),
            label: "Barcode".to_owned(),
            field_type: FieldType::Text { max_len: 32 },
            required: false,
            indexed: true,
            unique: false,
            readonly: false,
            sensitive: false,
        });
        let plan = plan_evolution(&bundle, &v2, false)?;
        let steps = compile_evolution_plan(&plan)?;
        assert!(!steps.is_empty());
        assert!(steps[0].pg_sql.contains("ADD COLUMN IF NOT EXISTS barcode"));

        let mut bad_v2 = bundle.clone();
        bad_v2.catalogs[0].fields.clear();
        assert!(plan_evolution(&bundle, &bad_v2, false).is_err());
        Ok(())
    }
}
