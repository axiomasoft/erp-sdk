//! Self-contained, zero-network offline documentation search index and bundle verifier (G38b, Z328–Z330).

use std::collections::BTreeSet;
use std::fs;
use std::path::Path;

use erp_sdk_core::{jcs_sha256_hex, search_norm};
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::portal_assets::{
    PORTAL_CSP, PORTAL_CSS, PORTAL_INDEX_HTML, PORTAL_JS, README_OPEN_OFFLINE_MD,
};
use crate::shared_index::{
    HttpBindingV1, SharedIndexEntryV1, SharedIndexError, SharedIndexV1, SupportState,
    validate_shared_index_v1,
};
use crate::shared_sections::{
    FirstSessionEntryV1, SharedSectionV1, SharedSectionsError, SharedSectionsSnapshotV1,
    validate_shared_sections_template,
};

const FORBIDDEN_MUTABLE_REFS: &[&str] = &["latest", "main", "master", "head"];

const FORBIDDEN_ACTIVE_PATTERNS: &[&str] = &[
    "fetch(",
    "XMLHttpRequest",
    "WebSocket(",
    "https://fonts.",
    "http://fonts.",
    "https://cdn.",
    "http://cdn.",
    "<script src=\"http",
    "<script src='http",
    "<link href=\"http",
    "<link href='http",
    "<img src=\"http",
    "<img src='http",
];

fn is_mutable_token(value: &str) -> bool {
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

/// Canonical JSON text digest computed via workspace RFC 8785 JCS SHA-256 (zero new deps).
pub fn content_jcs_sha256(text: &str) -> Result<String, OfflineSearchError> {
    jcs_sha256_hex(&serde_json::json!({ "text": text }))
        .map_err(|e| OfflineSearchError::JcsFailed(e.to_string()))
}

/// One searchable offline index record derived from `SharedIndexEntryV1` plus verified G36/G37 labels.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OfflineSearchEntryV1 {
    /// Globally unique index row ID.
    pub entry_id: String,
    /// Stable operation or module key.
    pub operation_key: String,
    /// Russian or English display title used in UI and search results.
    pub display_title: String,
    /// Owning team identifier.
    pub owner: String,
    /// Product (`aifina`, `airesto`).
    pub product: String,
    /// Installed SDK release (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: String,
    /// Exact host profile ID.
    pub host_profile: String,
    /// Documentation language (`ru`, `en`).
    pub language: String,
    /// Access scope required for the entry.
    pub access_scope: String,
    /// Independent article version.
    pub article_version: String,
    /// Exact versioned canonical URI.
    pub canonical_uri: String,
    /// Support status (`experiment`, `deprecated`, `pending`, etc.).
    pub support_state: SupportState,
    /// Replacement entry ID (never auto-followed).
    pub replacement: Option<String>,
    /// Explicit limitations shown alongside search hits.
    pub limitation_reason: String,
    /// Optional real HTTP binding (`null` for commands/modules).
    pub http_binding: Option<HttpBindingV1>,
    /// Mandatory explanation when `http_binding` is `None`.
    pub http_na_reason: Option<String>,
    /// Legacy bookmark keys resolving strictly to this entry.
    pub legacy_keys: Vec<String>,
    /// Immutable source reference.
    pub source_ref: String,
    /// Additional verified facts from G36/G37 (slots, Z324 8 actions, `"1000000"`, etc.).
    pub extra_facts: Vec<String>,
    /// Pre-normalized Unicode NFC + case-folded search tokens (`erp_sdk_core::search_norm`).
    pub search_tokens: Vec<String>,
    /// Relative path to bundled article markdown file.
    pub bundle_article_path: String,
    /// Relative path to bundled schema metadata JSON file.
    pub bundle_schema_path: String,
    /// Relative path to bundled source citation text file.
    pub bundle_source_path: String,
    /// Inline article preview shown offline without XHR/fetch.
    pub article_preview: String,
    /// Inline schema preview shown offline without XHR/fetch.
    pub schema_preview: String,
    /// Inline source citation preview shown offline without XHR/fetch.
    pub source_preview: String,
}

