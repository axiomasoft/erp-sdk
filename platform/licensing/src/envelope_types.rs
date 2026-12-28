//! Schema types for `AxiomaEntitlementEnvelope v1` / `v1.1` (`.axlic`).

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

/// Canonical schema version identifiers for signed `.axlic` payloads.
pub const AXLIC_PAYLOAD_SCHEMA_V1: &str = "axioma.entitlement.envelope.v1";

/// Canonical schema version identifier for `.axlic` v1.1 (`productCode`-scoped).
pub const AXLIC_PAYLOAD_SCHEMA_V1_1: &str = "axioma.entitlement.envelope.v1.1";

/// Maximum safe integer representable losslessly in IEEE-754 / RFC 8785 JCS.
const MAX_SAFE_JCS_INT: u64 = 9_007_199_254_740_991;

/// Seven canonical Plane A deployment contours.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum InstanceContour {
    /// Local encrypted SQLite workstation.
    StandaloneSolo,
    /// Cloud Shared PG Pod or small On-Prem server.
    SmbTeam,
    /// Dedicated PG 19 database for holding.
    CorpHolding,
    /// B2B2C accounting firm partner wholesale pool.
    PartnerB2b2c,
    /// Customer On-Prem PostgreSQL cluster (including Air-Gap).
    OnpremEnterprise,
    /// Connected multi-venue or franchise fleet bound to a shared account scope.
    VenueFleet,
    /// Terminal or kiosk endpoint leasing a concurrent seat from a cloud host or LAN hub.
    KioskPos,
}

/// Plane A lease mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LeaseMode {
    /// Perpetual license.
    Perpetual,
    /// Annual subscription.
    AnnualSubscription,
    /// Monthly cloud slice.
    MonthlyCloudSlice,
    /// Partner wholesale pool.
    PartnerWholesalePool,
}

/// Canonical open delivery channel identifier for offline XML + PDF417 export only.
pub const DELIVERY_CHANNEL_OFFLINE_ONLY: &str = "offline_xml_pdf417_only";

/// Legacy Plane B TKS submission provider enum retained for backwards compatibility with
/// existing `.axlic` issuers; [`PlaneBRegcontentV1::delivery_channel`] accepts any open string.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TksSubmissionProvider {
    /// Primary TKS gateway.
    AstralOemPrimary,
    /// Failover TKS gateway.
    KonturExternFailover,
    /// Offline XML + PDF417 export only.
    OfflineXmlPdf417Only,
}

impl TksSubmissionProvider {
    /// Maps this legacy provider enum to its canonical open `delivery_channel` string.
    #[must_use]
    pub const fn as_delivery_channel(self) -> &'static str {
        match self {
            Self::AstralOemPrimary => "astral_oem_primary",
            Self::KonturExternFailover => "kontur_extern_failover",
            Self::OfflineXmlPdf417Only => DELIVERY_CHANNEL_OFFLINE_ONLY,
        }
    }
}

/// Plane C funding mode (`Tariffler`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FundingMode {
    /// Direct customer or L0 partner funding.
    Direct,
    /// Client self-pay.
    SelfPay,
    /// Hybrid L0 partner + L1 client add-on sponsorship.
    HybridPartnerSponsored,
}

/// Extensible non-negative quota value carried in [`PlaneCQuotasV1::extra_quotas`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum ExtraQuotaValue {
    /// Non-negative safe JCS integer (`0..=9_007_199_254_740_991`).
    SafeInt(u64),
    /// Canonical non-negative 64-bit decimal integer string (`"0"` or `^[1-9][0-9]{0,18}$`).
    DecimalString(String),
}

