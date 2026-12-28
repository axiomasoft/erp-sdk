//! Kit manifest schema v1 validator, deterministic pair resolver, and tamper/overlap guards (G19a).

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::is_canonical_sha256_hex;

/// Canonical lowercase full Git commit SHA (40 hex chars).
fn is_canonical_git_sha(sha: &str) -> bool {
    sha.len() == 40 && sha.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// Independent compatibility lanes mirroring `versions.toml`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CompatibilityLanesV1 {
    /// BoM release train SemVer (e.g. `0.2.0-dev`).
    pub sdk_version: String,
    /// Monotonic integer for Dual-DB schema baseline compatibility.
    pub schema_version: u32,
    /// N-1 sync protocol major version.
    pub sync_protocol_version: u32,
    /// Plugin manifest compatibility version.
    pub plugin_manifest_version: u32,
    /// Canonical AI tool schema / MCP wire contract version.
    pub ai_tool_schema_version: u32,
    /// Hardware / peripheral driver bridge contract version.
    pub hardware_driver_version: u32,
    /// TUF Slot A/B launcher & installer contract version.
    pub installer_version: u32,
    /// N-1 regulatory content pack schema major version.
    pub content_pack_version: u32,
}

/// Source, contract, or consumer-lock artifact entry with canonical SHA-256 digest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactEntryV1 {
    /// Artifact kind (`source`, `contract`, `consumer-lock`, `built`).
    pub kind: String,
    /// Relative repository path or pinned `<repo>@<sha>:<path>` reference.
    pub path: String,
    /// Canonical 64-char lowercase SHA-256 hex digest.
    pub sha256: String,
}

/// Pinned nested repository dependency recorded on a consumer profile.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NestedDependencyV1 {
    /// Upstream repository URL.
    pub repo: String,
    /// Full 40-char lowercase Git commit SHA expected in the lockfile.
    pub git_sha: String,
    /// Canonical 64-char lowercase SHA-256 hex digest of its `Cargo.lock`.
    pub lock_sha256: String,
}

/// One profile row in the version 1 kit manifest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KitProfileRowV1 {
    /// Unique profile identifier.
    pub profile_id: String,
    /// Product owner identifier (`aifina`, `airesto`).
    pub product: String,
    /// Kit release label (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: String,
    /// Rust target triple.
    pub target: String,
    /// Sorted Cargo feature set label(s).
    pub features: Vec<String>,
    /// Implementation language (`rust`).
    pub language: String,
    /// SDK Git repository URL.
    pub git_repo: String,
    /// Full 40-char lowercase SDK Git commit SHA.
    pub git_sha: String,
    /// Crate version from `Cargo.toml` (e.g. `0.2.0`).
    pub crate_version: String,
    /// Kit label from `versions.toml` (e.g. `0.2.0-dev`).
    pub kit_label: String,
    /// Lockfile path inside the SDK repo.
    pub lock_path: String,
    /// Canonical SHA-256 of the SDK `Cargo.lock`.
    pub lock_sha256: String,
    /// Compiler version (`1.99.1`).
    pub rustc_version: String,
    /// Code generator / resolver version (`cargo 1.99.1`).
    pub generator_version: String,
    /// Mirrors `publish = false` from `Cargo.toml`.
    pub publish_allowed: bool,
    /// SPDX license identifier.
    pub license: String,
    /// Distribution rights policy.
    pub distribution_rights: String,
    /// Update source URI.
    pub update_source: String,
    /// Support window marker or date.
    pub support_until: String,
    /// Previous verified profile identifier, if any.
    pub previous_kit: Option<String>,
    /// Consumer Git repository URL.
    pub consumer_repo: String,
    /// Full 40-char lowercase consumer Git commit SHA.
    pub consumer_sha: String,
    /// Canonical SHA-256 of the consumer `Cargo.lock`.
    pub consumer_lock_sha256: String,
    /// Owning team or component.
    pub owner: String,
    /// Compatibility gate level (`C0`–`C3`).
    pub level: String,
    /// Lifecycle status (`previous_verified`, `candidate_on_E`, etc.).
    pub status: String,
    /// Nested pinned repository dependencies (must not be replaced by sibling checkouts).
    pub nested_dependencies: Vec<NestedDependencyV1>,
    /// Source, contract, and consumer-lock digests.
    pub artifacts: Vec<ArtifactEntryV1>,
    /// Explicit status of built binary archives.
    pub built_artifact_status: String,
    /// Independent 8-lane compatibility tuple.
    pub compatibility_lanes: CompatibilityLanesV1,
    /// Deterministic map of resolved dependency versions for diffing.
    pub resolved_deps: BTreeMap<String, String>,
    /// Informational provenance note.
    pub note: String,
}

