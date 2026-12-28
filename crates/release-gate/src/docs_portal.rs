//! Version-pinned documentation portal state machine, history navigation, stale-response guard,
//! and atomic rollback for snapshot E (G38a, Z328).

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::shared_index::{
    BookmarkQuery, SharedIndexEntryV1, SharedIndexError, SharedIndexV1, SupportState,
    resolve_bookmark, validate_shared_index_v1,
};
use crate::shared_sections::{
    BuildSnapshotRequest, BuiltDocsSnapshotV1, FirstSessionEntryV1, ObservedSourceDigests,
    SectionIndexBinding, SharedSectionsError, SharedSectionsSnapshotV1, build_product_snapshot,
    verify_snapshot_links_against_inventory,
};

/// Mutable Git/release references forbidden in portal profile and bookmark selections.
const FORBIDDEN_MUTABLE_REFS: &[&str] = &["latest", "main", "master", "head"];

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

/// Environment displayed in the portal header alongside product, release, and language.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PortalEnv {
    /// Isolated partner or local sandbox environment.
    Sandbox,
    /// Air-gapped offline package without external network access.
    Offline,
    /// Local developer machine with CLI / Dev MCP only.
    LocalDev,
    /// Non-production staging verification environment.
    Staging,
}

impl PortalEnv {
    /// Stable wire identifier for header display and URL hash persistence.
    #[must_use]
    pub const fn as_str(&self) -> &'static str {
        match self {
            Self::Sandbox => "sandbox",
            Self::Offline => "offline",
            Self::LocalDev => "local_dev",
            Self::Staging => "staging",
        }
    }

    /// Parses an environment identifier strictly.
    pub fn parse(raw: &str) -> Result<Self, PortalError> {
        match raw.trim() {
            "sandbox" => Ok(Self::Sandbox),
            "offline" => Ok(Self::Offline),
            "local_dev" => Ok(Self::LocalDev),
            "staging" => Ok(Self::Staging),
            other => Err(PortalError::UnsupportedEnvironment(other.to_owned())),
        }
    }
}

/// Active view inside the documentation portal.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum PortalRoute {
    /// Portal home showing 3 first-session entries and 8 shared sections.
    Home,
    /// Shared section overview bound strictly to product index rows.
    Section {
        /// One of the 8 shared section IDs.
        section_id: String,
    },
    /// Versioned article detail view.
    Article {
        /// Exact versioned canonical URI.
        canonical_uri: String,
        /// Operation or module key.
        operation_key: String,
        /// Backing index row ID.
        entry_id: String,
    },
    /// Schema inspection view keeping header version pinned.
    Schema {
        /// Relative schema path inside the pinned snapshot.
        path: String,
        /// Backing index row ID.
        entry_id: String,
    },
    /// Pinned source citation view keeping header version pinned.
    Source {
        /// Repository-relative source path.
        path: String,
        /// Full 40-char commit SHA.
        git_sha: String,
        /// Inclusive 1-based start line.
        line_start: Option<u32>,
        /// Inclusive 1-based end line.
        line_end: Option<u32>,
        /// Backing index row ID.
        entry_id: String,
    },
    /// Search view retaining the user's draft query across profile/env/history transitions.
    Search {
        /// Query string typed by the user.
        query: String,
    },
}

/// Header coordinates preserved across search, source view, schema view, and history back.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PortalHeaderV1 {
    /// Selected product (`aifina`, `airesto`).
    pub product: String,
    /// Selected exact installed SDK release (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: String,
    /// Selected exact host profile identifier.
    pub host_profile: String,
    /// Selected documentation language (`ru`, `en`).
    pub language: String,
    /// Selected runtime environment.
    pub env: PortalEnv,
    /// Immutable template snapshot identifier.
    pub snapshot_id: String,
    /// Deterministic RFC 8785 JCS SHA-256 digest of the active built snapshot.
    pub payload_sha256: String,
    /// Available releases for the current product.
    pub available_releases: Vec<String>,
    /// Supported documentation languages in this index.
    pub available_languages: Vec<String>,
    /// Explicit limitations active for the selected profile and current entry.
    pub active_limitations: Vec<String>,
}

