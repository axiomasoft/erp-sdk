//! Shared documentation index schema v1, uniqueness/link validators, and strict bookmark resolver (G35a).

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::is_canonical_sha256_hex;
use crate::kit_manifest::{CompatibilityLanesV1, KitManifestV1};

/// Canonical mutable Git/release references rejected by strict bookmark resolution.
const FORBIDDEN_MUTABLE_REFS: &[&str] = &["latest", "main", "master", "head"];

/// Canonical lowercase full Git commit SHA (40 hex chars).
pub(crate) fn is_canonical_git_sha(sha: &str) -> bool {
    sha.len() == 40 && sha.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// Returns true when a version/ref token names a mutable branch or floating alias.
fn is_mutable_ref(value: &str) -> bool {
    let lower = value.trim().to_ascii_lowercase();
    if FORBIDDEN_MUTABLE_REFS.contains(&lower.as_str()) {
        return true;
    }
    lower.ends_with("/latest")
        || lower.contains("/latest/")
        || lower.ends_with("/main")
        || lower.contains("/main/")
        || lower.contains("@latest")
        || lower.contains("@main")
}

/// Availability status of an index link.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LinkStatus {
    /// Target link is present in the pinned kit snapshot.
    Present,
    /// Target link exists only as a pending reference; actions must stay hidden.
    Pending,
    /// Link is intentionally not applicable; `reason_if_na` must explain why.
    NotApplicable,
}

/// Support state of an indexed operation or module.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SupportState {
    /// Stable and verified across existence and execution checks.
    Supported,
    /// Experimental surface; not marked stable.
    Experiment,
    /// Referenced but pending verification or upstream supplier confirmation.
    Pending,
    /// Superseded by `replacement`, kept strictly resolvable at its own version.
    Deprecated,
    /// Removed from current release; historical bookmark stays pinned.
    Removed,
    /// Explicitly outside the current release scope.
    OutOfRelease,
}

/// Installed SDK release coordinates (distinct from article version and compatibility).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledReleaseRefV1 {
    /// Kit release label (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: String,
    /// Host profile id matching `KitProfileRowV1::profile_id`.
    pub host_profile: String,
    /// Full 40-char lowercase SDK Git commit SHA.
    pub git_sha: String,
    /// Crate version from `Cargo.toml` (e.g. `0.2.0`).
    pub crate_version: String,
    /// BoM label from `versions.toml` (e.g. `0.2.0-dev`).
    pub kit_label: String,
    /// Implementation language (`rust`), distinct from documentation language.
    pub programming_language: String,
}

/// Pinned article target and digest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArticleLinkV1 {
    /// Exact versioned address (never `latest` or `main`).
    pub canonical_uri: String,
    /// Relative path inside the kit or documentation snapshot.
    pub path: String,
    /// Canonical 64-char lowercase SHA-256 hex digest of the article content.
    pub content_sha256: String,
}

/// Compatibility axes kept separate from installed release and article revision.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompatibilitySpecV1 {
    /// Compatibility gate level (`C0`–`C3`).
    pub level: String,
    /// Independent 8-lane tuple mirroring `versions.toml`.
    pub lanes: CompatibilityLanesV1,
    /// Explicitly compatible release/host pairs.
    pub compatible_with: Vec<String>,
    /// Explicitly incompatible release/host pairs.
    pub incompatible_with: Vec<String>,
}

/// Generic link entry tracking existence separately from execution verification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LinkSpecV1 {
    /// Whether this link is mandatory for marking the entry `supported`.
    pub required: bool,
    /// Presence/pending/not-applicable state.
    pub status: LinkStatus,
    /// Relative path, command, or scene identifier when applicable.
    pub path: Option<String>,
    /// Optional canonical 64-char lowercase SHA-256 digest.
    pub sha256: Option<String>,
    /// Mandatory explanation when `status` is `not_applicable`.
    pub reason_if_na: Option<String>,
    /// Whether the target path/record exists at the pinned revision.
    pub target_exists: bool,
    /// Whether the target was actually executed/verified (separate from existence).
    pub execution_verified: bool,
}

/// Code example link with exact pinned commit and line range.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExampleLinkV1 {
    /// Whether this link is mandatory for marking the entry `supported`.
    pub required: bool,
    /// Presence/pending/not-applicable state.
    pub status: LinkStatus,
    /// Full 40-char lowercase Git SHA where the line range is valid.
    pub git_sha: Option<String>,
    /// Repository-qualified or relative file path.
    pub path: Option<String>,
    /// Inclusive 1-based start line.
    pub line_start: Option<u32>,
    /// Inclusive 1-based end line.
    pub line_end: Option<u32>,
    /// Mandatory explanation when `status` is `not_applicable`.
    pub reason_if_na: Option<String>,
    /// Whether the file and line range exist at `git_sha`.
    pub target_exists: bool,
    /// Whether the example was executed and verified.
    pub execution_verified: bool,
}