/// Top-level versioned offline search index written to `search-index.json` and `search-index.js`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OfflineSearchIndexV1 {
    /// Must equal `1`.
    pub schema_version: u32,
    /// Immutable snapshot ID matching G35a/G35b.
    pub snapshot_id: String,
    /// Pinned ERP SDK commit SHA E.
    pub erp_sdk_git_sha: String,
    /// Default product opened on initial load.
    pub default_product: String,
    /// Default release opened on initial load.
    pub default_release: String,
    /// Default documentation language.
    pub default_language: String,
    /// Supported documentation languages.
    pub supported_doc_languages: Vec<String>,
    /// Active CSP policy embedded in `index.html`.
    pub csp_policy: String,
    /// Zero network guarantee flag.
    pub network_required: bool,
    /// Deterministic JCS SHA-256 of the indexed payload.
    pub payload_sha256: String,
    /// Immutable 3 first-session entries from snapshot E.
    pub first_session_entries: Vec<FirstSessionEntryV1>,
    /// Immutable 8 shared sections from snapshot E.
    pub sections: Vec<SharedSectionV1>,
    /// Searchable versioned records.
    pub entries: Vec<OfflineSearchEntryV1>,
}

/// One file integrity row inside `manifest.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BundleFileEntry {
    /// Forward-slash normalized path relative to bundle root.
    pub path: String,
    /// Canonical JCS SHA-256 digest of the file's UTF-8 text.
    pub jcs_sha256: String,
    /// Byte length of the file.
    pub byte_len: u64,
}

/// Bundle manifest proving reproducibility, zero external URLs, and intact local files.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OfflinePortalManifestV1 {
    /// Must equal `1`.
    pub manifest_schema_version: u32,
    /// Immutable snapshot ID.
    pub snapshot_id: String,
    /// Pinned ERP SDK Git SHA E.
    pub erp_sdk_git_sha: String,
    /// Payload digest matching `search-index.json`.
    pub payload_sha256: String,
    /// Zero external network requests required.
    pub network_required: bool,
    /// External URLs referenced actively (must remain empty).
    pub external_urls: Vec<String>,
    /// Exact relative file list with digests.
    pub files: Vec<BundleFileEntry>,
}

/// Query parameters for strict offline search without fallback to `latest` or foreign versions.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OfflineSearchQuery<'a> {
    /// Product scope (`aifina`, `airesto`).
    pub product: &'a str,
    /// Exact SDK release (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: &'a str,
    /// Optional explicit host profile pin.
    pub host_profile: Option<&'a str>,
    /// Exact documentation language (`ru`, `en`).
    pub language: &'a str,
    /// Search text (Russian label, English label, or operation key).
    pub query: &'a str,
}

/// Verification summary returned by [`verify_offline_portal_bundle`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OfflineBundleVerifyReport {
    /// True only when manifest, digests, index parity, and zero-network scan all pass.
    pub ok: bool,
    /// Snapshot ID confirmed in manifest and index.
    pub snapshot_id: String,
    /// Number of verified files in the bundle.
    pub verified_files: usize,
    /// Number of indexed entries.
    pub entry_count: usize,
    /// Number of active external network calls detected (must be `0`).
    pub external_requests: usize,
    /// Exact payload SHA-256 digest.
    pub payload_sha256: String,
}

/// Typed failures emitted during offline search, build, or integrity verification.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum OfflineSearchError {
    /// Upstream index validation failed.
    #[error("OFFLINE_INDEX_INVALID: {0}")]
    Index(#[from] SharedIndexError),
    /// Upstream sections template validation failed.
    #[error("OFFLINE_TEMPLATE_INVALID: {0}")]
    Sections(#[from] SharedSectionsError),
    /// Mutable alias (`latest`, `main`, etc.) rejected.
    #[error(
        "OFFLINE_MUTABLE_REF_FORBIDDEN: `{requested}` is forbidden; available_releases={available_releases:?}"
    )]
    MutableRefForbidden {
        /// Forbidden token.
        requested: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Requested language is absent from the index.
    #[error(
        "OFFLINE_UNSUPPORTED_LANGUAGE: `{requested}`; available_languages={available_languages:?}"
    )]
    UnsupportedLanguage {
        /// Requested language.
        requested: String,
        /// Available languages.
        available_languages: Vec<String>,
    },
    /// Requested release/product does not exist in the index (no foreign-version fallback).
    #[error(
        "OFFLINE_VERSION_MISMATCH: product=`{product}` release=`{requested_release}`; available_releases={available_releases:?}"
    )]
    VersionMismatch {
        /// Requested product.
        product: String,
        /// Requested release.
        requested_release: String,
        /// Available releases.
        available_releases: Vec<String>,
    },
    /// Bundle file missing on disk (e.g. removed `search-index.js`).
    #[error("OFFLINE_INDEX_MISSING: missing required file `{path}` ({code})")]
    MissingFile {
        /// Specific diagnostic code.
        code: String,
        /// Missing file relative path.
        path: String,
    },
    /// Bundle file digest mismatch or corrupt JSON/JS wrapper.
    #[error("OFFLINE_DIGEST_MISMATCH: `{path}` expected={expected} actual={actual}")]
    DigestMismatch {
        /// Failing file relative path.
        path: String,
        /// Expected JCS SHA-256 digest.
        expected: String,
        /// Actual JCS SHA-256 digest.
        actual: String,
    },
    /// Active external URL or network API found inside generated HTML/JS/CSS.
    #[error("OFFLINE_EXTERNAL_URL_FORBIDDEN: found `{pattern}` in `{path}`")]
    ExternalUrlForbidden {
        /// File containing the forbidden reference.
        path: String,
        /// Matched active pattern.
        pattern: String,
    },
    /// `search-index.js` diverged from `search-index.json`.
    #[error("OFFLINE_INDEX_PARITY_MISMATCH: search-index.js does not match search-index.json")]
    IndexParityMismatch,
    /// Filesystem I/O error.
    #[error("OFFLINE_IO_ERROR at `{path}`: {detail}")]
    Io {
        /// Target path.
        path: String,
        /// Error detail.
        detail: String,
    },
    /// JSON parse or serialize failure.
    #[error("OFFLINE_JSON_ERROR: {0}")]
    Json(String),
    /// RFC 8785 JCS failure.
    #[error("OFFLINE_JCS_ERROR: {0}")]
    JcsFailed(String),
}

