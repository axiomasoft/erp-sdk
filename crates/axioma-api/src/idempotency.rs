//! Generic idempotency primitives: `Idempotency-Key` grammar, `{b,m,o,p,q,r}`
//! RFC 8785 JCS request fingerprint, and read-only Barrier 6 replay probe seam.

use std::collections::BTreeMap;

use axioma_core::{CommandReceiptId, ProblemDetails, jcs_sha256_hex};
use axioma_ports::CustodyBlobRef;
use serde::{Deserialize, Serialize};
use serde_json::Value;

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
/// Keys and values are decoded with [`axioma_authz::decode_query_component`] (the same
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
        let key = axioma_authz::decode_query_component(k)?;
        let value = axioma_authz::decode_query_component(v)?;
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
        use axioma_authz::BoundaryFreePayloadValidator;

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
}
