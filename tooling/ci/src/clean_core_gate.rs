//! Clean Core CI Gate: Core-to-Pack ban, `axioma-*` country/product token ban,
//! and cross-crate relative `include_str!` ban.

use std::path::{Component, Path, PathBuf};

use regex::Regex;
use walkdir::WalkDir;

use crate::{CiError, read_utf8_file, relative_slash_path};

/// Default jurisdiction & external-product tokens banned inside pure SDK crates.
pub const DEFAULT_BANNED_CLEAN_CORE_TOKENS: &[&str] = &[
    "fns", "knd", "mchd", "58n", "54fz", "63fz", "402fz", "rsbu", "inn", "snils", "bik", "usn",
    "osno", "kudir", "pbu18", "egais", "diadoc", "saby", "proxyma", "astral", "kontur", "fsbu",
    "ndfl",
];

fn extract_package_name(manifest_path: &Path) -> Option<String> {
    let text = std::fs::read_to_string(manifest_path).ok()?;
    let parsed: toml::Value = toml::from_str(&text).ok()?;
    parsed
        .get("package")
        .and_then(|p| p.get("name"))
        .and_then(toml::Value::as_str)
        .map(ToOwned::to_owned)
}

fn is_core_sdk_package(pkg_name: &str) -> bool {
    pkg_name.starts_with("axioma-") || pkg_name.starts_with("erp-sdk-")
}

/// Summary report emitted by [`run_clean_core_gate`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CleanCoreReport {
    /// Number of crate manifests checked for Core-to-Pack rules.
    pub manifests_checked: usize,
    /// Number of `axioma-*` source files scanned for banned tokens and relative includes.
    pub axioma_files_checked: usize,
}

/// Runs all permanent Clean Core blocking rules against `repo_root`.
pub fn run_clean_core_gate(repo_root: &Path) -> Result<CleanCoreReport, CiError> {
    run_clean_core_gate_with_tokens(repo_root, DEFAULT_BANNED_CLEAN_CORE_TOKENS)
}

/// Runs Clean Core checks with an explicit list of banned whole-word tokens.
pub fn run_clean_core_gate_with_tokens(
    repo_root: &Path,
    banned_tokens: &[&str],
) -> Result<CleanCoreReport, CiError> {
    let mut violations = Vec::new();
    let group_dirs: Vec<PathBuf> = ["kernel", "platform", "integrations", "tooling", "crates"]
        .into_iter()
        .map(|name| repo_root.join(name))
        .filter(|path| path.is_dir())
        .collect();
    if group_dirs.is_empty() {
        return Err(CiError::Gate(format!(
            "missing crate group directories under `{}`",
            repo_root.display()
        )));
    }

    let pattern = format!(
        r"(?i)\b({})\b",
        banned_tokens
            .iter()
            .map(|token| regex::escape(token))
            .collect::<Vec<_>>()
            .join("|")
    );
    let token_re = Regex::new(&pattern)
        .map_err(|e| CiError::Gate(format!("invalid clean-core token regex: {e}")))?;
    let include_re = Regex::new(r#"include_str!\(\s*"([^"]+)""#)
        .map_err(|e| CiError::Gate(format!("invalid include_str regex: {e}")))?;

    let mut manifests_checked = 0usize;
    let mut axioma_files_checked = 0usize;

    let mut crate_dirs: Vec<PathBuf> = Vec::new();
    for group_dir in group_dirs {
        let entries = std::fs::read_dir(&group_dir)
            .map_err(|e| CiError::Io {
                path: group_dir.display().to_string(),
                source: e,
            })?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|source| CiError::Io {
                path: group_dir.display().to_string(),
                source,
            })?;
        crate_dirs.extend(entries.into_iter().map(|e| e.path()).filter(|p| p.is_dir()));
    }
    crate_dirs.sort();

    for crate_dir in crate_dirs {
        let Some(crate_name) = crate_dir.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        let manifest_path = crate_dir.join("Cargo.toml");
        let pkg_name = if manifest_path.is_file() {
            manifests_checked += 1;
            let resolved =
                extract_package_name(&manifest_path).unwrap_or_else(|| crate_name.to_owned());
            check_manifest(repo_root, &resolved, &manifest_path, &mut violations)?;
            resolved
        } else {
            crate_name.to_owned()
        };

        if !is_core_sdk_package(&pkg_name) {
            continue;
        }

        for entry in WalkDir::new(&crate_dir)
            .into_iter()
            .filter_entry(|e| !e.file_type().is_dir() || e.file_name() != "target")
        {
            let entry = entry.map_err(|e| CiError::Gate(format!("walkdir error: {e}")))?;
            if !entry.file_type().is_file() {
                continue;
            }
            let file = entry.path();
            if file.extension().and_then(|e| e.to_str()) != Some("rs") {
                continue;
            }
            let rel = relative_slash_path(repo_root, file)?;
            let text = read_utf8_file(file)?;
            axioma_files_checked += 1;

            // The Clean Core gate definition itself holds the banned token table.
            if !banned_tokens.is_empty()
                && rel != "tooling/ci/src/clean_core_gate.rs"
                && rel != "crates/ci/src/clean_core_gate.rs"
            {
                check_axioma_tokens(&rel, &text, &token_re, &mut violations);
            }
            check_cross_crate_include(&crate_dir, file, &rel, &text, &include_re, &mut violations);
        }
    }

    if !violations.is_empty() {
        return Err(CiError::Gate(format!(
            "Clean Core gate failed with {} violation(s):\n{}",
            violations.len(),
            violations.join("\n")
        )));
    }

    Ok(CleanCoreReport {
        manifests_checked,
        axioma_files_checked,
    })
}

