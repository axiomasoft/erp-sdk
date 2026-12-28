//! Kahn topological workspace DAG gate, `deny.toml` policy check, and `Cargo.lock` ban audit.

use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::path::{Path, PathBuf};

use crate::{CiError, LintHit, read_utf8_file};

/// Canonical banned crates across the Axioma ERP SDK ecosystem.
pub const BANNED_CRATES: [&str; 9] = [
    "serde_jcs",
    "chrono",
    "duckdb",
    "gost3410",
    "sea-orm",
    "rquickjs",
    "cel-interpreter",
    "serde_yaml",
    "serde_yml",
];

/// Banned crates that may carry narrow, ADR-audited upstream transitive `wrappers` in `deny.toml`.
/// All other crates in [`BANNED_CRATES`] are zero-tolerance and accept no wrappers.
const WRAPPER_ELIGIBLE_BANNED: [&str; 2] = ["chrono", "serde_yaml"];

/// Layer 0 pure ports and pure platform contracts that must carry zero runtime/DB/HTTP dependencies.
pub const PURE_PORTS_CRATES: [&str; 6] = [
    "axioma-ports",
    "erp-sdk-ports",
    "erp-sdk-runtime",
    "erp-sdk-schema-gen",
    "erp-sdk-metadata",
    "erp-sdk-workflow",
];

const FORBIDDEN_PORTS_DEPS: [&str; 7] = [
    "axum",
    "sqlx",
    "rusqlite",
    "tokio",
    "futures",
    "async-trait",
    "duckdb",
];

/// Checks root `Cargo.toml`, member `Cargo.toml`s, `Cargo.lock`, and `deny.toml` (`L08`/`L09`).
/// Performs Kahn's topological sort on the workspace crate DAG (fail-closed on any cycle).
pub fn check_workspace_dag_and_deny(workspace_root: &Path) -> Result<Vec<LintHit>, CiError> {
    let (mut hits, allowed_wrappers) = check_manifests(workspace_root)?;
    let path = workspace_root.join("Cargo.lock");
    let text = read_utf8_file(&path)?;
    check_cargo_lock(&text, &allowed_wrappers, &mut hits)?;
    Ok(hits)
}

/// Maps a wrapper-eligible banned crate name to the set of upstream crates allowed to depend on it directly.
type WrapperAllowlist = BTreeMap<String, BTreeSet<String>>;