struct EntryEnrichment {
    display_title: String,
    extra_keywords: Vec<String>,
    extra_facts: Vec<String>,
}

fn enrich_entry(entry: &SharedIndexEntryV1) -> EntryEnrichment {
    match (entry.product.as_str(), entry.operation_key.as_str()) {
        ("aifina", "ent.order.save") => {
            let title = if entry.language == "en" {
                "Sales Order Curator (ent.order.save)".to_owned()
            } else {
                "Куратор заказа (ent.order.save)".to_owned()
            };
            let facts = vec![
                "слоты A2 (G36a): doc.sales_invoice.header.right, fallback doc.common.extra_attributes; nav.sidebar.after запрещён".to_owned(),
                "образец П v4 (Z323): «Куратор» → «Куратор заказа», «Анна» (изолированная песочница)".to_owned(),
                "aifina_inspect_sdk (tools.rs:74-92) ищет только пути OpenAPI; ent.order.save — команда".to_owned(),
            ];
            EntryEnrichment {
                display_title: title,
                extra_keywords: vec![
                    "Куратор".to_owned(),
                    "Куратор заказа".to_owned(),
                    "заказ".to_owned(),
                    "ent_sales_order".to_owned(),
                    "doc.sales_invoice.header.right".to_owned(),
                    "doc.common.extra_attributes".to_owned(),
                    "Анна".to_owned(),
                    "curator".to_owned(),
                ],
                extra_facts: facts,
            }
        }
        ("airesto", "pickup_counter") => {
            let title = if entry.language == "en" {
                "Pickup Counter Window (pickup_counter)".to_owned()
            } else {
                "Окно самовывоза (pickup_counter)".to_owned()
            };
            let facts = vec![
                "проект Z324 (pickup.project@2, G37a): 8 действий, «1000000», «Окно», Handoff отключён".to_owned(),
                "WIT: airesto:orders/order-hook@1.0.0, world pickup, UiSchemaV2".to_owned(),
                "Dev MCP раскрывает только check; checkProject, getOperation и сцена D18 — pending".to_owned(),
            ];
            EntryEnrichment {
                display_title: title,
                extra_keywords: vec![
                    "Окно".to_owned(),
                    "Окно самовывоза".to_owned(),
                    "самовывоз".to_owned(),
                    "pickup.project@2".to_owned(),
                    "pickup.settings@1".to_owned(),
                    "1000000".to_owned(),
                    "Z324".to_owned(),
                    "UiSchemaV2".to_owned(),
                    "airesto:orders/order-hook@1.0.0".to_owned(),
                    "D18".to_owned(),
                ],
                extra_facts: facts,
            }
        }
        ("airesto", "pickup_counter.check") => EntryEnrichment {
            display_title: "Локальная проверка check (pickup_counter.check)".to_owned(),
            extra_keywords: vec![
                "Окно".to_owned(),
                "check".to_owned(),
                "Dev MCP".to_owned(),
                "локальная проверка".to_owned(),
            ],
            extra_facts: vec![
                "Локальная проверка без развёртывания и без активации (activationGranted=false)"
                    .to_owned(),
            ],
        },
        ("airesto", "pickup_counter.checkProject") => EntryEnrichment {
            display_title: "Серверный checkProject (pending)".to_owned(),
            extra_keywords: vec![
                "Окно".to_owned(),
                "checkProject".to_owned(),
                "pending".to_owned(),
            ],
            extra_facts: vec![
                "Серверный HTTP маршрут отсутствует в airesto-api (G15); действие скрыто"
                    .to_owned(),
            ],
        },
        ("airesto", "pickup_counter.getOperation") => EntryEnrichment {
            display_title: "Чтение getOperation (pending)".to_owned(),
            extra_keywords: vec![
                "Окно".to_owned(),
                "getOperation".to_owned(),
                "pending".to_owned(),
            ],
            extra_facts: vec![
                "Серверный маршрут чтения отсутствует в airesto-api (G15); действие скрыто"
                    .to_owned(),
            ],
        },
        _ => EntryEnrichment {
            display_title: entry.operation_key.clone(),
            extra_keywords: Vec::new(),
            extra_facts: Vec::new(),
        },
    }
}

