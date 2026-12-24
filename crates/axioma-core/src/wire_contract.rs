//! Versioned wire field naming contract, conflict-rejecting adapter decoder, and
//! strict owner-scoped RFC 9457 error resolver.

use serde_json::{Map, Value};
use thiserror::Error;

use crate::problem::{
    PLATFORM_PROBLEM_CODES, ProblemDetails, ProblemKind, ProblemViolation,
    lookup_extra_catalog_exact,
};
use crate::ulid::CommandReceiptId;

/// Version of the SDK wire field and error naming contract (`contracts/naming/wire-naming-contract-v2.json`).
pub const WIRE_CONTRACT_VERSION: &str = "2.0.0";

/// Owner prefixes explicitly registered to alias `PLATFORM_PROBLEM_CODES` (`axioma.<suffix>`).
pub const REGISTERED_PLATFORM_ALIAS_OWNERS: &[&str] = &["aifina"];

/// Wire naming decoder profile.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum WireContractVersion {
    /// Strict legacy snake_case wire profile (kept for rollback / pre-migration readers).
    V1Legacy,
    /// Transitional adapter profile accepting either canonical OR legacy key, never both.
    V1Transitional,
    /// Strict canonical camelCase wire profile (RFC 8785 / SDK v2).
    V2Canonical,
}

impl WireContractVersion {
    /// Stable profile label emitted in diagnostics and contract artifacts.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::V1Legacy => "v1-legacy",
            Self::V1Transitional => "v1-transitional",
            Self::V2Canonical => "v2-canonical",
        }
    }
}

/// Mapping between one canonical JSON wire field name and its legacy wire name.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FieldAlias {
    /// Canonical JSON wire key (`camelCase`, or RFC 9457 `type`).
    pub canonical: &'static str,
    /// Legacy JSON wire key (`snake_case`, equal to `canonical` when unchanged).
    pub legacy: &'static str,
    /// Whether the field is required in the target struct.
    pub required: bool,
}

/// Wire alias table for [`ProblemDetails`].
pub const PROBLEM_WIRE_ALIASES: &[FieldAlias] = &[
    FieldAlias {
        canonical: "type",
        legacy: "problem_type",
        required: true,
    },
    FieldAlias {
        canonical: "title",
        legacy: "title",
        required: true,
    },
    FieldAlias {
        canonical: "status",
        legacy: "status",
        required: true,
    },
    FieldAlias {
        canonical: "detail",
        legacy: "detail",
        required: true,
    },
    FieldAlias {
        canonical: "instance",
        legacy: "instance",
        required: false,
    },
    FieldAlias {
        canonical: "code",
        legacy: "code",
        required: true,
    },
    FieldAlias {
        canonical: "category",
        legacy: "category",
        required: true,
    },
    FieldAlias {
        canonical: "retryable",
        legacy: "retryable",
        required: true,
    },
    FieldAlias {
        canonical: "ownerActionRequired",
        legacy: "owner_action_required",
        required: true,
    },
    FieldAlias {
        canonical: "hint",
        legacy: "hint",
        required: false,
    },
    FieldAlias {
        canonical: "sameKey",
        legacy: "same_key",
        required: true,
    },
    FieldAlias {
        canonical: "correlationId",
        legacy: "correlation_id",
        required: false,
    },
    FieldAlias {
        canonical: "decisionRef",
        legacy: "decision_ref",
        required: false,
    },
    FieldAlias {
        canonical: "violations",
        legacy: "violations",
        required: false,
    },
];

/// Wire alias table for [`crate::TenantCtx`] identity/correlation fields.
pub const CONTEXT_WIRE_ALIASES: &[FieldAlias] = &[
    FieldAlias {
        canonical: "tenantId",
        legacy: "tenant_id",
        required: true,
    },
    FieldAlias {
        canonical: "orgId",
        legacy: "org_id",
        required: true,
    },
    FieldAlias {
        canonical: "actorId",
        legacy: "actor_id",
        required: true,
    },
    FieldAlias {
        canonical: "correlationId",
        legacy: "correlation_id",
        required: true,
    },
];

