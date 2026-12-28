//! 3-Plane entitlement evaluator (`Plane A`, `Plane B`, `Plane C`) including deterministic
//! `maxActiveOrgs` quota ranking (`close_run` protection), `INV-REGC-9` installed-pack continuity,
//! and `exempts_super_admin = false` slot gating.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{ProblemDetails, ProblemViolation};
use serde::{Deserialize, Serialize};

use crate::envelope_codec::{
    EnvelopePayloadV1, ExtraQuotaValue, InstanceContour, LeaseMode,
    decode_ed25519_verifying_key_b64, parse_iso_utc_epoch_secs,
};
use crate::envelope_types::DELIVERY_CHANNEL_OFFLINE_ONLY;
use crate::hw_quorum_shamir::{HwQuorumVerdict, HwTraitKind, verify_hw_quorum};

/// Candidate organization for deterministic `maxActiveOrgs` ranking.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OrgQuotaCandidate {
    /// Organization ULID (`org_...`).
    pub org_id: String,
    /// Explicit owner priority rank (`quota_rank ASC`).
    pub quota_rank: i32,
    /// Creation timestamp (`created_at ASC` tie-breaker).
    pub created_at_secs: i64,
    /// `true` when organization currently has an open `close_run` (`MonthCloseDAG`).
    pub has_open_close_run: bool,
}

/// Evaluates deterministic active vs over-quota organizations without evicting orgs with an open `close_run`.
/// Returns `(active_org_ids, over_quota_org_ids)`.
#[must_use]
pub fn select_active_orgs_under_quota(
    candidates: &[OrgQuotaCandidate],
    max_active_orgs: u32,
) -> (BTreeSet<String>, BTreeSet<String>) {
    select_active_orgs_under_optional_quota(candidates, Some(max_active_orgs))
}

/// Evaluates deterministic active vs over-quota organizations supporting unlimited (`None`) quotas.
/// When `max_active_orgs` is `None`, every candidate organization remains active.
#[must_use]
pub fn select_active_orgs_under_optional_quota(
    candidates: &[OrgQuotaCandidate],
    max_active_orgs: Option<u32>,
) -> (BTreeSet<String>, BTreeSet<String>) {
    let limit = max_active_orgs.map_or(usize::MAX, |n| usize::try_from(n).unwrap_or(usize::MAX));
    let mut active = BTreeSet::new();
    let mut over_quota = BTreeSet::new();

    // Orgs with an open `close_run` are NEVER demoted mid-close.
    for c in candidates {
        if c.has_open_close_run {
            active.insert(c.org_id.clone());
        }
    }

    let mut remaining: Vec<&OrgQuotaCandidate> = candidates
        .iter()
        .filter(|c| !c.has_open_close_run)
        .collect();
    remaining.sort_by(|a, b| {
        a.quota_rank
            .cmp(&b.quota_rank)
            .then_with(|| a.created_at_secs.cmp(&b.created_at_secs))
            .then_with(|| a.org_id.cmp(&b.org_id))
    });

    for c in remaining {
        if active.len() < limit {
            active.insert(c.org_id.clone());
        } else {
            over_quota.insert(c.org_id.clone());
        }
    }

    (active, over_quota)
}

/// Plane A instance & hardware quorum evaluation verdict.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaneAVerdict {
    /// Deployment contour.
    pub contour: InstanceContour,
    /// Lease mode.
    pub lease_mode: LeaseMode,
    /// Expiration timestamp in Unix epoch seconds (`None` for perpetual).
    pub expires_at_epoch_secs: Option<i64>,
    /// Grace window end in Unix epoch seconds (`None` for perpetual).
    pub grace_until_epoch_secs: Option<i64>,
    /// Warning window start in Unix epoch seconds (`None` for perpetual).
    pub warn_from_epoch_secs: Option<i64>,
    /// Optional `YYYY-MM` statutory completion horizon.
    pub paid_through_period: Option<String>,
    /// Optional paired LAN Hub Ed25519 verifying key in standard Base64.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hub_identity_pub_key: Option<String>,
    /// Optional online/LAN seat lease deadline in Unix epoch seconds.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub online_lease_until_epoch_secs: Option<i64>,
    /// Optional activation hold deadline in Unix epoch seconds.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub activation_hold_until_epoch_secs: Option<i64>,
    /// Optional parent `inst_...` ULID establishing hardware-rebind lineage.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rebind_lineage_parent: Option<String>,
    /// Hardware quorum match count (if bound).
    pub hw_matched_count: Option<usize>,
    /// `true` when `< 3/5` hardware traits matched (`HW_DRIFT`).
    pub hw_drift: bool,
    /// Mismatched trait keys if any.
    pub hw_mismatched_traits: Vec<String>,
}