/// MCP tool link keeping tool version and read-only status explicit.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct McpToolLinkV1 {
    /// Whether this link is mandatory for marking the entry `supported`.
    pub required: bool,
    /// Presence/pending/not-applicable state.
    pub status: LinkStatus,
    /// Exact MCP tool name (e.g. `check`).
    pub name: Option<String>,
    /// Explicit tool contract version.
    pub version: Option<String>,
    /// Whether the tool is read-only.
    pub read_only: bool,
    /// Mandatory explanation when `status` is `not_applicable`.
    pub reason_if_na: Option<String>,
    /// Whether the tool handler exists in the pinned source.
    pub target_exists: bool,
    /// Whether invoking the tool was verified.
    pub execution_verified: bool,
}

/// Optional HTTP binding (never invented for non-HTTP commands).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HttpBindingV1 {
    /// HTTP method (`GET`, `POST`, etc.).
    pub method: String,
    /// Exact route template.
    pub path: String,
    /// Expected HTTP status code or availability note.
    pub status: u16,
}

/// One row of the version 1 shared documentation index.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SharedIndexEntryV1 {
    /// Globally unique row identifier.
    pub entry_id: String,
    /// Stable operation or module key (e.g. `ent.order.save`, `pickup_counter`).
    pub operation_key: String,
    /// Owning SDK/component team (e.g. `aifina-sdk`, `airesto-sdk`).
    pub owner: String,
    /// Product identifier (`aifina`, `airesto`).
    pub product: String,
    /// Pinned installed SDK release coordinates.
    pub installed_release: InstalledReleaseRefV1,
    /// Documentation language code (e.g. `ru`, `en`).
    pub language: String,
    /// Access scope required for the operation/article.
    pub access_scope: String,
    /// Independent article revision (e.g. `1.0.0`, `1.1.0`).
    pub article_version: String,
    /// Pinned article address and content digest.
    pub article: ArticleLinkV1,
    /// Independent compatibility specification.
    pub compatibility: CompatibilitySpecV1,
    /// Schema reference with optional digest.
    pub schema_ref: LinkSpecV1,
    /// Example reference with path and line range.
    pub example_ref: ExampleLinkV1,
    /// CLI check reference.
    pub cli_check: LinkSpecV1,
    /// MCP tool reference with version.
    pub mcp_tool: McpToolLinkV1,
    /// Gallery scene reference (e.g. `D18`).
    pub gallery_scene: LinkSpecV1,
    /// HTTP binding, if and only if the operation exposes an HTTP endpoint.
    pub http_binding: Option<HttpBindingV1>,
    /// Mandatory explanation when `http_binding` is `None`.
    pub http_na_reason: Option<String>,
    /// Support/lifecycle status.
    pub support_state: SupportState,
    /// Explicit replacement key/URI (never auto-followed).
    pub replacement: Option<String>,
    /// Explicit limits, open verifications, or pending upstream checks.
    pub limitation_reason: String,
    /// Old bookmark keys mapped exclusively to this exact entry.
    pub legacy_keys: Vec<String>,
    /// Immutable source ref (never `main` or `latest`).
    pub source_ref: String,
}

impl SharedIndexEntryV1 {
    /// Returns the canonical 7-part uniqueness key.
    #[must_use]
    pub fn uniqueness_key(&self) -> (&str, &str, &str, &str, &str, &str, &str) {
        (
            &self.product,
            &self.installed_release.sdk_release,
            &self.installed_release.host_profile,
            &self.language,
            &self.access_scope,
            &self.operation_key,
            &self.article_version,
        )
    }

    fn matches_key(&self, key: &str) -> Option<&'static str> {
        if self.entry_id == key {
            Some("entry_id")
        } else if self.legacy_keys.iter().any(|k| k == key) {
            Some("legacy_key")
        } else if self.operation_key == key {
            Some("operation_key")
        } else {
            None
        }
    }
}

/// Top-level version 1 shared documentation index (`contracts/shared-index-v1.json`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SharedIndexV1 {
    /// Must equal `1`.
    pub index_schema_version: u32,
    /// Immutable snapshot identifier.
    pub snapshot_id: String,
    /// Index schema owner (`axioma-platform`).
    pub owner: String,
    /// Stability indicator (`dev`).
    pub stability: String,
    /// Path to G19a kit manifest.
    pub kit_manifest_path: String,
    /// Canonical SHA-256 of `contracts/kit-manifest-v1.json`.
    pub kit_manifest_sha256: String,
    /// Full 40-char lowercase Git SHA of ERP SDK release point E.
    pub erp_sdk_git_sha: String,
    /// Supported documentation languages (e.g. `["ru", "en"]`).
    pub supported_doc_languages: Vec<String>,
    /// Canonical uniqueness key field names.
    pub uniqueness_scope: Vec<String>,
    /// Mutable refs rejected during validation and resolution.
    pub forbidden_mutable_refs: Vec<String>,
    /// Indexed entries.
    pub entries: Vec<SharedIndexEntryV1>,
}