impl ExtraQuotaValue {
    /// Validates and returns the non-negative 64-bit integer cap for quota key `key`.
    pub fn validate(&self, key: &str) -> Result<i64, ProblemDetails> {
        match self {
            Self::SafeInt(v) => {
                if *v > MAX_SAFE_JCS_INT {
                    return Err(ProblemDetails::from_code(
                        "axioma.validation.unsafe_integer",
                        format!("extraQuotas.{key} exceeds IEEE-754 safe integer bound"),
                    ));
                }
                i64::try_from(*v).map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.validation.unsafe_integer",
                        format!("extraQuotas.{key} overflows i64"),
                    )
                })
            }
            Self::DecimalString(raw) => {
                let valid_shape = raw == "0"
                    || (!raw.is_empty()
                        && !raw.starts_with('0')
                        && raw.bytes().all(|b| b.is_ascii_digit()));
                if !valid_shape {
                    return Err(ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        format!(
                            "extraQuotas.{key} must be a canonical non-negative integer string"
                        ),
                    ));
                }
                raw.parse::<i64>().map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.validation.unsafe_integer",
                        format!("extraQuotas.{key} overflows i64"),
                    )
                })
            }
        }
    }

    /// Returns the numeric `i64` limit when representable without validation errors.
    #[must_use]
    pub fn as_i64(&self) -> Option<i64> {
        self.validate("quota").ok()
    }
}

/// Plane A hardware binding (`3-of-5` salted trait digests).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct HwBindingV1 {
    /// 16-byte lowercase hex salt.
    pub install_salt_hex: String,
    /// Required quorum threshold (`3`).
    pub threshold_k: u8,
    /// Total hardware traits (`5`).
    pub total_n: u8,
    /// Five `<trait>:sha256:<64hex>` entries.
    pub trait_digests: Vec<String>,
}

/// Plane A instance descriptor.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PlaneAInstanceV1 {
    /// Deployment contour.
    pub contour: InstanceContour,
    /// Instance ULID (`inst_...`) when bound to a physical installation.
    pub instance_id: Option<String>,
    /// Lease mode.
    pub lease_mode: LeaseMode,
    /// Optional RFC 3339 expiration timestamp (`null` for perpetual).
    pub expires_at: Option<String>,
    /// Optional `YYYY-MM` statutory completion horizon.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub paid_through_period: Option<String>,
    /// Grace window length in days (`14..=30`).
    pub grace_days: u32,
    /// Expiring banner window in days (`7..=30`).
    pub warn_before_days: u32,
    /// Signed monotonic clock anchor (Unix epoch seconds).
    pub monotonic_clock_anchor_epoch_sec: i64,
    /// Optional `3-of-5` hardware binding.
    pub hw_binding: Option<HwBindingV1>,
    /// Optional Ed25519 verifying key (standard Base64, 32 bytes) of a LAN Hub identity.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hub_identity_pub_key: Option<String>,
    /// Optional RFC 3339 deadline until which an online/LAN lease remains valid offline.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub online_lease_until: Option<String>,
    /// Optional RFC 3339 activation-hold cutoff prior to normal expiration.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub activation_hold_until: Option<String>,
    /// Optional parent `inst_...` ULID establishing hardware-rebind lineage.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rebind_lineage_parent: Option<String>,
}

/// Plane B regulatory cloud subscription descriptor.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PlaneBRegcontentV1 {
    /// Subscribed TUF channels (empty when the product does not consume regulatory content packs).
    pub channels: Vec<String>,
    /// RFC 3339 subscription cutoff for downloading new `.atcp` packs and paid TKS egress.
    pub updates_until: String,
    /// Whether Law Watch operational deltas are enabled.
    pub law_watch_deltas_enabled: bool,
    /// Open delivery channel identifier (wire-compatible with legacy `tksSubmissionProvider`,
    /// also accepts `deliveryChannel` alias and arbitrary country/partner channels).
    #[serde(rename = "tksSubmissionProvider", alias = "deliveryChannel")]
    pub delivery_channel: String,
    /// Quota of TKS-enabled organizations.
    pub tks_submission_orgs_quota: u32,
    /// `INV-REGC-9`: installed `.atcp` packs operate indefinitely after `updatesUntil`.
    pub stale_pack_read_write_allowed: bool,
}