impl KitProfileRowV1 {
    /// Returns the canonical 5-part row key `(product, sdk_release, target, features, language)`.
    #[must_use]
    pub fn row_key(&self) -> (&str, &str, &str, &[String], &str) {
        (
            &self.product,
            &self.sdk_release,
            &self.target,
            &self.features,
            &self.language,
        )
    }
}

/// Top-level version 1 kit manifest artifact (`contracts/kit-manifest-v1.json`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KitManifestV1 {
    /// Must equal `1`.
    pub manifest_schema_version: u32,
    /// Manifest owner.
    pub owner: String,
    /// Stability indicator (`dev`).
    pub stability: String,
    /// Path to `versions.toml`.
    pub versions_toml_path: String,
    /// Canonical SHA-256 of `versions.toml`.
    pub versions_toml_sha256: String,
    /// Path to workspace `Cargo.toml`.
    pub workspace_manifest_path: String,
    /// Canonical SHA-256 of workspace `Cargo.toml`.
    pub workspace_manifest_sha256: String,
    /// Mirrors `workspace.package.publish`.
    pub publish_allowed: bool,
    /// Crate version (`0.2.0`).
    pub package_version: String,
    /// BoM label (`0.2.0-dev`).
    pub kit_label: String,
    /// Rust toolchain version (`1.99.1`).
    pub rust_version: String,
    /// SPDX license identifier.
    pub license: String,
    /// SDK profiles (strictly one profile per row).
    pub profiles: Vec<KitProfileRowV1>,
}

/// Structured query for resolving one exact kit pair before unpacking.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairQuery<'a> {
    /// Target product (`aifina`, `airesto`).
    pub product: &'a str,
    /// Target platform triple.
    pub target: &'a str,
    /// Target language (`rust`).
    pub language: &'a str,
    /// Allowed kit release names. Empty list MUST fail closed.
    pub allowed_releases: &'a [&'a str],
    /// Allowed full SDK Git SHAs. Empty list MUST fail closed.
    pub allowed_git_shas: &'a [&'a str],
    /// Optional explicit pin to disambiguate overlapping rows.
    pub pinned_profile_id: Option<&'a str>,
    /// Optional observed SDK Git SHA to verify against the selected row (tamper check).
    pub observed_git_sha: Option<&'a str>,
    /// Optional observed SDK `Cargo.lock` SHA-256 to verify before unpack.
    pub observed_lock_sha256: Option<&'a str>,
    /// Optional observed nested dependency SHA (`repo`, `git_sha`) to catch sibling substitution.
    pub observed_nested_sha: Option<(&'a str, &'a str)>,
}

/// Deterministic difference between two resolved dependency graphs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DependencyDiff {
    /// First differing dependency key in canonical sorted order.
    pub package: String,
    /// Version recorded on the left profile (or `<absent>`).
    pub left_version: String,
    /// Version recorded on the right profile (or `<absent>`).
    pub right_version: String,
}