fn check_manifest(
    repo_root: &Path,
    crate_name: &str,
    manifest_path: &Path,
    violations: &mut Vec<String>,
) -> Result<(), CiError> {
    let rel = relative_slash_path(repo_root, manifest_path)?;
    let content = read_utf8_file(manifest_path)?;
    if is_core_sdk_package(crate_name) && content.contains("packs/") {
        violations.push(format!(
            "Core-to-Pack violation in `{rel}`: core crate `{crate_name}` must not depend on packs/*"
        ));
    }
    Ok(())
}

fn check_axioma_tokens(rel: &str, text: &str, token_re: &Regex, violations: &mut Vec<String>) {
    for (idx, line) in text.lines().enumerate() {
        // ISO-4217 currency code table legitimately includes `b"USN"` (US Dollar Next Day).
        if rel.ends_with("money/scale.rs") && line.contains("b\"USN\"") {
            continue;
        }
        if let Some(m) = token_re.find(line) {
            violations.push(format!(
                "Clean Core token `{}` banned in `{rel}:{}`",
                m.as_str(),
                idx + 1
            ));
        }
    }
}

fn check_cross_crate_include(
    crate_dir: &Path,
    file: &Path,
    rel: &str,
    text: &str,
    include_re: &Regex,
    violations: &mut Vec<String>,
) {
    let base = file.parent().unwrap_or(file);
    let norm_crate = normalize_lexical(crate_dir);
    for cap in include_re.captures_iter(text) {
        let Some(target) = cap.get(1).map(|m| m.as_str()) else {
            continue;
        };
        if !target.contains("..") {
            continue;
        }
        let resolved = normalize_lexical(&base.join(target));
        if !resolved.starts_with(&norm_crate) {
            violations.push(format!(
                "Cross-crate relative include_str!(\"{target}\") forbidden in `{rel}`"
            ));
        }
    }
}

fn normalize_lexical(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for component in path.components() {
        match component {
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            other => out.push(other),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::run_clean_core_gate;
    use std::path::PathBuf;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(prefix: &str) -> Result<PathBuf, String> {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(|e| e.to_string())?
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "axioma_clean_core_{prefix}_{}_{nanos}",
            std::process::id()
        ));
        std::fs::create_dir_all(dir.join("crates")).map_err(|e| e.to_string())?;
        Ok(dir)
    }

    #[test]
    fn clean_core_gate_passes_on_erp_sdk_and_rejects_violations() -> Result<(), String> {
        let repo_root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../..")
            .canonicalize()
            .map_err(|e| e.to_string())?;
        let report = run_clean_core_gate(&repo_root).map_err(|e| e.to_string())?;
        assert!(report.manifests_checked >= 6);
        assert!(report.axioma_files_checked > 0);

        let tmp = temp_dir("neg")?;
        let axioma_src = tmp.join("crates/axioma-sample/src");
        std::fs::create_dir_all(&axioma_src).map_err(|e| e.to_string())?;
        std::fs::write(
            tmp.join("crates/axioma-sample/Cargo.toml"),
            "[package]\nname = \"axioma-sample\"\n[dependencies]\npack = { path = \"../../packs/ru\" }\n",
        )
        .map_err(|e| e.to_string())?;
        std::fs::write(
            axioma_src.join("lib.rs"),
            "const K: &str = include_str!(\"../../other/x.sql\");\npub fn fns() {}\n",
        )
        .map_err(|e| e.to_string())?;

        let err = run_clean_core_gate(&tmp)
            .err()
            .ok_or_else(|| "expected clean core gate failure".to_owned())?
            .to_string();
        let _ = std::fs::remove_dir_all(&tmp);

        assert!(err.contains("Core-to-Pack violation"));
        assert!(err.contains("Clean Core token `fns`"));
        assert!(err.contains("Cross-crate relative include_str!"));
        Ok(())
    }

    #[test]
    fn zero_pii_sanitized_db_error_and_redacted_never_leak() {
        use erp_sdk_core::Redacted;
        use erp_sdk_ports::{SanitizedDbError, strip_driver_detail_and_hint};

        let pg_detail = "ERROR: duplicate key value violates unique constraint \"uq_party\"\n\
            DETAIL: Key (tax_id, full_name)=(7707083893, Alice Mercer) already exists.\n\
            HINT: Use ON CONFLICT.";
        let stripped = strip_driver_detail_and_hint(pg_detail);
        for pii in ["7707083893", "Alice Mercer", "DETAIL:", "HINT:"] {
            assert!(!stripped.contains(pii));
        }

        let err = SanitizedDbError::from_raw_parts(
            Some("23505"),
            Some("uq_party DETAIL: Key (tax_id)=(7707083893) already exists."),
            Some("pty_party"),
            "INSERT INTO pty_party (tax_id) VALUES ('7707083893')",
        );
        let rendered = format!("{err} | {err:?} | {:?}", err.to_problem_details());
        assert!(!rendered.contains("7707083893"));

        let secret = Redacted::new("AE070331234567890123456".to_owned());
        assert_eq!(format!("{secret}"), "[REDACTED]");
        assert_eq!(format!("{secret:?}"), "[REDACTED]");
    }
}
