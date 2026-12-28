//! Single-signer `AxlicIssuerService` compiling Plane C `SignedSnapshot` (`entitlement.snapshot.v1`)
//! from `Tariffler` with Plane A and Plane B into a canonical RFC 8785 JCS + `PureEdDSA Ed25519`
//! `.axlic` (`v1` / `v1.1`) envelope (`Tariffler` never signs `.axlic` directly).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::Mutex;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64_STANDARD;
use ed25519_dalek::{Signature, Signer as _, SigningKey};
use erp_sdk_core::{
    LexicalJsonError, ProblemDetails, canonicalize_jcs_bytes, canonicalize_jcs_string,
    scan_json_strict,
};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error as _};
use serde_json::{Map, Value, json};
use sha2::{Digest as _, Sha256};

use crate::envelope_codec::{
    AXLIC_PAYLOAD_SCHEMA_V1, AXLIC_PAYLOAD_SCHEMA_V1_1, AxiomaEntitlementEnvelopeV1,
    AxlicVerifyOptions, EnvelopePayloadV1, FundingMode, HwBindingV1, InstanceContour, LeaseMode,
    PlaneAInstanceV1, PlaneBRegcontentV1, PlaneCQuotasV1, PlaneCTarifflerV1, TksSubmissionProvider,
    TrustedKeyRing, VerifiedAxlicEnvelope, parse_and_verify_axlic_with_options,
    parse_iso_utc_epoch_secs,
};

const SNAPSHOT_WIRE_SCHEMA_V1: &str = "entitlement.snapshot.v1";
const MAX_SAFE_JCS_INT: u64 = 9_007_199_254_740_991;

const CLOSED_ROOT_KEYS: &[&str] = &["tarifflerKeyId", "payload", "signatureEd25519"];
const CLOSED_PAYLOAD_REQUIRED: &[&str] = &[
    "schema",
    "accountId",
    "assignmentRevisionId",
    "policyEpoch",
    "fundingMode",
    "activeSlots",
    "quotas",
];
const CLOSED_PAYLOAD_OPTIONAL: &[&str] =
    &["productCode", "slotPaidThrough", "airgapLocalAiEd25519Pub"];
const CLOSED_QUOTAS_REQUIRED: &[&str] = &[
    "maxActiveOrgs",
    "maxConcurrentSeats",
    "maxStorageBytes",
    "monthlyAiCreditsMinor",
];
const CLOSED_QUOTAS_OPTIONAL: &[&str] = &["productLimits"];

const EXTENDED_ROOT_KEYS: &[&str] = &[
    "schema",
    "algorithm",
    "canonicalization",
    "key_id",
    "canonical_json",
    "signature",
    "policy_content_sha256",
    "merkle_root",
    "merkle_proofs",
    "payload",
];
const EXTENDED_PAYLOAD_REQUIRED: &[&str] = &[
    "schema",
    "space_id",
    "subject",
    "assignment_revision_id",
    "policy_epoch",
    "funding_mode",
    "active_slots",
    "issued_at",
    "expires_at",
    "features",
    "quotas",
    "policy_content_sha256",
];
const EXTENDED_PAYLOAD_OPTIONAL: &[&str] = &[
    "paid_through_period",
    "slot_paid_through",
    "metadata",
    "product_code",
    "edition",
    "scope_key",
    "scope_attrs",
    "airgap_local_ai_ed25519_pub",
];
const EXTENDED_SUBJECT_KEYS: &[&str] = &["external_id", "namespace", "type"];
const EXTENDED_MIRRORED_METADATA_FIELDS: &[&str] =
    &["product_code", "edition", "scope_key", "scope_attrs"];

/// Explicit wire profile selector for Plane C `Tariffler` signed entitlement snapshots (`S03a`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TarifflerSnapshotProfile {
    /// Closed `Paritone` v1 camelCase envelope (`spec/v1/entitlement-snapshot.v1.json`).
    ParitoneClosedV1,
    /// Extended `Tariffler` PHP snake_case commercial envelope.
    TarifflerPhpExtendedV1,
}

impl TarifflerSnapshotProfile {
    /// Canonical specification profile identifier.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::ParitoneClosedV1 => "paritone_closed_v1",
            Self::TarifflerPhpExtendedV1 => "tariffler_php_extended_v1",
        }
    }
}

#[derive(Debug, Clone)]
struct WireSignedPayload {
    profile: TarifflerSnapshotProfile,
    raw_bytes: Option<String>,
    raw_sha256: Option<String>,
    raw_value: Value,
    declared_canonical_json: Option<String>,
    space_id: Option<String>,
    issued_at: Option<String>,
    expires_at: Option<String>,
    paid_through_period: Option<String>,
    baseline_payload: Box<TarifflerSnapshotPayloadV1>,
}

/// Signed Plane C payload exported by `Tariffler` (`entitlement.snapshot.v1`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TarifflerSnapshotPayloadV1 {
    /// Must equal `"entitlement.snapshot.v1"`.
    pub schema: String,
    /// Optional product code (`"axioma"`, etc.) propagated into `.axlic` v1.1 `payload.productCode`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub product_code: Option<String>,
    /// Optional product-defined edition identifier.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub edition: Option<String>,
    /// Account ULID (`ten_...` / `acc_...`, or `subject.external_id` in Tariffler `snake_case`).
    pub account_id: String,
    /// Revision ID (`trf_rev_...`).
    pub assignment_revision_id: String,
    /// Monotonic commercial policy epoch (`tarifflerPolicyEpoch`).
    pub policy_epoch: i64,
    /// Funding mode.
    pub funding_mode: FundingMode,
    /// Active slots.
    pub active_slots: BTreeSet<String>,
    /// Optional per-slot `YYYY-MM` horizons.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub slot_paid_through: Option<BTreeMap<String, String>>,
    /// Optional Air-Gap local AI Ed25519 verifying key in Base64.
    pub airgap_local_ai_ed25519_pub: Option<String>,
    /// Quotas.
    pub quotas: PlaneCQuotasV1,
    /// Optional sub-account operational unit scope key (e.g. venue/store/unit ref).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope_key: Option<String>,
    /// Optional scope attributes qualifying `scope_key`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope_attrs: Option<BTreeMap<String, String>>,
}

/// Service-signed Plane C snapshot produced by `Tariffler` (`SignedSnapshotExporter`).
///
/// Accepts BOTH canonical Rust `camelCase` (`tarifflerKeyId`, `signatureEd25519`, camelCase payload)
/// AND `Tariffler` PHP `SignedSnapshot` `snake_case` (`key_id`, `signature`, `canonical_json`,
/// snake_case payload with `subject.external_id`, `metadata`, and metering sub-objects), verifying
/// the detached Ed25519 signature over the exact original signed JSON payload bytes.
#[derive(Debug, Clone)]
pub struct TarifflerSignedSnapshotV1 {
    /// Tariffler service signing key identifier.
    pub tariffler_key_id: String,
    /// Signed snapshot payload.
    pub payload: TarifflerSnapshotPayloadV1,
    /// Detached `PureEdDSA Ed25519` Base64 signature over `JCS(payload)`.
    pub signature_ed25519: String,
    /// Preserved wire JSON payload + initial parsed snapshot to detect in-memory tampering
    /// while verifying Tariffler PHP `snake_case` signatures verbatim.
    wire_signed: Option<Box<WireSignedPayload>>,
}

impl PartialEq for TarifflerSignedSnapshotV1 {
    fn eq(&self, other: &Self) -> bool {
        self.tariffler_key_id == other.tariffler_key_id
            && self.payload == other.payload
            && self.signature_ed25519 == other.signature_ed25519
    }
}

impl Eq for TarifflerSignedSnapshotV1 {}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct TarifflerSignedSnapshotCamelOut<'a> {
    tariffler_key_id: &'a str,
    payload: &'a TarifflerSnapshotPayloadV1,
    signature_ed25519: &'a str,
}

impl Serialize for TarifflerSignedSnapshotV1 {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        TarifflerSignedSnapshotCamelOut {
            tariffler_key_id: &self.tariffler_key_id,
            payload: &self.payload,
            signature_ed25519: &self.signature_ed25519,
        }
        .serialize(serializer)
    }
}

impl TarifflerSignedSnapshotV1 {
    /// Parses a raw JSON snapshot strictly under the explicitly selected [`TarifflerSnapshotProfile`].
    ///
    /// Enforces [`scan_json_strict`] (UTF-8, zero duplicate/escaped keys, zero floats, safe JCS ints,
    /// zero lone surrogates), rejects unknown/extra/mixed fields fail-closed, forbids silent fallback
    /// across profiles, and preserves the exact original UTF-8 bytes and SHA-256 digest.
    pub fn from_json_with_profile(
        raw_json: &str,
        profile: TarifflerSnapshotProfile,
    ) -> Result<Self, ProblemDetails> {
        scan_json_strict(raw_json.as_bytes()).map_err(|err| match err {
            LexicalJsonError::UnsafeIntegerLiteral(_) => {
                ProblemDetails::from_code("axioma.validation.unsafe_integer", err.to_string())
            }
            _ => ProblemDetails::from_code("axioma.validation.invalid_payload", err.to_string()),
        })?;
        let root: Value = serde_json::from_str(raw_json).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("malformed Tariffler snapshot JSON: {e}"),
            )
        })?;
        let raw_sha256 = hex::encode(Sha256::digest(raw_json.as_bytes()));
        parse_tariffler_signed_root(
            &root,
            Some(profile),
            Some(raw_json.to_owned()),
            Some(raw_sha256),
        )
        .map_err(|msg| ProblemDetails::from_code("axioma.validation.invalid_payload", msg))
    }

    /// Returns the detected or explicitly selected wire profile, if deserialized from JSON.
    #[must_use]
    pub fn profile(&self) -> Option<TarifflerSnapshotProfile> {
        self.wire_signed.as_ref().map(|w| w.profile)
    }

    /// Returns the preserved original raw JSON bytes when parsed via [`Self::from_json_with_profile`].
    #[must_use]
    pub fn raw_bytes(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.raw_bytes.as_deref())
    }

    /// Returns the lowercase hex SHA-256 of the preserved raw JSON bytes.
    #[must_use]
    pub fn raw_sha256(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.raw_sha256.as_deref())
    }

    /// Returns `payload.space_id` for `tariffler_php_extended_v1` snapshots.
    #[must_use]
    pub fn space_id(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.space_id.as_deref())
    }

    /// Returns `payload.issued_at` for `tariffler_php_extended_v1` snapshots.
    #[must_use]
    pub fn issued_at(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.issued_at.as_deref())
    }

    /// Returns `payload.expires_at` for `tariffler_php_extended_v1` snapshots.
    #[must_use]
    pub fn expires_at(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.expires_at.as_deref())
    }

    /// Returns `payload.paid_through_period` for `tariffler_php_extended_v1` snapshots.
    #[must_use]
    pub fn paid_through_period(&self) -> Option<&str> {
        self.wire_signed
            .as_ref()
            .and_then(|w| w.paid_through_period.as_deref())
    }
}