fn check_manifests(workspace_root: &Path) -> Result<(Vec<LintHit>, WrapperAllowlist), CiError> {
    let mut hits = Vec::new();
    let root_manifest = workspace_root.join("Cargo.toml");
    let root_text = read_utf8_file(&root_manifest)?;
    let root_toml: toml::Value = toml::from_str(&root_text).map_err(|e| CiError::TomlParse {
        path: root_manifest.display().to_string(),
        detail: e.to_string(),
    })?;

    let members = root_toml
        .get("workspace")
        .and_then(|w| w.get("members"))
        .and_then(toml::Value::as_array)
        .ok_or_else(|| CiError::TomlParse {
            path: root_manifest.display().to_string(),
            detail: "missing [workspace].members array".to_owned(),
        })?;

    let mut member_manifests: BTreeMap<String, (PathBuf, toml::Value)> = BTreeMap::new();
    for m in members {
        let member_rel = m.as_str().ok_or_else(|| CiError::TomlParse {
            path: root_manifest.display().to_string(),
            detail: "non-string workspace member entry".to_owned(),
        })?;
        let member_toml_path = workspace_root.join(member_rel).join("Cargo.toml");
        let text = read_utf8_file(&member_toml_path)?;
        let parsed: toml::Value = toml::from_str(&text).map_err(|e| CiError::TomlParse {
            path: member_toml_path.display().to_string(),
            detail: e.to_string(),
        })?;
        let pkg_name = parsed
            .get("package")
            .and_then(|p| p.get("name"))
            .and_then(toml::Value::as_str)
            .ok_or_else(|| CiError::TomlParse {
                path: member_toml_path.display().to_string(),
                detail: "missing [package].name".to_owned(),
            })?
            .to_owned();
        member_manifests.insert(pkg_name, (member_toml_path, parsed));
    }

    let workspace_pkgs: BTreeSet<String> = member_manifests.keys().cloned().collect();

    let deny_path = workspace_root.join("deny.toml");
    let allowed_wrappers = if !deny_path.is_file() {
        hits.push(LintHit {
            line: 1,
            relative_file: "deny.toml".to_owned(),
            rule_code: "L09".to_owned(),
            message: "missing deny.toml".to_owned(),
        });
        BTreeMap::new()
    } else {
        let deny_text = read_utf8_file(&deny_path)?;
        let deny_toml: toml::Value =
            toml::from_str(&deny_text).map_err(|e| CiError::TomlParse {
                path: deny_path.display().to_string(),
                detail: e.to_string(),
            })?;
        check_deny_toml_contents(&deny_toml, &workspace_pkgs, &mut hits)
    };

    let mut adj: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut in_degree: BTreeMap<String, usize> = BTreeMap::new();
    for pkg in &workspace_pkgs {
        adj.insert(pkg.clone(), Vec::new());
        in_degree.insert(pkg.clone(), 0);
    }

    let workspace_deps = root_toml
        .get("workspace")
        .and_then(|w| w.get("dependencies"));
    for (pkg, (toml_path, parsed)) in &member_manifests {
        let rel_toml = toml_path
            .strip_prefix(workspace_root)
            .unwrap_or(toml_path)
            .to_string_lossy()
            .replace('\\', "/");

        if pkg.starts_with("axioma-") || pkg.starts_with("erp-sdk-") {
            let inherits_ws = parsed
                .get("lints")
                .and_then(|l| l.get("workspace"))
                .and_then(toml::Value::as_bool)
                .unwrap_or(false);
            if !inherits_ws {
                hits.push(LintHit {
                    line: 1,
                    relative_file: rel_toml.clone(),
                    rule_code: "L09".to_owned(),
                    message: format!("crate `{pkg}` must set `[lints] workspace = true`"),
                });
            }
        }

        let deps = collect_table_deps(parsed, "dependencies", workspace_deps);
        let build_deps = collect_table_deps(parsed, "build-dependencies", workspace_deps);
        let all_runtime_deps: BTreeSet<String> = deps.into_iter().chain(build_deps).collect();

        if PURE_PORTS_CRATES.contains(&pkg.as_str()) {
            for forbidden in FORBIDDEN_PORTS_DEPS {
                if all_runtime_deps.contains(forbidden) {
                    hits.push(LintHit {
                        line: 1,
                        relative_file: rel_toml.clone(),
                        rule_code: "L08".to_owned(),
                        message: format!(
                            "`{pkg}` MUST NOT depend on runtime/DB crate `{forbidden}`"
                        ),
                    });
                }
            }
        }

        for dep in &all_runtime_deps {
            if BANNED_CRATES.contains(&dep.as_str()) {
                hits.push(LintHit {
                    line: 1,
                    relative_file: rel_toml.clone(),
                    rule_code: "L09".to_owned(),
                    message: format!("crate `{pkg}` depends on banned crate `{dep}`"),
                });
            }
            if workspace_pkgs.contains(dep) {
                if let Some(children) = adj.get_mut(dep) {
                    children.push(pkg.clone());
                }
                if let Some(deg) = in_degree.get_mut(pkg) {
                    *deg += 1;
                }
            }
        }
    }

    if let Err(cycle_nodes) = run_kahn_toposort(&adj, &mut in_degree) {
        hits.push(LintHit {
            line: 1,
            relative_file: "Cargo.toml".to_owned(),
            rule_code: "L09".to_owned(),
            message: format!(
                "workspace dependency cycle detected by Kahn DAG check involving: {}",
                cycle_nodes.join(", ")
            ),
        });
    }

    Ok((hits, allowed_wrappers))
}