/// One browser-like history entry preserving the full portal context.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PortalHistoryFrame {
    /// Active route at this step.
    pub route: PortalRoute,
    /// Selected product at this step.
    pub product: String,
    /// Selected release at this step.
    pub sdk_release: String,
    /// Selected host profile at this step.
    pub host_profile: String,
    /// Selected documentation language at this step.
    pub language: String,
    /// Selected environment at this step.
    pub env: PortalEnv,
    /// Active search draft retained across layout/navigation changes.
    pub draft_query: String,
}

/// Active edition snapshot paired with its index ID for atomic rollback.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PortalEditionSnapshot {
    /// Built 8-section + 3-entry snapshot from G35b.
    pub built: BuiltDocsSnapshotV1,
    /// Index snapshot ID paired with this edition.
    pub index_snapshot_id: String,
    /// Expected URI inventory per section for rollback integrity check.
    pub section_uri_inventory: BTreeMap<String, Vec<String>>,
}

impl PortalEditionSnapshot {
    /// Computes section-to-URI inventory from the built snapshot.
    #[must_use]
    pub fn from_built(built: BuiltDocsSnapshotV1, index_snapshot_id: impl Into<String>) -> Self {
        let mut section_uri_inventory = BTreeMap::new();
        for sec in &built.sections {
            let uris: Vec<String> = sec
                .product_links
                .iter()
                .map(|l| l.canonical_uri.clone())
                .collect();
            if !uris.is_empty() {
                section_uri_inventory.insert(sec.section_id.clone(), uris);
            }
        }
        Self {
            built,
            index_snapshot_id: index_snapshot_id.into(),
            section_uri_inventory,
        }
    }
}

/// Search response candidate validated against active profile & sequence before display.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchResponseCandidate {
    /// Monotonic request sequence issued by the portal.
    pub request_seq: u64,
    /// Index snapshot identifier carried by the response.
    pub index_snapshot_id: String,
    /// Product that produced the response.
    pub product: String,
    /// SDK release that produced the response.
    pub sdk_release: String,
    /// Host profile that produced the response.
    pub host_profile: String,
    /// Documentation language of the response.
    pub language: String,
    /// Environment at request dispatch time.
    pub env: PortalEnv,
    /// Resolved index entry identifier.
    pub entry_id: String,
    /// Exact versioned canonical URI.
    pub canonical_uri: String,
}

/// Parameters for opening or switching a portal profile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenPortalRequest<'a> {
    /// Target product (`aifina`, `airesto`).
    pub product: &'a str,
    /// Target exact SDK release (`A1`, `A2`, `R4`, `R5`).
    pub sdk_release: &'a str,
    /// Target exact host profile ID.
    pub host_profile: &'a str,
    /// Target documentation language (`ru`, `en`).
    pub language: &'a str,
    /// Target environment.
    pub env: PortalEnv,
    /// Section-to-index-key bindings.
    pub bindings: &'a [SectionIndexBinding<'a>],
}

/// Explicit query parameters for resolving a bookmark inside the portal.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PortalBookmarkRequest<'a> {
    /// Bookmark key (`entry_id`, `legacy_key`, or `operation_key`).
    pub key: &'a str,
    /// Optional product filter (defaults to current header product when `None`).
    pub product: Option<&'a str>,
    /// Optional exact SDK release pin.
    pub sdk_release: Option<&'a str>,
    /// Optional exact host profile pin.
    pub host_profile: Option<&'a str>,
    /// Optional language override (defaults to current header language when `None`).
    pub language: Option<&'a str>,
}