/// Typed pre-unpack failure preserving the last verified pair.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum KitResolveError {
    /// Manifest failed structural schema v1 validation.
    #[error("kit manifest schema v1 invalid on axis `{axis}`: {detail}")]
    SchemaInvalid {
        /// Failing axis or field.
        axis: String,
        /// Human-readable reason.
        detail: String,
    },
    /// Selection range is empty (fail-closed before unpack).
    #[error("empty selection range on axis `{axis}`; retained={retained:?}")]
    EmptyRange {
        /// Empty selection axis (`allowed_releases` or `allowed_git_shas`).
        axis: String,
        /// Previously verified profile id kept intact.
        retained: Option<String>,
    },
    /// No profile matched the requested product/target/language/release/SHA.
    #[error("missing target for `{product}` ({target}/{language}); retained={retained:?}")]
    MissingTarget {
        /// Requested product.
        product: String,
        /// Requested target triple.
        target: String,
        /// Requested language.
        language: String,
        /// Previously verified profile id kept intact.
        retained: Option<String>,
    },
    /// Multiple profiles overlapped with no unique pin.
    #[error("ambiguous overlap on axis `{axis}` candidates={candidates:?}; retained={retained:?}")]
    AmbiguousOverlap {
        /// Axis producing ambiguity.
        axis: String,
        /// Matching profile identifiers in sorted order.
        candidates: Vec<String>,
        /// Previously verified profile id kept intact.
        retained: Option<String>,
    },
    /// Digest or commit SHA mismatch under the same crate version (tamper or sibling swap).
    #[error(
        "sha mismatch on axis `{axis}` field `{field}` for crate_version `{crate_version}`: expected={expected} actual={actual}; retained={retained:?}"
    )]
    ShaTampered {
        /// Incompatible axis (`git_sha`, `lock_sha256`, `nested_dependency`).
        axis: String,
        /// Specific mismatched field or repo URI.
        field: String,
        /// Declared crate version (e.g. `0.2.0`).
        crate_version: String,
        /// Expected canonical hash or SHA.
        expected: String,
        /// Observed mismatched hash or SHA.
        actual: String,
        /// Previously verified profile id kept intact.
        retained: Option<String>,
    },
}

/// Validates schema v1 invariants across the entire manifest before any resolution.
pub fn validate_manifest_v1(manifest: &KitManifestV1) -> Result<(), KitResolveError> {
    if manifest.manifest_schema_version != 1 {
        return Err(KitResolveError::SchemaInvalid {
            axis: "manifest_schema_version".to_owned(),
            detail: format!("expected 1, got {}", manifest.manifest_schema_version),
        });
    }
    if manifest.publish_allowed {
        return Err(KitResolveError::SchemaInvalid {
            axis: "publish_allowed".to_owned(),
            detail: "publish=false is required until registry decision is approved".to_owned(),
        });
    }
    if !is_canonical_sha256_hex(&manifest.versions_toml_sha256) {
        return Err(KitResolveError::SchemaInvalid {
            axis: "versions_toml_sha256".to_owned(),
            detail: "must be 64 lowercase hex chars".to_owned(),
        });
    }
    if !is_canonical_sha256_hex(&manifest.workspace_manifest_sha256) {
        return Err(KitResolveError::SchemaInvalid {
            axis: "workspace_manifest_sha256".to_owned(),
            detail: "must be 64 lowercase hex chars".to_owned(),
        });
    }
    if manifest.profiles.is_empty() {
        return Err(KitResolveError::SchemaInvalid {
            axis: "profiles".to_owned(),
            detail: "at least one profile row is required".to_owned(),
        });
    }

    let mut seen_ids = BTreeSet::new();
    let mut seen_keys = BTreeSet::new();

    for row in &manifest.profiles {
        if !seen_ids.insert(row.profile_id.as_str()) {
            return Err(KitResolveError::SchemaInvalid {
                axis: "profile_id".to_owned(),
                detail: format!("duplicate profile_id `{}`", row.profile_id),
            });
        }
        let key = (
            row.product.as_str(),
            row.sdk_release.as_str(),
            row.target.as_str(),
            row.features.as_slice(),
            row.language.as_str(),
        );
        if !seen_keys.insert(key) {
            return Err(KitResolveError::SchemaInvalid {
                axis: "row_key".to_owned(),
                detail: format!("duplicate row key for profile `{}`", row.profile_id),
            });
        }
        if !is_canonical_git_sha(&row.git_sha) {
            return Err(KitResolveError::SchemaInvalid {
                axis: "git_sha".to_owned(),
                detail: format!("invalid 40-char git sha on `{}`", row.profile_id),
            });
        }
        if !is_canonical_git_sha(&row.consumer_sha) {
            return Err(KitResolveError::SchemaInvalid {
                axis: "consumer_sha".to_owned(),
                detail: format!("invalid 40-char consumer sha on `{}`", row.profile_id),
            });
        }
        if !is_canonical_sha256_hex(&row.lock_sha256)
            || !is_canonical_sha256_hex(&row.consumer_lock_sha256)
        {
            return Err(KitResolveError::SchemaInvalid {
                axis: "lock_sha256".to_owned(),
                detail: format!("invalid 64-char lock sha256 on `{}`", row.profile_id),
            });
        }
        if row.publish_allowed {
            return Err(KitResolveError::SchemaInvalid {
                axis: "publish_allowed".to_owned(),
                detail: format!("row `{}` cannot enable publish", row.profile_id),
            });
        }
        if row.artifacts.is_empty() {
            return Err(KitResolveError::SchemaInvalid {
                axis: "artifacts".to_owned(),
                detail: format!("row `{}` must declare source artifacts", row.profile_id),
            });
        }
        for art in &row.artifacts {
            if !is_canonical_sha256_hex(&art.sha256) {
                return Err(KitResolveError::SchemaInvalid {
                    axis: "artifacts.sha256".to_owned(),
                    detail: format!(
                        "invalid sha256 on `{}` artifact `{}`",
                        row.profile_id, art.path
                    ),
                });
            }
        }
        for nested in &row.nested_dependencies {
            if !is_canonical_git_sha(&nested.git_sha)
                || !is_canonical_sha256_hex(&nested.lock_sha256)
            {
                return Err(KitResolveError::SchemaInvalid {
                    axis: "nested_dependencies".to_owned(),
                    detail: format!(
                        "invalid nested pin on `{}` for `{}`",
                        row.profile_id, nested.repo
                    ),
                });
            }
        }
    }

    Ok(())
}

