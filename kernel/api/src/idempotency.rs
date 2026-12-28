//! Generic idempotency primitives:
//! - Legacy v1 (`v1-legacy-tuple`): `Idempotency-Key` grammar, `{b,m,o,p,q,r}` RFC 8785 JCS
//!   request fingerprint, and read-only Barrier 6 replay probe seam.
//! - Contract v2 (`v2-command-identity`, G13a / P08): transport-independent command identity
//!   scoped to `(client_id, org_id, venue_id?, actor_id)`, binding `(command_key, command_version,
//!   target.{kind,id}, payload)` while excluding HTTP route template, method, query string, and
//!   actor role (role/permissions are re-evaluated on every replay).
//!
//! ## Compatibility & rollback notes
//! - Legacy v1 receipts (`{b,m,o,p,q,r}`) remain readable via [`compute_request_fingerprint`] /
//!   [`compute_request_fingerprint_with_params`] until expiry; `v1-legacy-tuple` is retained as
//!   the rollback contract.
//! - Note the baseline difference with `aifina-api` (`crates/aifina-api/src/idempotency/fingerprint.rs`):
//!   `axioma-api` accepts `1..=128` printable non-whitespace ASCII keys while `aifina-api` enforces
//!   `16..=128`, and `aifina-api` populates `r: BTreeMap<String, String>` with path parameters plus
//!   disclosure fields. Client switching happens separately in `G13b`.
//! - Cross-version pairs (`v1` stored receipt vs `v2` incoming request or vice versa) never
//!   authorize a second write or a blind replay; [`compare_receipt_identity`] returns
//!   [`ReceiptMatchDecision::ReconciliationRequired`].

use std::collections::BTreeMap;

use erp_sdk_core::{
    CommandReceiptId, JcsError, ProblemDetails, canonicalize_jcs_string, jcs_sha256_hex,
};
use erp_sdk_ports::CustodyBlobRef;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// SemVer version of the G13a idempotency identity contract.
pub const IDEMPOTENCY_CONTRACT_VERSION: &str = "2.0.0";
/// Stable profile label for the legacy transport-bound `{b,m,o,p,q,r}` fingerprint.
pub const IDEMPOTENCY_V1_CONTRACT_ID: &str = "v1-legacy-tuple";
/// Stable profile label for the transport-independent command identity fingerprint (G13a / P08).
pub const IDEMPOTENCY_V2_CONTRACT_ID: &str = "v2-command-identity";
/// Maximum byte length allowed for identity scope, command, version, and target tokens.
pub const MAX_IDENTITY_TOKEN_BYTES: usize = 128;

/// Default lease duration in seconds (`30 s`).
pub const DEFAULT_LEASE_TTL_SECONDS: i64 = 30;
/// `Retry-After` seconds emitted on `409 axioma.idempotency.command_in_progress`.
pub const IN_PROGRESS_RETRY_AFTER_SECONDS: u64 = 2;

/// Stored descriptor for `streaming_artifact` idempotency replay via `FileCustodyPort`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamingArtifactDescriptor {
    /// Content-addressed custody reference (`vault://sha256/...`).
    pub blob_ref: CustodyBlobRef,
    /// SHA-256 hex digest of artifact bytes.
    pub sha256: String,
    /// Exact byte length of stored artifact.
    pub content_length: u64,
    /// Artifact MIME content type.
    pub content_type: String,
    /// Deterministic data watermark pinned at generation time.
    pub pinned_watermark: String,
}

/// Stored completed payload of a `cmd_receipt` entry (either unary JSON or `streaming_artifact`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum StoredReceiptOutcome {
    /// Standard unary JSON command receipt storing exact frozen canonical RFC 8785 JCS bytes.
    UnaryJson {
        /// Original HTTP status code (`200` / `201`).
        status_code: u16,
        /// Exact frozen canonical RFC 8785 JCS JSON body string.
        cached_response_jcs: String,
    },
    /// Large streaming artifact persisted in `FileCustodyPort` CAS.
    StreamingArtifact(StreamingArtifactDescriptor),
}

/// 6-component `{b,m,o,p,q,r}` SHA-256 request fingerprint.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RequestTupleFingerprint {
    /// Hex SHA-256 of canonical JCS `{b,m,o,p,q,r}`.
    pub sha256_hex: String,
}

/// Result of Barrier 6 read-only `IdempotencyReplayProbe` (strictly BEFORE Barrier 7).
#[derive(Debug, Clone)]
pub enum ReplayProbeResult {
    /// No completed record yet (or currently in-progress with matching fingerprint).
    MissOrInProgress,
    /// Completed record found with matching fingerprint -> replay immediately.
    CompletedReplay {
        /// Persisted receipt ID.
        cmd_receipt_id: CommandReceiptId,
        /// Persisted outcome.
        outcome: StoredReceiptOutcome,
    },
    /// Same `(org_id, command_key, idempotency_key)` reused with a different fingerprint -> `422`.
    FingerprintMismatch,
}

/// Read-only Barrier 6 idempotency probe seam executed before Barrier 7 (`KillSwitchAndLicenseGate`).
pub trait IdempotencyProbeSeam: Send + Sync {
    /// Probes an existing receipt by `(org_id, command_key, idempotency_key, fingerprint)`.
    fn probe_replay(
        &self,
        org_id: &str,
        command_key: &str,
        idempotency_key: &str,
        fingerprint: &RequestTupleFingerprint,
    ) -> ReplayProbeResult;
}