/// Query for resolving a single pinned bookmark without fallback to `latest`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BookmarkQuery<'a> {
    /// Bookmark key (`entry_id`, `legacy_key`, or `operation_key`).
    pub key: &'a str,
    /// Optional product filter (`aifina`, `airesto`).
    pub product: Option<&'a str>,
    /// Optional explicit SDK release pin (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: Option<&'a str>,
    /// Optional explicit host profile pin.
    pub host_profile: Option<&'a str>,
    /// Required documentation language (no silent fallback to another language).
    pub language: &'a str,
    /// Optional access scope filter.
    pub access_scope: Option<&'a str>,
    /// Optional article version pin (distinct from SDK release).
    pub article_version: Option<&'a str>,
    /// Optional owner disambiguator when two owners share a key.
    pub owner: Option<&'a str>,
}

/// Successfully resolved single bookmark address.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedBookmark<'a> {
    /// Selected entry.
    pub entry: &'a SharedIndexEntryV1,
    /// Matching key class (`entry_id`, `legacy_key`, or `operation_key`).
    pub matched_via: &'static str,
    /// Single exact versioned article URI.
    pub canonical_uri: &'a str,
    /// Sorted list of available releases for context.
    pub available_releases: Vec<String>,
}

/// Typed failures preserving the previous snapshot and listing available releases.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum SharedIndexError {
    /// Index failed schema v1 structural or invariant validation.
    #[error("shared index schema v1 invalid on `{axis}`: {detail}")]
    SchemaInvalid {
        /// Failing field or axis.
        axis: String,
        /// Human-readable reason.
        detail: String,
    },
    /// Mutable alias (`latest`, `main`, etc.) was requested or embedded.
    #[error(
        "mutable ref `{requested}` is forbidden; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    MutableRefForbidden {
        /// Forbidden token.
        requested: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Documentation language is absent from the index or entry set.
    #[error(
        "unsupported language `{requested}`; available_languages={available_languages:?} retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    UnsupportedLanguage {
        /// Requested language.
        requested: String,
        /// Languages supported for this snapshot/key.
        available_languages: Vec<String>,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Requested release or article version does not exist; never falls back to `latest`.
    #[error(
        "unknown version `{requested}` on `{axis}`; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    UnknownVersion {
        /// Version axis (`sdk_release` or `article_version`).
        axis: String,
        /// Requested version string.
        requested: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Requested product does not match the owner of the resolved key (no cross-schema redirect).
    #[error(
        "product mismatch for key `{key}`: requested `{requested_product}`, owners={actual_products:?}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    ProductMismatch {
        /// Queried bookmark key.
        key: String,
        /// Product requested by caller.
        requested_product: String,
        /// Products that actually own the key.
        actual_products: Vec<String>,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Bookmark key was not found in the index.
    #[error(
        "unknown bookmark `{key}`; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    UnknownBookmark {
        /// Queried key.
        key: String,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Two or more distinct owners matched the same bookmark query.
    #[error(
        "ambiguous owners for `{key}`: owners={owners:?} candidates={candidates:?}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    AmbiguousOwners {
        /// Queried key.
        key: String,
        /// Distinct sorted owner identifiers.
        owners: Vec<String>,
        /// Matching entry ids in sorted order.
        candidates: Vec<String>,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Multiple entries from the same owner matched without an exact pin.
    #[error(
        "ambiguous entries for `{key}`: candidates={candidates:?}; retained_snapshot={retained_snapshot} available_releases={available_releases:?}"
    )]
    AmbiguousEntries {
        /// Queried key.
        key: String,
        /// Matching entry ids in sorted order.
        candidates: Vec<String>,
        /// Previous snapshot kept intact.
        retained_snapshot: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Entry coordinates diverged from G19a `KitManifestV1`.
    #[error("entry `{entry_id}` disagrees with kit manifest on `{field}`: {detail}")]
    ManifestMismatch {
        /// Entry id.
        entry_id: String,
        /// Disagreeing field.
        field: String,
        /// Human-readable reason.
        detail: String,
    },
}

fn schema_err(axis: &str, detail: impl Into<String>) -> SharedIndexError {
    SharedIndexError::SchemaInvalid {
        axis: axis.to_owned(),
        detail: detail.into(),
    }
}