impl<'de> Deserialize<'de> for TarifflerSignedSnapshotV1 {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let root = Value::deserialize(deserializer)?;
        parse_tariffler_signed_root(&root, None, None, None).map_err(D::Error::custom)
    }
}

fn detect_snapshot_profile(obj: &Map<String, Value>) -> Result<TarifflerSnapshotProfile, String> {
    let has_closed = CLOSED_ROOT_KEYS.iter().any(|k| obj.contains_key(*k));
    let has_extended_only = EXTENDED_ROOT_KEYS
        .iter()
        .filter(|k| **k != "payload")
        .any(|k| obj.contains_key(*k));
    if (obj.contains_key("tarifflerKeyId") || obj.contains_key("signatureEd25519"))
        && has_extended_only
    {
        return Err(
            "mixed Tariffler snapshot envelope keys across paritone_closed_v1 and tariffler_php_extended_v1"
                .to_owned(),
        );
    }
    if obj.contains_key("tarifflerKeyId") || obj.contains_key("signatureEd25519") {
        return Ok(TarifflerSnapshotProfile::ParitoneClosedV1);
    }
    if has_extended_only {
        return Ok(TarifflerSnapshotProfile::TarifflerPhpExtendedV1);
    }
    if has_closed {
        return Err(
            "unknown or incomplete Tariffler snapshot envelope format (missing profile keys)"
                .to_owned(),
        );
    }
    Err("unknown Tariffler snapshot envelope format".to_owned())
}

fn assert_exact_keys(
    obj: &Map<String, Value>,
    expected: &[&str],
    label: &str,
) -> Result<(), String> {
    let missing: Vec<&str> = expected
        .iter()
        .copied()
        .filter(|k| !obj.contains_key(*k))
        .collect();
    if !missing.is_empty() {
        return Err(format!(
            "{label} missing required field(s): {}",
            missing.join(", ")
        ));
    }
    let extra: Vec<&str> = obj
        .keys()
        .map(String::as_str)
        .filter(|k| !expected.contains(k))
        .collect();
    if !extra.is_empty() {
        return Err(format!(
            "{label} contains disallowed extra field(s): {}",
            extra.join(", ")
        ));
    }
    Ok(())
}

fn assert_allowed_keys(
    obj: &Map<String, Value>,
    required: &[&str],
    optional: &[&str],
    label: &str,
) -> Result<(), String> {
    let missing: Vec<&str> = required
        .iter()
        .copied()
        .filter(|k| !obj.contains_key(*k))
        .collect();
    if !missing.is_empty() {
        return Err(format!(
            "{label} missing required field(s): {}",
            missing.join(", ")
        ));
    }
    let extra: Vec<&str> = obj
        .keys()
        .map(String::as_str)
        .filter(|k| !required.contains(k) && !optional.contains(k))
        .collect();
    if !extra.is_empty() {
        return Err(format!(
            "{label} contains disallowed extra field(s): {}",
            extra.join(", ")
        ));
    }
    Ok(())
}

fn parse_tariffler_signed_root(
    root: &Value,
    explicit_profile: Option<TarifflerSnapshotProfile>,
    raw_bytes: Option<String>,
    raw_sha256: Option<String>,
) -> Result<TarifflerSignedSnapshotV1, String> {
    let obj = root
        .as_object()
        .ok_or_else(|| "TarifflerSignedSnapshotV1 must be a JSON object".to_owned())?;
    let profile = match explicit_profile {
        Some(p) => p,
        None => detect_snapshot_profile(obj)?,
    };

    match profile {
        TarifflerSnapshotProfile::ParitoneClosedV1 => {
            parse_closed_v1_envelope(obj, raw_bytes, raw_sha256)
        }
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1 => {
            parse_php_extended_v1_envelope(obj, raw_bytes, raw_sha256)
        }
    }
}

fn is_valid_key_id(s: &str) -> bool {
    let b = s.as_bytes();
    (3..=64).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b[1..]
            .iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_' || *c == b'-')
}

fn is_valid_product_code(s: &str) -> bool {
    let b = s.as_bytes();
    (2..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b[1..]
            .iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_' || *c == b'-')
}

fn is_crockford_ulid_body(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 26
        && (b'0'..=b'7').contains(&b[0])
        && b[1..].iter().all(|c| {
            c.is_ascii_digit()
                || (c.is_ascii_uppercase() && !matches!(*c, b'I' | b'L' | b'O' | b'U'))
        })
}

fn is_valid_account_id(s: &str) -> bool {
    if is_crockford_ulid_body(s) {
        return true;
    }
    let Some((prefix, body)) = s.split_once('_') else {
        return false;
    };
    (2..=4).contains(&prefix.len())
        && prefix.bytes().all(|c| c.is_ascii_lowercase())
        && is_crockford_ulid_body(body)
}

fn is_valid_revision_id(s: &str) -> bool {
    if let Some(rest) = s.strip_prefix("trf_rev_") {
        return rest.len() == 26
            && rest.bytes().all(|c| {
                c.is_ascii_digit()
                    || (c.is_ascii_uppercase() && !matches!(c, b'I' | b'L' | b'O' | b'U'))
            });
    }
    is_valid_account_id(s)
}

fn is_valid_slot_id(s: &str) -> bool {
    let Some((prefix, rest)) = s.split_once(':') else {
        return false;
    };
    let pb = prefix.as_bytes();
    !pb.is_empty()
        && pb[0].is_ascii_lowercase()
        && pb[1..]
            .iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_')
        && !rest.is_empty()
        && rest.bytes().all(|c| {
            c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'_' | b':' | b'-')
        })
}

fn is_valid_period_ym(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 7
        && b[0..4].iter().all(u8::is_ascii_digit)
        && b[4] == b'-'
        && ((b[5] == b'0' && (b'1'..=b'9').contains(&b[6]))
            || (b[5] == b'1' && (b'0'..=b'2').contains(&b[6])))
}

fn is_valid_uint_decimal(s: &str) -> bool {
    if s == "0" {
        return true;
    }
    let b = s.as_bytes();
    (1..=19).contains(&b.len())
        && (b'1'..=b'9').contains(&b[0])
        && b[1..].iter().all(u8::is_ascii_digit)
}

fn is_valid_sha256_hex(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
}

fn is_valid_std_b64_char(c: u8) -> bool {
    c.is_ascii_alphanumeric() || c == b'+' || c == b'/'
}

fn is_valid_ed25519_pub_b64(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 44
        && b[43] == b'='
        && b[..43].iter().copied().all(is_valid_std_b64_char)
        && B64_STANDARD.decode(s).is_ok_and(|raw| raw.len() == 32)
}

fn is_valid_ed25519_sig_b64(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 88
        && b[86] == b'='
        && b[87] == b'='
        && b[..86].iter().copied().all(is_valid_std_b64_char)
        && B64_STANDARD.decode(s).is_ok_and(|raw| raw.len() == 64)
}

fn require_str<'a>(obj: &'a Map<String, Value>, key: &str, label: &str) -> Result<&'a str, String> {
    obj.get(key)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("{label} missing required non-empty string `{key}`"))
}

fn parse_safe_epoch(val: Option<&Value>, label: &str) -> Result<i64, String> {
    let n = val
        .and_then(Value::as_u64)
        .ok_or_else(|| format!("{label} must be a non-negative integer"))?;
    if n > MAX_SAFE_JCS_INT {
        return Err(format!("{label} exceeds safe JCS integer range"));
    }
    i64::try_from(n).map_err(|_| format!("{label} overflows i64"))
}

fn parse_unique_slots(val: Option<&Value>, label: &str) -> Result<BTreeSet<String>, String> {
    let arr = val
        .and_then(Value::as_array)
        .ok_or_else(|| format!("{label} must be a non-empty JSON array"))?;
    if arr.is_empty() {
        return Err(format!("{label} must be a non-empty JSON array"));
    }
    let mut slots = BTreeSet::new();
    for item in arr {
        let slot = item
            .as_str()
            .ok_or_else(|| format!("{label} entries must be strings"))?;
        if !is_valid_slot_id(slot) {
            return Err(format!("{label} contains invalid slot `{slot}`"));
        }
        if !slots.insert(slot.to_owned()) {
            return Err(format!("{label} contains duplicate slot `{slot}`"));
        }
    }
    Ok(slots)
}

fn parse_optional_slot_paid_through(
    obj: &Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<Option<BTreeMap<String, String>>, String> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => {
            let map = v
                .as_object()
                .ok_or_else(|| format!("{label}.{key} must be a JSON object or null"))?;
            let mut out = BTreeMap::new();
            for (slot, period_val) in map {
                let period = period_val
                    .as_str()
                    .ok_or_else(|| format!("{label}.{key}[{slot}] must be a YYYY-MM string"))?;
                if !is_valid_slot_id(slot) || !is_valid_period_ym(period) {
                    return Err(format!("invalid {label}.{key} entry for `{slot}`"));
                }
                out.insert(slot.clone(), period.to_owned());
            }
            Ok(Some(out))
        }
    }
}

