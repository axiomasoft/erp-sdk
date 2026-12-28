//! Immutable shared 8-section & 3-first-session-entry documentation builder on snapshot E (G35b).

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::jcs_sha256_hex;
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::is_canonical_sha256_hex;
use crate::shared_index::{
    BookmarkQuery, SharedIndexEntryV1, SharedIndexV1, SupportState, is_canonical_git_sha,
    resolve_bookmark, validate_shared_index_v1,
};

/// Required 3 first-session entry identifiers per `execution/25-kits/specs/offline.md`.
pub const REQUIRED_FIRST_SESSION_ENTRIES: &[&str] = &[
    "modify-existing-document",
    "add-custom-document",
    "connect-external-app",
];

/// Required 8 shared section identifiers per `execution/25-kits/specs/offline.md`.
pub const REQUIRED_SHARED_SECTIONS: &[&str] = &[
    "first-session",
    "extend-form",
    "receive-event",
    "model-and-permissions",
    "api-and-errors",
    "ui-and-examples",
    "studio-and-mcp",
    "upgrade-and-deprecation",
];

const FORBIDDEN_MUTABLE_REFS: &[&str] = &["latest", "main", "master", "head"];

fn is_mutable_token(value: &str) -> bool {
    let lower = value.trim().to_ascii_lowercase();
    if FORBIDDEN_MUTABLE_REFS.contains(&lower.as_str()) {
        return true;
    }
    lower.contains("/latest")
        || lower.contains("/main")
        || lower.contains("@latest")
        || lower.contains("@main")
}

/// One of the 3 first-session entry points inside snapshot E.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FirstSessionEntryV1 {
    /// Stable entry identifier.
    pub entry_id: String,
    /// Russian title.
    pub title_ru: String,
    /// English title.
    pub title_en: String,
    /// Required author/integrator role.
    pub role: String,
    /// Where the output artifact is stored.
    pub result_location: String,
    /// Reference resolved via index binding (never hardcoded product URL).
    pub working_example_ref: String,
    /// Pinned shared source reference on snapshot E.
    pub source_ref: String,
    /// Rollback path preserving previous verified state.
    pub rollback_path: String,
    /// Explicit release limitation.
    pub release_limit: String,
}

/// Product link derived exclusively from a validated `SharedIndexEntryV1` row.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SectionProductLinkV1 {
    /// Source index row identifier.
    pub index_entry_id: String,
    /// Stable operation/module key.
    pub operation_key: String,
    /// Owning SDK team.
    pub owner: String,
    /// Product identifier.
    pub product: String,
    /// Installed SDK release label.
    pub sdk_release: String,
    /// Independent article version.
    pub article_version: String,
    /// Documentation language.
    pub language: String,
    /// Exact versioned article URI from the index row.
    pub canonical_uri: String,
    /// Content SHA-256 digest from the index row.
    pub article_content_sha256: String,
    /// Support state from the index row.
    pub support_state: SupportState,
    /// Explicit limitation reason from the index row.
    pub limitation_reason: String,
    /// Whether the index row exposes a real HTTP binding.
    pub http_binding_present: bool,
}

impl SectionProductLinkV1 {
    fn from_index_entry(entry: &SharedIndexEntryV1) -> Self {
        Self {
            index_entry_id: entry.entry_id.clone(),
            operation_key: entry.operation_key.clone(),
            owner: entry.owner.clone(),
            product: entry.product.clone(),
            sdk_release: entry.installed_release.sdk_release.clone(),
            article_version: entry.article_version.clone(),
            language: entry.language.clone(),
            canonical_uri: entry.article.canonical_uri.clone(),
            article_content_sha256: entry.article.content_sha256.clone(),
            support_state: entry.support_state,
            limitation_reason: entry.limitation_reason.clone(),
            http_binding_present: entry.http_binding.is_some(),
        }
    }
}

/// Immutable fragment payload hashed via RFC 8785 JCS SHA-256.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct SectionFragmentPayload<'a> {
    section_id: &'a str,
    title_ru: &'a str,
    title_en: &'a str,
    summary_ru: &'a str,
    summary_en: &'a str,
    shared_source_ref: &'a str,
    shared_source_sha256: &'a str,
    requires_product_index_link: bool,
    allowed_link_classes: &'a [String],
}