fn validate_link_spec(
    entry_id: &str,
    field: &str,
    link: &LinkSpecV1,
    support_state: SupportState,
) -> Result<(), SharedIndexError> {
    if link.status == LinkStatus::NotApplicable
        && link
            .reason_if_na
            .as_deref()
            .is_none_or(|r| r.trim().is_empty())
    {
        return Err(schema_err(
            field,
            format!("entry `{entry_id}` must provide reason_if_na when not_applicable"),
        ));
    }
    if link.status == LinkStatus::Present
        && link.path.as_deref().is_none_or(|p| p.trim().is_empty())
    {
        return Err(schema_err(
            field,
            format!("entry `{entry_id}` must provide path when present"),
        ));
    }
    if let Some(sha) = link.sha256.as_deref()
        && !is_canonical_sha256_hex(sha)
    {
        return Err(schema_err(
            field,
            format!("entry `{entry_id}` has invalid sha256 digest"),
        ));
    }
    if support_state == SupportState::Supported
        && link.required
        && (link.status == LinkStatus::Pending || !link.target_exists || !link.execution_verified)
    {
        return Err(schema_err(
            field,
            format!("entry `{entry_id}` cannot be marked supported with unverified required link"),
        ));
    }
    Ok(())
}

fn validate_example_link(
    entry_id: &str,
    ex: &ExampleLinkV1,
    support_state: SupportState,
) -> Result<(), SharedIndexError> {
    if ex.status == LinkStatus::NotApplicable
        && ex
            .reason_if_na
            .as_deref()
            .is_none_or(|r| r.trim().is_empty())
    {
        return Err(schema_err(
            "example_ref",
            format!("entry `{entry_id}` must provide reason_if_na when not_applicable"),
        ));
    }
    if ex.status == LinkStatus::Present {
        let sha_ok = ex.git_sha.as_deref().is_some_and(is_canonical_git_sha);
        let path_ok = ex.path.as_deref().is_some_and(|p| !p.trim().is_empty());
        let lines_ok =
            matches!((ex.line_start, ex.line_end), (Some(s), Some(e)) if s >= 1 && e >= s);
        if !sha_ok || !path_ok || !lines_ok {
            return Err(schema_err(
                "example_ref",
                format!("entry `{entry_id}` must pin git_sha, path, and valid line range"),
            ));
        }
    }
    if support_state == SupportState::Supported
        && ex.required
        && (ex.status == LinkStatus::Pending || !ex.target_exists || !ex.execution_verified)
    {
        return Err(schema_err(
            "example_ref",
            format!("entry `{entry_id}` cannot be marked supported with unverified example"),
        ));
    }
    Ok(())
}

fn validate_mcp_link(
    entry_id: &str,
    mcp: &McpToolLinkV1,
    support_state: SupportState,
) -> Result<(), SharedIndexError> {
    if mcp.status == LinkStatus::NotApplicable
        && mcp
            .reason_if_na
            .as_deref()
            .is_none_or(|r| r.trim().is_empty())
    {
        return Err(schema_err(
            "mcp_tool",
            format!("entry `{entry_id}` must provide reason_if_na when not_applicable"),
        ));
    }
    if mcp.status == LinkStatus::Present
        && (mcp.name.as_deref().is_none_or(|n| n.trim().is_empty())
            || mcp.version.as_deref().is_none_or(|v| v.trim().is_empty()))
    {
        return Err(schema_err(
            "mcp_tool",
            format!("entry `{entry_id}` must provide name and version when mcp_tool is present"),
        ));
    }
    if support_state == SupportState::Supported
        && mcp.required
        && (mcp.status == LinkStatus::Pending || !mcp.target_exists || !mcp.execution_verified)
    {
        return Err(schema_err(
            "mcp_tool",
            format!("entry `{entry_id}` cannot be marked supported with unverified MCP tool"),
        ));
    }
    Ok(())
}