fn decode_optional_u32(val: Option<&Value>, label: &str) -> Result<Option<u32>, String> {
    match val {
        None | Some(Value::Null) => Ok(None),
        Some(v) => {
            let n = v
                .as_u64()
                .ok_or_else(|| format!("{label} must be a non-negative integer or null"))?;
            u32::try_from(n)
                .map(Some)
                .map_err(|_| format!("{label} exceeds u32 range"))
        }
    }
}

fn parse_closed_v1_quotas(val: &Value) -> Result<PlaneCQuotasV1, String> {
    let obj = val
        .as_object()
        .ok_or_else(|| "paritone_closed_v1 payload.quotas must be a JSON object".to_owned())?;
    assert_allowed_keys(
        obj,
        CLOSED_QUOTAS_REQUIRED,
        CLOSED_QUOTAS_OPTIONAL,
        "paritone_closed_v1 payload.quotas",
    )?;
    let max_active_orgs = obj
        .get("maxActiveOrgs")
        .and_then(Value::as_u64)
        .filter(|n| (1..=100_000).contains(n))
        .and_then(|n| u32::try_from(n).ok())
        .ok_or_else(|| "invalid paritone_closed_v1 quotas.maxActiveOrgs".to_owned())?;
    let max_concurrent_seats = obj
        .get("maxConcurrentSeats")
        .and_then(Value::as_u64)
        .filter(|n| (1..=100_000).contains(n))
        .and_then(|n| u32::try_from(n).ok())
        .ok_or_else(|| "invalid paritone_closed_v1 quotas.maxConcurrentSeats".to_owned())?;
    let max_storage_bytes = require_str(obj, "maxStorageBytes", "paritone_closed_v1 quotas")?;
    if !is_valid_uint_decimal(max_storage_bytes) {
        return Err("invalid paritone_closed_v1 quotas.maxStorageBytes".to_owned());
    }
    let monthly_ai_credits_minor =
        require_str(obj, "monthlyAiCreditsMinor", "paritone_closed_v1 quotas")?;
    if !is_valid_uint_decimal(monthly_ai_credits_minor) {
        return Err("invalid paritone_closed_v1 quotas.monthlyAiCreditsMinor".to_owned());
    }

    let mut extra_quotas = BTreeMap::new();
    if let Some(limits_val) = obj.get("productLimits") {
        let limits_obj = limits_val.as_object().ok_or_else(|| {
            "paritone_closed_v1 quotas.productLimits must be a JSON object".to_owned()
        })?;
        for (k, v) in limits_obj {
            let parsed = if let Some(n) = v.as_u64() {
                if n > MAX_SAFE_JCS_INT {
                    return Err(format!(
                        "paritone_closed_v1 quotas.productLimits.{k} exceeds safe integer range"
                    ));
                }
                crate::envelope_codec::ExtraQuotaValue::SafeInt(n)
            } else if let Some(s) = v.as_str() {
                if !is_valid_uint_decimal(s) {
                    return Err(format!(
                        "invalid paritone_closed_v1 quotas.productLimits.{k}"
                    ));
                }
                crate::envelope_codec::ExtraQuotaValue::DecimalString(s.to_owned())
            } else {
                return Err(format!(
                    "invalid paritone_closed_v1 quotas.productLimits.{k}"
                ));
            };
            extra_quotas.insert(k.clone(), Some(parsed));
        }
    }

    Ok(PlaneCQuotasV1 {
        max_active_orgs: Some(max_active_orgs),
        max_concurrent_seats: Some(max_concurrent_seats),
        max_active_venues: None,
        max_storage_bytes: max_storage_bytes.to_owned(),
        monthly_ai_credits_minor: monthly_ai_credits_minor.to_owned(),
        extra_quotas,
    })
}

fn parse_closed_v1_envelope(
    root: &Map<String, Value>,
    raw_bytes: Option<String>,
    raw_sha256: Option<String>,
) -> Result<TarifflerSignedSnapshotV1, String> {
    assert_exact_keys(root, CLOSED_ROOT_KEYS, "paritone_closed_v1 root")?;
    let tariffler_key_id = require_str(root, "tarifflerKeyId", "paritone_closed_v1 root")?;
    if !is_valid_key_id(tariffler_key_id) {
        return Err("invalid paritone_closed_v1 tarifflerKeyId".to_owned());
    }
    let signature_ed25519 = require_str(root, "signatureEd25519", "paritone_closed_v1 root")?;
    if !is_valid_ed25519_sig_b64(signature_ed25519) {
        return Err("invalid paritone_closed_v1 signatureEd25519".to_owned());
    }
    let raw_payload = root
        .get("payload")
        .cloned()
        .ok_or_else(|| "paritone_closed_v1 missing payload".to_owned())?;
    let obj = raw_payload
        .as_object()
        .ok_or_else(|| "paritone_closed_v1 payload must be a JSON object".to_owned())?;
    assert_allowed_keys(
        obj,
        CLOSED_PAYLOAD_REQUIRED,
        CLOSED_PAYLOAD_OPTIONAL,
        "paritone_closed_v1 payload",
    )?;

    let schema = require_str(obj, "schema", "paritone_closed_v1 payload")?;
    if schema != SNAPSHOT_WIRE_SCHEMA_V1 {
        return Err(format!("unsupported paritone_closed_v1 schema `{schema}`"));
    }
    let product_code = match obj.get("productCode") {
        None => None,
        Some(v) => {
            let code = v
                .as_str()
                .ok_or_else(|| "paritone_closed_v1 productCode must be a string".to_owned())?;
            if !is_valid_product_code(code) {
                return Err("invalid paritone_closed_v1 productCode".to_owned());
            }
            Some(code.to_owned())
        }
    };
    let account_id = require_str(obj, "accountId", "paritone_closed_v1 payload")?;
    if !is_valid_account_id(account_id) {
        return Err("invalid paritone_closed_v1 accountId".to_owned());
    }
    let assignment_revision_id =
        require_str(obj, "assignmentRevisionId", "paritone_closed_v1 payload")?;
    if !is_valid_revision_id(assignment_revision_id) {
        return Err("invalid paritone_closed_v1 assignmentRevisionId".to_owned());
    }
    let policy_epoch = parse_safe_epoch(obj.get("policyEpoch"), "paritone_closed_v1 policyEpoch")?;
    let funding_mode: FundingMode = serde_json::from_value(
        obj.get("fundingMode")
            .cloned()
            .ok_or_else(|| "paritone_closed_v1 missing fundingMode".to_owned())?,
    )
    .map_err(|e| format!("invalid paritone_closed_v1 fundingMode: {e}"))?;
    let active_slots =
        parse_unique_slots(obj.get("activeSlots"), "paritone_closed_v1 activeSlots")?;
    let slot_paid_through =
        parse_optional_slot_paid_through(obj, "slotPaidThrough", "paritone_closed_v1")?;
    let airgap_local_ai_ed25519_pub = match obj.get("airgapLocalAiEd25519Pub") {
        None | Some(Value::Null) => None,
        Some(v) => {
            let pub_b64 = v.as_str().ok_or_else(|| {
                "paritone_closed_v1 airgapLocalAiEd25519Pub must be a string or null".to_owned()
            })?;
            if !is_valid_ed25519_pub_b64(pub_b64) {
                return Err("invalid paritone_closed_v1 airgapLocalAiEd25519Pub".to_owned());
            }
            Some(pub_b64.to_owned())
        }
    };
    let quotas = parse_closed_v1_quotas(
        obj.get("quotas")
            .ok_or_else(|| "paritone_closed_v1 missing quotas".to_owned())?,
    )?;

    let payload = TarifflerSnapshotPayloadV1 {
        schema: schema.to_owned(),
        product_code,
        edition: None,
        account_id: account_id.to_owned(),
        assignment_revision_id: assignment_revision_id.to_owned(),
        policy_epoch,
        funding_mode,
        active_slots,
        slot_paid_through,
        airgap_local_ai_ed25519_pub,
        quotas,
        scope_key: None,
        scope_attrs: None,
    };

    Ok(TarifflerSignedSnapshotV1 {
        tariffler_key_id: tariffler_key_id.to_owned(),
        payload: payload.clone(),
        signature_ed25519: signature_ed25519.to_owned(),
        wire_signed: Some(Box::new(WireSignedPayload {
            profile: TarifflerSnapshotProfile::ParitoneClosedV1,
            raw_bytes,
            raw_sha256,
            raw_value: raw_payload,
            declared_canonical_json: None,
            space_id: None,
            issued_at: None,
            expires_at: None,
            paid_through_period: None,
            baseline_payload: Box::new(payload),
        })),
    })
}

fn parse_php_extended_v1_quotas(val: &Value) -> Result<PlaneCQuotasV1, String> {
    let obj = val.as_object().ok_or_else(|| {
        "tariffler_php_extended_v1 payload.quotas must be a JSON object".to_owned()
    })?;
    let max_active_orgs = decode_optional_u32(
        obj.get("max_active_orgs")
            .or_else(|| obj.get("maxActiveOrgs")),
        "max_active_orgs",
    )?;
    let max_concurrent_seats = decode_optional_u32(
        obj.get("max_concurrent_seats")
            .or_else(|| obj.get("maxConcurrentSeats")),
        "max_concurrent_seats",
    )?;
    let max_active_venues = decode_optional_u32(
        obj.get("max_active_venues")
            .or_else(|| obj.get("maxActiveVenues")),
        "max_active_venues",
    )?;
    let max_storage_bytes =
        require_str(obj, "max_storage_bytes", "tariffler_php_extended_v1 quotas")?;
    if !is_valid_uint_decimal(max_storage_bytes) {
        return Err("invalid tariffler_php_extended_v1 quotas.max_storage_bytes".to_owned());
    }
    let monthly_ai_credits_minor = require_str(
        obj,
        "monthly_ai_credits_minor",
        "tariffler_php_extended_v1 quotas",
    )?;
    if !is_valid_uint_decimal(monthly_ai_credits_minor) {
        return Err("invalid tariffler_php_extended_v1 quotas.monthly_ai_credits_minor".to_owned());
    }

    let mut extra_quotas = BTreeMap::new();
    if let Some(extra_val) = obj
        .get("extra_quotas")
        .or_else(|| obj.get("extraQuotas"))
        .or_else(|| obj.get("productLimits"))
        && !extra_val.is_null()
    {
        extra_quotas = serde_json::from_value(extra_val.clone())
            .map_err(|e| format!("invalid extra_quotas map: {e}"))?;
    }

    Ok(PlaneCQuotasV1 {
        max_active_orgs,
        max_concurrent_seats,
        max_active_venues,
        max_storage_bytes: max_storage_bytes.to_owned(),
        monthly_ai_credits_minor: monthly_ai_credits_minor.to_owned(),
        extra_quotas,
    })
}