/// Plane C commercial quotas (`Tariffler`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PlaneCQuotasV1 {
    /// Maximum active organizations in account (`None` = unlimited).
    #[serde(default)]
    pub max_active_orgs: Option<u32>,
    /// Maximum concurrent user seats (`None` = unlimited).
    #[serde(default)]
    pub max_concurrent_seats: Option<u32>,
    /// Optional maximum active venues/locations (`None` = omitted or unlimited).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_active_venues: Option<u32>,
    /// Maximum storage bytes encoded strictly as decimal string.
    pub max_storage_bytes: String,
    /// Monthly AI credits in minor units encoded strictly as decimal string.
    pub monthly_ai_credits_minor: String,
    /// Optional extensible per-product quota limits (`extraQuotas`, alias `productLimits`).
    #[serde(
        default,
        alias = "productLimits",
        skip_serializing_if = "BTreeMap::is_empty"
    )]
    pub extra_quotas: BTreeMap<String, Option<ExtraQuotaValue>>,
}

/// Plane C commercial slot & quota snapshot (`Tariffler`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PlaneCTarifflerV1 {
    /// Tariffler assignment revision ULID (`trf_rev_...`).
    pub assignment_revision_id: String,
    /// Monotonic commercial policy epoch from `Tariffler`.
    pub tariffler_policy_epoch: i64,
    /// Funding mode.
    pub funding_mode: FundingMode,
    /// Active orthogonal module slots (`app:*`, `conf:*`, `addon:*`, `mod:*`, `pubhub:*`, `reghub:*`).
    pub active_slots: BTreeSet<String>,
    /// Per-slot `YYYY-MM` statutory completion horizon for deactivated slots.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub slot_paid_through: Option<BTreeMap<String, String>>,
    /// Optional Air-Gap local AI Ed25519 verifying key in standard Base64.
    pub airgap_local_ai_ed25519_pub: Option<String>,
    /// Account commercial quotas.
    pub quotas: PlaneCQuotasV1,
    /// Optional scope key binding slots to a sub-account operational unit (e.g. `venue:ven_01...`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope_key: Option<String>,
    /// Optional key/value attributes further qualifying `scope_key`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope_attrs: Option<BTreeMap<String, String>>,
}

/// Signed `.axlic` payload object (`v1` & `v1.1`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct EnvelopePayloadV1 {
    /// Schema marker (`"axioma.entitlement.envelope.v1"` or `"axioma.entitlement.envelope.v1.1"`).
    pub schema: String,
    /// Product code (`"axioma"`, etc.) required in `v1.1`; optional only for legacy `v1` compat.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub product_code: Option<String>,
    /// Optional product-defined edition identifier (e.g. `"pro"`, `"enterprise"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub edition: Option<String>,
    /// Envelope ULID.
    pub envelope_id: String,
    /// Strictly monotonic revision per `(accountId, planeAInstance.instanceId)`.
    pub envelope_seq: i64,
    /// Account ULID.
    pub account_id: String,
    /// RFC 3339 issue timestamp.
    pub issued_at: String,
    /// Plane A descriptor.
    pub plane_a_instance: PlaneAInstanceV1,
    /// Plane B descriptor.
    pub plane_b_regcontent: PlaneBRegcontentV1,
    /// Plane C descriptor.
    pub plane_c_tariffler: PlaneCTarifflerV1,
}

/// Complete `AxiomaEntitlementEnvelope` (`.axlic` `v1` / `v1.1`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct AxiomaEntitlementEnvelopeV1 {
    /// Envelope format version (`1`).
    pub envelope_version: u64,
    /// Signing key identifier (`axioma-lic-ed25519-YYYY-qN` or key ring ID).
    pub key_id: String,
    /// Signed 3-plane payload.
    pub payload: EnvelopePayloadV1,
    /// Detached Base64 `PureEdDSA Ed25519` signature over RFC 8785 JCS of `payload`.
    pub signature_ed25519: String,
}

/// Verified `.axlic` envelope with its canonical RFC 8785 JCS bytes and SHA-256 digest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerifiedAxlicEnvelope {
    /// Parsed and schema-validated envelope.
    pub envelope: AxiomaEntitlementEnvelopeV1,
    /// Exact UTF-8 RFC 8785 JCS bytes of `payload` verified under Ed25519.
    pub payload_jcs_bytes: Vec<u8>,
    /// Lowercase hex SHA-256 of `payload_jcs_bytes`.
    pub payload_sha256_hex: String,
    /// Canonical RFC 8785 JCS string of the full envelope.
    pub envelope_jcs: String,
}
