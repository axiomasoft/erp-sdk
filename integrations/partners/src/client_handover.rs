//! 1-Click Non-Blocking `Client Handover` Saga (`client_handover.rs`).
//!
//! - Owner / CEO (with verified EIO) can disconnect from an outsourcer firm at any time
//!   regardless of unpaid billing disputes (partner has zero veto/block capability).
//! - CP commit boundary atomically revokes `cp_partner_client_grant`, increments
//!   `engagement_epoch`, creates `MCHD_REVOKE_PENDING` task, and records durable handover
//!   + outbox. From that `COMMIT`, old mandates are immediately invalid.
//! - Resumable idempotent pod TX2 & external steps keyed by `(handover_id, engagement_epoch, step)`:
//!   1. Cascade-revoke `agt_autonomy_grants` (`issuer_engagement_id`) & in-flight confirmation tokens.
//!   2. Rewrap `KEK_org`.
//!   3. Issue direct `GRACE_FULL` (`14d full RW`) `.axlic` via P2.6 `AxlicIssuerService`.

use std::sync::Arc;

use erp_sdk_core::PrefixedUlid;
use erp_sdk_licensing::{
    AxlicIssueParams, AxlicIssuerService, InstanceContour, LeaseMode, TarifflerSignedSnapshotV1,
    TksSubmissionProvider, TrustedKeyRing, parse_and_verify_axlic, parse_iso_utc_epoch_secs,
};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};

use crate::PartnerError;

/// Legacy handover port contract version (no persisted grace-evidence cross-check).
pub const HANDOVER_CONTRACT_VERSION_V1: &str = "partner.handover.v1";

/// Versioned handover port contract with persisted grace-boundary and envelope verification.
pub const HANDOVER_CONTRACT_VERSION_V2: &str = "partner.handover.v2";

/// `GRACE_FULL` direct license duration (`14 days` in seconds).
pub const HANDOVER_GRACE_FULL_SECONDS: i64 = 14 * 86_400;

/// Request to initiate or resume a 1-click `Client Handover`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoverRequest {
    /// Target client organization ID (`org_...`).
    pub org_id: String,
    /// Initiating owner/CEO actor ID (`usr_...`).
    pub actor_id: String,
    /// Verified EIO (`ЕИО` in EGRUL) confirmation flag.
    pub is_verified_eio: bool,
    /// Whether actor holds `Owner` or `CEO` role on the organization.
    pub is_owner_or_ceo: bool,
    /// Idempotency key for safe retries/resumption.
    pub idempotency_key: String,
    /// Current Unix timestamp in seconds.
    pub now_secs: i64,
}

/// Durable Control Plane handover state created at the CP commit boundary.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DurableHandoverRecord {
    /// Durable handover ID (`hnd_...`).
    pub handover_id: String,
    /// Client organization ID (`org_...`).
    pub org_id: String,
    /// Tenant account ID (`acc_...`) owning the organization.
    pub tenant_account_id: String,
    /// Previous partner firm ID.
    pub partner_firm_id: String,
    /// Revoked `cp_partner_client_grant.id` (`issuer_engagement_id`).
    pub revoked_grant_id: String,
    /// Previous `engagement_epoch` before cut-off.
    pub old_engagement_epoch: i64,
    /// New monotonic `engagement_epoch` after cut-off.
    pub new_engagement_epoch: i64,
    /// Blocking owner task ID for delegation revocation in tax registry.
    pub mchd_revoke_task_id: String,
    /// Task status (`MCHD_REVOKE_PENDING`).
    pub mchd_task_status: String,
    /// Whether pod TX2 (`agt_autonomy_grants` + in-flight tokens) has been confirmed.
    pub pod_revoked: bool,
    /// Whether `KEK_org` rewrap has been confirmed.
    pub kek_rewrapped: bool,
    /// Issued direct `.axlic` envelope ID (if completed).
    pub direct_axlic_id: Option<String>,
    /// Handover lifecycle status (`INITIATED` | `COMPLETED`).
    pub status: String,
}

