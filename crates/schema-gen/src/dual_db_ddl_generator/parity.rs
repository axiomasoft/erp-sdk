//! `SyncClass`, `DialectScope`, 3-Tier HR PII Vault hooks, named constraints,
//! text-only JSON wire, and `Pg18Compat` SQL parity guards.

use super::namespace::is_valid_sql_ident;
use super::{LogicalType, MutabilityPolicy, RlsConfig, SchemaGenError, TableSpec};

/// Replication durability and conflict-resolution class required on every [`TableSpec`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SyncClass {
    /// Class A: Append-only sealed ledger and WORM audit records (never mutated in place).
    ClassALedgerWorm,
    /// Class B: Primary business documents and transactional drafts (soft-tombstone sync).
    ClassBDocuments,
    /// Class C: Shared reference catalogs and master data (soft-tombstone sync).
    ClassCMasterData,
    /// Class D: Locally derived projections, caches, or single-engine sync control tables.
    ClassDLocalDerived,
}

impl SyncClass {
    /// Single-letter canonical sync class code (`"A"`, `"B"`, `"C"`, or `"D"`).
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::ClassALedgerWorm => "A",
            Self::ClassBDocuments => "B",
            Self::ClassCMasterData => "C",
            Self::ClassDLocalDerived => "D",
        }
    }

    /// Returns `true` for replicated classes (`A`, `B`, `C`) where `ON DELETE CASCADE` is banned.
    #[must_use]
    pub const fn is_synced(self) -> bool {
        matches!(
            self,
            Self::ClassALedgerWorm | Self::ClassBDocuments | Self::ClassCMasterData
        )
    }

    /// Deterministic default classification for legacy helper constructors.
    #[must_use]
    pub fn infer_for_baseline(name: &str, mutability: MutabilityPolicy, rls: RlsConfig) -> Self {
        if name.starts_with("rpt_")
            || name.starts_with("sync_")
            || name.starts_with("accum_")
            || name.starts_with("mode_")
            || name.starts_with("local_")
            || name.starts_with("cmd_")
            || name == "auth_jti_seen"
        {
            return Self::ClassDLocalDerived;
        }
        if mutability.is_append_only() {
            return Self::ClassALedgerWorm;
        }
        if !rls.tenant_scoped
            || name.starts_with("ref_")
            || name.starts_with("core_")
            || name.starts_with("party_")
            || name.starts_with("cat_")
            || name.starts_with("authz_")
            || name.starts_with("tax_")
            || name.starts_with("regc_")
            || name.starts_with("reg_")
            || name.starts_with("ext_")
            || name.starts_with("studio_")
            || name.starts_with("reghub_")
            || name.starts_with("grp_perimeter")
            || name.starts_with("grp_ownership")
            || name.starts_with("grp_sku")
            || name.starts_with("hr_")
            || name.starts_with("fa_")
            || name.starts_with("fin_account")
            || name.starts_with("fin_coa")
            || name.starts_with("fin_dimension")
            || name.starts_with("fin_fiscal")
            || name.starts_with("fin_accounting_period")
            || name.starts_with("fin_contract_fx")
            || name.starts_with("fin_settlement_account_role")
            || name.starts_with("fin_period_lock")
            || name.starts_with("fin_tax_period_lock")
        {
            return Self::ClassCMasterData;
        }
        Self::ClassBDocuments
    }
}

/// Target engine compilation scope for a [`TableSpec`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum DialectScope {
    /// Emitted identically on both PostgreSQL (`Pg18Compat`) and SQLite3MC `STRICT`.
    #[default]
    DualDb,
    /// Server-side PostgreSQL only (e.g. `sync_tenant_seq`, `sync_devices`, `sync_changelog`).
    PostgresOnly,
    /// Desktop/Mobile client-side SQLite3MC `STRICT` only (e.g. `sync_state`, `sync_license_hwm`).
    SqliteOnly,
}

/// Column-level semantic tag overriding or annotating DDL parity without expanding `LogicalType`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ColumnSemantic {
    /// Rust-computed Unicode NFC + case-fold `search_norm TEXT` column.
    SearchNorm,
    /// N-2 Expand-Contract `_unknown_fields TEXT` sparse-delta JSON column (text-only wire).
    UnknownFieldsJson,
    /// Fixed `10^-10` FX rate (`NUMERIC(20, 10)` on PG, canonical decimal `TEXT` on SQLite STRICT).
    FxRateNumeric,
}

