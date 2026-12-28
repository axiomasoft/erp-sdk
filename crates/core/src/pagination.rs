//! Standardized cursor pagination, sorting, and response envelope contracts (`Layer 0`).

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

use crate::context::TenantCtx;
use crate::jcs::{canonicalize_jcs_bytes, jcs_sha256_hex, scan_json_strict};
use crate::problem::ProblemDetails;
use crate::ulid::CommandReceiptId;

/// Default maximum rows per paginated request.
pub const DEFAULT_PAGE_LIMIT: u32 = 50;
/// Hard platform ceiling for paginated requests.
pub const MAX_PAGE_LIMIT: u32 = 500;
/// Maximum byte length of an opaque [`CursorToken`].
pub const MAX_CURSOR_LEN: usize = 512;

/// Sort ordering direction for keyset queries.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SortDirection {
    /// Ascending order.
    Asc,
    /// Descending order.
    Desc,
}

/// Declarative sort field specification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SortField {
    /// Logical sortable field name.
    pub field: String,
    /// Sort direction.
    pub direction: SortDirection,
}

/// Validated opaque URL-safe keyset pagination cursor (`1..=512` bytes).
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct CursorToken(String);

impl CursorToken {
    /// Parses and validates an opaque URL-safe ASCII cursor token.
    pub fn parse(raw: &str) -> Result<Self, ProblemDetails> {
        if raw.is_empty() || raw.len() > MAX_CURSOR_LEN {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("cursor length must be in 1..={MAX_CURSOR_LEN}"),
            )
            .with_status(400));
        }
        if !raw
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'))
        {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "cursor must contain only URL-safe ASCII characters",
            )
            .with_status(400));
        }
        Ok(Self(raw.to_owned()))
    }

    /// Encodes a typed payload as RFC 8785 JCS + base64url (no padding).
    pub fn encode_jcs<T: Serialize>(payload: &T) -> Result<Self, ProblemDetails> {
        let bytes = canonicalize_jcs_bytes(payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to canonicalize cursor payload: {e}"),
            )
            .with_status(400)
        })?;
        let encoded = URL_SAFE_NO_PAD.encode(bytes);
        Self::parse(&encoded)
    }

    /// Decodes a base64url JCS cursor payload with strict lexical JSON validation.
    pub fn decode_jcs<T: DeserializeOwned>(&self) -> Result<T, ProblemDetails> {
        let bytes = URL_SAFE_NO_PAD.decode(self.0.as_bytes()).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("invalid base64url cursor token: {e}"),
            )
            .with_status(400)
        })?;
        scan_json_strict(&bytes).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("invalid JSON inside cursor token: {e}"),
            )
            .with_status(400)
        })?;
        serde_json::from_slice(&bytes).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("cursor payload schema mismatch: {e}"),
            )
            .with_status(400)
        })
    }

    /// Encodes a cursor bound fail-closed to `(tenant_id, org_id, active_role_id, policy_epoch)`.
    pub fn encode_scoped<T: Serialize>(
        ctx: &TenantCtx,
        payload: T,
    ) -> Result<Self, ProblemDetails> {
        let scope_digest = cursor_scope_digest(ctx)?;
        Self::encode_jcs(&ScopedCursorPayload {
            scope_digest,
            payload,
        })
    }

    /// Decodes a scoped cursor and rejects any mismatch in tenant, org, role, or `policy_epoch`.
    pub fn decode_scoped<T: DeserializeOwned>(&self, ctx: &TenantCtx) -> Result<T, ProblemDetails> {
        let expected = cursor_scope_digest(ctx)?;
        let decoded: ScopedCursorPayload<T> = self.decode_jcs()?;
        if decoded.scope_digest != expected {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "pagination cursor scope does not match active session context",
            )
            .with_status(403));
        }
        Ok(decoded.payload)
    }

    /// Returns the raw token slice.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for CursorToken {
    type Error = ProblemDetails;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        Self::parse(&value)
    }
}

impl From<CursorToken> for String {
    fn from(value: CursorToken) -> Self {
        value.0
    }
}

/// Cursor payload wrapper binding continuation state to a caller scope digest.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScopedCursorPayload<T> {
    /// SHA-256 JCS digest of `(tenant_id, org_id, active_role_id, policy_epoch)`.
    pub scope_digest: String,
    /// Inner continuation state.
    pub payload: T,
}