/// Validates `Idempotency-Key` grammar (`1..=128` printable ASCII without whitespace).
///
/// Leading and trailing whitespace is rejected. Trimming would collapse `" abc"` and `"abc"`
/// into one stored key while the error text claims whitespace is illegal.
pub fn validate_idempotency_key(raw: &str) -> Result<&str, ProblemDetails> {
    if raw.is_empty() || raw.len() > 128 || raw.bytes().any(|b| b <= 0x20 || b >= 0x7f) {
        return Err(ProblemDetails::from_code(
            "axioma.idempotency.invalid_key",
            "Idempotency-Key must be 1..=128 printable non-whitespace ASCII characters",
        )
        .with_status(400)
        .with_hint("Provide a unique printable ASCII Idempotency-Key header."));
    }
    Ok(raw)
}

/// Canonicalizes query string parameters into an ordered `BTreeMap`.
///
/// Keys and values are decoded with [`erp_sdk_authz::decode_query_component`] (the same
/// `application/x-www-form-urlencoded` rules as the boundary-key check). Encoded and `+`
/// forms of one logical query therefore share one idempotency fingerprint. Malformed
/// escapes fail closed.
pub fn canonicalize_query_map(
    raw_query: Option<&str>,
) -> Result<BTreeMap<String, Vec<String>>, ProblemDetails> {
    let mut map: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let Some(q) = raw_query else {
        return Ok(map);
    };
    for pair in q.split('&').filter(|s| !s.is_empty()) {
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        let key = erp_sdk_authz::decode_query_component(k)?;
        let value = erp_sdk_authz::decode_query_component(v)?;
        map.entry(key).or_default().push(value);
    }
    for vals in map.values_mut() {
        vals.sort();
    }
    Ok(map)
}

/// Computes the canonical 6-component `{b,m,o,p,q,r}` SHA-256 request fingerprint.
///
/// Historically callers passed `actor_role` into `r`, whereas HTTP boundary middleware supplies
/// path parameters and verified disclosure context in `r` via
/// [`compute_request_fingerprint_with_params`]. Both share the identical `{b,m,o,p,q,r}` JCS preimage.
pub fn compute_request_fingerprint(
    body: &Value,
    method: &str,
    org_id: &str,
    route_template: &str,
    query: &BTreeMap<String, Vec<String>>,
    actor_role: &str,
) -> Result<RequestTupleFingerprint, ProblemDetails> {
    compute_request_fingerprint_with_params(
        body,
        method,
        org_id,
        route_template,
        query,
        &actor_role,
    )
}

/// Computes the canonical 6-component `{b,m,o,p,q,r}` SHA-256 request fingerprint with an
/// arbitrary JCS-serializable `r` component (such as route path parameters + actor/disclosure map).
pub fn compute_request_fingerprint_with_params<R: Serialize>(
    body: &Value,
    method: &str,
    org_id: &str,
    route_template: &str,
    query: &BTreeMap<String, Vec<String>>,
    route_context: &R,
) -> Result<RequestTupleFingerprint, ProblemDetails> {
    let tuple = serde_json::json!({
        "b": body,
        "m": method,
        "o": org_id,
        "p": route_template,
        "q": query,
        "r": route_context,
    });
    let sha256_hex = jcs_sha256_hex(&tuple).map_err(|e| {
        ProblemDetails::from_code("axioma.validation.invalid_json", e.to_string()).with_status(400)
    })?;
    Ok(RequestTupleFingerprint { sha256_hex })
}

/// Version lane identifying which canonical preimage produced a receipt fingerprint.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum IdempotencyContractVersion {
    /// Legacy `{b,m,o,p,q,r}` tuple including route template, method, query, and context `r`.
    #[serde(rename = "v1-legacy-tuple")]
    V1LegacyTuple,
    /// Transport-independent G13a/P08 identity over scope, command, version, target, and payload.
    #[serde(rename = "v2-command-identity")]
    V2CommandIdentity,
}

impl IdempotencyContractVersion {
    /// Returns the stable wire profile label for this contract version.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::V1LegacyTuple => IDEMPOTENCY_V1_CONTRACT_ID,
            Self::V2CommandIdentity => IDEMPOTENCY_V2_CONTRACT_ID,
        }
    }
}

/// Intent isolation scope for a command idempotency key (`client`, `org`, optional `venue`, `actor`).
///
/// The same `Idempotency-Key` used by a different client, organization, venue/point, or initiator
/// represents a distinct scope and must never collide with or leak another scope's receipt.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdempotencyScope {
    /// Calling client / integration identifier (e.g. `"cli_web"`, `"cli_pos"`, `"cli_mcp"`).
    pub client_id: String,
    /// Owning organization identifier (`org_...`).
    pub org_id: String,
    /// Optional venue / point-of-sale / site identifier (`ven_...`) when the command is site-scoped.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub venue_id: Option<String>,
    /// Initiating actor identifier (`usr_...` / `svc_...`), independent of mutable role assignments.
    pub actor_id: String,
}

impl IdempotencyScope {
    /// Validates all scope identifiers as printable non-whitespace ASCII tokens.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_identity_token("scope.clientId", &self.client_id)?;
        validate_identity_token("scope.orgId", &self.org_id)?;
        if let Some(venue) = &self.venue_id {
            validate_identity_token("scope.venueId", venue)?;
        }
        validate_identity_token("scope.actorId", &self.actor_id)?;
        Ok(())
    }
}

/// Actual logical target resource of a command (independent of HTTP route templates).
///
/// Binding the concrete target prevents reusing an `Idempotency-Key` from one document/order
/// against a different entity even when both share the same URL template.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandTarget {
    /// Canonical resource kind (e.g. `"order"`, `"primary_doc"`, `"ledger_entry"`).
    pub kind: String,
    /// Concrete typed target identifier (e.g. `"ord_01J..."`), never a template placeholder.
    pub id: String,
}