fn build_tokens(entry: &SharedIndexEntryV1, extra: &EntryEnrichment) -> Vec<String> {
    let mut set = BTreeSet::new();
    let mut raw: Vec<&str> = vec![
        &entry.entry_id,
        &entry.operation_key,
        &entry.product,
        &entry.installed_release.sdk_release,
        &entry.language,
        &extra.display_title,
        &entry.limitation_reason,
    ];
    for kw in &extra.extra_keywords {
        raw.push(kw.as_str());
    }
    for legacy in &entry.legacy_keys {
        raw.push(legacy.as_str());
    }
    for item in raw {
        let norm = search_norm(item);
        if !norm.is_empty() {
            set.insert(norm);
        }
    }
    set.into_iter().collect()
}

fn safe_stem(entry_id: &str) -> String {
    entry_id
        .chars()
        .map(|c| match c {
            'a'..='z' | 'A'..='Z' | '0'..='9' | '-' | '_' | '.' => c,
            _ => '_',
        })
        .collect()
}

/// Builds the deterministic offline search index from validated G35a index and G35b snapshot E.
pub fn build_offline_search_index(
    template: &SharedSectionsSnapshotV1,
    index: &SharedIndexV1,
    default_product: &str,
    default_release: &str,
    default_language: &str,
) -> Result<OfflineSearchIndexV1, OfflineSearchError> {
    validate_shared_sections_template(template)?;
    validate_shared_index_v1(index)?;

    let mut entries = Vec::with_capacity(index.entries.len());
    for e in &index.entries {
        let extra = enrich_entry(e);
        let stem = safe_stem(&e.entry_id);
        let bundle_article_path = format!("articles/{stem}.md");
        let bundle_schema_path = format!("schemas/{stem}.json");
        let bundle_source_path = format!("sources/{stem}.txt");
        let article_preview = format!(
            "# {}\n\n- canonicalUri: {}\n- product: {}\n- sdkRelease: {}\n- hostProfile: {}\n- articleVersion: {}\n- supportState: {:?}\n- httpBinding: {}\n- limitations: {}\n{}",
            extra.display_title,
            e.article.canonical_uri,
            e.product,
            e.installed_release.sdk_release,
            e.installed_release.host_profile,
            e.article_version,
            e.support_state,
            e.http_binding.as_ref().map_or_else(
                || format!(
                    "null ({})",
                    e.http_na_reason.as_deref().unwrap_or("not applicable")
                ),
                |h| format!("{} {} ({})", h.method, h.path, h.status),
            ),
            e.limitation_reason,
            extra
                .extra_facts
                .iter()
                .map(|f| format!("- {f}"))
                .collect::<Vec<_>>()
                .join("\n")
        );
        let schema_preview = serde_json::to_string_pretty(&serde_json::json!({
            "entryId": e.entry_id,
            "schemaRef": e.schema_ref,
            "compatibility": e.compatibility,
            "mcpTool": e.mcp_tool,
            "cliCheck": e.cli_check,
            "galleryScene": e.gallery_scene,
            "httpBinding": e.http_binding,
            "httpNaReason": e.http_na_reason,
        }))
        .map_err(|err| OfflineSearchError::Json(err.to_string()))?;
        let source_preview = format!(
            "sourceRef: {}\nexamplePath: {}\ngitSha: {}\nlineRange: {:?}..={:?}\narticleContentSha256: {}\n",
            e.source_ref,
            e.example_ref.path.as_deref().unwrap_or("none"),
            e.example_ref
                .git_sha
                .as_deref()
                .unwrap_or(&e.installed_release.git_sha),
            e.example_ref.line_start,
            e.example_ref.line_end,
            e.article.content_sha256,
        );
        let search_tokens = build_tokens(e, &extra);
        entries.push(OfflineSearchEntryV1 {
            entry_id: e.entry_id.clone(),
            operation_key: e.operation_key.clone(),
            display_title: extra.display_title,
            owner: e.owner.clone(),
            product: e.product.clone(),
            sdk_release: e.installed_release.sdk_release.clone(),
            host_profile: e.installed_release.host_profile.clone(),
            language: e.language.clone(),
            access_scope: e.access_scope.clone(),
            article_version: e.article_version.clone(),
            canonical_uri: e.article.canonical_uri.clone(),
            support_state: e.support_state,
            replacement: e.replacement.clone(),
            limitation_reason: e.limitation_reason.clone(),
            http_binding: e.http_binding.clone(),
            http_na_reason: e.http_na_reason.clone(),
            legacy_keys: e.legacy_keys.clone(),
            source_ref: e.source_ref.clone(),
            extra_facts: extra.extra_facts,
            search_tokens,
            bundle_article_path,
            bundle_schema_path,
            bundle_source_path,
            article_preview,
            schema_preview,
            source_preview,
        });
    }

    let digest_payload = serde_json::json!({
        "schemaVersion": 1,
        "snapshotId": index.snapshot_id,
        "erpSdkGitSha": template.erp_sdk_git_sha,
        "firstSessionEntries": template.first_session_entries,
        "sections": template.sections,
        "entries": entries,
    });
    let payload_sha256 = jcs_sha256_hex(&digest_payload)
        .map_err(|e| OfflineSearchError::JcsFailed(e.to_string()))?;

    Ok(OfflineSearchIndexV1 {
        schema_version: 1,
        snapshot_id: index.snapshot_id.clone(),
        erp_sdk_git_sha: template.erp_sdk_git_sha.clone(),
        default_product: default_product.to_owned(),
        default_release: default_release.to_owned(),
        default_language: default_language.to_owned(),
        supported_doc_languages: index.supported_doc_languages.clone(),
        csp_policy: PORTAL_CSP.to_owned(),
        network_required: false,
        payload_sha256,
        first_session_entries: template.first_session_entries.clone(),
        sections: template.sections.clone(),
        entries,
    })
}