fn parse_php_extended_v1_envelope(
    root: &Map<String, Value>,
    raw_bytes: Option<String>,
    raw_sha256: Option<String>,
) -> Result<TarifflerSignedSnapshotV1, String> {
    assert_exact_keys(root, EXTENDED_ROOT_KEYS, "tariffler_php_extended_v1 root")?;
    if require_str(root, "schema", "tariffler_php_extended_v1 root")? != SNAPSHOT_WIRE_SCHEMA_V1 {
        return Err("unsupported tariffler_php_extended_v1 root schema".to_owned());
    }
    if require_str(root, "algorithm", "tariffler_php_extended_v1 root")? != "Ed25519" {
        return Err("unsupported tariffler_php_extended_v1 algorithm".to_owned());
    }
    if require_str(root, "canonicalization", "tariffler_php_extended_v1 root")? != "rfc8785-jcs" {
        return Err("unsupported tariffler_php_extended_v1 canonicalization".to_owned());
    }
    let key_id = require_str(root, "key_id", "tariffler_php_extended_v1 root")?;
    if !is_valid_key_id(key_id) {
        return Err("invalid tariffler_php_extended_v1 key_id".to_owned());
    }
    let declared_canonical_json =
        require_str(root, "canonical_json", "tariffler_php_extended_v1 root")?;
    let signature = require_str(root, "signature", "tariffler_php_extended_v1 root")?;
    if !is_valid_ed25519_sig_b64(signature) {
        return Err("invalid tariffler_php_extended_v1 signature".to_owned());
    }
    let root_policy_sha = require_str(
        root,
        "policy_content_sha256",
        "tariffler_php_extended_v1 root",
    )?;
    if !is_valid_sha256_hex(root_policy_sha) {
        return Err("invalid tariffler_php_extended_v1 policy_content_sha256".to_owned());
    }
    let merkle_root = require_str(root, "merkle_root", "tariffler_php_extended_v1 root")?;
    if !is_valid_sha256_hex(merkle_root) {
        return Err("invalid tariffler_php_extended_v1 merkle_root".to_owned());
    }
    if !root.get("merkle_proofs").is_some_and(Value::is_object) {
        return Err("tariffler_php_extended_v1 merkle_proofs must be a JSON object".to_owned());
    }

    let raw_payload = root
        .get("payload")
        .cloned()
        .ok_or_else(|| "tariffler_php_extended_v1 missing payload".to_owned())?;
    let obj = raw_payload
        .as_object()
        .ok_or_else(|| "tariffler_php_extended_v1 payload must be a JSON object".to_owned())?;
    assert_allowed_keys(
        obj,
        EXTENDED_PAYLOAD_REQUIRED,
        EXTENDED_PAYLOAD_OPTIONAL,
        "tariffler_php_extended_v1 payload",
    )?;

    let schema = require_str(obj, "schema", "tariffler_php_extended_v1 payload")?;
    if schema != SNAPSHOT_WIRE_SCHEMA_V1 {
        return Err(format!(
            "unsupported tariffler_php_extended_v1 payload schema `{schema}`"
        ));
    }
    let space_id = require_str(obj, "space_id", "tariffler_php_extended_v1 payload")?;
    let subject_obj = obj
        .get("subject")
        .and_then(Value::as_object)
        .ok_or_else(|| {
            "tariffler_php_extended_v1 payload.subject must be a JSON object".to_owned()
        })?;
    assert_exact_keys(
        subject_obj,
        EXTENDED_SUBJECT_KEYS,
        "tariffler_php_extended_v1 payload.subject",
    )?;
    let account_id = require_str(
        subject_obj,
        "external_id",
        "tariffler_php_extended_v1 subject",
    )?;
    let _ = require_str(
        subject_obj,
        "namespace",
        "tariffler_php_extended_v1 subject",
    )?;
    let _ = require_str(subject_obj, "type", "tariffler_php_extended_v1 subject")?;

    let assignment_revision_id = require_str(
        obj,
        "assignment_revision_id",
        "tariffler_php_extended_v1 payload",
    )?;
    if !is_valid_revision_id(assignment_revision_id) {
        return Err("invalid tariffler_php_extended_v1 assignment_revision_id".to_owned());
    }
    let policy_epoch = parse_safe_epoch(
        obj.get("policy_epoch"),
        "tariffler_php_extended_v1 policy_epoch",
    )?;
    let funding_mode: FundingMode = serde_json::from_value(
        obj.get("funding_mode")
            .cloned()
            .ok_or_else(|| "tariffler_php_extended_v1 missing funding_mode".to_owned())?,
    )
    .map_err(|e| format!("invalid tariffler_php_extended_v1 funding_mode: {e}"))?;
    let active_slots = parse_unique_slots(
        obj.get("active_slots"),
        "tariffler_php_extended_v1 active_slots",
    )?;
    let issued_at = require_str(obj, "issued_at", "tariffler_php_extended_v1 payload")?;
    let expires_at = require_str(obj, "expires_at", "tariffler_php_extended_v1 payload")?;
    let issued_ts = parse_iso_utc_epoch_secs(issued_at).map_err(|e| e.to_string())?;
    let expires_ts = parse_iso_utc_epoch_secs(expires_at).map_err(|e| e.to_string())?;
    if expires_ts <= issued_ts {
        return Err(
            "tariffler_php_extended_v1 expires_at must be greater than issued_at".to_owned(),
        );
    }
    if !obj.get("features").is_some_and(Value::is_object) {
        return Err("tariffler_php_extended_v1 payload.features must be a JSON object".to_owned());
    }
    let payload_policy_sha = require_str(
        obj,
        "policy_content_sha256",
        "tariffler_php_extended_v1 payload",
    )?;
    if payload_policy_sha != root_policy_sha {
        return Err(
            "tariffler_php_extended_v1 payload.policy_content_sha256 mismatches root".to_owned(),
        );
    }

    let paid_through_period = match obj.get("paid_through_period") {
        None => None,
        Some(v) => {
            let p = v.as_str().ok_or_else(|| {
                "tariffler_php_extended_v1 paid_through_period must be a string".to_owned()
            })?;
            if !is_valid_period_ym(p) {
                return Err("invalid tariffler_php_extended_v1 paid_through_period".to_owned());
            }
            Some(p.to_owned())
        }
    };
    let slot_paid_through =
        parse_optional_slot_paid_through(obj, "slot_paid_through", "tariffler_php_extended_v1")?;

    let metadata_obj = obj.get("metadata").and_then(Value::as_object);
    if let Some(meta) = metadata_obj {
        for field in EXTENDED_MIRRORED_METADATA_FIELDS {
            if let (Some(pv), Some(mv)) = (obj.get(*field), meta.get(*field)) {
                let p_jcs = canonicalize_jcs_bytes(pv)
                    .map_err(|e| format!("metadata mirror JCS error for {field}: {e}"))?;
                let m_jcs = canonicalize_jcs_bytes(mv)
                    .map_err(|e| format!("metadata mirror JCS error for {field}: {e}"))?;
                if p_jcs != m_jcs {
                    return Err(format!(
                        "tariffler_php_extended_v1 `{field}` does not match metadata.{field}"
                    ));
                }
            }
        }
    }

    let product_code = match obj.get("product_code") {
        None => None,
        Some(v) => {
            let code = v.as_str().ok_or_else(|| {
                "tariffler_php_extended_v1 product_code must be a string".to_owned()
            })?;
            if !is_valid_product_code(code) {
                return Err("invalid tariffler_php_extended_v1 product_code".to_owned());
            }
            Some(code.to_owned())
        }
    };
    let edition = match obj.get("edition") {
        None => None,
        Some(v) => Some(
            v.as_str()
                .filter(|s| !s.is_empty())
                .ok_or_else(|| {
                    "tariffler_php_extended_v1 edition must be a non-empty string".to_owned()
                })?
                .to_owned(),
        ),
    };
    let scope_key = match obj.get("scope_key") {
        None => None,
        Some(v) => Some(
            v.as_str()
                .filter(|s| !s.is_empty())
                .ok_or_else(|| {
                    "tariffler_php_extended_v1 scope_key must be a non-empty string".to_owned()
                })?
                .to_owned(),
        ),
    };
    let scope_attrs: Option<BTreeMap<String, String>> = match obj.get("scope_attrs") {
        None => None,
        Some(v) => Some(
            serde_json::from_value(v.clone())
                .map_err(|e| format!("invalid tariffler_php_extended_v1 scope_attrs: {e}"))?,
        ),
    };

    let airgap_local_ai_ed25519_pub = match obj
        .get("airgap_local_ai_ed25519_pub")
        .or_else(|| metadata_obj.and_then(|m| m.get("airgap_local_ai_ed25519_pub")))
    {
        None | Some(Value::Null) => None,
        Some(v) => {
            let pub_b64 = v.as_str().ok_or_else(|| {
                "tariffler_php_extended_v1 airgap_local_ai_ed25519_pub must be a string or null"
                    .to_owned()
            })?;
            if !is_valid_ed25519_pub_b64(pub_b64) {
                return Err(
                    "invalid tariffler_php_extended_v1 airgap_local_ai_ed25519_pub".to_owned(),
                );
            }
            Some(pub_b64.to_owned())
        }
    };

    let quotas = parse_php_extended_v1_quotas(
        obj.get("quotas")
            .ok_or_else(|| "tariffler_php_extended_v1 missing quotas".to_owned())?,
    )?;

    let payload = TarifflerSnapshotPayloadV1 {
        schema: schema.to_owned(),
        product_code,
        edition,
        account_id: account_id.to_owned(),
        assignment_revision_id: assignment_revision_id.to_owned(),
        policy_epoch,
        funding_mode,
        active_slots,
        slot_paid_through,
        airgap_local_ai_ed25519_pub,
        quotas,
        scope_key,
        scope_attrs,
    };

    let space_id_owned = space_id.to_owned();
    let issued_at_owned = issued_at.to_owned();
    let expires_at_owned = expires_at.to_owned();

    Ok(TarifflerSignedSnapshotV1 {
        tariffler_key_id: key_id.to_owned(),
        payload: payload.clone(),
        signature_ed25519: signature.to_owned(),
        wire_signed: Some(Box::new(WireSignedPayload {
            profile: TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
            raw_bytes,
            raw_sha256,
            raw_value: raw_payload,
            declared_canonical_json: Some(declared_canonical_json.to_owned()),
            space_id: Some(space_id_owned),
            issued_at: Some(issued_at_owned),
            expires_at: Some(expires_at_owned),
            paid_through_period,
            baseline_payload: Box::new(payload),
        })),
    })
}