/// One of the 8 shared documentation sections.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SharedSectionV1 {
    /// Stable section identifier.
    pub section_id: String,
    /// Russian title.
    pub title_ru: String,
    /// English title.
    pub title_en: String,
    /// Russian summary.
    pub summary_ru: String,
    /// English summary.
    pub summary_en: String,
    /// Pinned shared source reference on snapshot E.
    pub shared_source_ref: String,
    /// Canonical SHA-256 of the pinned shared source file on E.
    pub shared_source_sha256: String,
    /// Whether product-specific documentation attaches an index row here.
    pub requires_product_index_link: bool,
    /// Allowed link classes for this section.
    pub allowed_link_classes: Vec<String>,
    /// Canonical JCS SHA-256 of this section's immutable fragment content.
    pub fragment_sha256: String,
    /// Product links attached solely from validated `SharedIndexEntryV1` rows.
    pub product_links: Vec<SectionProductLinkV1>,
}

/// Top-level immutable shared sections template (`contracts/shared-sections-e-v1.json`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SharedSectionsSnapshotV1 {
    /// Must equal `1`.
    pub snapshot_schema_version: u32,
    /// Immutable snapshot identifier.
    pub snapshot_id: String,
    /// Snapshot owner (`axioma-platform`).
    pub owner: String,
    /// Pinned ERP SDK commit SHA for release point E.
    pub erp_sdk_git_sha: String,
    /// Canonical SHA-256 of `versions.toml` at E.
    pub versions_toml_sha256: String,
    /// Canonical SHA-256 of `Cargo.toml` at E.
    pub cargo_toml_sha256: String,
    /// Canonical SHA-256 of `contracts/shared-index-v1.json`.
    pub shared_index_sha256: String,
    /// Supported documentation languages.
    pub supported_doc_languages: Vec<String>,
    /// Substrings forbidden inside the shared E template (no hardcoded product links).
    pub forbidden_direct_product_refs: Vec<String>,
    /// Exactly 3 first-session entry points.
    pub first_session_entries: Vec<FirstSessionEntryV1>,
    /// Exactly 8 shared documentation sections.
    pub sections: Vec<SharedSectionV1>,
}

/// Source digests observed at build time to detect post-snapshot `main` drift.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ObservedSourceDigests<'a> {
    /// Git commit SHA of the source tree being read.
    pub erp_sdk_git_sha: &'a str,
    /// Observed SHA-256 of `versions.toml`.
    pub versions_toml_sha256: &'a str,
    /// Observed SHA-256 of `Cargo.toml`.
    pub cargo_toml_sha256: &'a str,
}

/// Binding attaching a product index lookup (never a raw URL) to one shared section.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SectionIndexBinding<'a> {
    /// Target section identifier among the 8 shared sections.
    pub section_id: &'a str,
    /// Bookmark key resolved through G35a `resolve_bookmark`.
    pub bookmark_key: &'a str,
}

/// Parameters for assembling one product-specific documentation snapshot from E.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuildSnapshotRequest<'a> {
    /// Target product (`aifina`, `airesto`).
    pub product: &'a str,
    /// Target installed SDK release (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: &'a str,
    /// Target host profile identifier.
    pub host_profile: &'a str,
    /// Target documentation language (`ru`, `en`).
    pub language: &'a str,
    /// Section-to-index-key bindings (product URLs never accepted directly).
    pub bindings: &'a [SectionIndexBinding<'a>],
    /// Previously verified snapshot identifier preserved on any rejection.
    pub previous_snapshot: &'a str,
}