/// Typed errors emitted by the portal controller while retaining the previous edition.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum PortalError {
    /// Underlying shared index validation or resolution failure.
    #[error("portal index error: {0}")]
    Index(#[from] SharedIndexError),
    /// Underlying shared sections build or verification failure.
    #[error("portal snapshot error: {0}")]
    Sections(#[from] SharedSectionsError),
    /// Unsupported portal environment token.
    #[error("unsupported portal environment `{0}`")]
    UnsupportedEnvironment(String),
    /// Mutable alias (`latest`, `main`, `master`, `head`) was requested.
    #[error(
        "mutable ref `{requested}` is forbidden; retained_release={retained_release} available_releases={available_releases:?}"
    )]
    MutableRefForbidden {
        /// Forbidden token.
        requested: String,
        /// Active release kept unchanged.
        retained_release: String,
        /// Sorted available releases.
        available_releases: Vec<String>,
    },
    /// Older or previous-edition search response attempted to overwrite active view.
    #[error(
        "stale search response rejected ({reason}); active_seq={active_seq} response_seq={response_seq} active_snapshot={active_snapshot} response_snapshot={response_snapshot}"
    )]
    StaleResponseRejected {
        /// Specific mismatch reason.
        reason: String,
        /// Active monotonic request sequence.
        active_seq: u64,
        /// Incoming response sequence.
        response_seq: u64,
        /// Active snapshot identifier.
        active_snapshot: String,
        /// Incoming snapshot identifier.
        response_snapshot: String,
    },
    /// Attempted to navigate backward with an empty history stack.
    #[error("navigation history is empty; active header unchanged")]
    EmptyHistory,
    /// Attempted to roll back when no previous edition snapshot is retained.
    #[error("no previous edition snapshot available for rollback")]
    RollbackUnavailable,
    /// Target entry ID is missing from the active index snapshot.
    #[error("entry `{0}` not found in active index snapshot")]
    EntryNotFound(String),
}

/// Stateful controller keeping header coordinates, active edition, history, and rollback intact.
#[derive(Debug, Clone)]
pub struct PortalController {
    header: PortalHeaderV1,
    active_route: PortalRoute,
    draft_query: String,
    active_entry: Option<SharedIndexEntryV1>,
    edition: PortalEditionSnapshot,
    previous_edition: Option<Box<PortalEditionSnapshot>>,
    previous_header: Option<PortalHeaderV1>,
    history: Vec<PortalHistoryFrame>,
    request_seq: u64,
    accepted_responses: Vec<SearchResponseCandidate>,
    rejected_stale_count: u64,
}

fn product_releases(index: &SharedIndexV1, product: &str) -> Vec<String> {
    index
        .entries
        .iter()
        .filter(|e| e.product == product)
        .map(|e| e.installed_release.sdk_release.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect()
}

fn default_bindings_for(product: &str) -> &'static [SectionIndexBinding<'static>] {
    match product {
        "aifina" => &[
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
        ],
        "airesto" => &[
            SectionIndexBinding {
                section_id: "extend-form",
                bookmark_key: "pickup_counter",
            },
            SectionIndexBinding {
                section_id: "studio-and-mcp",
                bookmark_key: "pickup_counter.check",
            },
        ],
        _ => &[],
    }
}

fn collect_limitations(
    built: &BuiltDocsSnapshotV1,
    entry: Option<&SharedIndexEntryV1>,
) -> Vec<String> {
    let mut out = BTreeSet::new();
    for e in &built.first_session_entries {
        if !e.release_limit.trim().is_empty() {
            out.insert(format!("{}: {}", e.entry_id, e.release_limit));
        }
    }
    if let Some(active) = entry {
        out.insert(active.limitation_reason.clone());
        if active.support_state == SupportState::Pending {
            out.insert("pending: action remains hidden until verified".to_owned());
        }
        if active.http_binding.is_none()
            && let Some(reason) = &active.http_na_reason
        {
            out.insert(format!("http_na: {reason}"));
        }
    }
    out.into_iter().collect()
}