/// 3-Tier HR PII Vault encryption classification attached to `#[pii]` columns.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PiiTier {
    /// Tier 2: Envelope-encrypted in Rust memory (`HR_DEK` + `dek_version`) with optional `pii_bidx`.
    Tier2EnvelopeEncrypted,
    /// Tier 3: Strict E2EE where `HR_KEK` never leaves client devices; DB relays opaque `BYTEA`/`BLOB`.
    Tier3StrictE2ee,
}

/// Column-level `#[pii]` metadata enforcing 3-Tier HR PII Vault schema hooks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct PiiColumnMeta {
    /// Vault encryption tier.
    pub tier: PiiTier,
    /// Optional blind-index column on the same table (e.g. `Some("pii_bidx")`).
    pub blind_index_col: Option<&'static str>,
}

/// Explicitly named table-level constraint (`CONSTRAINT <name> <clause>`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NamedConstraint {
    /// Valid lowercase SQL constraint identifier (`^[a-z][a-z0-9_]{1,62}$`).
    pub name: &'static str,
    /// PostgreSQL (`Pg18Compat`) constraint clause (e.g. `FOREIGN KEY (...) REFERENCES ...`).
    pub clause_pg: &'static str,
    /// Optional SQLite clause; `None` reuses `clause_pg`, `Some("")` omits PG-only GiST on SQLite.
    pub clause_sqlite: Option<&'static str>,
}

impl NamedConstraint {
    /// Constructs a named constraint shared verbatim across PostgreSQL and SQLite3MC `STRICT`.
    #[must_use]
    pub const fn dual(name: &'static str, clause: &'static str) -> Self {
        Self {
            name,
            clause_pg: clause,
            clause_sqlite: None,
        }
    }

    /// Constructs a PostgreSQL-only named constraint (e.g. `EXCLUDE USING gist`).
    #[must_use]
    pub const fn pg_only(name: &'static str, clause_pg: &'static str) -> Self {
        Self {
            name,
            clause_pg,
            clause_sqlite: Some(""),
        }
    }

    /// Constructs a named constraint with dialect-specific SQLite clause.
    #[must_use]
    pub const fn dialect(
        name: &'static str,
        clause_pg: &'static str,
        clause_sqlite: &'static str,
    ) -> Self {
        Self {
            name,
            clause_pg,
            clause_sqlite: Some(clause_sqlite),
        }
    }
}

fn is_sql_ident_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_' || b == b'.'
}

/// Lowercases SQL and blanks comments plus quoted literals so keyword gates cannot be
/// fooled by whitespace, nor tripped by the same words inside strings or comments.
fn mask_sql_literals(sql: &str) -> String {
    let chars: Vec<char> = sql.chars().collect();
    let mut out = String::with_capacity(sql.len());
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if c == '-' && chars.get(i + 1) == Some(&'-') {
            while i < chars.len() && chars[i] != '\n' {
                out.push(' ');
                i += 1;
            }
            continue;
        }
        if c == '/' && chars.get(i + 1) == Some(&'*') {
            out.push(' ');
            out.push(' ');
            i += 2;
            while i < chars.len() && !(chars[i] == '*' && chars.get(i + 1) == Some(&'/')) {
                out.push(if chars[i] == '\n' { '\n' } else { ' ' });
                i += 1;
            }
            if i < chars.len() {
                out.push(' ');
                out.push(' ');
                i += 2;
            }
            continue;
        }
        if c == '\'' {
            out.push(' ');
            i += 1;
            while i < chars.len() {
                if chars[i] == '\'' {
                    if chars.get(i + 1) == Some(&'\'') {
                        out.push(' ');
                        out.push(' ');
                        i += 2;
                        continue;
                    }
                    out.push(' ');
                    i += 1;
                    break;
                }
                out.push(if chars[i] == '\n' { '\n' } else { ' ' });
                i += 1;
            }
            continue;
        }
        if c == '$'
            && let Some(end) = dollar_quote_end(&chars, i)
        {
            while i < end {
                out.push(if chars[i] == '\n' { '\n' } else { ' ' });
                i += 1;
            }
            continue;
        }
        out.push(c.to_ascii_lowercase());
        i += 1;
    }
    out
}