/// Assembled immutable documentation snapshot with deterministic JCS payload digest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BuiltDocsSnapshotV1 {
    /// Immutable template snapshot identifier.
    pub snapshot_id: String,
    /// Bound product.
    pub product: String,
    /// Bound SDK release.
    pub sdk_release: String,
    /// Bound host profile.
    pub host_profile: String,
    /// Bound documentation language.
    pub language: String,
    /// Pinned ERP SDK commit SHA E.
    pub erp_sdk_git_sha: String,
    /// Deterministic RFC 8785 JCS SHA-256 over the assembled snapshot contents.
    pub payload_sha256: String,
    /// Immutable 3 first-session entries.
    pub first_session_entries: Vec<FirstSessionEntryV1>,
    /// Immutable 8 shared sections with attached index-derived product links.
    pub sections: Vec<SharedSectionV1>,
    /// Sorted list of attached index entry ids.
    pub attached_index_entries: Vec<String>,
}

/// Typed failures preserving the previous snapshot and listing available releases.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum SharedSectionsError {
    /// Structural or invariant validation failure on the shared E template.
    #[error("shared sections snapshot invalid on `{axis}`: {detail}")]
    SchemaInvalid {
        /// Failing field or axis.
        axis: String,
        /// Human-readable reason.
        detail: String,
    },
    /// Shared template attempted to embed a hardcoded product reference directly.
    #[error("direct product ref `{token}` is forbidden in shared section `{section_id}`")]
    DirectProductRefForbidden {
        /// Section or entry containing the forbidden reference.
        section_id: String,
        /// Forbidden token matched.
        token: String,
    },
    /// Observed source input diverged from pinned snapshot E (e.g. post-snapshot `main` edit).
    #[error(
        "main branch drift on `{field}`: expected={expected} actual={actual}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    MainBranchDriftDetected {
        /// Drifting field (`erp_sdk_git_sha`, `versions_toml_sha256`, `cargo_toml_sha256`).
        field: String,
        /// Pinned E value.
        expected: String,
        /// Observed drifting value.
        actual: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Section fragment digest diverged from pinned snapshot E.
    #[error(
        "fragment digest mismatch on `{section_id}`: expected={expected} actual={actual}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    FragmentDigestMismatch {
        /// Drifting section id.
        section_id: String,
        /// Expected JCS SHA-256.
        expected: String,
        /// Computed JCS SHA-256.
        actual: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Binding failed via G35a index resolution or unknown section id.
    #[error(
        "index binding rejected: {detail}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    IndexBindingRejected {
        /// Human-readable reason.
        detail: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// RFC 8785 JCS canonicalization failure.
    #[error("JCS canonicalization failed: {0}")]
    JcsFailed(String),
}

fn schema_err(axis: &str, detail: impl Into<String>) -> SharedSectionsError {
    SharedSectionsError::SchemaInvalid {
        axis: axis.to_owned(),
        detail: detail.into(),
    }
}

/// Computes the deterministic RFC 8785 JCS SHA-256 digest of a section's immutable fragment.
pub fn compute_section_fragment_sha256(
    section: &SharedSectionV1,
) -> Result<String, SharedSectionsError> {
    let payload = SectionFragmentPayload {
        section_id: &section.section_id,
        title_ru: &section.title_ru,
        title_en: &section.title_en,
        summary_ru: &section.summary_ru,
        summary_en: &section.summary_en,
        shared_source_ref: &section.shared_source_ref,
        shared_source_sha256: &section.shared_source_sha256,
        requires_product_index_link: section.requires_product_index_link,
        allowed_link_classes: &section.allowed_link_classes,
    };
    jcs_sha256_hex(&payload).map_err(|e| SharedSectionsError::JcsFailed(e.to_string()))
}

fn check_no_direct_product_refs(
    id: &str,
    fields: &[&str],
    forbidden: &[String],
) -> Result<(), SharedSectionsError> {
    for value in fields {
        for token in forbidden {
            if value.contains(token.as_str()) {
                return Err(SharedSectionsError::DirectProductRefForbidden {
                    section_id: id.to_owned(),
                    token: token.clone(),
                });
            }
        }
    }
    Ok(())
}