fn validate_entry_v1(
    entry: &SharedIndexEntryV1,
    supported_langs: &BTreeSet<&str>,
) -> Result<(), SharedIndexError> {
    if entry.entry_id.trim().is_empty()
        || entry.operation_key.trim().is_empty()
        || entry.owner.trim().is_empty()
        || entry.product.trim().is_empty()
    {
        return Err(schema_err(
            "entry",
            "entry_id/operation_key/owner/product must be non-empty",
        ));
    }
    if !supported_langs.contains(entry.language.as_str()) {
        return Err(schema_err(
            "language",
            format!(
                "entry `{}` uses unsupported language `{}`",
                entry.entry_id, entry.language
            ),
        ));
    }
    if !is_canonical_git_sha(&entry.installed_release.git_sha) {
        return Err(schema_err(
            "installed_release.git_sha",
            format!("entry `{}` has invalid 40-char git sha", entry.entry_id),
        ));
    }
    if is_mutable_ref(&entry.installed_release.sdk_release)
        || is_mutable_ref(&entry.article_version)
        || is_mutable_ref(&entry.article.canonical_uri)
        || is_mutable_ref(&entry.source_ref)
    {
        return Err(schema_err(
            "mutable_ref",
            format!(
                "entry `{}` contains forbidden mutable ref (latest/main)",
                entry.entry_id
            ),
        ));
    }
    if !is_canonical_sha256_hex(&entry.article.content_sha256) {
        return Err(schema_err(
            "article.content_sha256",
            format!("entry `{}` has invalid article sha256", entry.entry_id),
        ));
    }
    if entry.article_version.trim().is_empty() {
        return Err(schema_err(
            "article_version",
            format!("entry `{}` must specify article_version", entry.entry_id),
        ));
    }
    if entry.http_binding.is_none()
        && entry
            .http_na_reason
            .as_deref()
            .is_none_or(|r| r.trim().is_empty())
    {
        return Err(schema_err(
            "http_na_reason",
            format!(
                "entry `{}` must explain why http_binding is absent",
                entry.entry_id
            ),
        ));
    }
    if entry.http_binding.is_some() && entry.http_na_reason.is_some() {
        return Err(schema_err(
            "http_binding",
            format!(
                "entry `{}` cannot set both http_binding and http_na_reason",
                entry.entry_id
            ),
        ));
    }
    for legacy in &entry.legacy_keys {
        if legacy.trim().is_empty() || is_mutable_ref(legacy) {
            return Err(schema_err(
                "legacy_keys",
                format!(
                    "entry `{}` has empty or mutable legacy key `{legacy}`",
                    entry.entry_id
                ),
            ));
        }
    }
    validate_link_spec(
        &entry.entry_id,
        "schema_ref",
        &entry.schema_ref,
        entry.support_state,
    )?;
    validate_example_link(&entry.entry_id, &entry.example_ref, entry.support_state)?;
    validate_link_spec(
        &entry.entry_id,
        "cli_check",
        &entry.cli_check,
        entry.support_state,
    )?;
    validate_mcp_link(&entry.entry_id, &entry.mcp_tool, entry.support_state)?;
    validate_link_spec(
        &entry.entry_id,
        "gallery_scene",
        &entry.gallery_scene,
        entry.support_state,
    )?;
    Ok(())
}

/// Validates schema v1 invariants, uniqueness scope, link rules, and mutable-ref bans.
pub fn validate_shared_index_v1(index: &SharedIndexV1) -> Result<(), SharedIndexError> {
    if index.index_schema_version != 1 {
        return Err(schema_err(
            "index_schema_version",
            format!("expected 1, got {}", index.index_schema_version),
        ));
    }
    if !is_canonical_sha256_hex(&index.kit_manifest_sha256) {
        return Err(schema_err(
            "kit_manifest_sha256",
            "must be 64 lowercase hex chars",
        ));
    }
    if !is_canonical_git_sha(&index.erp_sdk_git_sha) {
        return Err(schema_err(
            "erp_sdk_git_sha",
            "must be 40 lowercase hex chars",
        ));
    }
    if index.snapshot_id.trim().is_empty() || is_mutable_ref(&index.snapshot_id) {
        return Err(schema_err("snapshot_id", "must be non-empty and immutable"));
    }
    if index.supported_doc_languages.is_empty() {
        return Err(schema_err(
            "supported_doc_languages",
            "must declare at least one language",
        ));
    }
    if index.entries.is_empty() {
        return Err(schema_err("entries", "at least one entry is required"));
    }

    let supported_langs: BTreeSet<&str> = index
        .supported_doc_languages
        .iter()
        .map(String::as_str)
        .collect();
    let mut seen_ids = BTreeSet::new();
    let mut seen_scope_keys = BTreeSet::new();

    for entry in &index.entries {
        if !seen_ids.insert(entry.entry_id.as_str()) {
            return Err(schema_err(
                "entry_id",
                format!("duplicate entry_id `{}`", entry.entry_id),
            ));
        }
        if !seen_scope_keys.insert(entry.uniqueness_key()) {
            return Err(schema_err(
                "uniqueness_scope",
                format!("duplicate 7-tuple uniqueness key on `{}`", entry.entry_id),
            ));
        }
        validate_entry_v1(entry, &supported_langs)?;
    }

    Ok(())
}

/// Verifies every index row aligns with its referenced G19a `KitProfileRowV1`.
pub fn verify_index_against_kit_manifest(
    index: &SharedIndexV1,
    manifest: &KitManifestV1,
) -> Result<(), SharedIndexError> {
    validate_shared_index_v1(index)?;
    let by_profile: BTreeMap<&str, _> = manifest
        .profiles
        .iter()
        .map(|p| (p.profile_id.as_str(), p))
        .collect();
    for entry in &index.entries {
        let Some(profile) = by_profile.get(entry.installed_release.host_profile.as_str()) else {
            return Err(SharedIndexError::ManifestMismatch {
                entry_id: entry.entry_id.clone(),
                field: "host_profile".to_owned(),
                detail: format!(
                    "profile `{}` missing from kit manifest",
                    entry.installed_release.host_profile
                ),
            });
        };
        if profile.product != entry.product
            || profile.sdk_release != entry.installed_release.sdk_release
            || profile.git_sha != entry.installed_release.git_sha
            || profile.crate_version != entry.installed_release.crate_version
            || profile.kit_label != entry.installed_release.kit_label
            || profile.language != entry.installed_release.programming_language
        {
            return Err(SharedIndexError::ManifestMismatch {
                entry_id: entry.entry_id.clone(),
                field: "installed_release".to_owned(),
                detail: format!(
                    "installed release does not match kit profile `{}`",
                    profile.profile_id
                ),
            });
        }
        if profile.compatibility_lanes != entry.compatibility.lanes {
            return Err(SharedIndexError::ManifestMismatch {
                entry_id: entry.entry_id.clone(),
                field: "compatibility.lanes".to_owned(),
                detail: format!(
                    "compatibility lanes differ from kit profile `{}`",
                    profile.profile_id
                ),
            });
        }
    }
    Ok(())
}

