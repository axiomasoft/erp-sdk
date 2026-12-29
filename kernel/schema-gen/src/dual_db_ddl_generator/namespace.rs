//! Clean Core 4-namespace classification (`core_*`, `atcp_<cc>_*`, `ext_*`,
//! `plg_<vendor>_<slug>_*`) and plugin DDL boundary enforcement.

use super::SchemaGenError;
use super::parity::{sql_code_idents, validate_pg18_compat, validate_sqlite_text_json_only};

/// Clean Core table namespace classification.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SchemaNamespace {
    /// Core platform/domain table (`core_*`).
    Core,
    /// Country localization pack table (`atcp_<cc>_*`, 2-letter lowercase ISO country code).
    AtcpPack,
    /// Zero-DDL extension / satellite table (`ext_*`).
    Extension,
    /// Promoted tenant/partner plugin table (`plg_<vendor>_<slug>_*`).
    Plugin,
    /// Grandfathered baseline domain table prefix kept for backward compatibility.
    LegacyCompat,
}

/// Legacy baseline table prefixes permitted alongside the 4 strict Clean Core namespaces.
const LEGACY_BASELINE_PREFIXES: &[&str] = &[
    "accum_",
    "agt_",
    "ai_chat_",
    "auth_",
    "authz_",
    "axioma_",
    "bank_",
    "bnk_",
    "calc_",
    "cas_",
    "cat_",
    "cip_",
    "cllm_",
    "cmd_",
    "cns_",
    "cst_",
    "doc_",
    "edo_",
    "ent_",
    "fa_",
    "fin_",
    "finbridge_",
    "fiscal_",
    "grp_",
    "hr_",
    "imp_",
    "info_",
    "integ_",
    "inv_",
    "kk_",
    "lease_",
    "lic_",
    "local_",
    "mig_",
    "mkt_",
    "mode_",
    "org_",
    "party_",
    "pay_",
    "procurement_",
    "pty_",
    "receipt_",
    "ref_",
    "reg_",
    "regc_",
    "regcloud_",
    "reghub_",
    "resto_",
    "rpt_",
    "ru_",
    "scn_",
    "seam_",
    "studio_",
    "sync_",
    "sys_",
    "tax_",
    "treasury_",
    "trs_",
    "work_",
];