/// Resolves exactly one kit pair or returns a structured pre-unpack rejection.
pub fn resolve_pair<'a>(
    manifest: &'a KitManifestV1,
    query: &PairQuery<'_>,
    previous_verified: Option<&str>,
) -> Result<&'a KitProfileRowV1, KitResolveError> {
    validate_manifest_v1(manifest)?;
    let retained = previous_verified.map(str::to_owned);

    if query.allowed_releases.is_empty() {
        return Err(KitResolveError::EmptyRange {
            axis: "allowed_releases".to_owned(),
            retained,
        });
    }
    if query.allowed_git_shas.is_empty() {
        return Err(KitResolveError::EmptyRange {
            axis: "allowed_git_shas".to_owned(),
            retained,
        });
    }

    let mut matches: Vec<&'a KitProfileRowV1> = manifest
        .profiles
        .iter()
        .filter(|row| {
            row.product == query.product
                && row.target == query.target
                && row.language == query.language
                && query.allowed_releases.contains(&row.sdk_release.as_str())
                && query.allowed_git_shas.contains(&row.git_sha.as_str())
        })
        .collect();

    if let Some(pin_id) = query.pinned_profile_id {
        matches.retain(|row| row.profile_id == pin_id);
    }

    let selected = match matches.as_slice() {
        [] => {
            return Err(KitResolveError::MissingTarget {
                product: query.product.to_owned(),
                target: query.target.to_owned(),
                language: query.language.to_owned(),
                retained,
            });
        }
        [single] => *single,
        many => {
            let mut candidates: Vec<String> = many.iter().map(|r| r.profile_id.clone()).collect();
            candidates.sort();
            return Err(KitResolveError::AmbiguousOverlap {
                axis: "sdk_release".to_owned(),
                candidates,
                retained,
            });
        }
    };

    if let Some(actual_git) = query.observed_git_sha
        && actual_git != selected.git_sha
    {
        return Err(KitResolveError::ShaTampered {
            axis: "git_sha".to_owned(),
            field: "gitSha".to_owned(),
            crate_version: selected.crate_version.clone(),
            expected: selected.git_sha.clone(),
            actual: actual_git.to_owned(),
            retained,
        });
    }

    if let Some(actual_lock) = query.observed_lock_sha256
        && actual_lock != selected.lock_sha256
    {
        return Err(KitResolveError::ShaTampered {
            axis: "lock_sha256".to_owned(),
            field: "lockSha256".to_owned(),
            crate_version: selected.crate_version.clone(),
            expected: selected.lock_sha256.clone(),
            actual: actual_lock.to_owned(),
            retained,
        });
    }

    if let Some((repo, actual_nested_sha)) = query.observed_nested_sha
        && let Some(pinned) = selected.nested_dependencies.iter().find(|n| n.repo == repo)
        && actual_nested_sha != pinned.git_sha
    {
        return Err(KitResolveError::ShaTampered {
            axis: "nested_dependency".to_owned(),
            field: repo.to_owned(),
            crate_version: selected.crate_version.clone(),
            expected: pinned.git_sha.clone(),
            actual: actual_nested_sha.to_owned(),
            retained,
        });
    }

    Ok(selected)
}