/// Plane A + Plane B compilation parameters supplied by Control Plane to [`AxlicIssuerService`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AxlicIssueParams {
    /// Optional explicit product code (`"axioma"`, etc.) emitted into `.axlic` v1.1 `productCode`.
    /// When `None`, inherits `snapshot.payload.product_code` (or emits legacy `v1` if both are `None`).
    pub product_code: Option<String>,
    /// Optional explicit product edition override (`None` inherits `snapshot.payload.edition`).
    pub edition: Option<String>,
    /// Unique envelope ID (Prefixed ULID).
    pub envelope_id: String,
    /// Previous stored `envelopeSeq` (monotonically incremented to `previous_envelope_seq + 1`).
    pub previous_envelope_seq: i64,
    /// RFC 3339 issue timestamp.
    pub issued_at: String,
    /// Plane A contour.
    pub contour: InstanceContour,
    /// Optional physical instance ID (`inst_...`).
    pub instance_id: Option<String>,
    /// Plane A lease mode.
    pub lease_mode: LeaseMode,
    /// Optional RFC 3339 expiration timestamp.
    pub expires_at: Option<String>,
    /// Optional `YYYY-MM` statutory completion horizon.
    pub paid_through_period: Option<String>,
    /// Grace window in days (`14..=30`).
    pub grace_days: u32,
    /// Warning window in days (`7..=30`).
    pub warn_before_days: u32,
    /// Monotonic clock anchor (Unix epoch seconds).
    pub monotonic_clock_anchor_epoch_sec: i64,
    /// Optional `3-of-5` hardware binding.
    pub hw_binding: Option<HwBindingV1>,
    /// Optional Ed25519 identity public key (standard Base64) of a paired LAN hub.
    pub hub_identity_pub_key: Option<String>,
    /// Optional RFC 3339 online/LAN lease deadline.
    pub online_lease_until: Option<String>,
    /// Optional RFC 3339 activation-hold cutoff.
    pub activation_hold_until: Option<String>,
    /// Optional parent `inst_...` ULID establishing hardware-rebind lineage.
    pub rebind_lineage_parent: Option<String>,
    /// Plane B channels.
    pub channels: Vec<String>,
    /// Plane B `updatesUntil` RFC 3339 timestamp.
    pub updates_until: String,
    /// Whether Law Watch deltas are enabled.
    pub law_watch_deltas_enabled: bool,
    /// Configured TKS / delivery provider.
    pub tks_submission_provider: TksSubmissionProvider,
    /// TKS org quota.
    pub tks_submission_orgs_quota: u32,
}

/// Control-Plane single `.axlic` compiler and Ed25519 signer.
///
/// Verifies `TarifflerSignedSnapshotV1` against `tariffler_keys`, merges Plane A/B/C,
/// increments `envelopeSeq` monotonically, signs `JCS(payload)` with `issuer_signing_key`,
/// and validates the resulting `.axlic` against the Draft 2020-12 JSON Schema.
pub struct AxlicIssuerService {
    issuer_key_id: String,
    issuer_signing_key: SigningKey,
    tariffler_keys: TrustedKeyRing,
}

impl AxlicIssuerService {
    /// Constructs an [`AxlicIssuerService`] with explicit Control Plane signing key and Tariffler public keys.
    #[must_use]
    pub fn new(
        issuer_key_id: impl Into<String>,
        issuer_signing_key: SigningKey,
        tariffler_keys: TrustedKeyRing,
    ) -> Self {
        Self {
            issuer_key_id: issuer_key_id.into(),
            issuer_signing_key,
            tariffler_keys,
        }
    }

    /// Returns the public verifying key matching `issuer_signing_key`.
    #[must_use]
    pub fn issuer_verifying_key(&self) -> ed25519_dalek::VerifyingKey {
        self.issuer_signing_key.verifying_key()
    }

    /// Returns `issuer_key_id`.
    #[must_use]
    pub fn issuer_key_id(&self) -> &str {
        &self.issuer_key_id
    }

    /// Verifies `snapshot` signature from `Tariffler` and compiles+signs a complete `.axlic` envelope.
    pub fn compile_and_sign(
        &self,
        snapshot: &TarifflerSignedSnapshotV1,
        params: &AxlicIssueParams,
    ) -> Result<VerifiedAxlicEnvelope, ProblemDetails> {
        if snapshot.payload.schema != "entitlement.snapshot.v1" {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!(
                    "unexpected Tariffler snapshot schema `{}`",
                    snapshot.payload.schema
                ),
            ));
        }

        let Some(trf_vk) = self.tariffler_keys.get(&snapshot.tariffler_key_id) else {
            return Err(ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                format!(
                    "untrusted Tariffler snapshot keyId `{}`",
                    snapshot.tariffler_key_id
                ),
            ));
        };

        let trf_bytes = if let Some(ref wire) = snapshot.wire_signed {
            if *wire.baseline_payload != snapshot.payload {
                return Err(ProblemDetails::from_code(
                    "axioma.license.clock_rollback_detected",
                    "Tariffler snapshot payload mutated after signature deserialization",
                ));
            }
            let bytes = canonicalize_jcs_bytes(&wire.raw_value).map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("Tariffler snapshot JCS error: {e}"),
                )
            })?;
            if let Some(ref canonical_json) = wire.declared_canonical_json
                && canonical_json.as_bytes() != bytes.as_slice()
            {
                return Err(ProblemDetails::from_code(
                    "axioma.license.clock_rollback_detected",
                    "Tariffler snapshot canonical_json mismatch with payload JCS",
                ));
            }
            bytes
        } else {
            canonicalize_jcs_bytes(&snapshot.payload).map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("Tariffler snapshot JCS error: {e}"),
                )
            })?
        };

        let sig_raw = B64_STANDARD
            .decode(snapshot.signature_ed25519.trim())
            .map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.license.clock_rollback_detected",
                    format!("invalid Tariffler snapshot Base64 signature: {e}"),
                )
            })?;
        let sig_arr: [u8; 64] = sig_raw.try_into().map_err(|_| {
            ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                "Tariffler snapshot signature must be 64 bytes",
            )
        })?;
        let trf_sig = Signature::from_bytes(&sig_arr);
        trf_vk.verify_strict(&trf_bytes, &trf_sig).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                format!("Tariffler snapshot signature verification failed: {e}"),
            )
        })?;

        if let (Some(param_prod), Some(snap_prod)) =
            (&params.product_code, &snapshot.payload.product_code)
            && param_prod != snap_prod
        {
            return Err(ProblemDetails::from_code(
                "axioma.license.product_mismatch",
                format!(
                    "Tariffler snapshot product_code `{snap_prod}` mismatches params product_code `{param_prod}`"
                ),
            ));
        }

        let effective_product_code = params
            .product_code
            .clone()
            .or_else(|| snapshot.payload.product_code.clone());
        let effective_edition = params
            .edition
            .clone()
            .or_else(|| snapshot.payload.edition.clone());

        let has_v1_1_features = effective_product_code.is_some()
            || effective_edition.is_some()
            || params.hub_identity_pub_key.is_some()
            || params.online_lease_until.is_some()
            || params.activation_hold_until.is_some()
            || params.rebind_lineage_parent.is_some()
            || snapshot.payload.scope_key.is_some()
            || snapshot
                .payload
                .scope_attrs
                .as_ref()
                .is_some_and(|m| !m.is_empty())
            || snapshot.payload.quotas.max_active_venues.is_some()
            || !snapshot.payload.quotas.extra_quotas.is_empty()
            || snapshot.payload.quotas.max_active_orgs.is_none()
            || snapshot.payload.quotas.max_concurrent_seats.is_none()
            || matches!(
                params.contour,
                InstanceContour::VenueFleet | InstanceContour::KioskPos
            );

        if has_v1_1_features && effective_product_code.is_none() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                ".axlic v1.1 features require a non-empty productCode",
            ));
        }

        let next_seq = params.previous_envelope_seq.checked_add(1).ok_or_else(|| {
            ProblemDetails::from_code("axioma.validation.unsafe_integer", "envelopeSeq overflow")
        })?;
        if next_seq < 1 {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "envelopeSeq must be >= 1",
            ));
        }

        let slot_paid_through = snapshot
            .payload
            .slot_paid_through
            .as_ref()
            .filter(|m| !m.is_empty())
            .cloned();
        let scope_attrs = snapshot
            .payload
            .scope_attrs
            .as_ref()
            .filter(|m| !m.is_empty())
            .cloned();

        let schema = if effective_product_code.is_some() {
            AXLIC_PAYLOAD_SCHEMA_V1_1
        } else {
            AXLIC_PAYLOAD_SCHEMA_V1
        };

        let payload = EnvelopePayloadV1 {
            schema: schema.to_owned(),
            product_code: effective_product_code.clone(),
            edition: effective_edition,
            envelope_id: params.envelope_id.clone(),
            envelope_seq: next_seq,
            account_id: snapshot.payload.account_id.clone(),
            issued_at: params.issued_at.clone(),
            plane_a_instance: PlaneAInstanceV1 {
                contour: params.contour,
                instance_id: params.instance_id.clone(),
                lease_mode: params.lease_mode,
                expires_at: params.expires_at.clone(),
                paid_through_period: params.paid_through_period.clone(),
                grace_days: params.grace_days,
                warn_before_days: params.warn_before_days,
                monotonic_clock_anchor_epoch_sec: params.monotonic_clock_anchor_epoch_sec,
                hw_binding: params.hw_binding.clone(),
                hub_identity_pub_key: params.hub_identity_pub_key.clone(),
                online_lease_until: params.online_lease_until.clone(),
                activation_hold_until: params.activation_hold_until.clone(),
                rebind_lineage_parent: params.rebind_lineage_parent.clone(),
            },
            plane_b_regcontent: PlaneBRegcontentV1 {
                channels: params.channels.clone(),
                updates_until: params.updates_until.clone(),
                law_watch_deltas_enabled: params.law_watch_deltas_enabled,
                delivery_channel: params
                    .tks_submission_provider
                    .as_delivery_channel()
                    .to_owned(),
                tks_submission_orgs_quota: params.tks_submission_orgs_quota,
                stale_pack_read_write_allowed: true,
            },
            plane_c_tariffler: PlaneCTarifflerV1 {
                assignment_revision_id: snapshot.payload.assignment_revision_id.clone(),
                tariffler_policy_epoch: snapshot.payload.policy_epoch,
                funding_mode: snapshot.payload.funding_mode,
                active_slots: snapshot.payload.active_slots.clone(),
                slot_paid_through,
                airgap_local_ai_ed25519_pub: snapshot.payload.airgap_local_ai_ed25519_pub.clone(),
                quotas: snapshot.payload.quotas.clone(),
                scope_key: snapshot.payload.scope_key.clone(),
                scope_attrs,
            },
        };

        let payload_jcs_bytes = canonicalize_jcs_bytes(&payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("payload JCS error: {e}"),
            )
        })?;
        let signature = self.issuer_signing_key.sign(&payload_jcs_bytes);
        let sig_b64 = B64_STANDARD.encode(signature.to_bytes());

        let env = AxiomaEntitlementEnvelopeV1 {
            envelope_version: 1,
            key_id: self.issuer_key_id.clone(),
            payload,
            signature_ed25519: sig_b64,
        };
        let env_jcs = canonicalize_jcs_string(&env).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("envelope JCS error: {e}"),
            )
        })?;

        let mut verify_ring = TrustedKeyRing::empty();
        verify_ring.insert(self.issuer_key_id.clone(), self.issuer_verifying_key());
        let opts = match effective_product_code.as_deref() {
            Some(code) => AxlicVerifyOptions::for_product(code),
            None => AxlicVerifyOptions::legacy_v1_unscoped(),
        };
        parse_and_verify_axlic_with_options(&env_jcs, &verify_ring, None, opts)
    }

    /// Signs a [`TarifflerSnapshotPayloadV1`] using a Tariffler signing key (helper for CP/tests).
    pub fn sign_tariffler_snapshot(
        tariffler_key_id: impl Into<String>,
        tariffler_sk: &SigningKey,
        payload: TarifflerSnapshotPayloadV1,
    ) -> Result<TarifflerSignedSnapshotV1, ProblemDetails> {
        let bytes = canonicalize_jcs_bytes(&payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("Tariffler snapshot JCS error: {e}"),
            )
        })?;
        let sig = tariffler_sk.sign(&bytes);
        Ok(TarifflerSignedSnapshotV1 {
            tariffler_key_id: tariffler_key_id.into(),
            payload,
            signature_ed25519: B64_STANDARD.encode(sig.to_bytes()),
            wire_signed: None,
        })
    }
}