/// Runs a strict offline query scoped strictly to one `(product, sdk_release, language)`.
pub fn search_offline<'a>(
    offline_index: &'a OfflineSearchIndexV1,
    query: &OfflineSearchQuery<'_>,
) -> Result<Vec<&'a OfflineSearchEntryV1>, OfflineSearchError> {
    let available_releases: Vec<String> = offline_index
        .entries
        .iter()
        .filter(|e| e.product == query.product)
        .map(|e| e.sdk_release.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();

    if is_mutable_token(query.sdk_release)
        || query.host_profile.is_some_and(is_mutable_token)
        || is_mutable_token(query.query)
    {
        return Err(OfflineSearchError::MutableRefForbidden {
            requested: query.sdk_release.to_owned(),
            available_releases,
        });
    }
    if !offline_index
        .supported_doc_languages
        .iter()
        .any(|l| l == query.language)
    {
        return Err(OfflineSearchError::UnsupportedLanguage {
            requested: query.language.to_owned(),
            available_languages: offline_index.supported_doc_languages.clone(),
        });
    }
    if !available_releases.iter().any(|r| r == query.sdk_release) {
        return Err(OfflineSearchError::VersionMismatch {
            product: query.product.to_owned(),
            requested_release: query.sdk_release.to_owned(),
            available_releases,
        });
    }

    let q_norm = search_norm(query.query);
    let hits = offline_index
        .entries
        .iter()
        .filter(|e| {
            e.product == query.product
                && e.sdk_release == query.sdk_release
                && query.host_profile.is_none_or(|hp| e.host_profile == hp)
                && e.language == query.language
                && (q_norm.is_empty() || e.search_tokens.iter().any(|t| t.contains(&q_norm)))
        })
        .collect();
    Ok(hits)
}