/// Runs Kahn's algorithm on `adj` (`dep -> [dependents]`) and `in_degree`.
/// Returns topological order on success, or the remaining cyclic node names on cycle.
pub fn run_kahn_toposort(
    adj: &BTreeMap<String, Vec<String>>,
    in_degree: &mut BTreeMap<String, usize>,
) -> Result<Vec<String>, Vec<String>> {
    let mut queue: VecDeque<String> = in_degree
        .iter()
        .filter_map(|(k, &deg)| if deg == 0 { Some(k.clone()) } else { None })
        .collect();
    let mut order = Vec::new();
    while let Some(node) = queue.pop_front() {
        order.push(node.clone());
        if let Some(neighbors) = adj.get(&node) {
            for next in neighbors {
                if let Some(deg) = in_degree.get_mut(next) {
                    *deg = deg.saturating_sub(1);
                    if *deg == 0 {
                        queue.push_back(next.clone());
                    }
                }
            }
        }
    }
    if order.len() != in_degree.len() {
        let cycle: Vec<String> = in_degree
            .iter()
            .filter_map(|(k, &deg)| if deg > 0 { Some(k.clone()) } else { None })
            .collect();
        return Err(cycle);
    }
    Ok(order)
}

fn collect_table_deps(
    parsed: &toml::Value,
    table_name: &str,
    workspace_deps: Option<&toml::Value>,
) -> Vec<String> {
    let targets = parsed
        .get("target")
        .and_then(toml::Value::as_table)
        .into_iter()
        .flat_map(|table| table.values());
    std::iter::once(parsed)
        .chain(targets)
        .filter_map(|scope| scope.get(table_name)?.as_table())
        .flat_map(|deps| deps.iter())
        .map(|(alias, dep)| {
            let resolved = if dep.get("workspace").and_then(toml::Value::as_bool) == Some(true) {
                workspace_deps
                    .and_then(|deps| deps.get(alias))
                    .unwrap_or(dep)
            } else {
                dep
            };
            resolved
                .get("package")
                .and_then(toml::Value::as_str)
                .unwrap_or(alias)
                .to_owned()
        })
        .collect()
}

fn extract_deny_crate_name(item: &toml::Value) -> Option<&str> {
    let raw = item.as_str().or_else(|| {
        item.get("crate")
            .or_else(|| item.get("name"))
            .and_then(toml::Value::as_str)
    })?;
    let name = raw.split(['@', ':']).next().unwrap_or_default().trim();
    (!name.is_empty()).then_some(name)
}

