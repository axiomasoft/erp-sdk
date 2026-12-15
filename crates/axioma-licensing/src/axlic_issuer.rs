//! Single-signer `AxlicIssuerService` compiling Plane C `SignedSnapshot` (`entitlement.snapshot.v1`)
//! from `Tariffler` with Plane A and Plane B into a canonical RFC 8785 JCS + `PureEdDSA Ed25519`
//! `.axlic` (`v1` / `v1.1`) envelope (`Tariffler` never signs `.axlic` directly).

use std::collections::{BTreeMap, BTreeSet};

use axioma_core::{ProblemDetails, canonicalize_jcs_bytes, canonicalize_jcs_string};
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64_STANDARD;
use ed25519_dalek::{Signature, Signer as _, SigningKey};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error as _};
use serde_json::{Map, Value, json};

use crate::envelope_codec::{
    AXLIC_PAYLOAD_SCHEMA_V1, AXLIC_PAYLOAD_SCHEMA_V1_1, AxiomaEntitlementEnvelopeV1,
    AxlicVerifyOptions, EnvelopePayloadV1, FundingMode, HwBindingV1, InstanceContour, LeaseMode,
    PlaneAInstanceV1, PlaneBRegcontentV1, PlaneCQuotasV1, PlaneCTarifflerV1, TksSubmissionProvider,
    TrustedKeyRing, VerifiedAxlicEnvelope, parse_and_verify_axlic_with_options,
};

#[derive(Debug, Clone)]
struct WireSignedPayload {
    raw_value: Value,
    declared_canonical_json: Option<String>,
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

impl<'de> Deserialize<'de> for TarifflerSignedSnapshotV1 {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let root = Value::deserialize(deserializer)?;
        let obj = root
            .as_object()
            .ok_or_else(|| D::Error::custom("TarifflerSignedSnapshotV1 must be a JSON object"))?;

        let tariffler_key_id = first_str(obj, &["tarifflerKeyId", "key_id"])
            .ok_or_else(|| D::Error::custom("missing tarifflerKeyId / key_id"))?;
        let signature_ed25519 = first_str(obj, &["signatureEd25519", "signature"])
            .ok_or_else(|| D::Error::custom("missing signatureEd25519 / signature"))?;
        let declared_canonical_json = obj
            .get("canonical_json")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned);

        let raw_payload = obj
            .get("payload")
            .cloned()
            .ok_or_else(|| D::Error::custom("missing Tariffler snapshot payload"))?;
        let payload = parse_tariffler_payload_value(&raw_payload).map_err(D::Error::custom)?;

        Ok(Self {
            tariffler_key_id,
            payload: payload.clone(),
            signature_ed25519,
            wire_signed: Some(Box::new(WireSignedPayload {
                raw_value: raw_payload,
                declared_canonical_json,
                baseline_payload: Box::new(payload),
            })),
        })
    }
}

fn first_str(obj: &Map<String, Value>, keys: &[&str]) -> Option<String> {
    for k in keys {
        if let Some(s) = obj.get(*k).and_then(Value::as_str) {
            return Some(s.to_owned());
        }
    }
    None
}

fn first_val<'a>(obj: &'a Map<String, Value>, keys: &[&str]) -> Option<&'a Value> {
    keys.iter().find_map(|k| obj.get(*k))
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

fn parse_tariffler_quotas_value(val: &Value) -> Result<PlaneCQuotasV1, String> {
    let obj = val
        .as_object()
        .ok_or_else(|| "Tariffler quotas must be a JSON object".to_owned())?;
    let max_active_orgs = decode_optional_u32(
        first_val(obj, &["maxActiveOrgs", "max_active_orgs"]),
        "maxActiveOrgs",
    )?;
    let max_concurrent_seats = decode_optional_u32(
        first_val(obj, &["maxConcurrentSeats", "max_concurrent_seats"]),
        "maxConcurrentSeats",
    )?;
    let max_active_venues = decode_optional_u32(
        first_val(obj, &["maxActiveVenues", "max_active_venues"]),
        "maxActiveVenues",
    )?;
    let max_storage_bytes = first_str(obj, &["maxStorageBytes", "max_storage_bytes"])
        .ok_or_else(|| "quotas missing maxStorageBytes / max_storage_bytes".to_owned())?;
    let monthly_ai_credits_minor =
        first_str(obj, &["monthlyAiCreditsMinor", "monthly_ai_credits_minor"]).ok_or_else(
            || "quotas missing monthlyAiCreditsMinor / monthly_ai_credits_minor".to_owned(),
        )?;

    let mut extra_quotas = BTreeMap::new();
    if let Some(extra_val) = first_val(obj, &["extraQuotas", "extra_quotas", "productLimits"])
        && !extra_val.is_null()
    {
        extra_quotas = serde_json::from_value(extra_val.clone())
            .map_err(|e| format!("invalid extraQuotas / extra_quotas map: {e}"))?;
    }

    Ok(PlaneCQuotasV1 {
        max_active_orgs,
        max_concurrent_seats,
        max_active_venues,
        max_storage_bytes,
        monthly_ai_credits_minor,
        extra_quotas,
    })
}