fn dollar_quote_end(chars: &[char], start: usize) -> Option<usize> {
    let mut tag_end = start + 1;
    if chars.get(tag_end).is_some_and(|c| c.is_ascii_digit()) {
        return None;
    }
    while chars
        .get(tag_end)
        .is_some_and(|c| c.is_ascii_alphanumeric() || *c == '_')
    {
        tag_end += 1;
    }
    if chars.get(tag_end) != Some(&'$') {
        return None;
    }
    let opener_len = tag_end - start + 1;
    let mut cursor = tag_end + 1;
    while cursor + opener_len <= chars.len() {
        if chars[cursor..cursor + opener_len] == chars[start..start + opener_len] {
            return Some(cursor + opener_len);
        }
        cursor += 1;
    }
    Some(chars.len())
}

/// Lowercase SQL identifiers outside comments and literals (dots stay inside the token).
pub(super) fn sql_code_idents(sql: &str) -> Vec<String> {
    mask_sql_literals(sql)
        .split(|c: char| !(c.is_ascii_alphanumeric() || c == '_' || c == '.'))
        .filter(|token| !token.is_empty())
        .map(str::to_owned)
        .collect()
}

fn has_ident_seq(sql: &str, seq: &[&str]) -> bool {
    let idents = sql_code_idents(sql);
    idents
        .windows(seq.len())
        .any(|window| window.iter().zip(seq.iter()).all(|(got, want)| got == want))
}

fn json_valid_permits_jsonb(masked_lower: &str) -> bool {
    let bytes = masked_lower.as_bytes();
    let needle = b"json_valid";
    let mut i = 0;
    while i + needle.len() <= bytes.len() {
        if bytes[i..i + needle.len()] == *needle {
            let before_ok = i == 0 || !is_sql_ident_byte(bytes[i - 1]);
            let after = i + needle.len();
            let after_ok = after >= bytes.len() || !is_sql_ident_byte(bytes[after]);
            if before_ok && after_ok {
                let mut j = after;
                if i > 0
                    && matches!(
                        (bytes[i - 1], bytes.get(j)),
                        (b'"', Some(b'"')) | (b'`', Some(b'`')) | (b'[', Some(b']'))
                    )
                {
                    j += 1;
                }
                while j < bytes.len() && bytes[j].is_ascii_whitespace() {
                    j += 1;
                }
                if j < bytes.len()
                    && bytes[j] == b'('
                    && second_call_arg(&masked_lower[j + 1..]).is_some_and(arg_allows_jsonb)
                {
                    return true;
                }
            }
            i = after;
            continue;
        }
        i += 1;
    }
    false
}

fn second_call_arg(args: &str) -> Option<&str> {
    let mut depth = 0i32;
    let mut commas = 0i32;
    let mut second_start = None;
    for (idx, ch) in args.char_indices() {
        match ch {
            '(' => depth += 1,
            ')' if depth == 0 => {
                return second_start.map(|start| &args[start..idx]);
            }
            ')' => depth -= 1,
            ',' if depth == 0 => {
                commas += 1;
                if commas == 1 {
                    second_start = Some(idx + ch.len_utf8());
                } else if commas == 2 {
                    return second_start.map(|start| &args[start..idx]);
                }
            }
            _ => {}
        }
    }
    None
}

fn arg_allows_jsonb(arg: &str) -> bool {
    let token = arg.trim();
    if token.is_empty() {
        return true;
    }
    let value = token.strip_prefix("0x").map_or_else(
        || token.parse::<u32>().ok(),
        |hex| u32::from_str_radix(hex, 16).ok(),
    );
    match value {
        Some(flags) => flags & 0x0C != 0,
        None => true,
    }
}