/// Legacy v0 version-only selector kept strictly for rollback comparison in tests.
///
/// Demonstrates why matching only `crate_version` (`0.2.0`) fails to catch a tampered SHA.
#[must_use]
pub fn legacy_v0_select_by_crate_version<'a>(
    manifest: &'a KitManifestV1,
    product: &str,
    crate_version: &str,
) -> Option<&'a KitProfileRowV1> {
    manifest
        .profiles
        .iter()
        .find(|row| row.product == product && row.crate_version == crate_version)
}

/// Returns the first deterministically ordered dependency difference between two profiles.
#[must_use]
pub fn first_differing_dependency(
    left: &KitProfileRowV1,
    right: &KitProfileRowV1,
) -> Option<DependencyDiff> {
    let all_keys: BTreeSet<&str> = left
        .resolved_deps
        .keys()
        .chain(right.resolved_deps.keys())
        .map(String::as_str)
        .collect();
    for key in all_keys {
        let lv = left
            .resolved_deps
            .get(key)
            .map_or("<absent>", String::as_str);
        let rv = right
            .resolved_deps
            .get(key)
            .map_or("<absent>", String::as_str);
        if lv != rv {
            return Some(DependencyDiff {
                package: key.to_owned(),
                left_version: lv.to_owned(),
                right_version: rv.to_owned(),
            });
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::Path;

    use super::*;

    const SDK_E: &str = "4f8a044b08d43077ac7f4514da4ce864873b2046";
    const SDK_PREV: &str = "77fccec83304ab4d82e4973383af726c9443e184";
    const AIFINA_NESTED_PIN: &str = "def67da382a4ea27a45e9d5bc8ce57429e8feb7e";
    const AIFINA_SIBLING_SHA: &str = "455fb1e0a33e6ef9c99574444cbfaa47f9718092";
    const TAMPERED_SHA: &str = "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef";

    fn load_repo_manifest() -> Result<KitManifestV1, Box<dyn std::error::Error>> {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/kit-manifest-v1.json");
        let bytes = fs::read(path)?;
        let manifest: KitManifestV1 = serde_json::from_slice(&bytes)?;
        Ok(manifest)
    }

    #[test]
    fn z313_resolve_a2_and_r5_on_e_tamper_recover_and_upgrade_only_r4_to_r5()
    -> Result<(), Box<dyn std::error::Error>> {
        let manifest = load_repo_manifest()?;
        validate_manifest_v1(&manifest)?;

        // 1. Resolve A2 and R5 independently on E = 4f8a044b08d4.
        let a2 = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A2"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        )?;
        assert_eq!(a2.profile_id, "aifina-A2-linux-x64-rust");

        let r5 = resolve_pair(
            &manifest,
            &PairQuery {
                product: "airesto",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["R5"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: Some((
                    "https://github.com/axiomasoft/aifina.git",
                    AIFINA_NESTED_PIN,
                )),
            },
            Some("airesto-R4-linux-x64-rust"),
        )?;
        assert_eq!(r5.profile_id, "airesto-R5-linux-x64-rust");

        // 2. First differing dependency between A2 and R5 (both pinned to E).
        let diff = first_differing_dependency(a2, r5)
            .ok_or("expected differing dependency between A2 and R5")?;
        assert_eq!(diff.package, "ahash");
        assert_eq!(diff.left_version, "0.8.16");
        assert_eq!(diff.right_version, "0.8.17");
        assert_eq!(
            a2.resolved_deps
                .get("axioma-core.getrandom")
                .map(String::as_str),
            Some("0.4.3")
        );
        assert_eq!(
            r5.resolved_deps
                .get("axioma-core.getrandom")
                .map(String::as_str),
            Some("0.4.4")
        );

        // 3. Tamper SHA on A2 while keeping crate version 0.2.0 -> rejected before unpack.
        let tamper_err = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A2"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(TAMPERED_SHA),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        );
        assert!(matches!(
            tamper_err,
            Err(KitResolveError::ShaTampered {
                ref axis,
                ref crate_version,
                ref retained,
                ..
            }) if axis == "git_sha"
                && crate_version == "0.2.0"
                && retained.as_deref() == Some("aifina-A1-linux-x64-rust")
        ));

        // Sibling checkout substitution on airesto (455fb1e0 instead of def67da3) must also fail.
        let sibling_err = resolve_pair(
            &manifest,
            &PairQuery {
                product: "airesto",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["R5"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: Some((
                    "https://github.com/axiomasoft/aifina.git",
                    AIFINA_SIBLING_SHA,
                )),
            },
            Some("airesto-R4-linux-x64-rust"),
        );
        assert!(matches!(
            sibling_err,
            Err(KitResolveError::ShaTampered { ref axis, .. }) if axis == "nested_dependency"
        ));

        // 4. Remove tamper and upgrade only R4 -> R5; A2 stays unchanged, old A1 and R4 remain resolvable.
        let a2_after = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A2"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        )?;
        assert_eq!(a2_after, a2);

        let a1 = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A1"],
                allowed_git_shas: &[SDK_PREV],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_PREV),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            None,
        )?;
        assert_eq!(a1.profile_id, "aifina-A1-linux-x64-rust");

        let r4 = resolve_pair(
            &manifest,
            &PairQuery {
                product: "airesto",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["R4"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            None,
        )?;
        assert_eq!(r4.profile_id, "airesto-R4-linux-x64-rust");
        Ok(())
    }

    #[test]
    fn empty_range_missing_target_and_ambiguous_overlap_fail_closed_separately()
    -> Result<(), Box<dyn std::error::Error>> {
        let manifest = load_repo_manifest()?;

        let empty_rel = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &[],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: None,
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        );
        assert!(matches!(empty_rel, Err(KitResolveError::EmptyRange { .. })));

        let missing = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "aarch64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A2"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: None,
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        );
        assert!(matches!(
            missing,
            Err(KitResolveError::MissingTarget { .. })
        ));

        // Both R4 and R5 match E without a pin -> ambiguous overlap.
        let overlap = resolve_pair(
            &manifest,
            &PairQuery {
                product: "airesto",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["R4", "R5"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: None,
                observed_git_sha: None,
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("airesto-R4-linux-x64-rust"),
        );
        assert!(matches!(
            overlap,
            Err(KitResolveError::AmbiguousOverlap { ref candidates, .. })
                if candidates == &vec![
                    "airesto-R4-linux-x64-rust".to_owned(),
                    "airesto-R5-linux-x64-rust".to_owned()
                ]
        ));

        // Disambiguating with explicit pin succeeds.
        let pinned = resolve_pair(
            &manifest,
            &PairQuery {
                product: "airesto",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["R4", "R5"],
                allowed_git_shas: &[SDK_E],
                pinned_profile_id: Some("airesto-R5-linux-x64-rust"),
                observed_git_sha: Some(SDK_E),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("airesto-R4-linux-x64-rust"),
        )?;
        assert_eq!(pinned.profile_id, "airesto-R5-linux-x64-rust");
        Ok(())
    }

    #[test]
    fn rollback_comparison_v0_version_only_vs_v1_strict_manifest()
    -> Result<(), Box<dyn std::error::Error>> {
        let manifest = load_repo_manifest()?;

        // Legacy v0 selector matches crate_version 0.2.0 blindly and returns the first row
        // (even if caller holds a tampered SHA or expected A2 instead of A1).
        let v0 = legacy_v0_select_by_crate_version(&manifest, "aifina", "0.2.0")
            .ok_or("expected legacy v0 match")?;
        assert_eq!(v0.profile_id, "aifina-A1-linux-x64-rust");
        assert_ne!(v0.git_sha, TAMPERED_SHA);

        // Strict v1 rejects tampered SHA under 0.2.0 before unpack.
        let v1_tamper = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A1"],
                allowed_git_shas: &[SDK_PREV],
                pinned_profile_id: None,
                observed_git_sha: Some(TAMPERED_SHA),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            Some("aifina-A1-linux-x64-rust"),
        );
        assert!(matches!(
            v1_tamper,
            Err(KitResolveError::ShaTampered { .. })
        ));

        // Both v0 and v1 resolve the genuine old pair A1 successfully.
        let v1_ok = resolve_pair(
            &manifest,
            &PairQuery {
                product: "aifina",
                target: "x86_64-unknown-linux-gnu",
                language: "rust",
                allowed_releases: &["A1"],
                allowed_git_shas: &[SDK_PREV],
                pinned_profile_id: None,
                observed_git_sha: Some(SDK_PREV),
                observed_lock_sha256: None,
                observed_nested_sha: None,
            },
            None,
        )?;
        assert_eq!(v1_ok.profile_id, v0.profile_id);
        Ok(())
    }
}