/// Final response returned to caller on handover completion or idempotent replay.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoverResult {
    /// Durable handover ID.
    pub handover_id: String,
    /// Client organization ID.
    pub org_id: String,
    /// Former partner firm ID.
    pub partner_firm_id: String,
    /// New monotonic `engagement_epoch`.
    pub new_engagement_epoch: i64,
    /// Blocking owner task ID (`MCHD_REVOKE_PENDING`).
    pub mchd_revoke_task_id: String,
    /// Task status (`MCHD_REVOKE_PENDING`).
    pub mchd_task_status: String,
    /// Direct `.axlic` license ID issued in `GRACE_FULL` (`14d full RW`).
    pub direct_axlic_id: String,
    /// Direct `.axlic` mode (`GRACE_FULL`).
    pub direct_axlic_mode: String,
    /// Grace period expiry (Unix seconds).
    pub grace_until_secs: i64,
    /// Whether `agt_autonomy_grants` and in-flight tokens were revoked in pod TX2.
    pub pod_revoked: bool,
    /// Whether `KEK_org` was rewrapped.
    pub kek_rewrapped: bool,
    /// Handover status (`COMPLETED`).
    pub status: String,
}

/// Confirmed handover grace boundary and persisted direct-license evidence returned by
/// [`PartnerHandoverRepository::read_handover_evidence`] (`partner.handover.v2`).
///
/// The grace boundary is sourced from the persisted handover basis (never recomputed
/// from retry `req.now_secs`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoverGraceEvidence {
    /// Confirmed grace expiry boundary (Unix seconds UTC) recorded at the handover commit boundary.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub grace_until_secs: Option<i64>,
    /// Confirmed handover basis start timestamp (Unix seconds UTC) for deterministic issuance.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub basis_started_at_secs: Option<i64>,
    /// Persisted canonical RFC 8785 JCS of the issued direct `.axlic` envelope.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub direct_axlic_jcs: Option<String>,
    /// Optional confirmed paid-through boundary (Unix seconds UTC) from the subscription/E34 basis.
    /// Kept separate from the handover grace window and never shortened by it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub paid_through_secs: Option<i64>,
    /// Last confirmed handover step recorded by storage (e.g. `CP_INITIATED`, `POD_REVOKE`,
    /// `KEK_REWRAP`, `DIRECT_AXLIC_ISSUE`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_confirmed_step: Option<String>,
}

/// Outbound port for Control Plane + Data Plane handover persistence and KEK rewrap.
pub trait PartnerHandoverRepository: Send + Sync {
    /// Atomically serializes on engagement in CP, verifies owner, revokes `ACTIVE` grant,
    /// increments `engagement_epoch`, creates `MCHD_REVOKE_PENDING` task + durable handover
    /// + outbox. If an in-progress or completed handover already exists for the same
    ///   `(org_id, idempotency_key)` or after grant revocation, returns that durable record.
    fn initiate_cp_handover<'a>(
        &'a self,
        req: &'a HandoverRequest,
    ) -> BoxFuture<'a, Result<DurableHandoverRecord, PartnerError>>;

    /// Executes idempotent Data Plane TX2 step `(handover_id, new_engagement_epoch, "POD_REVOKE")`:
    /// cascade-revokes `agt_autonomy_grants` matching `issuer_engagement_id` and invalidates
    /// in-flight confirmation tokens carrying `engagement_epoch < new_engagement_epoch`.
    fn execute_pod_cutover<'a>(
        &'a self,
        record: &'a DurableHandoverRecord,
    ) -> BoxFuture<'a, Result<(), PartnerError>>;

    /// Executes idempotent `KEK_org` rewrap step `(handover_id, new_engagement_epoch, "KEK_REWRAP")`.
    fn rewrap_org_kek<'a>(
        &'a self,
        record: &'a DurableHandoverRecord,
    ) -> BoxFuture<'a, Result<(), PartnerError>>;

    /// Records the issued direct `.axlic` envelope and marks the handover `COMPLETED`.
    fn complete_handover<'a>(
        &'a self,
        handover_id: &'a str,
        direct_axlic_id: &'a str,
        signed_envelope_jcs: &'a str,
    ) -> BoxFuture<'a, Result<(), PartnerError>>;

    /// Reads the confirmed handover basis and persisted direct `.axlic` evidence
    /// (`partner.handover.v2`).
    ///
    /// Legacy `partner.handover.v1` adapters inherit the default returning `Ok(None)`,
    /// causing [`ClientHandoverSaga::execute`] to hold issuance rather than silently
    /// substituting retry `now_secs`.
    fn read_handover_evidence<'a>(
        &'a self,
        _record: &'a DurableHandoverRecord,
    ) -> BoxFuture<'a, Result<Option<HandoverGraceEvidence>, PartnerError>> {
        Box::pin(async move { Ok(None) })
    }
}