fn write_tracked_file(
    out_dir: &Path,
    rel_path: &str,
    content: &str,
    files: &mut Vec<BundleFileEntry>,
) -> Result<(), OfflineSearchError> {
    let target = out_dir.join(rel_path);
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent).map_err(|e| OfflineSearchError::Io {
            path: parent.display().to_string(),
            detail: e.to_string(),
        })?;
    }
    fs::write(&target, content.as_bytes()).map_err(|e| OfflineSearchError::Io {
        path: target.display().to_string(),
        detail: e.to_string(),
    })?;
    let digest = content_jcs_sha256(content)?;
    files.push(BundleFileEntry {
        path: rel_path.to_owned(),
        jcs_sha256: digest,
        byte_len: content.len() as u64,
    });
    Ok(())
}

/// Renders `search-index.js` wrapping canonical `search-index.json` for `file://` loading.
pub fn format_search_index_js(json_text: &str) -> String {
    format!("window.__AXIOMA_SEARCH_INDEX__ = {json_text};\n")
}

/// Writes a reproducible, zero-network offline portal bundle into `out_dir` (spaces supported).
pub fn write_offline_portal_bundle(
    out_dir: &Path,
    offline_index: &OfflineSearchIndexV1,
) -> Result<OfflinePortalManifestV1, OfflineSearchError> {
    fs::create_dir_all(out_dir).map_err(|e| OfflineSearchError::Io {
        path: out_dir.display().to_string(),
        detail: e.to_string(),
    })?;
    let index_json = serde_json::to_string_pretty(offline_index)
        .map_err(|e| OfflineSearchError::Json(e.to_string()))?;
    let index_js = format_search_index_js(&index_json);

    let mut files = Vec::new();
    write_tracked_file(out_dir, "index.html", PORTAL_INDEX_HTML, &mut files)?;
    write_tracked_file(out_dir, "portal.css", PORTAL_CSS, &mut files)?;
    write_tracked_file(out_dir, "portal.js", PORTAL_JS, &mut files)?;
    write_tracked_file(out_dir, "search-index.json", &index_json, &mut files)?;
    write_tracked_file(out_dir, "search-index.js", &index_js, &mut files)?;
    write_tracked_file(
        out_dir,
        "README-OPEN-OFFLINE.md",
        README_OPEN_OFFLINE_MD,
        &mut files,
    )?;

    for entry in &offline_index.entries {
        write_tracked_file(
            out_dir,
            &entry.bundle_article_path,
            &entry.article_preview,
            &mut files,
        )?;
        write_tracked_file(
            out_dir,
            &entry.bundle_schema_path,
            &entry.schema_preview,
            &mut files,
        )?;
        write_tracked_file(
            out_dir,
            &entry.bundle_source_path,
            &entry.source_preview,
            &mut files,
        )?;
    }

    files.sort_by(|a, b| a.path.cmp(&b.path));
    let manifest = OfflinePortalManifestV1 {
        manifest_schema_version: 1,
        snapshot_id: offline_index.snapshot_id.clone(),
        erp_sdk_git_sha: offline_index.erp_sdk_git_sha.clone(),
        payload_sha256: offline_index.payload_sha256.clone(),
        network_required: false,
        external_urls: Vec::new(),
        files,
    };
    let manifest_json = serde_json::to_string_pretty(&manifest)
        .map_err(|e| OfflineSearchError::Json(e.to_string()))?;
    let manifest_path = out_dir.join("manifest.json");
    fs::write(&manifest_path, manifest_json.as_bytes()).map_err(|e| OfflineSearchError::Io {
        path: manifest_path.display().to_string(),
        detail: e.to_string(),
    })?;
    Ok(manifest)
}

fn scan_for_external_network(rel_path: &str, text: &str) -> Result<(), OfflineSearchError> {
    let check_active =
        rel_path.ends_with(".html") || rel_path.ends_with(".js") || rel_path.ends_with(".css");
    if !check_active || rel_path == "search-index.js" {
        return Ok(());
    }
    for pattern in FORBIDDEN_ACTIVE_PATTERNS {
        if text.contains(pattern) {
            return Err(OfflineSearchError::ExternalUrlForbidden {
                path: rel_path.to_owned(),
                pattern: (*pattern).to_owned(),
            });
        }
    }
    Ok(())
}

