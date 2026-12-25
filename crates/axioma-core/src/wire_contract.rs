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

/// Canonical wire casing used by baseline `packages/erp-sdk` (`4f8a044b08d4`), `aifina`
/// (`690b5348a3e2`), and `airesto` (`1fd8808ae5d5`).
pub const WIRE_CANONICAL_CASING: &str = "lowerCamelCase";

/// Owner prefixes explicitly registered to alias `PLATFORM_PROBLEM_CODES` (`axioma.<suffix>`).
pub const REGISTERED_PLATFORM_ALIAS_OWNERS: &[&str] = &["aifina"];

/// Optional top-level extension fields registered for RFC 9457 problem responses.
///
/// Verified source: `aifina/crates/aifina-api/src/wire/mod.rs:202-214` (`ResponseProblem::reason`).
pub const REGISTERED_PROBLEM_RESPONSE_EXTENSIONS: &[&str] = &["reason"];

/// Policy controlling unknown (non-alias-table) fields in versioned objects and responses.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ExtensionPolicy {
    /// Reject every field not present in the alias table (strict command / schema decode).
    RejectUnknown,
    /// Preserve only explicitly registered optional response extensions verbatim; reject all
    /// other unknown fields (such as unknown required fields).
    PreserveAllowlisted(&'static [&'static str]),
    /// Preserve every unknown optional field verbatim while still enforcing alias-conflict and
    /// version-casing rules.
    PreserveAllUnknown,
}

/// Decoded RFC 9457 [`ProblemDetails`] envelope together with preserved optional response extensions.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecodedProblemEnvelope {
    /// Canonical decoded RFC 9457 problem details.
    pub problem: ProblemDetails,
    /// Optional response extension members preserved verbatim under the active [`ExtensionPolicy`].
    pub extensions: Map<String, Value>,
}

/// Wire naming decoder profile.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum WireContractVersion {
    /// Baseline v1 wire profile (`lowerCamelCase` + RFC 9457 `type`), matching `packages/erp-sdk`
    /// `4f8a044b08d4`, `aifina` `690b5348a3e2`, and `airesto` `1fd8808ae5d5`. Kept as the rollback
    /// profile; preserves registered response extensions (`reason`).
    V1Legacy,
    /// Transitional adapter profile accepting either canonical (`lowerCamelCase`) OR alternate
    /// `snake_case` alias key (never both). Note: no confirmed `snake_case` wire producer exists
    /// in the pinned repositories; `snake_case` aliases match Rust struct field names only.
    V1Transitional,
    /// Strict canonical v2 wire profile (`lowerCamelCase` + RFC 9457 `type`). Rejects `snake_case`
    /// alias keys; preserves registered response extensions (`reason`).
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

    /// Extension policy applied to RFC 9457 problem **responses** (`specs/contracts.md:21`).
    #[must_use]
    pub const fn response_extension_policy(self) -> ExtensionPolicy {
        match self {
            Self::V1Legacy | Self::V1Transitional | Self::V2Canonical => {
                ExtensionPolicy::PreserveAllowlisted(REGISTERED_PROBLEM_RESPONSE_EXTENSIONS)
            }
        }
    }

    /// Extension policy applied to strict **commands** (`specs/contracts.md:21`).
    #[must_use]
    pub const fn command_extension_policy(self) -> ExtensionPolicy {
        match self {
            Self::V1Legacy | Self::V1Transitional | Self::V2Canonical => {
                ExtensionPolicy::RejectUnknown
            }
        }
    }
}

/// Mapping between one canonical JSON wire field name and its alternate `snake_case` alias.
///
/// Baseline `packages/erp-sdk` (`4f8a044b08d4`), `aifina` (`690b5348a3e2`), and `airesto`
/// (`1fd8808ae5d5`) already emit `canonical` (`lowerCamelCase` + RFC 9457 `type`). The `legacy`
/// `snake_case` names correspond to Rust struct field names and have no confirmed wire producer;
/// they are accepted only on [`WireContractVersion::V1Transitional`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FieldAlias {
    /// Canonical JSON wire key (`lowerCamelCase`, or RFC 9457 `type`).
    pub canonical: &'static str,
    /// Alternate `snake_case` key (equal to `canonical` when unchanged; Rust struct field name).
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