/// Helper serializing an arbitrary JCS payload into a signed `.axlic` envelope using `signing_key`.
pub fn sign_payload_value_as_axlic(
    key_id: &str,
    signing_key: &SigningKey,
    payload: &Value,
    verify_ring: &TrustedKeyRing,
) -> Result<VerifiedAxlicEnvelope, ProblemDetails> {
    let payload_jcs = canonicalize_jcs_bytes(payload).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("payload JCS error: {e}"),
        )
    })?;
    let sig = signing_key.sign(&payload_jcs);
    let sig_b64 = B64_STANDARD.encode(sig.to_bytes());
    let env_val = json!({
        "envelopeVersion": 1,
        "keyId": key_id,
        "payload": payload,
        "signatureEd25519": sig_b64,
    });
    let env_jcs = canonicalize_jcs_string(&env_val).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("envelope JCS error: {e}"),
        )
    })?;
    parse_and_verify_axlic_with_options(
        &env_jcs,
        verify_ring,
        None,
        AxlicVerifyOptions::legacy_v1_unscoped(),
    )
}

/// Lifecycle status of a durable license issuance record (`S05` / `Y4`).
///
/// Separates preparation, committed issuance, delivery, confirmed activation, and revocation
/// so delivery is never treated as activation and revoked grants are never activated.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IssuanceStatus {
    /// Attempting to prepare and sign a license; not yet committed.
    Preparing,
    /// License envelope is durably committed in the single issuer's journal.
    Issued,
    /// Immutable issued envelope has been delivered to the recipient (not yet activated).
    Delivered,
    /// Recipient explicitly confirmed installation/activation of the issued envelope.
    Activated,
    /// Basis was revoked; historical receipt is retained and must never be delivered/activated.
    Revoked,
}

impl IssuanceStatus {
    /// Cabinet-visible Russian lifecycle label distinguishing preparation, issuance, and opening.
    #[must_use]
    pub const fn display_label(self) -> &'static str {
        match self {
            Self::Preparing => "Подготавливаем",
            Self::Issued | Self::Delivered => "Выдано",
            Self::Activated => "Можно открыть",
            Self::Revoked => "Отозвано",
        }
    }

    /// Returns `true` only after explicit recipient activation confirmation.
    #[must_use]
    pub const fn can_open(self) -> bool {
        matches!(self, Self::Activated)
    }

    /// Returns `true` if the issuance has been revoked.
    #[must_use]
    pub const fn is_revoked(self) -> bool {
        matches!(self, Self::Revoked)
    }
}

/// Caller metadata binding an issuance attempt to a stable idempotency identity (`S05`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IssuanceRequest {
    /// Isolation scope (space / tenant / organization).
    pub scope: String,
    /// Issuance kind discriminator (e.g. `axlic_license`).
    pub issue_kind: String,
    /// Stable idempotency key for this issuance intent within `scope`.
    pub operation_key: String,
    /// Target recipient / installation identifier.
    pub recipient_id: String,
    /// RFC 3339 UTC timestamp when the attempt was initiated.
    pub requested_at: String,
}

/// Committed immutable license fields written atomically when transitioning `Preparing -> Issued`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommitIssuedFields {
    /// Issued `.axlic` envelope identifier.
    pub envelope_id: String,
    /// Monotonic `.axlic` envelope sequence number.
    pub envelope_seq: i64,
    /// Lowercase hex SHA-256 of the immutable canonical `.axlic` envelope JCS bytes.
    pub envelope_sha256: String,
    /// Immutable RFC 8785 JCS representation of the signed `.axlic` envelope.
    pub signed_envelope_jcs: String,
    /// Original committed license expiry (never extended on replay).
    pub expires_at: Option<String>,
    /// RFC 3339 UTC timestamp of the committed issuance.
    pub issued_at: String,
}

/// Durable journal record linking a separate `S04` Tariffler snapshot receipt to the single
/// Control Plane issuer's license receipt and separate recipient activation confirmation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IssuanceReceipt {
    /// Isolation scope (space / tenant / organization).
    pub scope: String,
    /// Issuance kind discriminator.
    pub issue_kind: String,
    /// Idempotency key within `scope`.
    pub operation_key: String,
    /// Lowercase hex SHA-256 fingerprint of the canonical request, snapshot receipt, and params.
    pub request_fingerprint_sha256: String,
    /// Pinned single-issuer key ID (a second issuer cannot take over this key).
    pub issuer_key_id: String,
    /// Target recipient / installation identifier.
    pub recipient_id: String,
    /// `Tariffler` assignment revision ID underpinning this issuance.
    pub basis_revision_id: String,
    /// `Tariffler` policy epoch underpinning this issuance.
    pub policy_epoch: i64,
    /// Current lifecycle state.
    pub status: IssuanceStatus,
    /// Lowercase hex SHA-256 of the separate `S04` Tariffler snapshot receipt.
    pub tariffler_snapshot_sha256: String,
    /// Issued `.axlic` envelope identifier (present once committed).
    pub envelope_id: Option<String>,
    /// Monotonic `.axlic` envelope sequence number (present once committed).
    pub envelope_seq: Option<i64>,
    /// Lowercase hex SHA-256 of the issuer's separate `.axlic` receipt (present once committed).
    pub envelope_sha256: Option<String>,
    /// Immutable signed `.axlic` envelope JCS bytes (present once committed).
    pub signed_envelope_jcs: Option<String>,
    /// Committed expiry timestamp (never extended on replay/conflict).
    pub expires_at: Option<String>,
    /// Timestamp when the attempt entered `Preparing`.
    pub requested_at: String,
    /// Timestamp when the license was committed (`Issued`).
    pub issued_at: Option<String>,
    /// Timestamp when the immutable license was first delivered (`Delivered`).
    pub delivered_at: Option<String>,
    /// Separate recipient installation confirmation receipt ID (`Activated`).
    pub activation_receipt_id: Option<String>,
    /// Timestamp when the recipient confirmed activation (`Activated`).
    pub activated_at: Option<String>,
    /// Timestamp when the issuance basis was revoked (`Revoked`).
    pub revoked_at: Option<String>,
    /// Reason recorded on revocation (`Revoked`).
    pub revocation_reason: Option<String>,
}