fn parse_tariffler_payload_value(raw: &Value) -> Result<TarifflerSnapshotPayloadV1, String> {
    let obj = raw
        .as_object()
        .ok_or_else(|| "Tariffler snapshot payload must be a JSON object".to_owned())?;

    let schema = obj
        .get("schema")
        .and_then(Value::as_str)
        .ok_or_else(|| "Tariffler payload missing schema".to_owned())?
        .to_owned();
    let product_code = first_str(obj, &["productCode", "product_code"]);
    let edition = first_str(obj, &["edition"]);

    let account_id = first_str(obj, &["accountId", "account_id"])
        .or_else(|| {
            obj.get("subject")
                .and_then(Value::as_object)
                .and_then(|s| s.get("external_id").or_else(|| s.get("externalId")))
                .and_then(Value::as_str)
                .map(ToOwned::to_owned)
        })
        .ok_or_else(|| "Tariffler payload missing accountId / subject.external_id".to_owned())?;

    let assignment_revision_id =
        first_str(obj, &["assignmentRevisionId", "assignment_revision_id"])
            .ok_or_else(|| "Tariffler payload missing assignmentRevisionId".to_owned())?;

    let policy_epoch = first_val(obj, &["policyEpoch", "policy_epoch"])
        .and_then(Value::as_i64)
        .ok_or_else(|| "Tariffler payload missing policyEpoch".to_owned())?;

    let funding_mode: FundingMode = serde_json::from_value(
        first_val(obj, &["fundingMode", "funding_mode"])
            .cloned()
            .ok_or_else(|| "Tariffler payload missing fundingMode".to_owned())?,
    )
    .map_err(|e| format!("invalid fundingMode: {e}"))?;

    let active_slots: BTreeSet<String> = serde_json::from_value(
        first_val(obj, &["activeSlots", "active_slots"])
            .cloned()
            .ok_or_else(|| "Tariffler payload missing activeSlots".to_owned())?,
    )
    .map_err(|e| format!("invalid activeSlots: {e}"))?;

    let slot_paid_through: Option<BTreeMap<String, String>> =
        match first_val(obj, &["slotPaidThrough", "slot_paid_through"]) {
            None | Some(Value::Null) => None,
            Some(v) => Some(
                serde_json::from_value(v.clone())
                    .map_err(|e| format!("invalid slotPaidThrough: {e}"))?,
            ),
        };

    let airgap_local_ai_ed25519_pub = first_str(
        obj,
        &["airgapLocalAiEd25519Pub", "airgap_local_ai_ed25519_pub"],
    )
    .or_else(|| {
        obj.get("metadata")
            .and_then(Value::as_object)
            .and_then(|m| {
                m.get("airgapLocalAiEd25519Pub")
                    .or_else(|| m.get("airgap_local_ai_ed25519_pub"))
            })
            .and_then(Value::as_str)
            .map(ToOwned::to_owned)
    });

    let quotas_val = obj
        .get("quotas")
        .ok_or_else(|| "Tariffler payload missing quotas".to_owned())?;
    let quotas = parse_tariffler_quotas_value(quotas_val)?;

    let scope_key = first_str(obj, &["scopeKey", "scope_key"]);
    let scope_attrs: Option<BTreeMap<String, String>> =
        match first_val(obj, &["scopeAttrs", "scope_attrs"]) {
            None | Some(Value::Null) => None,
            Some(v) => Some(
                serde_json::from_value(v.clone())
                    .map_err(|e| format!("invalid scopeAttrs: {e}"))?,
            ),
        };

    Ok(TarifflerSnapshotPayloadV1 {
        schema,
        product_code,
        edition,
        account_id,
        assignment_revision_id,
        policy_epoch,
        funding_mode,
        active_slots,
        slot_paid_through,
        airgap_local_ai_ed25519_pub,
        quotas,
        scope_key,
        scope_attrs,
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