/// Port providing the signed Tariffler snapshot for direct `.axlic` issuance during handover.
pub trait HandoverTarifflerSnapshotProvider: Send + Sync {
    /// Fetches or builds the signed Tariffler snapshot for `tenant_account_id` / `org_id`.
    fn snapshot_for_handover<'a>(
        &'a self,
        record: &'a DurableHandoverRecord,
    ) -> BoxFuture<'a, Result<TarifflerSignedSnapshotV1, PartnerError>>;
}

/// Application saga orchestrator for 1-click non-blocking `Client Handover`.
pub struct ClientHandoverSaga<
    R: PartnerHandoverRepository,
    S: HandoverTarifflerSnapshotProvider + ?Sized,
> {
    repo: Arc<R>,
    axlic_issuer: Arc<AxlicIssuerService>,
    snapshot_provider: Arc<S>,
}

impl<R: PartnerHandoverRepository, S: HandoverTarifflerSnapshotProvider + ?Sized>
    ClientHandoverSaga<R, S>
{
    /// Creates a new [`ClientHandoverSaga`] wired with real repository and P2.6 [`AxlicIssuerService`].
    #[must_use]
    pub fn new(
        repo: Arc<R>,
        axlic_issuer: Arc<AxlicIssuerService>,
        snapshot_provider: Arc<S>,
    ) -> Self {
        Self {
            repo,
            axlic_issuer,
            snapshot_provider,
        }
    }

    /// Executes or resumes a 1-click `Client Handover` from `Owner / CEO` with verified EIO.
    pub async fn execute(&self, req: &HandoverRequest) -> Result<HandoverResult, PartnerError> {
        if !req.is_owner_or_ceo {
            return Err(PartnerError::HandoverRejected(
                "only organization Owner / CEO may initiate Client Handover".to_owned(),
            ));
        }
        if !req.is_verified_eio {
            return Err(PartnerError::HandoverRejected(
                "Client Handover requires verified EIO (EGRUL) authority".to_owned(),
            ));
        }
        if req.idempotency_key.trim().is_empty() {
            return Err(PartnerError::HandoverRejected(
                "idempotency_key must not be empty".to_owned(),
            ));
        }

        // Step 1: CP atomic commit boundary (revokes grant, bumps engagement_epoch, creates MCHD_REVOKE_PENDING).
        let record = self.repo.initiate_cp_handover(req).await?;

        // Step 2: Idempotent pod TX2 cutover (agt_autonomy_grants + in-flight tokens).
        let mut pod_revoked_done = record.pod_revoked;
        if !pod_revoked_done {
            self.repo.execute_pod_cutover(&record).await?;
            pod_revoked_done = true;
        }

        // Step 3: Idempotent KEK_org rewrap.
        let mut kek_rewrapped_done = record.kek_rewrapped;
        if !kek_rewrapped_done {
            self.repo.rewrap_org_kek(&record).await?;
            kek_rewrapped_done = true;
        }

        // Step 4: Resolve confirmed grace boundary from the versioned evidence port
        // (never derived from retry `req.now_secs`), and cross-check any existing `.axlic`.
        let evidence = self.repo.read_handover_evidence(&record).await?;
        let last_step = resolve_last_confirmed_step(
            &record,
            pod_revoked_done,
            kek_rewrapped_done,
            evidence.as_ref(),
        );
        let (direct_axlic_id, grace_until_secs) = if let Some(existing_id) =
            record.direct_axlic_id.clone()
        {
            let confirmed_grace =
                self.verify_replay_evidence(&record, &existing_id, evidence.as_ref(), &last_step)?;
            (existing_id, confirmed_grace)
        } else {
            let (issued_at_secs, confirmed_grace) =
                resolve_issue_basis(&record, evidence.as_ref(), &last_step)?;
            let envelope_id = self
                .issue_and_persist_direct_axlic(&record, issued_at_secs, confirmed_grace)
                .await?;
            (envelope_id, confirmed_grace)
        };

        Ok(HandoverResult {
            handover_id: record.handover_id,
            org_id: record.org_id,
            partner_firm_id: record.partner_firm_id,
            new_engagement_epoch: record.new_engagement_epoch,
            mchd_revoke_task_id: record.mchd_revoke_task_id,
            mchd_task_status: record.mchd_task_status,
            direct_axlic_id,
            direct_axlic_mode: "GRACE_FULL".to_owned(),
            grace_until_secs,
            pod_revoked: true,
            kek_rewrapped: true,
            status: "COMPLETED".to_owned(),
        })
    }

    fn verify_replay_evidence(
        &self,
        record: &DurableHandoverRecord,
        existing_id: &str,
        evidence: Option<&HandoverGraceEvidence>,
        last_step: &str,
    ) -> Result<i64, PartnerError> {
        let Some(ev) = evidence else {
            return Err(grace_conflict(
                record,
                last_step,
                "missing confirmed handover evidence; refusing to derive grace_until_secs from request now_secs",
            ));
        };
        let Some(basis_grace_secs) = ev.grace_until_secs else {
            return Err(grace_conflict(
                record,
                last_step,
                "missing confirmed grace_until_secs boundary; refusing to derive from request now_secs",
            ));
        };
        let Some(doc_jcs) = ev.direct_axlic_jcs.as_deref() else {
            return Err(grace_conflict(
                record,
                last_step,
                "missing persisted direct_axlic_jcs document for reconciliation",
            ));
        };
        let mut ring = TrustedKeyRing::empty();
        ring.insert(
            self.axlic_issuer.issuer_key_id(),
            self.axlic_issuer.issuer_verifying_key(),
        );
        let verified = parse_and_verify_axlic(doc_jcs, &ring, None).map_err(|p| {
            grace_conflict(
                record,
                last_step,
                &format!(
                    "persisted direct_axlic_jcs failed verification ({})",
                    p.code
                ),
            )
        })?;
        if verified.envelope.payload.envelope_id != existing_id {
            return Err(grace_conflict(
                record,
                last_step,
                &format!(
                    "persisted direct_axlic_jcs envelope_id `{}` mismatches record direct_axlic_id `{existing_id}`",
                    verified.envelope.payload.envelope_id
                ),
            ));
        }
        if verified.envelope.payload.account_id != record.tenant_account_id {
            return Err(grace_conflict(
                record,
                last_step,
                "persisted direct_axlic_jcs account_id mismatches handover tenant_account_id",
            ));
        }
        let Some(doc_expires_at) = verified
            .envelope
            .payload
            .plane_a_instance
            .expires_at
            .as_deref()
        else {
            return Err(grace_conflict(
                record,
                last_step,
                "persisted direct_axlic_jcs lacks planeAInstance.expiresAt",
            ));
        };
        let doc_grace_secs = parse_iso_utc_epoch_secs(doc_expires_at).map_err(|p| {
            grace_conflict(
                record,
                last_step,
                &format!("invalid persisted expiresAt timestamp ({})", p.code),
            )
        })?;
        if basis_grace_secs != doc_grace_secs {
            return Err(grace_conflict(
                record,
                last_step,
                &format!(
                    "confirmed grace boundary {basis_grace_secs} mismatches persisted direct .axlic expiresAt {doc_grace_secs}"
                ),
            ));
        }
        Ok(basis_grace_secs)
    }

    async fn issue_and_persist_direct_axlic(
        &self,
        record: &DurableHandoverRecord,
        issued_at_secs: i64,
        grace_until_secs: i64,
    ) -> Result<String, PartnerError> {
        let snapshot = self.snapshot_provider.snapshot_for_handover(record).await?;
        let envelope_id = PrefixedUlid::generate("lic")
            .map_err(|e| PartnerError::Backend(format!("ULID generation failed: {e}")))?
            .as_str()
            .to_owned();
        let issued_at = format_unix_rfc3339(issued_at_secs)?;
        let expires_at = format_unix_rfc3339(grace_until_secs)?;
        let params = AxlicIssueParams {
            product_code: snapshot.payload.product_code.clone(),
            edition: snapshot.payload.edition.clone(),
            envelope_id: envelope_id.clone(),
            previous_envelope_seq: record.old_engagement_epoch.max(0),
            issued_at,
            contour: InstanceContour::SmbTeam,
            instance_id: None,
            lease_mode: LeaseMode::MonthlyCloudSlice,
            expires_at: Some(expires_at.clone()),
            paid_through_period: None,
            grace_days: 14,
            warn_before_days: 7,
            monotonic_clock_anchor_epoch_sec: issued_at_secs,
            hw_binding: None,
            hub_identity_pub_key: None,
            online_lease_until: None,
            activation_hold_until: None,
            rebind_lineage_parent: None,
            channels: vec!["stable".to_owned()],
            updates_until: expires_at,
            law_watch_deltas_enabled: true,
            tks_submission_provider: TksSubmissionProvider::OfflineXmlPdf417Only,
            tks_submission_orgs_quota: 1,
        };
        let verified = self
            .axlic_issuer
            .compile_and_sign(&snapshot, &params)
            .map_err(|p| {
                PartnerError::Backend(format!(
                    "AxlicIssuerService GRACE_FULL failed: {} ({})",
                    p.code, p.detail
                ))
            })?;
        let envelope_jcs = erp_sdk_core::canonicalize_jcs_string(&verified.envelope)
            .map_err(|e| PartnerError::Backend(format!("axlic JCS failed: {e}")))?;
        self.repo
            .complete_handover(&record.handover_id, &envelope_id, &envelope_jcs)
            .await?;
        Ok(envelope_id)
    }
}