/// Wire alias table for REST `ResponseMeta` envelope fields (`axioma-api/src/wire.rs`).
pub const RESPONSE_META_WIRE_ALIASES: &[FieldAlias] = &[
    FieldAlias {
        canonical: "requestId",
        legacy: "request_id",
        required: true,
    },
    FieldAlias {
        canonical: "cmdReceiptId",
        legacy: "cmd_receipt_id",
        required: false,
    },
    FieldAlias {
        canonical: "idempotencyReplayed",
        legacy: "idempotency_replayed",
        required: true,
    },
    FieldAlias {
        canonical: "policyEpoch",
        legacy: "policy_epoch",
        required: true,
    },
    FieldAlias {
        canonical: "nextCursor",
        legacy: "next_cursor",
        required: false,
    },
];

/// Structured failure emitted by [`decode_versioned_object`] without mutating the source value.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum DecodeError {
    /// Root JSON value was not an object.
    #[error("contract {version}: expected JSON object at $: {message}")]
    InvalidRoot {
        /// Active contract profile.
        version: &'static str,
        /// Reason.
        message: String,
    },
    /// Both canonical and legacy names for the same field appeared in one object.
    #[error(
        "contract {version}: conflicting field aliases {path_canonical} and {path_legacy}; supply only one name"
    )]
    ConflictingAliases {
        /// Active contract profile.
        version: &'static str,
        /// JSON path of canonical key.
        path_canonical: String,
        /// JSON path of legacy key.
        path_legacy: String,
    },
    /// A key belonging to another contract profile was supplied.
    #[error("contract {version}: field {path} uses wrong naming; expected {expected}")]
    WrongNamingForVersion {
        /// Active contract profile.
        version: &'static str,
        /// JSON path of offending key.
        path: String,
        /// Expected key name for this version.
        expected: &'static str,
    },
    /// An unknown field was supplied on a strict contract profile.
    #[error("contract {version}: unknown field {path}")]
    UnknownField {
        /// Active contract profile.
        version: &'static str,
        /// JSON path of unknown key.
        path: String,
    },
    /// A required field was absent.
    #[error("contract {version}: missing required field {path}")]
    MissingRequiredField {
        /// Active contract profile.
        version: &'static str,
        /// JSON path of missing key.
        path: String,
    },
}

impl DecodeError {
    /// Converts this contract decode error into an RFC 9457 [`ProblemDetails`] with status `422`.
    #[must_use]
    pub fn into_problem(self) -> ProblemDetails {
        let violations = match &self {
            Self::ConflictingAliases {
                version,
                path_canonical,
                path_legacy,
            } => vec![
                ProblemViolation {
                    field: path_canonical.clone(),
                    code: "conflicting_field_alias".to_owned(),
                    message: format!("contract {version}: conflicts with {path_legacy}"),
                },
                ProblemViolation {
                    field: path_legacy.clone(),
                    code: "conflicting_field_alias".to_owned(),
                    message: format!("contract {version}: conflicts with {path_canonical}"),
                },
            ],
            Self::WrongNamingForVersion {
                version,
                path,
                expected,
            } => vec![ProblemViolation {
                field: path.clone(),
                code: "wrong_naming_for_version".to_owned(),
                message: format!("contract {version}: expected {expected}"),
            }],
            Self::UnknownField { version, path } => vec![ProblemViolation {
                field: path.clone(),
                code: "unknown_field".to_owned(),
                message: format!("contract {version}: field is not registered"),
            }],
            Self::MissingRequiredField { version, path } => vec![ProblemViolation {
                field: path.clone(),
                code: "missing_required_field".to_owned(),
                message: format!("contract {version}: required field missing"),
            }],
            Self::InvalidRoot { version, message } => vec![ProblemViolation {
                field: "$".to_owned(),
                code: "invalid_root".to_owned(),
                message: format!("contract {version}: {message}"),
            }],
        };
        let detail = self.to_string();
        ProblemDetails::from_code("axioma.validation.invalid_payload", detail)
            .with_status(422)
            .with_hint(format!(
                "Contract {WIRE_CONTRACT_VERSION}: send one naming variant per field matching the selected profile; keep the original input unchanged."
            ))
            .with_violations(violations)
    }
}