/// Validates that `ident` is a clean lowercase SQL identifier within PostgreSQL's 63-byte cap.
#[must_use]
pub fn is_valid_sql_ident(ident: &str) -> bool {
    !ident.is_empty()
        && ident.len() <= 63
        && ident.as_bytes()[0].is_ascii_lowercase()
        && ident
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

/// Validates a table name strictly against the 4 Clean Core namespaces (`core_*`, `atcp_<cc>_*`,
/// `ext_*`, `plg_<vendor>_<slug>_*`).
pub fn validate_strict_namespace(table_name: &str) -> Result<SchemaNamespace, SchemaGenError> {
    if !is_valid_sql_ident(table_name) {
        return Err(SchemaGenError::InvalidTableSpec {
            table: table_name.to_owned(),
            detail: "table name must match ^[a-z][a-z0-9_]{0,62}$".to_owned(),
        });
    }
    if let Some(rest) = table_name.strip_prefix("core_")
        && !rest.is_empty()
    {
        return Ok(SchemaNamespace::Core);
    }
    if let Some(rest) = table_name.strip_prefix("atcp_") {
        let bytes = rest.as_bytes();
        if bytes.len() >= 4
            && bytes[0].is_ascii_lowercase()
            && bytes[1].is_ascii_lowercase()
            && bytes[2] == b'_'
        {
            return Ok(SchemaNamespace::AtcpPack);
        }
        return Err(SchemaGenError::InvalidTableSpec {
            table: table_name.to_owned(),
            detail: "atcp table must match `atcp_<cc>_<name>` with 2-letter lowercase country code"
                .to_owned(),
        });
    }
    if let Some(rest) = table_name.strip_prefix("ext_")
        && !rest.is_empty()
    {
        return Ok(SchemaNamespace::Extension);
    }
    if let Some(rest) = table_name.strip_prefix("plg_") {
        let parts: Vec<&str> = rest.split('_').collect();
        if parts.len() >= 3 && parts[..3].iter().all(|p| !p.is_empty()) {
            return Ok(SchemaNamespace::Plugin);
        }
        return Err(SchemaGenError::InvalidTableSpec {
            table: table_name.to_owned(),
            detail: "plugin table must match `plg_<vendor>_<slug>_<name>`".to_owned(),
        });
    }
    Err(SchemaGenError::InvalidTableSpec {
        table: table_name.to_owned(),
        detail: "table name must use one of the 4 Clean Core namespaces: core_*, atcp_<cc>_*, ext_*, plg_<vendor>_<slug>_*".to_owned(),
    })
}

/// Classifies a table name against the 4 Clean Core namespaces plus legacy baseline compatibility.
pub fn classify_table_namespace(table_name: &str) -> Result<SchemaNamespace, SchemaGenError> {
    if let Ok(ns) = validate_strict_namespace(table_name) {
        return Ok(ns);
    }
    if table_name == "plg_module_epoch"
        || (is_valid_sql_ident(table_name)
            && LEGACY_BASELINE_PREFIXES
                .iter()
                .any(|prefix| table_name.starts_with(prefix)))
    {
        return Ok(SchemaNamespace::LegacyCompat);
    }
    validate_strict_namespace(table_name)
}

/// Validates plugin DDL: strictly bans touching `core_*` or `atcp_*` (or any table outside
/// `plg_<vendor>_<slug>_*`), `FOR PORTION OF`, `ON DELETE CASCADE`, and raw SQLite binary JSONB.
pub fn validate_plugin_ddl(ddl: &str, vendor: &str, slug: &str) -> Result<(), SchemaGenError> {
    let valid_seg = |s: &str| {
        !s.is_empty()
            && s.bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
    };
    if !valid_seg(vendor) || !valid_seg(slug) {
        return Err(SchemaGenError::InvalidTableSpec {
            table: format!("plg_{vendor}_{slug}"),
            detail: "plugin vendor and slug must be lowercase alphanumeric".to_owned(),
        });
    }
    let allowed_prefix = format!("plg_{vendor}_{slug}_");
    validate_pg18_compat(ddl, &allowed_prefix)?;
    validate_sqlite_text_json_only(ddl, &allowed_prefix)?;
    let owned_tokens = sql_code_idents(ddl);
    let tokens: Vec<&str> = owned_tokens.iter().map(String::as_str).collect();
    if tokens
        .windows(3)
        .any(|window| window == ["on", "delete", "cascade"])
    {
        return Err(SchemaGenError::InvalidTableSpec {
            table: allowed_prefix,
            detail: "plugin DDL forbids ON DELETE CASCADE (use soft tombstones `is_deleted`)"
                .to_owned(),
        });
    }
    for (idx, tok) in tokens.iter().enumerate() {
        if !introduces_relation_target(&tokens, idx, tok) {
            continue;
        }
        let mut next = idx + 1;
        while next < tokens.len()
            && matches!(tokens[next], "if" | "not" | "exists" | "only" | "table")
        {
            next += 1;
        }
        // Quoted identifiers and whitespace can split a qualified name
        // into separate tokens. Only the default namespace is supported.
        let mut target = tokens.get(next).copied().unwrap_or("");
        if target == "public" && tokens.get(next + 1) == Some(&".") {
            target = tokens.get(next + 2).copied().unwrap_or("");
        } else if target == "public." {
            target = tokens.get(next + 1).copied().unwrap_or("");
        } else if target == "public" {
            target = tokens
                .get(next + 1)
                .and_then(|t| t.strip_prefix('.'))
                .unwrap_or("");
        } else if let Some(unqualified) = target.strip_prefix("public.") {
            target = unqualified;
        }
        if target.starts_with("core_") || target.starts_with("atcp_") {
            return Err(SchemaGenError::InvalidTableSpec {
                table: target.to_owned(),
                detail: format!("plugin DDL is forbidden on core/atcp namespace table `{target}`"),
            });
        }
        if !is_valid_sql_ident(target)
            || !target.starts_with(&allowed_prefix)
            || target.len() == allowed_prefix.len()
        {
            return Err(SchemaGenError::InvalidTableSpec {
                table: target.to_owned(),
                detail: format!("plugin DDL may only target `{allowed_prefix}*`, found `{target}`"),
            });
        }
    }
    Ok(())
}

fn introduces_relation_target(tokens: &[&str], idx: usize, tok: &str) -> bool {
    match tok {
        "table" | "truncate" | "references" | "into" | "join" => true,
        "from" => true,
        "to" => idx > 0 && tokens[idx - 1] == "rename",
        "update" => {
            (idx == 0 || tokens[idx - 1] != "on")
                && !matches!(tokens.get(idx + 1), Some(&"on" | &"of"))
        }
        "on" => !matches!(
            tokens.get(idx + 1).copied(),
            Some("delete" | "update" | "conflict" | "commit")
        ),
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::validate_plugin_ddl;

    #[test]
    fn plugin_ddl_allows_restrict_fks_and_rejects_core_references() -> Result<(), String> {
        validate_plugin_ddl(
            "CREATE TABLE plg_acme_widget_item (\n  id TEXT NOT NULL,\n  FOREIGN KEY (id) REFERENCES plg_acme_widget_parent (id) ON DELETE RESTRICT\n);",
            "acme",
            "widget",
        )
        .map_err(|e| e.to_string())?;
        validate_plugin_ddl(
            r#"CREATE TABLE "public"."plg_acme_widget_owned" (id TEXT)"#,
            "acme",
            "widget",
        )
        .map_err(|e| e.to_string())?;
        for bypass in [
            r#"ALTER TABLE "public"."core_organization" ADD key TEXT;"#,
            "ALTER TABLE other.plg_acme_widget_item ADD key TEXT;",
            "ALTER TABLE plg_acme_widget_item RENAME TO core_organization;",
            "CREATE TABLE plg_acme_widget_item AS SELECT * FROM core_organization;",
            "CREATE TABLE plg_acme_widget_item (\n  id TEXT NOT NULL,\n  org_id TEXT NOT NULL,\n  FOREIGN KEY (org_id) REFERENCES core_organization (id)\n);",
            "CREATE TABLE plg_acme_widget_item (\n  id TEXT NOT NULL,\n  org_id TEXT NOT NULL,\n  FOREIGN KEY (org_id) REFERENCES public.core_organization (id)\n);",
            "DELETE FROM core_organization;",
            "INSERT INTO core_organization (id) VALUES ('x');",
            "UPDATE core_organization SET id = id;",
        ] {
            if validate_plugin_ddl(bypass, "acme", "widget").is_ok() {
                return Err(format!("plugin DDL core bypass was accepted: {bypass}"));
            }
        }
        Ok(())
    }
}