fn check_deny_toml_contents(
    deny_toml: &toml::Value,
    workspace_pkgs: &BTreeSet<String>,
    hits: &mut Vec<LintHit>,
) -> WrapperAllowlist {
    let mut banned_in_deny = BTreeSet::new();
    let mut allowed_wrappers = WrapperAllowlist::new();

    if let Some(arr) = deny_toml
        .get("bans")
        .and_then(|b| b.get("deny"))
        .and_then(toml::Value::as_array)
    {
        for item in arr {
            let Some(crate_name) = extract_deny_crate_name(item) else {
                hits.push(LintHit {
                    line: 1,
                    relative_file: "deny.toml".to_owned(),
                    rule_code: "L09".to_owned(),
                    message: "deny.toml [bans].deny entry missing crate name".to_owned(),
                });
                continue;
            };
            banned_in_deny.insert(crate_name.to_owned());

            if let Some(raw_wrappers) = item.get("wrappers") {
                let Some(wrapper_arr) = raw_wrappers.as_array() else {
                    hits.push(LintHit {
                        line: 1,
                        relative_file: "deny.toml".to_owned(),
                        rule_code: "L09".to_owned(),
                        message: format!(
                            "deny.toml [bans].deny wrappers for `{crate_name}` must be an array"
                        ),
                    });
                    continue;
                };
                if !wrapper_arr.is_empty() && !WRAPPER_ELIGIBLE_BANNED.contains(&crate_name) {
                    hits.push(LintHit {
                        line: 1,
                        relative_file: "deny.toml".to_owned(),
                        rule_code: "L09".to_owned(),
                        message: format!(
                            "deny.toml [bans].deny wrappers are forbidden for zero-tolerance crate `{crate_name}`"
                        ),
                    });
                    continue;
                }
                for entry in wrapper_arr {
                    let Some(wrapper) = entry.as_str().map(str::trim).filter(|s| !s.is_empty())
                    else {
                        hits.push(LintHit {
                            line: 1,
                            relative_file: "deny.toml".to_owned(),
                            rule_code: "L09".to_owned(),
                            message: format!(
                                "deny.toml [bans].deny wrapper for `{crate_name}` must be a non-empty string"
                            ),
                        });
                        continue;
                    };
                    if workspace_pkgs.contains(wrapper) || wrapper.starts_with("axioma-") {
                        hits.push(LintHit {
                            line: 1,
                            relative_file: "deny.toml".to_owned(),
                            rule_code: "L09".to_owned(),
                            message: format!(
                                "deny.toml [bans].deny wrapper `{wrapper}` for `{crate_name}` must not be a workspace crate"
                            ),
                        });
                        continue;
                    }
                    allowed_wrappers
                        .entry(crate_name.to_owned())
                        .or_default()
                        .insert(wrapper.to_owned());
                }
            }
        }
    }

    for req in BANNED_CRATES {
        if !banned_in_deny.contains(req) {
            hits.push(LintHit {
                line: 1,
                relative_file: "deny.toml".to_owned(),
                rule_code: "L09".to_owned(),
                message: format!("deny.toml [bans].deny missing banned crate `{req}`"),
            });
        }
    }

    let allowed_licenses: BTreeSet<String> = deny_toml
        .get("licenses")
        .and_then(|l| l.get("allow"))
        .and_then(toml::Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToOwned::to_owned))
                .collect()
        })
        .unwrap_or_default();

    for forbidden_lic in ["GPL-2.0", "GPL-3.0", "AGPL-3.0", "LGPL-3.0"] {
        if allowed_licenses.contains(forbidden_lic) {
            hits.push(LintHit {
                line: 1,
                relative_file: "deny.toml".to_owned(),
                rule_code: "L09".to_owned(),
                message: format!("deny.toml must NOT allow copyleft license `{forbidden_lic}`"),
            });
        }
    }

    allowed_wrappers
}