impl PortalController {
    /// Opens the portal on a pinned product snapshot E without falling back to `latest`.
    pub fn open(
        template: &SharedSectionsSnapshotV1,
        index: &SharedIndexV1,
        observed: &ObservedSourceDigests<'_>,
        req: &OpenPortalRequest<'_>,
    ) -> Result<Self, PortalError> {
        validate_shared_index_v1(index)?;
        let releases = product_releases(index, req.product);
        if is_mutable_token(req.sdk_release) || is_mutable_token(req.host_profile) {
            return Err(PortalError::MutableRefForbidden {
                requested: req.sdk_release.to_owned(),
                retained_release: "none".to_owned(),
                available_releases: releases,
            });
        }
        let built = build_product_snapshot(
            template,
            index,
            observed,
            &BuildSnapshotRequest {
                product: req.product,
                sdk_release: req.sdk_release,
                host_profile: req.host_profile,
                language: req.language,
                bindings: req.bindings,
                previous_snapshot: "none",
            },
        )?;
        let limitations = collect_limitations(&built, None);
        let header = PortalHeaderV1 {
            product: built.product.clone(),
            sdk_release: built.sdk_release.clone(),
            host_profile: built.host_profile.clone(),
            language: built.language.clone(),
            env: req.env.clone(),
            snapshot_id: built.snapshot_id.clone(),
            payload_sha256: built.payload_sha256.clone(),
            available_releases: releases,
            available_languages: index.supported_doc_languages.clone(),
            active_limitations: limitations,
        };
        let edition = PortalEditionSnapshot::from_built(built, index.snapshot_id.clone());
        Ok(Self {
            header,
            active_route: PortalRoute::Home,
            draft_query: String::new(),
            active_entry: None,
            edition,
            previous_edition: None,
            previous_header: None,
            history: Vec::new(),
            request_seq: 1,
            accepted_responses: Vec::new(),
            rejected_stale_count: 0,
        })
    }

    /// Current immutable header coordinates.
    #[must_use]
    pub const fn header(&self) -> &PortalHeaderV1 {
        &self.header
    }

    /// Current active route.
    #[must_use]
    pub const fn active_route(&self) -> &PortalRoute {
        &self.active_route
    }

    /// Current draft search query preserved across navigation and env changes.
    #[must_use]
    pub fn draft_query(&self) -> &str {
        &self.draft_query
    }

    /// Immutable 3 first-session options from snapshot E.
    #[must_use]
    pub fn first_session_entries(&self) -> &[FirstSessionEntryV1] {
        &self.edition.built.first_session_entries
    }

    /// Active edition snapshot paired with its index snapshot ID.
    #[must_use]
    pub const fn edition(&self) -> &PortalEditionSnapshot {
        &self.edition
    }

    /// Active monotonic search request sequence.
    #[must_use]
    pub const fn request_seq(&self) -> u64 {
        self.request_seq
    }

    /// Count of stale or mismatched search responses rejected without mutating profile.
    #[must_use]
    pub const fn rejected_stale_count(&self) -> u64 {
        self.rejected_stale_count
    }

    /// Updates draft query without losing header profile.
    pub fn set_draft_query(&mut self, query: impl Into<String>) {
        self.draft_query = query.into();
    }

    /// Reserves the next monotonic request sequence for a new search operation.
    pub fn begin_search_request(&mut self, query: impl Into<String>) -> u64 {
        self.request_seq = self.request_seq.saturating_add(1);
        self.draft_query = query.into();
        self.request_seq
    }

    /// Changes the active environment while preserving product, release, language, and draft.
    pub fn change_env(&mut self, env: PortalEnv) {
        self.push_history();
        self.header.env = env;
        self.request_seq = self.request_seq.saturating_add(1);
    }