impl IssuanceReceipt {
    /// Cabinet-visible Russian label derived from `status`.
    #[must_use]
    pub const fn display_label(&self) -> &'static str {
        self.status.display_label()
    }

    /// Returns `true` only when the recipient confirmed activation and the grant is not revoked.
    #[must_use]
    pub const fn can_open(&self) -> bool {
        self.status.can_open()
    }
}

/// Decision returned by [`IssuanceJournalStore::begin_or_lookup`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BeginIssuanceDecision {
    /// No prior record existed; `preparing` was durably inserted.
    Inserted(IssuanceReceipt),
    /// A record already existed for `(scope, operation_key)`.
    Existing(IssuanceReceipt),
}

/// Result of [`AxlicIssuerService::issue_with_journal`].
#[derive(Debug, Clone)]
pub struct IssuanceOutcome {
    /// Authoritative durable journal receipt (new or recovered).
    pub receipt: IssuanceReceipt,
    /// `true` when recovered from an existing committed record without re-signing.
    pub replayed: bool,
    /// Verified `.axlic` envelope matching `receipt.signed_envelope_jcs` when committed.
    pub verified_envelope: Option<VerifiedAxlicEnvelope>,
}

/// Atomic durable journal store contract for single-issuer license issuance (`S05`).
pub trait IssuanceJournalStore: Send + Sync {
    /// Atomically look up `(scope, operation_key)` or insert the `Preparing` record.
    fn begin_or_lookup(
        &self,
        preparing: IssuanceReceipt,
    ) -> Result<BeginIssuanceDecision, ProblemDetails>;

    /// Atomically commit `Preparing -> Issued` for matching fingerprint and issuer key ID.
    fn commit_issued(
        &self,
        scope: &str,
        operation_key: &str,
        request_fingerprint_sha256: &str,
        issuer_key_id: &str,
        issued: CommitIssuedFields,
    ) -> Result<IssuanceReceipt, ProblemDetails>;

    /// Transition `Issued -> Delivered` or idempotently return an existing `Delivered`/`Activated` receipt.
    fn mark_delivered(
        &self,
        scope: &str,
        operation_key: &str,
        delivered_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails>;

    /// Transition `Delivered -> Activated` using a separate recipient confirmation receipt ID.
    fn confirm_activation(
        &self,
        scope: &str,
        operation_key: &str,
        activation_receipt_id: &str,
        activated_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails>;

    /// Revoke an issuance while retaining its historical snapshot and envelope receipts verbatim.
    fn revoke(
        &self,
        scope: &str,
        operation_key: &str,
        revoked_at: &str,
        reason: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails>;

    /// Look up an issuance record by `(scope, operation_key)`.
    fn get(
        &self,
        scope: &str,
        operation_key: &str,
    ) -> Result<Option<IssuanceReceipt>, ProblemDetails>;

    /// List all issuance records inside `scope` in deterministic key order.
    fn list_by_scope(&self, scope: &str) -> Result<Vec<IssuanceReceipt>, ProblemDetails>;
}

/// Serializable reference [`IssuanceJournalStore`] enforcing all `S05` / `Y4` invariants.
///
/// Supports `export_json` / `import_json` so restart recovery can be tested against a brand-new
/// issuer and journal instance without mutating historical records.
#[derive(Debug, Default)]
pub struct InMemoryIssuanceJournal {
    records: Mutex<BTreeMap<(String, String), IssuanceReceipt>>,
}

impl InMemoryIssuanceJournal {
    /// Creates an empty journal.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Exports all journal records as deterministic canonical JSON.
    pub fn export_json(&self) -> Result<String, ProblemDetails> {
        let guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code(
                "axioma.internal.error",
                "issuance journal mutex poisoned during export",
            )
        })?;
        let values: Vec<&IssuanceReceipt> = guard.values().collect();
        canonicalize_jcs_string(&values).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to serialize issuance journal: {e}"),
            )
        })
    }

    /// Rehydrates a journal from JSON produced by [`Self::export_json`].
    pub fn import_json(raw: &str) -> Result<Self, ProblemDetails> {
        let values: Vec<IssuanceReceipt> = serde_json::from_str(raw).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to deserialize issuance journal: {e}"),
            )
        })?;
        let mut map = BTreeMap::new();
        for rec in values {
            let key = (rec.scope.clone(), rec.operation_key.clone());
            if map.insert(key, rec).is_some() {
                return Err(ProblemDetails::from_code(
                    "axioma.license.issuance_conflict",
                    "duplicate (scope, operationKey) entry in issuance journal snapshot",
                ));
            }
        }
        Ok(Self {
            records: Mutex::new(map),
        })
    }
}

impl IssuanceJournalStore for InMemoryIssuanceJournal {
    fn begin_or_lookup(
        &self,
        preparing: IssuanceReceipt,
    ) -> Result<BeginIssuanceDecision, ProblemDetails> {
        let mut guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        let key = (preparing.scope.clone(), preparing.operation_key.clone());
        if let Some(existing) = guard.get(&key) {
            return Ok(BeginIssuanceDecision::Existing(existing.clone()));
        }
        guard.insert(key, preparing.clone());
        Ok(BeginIssuanceDecision::Inserted(preparing))
    }

    fn commit_issued(
        &self,
        scope: &str,
        operation_key: &str,
        request_fingerprint_sha256: &str,
        issuer_key_id: &str,
        issued: CommitIssuedFields,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        let mut guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        let key = (scope.to_owned(), operation_key.to_owned());
        let Some(rec) = guard.get_mut(&key) else {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_found",
                format!("no issuance record for ({scope}, {operation_key})"),
            ));
        };
        if rec.issuer_key_id != issuer_key_id {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_conflict",
                format!(
                    "issuance ({scope}, {operation_key}) is pinned to issuer `{}` and cannot be taken over by `{issuer_key_id}`",
                    rec.issuer_key_id
                ),
            ));
        }
        if rec.request_fingerprint_sha256 != request_fingerprint_sha256 {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_conflict",
                format!(
                    "issuance ({scope}, {operation_key}) fingerprint conflict on commit; original expiry and record preserved"
                ),
            ));
        }
        if rec.status.is_revoked() {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_revoked",
                format!("issuance ({scope}, {operation_key}) was revoked before commit"),
            ));
        }
        if !matches!(rec.status, IssuanceStatus::Preparing) {
            return Ok(rec.clone());
        }
        rec.status = IssuanceStatus::Issued;
        rec.envelope_id = Some(issued.envelope_id);
        rec.envelope_seq = Some(issued.envelope_seq);
        rec.envelope_sha256 = Some(issued.envelope_sha256);
        rec.signed_envelope_jcs = Some(issued.signed_envelope_jcs);
        rec.expires_at = issued.expires_at;
        rec.issued_at = Some(issued.issued_at);
        Ok(rec.clone())
    }

    fn mark_delivered(
        &self,
        scope: &str,
        operation_key: &str,
        delivered_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        let mut guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        let key = (scope.to_owned(), operation_key.to_owned());
        let Some(rec) = guard.get_mut(&key) else {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_found",
                format!("no issuance record for ({scope}, {operation_key})"),
            ));
        };
        match rec.status {
            IssuanceStatus::Revoked => Err(ProblemDetails::from_code(
                "axioma.license.issuance_revoked",
                format!("issuance ({scope}, {operation_key}) is revoked and must not be delivered"),
            )),
            IssuanceStatus::Preparing => Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_committed",
                format!("issuance ({scope}, {operation_key}) is not committed yet"),
            )),
            IssuanceStatus::Issued => {
                rec.status = IssuanceStatus::Delivered;
                rec.delivered_at = Some(delivered_at.to_owned());
                Ok(rec.clone())
            }
            IssuanceStatus::Delivered | IssuanceStatus::Activated => Ok(rec.clone()),
        }
    }

    fn confirm_activation(
        &self,
        scope: &str,
        operation_key: &str,
        activation_receipt_id: &str,
        activated_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        if activation_receipt_id.trim().is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "activation_receipt_id must be non-empty",
            ));
        }
        let mut guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        let key = (scope.to_owned(), operation_key.to_owned());
        let Some(rec) = guard.get_mut(&key) else {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_found",
                format!("no issuance record for ({scope}, {operation_key})"),
            ));
        };
        match rec.status {
            IssuanceStatus::Revoked => Err(ProblemDetails::from_code(
                "axioma.license.issuance_revoked",
                format!("issuance ({scope}, {operation_key}) is revoked and cannot be activated"),
            )),
            IssuanceStatus::Preparing | IssuanceStatus::Issued => Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_delivered",
                format!(
                    "issuance ({scope}, {operation_key}) must be delivered before activation confirmation"
                ),
            )),
            IssuanceStatus::Delivered => {
                rec.status = IssuanceStatus::Activated;
                rec.activation_receipt_id = Some(activation_receipt_id.to_owned());
                rec.activated_at = Some(activated_at.to_owned());
                Ok(rec.clone())
            }
            IssuanceStatus::Activated => {
                if rec.activation_receipt_id.as_deref() == Some(activation_receipt_id) {
                    Ok(rec.clone())
                } else {
                    Err(ProblemDetails::from_code(
                        "axioma.license.issuance_conflict",
                        format!(
                            "issuance ({scope}, {operation_key}) is already activated with a different receipt"
                        ),
                    ))
                }
            }
        }
    }

    fn revoke(
        &self,
        scope: &str,
        operation_key: &str,
        revoked_at: &str,
        reason: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        let mut guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        let key = (scope.to_owned(), operation_key.to_owned());
        let Some(rec) = guard.get_mut(&key) else {
            return Err(ProblemDetails::from_code(
                "axioma.license.issuance_not_found",
                format!("no issuance record for ({scope}, {operation_key})"),
            ));
        };
        if !rec.status.is_revoked() {
            rec.status = IssuanceStatus::Revoked;
            rec.revoked_at = Some(revoked_at.to_owned());
            rec.revocation_reason = Some(reason.to_owned());
        }
        Ok(rec.clone())
    }

    fn get(
        &self,
        scope: &str,
        operation_key: &str,
    ) -> Result<Option<IssuanceReceipt>, ProblemDetails> {
        let guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        Ok(guard
            .get(&(scope.to_owned(), operation_key.to_owned()))
            .cloned())
    }

    fn list_by_scope(&self, scope: &str) -> Result<Vec<IssuanceReceipt>, ProblemDetails> {
        let guard = self.records.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.internal.error", "issuance journal mutex poisoned")
        })?;
        Ok(guard
            .values()
            .filter(|rec| rec.scope == scope)
            .cloned()
            .collect())
    }
}