/// Validates bundle manifest, every file digest, `search-index.js`/`.json` parity, and zero external URLs.
pub fn verify_offline_portal_bundle(
    bundle_dir: &Path,
) -> Result<OfflineBundleVerifyReport, OfflineSearchError> {
    let manifest_path = bundle_dir.join("manifest.json");
    if !manifest_path.exists() {
        return Err(OfflineSearchError::MissingFile {
            code: "OFFLINE_MANIFEST_MISSING".to_owned(),
            path: "manifest.json".to_owned(),
        });
    }
    let manifest_text = fs::read_to_string(&manifest_path).map_err(|e| OfflineSearchError::Io {
        path: manifest_path.display().to_string(),
        detail: e.to_string(),
    })?;
    let manifest: OfflinePortalManifestV1 = serde_json::from_str(&manifest_text)
        .map_err(|e| OfflineSearchError::Json(e.to_string()))?;
    if !manifest.external_urls.is_empty() || manifest.network_required {
        return Err(OfflineSearchError::ExternalUrlForbidden {
            path: "manifest.json".to_owned(),
            pattern: "network_required/external_urls".to_owned(),
        });
    }

    for entry in &manifest.files {
        let full = bundle_dir.join(&entry.path);
        if !full.exists() {
            let code = if entry.path == "search-index.js" || entry.path == "search-index.json" {
                "OFFLINE_INDEX_MISSING"
            } else {
                "OFFLINE_RESOURCE_MISSING"
            };
            return Err(OfflineSearchError::MissingFile {
                code: code.to_owned(),
                path: entry.path.clone(),
            });
        }
        let text = fs::read_to_string(&full).map_err(|e| OfflineSearchError::Io {
            path: full.display().to_string(),
            detail: e.to_string(),
        })?;
        let actual_digest = content_jcs_sha256(&text)?;
        if actual_digest != entry.jcs_sha256 {
            return Err(OfflineSearchError::DigestMismatch {
                path: entry.path.clone(),
                expected: entry.jcs_sha256.clone(),
                actual: actual_digest,
            });
        }
        scan_for_external_network(&entry.path, &text)?;
    }

    let index_json = fs::read_to_string(bundle_dir.join("search-index.json")).map_err(|e| {
        OfflineSearchError::Io {
            path: "search-index.json".to_owned(),
            detail: e.to_string(),
        }
    })?;
    let index_js = fs::read_to_string(bundle_dir.join("search-index.js")).map_err(|e| {
        OfflineSearchError::Io {
            path: "search-index.js".to_owned(),
            detail: e.to_string(),
        }
    })?;
    if index_js != format_search_index_js(&index_json) {
        return Err(OfflineSearchError::IndexParityMismatch);
    }
    let parsed: OfflineSearchIndexV1 =
        serde_json::from_str(&index_json).map_err(|e| OfflineSearchError::Json(e.to_string()))?;

    Ok(OfflineBundleVerifyReport {
        ok: true,
        snapshot_id: manifest.snapshot_id,
        verified_files: manifest.files.len(),
        entry_count: parsed.entries.len(),
        external_requests: 0,
        payload_sha256: manifest.payload_sha256,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn load_inputs() -> Result<(SharedSectionsSnapshotV1, SharedIndexV1), Box<dyn std::error::Error>>
    {
        let base = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts");
        let template = serde_json::from_slice(&fs::read(base.join("shared-sections-e-v1.json"))?)?;
        let index = serde_json::from_slice(&fs::read(base.join("shared-index-v1.json"))?)?;
        Ok((template, index))
    }

    #[test]
    fn offline_search_matches_cyrillic_and_keys_without_foreign_fallback()
    -> Result<(), Box<dyn std::error::Error>> {
        let (template, index) = load_inputs()?;
        let offline = build_offline_search_index(&template, &index, "aifina", "A2", "ru")?;

        // A2: «Куратор» and ent.order.save both resolve to exact A2 record with null httpBinding.
        let by_label = search_offline(
            &offline,
            &OfflineSearchQuery {
                product: "aifina",
                sdk_release: "A2",
                host_profile: Some("aifina-A2-linux-x64-rust"),
                language: "ru",
                query: "КУРАТОР",
            },
        )?;
        let by_key = search_offline(
            &offline,
            &OfflineSearchQuery {
                product: "aifina",
                sdk_release: "A2",
                host_profile: Some("aifina-A2-linux-x64-rust"),
                language: "ru",
                query: "ent.order.save",
            },
        )?;
        assert_eq!(by_label.len(), 1);
        assert_eq!(by_key.len(), 1);
        assert_eq!(by_label[0].entry_id, by_key[0].entry_id);
        assert_eq!(
            by_label[0].canonical_uri,
            "docs://aifina/A2/ru/ent.order.save/v1.1.0"
        );
        assert!(by_label[0].http_binding.is_none());

        // R5: «Окно» and pickup_counter stay inside R5, separating check/checkProject/getOperation.
        let r5_okno = search_offline(
            &offline,
            &OfflineSearchQuery {
                product: "airesto",
                sdk_release: "R5",
                host_profile: Some("airesto-R5-linux-x64-rust"),
                language: "ru",
                query: "Окно",
            },
        )?;
        assert!(
            r5_okno
                .iter()
                .any(|e| e.operation_key == "pickup_counter" && e.sdk_release == "R5")
        );
        assert!(
            r5_okno
                .iter()
                .any(|e| e.operation_key == "pickup_counter.check")
        );
        assert!(
            r5_okno
                .iter()
                .any(|e| e.operation_key == "pickup_counter.checkProject"
                    && e.support_state == SupportState::Pending)
        );
        assert!(r5_okno.iter().all(|e| e.product == "airesto"));

        // Foreign product key under A2 returns zero hits (no cross-product jump).
        let foreign = search_offline(
            &offline,
            &OfflineSearchQuery {
                product: "aifina",
                sdk_release: "A2",
                host_profile: None,
                language: "ru",
                query: "pickup_counter",
            },
        )?;
        assert!(foreign.is_empty());

        // Mutable ref, unknown release, and unsupported language fail closed.
        assert!(matches!(
            search_offline(
                &offline,
                &OfflineSearchQuery {
                    product: "aifina",
                    sdk_release: "latest",
                    host_profile: None,
                    language: "ru",
                    query: "Куратор",
                }
            ),
            Err(OfflineSearchError::MutableRefForbidden { .. })
        ));
        assert!(matches!(
            search_offline(
                &offline,
                &OfflineSearchQuery {
                    product: "aifina",
                    sdk_release: "A99",
                    host_profile: None,
                    language: "ru",
                    query: "Куратор",
                }
            ),
            Err(OfflineSearchError::VersionMismatch { .. })
        ));
        assert!(matches!(
            search_offline(
                &offline,
                &OfflineSearchQuery {
                    product: "airesto",
                    sdk_release: "R5",
                    host_profile: None,
                    language: "de",
                    query: "Окно",
                }
            ),
            Err(OfflineSearchError::UnsupportedLanguage { .. })
        ));
        Ok(())
    }

    #[test]
    fn bundle_build_verify_missing_index_tamper_and_space_path()
    -> Result<(), Box<dyn std::error::Error>> {
        let (template, index) = load_inputs()?;
        let offline = build_offline_search_index(&template, &index, "aifina", "A2", "ru")?;
        let base =
            std::env::temp_dir().join(format!("axioma g38b offline {} portal", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let manifest_a = write_offline_portal_bundle(&base, &offline)?;
        let report_ok = verify_offline_portal_bundle(&base)?;
        assert!(report_ok.ok);
        assert_eq!(report_ok.external_requests, 0);

        // Repeat build yields identical payload digest & file list.
        let manifest_b = write_offline_portal_bundle(&base, &offline)?;
        assert_eq!(manifest_a, manifest_b);

        // Removing search-index.js triggers OFFLINE_INDEX_MISSING with exact file path.
        let idx_js_path = base.join("search-index.js");
        let saved_js = fs::read_to_string(&idx_js_path)?;
        fs::remove_file(&idx_js_path)?;
        let miss = verify_offline_portal_bundle(&base);
        assert!(matches!(
            miss,
            Err(OfflineSearchError::MissingFile { ref code, ref path })
                if code == "OFFLINE_INDEX_MISSING" && path == "search-index.js"
        ));

        // Tampering an article triggers OFFLINE_DIGEST_MISMATCH after restoring index.
        fs::write(&idx_js_path, &saved_js)?;
        let art_path = base.join(&offline.entries[0].bundle_article_path);
        let saved_art = fs::read_to_string(&art_path)?;
        fs::write(&art_path, format!("{saved_art}\nTAMPERED"))?;
        assert!(matches!(
            verify_offline_portal_bundle(&base),
            Err(OfflineSearchError::DigestMismatch { .. })
        ));

        // Restore full copy -> verification succeeds again with identical digest.
        fs::write(&art_path, saved_art)?;
        let restored = verify_offline_portal_bundle(&base)?;
        assert_eq!(restored.payload_sha256, report_ok.payload_sha256);
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }
}