    /// Switches product/release/host_profile/language strictly; retains previous edition on error.
    pub fn switch_profile(
        &mut self,
        template: &SharedSectionsSnapshotV1,
        index: &SharedIndexV1,
        observed: &ObservedSourceDigests<'_>,
        req: &OpenPortalRequest<'_>,
    ) -> Result<(), PortalError> {
        let releases = product_releases(index, req.product);
        if is_mutable_token(req.sdk_release) || is_mutable_token(req.host_profile) {
            return Err(PortalError::MutableRefForbidden {
                requested: req.sdk_release.to_owned(),
                retained_release: self.header.sdk_release.clone(),
                available_releases: releases,
            });
        }
        let bindings = if req.bindings.is_empty() {
            default_bindings_for(req.product)
        } else {
            req.bindings
        };
        let built = build_product_snapshot(
            template,
            index,
            observed,
            &BuildSnapshotRequest {
                product: req.product,
                sdk_release: req.sdk_release,
                host_profile: req.host_profile,
                language: req.language,
                bindings,
                previous_snapshot: &self.header.snapshot_id,
            },
        )?;
        self.push_history();
        let prev_edition = std::mem::replace(
            &mut self.edition,
            PortalEditionSnapshot::from_built(built, index.snapshot_id.clone()),
        );
        let limitations = collect_limitations(&self.edition.built, None);
        let next_header = PortalHeaderV1 {
            product: self.edition.built.product.clone(),
            sdk_release: self.edition.built.sdk_release.clone(),
            host_profile: self.edition.built.host_profile.clone(),
            language: self.edition.built.language.clone(),
            env: req.env.clone(),
            snapshot_id: self.edition.built.snapshot_id.clone(),
            payload_sha256: self.edition.built.payload_sha256.clone(),
            available_releases: releases,
            available_languages: index.supported_doc_languages.clone(),
            active_limitations: limitations,
        };
        let prev_header = std::mem::replace(&mut self.header, next_header);
        self.previous_edition = Some(Box::new(prev_edition));
        self.previous_header = Some(prev_header);
        self.active_entry = None;
        self.request_seq = self.request_seq.saturating_add(1);
        Ok(())
    }

    /// Resolves a bookmark strictly without jumping to `latest` or another product schema.
    pub fn open_bookmark(
        &mut self,
        index: &SharedIndexV1,
        req: &PortalBookmarkRequest<'_>,
    ) -> Result<SharedIndexEntryV1, PortalError> {
        let product = req.product.unwrap_or(&self.header.product);
        let language = req.language.unwrap_or(&self.header.language);
        let resolved = resolve_bookmark(
            index,
            &BookmarkQuery {
                key: req.key,
                product: Some(product),
                sdk_release: req.sdk_release,
                host_profile: req.host_profile,
                language,
                access_scope: None,
                article_version: None,
                owner: None,
            },
            &self.header.snapshot_id,
        )?;
        let entry = resolved.entry.clone();
        self.push_history();
        self.active_route = PortalRoute::Article {
            canonical_uri: entry.article.canonical_uri.clone(),
            operation_key: entry.operation_key.clone(),
            entry_id: entry.entry_id.clone(),
        };
        self.header.active_limitations = collect_limitations(&self.edition.built, Some(&entry));
        self.active_entry = Some(entry.clone());
        Ok(entry)
    }

    /// Navigates to a route (e.g. schema, source, search) while preserving the header selection.
    pub fn navigate_to(&mut self, route: PortalRoute) {
        self.push_history();
        self.active_route = route;
    }

    /// Navigates from the currently selected entry to its pinned schema view.
    pub fn open_active_schema(&mut self) -> Result<PortalRoute, PortalError> {
        let Some(entry) = &self.active_entry else {
            return Err(PortalError::EntryNotFound("none".to_owned()));
        };
        let path = entry
            .schema_ref
            .path
            .clone()
            .unwrap_or_else(|| "pending".to_owned());
        let route = PortalRoute::Schema {
            path,
            entry_id: entry.entry_id.clone(),
        };
        self.navigate_to(route.clone());
        Ok(route)
    }

    /// Navigates from the currently selected entry to its pinned source citation view.
    pub fn open_active_source(&mut self) -> Result<PortalRoute, PortalError> {
        let Some(entry) = &self.active_entry else {
            return Err(PortalError::EntryNotFound("none".to_owned()));
        };
        let route = PortalRoute::Source {
            path: entry
                .example_ref
                .path
                .clone()
                .unwrap_or_else(|| entry.source_ref.clone()),
            git_sha: entry
                .example_ref
                .git_sha
                .clone()
                .unwrap_or_else(|| entry.installed_release.git_sha.clone()),
            line_start: entry.example_ref.line_start,
            line_end: entry.example_ref.line_end,
            entry_id: entry.entry_id.clone(),
        };
        self.navigate_to(route.clone());
        Ok(route)
    }