/// Decodes a borrowed JSON object according to `version`, `aliases`, and `extension_policy`,
/// returning a fresh map keyed by canonical names. Never mutates `raw` and never silently drops
/// unknown fields: every non-alias field is either preserved verbatim or rejected with
/// [`DecodeError::UnknownField`].
pub fn decode_versioned_object_with_policy(
    version: WireContractVersion,
    raw: &Value,
    aliases: &[FieldAlias],
    extension_policy: ExtensionPolicy,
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

        // Baseline v1 (`4f8a044b08d4`) and v2 both emit lowerCamelCase + RFC 9457 `type`.
        // Alternate `snake_case` alias keys are accepted only on `v1-transitional`.
        match version {
            WireContractVersion::V1Legacy | WireContractVersion::V2Canonical if has_leg => {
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

    for (key, value) in obj {
        let known = aliases
            .iter()
            .any(|a| a.canonical == key || a.legacy == key);
        if known {
            continue;
        }
        match extension_policy {
            ExtensionPolicy::RejectUnknown => {
                return Err(DecodeError::UnknownField {
                    version: ver,
                    path: format!("$.{key}"),
                });
            }
            ExtensionPolicy::PreserveAllowlisted(allowed) => {
                if allowed.contains(&key.as_str()) {
                    out.insert(key.clone(), value.clone());
                } else {
                    return Err(DecodeError::UnknownField {
                        version: ver,
                        path: format!("$.{key}"),
                    });
                }
            }
            ExtensionPolicy::PreserveAllUnknown => {
                out.insert(key.clone(), value.clone());
            }
        }
    }

    for alias in aliases {
        if alias.required && !out.contains_key(alias.canonical) {
            return Err(DecodeError::MissingRequiredField {
                version: ver,
                path: format!("$.{}", alias.canonical),
            });
        }
    }

    Ok(out)
}

/// Decodes a borrowed JSON object according to `version` and `aliases`, returning a fresh
/// map keyed by canonical names. Never mutates `raw`.
///
/// When `allow_optional_unknown` is `true`, unknown optional fields are preserved verbatim in the
/// returned map (`ExtensionPolicy::PreserveAllUnknown`); when `false`, they are rejected with
/// [`DecodeError::UnknownField`] (`ExtensionPolicy::RejectUnknown`).
pub fn decode_versioned_object(
    version: WireContractVersion,
    raw: &Value,
    aliases: &[FieldAlias],
    allow_optional_unknown: bool,
) -> Result<Map<String, Value>, DecodeError> {
    let policy = if allow_optional_unknown {
        ExtensionPolicy::PreserveAllUnknown
    } else {
        ExtensionPolicy::RejectUnknown
    };
    decode_versioned_object_with_policy(version, raw, aliases, policy)
}

/// Decodes a borrowed RFC 9457 problem response under `version` and an explicit
/// [`ExtensionPolicy`], returning both canonical [`ProblemDetails`] and any preserved optional
/// extension members without mutating `raw` or silently dropping fields.
pub fn decode_problem_response_with_policy(
    version: WireContractVersion,
    raw: &Value,
    extension_policy: ExtensionPolicy,
) -> Result<DecodedProblemEnvelope, ProblemDetails> {
    let normalized =
        decode_versioned_object_with_policy(version, raw, PROBLEM_WIRE_ALIASES, extension_policy)
            .map_err(DecodeError::into_problem)?;

    let mut core = Map::new();
    let mut extensions = Map::new();
    for (key, value) in normalized {
        let is_core = PROBLEM_WIRE_ALIASES.iter().any(|a| a.canonical == key);
        if is_core {
            core.insert(key, value);
        } else {
            extensions.insert(key, value);
        }
    }

    let problem: ProblemDetails = serde_json::from_value(Value::Object(core)).map_err(|err| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("contract {}: invalid field value: {err}", version.as_str()),
        )
        .with_status(422)
    })?;

    Ok(DecodedProblemEnvelope {
        problem,
        extensions,
    })
}

/// Decodes a borrowed RFC 9457 problem response using `version.response_extension_policy()`,
/// preserving registered optional response extensions (such as Aifina's `reason`) verbatim while
/// rejecting unknown unregistered fields and conflicting aliases.
pub fn decode_problem_response(
    version: WireContractVersion,
    raw: &Value,
) -> Result<DecodedProblemEnvelope, ProblemDetails> {
    decode_problem_response_with_policy(version, raw, version.response_extension_policy())
}