/// Plane B regulatory cloud subscription verdict (`INV-REGC-9`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaneBVerdict {
    /// Subscription `updatesUntil` in Unix epoch seconds.
    pub updates_until_epoch_secs: i64,
    /// `true` if `now > updatesUntil` (new pack downloads & paid TKS blocked, installed packs still run).
    pub updates_expired: bool,
    /// `INV-REGC-9`: always `true` — installed `.atcp` packs continue operating indefinitely.
    pub stale_pack_read_write_allowed: bool,
    /// Configured open delivery channel (e.g. `"astral_oem_primary"`, `"offline_xml_pdf417_only"`, `"peppol_as4"`).
    #[serde(rename = "deliveryChannel", alias = "tksSubmissionProvider")]
    pub delivery_channel: String,
    /// TKS organization quota.
    pub tks_submission_orgs_quota: u32,
}

/// Plane C `Tariffler` slots & quotas verdict (`exempts_super_admin = false`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaneCVerdict {
    /// Monotonic Tariffler commercial policy epoch.
    pub tariffler_policy_epoch: i64,
    /// Active slots.
    pub active_slots: BTreeSet<String>,
    /// Per-slot `YYYY-MM` statutory completion horizon.
    pub slot_paid_through: BTreeMap<String, String>,
    /// `maxActiveOrgs` (`None` = unlimited).
    pub max_active_orgs: Option<u32>,
    /// `maxConcurrentSeats` (`None` = unlimited).
    pub max_concurrent_seats: Option<u32>,
    /// Optional `maxActiveVenues` (`None` = omitted or unlimited).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_active_venues: Option<u32>,
    /// `maxStorageBytes`.
    pub max_storage_bytes: i64,
    /// `monthlyAiCreditsMinor`.
    pub monthly_ai_credits_minor: i64,
    /// Extensible per-product quotas (`extraQuotas`, alias `productLimits`).
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub extra_quotas: BTreeMap<String, Option<ExtraQuotaValue>>,
    /// Optional sub-account operational unit scope key.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope_key: Option<String>,
    /// Optional scope attributes qualifying `scope_key`.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub scope_attrs: BTreeMap<String, String>,
}

/// Combined 3-plane evaluation output.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ThreePlaneVerdict {
    /// Plane A summary.
    pub plane_a: PlaneAVerdict,
    /// Plane B summary.
    pub plane_b: PlaneBVerdict,
    /// Plane C summary.
    pub plane_c: PlaneCVerdict,
}

/// Pure 3-plane evaluator (`0` hidden defaults, `exempts_super_admin = false`).
pub struct ThreePlaneEvaluator;