    /// Simulates browser history back, restoring route, header coordinates, and search draft.
    pub fn go_back(&mut self) -> Result<PortalRoute, PortalError> {
        let Some(frame) = self.history.pop() else {
            return Err(PortalError::EmptyHistory);
        };
        self.header.product = frame.product;
        self.header.sdk_release = frame.sdk_release;
        self.header.host_profile = frame.host_profile;
        self.header.language = frame.language;
        self.header.env = frame.env;
        self.draft_query = frame.draft_query;
        self.active_route = frame.route.clone();
        Ok(frame.route)
    }

    /// Accepts a search response only if its sequence and full profile match the active header.
    pub fn apply_search_response(
        &mut self,
        candidate: SearchResponseCandidate,
    ) -> Result<(), PortalError> {
        let reason = if candidate.request_seq < self.request_seq {
            Some("out_of_order_request_seq")
        } else if candidate.index_snapshot_id != self.edition.index_snapshot_id {
            Some("snapshot_id_mismatch")
        } else if candidate.product != self.header.product {
            Some("product_mismatch")
        } else if candidate.sdk_release != self.header.sdk_release {
            Some("sdk_release_mismatch")
        } else if candidate.host_profile != self.header.host_profile {
            Some("host_profile_mismatch")
        } else if candidate.language != self.header.language {
            Some("language_mismatch")
        } else if candidate.env != self.header.env {
            Some("env_mismatch")
        } else {
            None
        };
        if let Some(why) = reason {
            self.rejected_stale_count = self.rejected_stale_count.saturating_add(1);
            return Err(PortalError::StaleResponseRejected {
                reason: why.to_owned(),
                active_seq: self.request_seq,
                response_seq: candidate.request_seq,
                active_snapshot: self.edition.index_snapshot_id.clone(),
                response_snapshot: candidate.index_snapshot_id,
            });
        }
        self.accepted_responses.push(candidate);
        Ok(())
    }

    /// Atomically rolls back the entire portal edition and paired search index to previous state.
    pub fn rollback_to_previous(&mut self) -> Result<(), PortalError> {
        let (Some(prev_edition), Some(prev_header)) =
            (self.previous_edition.take(), self.previous_header.take())
        else {
            return Err(PortalError::RollbackUnavailable);
        };
        verify_snapshot_links_against_inventory(
            &prev_edition.built,
            &prev_edition.section_uri_inventory,
        )?;
        self.edition = *prev_edition;
        self.header = prev_header;
        self.active_entry = None;
        self.active_route = PortalRoute::Home;
        self.request_seq = self.request_seq.saturating_add(1);
        Ok(())
    }

    /// Serializes the active header state as a deterministic immutable hash fragment (no `latest`).
    #[must_use]
    pub fn format_state_hash(&self) -> String {
        let route_kind = match &self.active_route {
            PortalRoute::Home => "home",
            PortalRoute::Section { .. } => "section",
            PortalRoute::Article { .. } => "article",
            PortalRoute::Schema { .. } => "schema",
            PortalRoute::Source { .. } => "source",
            PortalRoute::Search { .. } => "search",
        };
        format!(
            "#product={}&release={}&profile={}&lang={}&env={}&route={}",
            self.header.product,
            self.header.sdk_release,
            self.header.host_profile,
            self.header.language,
            self.header.env.as_str(),
            route_kind
        )
    }

    fn push_history(&mut self) {
        self.history.push(PortalHistoryFrame {
            route: self.active_route.clone(),
            product: self.header.product.clone(),
            sdk_release: self.header.sdk_release.clone(),
            host_profile: self.header.host_profile.clone(),
            language: self.header.language.clone(),
            env: self.header.env.clone(),
            draft_query: self.draft_query.clone(),
        });
    }
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::Path;

    use super::*;

    fn load_fixture()
    -> Result<(SharedSectionsSnapshotV1, SharedIndexV1), Box<dyn std::error::Error>> {
        let base = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts");
        let template = serde_json::from_slice(&fs::read(base.join("shared-sections-e-v1.json"))?)?;
        let index = serde_json::from_slice(&fs::read(base.join("shared-index-v1.json"))?)?;
        Ok((template, index))
    }