/// Validates the base snapshot E template: 3 first-session entries, 8 sections, zero direct product links.
pub fn validate_shared_sections_template(
    template: &SharedSectionsSnapshotV1,
) -> Result<(), SharedSectionsError> {
    if template.snapshot_schema_version != 1 {
        return Err(schema_err(
            "snapshot_schema_version",
            format!("expected 1, got {}", template.snapshot_schema_version),
        ));
    }
    if template.snapshot_id.trim().is_empty() || is_mutable_token(&template.snapshot_id) {
        return Err(schema_err("snapshot_id", "must be non-empty and immutable"));
    }
    if !is_canonical_git_sha(&template.erp_sdk_git_sha) {
        return Err(schema_err(
            "erp_sdk_git_sha",
            "must be 40 lowercase hex chars",
        ));
    }
    for (axis, digest) in [
        ("versions_toml_sha256", &template.versions_toml_sha256),
        ("cargo_toml_sha256", &template.cargo_toml_sha256),
        ("shared_index_sha256", &template.shared_index_sha256),
    ] {
        if !is_canonical_sha256_hex(digest) {
            return Err(schema_err(axis, "must be 64 lowercase hex chars"));
        }
    }

    let entry_ids: BTreeSet<&str> = template
        .first_session_entries
        .iter()
        .map(|e| e.entry_id.as_str())
        .collect();
    let expected_entries: BTreeSet<&str> = REQUIRED_FIRST_SESSION_ENTRIES.iter().copied().collect();
    if template.first_session_entries.len() != 3 || entry_ids != expected_entries {
        return Err(schema_err(
            "first_session_entries",
            "snapshot E must contain exactly the 3 required first-session entries",
        ));
    }
    for entry in &template.first_session_entries {
        if is_mutable_token(&entry.source_ref) || is_mutable_token(&entry.working_example_ref) {
            return Err(schema_err(
                "first_session_entries",
                format!("entry `{}` contains forbidden mutable ref", entry.entry_id),
            ));
        }
        check_no_direct_product_refs(
            &entry.entry_id,
            &[
                &entry.title_ru,
                &entry.title_en,
                &entry.working_example_ref,
                &entry.source_ref,
                &entry.release_limit,
            ],
            &template.forbidden_direct_product_refs,
        )?;
    }

    let section_ids: BTreeSet<&str> = template
        .sections
        .iter()
        .map(|s| s.section_id.as_str())
        .collect();
    let expected_sections: BTreeSet<&str> = REQUIRED_SHARED_SECTIONS.iter().copied().collect();
    if template.sections.len() != 8 || section_ids != expected_sections {
        return Err(schema_err(
            "sections",
            "snapshot E must contain exactly the 8 required shared sections",
        ));
    }
    for section in &template.sections {
        if !section.product_links.is_empty() {
            return Err(schema_err(
                "sections.product_links",
                format!(
                    "base template section `{}` cannot embed direct product links",
                    section.section_id
                ),
            ));
        }
        if is_mutable_token(&section.shared_source_ref) {
            return Err(schema_err(
                "sections.shared_source_ref",
                format!(
                    "section `{}` contains forbidden mutable ref",
                    section.section_id
                ),
            ));
        }
        if !is_canonical_sha256_hex(&section.shared_source_sha256) {
            return Err(schema_err(
                "sections.shared_source_sha256",
                format!("section `{}` has invalid source sha256", section.section_id),
            ));
        }
        check_no_direct_product_refs(
            &section.section_id,
            &[
                &section.title_ru,
                &section.title_en,
                &section.summary_ru,
                &section.summary_en,
                &section.shared_source_ref,
            ],
            &template.forbidden_direct_product_refs,
        )?;
        let actual_frag = compute_section_fragment_sha256(section)?;
        if actual_frag != section.fragment_sha256 {
            return Err(SharedSectionsError::FragmentDigestMismatch {
                section_id: section.section_id.clone(),
                expected: section.fragment_sha256.clone(),
                actual: actual_frag,
                retained_snapshot: template.snapshot_id.clone(),
                available_releases: Vec::new(),
            });
        }
    }
    Ok(())
}

