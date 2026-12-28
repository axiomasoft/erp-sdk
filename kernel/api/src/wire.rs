//! Canonical RFC 8785 JCS wire responses and RFC 9457 Problem Details helpers.

use axum::body::Body;
use axum::http::header::{ALLOW, CONTENT_TYPE, RETRY_AFTER};
use axum::http::{HeaderValue, Response, StatusCode};
use erp_sdk_core::{ProblemDetails, canonicalize_jcs_bytes, scan_json_strict};
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Canonical JSON media type (`application/json; charset=utf-8`).
pub const JSON_CONTENT_TYPE: &str = "application/json; charset=utf-8";
/// Canonical RFC 9457 media type (`application/problem+json; charset=utf-8`).
pub const PROBLEM_JSON_CONTENT_TYPE: &str = "application/problem+json; charset=utf-8";

const STATIC_JCS_PROBLEM_500: &[u8] = br#"{"category":"infra","code":"axioma.infra.upstream_unavailable","detail":"Internal server error","retryable":false,"status":500,"title":"JCS Serialization Error","type":"urn:axioma:problem:infra:upstream-unavailable"}"#;

/// Metadata envelope emitted on every successful REST response.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResponseMeta {
    /// Per-request correlation ULID (`cmd_...`).
    pub request_id: String,
    /// Optional command receipt ULID (`cmd_...`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cmd_receipt_id: Option<String>,
    /// `true` when response was replayed from an already-completed `cmd_receipt`.
    pub idempotency_replayed: bool,
    /// Active RBAC/ABAC policy epoch.
    pub policy_epoch: u64,
    /// Optional keyset pagination cursor.
    pub next_cursor: Option<String>,
}

/// Canonical REST success response envelope (`data + meta`, strictly RFC 8785 JCS).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SuccessEnvelope<T: Serialize> {
    /// Operation payload.
    pub data: T,
    /// Deterministic response metadata.
    pub meta: ResponseMeta,
}

fn build_static_500_problem_response(body_bytes: Vec<u8>) -> Response<Body> {
    let mut resp = Response::new(Body::from(body_bytes));
    *resp.status_mut() = StatusCode::INTERNAL_SERVER_ERROR;
    resp.headers_mut().insert(
        CONTENT_TYPE,
        HeaderValue::from_static(PROBLEM_JSON_CONTENT_TYPE),
    );
    resp
}

/// Serializes `payload` as canonical RFC 8785 JCS JSON response with extra headers.
pub fn jcs_json_response<T: Serialize>(
    status: StatusCode,
    payload: &T,
    extra_headers: &[(&str, &str)],
) -> Response<Body> {
    let bytes = match canonicalize_jcs_bytes(payload) {
        Ok(b) => b,
        Err(_) => return build_static_500_problem_response(STATIC_JCS_PROBLEM_500.to_vec()),
    };
    let mut resp = Response::new(Body::from(bytes));
    *resp.status_mut() = status;
    resp.headers_mut()
        .insert(CONTENT_TYPE, HeaderValue::from_static(JSON_CONTENT_TYPE));
    for (k, v) in extra_headers {
        if let (Ok(name), Ok(val)) = (
            axum::http::header::HeaderName::from_bytes(k.as_bytes()),
            HeaderValue::from_str(v),
        ) {
            resp.headers_mut().insert(name, val);
        }
    }
    resp
}

/// Serializes an RFC 9457 [`ProblemDetails`] as canonical JCS with `application/problem+json`.
#[must_use]
pub fn jcs_problem_response(problem: &ProblemDetails) -> Response<Body> {
    jcs_problem_response_with_headers(problem, None, None)
}

/// Serializes an RFC 9457 [`ProblemDetails`] with optional `Retry-After` and `Allow` headers.
#[must_use]
pub fn jcs_problem_response_with_headers(
    problem: &ProblemDetails,
    retry_after_secs: Option<u64>,
    allow_header: Option<&str>,
) -> Response<Body> {
    let bytes = match canonicalize_jcs_bytes(problem) {
        Ok(b) => b,
        Err(_) => STATIC_JCS_PROBLEM_500.to_vec(),
    };
    let status = StatusCode::from_u16(problem.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    let mut resp = Response::new(Body::from(bytes));
    *resp.status_mut() = status;
    resp.headers_mut().insert(
        CONTENT_TYPE,
        HeaderValue::from_static(PROBLEM_JSON_CONTENT_TYPE),
    );
    if let Some(secs) = retry_after_secs
        && let Ok(val) = HeaderValue::from_str(&secs.to_string())
    {
        resp.headers_mut().insert(RETRY_AFTER, val);
    }
    if let Some(allow) = allow_header
        && let Ok(val) = HeaderValue::from_str(allow)
    {
        resp.headers_mut().insert(ALLOW, val);
    }
    resp
}

/// Strictly scans raw HTTP JSON body bytes (rejecting duplicate keys, unpaired surrogates,
/// and excessive nesting depth) before parsing with `serde_json`.
pub fn parse_json_body_strict(raw: &[u8]) -> Result<Value, ProblemDetails> {
    if raw.is_empty() {
        return Ok(Value::Null);
    }
    scan_json_strict(raw).map_err(|err| {
        ProblemDetails::from_code("axioma.validation.invalid_json", err.to_string())
            .with_status(400)
            .with_hint("Ensure valid UTF-8 JSON without duplicate keys or unpaired surrogates.")
    })?;
    serde_json::from_slice(raw).map_err(|err| {
        ProblemDetails::from_code("axioma.validation.invalid_json", err.to_string())
            .with_status(400)
    })
}