    #[test]
    fn z328_header_bookmark_stale_response_history_and_rollback()
    -> Result<(), Box<dyn std::error::Error>> {
        let (template, index) = load_fixture()?;
        let observed = ObservedSourceDigests {
            erp_sdk_git_sha: &template.erp_sdk_git_sha,
            versions_toml_sha256: &template.versions_toml_sha256,
            cargo_toml_sha256: &template.cargo_toml_sha256,
        };
        let a2_req = OpenPortalRequest {
            product: "aifina",
            sdk_release: "A2",
            host_profile: "aifina-A2-linux-x64-rust",
            language: "ru",
            env: PortalEnv::Sandbox,
            bindings: default_bindings_for("aifina"),
        };
        let mut portal = PortalController::open(&template, &index, &observed, &a2_req)?;
        assert_eq!(portal.first_session_entries().len(), 3);
        assert_eq!(portal.header().sdk_release, "A2");
        let a2_sha = portal.header().payload_sha256.clone();

        // Open A2 entry, navigate to schema and source, change env, return via history back.
        let a2_entry = portal.open_bookmark(
            &index,
            &PortalBookmarkRequest {
                key: "ent.order.save",
                product: Some("aifina"),
                sdk_release: Some("A2"),
                host_profile: Some("aifina-A2-linux-x64-rust"),
                language: Some("ru"),
            },
        )?;
        assert_eq!(
            a2_entry.article.canonical_uri,
            "docs://aifina/A2/ru/ent.order.save/v1.1.0"
        );
        portal.set_draft_query("Куратор");
        portal.change_env(PortalEnv::Offline);
        let schema_route = portal.open_active_schema()?;
        assert!(matches!(schema_route, PortalRoute::Schema { .. }));
        let source_route = portal.open_active_source()?;
        assert!(matches!(source_route, PortalRoute::Source { .. }));

        // History back from source -> schema -> env change -> article keeps profile and draft.
        assert!(matches!(portal.go_back()?, PortalRoute::Schema { .. }));
        assert_eq!(portal.header().env, PortalEnv::Offline);
        assert_eq!(portal.draft_query(), "Куратор");
        assert!(matches!(portal.go_back()?, PortalRoute::Article { .. }));
        assert_eq!(portal.header().sdk_release, "A2");
        assert_eq!(portal.header().language, "ru");

        // Open legacy A1 bookmark -> strictly resolves to A1 v1.0.0 without changing header release to latest.
        let old = portal.open_bookmark(
            &index,
            &PortalBookmarkRequest {
                key: "bookmark://aifina/v1/ent.order.save",
                product: Some("aifina"),
                sdk_release: None,
                host_profile: None,
                language: Some("ru"),
            },
        )?;
        assert_eq!(
            old.article.canonical_uri,
            "docs://aifina/A1/ru/ent.order.save/v1.0.0"
        );
        assert_eq!(portal.header().sdk_release, "A2");

        // Switch product to Airesto R5, then restore A2, then reject unsupported language `fr`.
        portal.switch_profile(
            &template,
            &index,
            &observed,
            &OpenPortalRequest {
                product: "airesto",
                sdk_release: "R5",
                host_profile: "airesto-R5-linux-x64-rust",
                language: "ru",
                env: PortalEnv::LocalDev,
                bindings: default_bindings_for("airesto"),
            },
        )?;
        assert_eq!(portal.header().product, "airesto");
        assert_eq!(portal.header().sdk_release, "R5");

        // Rollback atomically returns previous edition A2 with exact digest.
        portal.rollback_to_previous()?;
        assert_eq!(portal.header().product, "aifina");
        assert_eq!(portal.header().sdk_release, "A2");
        assert_eq!(portal.header().payload_sha256, a2_sha);

        // Unsupported language rejected without changing active selection.
        let lang_err = portal.switch_profile(
            &template,
            &index,
            &observed,
            &OpenPortalRequest {
                product: "aifina",
                sdk_release: "A2",
                host_profile: "aifina-A2-linux-x64-rust",
                language: "fr",
                env: PortalEnv::Offline,
                bindings: default_bindings_for("aifina"),
            },
        );
        assert!(matches!(lang_err, Err(PortalError::Sections(_))));
        assert_eq!(portal.header().language, "ru");

        // Mutable ref `latest` rejected without replacing active selection.
        let latest_err = portal.switch_profile(
            &template,
            &index,
            &observed,
            &OpenPortalRequest {
                product: "aifina",
                sdk_release: "latest",
                host_profile: "aifina-A2-linux-x64-rust",
                language: "ru",
                env: PortalEnv::Offline,
                bindings: default_bindings_for("aifina"),
            },
        );
        assert!(matches!(
            latest_err,
            Err(PortalError::MutableRefForbidden { .. })
        ));
        assert_eq!(portal.header().sdk_release, "A2");

        // Stale response from previous edition A1/older seq is rejected and profile stays A2.
        let old_seq = portal.request_seq();
        let cur_seq = portal.begin_search_request("Куратор");
        assert!(cur_seq > old_seq);
        let stale_err = portal.apply_search_response(SearchResponseCandidate {
            request_seq: old_seq,
            index_snapshot_id: "shared-index-v1-prev-A1".to_owned(),
            product: "aifina".to_owned(),
            sdk_release: "A1".to_owned(),
            host_profile: "aifina-A1-linux-x64-rust".to_owned(),
            language: "ru".to_owned(),
            env: PortalEnv::Offline,
            entry_id: "aifina-A1-ru-ent.order.save-v1.0.0".to_owned(),
            canonical_uri: "docs://aifina/A1/ru/ent.order.save/v1.0.0".to_owned(),
        });
        assert!(matches!(
            stale_err,
            Err(PortalError::StaleResponseRejected { .. })
        ));
        assert_eq!(portal.rejected_stale_count(), 1);
        assert_eq!(portal.header().sdk_release, "A2");

        // Matching current response succeeds.
        portal.apply_search_response(SearchResponseCandidate {
            request_seq: cur_seq,
            index_snapshot_id: index.snapshot_id.clone(),
            product: "aifina".to_owned(),
            sdk_release: "A2".to_owned(),
            host_profile: "aifina-A2-linux-x64-rust".to_owned(),
            language: "ru".to_owned(),
            env: PortalEnv::Offline,
            entry_id: "aifina-A2-ru-ent.order.save-v1.1.0".to_owned(),
            canonical_uri: "docs://aifina/A2/ru/ent.order.save/v1.1.0".to_owned(),
        })?;
        assert_eq!(portal.header().payload_sha256, a2_sha);
        Ok(())
    }