fn collect_releases(index: &SharedIndexV1, product: &str) -> Vec<String> {
    let scoped: Vec<String> = index
        .entries
        .iter()
        .filter(|e| e.product == product)
        .map(|e| e.installed_release.sdk_release.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    if !scoped.is_empty() {
        return scoped;
    }
    index
        .entries
        .iter()
        .map(|e| e.installed_release.sdk_release.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect()
}

/// Assembles a reproducible product snapshot strictly from pinned E and validated index rows.
pub fn build_product_snapshot(
    template: &SharedSectionsSnapshotV1,
    index: &SharedIndexV1,
    observed: &ObservedSourceDigests<'_>,
    req: &BuildSnapshotRequest<'_>,
) -> Result<BuiltDocsSnapshotV1, SharedSectionsError> {
    validate_shared_sections_template(template)?;
    validate_shared_index_v1(index).map_err(|e| SharedSectionsError::IndexBindingRejected {
        detail: e.to_string(),
        retained_snapshot: req.previous_snapshot.to_owned(),
        available_releases: collect_releases(index, req.product),
    })?;
    let releases = collect_releases(index, req.product);

    for (field, expected, actual) in [
        (
            "erp_sdk_git_sha",
            template.erp_sdk_git_sha.as_str(),
            observed.erp_sdk_git_sha,
        ),
        (
            "versions_toml_sha256",
            template.versions_toml_sha256.as_str(),
            observed.versions_toml_sha256,
        ),
        (
            "cargo_toml_sha256",
            template.cargo_toml_sha256.as_str(),
            observed.cargo_toml_sha256,
        ),
    ] {
        if expected != actual {
            return Err(SharedSectionsError::MainBranchDriftDetected {
                field: field.to_owned(),
                expected: expected.to_owned(),
                actual: actual.to_owned(),
                retained_snapshot: req.previous_snapshot.to_owned(),
                available_releases: releases,
            });
        }
    }

    let mut sections = template.sections.clone();
    let mut section_pos: BTreeMap<String, usize> = BTreeMap::new();
    for (idx, sec) in sections.iter().enumerate() {
        section_pos.insert(sec.section_id.clone(), idx);
    }

    let mut attached_ids = BTreeSet::new();
    for binding in req.bindings {
        let Some(&pos) = section_pos.get(binding.section_id) else {
            return Err(SharedSectionsError::IndexBindingRejected {
                detail: format!("unknown section `{}`", binding.section_id),
                retained_snapshot: req.previous_snapshot.to_owned(),
                available_releases: releases,
            });
        };
        let resolved = resolve_bookmark(
            index,
            &BookmarkQuery {
                key: binding.bookmark_key,
                product: Some(req.product),
                sdk_release: Some(req.sdk_release),
                host_profile: Some(req.host_profile),
                language: req.language,
                access_scope: None,
                article_version: None,
                owner: None,
            },
            req.previous_snapshot,
        )
        .map_err(|e| SharedSectionsError::IndexBindingRejected {
            detail: e.to_string(),
            retained_snapshot: req.previous_snapshot.to_owned(),
            available_releases: releases.clone(),
        })?;
        attached_ids.insert(resolved.entry.entry_id.clone());
        if let Some(target_section) = sections.get_mut(pos) {
            target_section
                .product_links
                .push(SectionProductLinkV1::from_index_entry(resolved.entry));
        }
    }

    let attached_index_entries: Vec<String> = attached_ids.into_iter().collect();
    let digest_payload = serde_json::json!({
        "snapshotId": template.snapshot_id,
        "product": req.product,
        "sdkRelease": req.sdk_release,
        "hostProfile": req.host_profile,
        "language": req.language,
        "erpSdkGitSha": template.erp_sdk_git_sha,
        "firstSessionEntries": template.first_session_entries,
        "sections": sections,
        "attachedIndexEntries": attached_index_entries,
    });
    let payload_sha256 = jcs_sha256_hex(&digest_payload)
        .map_err(|e| SharedSectionsError::JcsFailed(e.to_string()))?;

    Ok(BuiltDocsSnapshotV1 {
        snapshot_id: template.snapshot_id.clone(),
        product: req.product.to_owned(),
        sdk_release: req.sdk_release.to_owned(),
        host_profile: req.host_profile.to_owned(),
        language: req.language.to_owned(),
        erp_sdk_git_sha: template.erp_sdk_git_sha.clone(),
        payload_sha256,
        first_session_entries: template.first_session_entries.clone(),
        sections,
        attached_index_entries,
    })
}

/// Verifies every section and attached link matches an expected snapshot inventory (rollback check).
pub fn verify_snapshot_links_against_inventory(
    built: &BuiltDocsSnapshotV1,
    expected_section_uris: &BTreeMap<String, Vec<String>>,
) -> Result<(), SharedSectionsError> {
    if built.sections.len() != 8 || built.first_session_entries.len() != 3 {
        return Err(schema_err(
            "inventory",
            "built snapshot must retain all 8 sections and 3 first-session entries",
        ));
    }
    for sec in &built.sections {
        let actual_uris: Vec<String> = sec
            .product_links
            .iter()
            .map(|l| l.canonical_uri.clone())
            .collect();
        let expected_uris = expected_section_uris
            .get(&sec.section_id)
            .cloned()
            .unwrap_or_default();
        if actual_uris != expected_uris {
            return Err(schema_err(
                "inventory",
                format!(
                    "section `{}` URIs drifted: expected={expected_uris:?} actual={actual_uris:?}",
                    sec.section_id
                ),
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::Path;

    use super::*;

    fn load_template() -> Result<SharedSectionsSnapshotV1, Box<dyn std::error::Error>> {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/shared-sections-e-v1.json");
        Ok(serde_json::from_slice(&fs::read(path)?)?)
    }

    fn load_index() -> Result<SharedIndexV1, Box<dyn std::error::Error>> {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/shared-index-v1.json");
        Ok(serde_json::from_slice(&fs::read(path)?)?)
    }

    #[test]
    fn snapshot_e_template_contains_eight_sections_three_entries_and_no_product_links()
    -> Result<(), Box<dyn std::error::Error>> {
        let template = load_template()?;
        validate_shared_sections_template(&template)?;
        assert_eq!(template.sections.len(), 8);
        assert_eq!(template.first_session_entries.len(), 3);
        assert!(template.sections.iter().all(|s| s.product_links.is_empty()));

        // Injecting a hardcoded product path into a shared section must fail validation.
        let mut polluted = template.clone();
        polluted.sections[1].summary_ru.push_str(" aifina/orders");
        assert!(matches!(
            validate_shared_sections_template(&polluted),
            Err(SharedSectionsError::DirectProductRefForbidden { .. })
        ));
        Ok(())
    }

    #[test]
    fn build_reproducible_and_immune_to_main_branch_drift() -> Result<(), Box<dyn std::error::Error>>
    {
        let template = load_template()?;
        let index = load_index()?;
        let pinned_observed = ObservedSourceDigests {
            erp_sdk_git_sha: &template.erp_sdk_git_sha,
            versions_toml_sha256: &template.versions_toml_sha256,
            cargo_toml_sha256: &template.cargo_toml_sha256,
        };
        let a2_bindings = [
            SectionIndexBinding {
                section_id: "extend-form",
                bookmark_key: "ent.order.save",
            },
            SectionIndexBinding {
                section_id: "model-and-permissions",
                bookmark_key: "ent.order.save",
            },
            SectionIndexBinding {
                section_id: "api-and-errors",
                bookmark_key: "ent.order.save",
            },
        ];
        let a2_req = BuildSnapshotRequest {
            product: "aifina",
            sdk_release: "A2",
            host_profile: "aifina-A2-linux-x64-rust",
            language: "ru",
            bindings: &a2_bindings,
            previous_snapshot: "shared-sections-v1-prev-A1",
        };
        let built_first = build_product_snapshot(&template, &index, &pinned_observed, &a2_req)?;

        // Simulate post-snapshot edit on `main` branch -> rejected before replacing snapshot.
        let mutated_observed = ObservedSourceDigests {
            erp_sdk_git_sha: "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef",
            versions_toml_sha256: &template.versions_toml_sha256,
            cargo_toml_sha256: &template.cargo_toml_sha256,
        };
        let drift_err = build_product_snapshot(&template, &index, &mutated_observed, &a2_req);
        assert!(matches!(
            drift_err,
            Err(SharedSectionsError::MainBranchDriftDetected {
                ref field,
                ref retained_snapshot,
                ref available_releases,
                ..
            }) if field == "erp_sdk_git_sha"
                && retained_snapshot == "shared-sections-v1-prev-A1"
                && available_releases == &vec!["A1".to_owned(), "A2".to_owned()]
        ));

        // Mutating a section summary after pinning breaks fragment_sha256 and fails closed.
        let mut edited_template = template.clone();
        edited_template.sections[2]
            .summary_ru
            .push_str(" [main edit]");
        assert!(matches!(
            build_product_snapshot(&edited_template, &index, &pinned_observed, &a2_req),
            Err(SharedSectionsError::FragmentDigestMismatch { .. })
        ));

        // Rebuild previous release from pinned E -> byte-for-byte identical payload digest & links.
        let built_repeat = build_product_snapshot(&template, &index, &pinned_observed, &a2_req)?;
        assert_eq!(built_repeat.payload_sha256, built_first.payload_sha256);

        let mut expected_inv = BTreeMap::new();
        for sid in ["extend-form", "model-and-permissions", "api-and-errors"] {
            expected_inv.insert(
                sid.to_owned(),
                vec!["docs://aifina/A2/ru/ent.order.save/v1.1.0".to_owned()],
            );
        }
        verify_snapshot_links_against_inventory(&built_repeat, &expected_inv)?;
        Ok(())
    }

    #[test]
    fn r5_binding_and_z328_rejections_preserve_previous_snapshot()
    -> Result<(), Box<dyn std::error::Error>> {
        let template = load_template()?;
        let index = load_index()?;
        let pinned_observed = ObservedSourceDigests {
            erp_sdk_git_sha: &template.erp_sdk_git_sha,
            versions_toml_sha256: &template.versions_toml_sha256,
            cargo_toml_sha256: &template.cargo_toml_sha256,
        };
        let r5_bindings = [
            SectionIndexBinding {
                section_id: "extend-form",
                bookmark_key: "pickup_counter",
            },
            SectionIndexBinding {
                section_id: "studio-and-mcp",
                bookmark_key: "pickup_counter.check",
            },
        ];
        let r5_ok = build_product_snapshot(
            &template,
            &index,
            &pinned_observed,
            &BuildSnapshotRequest {
                product: "airesto",
                sdk_release: "R5",
                host_profile: "airesto-R5-linux-x64-rust",
                language: "ru",
                bindings: &r5_bindings,
                previous_snapshot: "shared-sections-v1-prev-R4",
            },
        )?;
        assert_eq!(r5_ok.attached_index_entries.len(), 2);

        // Cross-product key (`ent.order.save` under `airesto` R5) must fail.
        let cross_err = build_product_snapshot(
            &template,
            &index,
            &pinned_observed,
            &BuildSnapshotRequest {
                product: "airesto",
                sdk_release: "R5",
                host_profile: "airesto-R5-linux-x64-rust",
                language: "ru",
                bindings: &[SectionIndexBinding {
                    section_id: "extend-form",
                    bookmark_key: "ent.order.save",
                }],
                previous_snapshot: "shared-sections-v1-prev-R4",
            },
        );
        assert!(matches!(
            cross_err,
            Err(SharedSectionsError::IndexBindingRejected { ref retained_snapshot, .. })
                if retained_snapshot == "shared-sections-v1-prev-R4"
        ));

        // Unsupported language (`de`) must fail without fallback to `ru`/`en`.
        let lang_err = build_product_snapshot(
            &template,
            &index,
            &pinned_observed,
            &BuildSnapshotRequest {
                product: "airesto",
                sdk_release: "R5",
                host_profile: "airesto-R5-linux-x64-rust",
                language: "de",
                bindings: &r5_bindings,
                previous_snapshot: "shared-sections-v1-prev-R4",
            },
        );
        assert!(matches!(
            lang_err,
            Err(SharedSectionsError::IndexBindingRejected { ref retained_snapshot, .. })
                if retained_snapshot == "shared-sections-v1-prev-R4"
        ));
        Ok(())
    }
}