fn collect_available_releases(index: &SharedIndexV1, product: Option<&str>) -> Vec<String> {
    index
        .entries
        .iter()
        .filter(|e| product.is_none_or(|p| e.product == p))
        .map(|e| e.installed_release.sdk_release.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect()
}

fn check_mutable_query_fields(
    query: &BookmarkQuery<'_>,
    retained_snapshot: &str,
    available_releases: &[String],
) -> Result<(), SharedIndexError> {
    let candidates = [
        Some(query.key),
        query.sdk_release,
        query.article_version,
        query.host_profile,
    ];
    for value in candidates.into_iter().flatten() {
        if is_mutable_ref(value) {
            return Err(SharedIndexError::MutableRefForbidden {
                requested: value.to_owned(),
                retained_snapshot: retained_snapshot.to_owned(),
                available_releases: available_releases.to_vec(),
            });
        }
    }
    Ok(())
}

/// Resolves a bookmark strictly to one pinned entry or fails closed with previous snapshot.
pub fn resolve_bookmark<'a>(
    index: &'a SharedIndexV1,
    query: &BookmarkQuery<'_>,
    previous_snapshot: &str,
) -> Result<ResolvedBookmark<'a>, SharedIndexError> {
    validate_shared_index_v1(index)?;
    let available_releases = collect_available_releases(index, query.product);
    let all_releases = collect_available_releases(index, None);
    let releases = if available_releases.is_empty() {
        all_releases
    } else {
        available_releases
    };
    check_mutable_query_fields(query, previous_snapshot, &releases)?;

    if !index
        .supported_doc_languages
        .iter()
        .any(|l| l == query.language)
    {
        return Err(SharedIndexError::UnsupportedLanguage {
            requested: query.language.to_owned(),
            available_languages: index.supported_doc_languages.clone(),
            retained_snapshot: previous_snapshot.to_owned(),
            available_releases: releases,
        });
    }

    let key_matches: Vec<(&'a SharedIndexEntryV1, &'static str)> = index
        .entries
        .iter()
        .filter_map(|e| e.matches_key(query.key).map(|via| (e, via)))
        .collect();
    if key_matches.is_empty() {
        return Err(SharedIndexError::UnknownBookmark {
            key: query.key.to_owned(),
            retained_snapshot: previous_snapshot.to_owned(),
            available_releases: releases,
        });
    }

    let mut filtered = key_matches;
    if let Some(product) = query.product {
        let actual_products: Vec<String> = filtered
            .iter()
            .map(|(e, _)| e.product.clone())
            .collect::<BTreeSet<_>>()
            .into_iter()
            .collect();
        filtered.retain(|(e, _)| e.product == product);
        if filtered.is_empty() {
            return Err(SharedIndexError::ProductMismatch {
                key: query.key.to_owned(),
                requested_product: product.to_owned(),
                actual_products,
                retained_snapshot: previous_snapshot.to_owned(),
                available_releases: releases,
            });
        }
    }

    if let Some(owner) = query.owner {
        filtered.retain(|(e, _)| e.owner == owner);
    }
    if let Some(rel) = query.sdk_release {
        filtered.retain(|(e, _)| e.installed_release.sdk_release == rel);
        if filtered.is_empty() {
            return Err(SharedIndexError::UnknownVersion {
                axis: "sdk_release".to_owned(),
                requested: rel.to_owned(),
                retained_snapshot: previous_snapshot.to_owned(),
                available_releases: releases,
            });
        }
    }
    if let Some(profile) = query.host_profile {
        filtered.retain(|(e, _)| e.installed_release.host_profile == profile);
        if filtered.is_empty() {
            return Err(SharedIndexError::UnknownVersion {
                axis: "host_profile".to_owned(),
                requested: profile.to_owned(),
                retained_snapshot: previous_snapshot.to_owned(),
                available_releases: releases,
            });
        }
    }
    if let Some(art_ver) = query.article_version {
        filtered.retain(|(e, _)| e.article_version == art_ver);
        if filtered.is_empty() {
            return Err(SharedIndexError::UnknownVersion {
                axis: "article_version".to_owned(),
                requested: art_ver.to_owned(),
                retained_snapshot: previous_snapshot.to_owned(),
                available_releases: releases,
            });
        }
    }
    if let Some(scope) = query.access_scope {
        filtered.retain(|(e, _)| e.access_scope == scope);
    }

    let available_langs: Vec<String> = filtered
        .iter()
        .map(|(e, _)| e.language.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    filtered.retain(|(e, _)| e.language == query.language);
    if filtered.is_empty() {
        return Err(SharedIndexError::UnsupportedLanguage {
            requested: query.language.to_owned(),
            available_languages: available_langs,
            retained_snapshot: previous_snapshot.to_owned(),
            available_releases: releases,
        });
    }

    let distinct_owners: Vec<String> = filtered
        .iter()
        .map(|(e, _)| e.owner.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    if distinct_owners.len() > 1 {
        let mut candidates: Vec<String> =
            filtered.iter().map(|(e, _)| e.entry_id.clone()).collect();
        candidates.sort();
        return Err(SharedIndexError::AmbiguousOwners {
            key: query.key.to_owned(),
            owners: distinct_owners,
            candidates,
            retained_snapshot: previous_snapshot.to_owned(),
            available_releases: releases,
        });
    }

    match filtered.as_slice() {
        [(entry, via)] => Ok(ResolvedBookmark {
            entry,
            matched_via: via,
            canonical_uri: &entry.article.canonical_uri,
            available_releases: releases,
        }),
        [] => Err(SharedIndexError::UnknownBookmark {
            key: query.key.to_owned(),
            retained_snapshot: previous_snapshot.to_owned(),
            available_releases: releases,
        }),
        many => {
            let mut candidates: Vec<String> =
                many.iter().map(|(e, _)| e.entry_id.clone()).collect();
            candidates.sort();
            Err(SharedIndexError::AmbiguousEntries {
                key: query.key.to_owned(),
                candidates,
                retained_snapshot: previous_snapshot.to_owned(),
                available_releases: releases,
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::Path;

    use super::*;

    fn load_manifest() -> Result<KitManifestV1, Box<dyn std::error::Error>> {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/kit-manifest-v1.json");
        Ok(serde_json::from_slice(&fs::read(path)?)?)
    }

    fn load_index() -> Result<SharedIndexV1, Box<dyn std::error::Error>> {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/shared-index-v1.json");
        Ok(serde_json::from_slice(&fs::read(path)?)?)
    }

    #[test]
    fn shared_index_v1_validates_and_matches_kit_manifest() -> Result<(), Box<dyn std::error::Error>>
    {
        let manifest = load_manifest()?;
        let index = load_index()?;
        verify_index_against_kit_manifest(&index, &manifest)?;
        assert_eq!(index.index_schema_version, 1);
        assert!(index.entries.len() >= 8);
        Ok(())
    }

    #[test]
    fn z328_bookmark_resolution_rollback_and_negative_cases()
    -> Result<(), Box<dyn std::error::Error>> {
        let index = load_index()?;
        let prev_snap = "shared-index-v1-prev-A1-R4";

        // 1. Resolve old bookmark -> strictly A1 v1.0.0 address (no jump to A2 / latest).
        let old = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "bookmark://aifina/v1/ent.order.save",
                product: Some("aifina"),
                sdk_release: None,
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        )?;
        assert_eq!(old.matched_via, "legacy_key");
        assert_eq!(old.entry.installed_release.sdk_release, "A1");
        assert_eq!(old.entry.article_version, "1.0.0");
        assert_eq!(
            old.canonical_uri,
            "docs://aifina/A1/ru/ent.order.save/v1.0.0"
        );

        // 2. Resolve A2 and R5 independently on E.
        let a2 = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: Some("aifina"),
                sdk_release: Some("A2"),
                host_profile: Some("aifina-A2-linux-x64-rust"),
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        )?;
        assert_eq!(a2.entry.installed_release.sdk_release, "A2");
        assert_eq!(a2.entry.article_version, "1.1.0");
        assert!(a2.entry.http_binding.is_none());

        let r5 = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "pickup_counter",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: Some("airesto-R5-linux-x64-rust"),
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        )?;
        assert_eq!(r5.entry.installed_release.sdk_release, "R5");
        assert_eq!(r5.entry.mcp_tool.name.as_deref(), Some("check"));

        // 3. Cross-product request rejected (no jump to another product schema).
        let cross = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        );
        assert!(matches!(
            cross,
            Err(SharedIndexError::ProductMismatch { ref retained_snapshot, .. })
                if retained_snapshot == prev_snap
        ));

        // 4. Unknown version rejected with available releases list.
        let unk_ver = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: Some("aifina"),
                sdk_release: Some("A99"),
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        );
        assert!(matches!(
            unk_ver,
            Err(SharedIndexError::UnknownVersion {
                ref available_releases,
                ref retained_snapshot,
                ..
            }) if retained_snapshot == prev_snap
                && available_releases == &vec!["A1".to_owned(), "A2".to_owned()]
        ));

        // 5. Mutable `latest` ref forbidden.
        let latest = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: Some("aifina"),
                sdk_release: Some("latest"),
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        );
        assert!(matches!(
            latest,
            Err(SharedIndexError::MutableRefForbidden { .. })
        ));

        // 6. Unsupported doc language rejected without fallback to ru/en.
        let lang_err = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "pickup_counter",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: None,
                language: "fr",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        );
        assert!(matches!(
            lang_err,
            Err(SharedIndexError::UnsupportedLanguage {
                ref available_languages,
                ref retained_snapshot,
                ..
            }) if retained_snapshot == prev_snap && available_languages.contains(&"ru".to_owned())
        ));

        // 7. Re-open previous bookmark after errors -> still exact old A1 v1.0.0 address.
        let restored = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "bookmark://aifina/v1/ent.order.save",
                product: Some("aifina"),
                sdk_release: None,
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            prev_snap,
        )?;
        assert_eq!(restored, old);
        Ok(())
    }

    #[test]
    fn two_owners_collision_rejected_without_first_row_fallback()
    -> Result<(), Box<dyn std::error::Error>> {
        let mut index = load_index()?;
        let mut duplicate_owner_row = index.entries[1].clone();
        duplicate_owner_row.entry_id = "airesto-R5-ru-ent.order.save-v1.1.0".to_owned();
        duplicate_owner_row.owner = "airesto-sdk".to_owned();
        duplicate_owner_row.product = "airesto".to_owned();
        duplicate_owner_row.installed_release.sdk_release = "R5".to_owned();
        duplicate_owner_row.installed_release.host_profile = "airesto-R5-linux-x64-rust".to_owned();
        duplicate_owner_row.article.canonical_uri =
            "docs://airesto/R5/ru/ent.order.save/v1.1.0".to_owned();
        duplicate_owner_row.legacy_keys = vec!["bookmark://shared/legacy-collision".to_owned()];
        index.entries.push(duplicate_owner_row);

        let err = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: None,
                sdk_release: None,
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            "shared-index-v1-prev",
        );
        assert!(matches!(
            err,
            Err(SharedIndexError::AmbiguousOwners { ref owners, .. })
                if owners == &vec!["aifina-sdk".to_owned(), "airesto-sdk".to_owned()]
        ));
        Ok(())
    }

    #[test]
    fn supported_state_requires_target_exists_and_execution_verified()
    -> Result<(), Box<dyn std::error::Error>> {
        let mut index = load_index()?;
        // Flipping support_state to Supported while cli_check is pending must fail validation.
        index.entries[1].support_state = SupportState::Supported;
        let err = validate_shared_index_v1(&index);
        assert!(matches!(err, Err(SharedIndexError::SchemaInvalid { .. })));

        // Setting target_exists = true alone without execution_verified must also fail.
        let mut index2 = load_index()?;
        index2.entries[1].support_state = SupportState::Supported;
        index2.entries[1].schema_ref.target_exists = true;
        index2.entries[1].schema_ref.execution_verified = false;
        assert!(validate_shared_index_v1(&index2).is_err());
        Ok(())
    }

    #[test]
    fn ambiguous_same_owner_and_schema_invariants_fail_closed()
    -> Result<(), Box<dyn std::error::Error>> {
        let manifest = load_manifest()?;
        let index = load_index()?;

        // Omitting sdk_release when A1 and A2 both match -> AmbiguousEntries (no latest / first-row).
        let ambig = resolve_bookmark(
            &index,
            &BookmarkQuery {
                key: "ent.order.save",
                product: Some("aifina"),
                sdk_release: None,
                host_profile: None,
                language: "ru",
                access_scope: None,
                article_version: None,
                owner: None,
            },
            "shared-index-v1-prev",
        );
        assert!(matches!(
            ambig,
            Err(SharedIndexError::AmbiguousEntries { ref candidates, .. })
                if candidates == &vec![
                    "aifina-A1-ru-ent.order.save-v1.0.0".to_owned(),
                    "aifina-A2-ru-ent.order.save-v1.1.0".to_owned()
                ]
        ));

        // Duplicate 7-tuple uniqueness key rejected.
        let mut dup = index.clone();
        let mut clone_entry = dup.entries[1].clone();
        clone_entry.entry_id = "aifina-A2-ru-ent.order.save-v1.1.0-dup".to_owned();
        dup.entries.push(clone_entry);
        assert!(matches!(
            validate_shared_index_v1(&dup),
            Err(SharedIndexError::SchemaInvalid { ref axis, .. }) if axis == "uniqueness_scope"
        ));

        // Mismatched git_sha against kit-manifest-v1.json rejected.
        let mut bad_manifest = index.clone();
        bad_manifest.entries[1].installed_release.git_sha =
            "77fccec83304ab4d82e4973383af726c9443e184".to_owned();
        assert!(matches!(
            verify_index_against_kit_manifest(&bad_manifest, &manifest),
            Err(SharedIndexError::ManifestMismatch { ref field, .. })
                if field == "installed_release"
        ));
        Ok(())
    }
}