/// Strictly decodes a borrowed RFC 9457 [`ProblemDetails`] object with zero unknown fields
/// (`ExtensionPolicy::RejectUnknown`). For responses that may carry optional extensions (such as
/// Aifina's `reason`), use [`decode_problem_response`] or [`decode_problem_response_with_policy`].
pub fn decode_problem_envelope(
    version: WireContractVersion,
    raw: &Value,
) -> Result<ProblemDetails, ProblemDetails> {
    decode_problem_response_with_policy(version, raw, ExtensionPolicy::RejectUnknown)
        .map(|envelope| envelope.problem)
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
    fn rollback_v1_legacy_reads_actual_baseline_camel_case_and_rejects_unconfirmed_snake_case() {
        let baseline_problem = ProblemDetails::from_code("axioma.auth.permission_denied", "denied")
            .with_correlation_id("cmd_01J00000000000000000000001");
        // Real wire payload produced by baseline `axioma-core` (`4f8a044b08d4`).
        let baseline_wire = serde_json::to_value(&baseline_problem).expect("serialize baseline");
        assert!(baseline_wire.get("type").is_some());
        assert!(baseline_wire.get("ownerActionRequired").is_some());
        assert!(baseline_wire.get("sameKey").is_some());
        assert!(baseline_wire.get("correlationId").is_some());
        assert!(baseline_wire.get("problem_type").is_none());

        // Compare against the existing baseline serde reader directly.
        let baseline_reader: ProblemDetails =
            serde_json::from_value(baseline_wire.clone()).expect("baseline serde reader");
        assert_eq!(baseline_reader, baseline_problem);

        let rollback_decoded =
            decode_problem_response(WireContractVersion::V1Legacy, &baseline_wire)
                .expect("v1-legacy rollback profile must read actual baseline camelCase payload");
        assert_eq!(rollback_decoded.problem, baseline_reader);
        assert!(rollback_decoded.extensions.is_empty());

        let v2_decoded = decode_problem_response(WireContractVersion::V2Canonical, &baseline_wire)
            .expect("v2-canonical must read actual baseline camelCase payload");
        assert_eq!(v2_decoded.problem, baseline_reader);

        // Unconfirmed snake_case dialect has no producer in pinned repos and is rejected on
        // both strict profiles (`v1-legacy` and `v2-canonical`), while transitional accepts it.
        let snake_alias = legacy_problem_json();
        let err_v1 = decode_problem_envelope(WireContractVersion::V1Legacy, &snake_alias)
            .expect_err("v1-legacy must reject unconfirmed snake_case alias");
        assert_eq!(err_v1.status, 422);
        assert!(err_v1.detail.contains("v1-legacy"));
        assert!(err_v1.detail.contains("$.problem_type"));

        let err_v2 = decode_problem_envelope(WireContractVersion::V2Canonical, &snake_alias)
            .expect_err("v2-canonical must reject snake_case alias");
        assert_eq!(err_v2.status, 422);
        assert!(err_v2.detail.contains("v2-canonical"));
        assert!(err_v2.detail.contains("$.problem_type"));

        let transitional_from_snake =
            decode_problem_envelope(WireContractVersion::V1Transitional, &snake_alias)
                .expect("v1-transitional accepts alternate snake_case alias alone");
        let canonical_reader: ProblemDetails =
            serde_json::from_value(canonical_problem_json()).expect("baseline serde reader");
        assert_eq!(transitional_from_snake, canonical_reader);

        // Conflict on rollback profile also fails clearly with both paths and preserves source.
        let mut mixed = baseline_wire.clone();
        mixed.as_object_mut().expect("object").insert(
            "correlation_id".to_owned(),
            json!("cmd_01J00000000000000000000002"),
        );
        let snapshot = mixed.clone();
        let conflict = decode_problem_response(WireContractVersion::V1Legacy, &mixed)
            .expect_err("v1-legacy must reject mixed aliases");
        assert_eq!(conflict.status, 422);
        assert!(conflict.detail.contains("v1-legacy"));
        assert!(conflict.detail.contains("$.correlationId"));
        assert!(conflict.detail.contains("$.correlation_id"));
        assert_eq!(mixed, snapshot);
    }

    #[test]
    fn response_extensions_are_preserved_across_decode_and_retry_without_silent_drop() {
        // Real Aifina ResponseProblem extension (`aifina/crates/aifina-api/src/wire/mod.rs:202-214`).
        let mut with_reason = canonical_problem_json();
        with_reason
            .as_object_mut()
            .expect("object")
            .insert("reason".to_owned(), json!("finbridge_quarantine_non_empty"));
        let expected_problem =
            decode_problem_envelope(WireContractVersion::V2Canonical, &canonical_problem_json())
                .expect("baseline canonical");

        for version in [
            WireContractVersion::V1Legacy,
            WireContractVersion::V1Transitional,
            WireContractVersion::V2Canonical,
        ] {
            let first = decode_problem_response(version, &with_reason)
                .expect("registered reason extension preserved");
            let retry = decode_problem_response(version, &with_reason)
                .expect("retry preserves registered reason extension");
            assert_eq!(first, retry);
            assert_eq!(first.problem, expected_problem);
            assert_eq!(
                first.extensions.get("reason"),
                Some(&json!("finbridge_quarantine_non_empty"))
            );
        }

        // Unregistered field stays rejected under default response policy and strict mode.
        let mut with_unknown = canonical_problem_json();
        with_unknown
            .as_object_mut()
            .expect("object")
            .insert("unexpectedRequired".to_owned(), json!("x"));
        let err = decode_problem_response(WireContractVersion::V1Transitional, &with_unknown)
            .expect_err("unregistered field rejected under allowlist policy");
        assert_eq!(err.status, 422);
        assert!(err.detail.contains("v1-transitional"));
        assert!(err.detail.contains("$.unexpectedRequired"));

        // `allow_optional_unknown = true` preserves arbitrary extension verbatim (no silent drop).
        let mut with_custom_ext = canonical_problem_json();
        let ext_val = json!({"source": "partner", "ticket": 42});
        with_custom_ext
            .as_object_mut()
            .expect("object")
            .insert("extension".to_owned(), ext_val.clone());
        let snapshot = with_custom_ext.clone();

        let normalized = decode_versioned_object(
            WireContractVersion::V1Transitional,
            &with_custom_ext,
            PROBLEM_WIRE_ALIASES,
            true,
        )
        .expect("allow_optional_unknown preserves custom extension");
        assert_eq!(normalized.get("extension"), Some(&ext_val));

        let env_first = decode_problem_response_with_policy(
            WireContractVersion::V1Transitional,
            &with_custom_ext,
            ExtensionPolicy::PreserveAllUnknown,
        )
        .expect("PreserveAllUnknown preserves extension");
        let env_retry = decode_problem_response_with_policy(
            WireContractVersion::V1Transitional,
            &with_custom_ext,
            ExtensionPolicy::PreserveAllUnknown,
        )
        .expect("retry preserves extension");
        assert_eq!(env_first, env_retry);
        assert_eq!(env_first.problem, expected_problem);
        assert_eq!(env_first.extensions.get("extension"), Some(&ext_val));
        assert_eq!(with_custom_ext, snapshot);

        // Alias conflicts are still rejected even when extensions are allowed.
        let mut ext_and_conflict = with_custom_ext.clone();
        ext_and_conflict.as_object_mut().expect("object").insert(
            "correlation_id".to_owned(),
            json!("cmd_01J00000000000000000000002"),
        );
        let conflict_err = decode_problem_response_with_policy(
            WireContractVersion::V1Transitional,
            &ext_and_conflict,
            ExtensionPolicy::PreserveAllUnknown,
        )
        .expect_err("conflict still rejected under PreserveAllUnknown");
        assert_eq!(conflict_err.status, 422);
        assert!(conflict_err.detail.contains("$.correlationId"));
        assert!(conflict_err.detail.contains("$.correlation_id"));

        // Strict `decode_problem_envelope` still refuses unknown fields instead of dropping them.
        let strict_err = decode_problem_envelope(WireContractVersion::V1Transitional, &with_reason)
            .expect_err("strict envelope decoder rejects non-ProblemDetails field");
        assert_eq!(strict_err.status, 422);
        assert!(strict_err.detail.contains("$.reason"));
    }

    #[test]
    fn h7_transitional_preserves_reason_when_normalizing_snake_case_alias() {
        let mut snake_with_reason = legacy_problem_json();
        snake_with_reason
            .as_object_mut()
            .expect("object")
            .insert("reason".to_owned(), json!("finbridge_quarantine_non_empty"));
        let decoded =
            decode_problem_response(WireContractVersion::V1Transitional, &snake_with_reason)
                .expect("transitional normalizes snake_case and preserves reason");
        assert_eq!(decoded.problem.code, "axioma.auth.permission_denied");
        assert_eq!(
            decoded.extensions.get("reason"),
            Some(&json!("finbridge_quarantine_non_empty"))
        );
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
        assert_eq!(doc["wireCasing"], json!(WIRE_CANONICAL_CASING));
        assert_eq!(doc["defaultRollbackProfile"], json!("v1-legacy"));
        assert_eq!(
            doc["registeredPlatformAliasOwners"],
            json!(REGISTERED_PLATFORM_ALIAS_OWNERS)
        );
        assert_eq!(
            doc["extensionPolicy"]["registeredProblemResponseExtensions"],
            json!(REGISTERED_PROBLEM_RESPONSE_EXTENSIONS)
        );
        for version in [
            WireContractVersion::V1Legacy,
            WireContractVersion::V1Transitional,
            WireContractVersion::V2Canonical,
        ] {
            let profile_policy = &doc["extensionPolicy"]["profiles"][version.as_str()];
            assert_eq!(
                profile_policy["problemResponse"],
                json!("preserve_allowlisted")
            );
            assert_eq!(profile_policy["command"], json!("reject_unknown"));
        }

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