fn cursor_scope_digest(ctx: &TenantCtx) -> Result<String, ProblemDetails> {
    jcs_sha256_hex(&serde_json::json!({
        "tenantId": ctx.tenant_id.as_str(),
        "orgId": ctx.org_id.as_str(),
        "activeRoleId": ctx.active_role_id.as_str(),
        "policyEpoch": ctx.policy_epoch,
    }))
    .map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("failed to compute cursor scope digest: {e}"),
        )
        .with_status(400)
    })
}

/// Standardized paginated query request parameters.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PageRequest {
    /// Optional continuation cursor from a previous [`PageInfo::next_cursor`].
    pub cursor: Option<CursorToken>,
    /// Maximum items requested (`1..=max_limit`).
    pub limit: u32,
    /// Optional ordered sort specification.
    #[serde(default)]
    pub sort: Vec<SortField>,
}

impl Default for PageRequest {
    fn default() -> Self {
        Self {
            cursor: None,
            limit: DEFAULT_PAGE_LIMIT,
            sort: Vec::new(),
        }
    }
}

impl PageRequest {
    /// Validates `limit` against `max_limit` (capped at [`MAX_PAGE_LIMIT`]) and sort field names.
    pub fn validate(&self, max_limit: u32) -> Result<(), ProblemDetails> {
        let effective_max = max_limit.clamp(1, MAX_PAGE_LIMIT);
        if self.limit == 0 || self.limit > effective_max {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("page limit {} must be in 1..={effective_max}", self.limit),
            )
            .with_status(400));
        }
        for field in &self.sort {
            if field.field.trim().is_empty() {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "sort field name must not be empty",
                )
                .with_status(400));
            }
        }
        Ok(())
    }
}

/// Continuation metadata returned alongside a page of items.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PageInfo {
    /// Cursor to request the next page, if any.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_cursor: Option<CursorToken>,
    /// Cursor to request the previous page, if supported.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub prev_cursor: Option<CursorToken>,
    /// Whether additional rows exist beyond this page.
    pub has_more: bool,
    /// Optional approximate total count (never mandatory on hot keyset paths).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub total_estimate: Option<u64>,
}

/// Generic paginated response container.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PageResponse<T> {
    /// Page items in declared sort order.
    pub items: Vec<T>,
    /// Keyset continuation metadata.
    pub page: PageInfo,
}

/// Transport-independent response metadata envelope.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EnvelopeMeta {
    /// Per-request identifier.
    pub request_id: String,
    /// End-to-end correlation identifier (`cmd_...`).
    pub correlation_id: CommandReceiptId,
    /// Optional command receipt identifier for mutating requests.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cmd_receipt_id: Option<CommandReceiptId>,
    /// Whether the outcome was replayed from an existing idempotency receipt.
    pub idempotency_replayed: bool,
    /// Active authorization policy epoch observed at evaluation time.
    pub policy_epoch: u64,
    /// Optional next continuation cursor.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_cursor: Option<CursorToken>,
}

/// Transport-independent canonical response envelope (`data + meta`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Envelope<T> {
    /// Operation payload.
    pub data: T,
    /// Deterministic metadata.
    pub meta: EnvelopeMeta,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::context::ActorKind;
    use crate::ulid::{ActorId, OrgId, SessionId, TenantId};
    use std::collections::BTreeMap;

    fn sample_ctx(org_suffix: u64, policy_epoch: u64) -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, org_suffix),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
            active_role_id: "owner".to_owned(),
            policy_epoch,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: String::new(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn scoped_cursor_roundtrips_and_rejects_cross_scope_replay() -> Result<(), ProblemDetails> {
        let ctx = sample_ctx(1, 3);
        let token = CursorToken::encode_scoped(&ctx, "row_042".to_owned())?;
        let decoded: String = token.decode_scoped(&ctx)?;
        assert_eq!(decoded, "row_042");

        let other_org = sample_ctx(2, 3);
        assert_eq!(
            token
                .decode_scoped::<String>(&other_org)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        let stale_epoch = sample_ctx(1, 4);
        assert_eq!(
            token
                .decode_scoped::<String>(&stale_epoch)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        Ok(())
    }

    #[test]
    fn page_request_enforces_bounds() {
        assert!(PageRequest::default().validate(MAX_PAGE_LIMIT).is_ok());
        assert!(
            PageRequest {
                cursor: None,
                limit: 0,
                sort: vec![],
            }
            .validate(100)
            .is_err()
        );
        assert!(
            PageRequest {
                cursor: None,
                limit: 101,
                sort: vec![],
            }
            .validate(100)
            .is_err()
        );
        assert!(CursorToken::parse("bad cursor with spaces").is_err());
    }
}