/// Decodes a borrowed JSON object according to `version` and `aliases`, returning a fresh
/// map keyed by canonical names. Never mutates `raw`.
pub fn decode_versioned_object(
    version: WireContractVersion,
    raw: &Value,
    aliases: &[FieldAlias],
    allow_optional_unknown: bool,
) -> Result<Map<String, Value>, DecodeError> {
    let ver = version.as_str();
    let Some(obj) = raw.as_object() else {
        return Err(DecodeError::InvalidRoot {
            version: ver,
            message: "value is not an object".to_owned(),
        });
    };

    let mut out = Map::new();
    for alias in aliases {
        let distinct = alias.canonical != alias.legacy;
        let has_can = obj.contains_key(alias.canonical);
        let has_leg = distinct && obj.contains_key(alias.legacy);

        if has_can && has_leg {
            return Err(DecodeError::ConflictingAliases {
                version: ver,
                path_canonical: format!("$.{}", alias.canonical),
                path_legacy: format!("$.{}", alias.legacy),
            });
        }

        match version {
            WireContractVersion::V1Legacy if has_can && distinct => {
                return Err(DecodeError::WrongNamingForVersion {
                    version: ver,
                    path: format!("$.{}", alias.canonical),
                    expected: alias.legacy,
                });
            }
            WireContractVersion::V2Canonical if has_leg => {
                return Err(DecodeError::WrongNamingForVersion {
                    version: ver,
                    path: format!("$.{}", alias.legacy),
                    expected: alias.canonical,
                });
            }
            _ => {}
        }

        let source_key = if has_leg {
            alias.legacy
        } else if has_can {
            alias.canonical
        } else {
            continue;
        };
        out.insert(alias.canonical.to_owned(), obj[source_key].clone());
    }

    if !allow_optional_unknown {
        for key in obj.keys() {
            let known = aliases
                .iter()
                .any(|a| a.canonical == key || a.legacy == key);
            if !known {
                return Err(DecodeError::UnknownField {
                    version: ver,
                    path: format!("$.{key}"),
                });
            }
        }
    }

    for alias in aliases {
        if alias.required && !out.contains_key(alias.canonical) {
            let expected_key = match version {
                WireContractVersion::V1Legacy => alias.legacy,
                WireContractVersion::V1Transitional | WireContractVersion::V2Canonical => {
                    alias.canonical
                }
            };
            return Err(DecodeError::MissingRequiredField {
                version: ver,
                path: format!("$.{expected_key}"),
            });
        }
    }

    Ok(out)
}

/// Decodes a borrowed RFC 9457 [`ProblemDetails`] JSON object under `version`.
/// Rejects conflicting aliases, wrong-version naming, and unknown fields without mutating `raw`.
pub fn decode_problem_envelope(
    version: WireContractVersion,
    raw: &Value,
) -> Result<ProblemDetails, ProblemDetails> {
    let normalized = decode_versioned_object(version, raw, PROBLEM_WIRE_ALIASES, false)
        .map_err(DecodeError::into_problem)?;
    serde_json::from_value(Value::Object(normalized)).map_err(|err| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("contract {}: invalid field value: {err}", version.as_str()),
        )
        .with_status(422)
    })
}