fn sha256_hex(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    hex::encode(digest)
}

impl AxlicIssuerService {
    /// Returns the SHA-256 hex digest of the separate `S04` Tariffler snapshot receipt.
    pub fn compute_tariffler_snapshot_sha256(
        snapshot: &TarifflerSignedSnapshotV1,
    ) -> Result<String, ProblemDetails> {
        if let Some(ref wire) = snapshot.wire_signed
            && let Some(ref raw_sha) = wire.raw_sha256
        {
            return Ok(raw_sha.clone());
        }
        let canonical = canonicalize_jcs_bytes(snapshot).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("Tariffler snapshot JCS error: {e}"),
            )
        })?;
        Ok(sha256_hex(&canonical))
    }

    /// Computes `(request_fingerprint_sha256, tariffler_snapshot_sha256)` over canonical JCS.
    pub fn compute_issuance_request_fingerprint(
        request: &IssuanceRequest,
        snapshot: &TarifflerSignedSnapshotV1,
        params: &AxlicIssueParams,
    ) -> Result<(String, String), ProblemDetails> {
        let snapshot_sha = Self::compute_tariffler_snapshot_sha256(snapshot)?;
        let fp_input = json!({
            "scope": request.scope,
            "issueKind": request.issue_kind,
            "operationKey": request.operation_key,
            "recipientId": request.recipient_id,
            "tarifflerSnapshotSha256": snapshot_sha,
            "basisRevisionId": snapshot.payload.assignment_revision_id,
            "policyEpoch": snapshot.payload.policy_epoch,
            "productCode": params.product_code,
            "edition": params.edition,
            "envelopeId": params.envelope_id,
            "previousEnvelopeSeq": params.previous_envelope_seq,
            "issuedAt": params.issued_at,
            "contour": params.contour,
            "instanceId": params.instance_id,
            "leaseMode": params.lease_mode,
            "expiresAt": params.expires_at,
            "paidThroughPeriod": params.paid_through_period,
            "graceDays": params.grace_days,
            "warnBeforeDays": params.warn_before_days,
            "monotonicClockAnchorEpochSec": params.monotonic_clock_anchor_epoch_sec,
            "hwBinding": params.hw_binding,
            "hubIdentityPubKey": params.hub_identity_pub_key,
            "onlineLeaseUntil": params.online_lease_until,
            "activationHoldUntil": params.activation_hold_until,
            "rebindLineageParent": params.rebind_lineage_parent,
            "channels": params.channels,
            "updatesUntil": params.updates_until,
            "lawWatchDeltasEnabled": params.law_watch_deltas_enabled,
            "tksSubmissionProvider": params.tks_submission_provider.as_delivery_channel(),
            "tksSubmissionOrgsQuota": params.tks_submission_orgs_quota,
        });
        let fp_bytes = canonicalize_jcs_bytes(&fp_input).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("issuance request fingerprint JCS error: {e}"),
            )
        })?;
        Ok((sha256_hex(&fp_bytes), snapshot_sha))
    }

    /// Executes crash-recoverable single-issuer license issuance bound to `journal` (`S05` / `Y4`).
    ///
    /// - Same `(scope, operation_key)` + different body/basis/expiry → conflict (`axioma.license.issuance_conflict`),
    ///   without mutating the existing record or extending its expiry.
    /// - Different `issuer_key_id` for the same key → conflict (single issuer enforced).
    /// - `Revoked` record → refused (`axioma.license.issuance_revoked`), never delivered/activated.
    /// - `Preparing` record (crash before commit) → completes signing & commits the single record.
    /// - `Issued`/`Delivered`/`Activated` (crash after commit or after delivery) → returns the
    ///   existing immutable receipt without re-signing, bumping `envelopeSeq`, or extending expiry.
    pub fn issue_with_journal(
        &self,
        journal: &dyn IssuanceJournalStore,
        request: &IssuanceRequest,
        snapshot: &TarifflerSignedSnapshotV1,
        params: &AxlicIssueParams,
    ) -> Result<IssuanceOutcome, ProblemDetails> {
        if request.scope.trim().is_empty()
            || request.issue_kind.trim().is_empty()
            || request.operation_key.trim().is_empty()
            || request.recipient_id.trim().is_empty()
        {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "issuance request requires non-empty scope, issue_kind, operation_key, and recipient_id",
            ));
        }

        let (request_fp, snapshot_sha) =
            Self::compute_issuance_request_fingerprint(request, snapshot, params)?;
        let preparing = IssuanceReceipt {
            scope: request.scope.clone(),
            issue_kind: request.issue_kind.clone(),
            operation_key: request.operation_key.clone(),
            request_fingerprint_sha256: request_fp.clone(),
            issuer_key_id: self.issuer_key_id.clone(),
            recipient_id: request.recipient_id.clone(),
            basis_revision_id: snapshot.payload.assignment_revision_id.clone(),
            policy_epoch: snapshot.payload.policy_epoch,
            status: IssuanceStatus::Preparing,
            tariffler_snapshot_sha256: snapshot_sha,
            envelope_id: None,
            envelope_seq: None,
            envelope_sha256: None,
            signed_envelope_jcs: None,
            expires_at: params.expires_at.clone(),
            requested_at: request.requested_at.clone(),
            issued_at: None,
            delivered_at: None,
            activation_receipt_id: None,
            activated_at: None,
            revoked_at: None,
            revocation_reason: None,
        };

        let decision = journal.begin_or_lookup(preparing)?;
        if let BeginIssuanceDecision::Existing(existing) = decision {
            if existing.issuer_key_id != self.issuer_key_id {
                return Err(ProblemDetails::from_code(
                    "axioma.license.issuance_conflict",
                    format!(
                        "issuance ({}, {}) is pinned to issuer `{}` and cannot be processed by second issuer `{}`",
                        request.scope,
                        request.operation_key,
                        existing.issuer_key_id,
                        self.issuer_key_id
                    ),
                ));
            }
            if existing.request_fingerprint_sha256 != request_fp {
                return Err(ProblemDetails::from_code(
                    "axioma.license.issuance_conflict",
                    format!(
                        "idempotency conflict for ({}, {}): request body/basis differs from existing record; expiry unchanged",
                        request.scope, request.operation_key
                    ),
                ));
            }
            if existing.status.is_revoked() {
                return Err(ProblemDetails::from_code(
                    "axioma.license.issuance_revoked",
                    format!(
                        "issuance ({}, {}) is revoked and cannot be re-issued or activated as active",
                        request.scope, request.operation_key
                    ),
                ));
            }
            if !matches!(existing.status, IssuanceStatus::Preparing) {
                let Some(jcs) = existing.signed_envelope_jcs.as_deref() else {
                    return Err(ProblemDetails::from_code(
                        "axioma.internal.error",
                        format!(
                            "committed issuance ({}, {}) is missing signed_envelope_jcs in journal",
                            request.scope, request.operation_key
                        ),
                    ));
                };
                let mut ring = TrustedKeyRing::empty();
                ring.insert(self.issuer_key_id.clone(), self.issuer_verifying_key());
                let eff_product = params
                    .product_code
                    .as_deref()
                    .or(snapshot.payload.product_code.as_deref());
                let opts = match eff_product {
                    Some(code) => AxlicVerifyOptions::for_product(code),
                    None => AxlicVerifyOptions::legacy_v1_unscoped(),
                };
                let verified_envelope =
                    parse_and_verify_axlic_with_options(jcs, &ring, None, opts)?;
                return Ok(IssuanceOutcome {
                    receipt: existing,
                    replayed: true,
                    verified_envelope: Some(verified_envelope),
                });
            }
        }

        let verified = self.compile_and_sign(snapshot, params)?;
        let envelope_sha256 = sha256_hex(verified.envelope_jcs.as_bytes());
        let committed = journal.commit_issued(
            &request.scope,
            &request.operation_key,
            &request_fp,
            &self.issuer_key_id,
            CommitIssuedFields {
                envelope_id: verified.envelope.payload.envelope_id.clone(),
                envelope_seq: verified.envelope.payload.envelope_seq,
                envelope_sha256,
                signed_envelope_jcs: verified.envelope_jcs.clone(),
                expires_at: verified
                    .envelope
                    .payload
                    .plane_a_instance
                    .expires_at
                    .clone(),
                issued_at: verified.envelope.payload.issued_at.clone(),
            },
        )?;

        Ok(IssuanceOutcome {
            receipt: committed,
            replayed: false,
            verified_envelope: Some(verified),
        })
    }

    /// Delivers a committed issuance receipt without marking it activated (`Issued -> Delivered`).
    pub fn deliver_from_journal(
        journal: &dyn IssuanceJournalStore,
        scope: &str,
        operation_key: &str,
        delivered_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        journal.mark_delivered(scope, operation_key, delivered_at)
    }

    /// Records the separate recipient installation confirmation (`Delivered -> Activated`).
    pub fn confirm_activation(
        journal: &dyn IssuanceJournalStore,
        scope: &str,
        operation_key: &str,
        activation_receipt_id: &str,
        activated_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        journal.confirm_activation(scope, operation_key, activation_receipt_id, activated_at)
    }

    /// Marks an issuance revoked while keeping immutable historical receipts intact.
    pub fn revoke_issuance(
        journal: &dyn IssuanceJournalStore,
        scope: &str,
        operation_key: &str,
        revoked_at: &str,
        reason: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        journal.revoke(scope, operation_key, revoked_at, reason)
    }
}