fn resolve_last_confirmed_step(
    record: &DurableHandoverRecord,
    pod_revoked_done: bool,
    kek_rewrapped_done: bool,
    evidence: Option<&HandoverGraceEvidence>,
) -> String {
    if let Some(step) = evidence.and_then(|e| e.last_confirmed_step.as_deref()) {
        let trimmed = step.trim();
        if !trimmed.is_empty() {
            return trimmed.to_owned();
        }
    }
    if record.direct_axlic_id.is_some() {
        "DIRECT_AXLIC_ISSUE".to_owned()
    } else if kek_rewrapped_done {
        "KEK_REWRAP".to_owned()
    } else if pod_revoked_done {
        "POD_REVOKE".to_owned()
    } else {
        "CP_INITIATED".to_owned()
    }
}

fn resolve_issue_basis(
    record: &DurableHandoverRecord,
    evidence: Option<&HandoverGraceEvidence>,
    last_step: &str,
) -> Result<(i64, i64), PartnerError> {
    if record.status == "COMPLETED" {
        return Err(grace_conflict(
            record,
            last_step,
            "handover marked COMPLETED without direct_axlic_id; reconcile before issuing",
        ));
    }
    let Some(ev) = evidence else {
        return Err(grace_conflict(
            record,
            last_step,
            "missing confirmed handover basis; refusing to derive grace_until_secs from request now_secs",
        ));
    };
    if ev.direct_axlic_jcs.is_some() {
        return Err(grace_conflict(
            record,
            last_step,
            "inconsistent partial handover record: direct_axlic_jcs present without direct_axlic_id",
        ));
    }
    let Some(basis_grace_secs) = ev.grace_until_secs else {
        return Err(grace_conflict(
            record,
            last_step,
            "missing confirmed grace_until_secs boundary; refusing to derive from request now_secs",
        ));
    };
    let issued_at_secs = match ev.basis_started_at_secs {
        Some(started) if started < basis_grace_secs => started,
        Some(_) => {
            return Err(grace_conflict(
                record,
                last_step,
                "confirmed basis_started_at_secs must precede grace_until_secs",
            ));
        }
        None => basis_grace_secs
            .checked_sub(HANDOVER_GRACE_FULL_SECONDS)
            .ok_or_else(|| {
                grace_conflict(
                    record,
                    last_step,
                    "confirmed grace_until_secs underflows when deriving basis start",
                )
            })?,
    };
    let _ = format_unix_rfc3339(issued_at_secs)?;
    let _ = format_unix_rfc3339(basis_grace_secs)?;
    Ok((issued_at_secs, basis_grace_secs))
}

fn grace_conflict(record: &DurableHandoverRecord, last_step: &str, reason: &str) -> PartnerError {
    let axlic_id = record.direct_axlic_id.as_deref().unwrap_or("none");
    PartnerError::StaleEngagementConflict(format!(
        "Проверить срок: {reason}; handover_id={}; direct_axlic_id={axlic_id}; last_confirmed_step={last_step}",
        record.handover_id
    ))
}

fn format_unix_rfc3339(secs: i64) -> Result<String, PartnerError> {
    let ts = jiff::Timestamp::from_second(secs)
        .map_err(|e| PartnerError::Backend(format!("invalid unix timestamp {secs}: {e}")))?;
    Ok(ts.to_string())
}