    #[test]
    fn cross_product_and_repeat_bookmark_keep_exact_state() -> Result<(), Box<dyn std::error::Error>>
    {
        let (template, index) = load_fixture()?;
        let observed = ObservedSourceDigests {
            erp_sdk_git_sha: &template.erp_sdk_git_sha,
            versions_toml_sha256: &template.versions_toml_sha256,
            cargo_toml_sha256: &template.cargo_toml_sha256,
        };
        let mut portal = PortalController::open(
            &template,
            &index,
            &observed,
            &OpenPortalRequest {
                product: "airesto",
                sdk_release: "R5",
                host_profile: "airesto-R5-linux-x64-rust",
                language: "ru",
                env: PortalEnv::Offline,
                bindings: default_bindings_for("airesto"),
            },
        )?;
        let before_hash = portal.format_state_hash();
        let err = portal.open_bookmark(
            &index,
            &PortalBookmarkRequest {
                key: "ent.order.save",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: None,
                language: Some("ru"),
            },
        );
        assert!(matches!(
            err,
            Err(PortalError::Index(SharedIndexError::ProductMismatch { .. }))
        ));
        assert_eq!(portal.format_state_hash(), before_hash);

        let first = portal.open_bookmark(
            &index,
            &PortalBookmarkRequest {
                key: "pickup_counter",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: Some("airesto-R5-linux-x64-rust"),
                language: Some("ru"),
            },
        )?;
        let second = portal.open_bookmark(
            &index,
            &PortalBookmarkRequest {
                key: "pickup_counter",
                product: Some("airesto"),
                sdk_release: Some("R5"),
                host_profile: Some("airesto-R5-linux-x64-rust"),
                language: Some("ru"),
            },
        )?;
        assert_eq!(first, second);
        Ok(())
    }
}