impl CommandTarget {
    /// Validates target kind and concrete identifier as printable non-whitespace ASCII tokens.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_identity_token("target.kind", &self.kind)?;
        validate_identity_token("target.id", &self.id)?;
        Ok(())
    }
}

/// Canonical transport-independent command identity for contract v2 (`v2-command-identity`).
///
/// Explicitly excludes transport route template, HTTP method, query parameters, and actor role.
/// Two compatible transports submitting the same intent therefore derive the exact same
/// [`CommandIdentityFingerprint`], while authorization is re-checked via [`project_receipt_read`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandIdentity {
    /// Client-supplied `Idempotency-Key` (`1..=128` printable non-whitespace ASCII).
    pub idempotency_key: String,
    /// Intent isolation scope (`client`, `org`, optional `venue`, `actor`).
    pub scope: IdempotencyScope,
    /// Logical command key (e.g. `"ent.order.save"`).
    pub command_key: String,
    /// Explicit command schema/contract version (e.g. `"1.0.0"`).
    pub command_version: String,
    /// Actual logical target resource (kind + concrete ID).
    pub target: CommandTarget,
    /// Canonical JSON command payload (`Value::Null` when the command takes no body).
    pub payload: Value,
}

impl CommandIdentity {
    /// Validates the idempotency key, scope, command key, version, and actual target.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_idempotency_key(&self.idempotency_key)?;
        self.scope.validate()?;
        validate_identity_token("commandKey", &self.command_key)?;
        validate_identity_token("commandVersion", &self.command_version)?;
        self.target.validate()?;
        Ok(())
    }
}

/// Version-tagged SHA-256 fingerprint produced under `v2-command-identity`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandIdentityFingerprint {
    /// Always [`IDEMPOTENCY_V2_CONTRACT_ID`] (`"v2-command-identity"`).
    pub contract_version: String,
    /// Lowercase hex SHA-256 digest of the canonical RFC 8785 JCS preimage.
    pub sha256_hex: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CanonicalCommandPreimage<'a> {
    contract: &'static str,
    scope: &'a IdempotencyScope,
    command_key: &'a str,
    command_version: &'a str,
    target: &'a CommandTarget,
    payload: &'a Value,
}

/// Rejects empty, oversized, whitespace, or control-byte tokens without echoing raw caller input.
fn validate_identity_token(field: &str, raw: &str) -> Result<(), ProblemDetails> {
    if raw.is_empty()
        || raw.len() > MAX_IDENTITY_TOKEN_BYTES
        || raw.bytes().any(|b| b <= 0x20 || b >= 0x7f)
    {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("{field} must be 1..={MAX_IDENTITY_TOKEN_BYTES} printable non-whitespace ASCII bytes"),
        )
        .with_status(400)
        .with_hint("Provide a non-empty identifier without whitespace or control characters."));
    }
    Ok(())
}

fn map_jcs_error(err: JcsError) -> ProblemDetails {
    match err {
        JcsError::UnsafeInteger(msg) => {
            ProblemDetails::from_code("axioma.validation.unsafe_integer", msg).with_status(422)
        }
        other => ProblemDetails::from_code("axioma.validation.invalid_payload", other.to_string())
            .with_status(400),
    }
}

/// Returns the canonical RFC 8785 JCS preimage string for a validated [`CommandIdentity`].
///
/// The `idempotency_key` itself serves as the lookup key within `scope` and is intentionally
/// excluded from the intent preimage; `contract`, `scope`, `commandKey`, `commandVersion`,
/// `target`, and `payload` are canonicalized via RFC 8785 JCS.
pub fn canonical_command_identity_jcs(
    identity: &CommandIdentity,
) -> Result<String, ProblemDetails> {
    identity.validate()?;
    let preimage = CanonicalCommandPreimage {
        contract: IDEMPOTENCY_V2_CONTRACT_ID,
        scope: &identity.scope,
        command_key: &identity.command_key,
        command_version: &identity.command_version,
        target: &identity.target,
        payload: &identity.payload,
    };
    canonicalize_jcs_string(&preimage).map_err(map_jcs_error)
}

/// Computes the version-tagged [`CommandIdentityFingerprint`] for a validated [`CommandIdentity`].
pub fn compute_command_identity_fingerprint(
    identity: &CommandIdentity,
) -> Result<CommandIdentityFingerprint, ProblemDetails> {
    identity.validate()?;
    let preimage = CanonicalCommandPreimage {
        contract: IDEMPOTENCY_V2_CONTRACT_ID,
        scope: &identity.scope,
        command_key: &identity.command_key,
        command_version: &identity.command_version,
        target: &identity.target,
        payload: &identity.payload,
    };
    let sha256_hex = jcs_sha256_hex(&preimage).map_err(map_jcs_error)?;
    Ok(CommandIdentityFingerprint {
        contract_version: IDEMPOTENCY_V2_CONTRACT_ID.to_owned(),
        sha256_hex,
    })
}

/// Version-tagged stored or incoming idempotency fingerprint used to guard upgrades/rollbacks.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StoredFingerprint {
    /// Legacy `{b,m,o,p,q,r}` fingerprint (`v1-legacy-tuple`).
    V1LegacyTuple(RequestTupleFingerprint),
    /// Transport-independent G13a/P08 fingerprint (`v2-command-identity`).
    V2CommandIdentity(CommandIdentityFingerprint),
}