impl ThreePlaneEvaluator {
    /// Evaluates all 3 planes of a verified `.axlic` payload at `now_secs`.
    pub fn evaluate(
        payload: &EnvelopePayloadV1,
        now_secs: i64,
        expected_instance_id: Option<&str>,
        local_hw_traits: Option<&BTreeMap<HwTraitKind, String>>,
    ) -> Result<ThreePlaneVerdict, ProblemDetails> {
        let pa = &payload.plane_a_instance;

        if matches!(
            pa.contour,
            InstanceContour::StandaloneSolo | InstanceContour::OnpremEnterprise
        ) && (pa.instance_id.is_none() || pa.hw_binding.is_none())
        {
            return Err(ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                "TAMPER_FAIL_CLOSED: standalone_solo/onprem_enterprise requires instanceId and hwBinding",
            ));
        }
        if let Some(expected_inst) = expected_instance_id
            && pa.instance_id.as_deref() != Some(expected_inst)
        {
            return Err(ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                format!(
                    "instanceId mismatch: envelope={:?}, local={expected_inst}",
                    pa.instance_id
                ),
            ));
        }

        if let Some(ref pk) = pa.hub_identity_pub_key {
            let _ = decode_ed25519_verifying_key_b64(pk)?;
        }
        let online_lease_until_epoch_secs = pa
            .online_lease_until
            .as_deref()
            .map(parse_iso_utc_epoch_secs)
            .transpose()?;
        let activation_hold_until_epoch_secs = pa
            .activation_hold_until
            .as_deref()
            .map(parse_iso_utc_epoch_secs)
            .transpose()?;

        let (hw_matched_count, hw_drift, hw_mismatched_traits) = if let Some(ref hw) = pa.hw_binding
        {
            let inst_id = pa.instance_id.as_deref().unwrap_or("inst_unbound");
            if let Some(local_traits) = local_hw_traits {
                match verify_hw_quorum(hw, inst_id, payload.envelope_seq, local_traits)? {
                    HwQuorumVerdict::Valid {
                        matched_count,
                        mismatched_traits,
                    } => (Some(matched_count), false, mismatched_traits),
                    HwQuorumVerdict::Drift {
                        matched_count,
                        mismatched_traits,
                        ..
                    } => (Some(matched_count), true, mismatched_traits),
                }
            } else {
                // If hardware binding is present but local trait probe was not supplied, fail closed to HW_DRIFT.
                (
                    Some(0),
                    true,
                    vec![
                        "os_machine_id".to_owned(),
                        "smbios_uuid".to_owned(),
                        "cpu_topology".to_owned(),
                        "boot_volume_uuid".to_owned(),
                        "primary_nic_pcie".to_owned(),
                    ],
                )
            }
        } else {
            (None, false, Vec::new())
        };

        let expires_at_epoch_secs = match (&pa.lease_mode, &pa.expires_at) {
            (LeaseMode::Perpetual, None) => None,
            (_, Some(ts)) => Some(parse_iso_utc_epoch_secs(ts)?),
            (_, None) => {
                return Err(ProblemDetails::from_code(
                    "axioma.license.clock_rollback_detected",
                    "non-perpetual lease missing expiresAt",
                ));
            }
        };
        let grace_secs = i64::from(pa.grace_days).saturating_mul(86_400);
        let warn_secs = i64::from(pa.warn_before_days).saturating_mul(86_400);
        let grace_until_epoch_secs = expires_at_epoch_secs.map(|e| e.saturating_add(grace_secs));
        let warn_from_epoch_secs = expires_at_epoch_secs.map(|e| e.saturating_sub(warn_secs));

        let pb = &payload.plane_b_regcontent;
        let updates_until_epoch_secs = parse_iso_utc_epoch_secs(&pb.updates_until)?;
        let updates_expired = now_secs > updates_until_epoch_secs;

        let pc = &payload.plane_c_tariffler;
        let max_storage_bytes = pc.quotas.max_storage_bytes.parse::<i64>().map_err(|_| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "invalid maxStorageBytes string",
            )
        })?;
        let monthly_ai_credits_minor =
            pc.quotas
                .monthly_ai_credits_minor
                .parse::<i64>()
                .map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        "invalid monthlyAiCreditsMinor string",
                    )
                })?;

        Ok(ThreePlaneVerdict {
            plane_a: PlaneAVerdict {
                contour: pa.contour,
                lease_mode: pa.lease_mode,
                expires_at_epoch_secs,
                grace_until_epoch_secs,
                warn_from_epoch_secs,
                paid_through_period: pa.paid_through_period.clone(),
                hub_identity_pub_key: pa.hub_identity_pub_key.clone(),
                online_lease_until_epoch_secs,
                activation_hold_until_epoch_secs,
                rebind_lineage_parent: pa.rebind_lineage_parent.clone(),
                hw_matched_count,
                hw_drift,
                hw_mismatched_traits,
            },
            plane_b: PlaneBVerdict {
                updates_until_epoch_secs,
                updates_expired,
                stale_pack_read_write_allowed: pb.stale_pack_read_write_allowed,
                delivery_channel: pb.delivery_channel.clone(),
                tks_submission_orgs_quota: pb.tks_submission_orgs_quota,
            },
            plane_c: PlaneCVerdict {
                tariffler_policy_epoch: pc.tariffler_policy_epoch,
                active_slots: pc.active_slots.clone(),
                slot_paid_through: pc.slot_paid_through.clone().unwrap_or_default(),
                max_active_orgs: pc.quotas.max_active_orgs,
                max_concurrent_seats: pc.quotas.max_concurrent_seats,
                max_active_venues: pc.quotas.max_active_venues,
                max_storage_bytes,
                monthly_ai_credits_minor,
                extra_quotas: pc.quotas.extra_quotas.clone(),
                scope_key: pc.scope_key.clone(),
                scope_attrs: pc.scope_attrs.clone().unwrap_or_default(),
            },
        })
    }

    /// Checks whether `slot` is active in Plane C.
    /// `exempts_super_admin = false`: NEVER exempts `Owner / CEO` or any admin persona!
    pub fn require_slot(plane_c: &PlaneCVerdict, slot: &str) -> Result<(), ProblemDetails> {
        if plane_c.active_slots.contains(slot) {
            return Ok(());
        }
        Err(ProblemDetails::from_code(
            "axioma.license.slot_not_entitled",
            format!("required Tariffler slot `{slot}` is not entitled in activeSlots (exempts_super_admin=false)"),
        )
        .with_violations(vec![ProblemViolation {
            field: "activeSlots".to_owned(),
            code: "slot_not_entitled".to_owned(),
            message: format!("Slot `{slot}` is required for this operation."),
        }]))
    }

    /// Checks Plane B entitlement for downloading new `.atcp` packs or submitting via paid TKS.
    /// Under `INV-REGC-9`, calculating taxes by already-installed `.atcp` packs is NOT gated here.
    pub fn require_plane_b_for_download_or_tks(
        plane_b: &PlaneBVerdict,
        package_published_at_secs: Option<i64>,
        is_tks_submission: bool,
        active_tks_orgs_count: u32,
    ) -> Result<(), ProblemDetails> {
        if let Some(pub_ts) = package_published_at_secs {
            if pub_ts > plane_b.updates_until_epoch_secs {
                return Err(ProblemDetails::from_code(
                    "axioma.license.read_only_grace_expired",
                    format!(
                        "Plane B Regulatory Cloud subscription expired at {}; package published at {pub_ts} cannot be downloaded (installed .atcp packs continue operating under INV-REGC-9)",
                        plane_b.updates_until_epoch_secs
                    ),
                )
                .with_violations(vec![ProblemViolation {
                    field: "updatesUntil".to_owned(),
                    code: "plane_b_updates_expired".to_owned(),
                    message: "Renew Plane B subscription to download new .atcp updates.".to_owned(),
                }]));
            }
        } else if plane_b.updates_expired {
            return Err(ProblemDetails::from_code(
                "axioma.license.read_only_grace_expired",
                "Plane B Regulatory Cloud subscription expired (installed .atcp packs continue operating under INV-REGC-9)",
            )
            .with_violations(vec![ProblemViolation {
                field: "updatesUntil".to_owned(),
                code: "plane_b_updates_expired".to_owned(),
                message: "Renew Plane B subscription to download new .atcp updates or submit via TKS gateway.".to_owned(),
            }]));
        }

        if is_tks_submission {
            if plane_b.delivery_channel == DELIVERY_CHANNEL_OFFLINE_ONLY {
                return Err(ProblemDetails::from_code(
                    "axioma.license.slot_not_entitled",
                    "Plane B TKS provider is configured as offline_xml_pdf417_only; cloud TKS gateway disabled",
                ));
            }
            if active_tks_orgs_count > plane_b.tks_submission_orgs_quota {
                return Err(ProblemDetails::from_code(
                    "axioma.license.slot_not_entitled",
                    format!(
                        "Plane B TKS orgs quota exceeded ({active_tks_orgs_count} > {})",
                        plane_b.tks_submission_orgs_quota
                    ),
                ));
            }
        }

        Ok(())
    }
}