/// Enforces `Pg18Compat` SQL baseline (forbids `FOR PORTION OF` which did not ship in PG 19.0
/// and fails on Postgres Pro 18 / Tantor 18).
pub fn validate_pg18_compat(sql: &str, table: &str) -> Result<(), SchemaGenError> {
    if has_ident_seq(sql, &["for", "portion", "of"]) {
        return Err(SchemaGenError::InvalidTableSpec {
            table: table.to_owned(),
            detail: "Pg18Compat forbids `FOR PORTION OF`; use btree_gist EXCLUDE USING gist / WITHOUT OVERLAPS + explicit slice splitting".to_owned(),
        });
    }
    Ok(())
}

/// Enforces text-only JSON wire on SQLite3MC `STRICT` (forbids raw binary SQLite `JSONB`).
pub fn validate_sqlite_text_json_only(sql: &str, table: &str) -> Result<(), SchemaGenError> {
    let masked = mask_sql_literals(sql);
    let jsonb_token = masked
        .split(|c: char| !(c.is_ascii_alphanumeric() || c == '_' || c == '.'))
        .any(|token| {
            token
                .split('.')
                .any(|part| part == "jsonb" || part.starts_with("jsonb_"))
        });
    if jsonb_token || json_valid_permits_jsonb(&masked) {
        return Err(SchemaGenError::InvalidTableSpec {
            table: table.to_owned(),
            detail: "SQLite binary JSONB is forbidden on wire; use RFC 8259 text JSON (`json_valid(col) = 1`)".to_owned(),
        });
    }
    Ok(())
}

/// Enforces `ON DELETE CASCADE` ban on synced tables (`ClassA`, `ClassB`, `ClassC`).
pub fn validate_no_cascade_on_synced(t: &TableSpec, ddl: &str) -> Result<(), SchemaGenError> {
    if t.sync_class.is_synced() && has_ident_seq(ddl, &["on", "delete", "cascade"]) {
        return Err(SchemaGenError::InvalidTableSpec {
            table: t.name.to_owned(),
            detail: format!(
                "synced table (SyncClass::{}) forbids ON DELETE CASCADE; use soft tombstone `is_deleted`",
                t.sync_class.code()
            ),
        });
    }
    Ok(())
}