impl StoredFingerprint {
    /// Contract version lane of this fingerprint.
    #[must_use]
    pub const fn contract_version(&self) -> IdempotencyContractVersion {
        match self {
            Self::V1LegacyTuple(_) => IdempotencyContractVersion::V1LegacyTuple,
            Self::V2CommandIdentity(_) => IdempotencyContractVersion::V2CommandIdentity,
        }
    }

    /// Lowercase hex SHA-256 digest of this fingerprint.
    #[must_use]
    pub fn sha256_hex(&self) -> &str {
        match self {
            Self::V1LegacyTuple(fp) => &fp.sha256_hex,
            Self::V2CommandIdentity(fp) => &fp.sha256_hex,
        }
    }
}

/// Outcome of comparing an existing receipt fingerprint against an incoming retry fingerprint.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReceiptMatchDecision {
    /// Same contract version and identical digest -> replay existing receipt (no second effect).
    CompatibleMatch,
    /// Same contract version and different target/scope/command/payload -> reject (`422`), keep original receipt.
    Conflict,
    /// Cross-version or unverified pair (e.g. v1 receipt vs v2 request) -> stop writes (`409`) and reconcile.
    ReconciliationRequired {
        /// Contract version of the persisted receipt.
        stored_version: IdempotencyContractVersion,
        /// Contract version of the incoming retry.
        incoming_version: IdempotencyContractVersion,
    },
}

impl ReceiptMatchDecision {
    /// Maps non-matching decisions to their canonical RFC 9457 [`ProblemDetails`].
    ///
    /// Returns `None` for [`Self::CompatibleMatch`].
    #[must_use]
    pub fn into_problem(self) -> Option<ProblemDetails> {
        match self {
            Self::CompatibleMatch => None,
            Self::Conflict => Some(
                ProblemDetails::from_code(
                    "axioma.idempotency.fingerprint_mismatch",
                    "Idempotency-Key reused with a different canonical target, command, scope, or payload",
                )
                .with_status(422)
                .with_hint(
                    "Keep reading the original receipt via its source channel; generate a fresh Idempotency-Key for a different command or target.",
                ),
            ),
            Self::ReconciliationRequired {
                stored_version,
                incoming_version,
            } => Some(
                ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    format!(
                        "Cannot compare stored {} receipt against incoming {} request without reconciliation",
                        stored_version.as_str(),
                        incoming_version.as_str()
                    ),
                )
                .with_status(409)
                .with_hint(
                    "Do not execute a second write; read the receipt via the original channel and reconcile with the owner.",
                ),
            ),
        }
    }
}

/// Compares a stored receipt fingerprint against an incoming retry fingerprint safely across versions.
#[must_use]
pub fn compare_receipt_identity(
    stored: &StoredFingerprint,
    incoming: &StoredFingerprint,
) -> ReceiptMatchDecision {
    let stored_version = stored.contract_version();
    let incoming_version = incoming.contract_version();
    if stored_version != incoming_version {
        return ReceiptMatchDecision::ReconciliationRequired {
            stored_version,
            incoming_version,
        };
    }
    if stored.sha256_hex() == incoming.sha256_hex() {
        ReceiptMatchDecision::CompatibleMatch
    } else {
        ReceiptMatchDecision::Conflict
    }
}

/// Re-evaluated caller permissions at receipt-read or replay time (`H17`, `DF-P08-4`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ReceiptAccessGrant {
    /// Caller still has access to the owning organization/venue scope ("доступ к точке").
    pub has_scope_access: bool,
    /// Caller holds the separate permission to see this command receipt ("право на квитанцию").
    pub can_read_receipt: bool,
    /// Caller still holds read permission on the target document/payload ("чтение документа").
    pub can_read_document: bool,
}

/// Lifecycle state of a persisted command receipt.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReceiptLifecycleStatus {
    /// Claimed lease actively executing.
    InProgress,
    /// Exclusive commit phase in progress.
    Committing,
    /// Post-dispatch cancellation or unknown outcome; automatic re-dispatch forbidden.
    Ambiguous,
    /// Atomically committed final outcome.
    Completed,
}

/// Status-only summary disclosed when document read is revoked but receipt access remains (`H17`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReceiptStatusSummary {
    /// Persisted receipt identifier.
    pub cmd_receipt_id: CommandReceiptId,
    /// Current lifecycle status.
    pub status: ReceiptLifecycleStatus,
    /// HTTP status code of the completed outcome, if completed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub outcome_status_code: Option<u16>,
}

/// Access-filtered projection of a receipt read / replay (`H17`, `DF-P08-4`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReceiptReadView {
    /// Full outcome visible (scope + receipt + document access granted and outcome completed).
    FullOutcome {
        /// Persisted receipt identifier.
        cmd_receipt_id: CommandReceiptId,
        /// Completed outcome payload.
        outcome: StoredReceiptOutcome,
    },
    /// Status-only summary visible (document read revoked or command not yet completed).
    StatusOnly(ReceiptStatusSummary),
    /// Existence of the receipt is hidden (scope/venue access or receipt right revoked).
    HiddenNotFound,
}

impl ReceiptReadView {
    /// Non-leaking RFC 9457 `404` returned for [`Self::HiddenNotFound`].
    #[must_use]
    pub fn not_found_problem() -> ProblemDetails {
        ProblemDetails::from_code("axioma.resource.not_found", "Resource not found")
            .with_status(404)
            .with_hint("Verify the identifier and active organization/venue access.")
    }
}