/// Resolves an error code strictly: exact match in registered product catalogs or
/// [`PLATFORM_PROBLEM_CODES`], or suffix alias **only** when the owner prefix is listed in
/// `registered_alias_owners`. Unknown owners keep their original `code` with zero prefix
/// rewriting and always receive a non-empty `correlationId` ticket reference.
#[must_use]
pub fn resolve_problem_for_owner(
    code: &str,
    detail: impl Into<String>,
    registered_alias_owners: &[&str],
    correlation_id: Option<&str>,
) -> ProblemDetails {
    let ticket = correlation_id
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| CommandReceiptId::generate().to_string());

    if let Some(spec) = lookup_extra_catalog_exact(code)
        .or_else(|| PLATFORM_PROBLEM_CODES.iter().find(|spec| spec.code == code))
    {
        return ProblemDetails::from_spec(spec, detail).with_correlation_id(ticket);
    }

    if let Some((owner, suffix)) = code.split_once('.')
        && registered_alias_owners.contains(&owner)
        && let Some(spec) = PLATFORM_PROBLEM_CODES
            .iter()
            .find(|spec| spec.code.strip_prefix("axioma.") == Some(suffix))
    {
        let mut pd = ProblemDetails::from_spec(spec, detail).with_correlation_id(ticket);
        pd.code = code.to_owned();
        return pd;
    }

    ProblemDetails {
        problem_type: format!("urn:axioma:problem:unknown:{}", code.replace('.', ":")),
        title: "Unregistered Problem Code".to_owned(),
        status: 500,
        detail: detail.into(),
        instance: None,
        code: code.to_owned(),
        category: ProblemKind::InfraFailure.as_category().to_owned(),
        retryable: false,
        owner_action_required: false,
        hint: Some(
            "Unregistered problem owner; prefix was NOT rewritten. Provide correlationId to support."
                .to_owned(),
        ),
        same_key: false,
        correlation_id: Some(ticket),
        decision_ref: None,
        violations: Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn legacy_problem_json() -> Value {
        json!({
            "problem_type": "urn:axioma:problem:auth:permission-denied",
            "title": "Permission Denied by PDP",
            "status": 403,
            "detail": "denied",
            "code": "axioma.auth.permission_denied",
            "category": "permission_failure",
            "retryable": false,
            "owner_action_required": false,
            "same_key": false,
            "correlation_id": "cmd_01J00000000000000000000001"
        })
    }

    fn canonical_problem_json() -> Value {
        json!({
            "type": "urn:axioma:problem:auth:permission-denied",
            "title": "Permission Denied by PDP",
            "status": 403,
            "detail": "denied",
            "code": "axioma.auth.permission_denied",
            "category": "permission_failure",
            "retryable": false,
            "ownerActionRequired": false,
            "sameKey": false,
            "correlationId": "cmd_01J00000000000000000000001"
        })
    }

    #[test]
    fn h7_transitional_accepts_legacy_or_canonical_and_rejects_conflict_without_mutation() {
        let legacy = legacy_problem_json();
        let canonical = canonical_problem_json();

        let from_legacy = decode_problem_envelope(WireContractVersion::V1Transitional, &legacy)
            .expect("transitional accepts legacy-only payload");
        let from_can = decode_problem_envelope(WireContractVersion::V1Transitional, &canonical)
            .expect("transitional accepts canonical-only payload");
        assert_eq!(from_legacy, from_can);

        let mut mixed = legacy.clone();
        mixed.as_object_mut().expect("object").insert(
            "correlationId".to_owned(),
            json!("cmd_01J00000000000000000000002"),
        );
        let snapshot = mixed.clone();

        let err = decode_problem_envelope(WireContractVersion::V1Transitional, &mixed)
            .expect_err("mixed aliases must fail");
        assert_eq!(err.status, 422);
        assert!(err.detail.contains("v1-transitional"));
        assert!(err.detail.contains("$.correlationId"));
        assert!(err.detail.contains("$.correlation_id"));
        assert_eq!(err.violations.len(), 2);
        assert_eq!(mixed, snapshot, "source document must stay unchanged");

        // Retry with clean single-variant input succeeds identically.
        let retry = decode_problem_envelope(WireContractVersion::V1Transitional, &canonical)
            .expect("clean retry succeeds");
        assert_eq!(retry, from_legacy);
    }

    #[test]
    fn h7_unknown_required_field_rejected_with_path_and_version() {
        let mut payload = canonical_problem_json();
        payload
            .as_object_mut()
            .expect("object")
            .insert("unexpectedRequired".to_owned(), json!("x"));
        let snapshot = payload.clone();

        let err = decode_problem_envelope(WireContractVersion::V1Transitional, &payload)
            .expect_err("unknown field must fail");
        assert_eq!(err.status, 422);
        assert!(err.detail.contains("v1-transitional"));
        assert!(err.detail.contains("$.unexpectedRequired"));
        assert_eq!(err.violations[0].field, "$.unexpectedRequired");
        assert_eq!(payload, snapshot, "source document must stay unchanged");
    }

    #[test]
    fn rollback_v1_legacy_keeps_reading_legacy_and_rejects_v2_names() {
        let legacy = legacy_problem_json();
        let canonical = canonical_problem_json();

        assert!(decode_problem_envelope(WireContractVersion::V1Legacy, &legacy).is_ok());
        let err = decode_problem_envelope(WireContractVersion::V1Legacy, &canonical)
            .expect_err("v1-legacy must reject camelCase-only payload");
        assert!(err.detail.contains("v1-legacy"));
        assert!(err.detail.contains("$.type"));

        assert!(decode_problem_envelope(WireContractVersion::V2Canonical, &canonical).is_ok());
        let err_v2 = decode_problem_envelope(WireContractVersion::V2Canonical, &legacy)
            .expect_err("v2-canonical must reject snake_case payload");
        assert!(err_v2.detail.contains("v2-canonical"));
        assert!(err_v2.detail.contains("$.problem_type"));
    }

    #[test]
    fn h7_unknown_owner_preserves_code_without_prefix_rewrite_and_returns_ticket() {
        let registered = resolve_problem_for_owner(
            "aifina.auth.permission_denied",
            "denied",
            REGISTERED_PLATFORM_ALIAS_OWNERS,
            Some("cmd_01J00000000000000000000009"),
        );
        assert_eq!(registered.status, 403);
        assert_eq!(registered.code, "aifina.auth.permission_denied");
        assert_eq!(
            registered.problem_type,
            "urn:axioma:problem:auth:permission-denied"
        );
        assert_eq!(
            registered.correlation_id.as_deref(),
            Some("cmd_01J00000000000000000000009")
        );

        let unknown = resolve_problem_for_owner(
            "unknown_owner.auth.permission_denied",
            "vendor failure",
            REGISTERED_PLATFORM_ALIAS_OWNERS,
            None,
        );
        assert_eq!(unknown.status, 500);
        assert_eq!(unknown.code, "unknown_owner.auth.permission_denied");
        assert_eq!(
            unknown.problem_type,
            "urn:axioma:problem:unknown:unknown_owner:auth:permission_denied"
        );
        assert!(!unknown.retryable);
        assert!(!unknown.same_key);
        let ticket = unknown
            .correlation_id
            .as_deref()
            .expect("ticket correlationId required");
        assert!(ticket.starts_with("cmd_"), "ticket must be cmd_ ULID");
    }

    #[test]
    fn contract_json_matches_rust_wire_aliases_and_version() {
        let path = format!(
            "{}/../../contracts/naming/wire-naming-contract-v2.json",
            env!("CARGO_MANIFEST_DIR")
        );
        let text = std::fs::read_to_string(&path).expect("read naming contract JSON");
        let doc: Value = serde_json::from_str(&text).expect("parse naming contract JSON");

        assert_eq!(doc["contractVersion"], json!(WIRE_CONTRACT_VERSION));
        assert_eq!(
            doc["registeredPlatformAliasOwners"],
            json!(REGISTERED_PLATFORM_ALIAS_OWNERS)
        );

        for (section, table) in [
            ("ProblemDetails", PROBLEM_WIRE_ALIASES),
            ("TenantCtx", CONTEXT_WIRE_ALIASES),
            ("ResponseMeta", RESPONSE_META_WIRE_ALIASES),
        ] {
            let arr = doc["fieldMappings"][section]
                .as_array()
                .expect("fieldMappings array");
            assert_eq!(arr.len(), table.len(), "count mismatch in {section}");
            for (entry, rust) in arr.iter().zip(table.iter()) {
                assert_eq!(entry["canonical"], json!(rust.canonical));
                assert_eq!(entry["legacy"], json!(rust.legacy));
                assert_eq!(entry["required"], json!(rust.required));
            }
        }
    }
}