fn check_cargo_lock(
    text: &str,
    allowed_wrappers: &WrapperAllowlist,
    hits: &mut Vec<LintHit>,
) -> Result<(), CiError> {
    #[derive(serde::Deserialize)]
    struct Lockfile {
        package: Vec<LockedPackage>,
    }
    #[derive(serde::Deserialize)]
    struct LockedPackage {
        name: toml::Spanned<String>,
        version: String,
        #[serde(default)]
        dependencies: Vec<String>,
    }

    let lock: Lockfile = toml::from_str(text).map_err(|e| CiError::TomlParse {
        path: "Cargo.lock".into(),
        detail: e.to_string(),
    })?;
    if lock.package.is_empty() {
        return Err(CiError::Gate("missing packages in Cargo.lock".into()));
    }

    let mut dependents: BTreeMap<&str, BTreeSet<(&str, &str)>> = BTreeMap::new();
    for pkg in &lock.package {
        let parent_name = pkg.name.get_ref().as_str();
        let parent_ver = pkg.version.as_str();
        for dep in &pkg.dependencies {
            if let Some(dep_name) = dep.split_whitespace().next() {
                dependents
                    .entry(dep_name)
                    .or_default()
                    .insert((parent_name, parent_ver));
            }
        }
    }

    let mut observed_wrappers: BTreeSet<(&str, &str)> = BTreeSet::new();
    for pkg in &lock.package {
        let name = pkg.name.get_ref().as_str();
        if !BANNED_CRATES.contains(&name) {
            continue;
        }
        let line = u32::try_from(text[..pkg.name.span().start].lines().count()).unwrap_or(u32::MAX);
        let Some(allowed) = allowed_wrappers.get(name).filter(|set| !set.is_empty()) else {
            hits.push(LintHit {
                line,
                relative_file: "Cargo.lock".to_owned(),
                rule_code: "L09".to_owned(),
                message: format!(
                    "Cargo.lock contains banned crate `{name}` ({})",
                    pkg.version
                ),
            });
            continue;
        };

        let Some(parents) = dependents.get(name).filter(|set| !set.is_empty()) else {
            hits.push(LintHit {
                line,
                relative_file: "Cargo.lock".to_owned(),
                rule_code: "L09".to_owned(),
                message: format!(
                    "Cargo.lock contains banned crate `{name}` ({}) with no approved wrapper dependent",
                    pkg.version
                ),
            });
            continue;
        };

        for &(parent_name, parent_ver) in parents {
            if allowed.contains(parent_name) {
                observed_wrappers.insert((name, parent_name));
            } else {
                hits.push(LintHit {
                    line,
                    relative_file: "Cargo.lock".to_owned(),
                    rule_code: "L09".to_owned(),
                    message: format!(
                        "Cargo.lock contains banned crate `{name}` ({}) pulled by unapproved dependent `{parent_name}` ({parent_ver})",
                        pkg.version
                    ),
                });
            }
        }
    }

    for (banned, wrappers) in allowed_wrappers {
        for wrapper in wrappers {
            if !observed_wrappers.contains(&(banned.as_str(), wrapper.as_str())) {
                hits.push(LintHit {
                    line: 1,
                    relative_file: "deny.toml".to_owned(),
                    rule_code: "L09".to_owned(),
                    message: format!(
                        "deny.toml wrapper `{wrapper}` for `{banned}` is unused in Cargo.lock; remove stale exception"
                    ),
                });
            }
        }
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kahn_toposort_accepts_dag_and_rejects_cycle() {
        let mut adj = BTreeMap::from([
            ("axioma-core".to_owned(), vec!["axioma-ports".to_owned()]),
            ("axioma-ports".to_owned(), vec!["axioma-authz".to_owned()]),
            ("axioma-authz".to_owned(), vec![]),
        ]);
        let mut deg = BTreeMap::from([
            ("axioma-core".to_owned(), 0),
            ("axioma-ports".to_owned(), 1),
            ("axioma-authz".to_owned(), 1),
        ]);
        let order = run_kahn_toposort(&adj, &mut deg).expect("acyclic DAG");
        assert_eq!(order, vec!["axioma-core", "axioma-ports", "axioma-authz"]);

        adj.get_mut("axioma-authz")
            .expect("node")
            .push("axioma-core".to_owned());
        let mut cyclic_deg = BTreeMap::from([
            ("axioma-core".to_owned(), 1),
            ("axioma-ports".to_owned(), 1),
            ("axioma-authz".to_owned(), 1),
        ]);
        assert!(run_kahn_toposort(&adj, &mut cyclic_deg).is_err());
    }

    #[test]
    fn workspace_dag_and_deny_gate_passes_on_erp_sdk_root() -> Result<(), String> {
        let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../..")
            .canonicalize()
            .map_err(|e| e.to_string())?;
        let hits = check_workspace_dag_and_deny(&root).map_err(|e| e.to_string())?;
        assert!(hits.is_empty(), "unexpected DAG/deny hits: {hits:?}");
        Ok(())
    }

    #[test]
    fn every_banned_crate_is_detected_in_the_resolved_graph() {
        let no_wrappers = BTreeMap::new();
        let mut hits = Vec::new();
        assert!(check_cargo_lock("", &no_wrappers, &mut hits).is_err());
        for name in BANNED_CRATES {
            let lock = format!("[[package]]\nname='{name}'\nversion='1.0.0'");
            check_cargo_lock(&lock, &no_wrappers, &mut hits).unwrap();
            assert_eq!(hits.len(), 1, "{name}");
            assert_eq!(hits[0].line, 2);
            assert!(hits.remove(0).message.contains(name));
        }
    }

    #[test]
    fn scoped_wrappers_allow_declared_upstream_dependents_and_reject_others() {
        let wrappers = BTreeMap::from([(
            "chrono".to_owned(),
            BTreeSet::from(["arrow-array".to_owned()]),
        )]);

        let allowed_lock = concat!(
            "[[package]]\nname = \"chrono\"\nversion = \"0.4.46\"\n",
            "[[package]]\nname = \"arrow-array\"\nversion = \"60.2.0\"\n",
            "dependencies = [\"chrono 0.4.46\"]\n",
        );
        let mut hits = Vec::new();
        check_cargo_lock(allowed_lock, &wrappers, &mut hits).unwrap();
        assert!(hits.is_empty(), "unexpected hits: {hits:?}");

        let leaked_lock = format!(
            "{allowed_lock}[[package]]\nname = \"rmcp\"\nversion = \"3.12.1\"\ndependencies = [\"chrono\"]\n"
        );
        check_cargo_lock(&leaked_lock, &wrappers, &mut hits).unwrap();
        assert_eq!(hits.len(), 1);
        assert!(hits[0].message.contains("rmcp"));
        hits.clear();

        let orphan_lock = "[[package]]\nname = \"chrono\"\nversion = \"0.4.46\"\n";
        check_cargo_lock(orphan_lock, &wrappers, &mut hits).unwrap();
        assert_eq!(hits.len(), 2);
        assert!(
            hits.iter()
                .any(|h| h.message.contains("no approved wrapper"))
        );
        assert!(hits.iter().any(|h| h.message.contains("stale exception")));
        hits.clear();

        let bad_deny: toml::Value = toml::from_str(
            r#"
[bans]
deny = [
  { crate = "chrono", wrappers = ["axioma-core"] },
  { crate = "serde_jcs", wrappers = ["third-party"] },
  { crate = "duckdb" },
  { crate = "sea-orm" },
  { crate = "gost3410" },
  { crate = "rquickjs" },
  { crate = "cel-interpreter" },
  { crate = "serde_yaml" },
  { crate = "serde_yml" },
]
[licenses]
allow = ["MIT", "Apache-2.0"]
"#,
        )
        .unwrap();
        let ws = BTreeSet::from(["axioma-core".to_owned()]);
        check_deny_toml_contents(&bad_deny, &ws, &mut hits);
        assert!(
            hits.iter()
                .any(|h| h.message.contains("must not be a workspace crate")),
            "expected workspace wrapper rejection: {hits:?}"
        );
        assert!(
            hits.iter()
                .any(|h| h.message.contains("zero-tolerance crate `serde_jcs`")),
            "expected zero-tolerance wrapper rejection: {hits:?}"
        );
    }

    #[test]
    fn platform_dependencies_are_checked_under_their_real_names() {
        let manifest = toml::from_str(
            "[target.'cfg(unix)'.dependencies]\nruntime={ package='tokio',version='1' }",
        )
        .unwrap();
        assert_eq!(
            collect_table_deps(&manifest, "dependencies", None),
            ["tokio"]
        );
        let ws = toml::from_str("runtime = {package='tokio',version='1'}").unwrap();
        let inherited = toml::from_str("[dependencies]\nruntime.workspace=true").unwrap();
        assert_eq!(
            collect_table_deps(&inherited, "dependencies", Some(&ws)),
            ["tokio"]
        );
    }
}