/// Projects a command receipt according to re-evaluated caller permissions (`H17`, `DF-P08-4`).
///
/// - Without scope/venue access or without the separate receipt right -> [`ReceiptReadView::HiddenNotFound`]
///   (hides even receipt existence).
/// - With scope + receipt rights but without document read -> [`ReceiptReadView::StatusOnly`]
///   (omits `cached_response_jcs` and `StreamingArtifactDescriptor`).
/// - With all three rights and a completed outcome -> [`ReceiptReadView::FullOutcome`].
#[must_use]
pub fn project_receipt_read(
    cmd_receipt_id: CommandReceiptId,
    status: ReceiptLifecycleStatus,
    outcome: Option<StoredReceiptOutcome>,
    access: ReceiptAccessGrant,
) -> ReceiptReadView {
    if !access.has_scope_access || !access.can_read_receipt {
        return ReceiptReadView::HiddenNotFound;
    }
    let outcome_status_code = outcome.as_ref().map(|o| match o {
        StoredReceiptOutcome::UnaryJson { status_code, .. } => *status_code,
        StoredReceiptOutcome::StreamingArtifact(_) => 200,
    });
    if access.can_read_document
        && status == ReceiptLifecycleStatus::Completed
        && let Some(completed) = outcome
    {
        return ReceiptReadView::FullOutcome {
            cmd_receipt_id,
            outcome: completed,
        };
    }
    ReceiptReadView::StatusOnly(ReceiptStatusSummary {
        cmd_receipt_id,
        status,
        outcome_status_code,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fingerprint_is_deterministic_across_query_order() -> Result<(), ProblemDetails> {
        let q1 = canonicalize_query_map(Some("b=2&a=1"))?;
        let q2 = canonicalize_query_map(Some("a=1&b=2"))?;
        let f1 = compute_request_fingerprint(
            &serde_json::json!({"x": 1}),
            "POST",
            "org_01J00000000000000000000001",
            "/api/v1/items",
            &q1,
            "admin",
        );
        let f2 = compute_request_fingerprint(
            &serde_json::json!({"x": 1}),
            "POST",
            "org_01J00000000000000000000001",
            "/api/v1/items",
            &q2,
            "admin",
        );
        assert_eq!(f1?, f2?);
        Ok(())
    }

    #[test]
    fn idempotency_key_rejects_leading_or_trailing_whitespace() {
        assert!(validate_idempotency_key("abc").is_ok());
        assert!(validate_idempotency_key(" abc").is_err());
        assert!(validate_idempotency_key("abc ").is_err());
        assert!(validate_idempotency_key("a bc").is_err());
    }

    #[test]
    fn query_fingerprint_uses_the_same_decoded_components_as_boundary_checks()
    -> Result<(), ProblemDetails> {
        use erp_sdk_authz::BoundaryFreePayloadValidator;

        let plain = canonicalize_query_map(Some("color=orange&n=1"))?;
        let encoded = canonicalize_query_map(Some("n=%31&color=%6Frange"))?;
        assert_eq!(plain, encoded);
        let plus = canonicalize_query_map(Some("q=a+b"))?;
        let space = canonicalize_query_map(Some("q=a%20b"))?;
        assert_eq!(
            plus.get("q").map(Vec::as_slice),
            Some(["a b".to_owned()].as_slice())
        );
        assert_eq!(plus, space);
        assert!(canonicalize_query_map(Some("a=%ZZ")).is_err());
        assert!(canonicalize_query_map(Some("a=%6")).is_err());

        assert!(BoundaryFreePayloadValidator::validate_query(Some("org_id=1")).is_err());
        assert!(BoundaryFreePayloadValidator::validate_query(Some("%6Frg_id=1")).is_err());
        let body = serde_json::json!({});
        let org = "org_01J00000000000000000000001";
        let fp_plain =
            compute_request_fingerprint(&body, "POST", org, "/api/v1/items", &plain, "admin");
        let fp_encoded =
            compute_request_fingerprint(&body, "POST", org, "/api/v1/items", &encoded, "admin");
        assert_eq!(fp_plain?, fp_encoded?);
        let err = canonicalize_query_map(Some("q=private%FF")).unwrap_err();
        assert_eq!(err.status, 400);
        assert!(!err.detail.contains("private"));

        let params_a = BTreeMap::from([
            ("id".to_owned(), "doc_01J00000000000000000000001".to_owned()),
            ("role".to_owned(), "cashier".to_owned()),
        ]);
        let params_b = BTreeMap::from([
            ("id".to_owned(), "doc_01J00000000000000000000002".to_owned()),
            ("role".to_owned(), "cashier".to_owned()),
        ]);
        let fp_a = compute_request_fingerprint_with_params(
            &body,
            "POST",
            org,
            "/api/v1/docs/{id}",
            &plain,
            &params_a,
        )?;
        let fp_b = compute_request_fingerprint_with_params(
            &body,
            "POST",
            org,
            "/api/v1/docs/{id}",
            &plain,
            &params_b,
        )?;
        assert_ne!(fp_a, fp_b);
        Ok(())
    }

    fn sample_identity(
        key: &str,
        client_id: &str,
        venue_id: Option<&str>,
        target_id: &str,
        payload: Value,
    ) -> CommandIdentity {
        CommandIdentity {
            idempotency_key: key.to_owned(),
            scope: IdempotencyScope {
                client_id: client_id.to_owned(),
                org_id: "org_01J00000000000000000000001".to_owned(),
                venue_id: venue_id.map(str::to_owned),
                actor_id: "usr_01J00000000000000000000007".to_owned(),
            },
            command_key: "ent.order.save".to_owned(),
            command_version: "1.0.0".to_owned(),
            target: CommandTarget {
                kind: "order".to_owned(),
                id: target_id.to_owned(),
            },
            payload,
        }
    }

    #[test]
    fn v2_compatible_retry_across_transports_and_key_order_shares_one_fingerprint()
    -> Result<(), ProblemDetails> {
        let id_http = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            serde_json::json!({
                "expectedRevision": 7,
                "lines": [{"itemId": "sku_1", "quantity": "125000000000"}]
            }),
        );
        // Same logical command arrived via another transport with reordered JSON keys.
        let id_mcp = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            serde_json::json!({
                "lines": [{"quantity": "125000000000", "itemId": "sku_1"}],
                "expectedRevision": 7
            }),
        );

        let jcs_http = canonical_command_identity_jcs(&id_http)?;
        let jcs_mcp = canonical_command_identity_jcs(&id_mcp)?;
        assert_eq!(jcs_http, jcs_mcp);
        assert!(jcs_http.contains("\"contract\":\"v2-command-identity\""));
        assert!(!jcs_http.contains("route"));
        assert!(!jcs_http.contains("method"));
        assert!(!jcs_http.contains("role"));

        let fp_http = compute_command_identity_fingerprint(&id_http)?;
        let fp_mcp = compute_command_identity_fingerprint(&id_mcp)?;
        assert_eq!(fp_http, fp_mcp);
        assert_eq!(fp_http.contract_version, IDEMPOTENCY_V2_CONTRACT_ID);
        assert_eq!(
            fp_http.sha256_hex, "1022205d7a044dea4f34806f97823c7fac977679f3527e44c85ee4d608e52b36",
            "independent RFC 8785 JCS SHA-256 vector for H17 order 1"
        );
        let id_order_2 = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000002",
            serde_json::json!({
                "expectedRevision": 7,
                "lines": [{"itemId": "sku_1", "quantity": "125000000000"}]
            }),
        );
        let fp_order_2 = compute_command_identity_fingerprint(&id_order_2)?;
        assert_eq!(
            fp_order_2.sha256_hex,
            "6770d85025166cb8ed161742149f2cbfaab767b0c0097504f3b39f030adca7bf",
            "independent RFC 8785 JCS SHA-256 vector for H17 order 2 (different target)"
        );
        assert_eq!(
            compare_receipt_identity(
                &StoredFingerprint::V2CommandIdentity(fp_http.clone()),
                &StoredFingerprint::V2CommandIdentity(fp_mcp),
            ),
            ReceiptMatchDecision::CompatibleMatch
        );
        assert_eq!(
            compare_receipt_identity(
                &StoredFingerprint::V2CommandIdentity(fp_http),
                &StoredFingerprint::V2CommandIdentity(fp_order_2),
            ),
            ReceiptMatchDecision::Conflict
        );

        // Golden check: preimage intentionally excludes idempotency_key (key is lookup scope).
        let mut other_key = id_http.clone();
        other_key.idempotency_key = "k-h17-order-save-0002".to_owned();
        assert_eq!(
            canonical_command_identity_jcs(&other_key)?,
            jcs_http,
            "lookup key must stay outside the intent fingerprint preimage"
        );
        Ok(())
    }

    #[test]
    fn v2_changed_target_command_version_scope_or_payload_conflicts() -> Result<(), ProblemDetails>
    {
        let base_payload = serde_json::json!({"expectedRevision": 7, "lines": []});
        let base = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            base_payload.clone(),
        );
        let base_fp =
            StoredFingerprint::V2CommandIdentity(compute_command_identity_fingerprint(&base)?);

        let mut variants = Vec::new();
        let diff_target_id = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000002",
            base_payload.clone(),
        );
        variants.push(("target.id", diff_target_id));

        let mut diff_target_kind = base.clone();
        diff_target_kind.target.kind = "primary_doc".to_owned();
        variants.push(("target.kind", diff_target_kind));

        let mut diff_cmd = base.clone();
        diff_cmd.command_key = "ent.order.release".to_owned();
        variants.push(("commandKey", diff_cmd));

        let mut diff_ver = base.clone();
        diff_ver.command_version = "2.0.0".to_owned();
        variants.push(("commandVersion", diff_ver));

        let mut diff_client = base.clone();
        diff_client.scope.client_id = "cli_pos".to_owned();
        variants.push(("scope.clientId", diff_client));

        let mut diff_org = base.clone();
        diff_org.scope.org_id = "org_01J00000000000000000000002".to_owned();
        variants.push(("scope.orgId", diff_org));

        let mut diff_venue = base.clone();
        diff_venue.scope.venue_id = None;
        variants.push(("scope.venueId", diff_venue));

        let mut diff_actor = base.clone();
        diff_actor.scope.actor_id = "usr_01J00000000000000000000008".to_owned();
        variants.push(("scope.actorId", diff_actor));

        let mut diff_payload = base;
        diff_payload.payload = serde_json::json!({"expectedRevision": 8, "lines": []});
        variants.push(("payload", diff_payload));

        for (label, candidate) in variants {
            let cand_fp = StoredFingerprint::V2CommandIdentity(
                compute_command_identity_fingerprint(&candidate)?,
            );
            let decision = compare_receipt_identity(&base_fp, &cand_fp);
            assert_eq!(
                decision,
                ReceiptMatchDecision::Conflict,
                "variant {label} must conflict"
            );
            let prob = decision
                .into_problem()
                .expect("conflict must produce ProblemDetails");
            assert_eq!(prob.status, 422);
            assert_eq!(prob.code, "axioma.idempotency.fingerprint_mismatch");
            assert!(!prob.retryable);
        }
        Ok(())
    }

    #[test]
    fn h17_end_to_end_replay_conflict_cross_version_and_permission_revocation()
    -> Result<(), ProblemDetails> {
        type ReceiptLookupKey = (String, String, Option<String>, String, String);
        type StoredEntry = (CommandReceiptId, StoredFingerprint, StoredReceiptOutcome);
        let mut receipts: BTreeMap<ReceiptLookupKey, StoredEntry> = BTreeMap::new();
        let mut effect_count = 0usize;

        let order_1 = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            serde_json::json!({"expectedRevision": 7, "totalMinor": "10000", "currency": "RUB"}),
        );
        let lookup_key = (
            order_1.scope.client_id.clone(),
            order_1.scope.org_id.clone(),
            order_1.scope.venue_id.clone(),
            order_1.scope.actor_id.clone(),
            order_1.idempotency_key.clone(),
        );
        let fp_1 =
            StoredFingerprint::V2CommandIdentity(compute_command_identity_fingerprint(&order_1)?);
        let receipt_id = CommandReceiptId::generate();
        let stored_outcome = StoredReceiptOutcome::UnaryJson {
            status_code: 200,
            cached_response_jcs: r#"{"id":"ord_01J00000000000000000000001","revision":8}"#
                .to_owned(),
        };
        // Step 1: initial write commits receipt + 1 effect; response lost on wire.
        receipts.insert(
            lookup_key.clone(),
            (receipt_id.clone(), fp_1, stored_outcome),
        );
        effect_count += 1;

        // Step 2: retry via second input with reordered payload keys -> 1 receipt, 1 effect.
        let retry = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            serde_json::json!({"currency": "RUB", "totalMinor": "10000", "expectedRevision": 7}),
        );
        let retry_fp =
            StoredFingerprint::V2CommandIdentity(compute_command_identity_fingerprint(&retry)?);
        let (stored_id, stored_fp, stored_out) = receipts.get(&lookup_key).expect("stored receipt");
        assert_eq!(
            compare_receipt_identity(stored_fp, &retry_fp),
            ReceiptMatchDecision::CompatibleMatch
        );
        assert_eq!(effect_count, 1);

        // Full access -> FullOutcome.
        let full = project_receipt_read(
            stored_id.clone(),
            ReceiptLifecycleStatus::Completed,
            Some(stored_out.clone()),
            ReceiptAccessGrant {
                has_scope_access: true,
                can_read_receipt: true,
                can_read_document: true,
            },
        );
        assert_eq!(
            full,
            ReceiptReadView::FullOutcome {
                cmd_receipt_id: receipt_id.clone(),
                outcome: stored_out.clone(),
            }
        );

        // Step 3: same key with different target -> 422 conflict, effect_count stays 1.
        let other_target = sample_identity(
            "k-h17-order-save-0001",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000002",
            serde_json::json!({"expectedRevision": 7, "totalMinor": "10000", "currency": "RUB"}),
        );
        let other_fp = StoredFingerprint::V2CommandIdentity(compute_command_identity_fingerprint(
            &other_target,
        )?);
        let conflict = compare_receipt_identity(stored_fp, &other_fp);
        assert_eq!(conflict, ReceiptMatchDecision::Conflict);
        assert_eq!(conflict.into_problem().expect("problem").status, 422);
        assert_eq!(effect_count, 1);

        // Step 4: revoke document read (receipt right + venue access kept) -> status only, no body.
        let status_only = project_receipt_read(
            stored_id.clone(),
            ReceiptLifecycleStatus::Completed,
            Some(stored_out.clone()),
            ReceiptAccessGrant {
                has_scope_access: true,
                can_read_receipt: true,
                can_read_document: false,
            },
        );
        match status_only {
            ReceiptReadView::StatusOnly(summary) => {
                assert_eq!(summary.cmd_receipt_id, receipt_id);
                assert_eq!(summary.status, ReceiptLifecycleStatus::Completed);
                assert_eq!(summary.outcome_status_code, Some(200));
                let json = serde_json::to_string(&summary).expect("serialize status summary");
                assert!(!json.contains("ord_01J00000000000000000000001"));
                assert!(!json.contains("cachedResponseJcs"));
            }
            other => panic!("expected StatusOnly, got {other:?}"),
        }

        // Step 5: revoke venue/scope access -> receipt existence hidden (404).
        let hidden_no_scope = project_receipt_read(
            stored_id.clone(),
            ReceiptLifecycleStatus::Completed,
            Some(stored_out.clone()),
            ReceiptAccessGrant {
                has_scope_access: false,
                can_read_receipt: true,
                can_read_document: true,
            },
        );
        assert_eq!(hidden_no_scope, ReceiptReadView::HiddenNotFound);
        let not_found = ReceiptReadView::not_found_problem();
        assert_eq!(not_found.status, 404);
        assert_eq!(not_found.code, "axioma.resource.not_found");

        // Separate receipt permission revoked -> also hidden (404).
        let hidden_no_receipt = project_receipt_read(
            stored_id.clone(),
            ReceiptLifecycleStatus::Completed,
            Some(stored_out.clone()),
            ReceiptAccessGrant {
                has_scope_access: true,
                can_read_receipt: false,
                can_read_document: true,
            },
        );
        assert_eq!(hidden_no_receipt, ReceiptReadView::HiddenNotFound);

        // Step 6: cross-version pair (v1 stored vs v2 incoming and reverse) requires reconciliation.
        let v1_fp = StoredFingerprint::V1LegacyTuple(compute_request_fingerprint(
            &serde_json::json!({"expectedRevision": 7, "totalMinor": "10000", "currency": "RUB"}),
            "POST",
            "org_01J00000000000000000000001",
            "/api/v1/metadata/commands/ent.order.save",
            &canonicalize_query_map(None)?,
            "cashier",
        )?);
        assert_eq!(
            v1_fp.sha256_hex(),
            "9cb77e924cc95311fe32cb8079a60ac6830618d903643bd1795e3365c60d2d85",
            "independent RFC 8785 JCS SHA-256 vector for legacy v1 tuple"
        );
        let v2_over_v1 = compare_receipt_identity(&v1_fp, &retry_fp);
        assert_eq!(
            v2_over_v1,
            ReceiptMatchDecision::ReconciliationRequired {
                stored_version: IdempotencyContractVersion::V1LegacyTuple,
                incoming_version: IdempotencyContractVersion::V2CommandIdentity,
            }
        );
        let recon_prob = v2_over_v1.into_problem().expect("reconciliation problem");
        assert_eq!(recon_prob.status, 409);
        assert_eq!(recon_prob.code, "axioma.conflict.revision_mismatch");
        assert!(!recon_prob.retryable);
        assert!(recon_prob.detail.contains("v1-legacy-tuple"));
        assert!(recon_prob.detail.contains("v2-command-identity"));
        // Reverse direction also requires reconciliation.
        assert_eq!(
            compare_receipt_identity(stored_fp, &v1_fp),
            ReceiptMatchDecision::ReconciliationRequired {
                stored_version: IdempotencyContractVersion::V2CommandIdentity,
                incoming_version: IdempotencyContractVersion::V1LegacyTuple,
            }
        );
        // Legacy v1 reader still matches v1 receipts without migration.
        assert_eq!(
            compare_receipt_identity(&v1_fp, &v1_fp),
            ReceiptMatchDecision::CompatibleMatch
        );

        // Streaming artifact metadata is never disclosed when document read is revoked.
        let streaming = StoredReceiptOutcome::StreamingArtifact(StreamingArtifactDescriptor {
            blob_ref: CustodyBlobRef(format!("vault://sha256/{}", "a".repeat(64))),
            sha256: "a".repeat(64),
            content_length: 4096,
            content_type: "application/pdf".to_owned(),
            pinned_watermark: "lsn:0/10".to_owned(),
        });
        let stream_status = project_receipt_read(
            receipt_id,
            ReceiptLifecycleStatus::Completed,
            Some(streaming),
            ReceiptAccessGrant {
                has_scope_access: true,
                can_read_receipt: true,
                can_read_document: false,
            },
        );
        let ReceiptReadView::StatusOnly(stream_summary) = stream_status else {
            panic!("expected StatusOnly for revoked streaming artifact read");
        };
        let stream_json = serde_json::to_string(&stream_summary).expect("serialize");
        assert!(!stream_json.contains("vault://"));
        assert!(!stream_json.contains("blobRef"));
        assert_eq!(effect_count, 1);

        // Conscious second command with a new key applies effect #2.
        let order_2 = sample_identity(
            "k-h17-order-save-0002",
            "cli_web",
            Some("ven_01J00000000000000000000009"),
            "ord_01J00000000000000000000001",
            serde_json::json!({"expectedRevision": 8, "totalMinor": "10000", "currency": "RUB"}),
        );
        let key_2 = (
            order_2.scope.client_id.clone(),
            order_2.scope.org_id.clone(),
            order_2.scope.venue_id.clone(),
            order_2.scope.actor_id.clone(),
            order_2.idempotency_key.clone(),
        );
        assert!(!receipts.contains_key(&key_2));
        effect_count += 1;
        assert_eq!(effect_count, 2);
        Ok(())
    }

    #[test]
    fn v2_validation_rejects_invalid_tokens_and_unsafe_integers() {
        let valid_min = sample_identity(
            "k",
            "c",
            None,
            "o",
            serde_json::json!({"n": 9_007_199_254_740_991_i64}),
        );
        assert!(compute_command_identity_fingerprint(&valid_min).is_ok());

        let valid_max_key = sample_identity(&"k".repeat(128), "c", None, "o", Value::Null);
        assert!(compute_command_identity_fingerprint(&valid_max_key).is_ok());

        let too_long_key = sample_identity(&"k".repeat(129), "c", None, "o", Value::Null);
        assert_eq!(
            compute_command_identity_fingerprint(&too_long_key)
                .unwrap_err()
                .status,
            400
        );

        let mut empty_venue = valid_min.clone();
        empty_venue.scope.venue_id = Some(String::new());
        assert_eq!(
            compute_command_identity_fingerprint(&empty_venue)
                .unwrap_err()
                .status,
            400
        );

        let mut ctrl_actor = valid_min.clone();
        ctrl_actor.scope.actor_id = "usr\x1fsecret".to_owned();
        let err = compute_command_identity_fingerprint(&ctrl_actor).unwrap_err();
        assert_eq!(err.status, 400);
        assert!(!err.detail.contains("secret"));

        let mut ws_target = valid_min.clone();
        ws_target.target.id = "ord 1".to_owned();
        assert_eq!(
            compute_command_identity_fingerprint(&ws_target)
                .unwrap_err()
                .status,
            400
        );

        let mut empty_ver = valid_min;
        empty_ver.command_version = String::new();
        assert_eq!(
            compute_command_identity_fingerprint(&empty_ver)
                .unwrap_err()
                .status,
            400
        );

        let unsafe_int = sample_identity(
            "k-unsafe",
            "cli_web",
            None,
            "ord_1",
            serde_json::json!({"n": 9_007_199_254_740_992_i64}),
        );
        let err = compute_command_identity_fingerprint(&unsafe_int).unwrap_err();
        assert_eq!(err.status, 422);
        assert_eq!(err.code, "axioma.validation.unsafe_integer");
    }
}