/// Validates `SyncClass`, named constraints, and `#[pii]` 3-Tier HR PII Vault hooks on a [`TableSpec`].
pub fn validate_parity_rules(t: &TableSpec) -> Result<(), SchemaGenError> {
    if t.sync_class == SyncClass::ClassALedgerWorm
        && matches!(
            t.mutability,
            MutabilityPolicy::MutableTenant { allow_delete: true }
        )
    {
        return Err(SchemaGenError::InvalidTableSpec {
            table: t.name.to_owned(),
            detail: "SyncClass::ClassALedgerWorm cannot permit physical DELETE".to_owned(),
        });
    }
    for c in &t.constraints {
        if !is_valid_sql_ident(c.name) || c.clause_pg.trim().is_empty() {
            return Err(SchemaGenError::InvalidTableSpec {
                table: t.name.to_owned(),
                detail: format!("invalid NamedConstraint `{}`", c.name),
            });
        }
        if t.sync_class.is_synced() {
            validate_no_cascade_on_synced(t, c.clause_pg)?;
            if let Some(sq) = c.clause_sqlite {
                validate_no_cascade_on_synced(t, sq)?;
            }
        }
        validate_pg18_compat(c.clause_pg, t.name)?;
        if t.dialect_scope != DialectScope::PostgresOnly {
            validate_sqlite_text_json_only(c.clause_sqlite.unwrap_or(c.clause_pg), t.name)?;
        }
    }
    let has_pii = t.columns.iter().any(|c| c.pii.is_some());
    if has_pii {
        let dek = t.columns.iter().find(|c| c.name == "dek_version");
        if !matches!(
            dek,
            Some(c) if !c.nullable && c.ty == LogicalType::UnixEpochMsI64
        ) {
            return Err(SchemaGenError::InvalidTableSpec {
                table: t.name.to_owned(),
                detail: "tables with #[pii] columns require NOT NULL integer `dek_version` column"
                    .to_owned(),
            });
        }
        for col in t.columns.iter().filter(|c| c.pii.is_some()) {
            if let Some(meta) = col.pii
                && let Some(bidx) = meta.blind_index_col
                && !t.columns.iter().any(|c| c.name == bidx)
            {
                return Err(SchemaGenError::InvalidTableSpec {
                    table: t.name.to_owned(),
                    detail: format!(
                        "#[pii] column `{}` declares blind index `{bidx}` missing from table",
                        col.name
                    ),
                });
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::super::{
        ColumnSpec, DialectScope, LogicalType, MutabilityPolicy, RlsConfig, SyncClass, TableSpec,
    };
    use super::{
        validate_no_cascade_on_synced, validate_pg18_compat, validate_sqlite_text_json_only,
    };

    fn synced_table() -> TableSpec {
        TableSpec {
            schema: "public",
            name: "ref_parity_probe",
            columns: vec![ColumnSpec::not_null("id", LogicalType::PrefixedUlid)],
            primary_key: vec!["id"],
            mutability: MutabilityPolicy::MutableTenant {
                allow_delete: false,
            },
            rls: RlsConfig::global_catalog(),
            indexes: vec![],
            sync_class: SyncClass::ClassCMasterData,
            dialect_scope: DialectScope::DualDb,
            constraints: vec![],
        }
    }

    #[test]
    fn fallback_sqlite_constraints_and_table_hooks_are_checked() {
        use super::super::{DdlCompilerHooks, DualDbDdlCompiler};
        let mut table = synced_table();
        table.constraints.push(super::NamedConstraint::dual(
            "bad",
            "CHECK(json_valid(id, 8))",
        ));
        assert!(super::validate_parity_rules(&table).is_err());
        table.constraints.clear();
        struct Extra;
        impl DdlCompilerHooks for Extra {
            fn append_sqlite_table_constraints(&self, _: &TableSpec, sql: &mut String) {
                sql.push_str(", CHECK(json_valid(id, 8))");
            }
        }
        assert!(DualDbDdlCompiler::sqlite_table_with_hooks(&table, &Extra).is_err());
    }

    #[test]
    fn sqlite_json_gate_rejects_jsonb_casts_functions_and_binary_flags() -> Result<(), String> {
        let text_only = "CHECK (json_valid(payload) = 1)";
        validate_sqlite_text_json_only(text_only, "ref_parity_probe").map_err(|e| e.to_string())?;
        validate_sqlite_text_json_only("CHECK (json_valid(payload, 1) = 1)", "ref_parity_probe")
            .map_err(|e| e.to_string())?;
        for bypass in [
            "CHECK ((payload::jsonb) IS NOT NULL)",
            "CHECK (jsonb_extract(payload, '$.a') IS NOT NULL)",
            "CHECK (json_valid(payload,8))",
            r#"CHECK ("json_valid"(payload,8))"#,
            "CHECK ([json_valid](payload,8))",
            "CHECK (json_valid(payload, 5))",
            "CHECK (json_valid(payload, 0x8))",
        ] {
            if validate_sqlite_text_json_only(bypass, "ref_parity_probe").is_ok() {
                return Err(format!("binary JSONB bypass was accepted: {bypass}"));
            }
        }
        Ok(())
    }

    #[test]
    fn cascade_and_portion_gates_ignore_whitespace_strings_and_comments() -> Result<(), String> {
        let table = synced_table();
        validate_no_cascade_on_synced(
            &table,
            "FOREIGN KEY (id) REFERENCES ref_parity_probe (id) ON DELETE RESTRICT",
        )
        .map_err(|e| e.to_string())?;
        validate_no_cascade_on_synced(&table, "CHECK (note <> 'ON DELETE CASCADE')")
            .map_err(|e| e.to_string())?;
        if validate_no_cascade_on_synced(
            &table,
            "FOREIGN KEY (id) REFERENCES ref_parity_probe (id) ON\nDELETE CASCADE",
        )
        .is_ok()
        {
            return Err("newline-split ON DELETE CASCADE was accepted".to_owned());
        }
        validate_pg18_compat(
            "CHECK (true) -- for portion of is not used",
            "ref_parity_probe",
        )
        .map_err(|e| e.to_string())?;
        if validate_pg18_compat("FOR\nPORTION OF period FROM t", "ref_parity_probe").is_ok() {
            return Err("newline-split FOR PORTION OF was accepted".to_owned());
        }
        Ok(())
    }
}
