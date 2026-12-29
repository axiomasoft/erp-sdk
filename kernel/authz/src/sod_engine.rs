//! Domain-neutral Adaptive Segregation of Duties (SoD) engine, Dual-Control approval store,
//! one-hop delegation, and background `run_as` revalidation.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{
    ActorId, ActorKind, OrgId, PrefixedUlid, ProblemDetails, ProblemViolation, SessionId,
};
use erp_sdk_ports::HumanActorProof;
use serde::{Deserialize, Serialize};

use crate::human_actor_proof::{
    HumanActorProofVerifier, OperationProofBinding, TrustedMfaEvidence,
};
use crate::pdp::{DecisionEffect, GenericPdp, GenericSubjectSnapshot};
use crate::spi::{AbilityCatalog, SodGovernanceMode, SodRuleCatalog, SodRuleSpec, SodScope};

/// Minimum character count (trimmed) required for Break-Glass justification.
pub const BREAK_GLASS_MIN_REASON_CHARS: usize = 15;

/// Auto-escalation threshold for pending dual-control approvals (`24 hours`).
pub const DUAL_CONTROL_ESCALATION_SECS: i64 = 24 * 3600;

fn generate_id_prefixed(prefix: &'static str) -> Result<String, ProblemDetails> {
    PrefixedUlid::generate(prefix)
        .map(|u| u.to_string())
        .map_err(|e| ProblemDetails::from_code("axioma.infra.upstream_unavailable", e.to_string()))
}

/// Computes canonical real-human `principal_id = coalesce(on_behalf_of, initiator_user_id, actor_id)`.
#[must_use]
pub fn resolve_effective_principal<'a>(
    on_behalf_of: Option<&'a str>,
    initiator_user_id: Option<&'a str>,
    actor_id: &'a str,
) -> &'a str {
    on_behalf_of
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| initiator_user_id.map(str::trim).filter(|s| !s.is_empty()))
        .unwrap_or(actor_id)
}

/// Target item in a batch signing request checked for cross-entity mixing.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BatchSignItem {
    /// Target legal entity tax identifier.
    pub entity_tax_id: String,
    /// Optional organization ID.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub org_id: Option<OrgId>,
}

/// Audit record emitted synchronously inside the same transaction for advisory bypass or Break-Glass.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SodAuditRecord {
    /// Action (`"authz.sod.advisory_bypass"` or `"authz.sod.owner_break_glass"`).
    pub action: String,
    /// Severity (`"advisory"` or `"critical"`).
    pub severity: String,
    /// Organization ID.
    pub org_id: OrgId,
    /// Real human `principal_id`.
    pub principal_id: String,
    /// Triggered SoD rule code.
    pub rule_code: String,
    /// Resource ID.
    pub object_id: String,
    /// Justification / alert detail.
    pub reason: String,
}

/// Transactional audit sink; returning `Err` MUST roll back the parent mutation!
pub trait SodAuditSink {
    /// Persists an audit record inside the active mutation transaction.
    fn record_in_tx(&mut self, entry: SodAuditRecord) -> Result<(), ProblemDetails>;
}

/// In-memory transactional audit log for tests & local engine validation.
#[derive(Debug, Default, Clone)]
pub struct InMemorySodAuditSink {
    /// Recorded entries.
    pub entries: Vec<SodAuditRecord>,
    /// Failure injection toggle to verify atomic rollback when audit fails.
    pub inject_failure: bool,
}

impl SodAuditSink for InMemorySodAuditSink {
    fn record_in_tx(&mut self, entry: SodAuditRecord) -> Result<(), ProblemDetails> {
        if self.inject_failure {
            return Err(ProblemDetails::from_code(
                "axioma.infra.upstream_unavailable",
                "injected sys_audit_record write failure",
            ));
        }
        self.entries.push(entry);
        Ok(())
    }
}

/// Lifecycle status of a dual-control approval (`authz_approval`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ApprovalStatus {
    /// Waiting for second principal's decision (`HTTP 428`).
    PendingSecondApproval,
    /// Approved by two distinct principals with valid staff epochs.
    Approved,
    /// Rejected by second principal.
    Rejected,
    /// Revoked because either approver's `staff_epoch` changed before final execution.
    RevokedByStaffEpoch,
    /// One-time approval already consumed by a completed execution (replay prevented).
    Consumed,
}

/// Decision submitted for a pending dual-control approval.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ApprovalDecision {
    /// Approve and commit the bound operation.
    Approve,
    /// Reject the pending operation.
    Reject,
}

/// Persistent dual-control approval record (`authz_approval`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DualControlApproval {
    /// Approval identifier (`apr_...`).
    pub approval_id: String,
    /// Organization ID.
    pub org_id: OrgId,
    /// Resource type.
    pub resource_type: String,
    /// Resource ID.
    pub resource_id: String,
    /// Ability key requiring dual control.
    pub ability_key: String,
    /// JCS/SHA-256 digest binding both approvals to the exact same operation & payload.
    pub operation_digest: String,
    /// First approver principal ID.
    pub first_approver_id: String,
    /// First approval timestamp (Unix epoch seconds).
    pub first_approved_at_secs: i64,
    /// First approver's `staff_epoch` captured at first approval.
    pub first_approver_staff_epoch: u64,
    /// Currently assigned second-approver principal ID (changes only upon 24h escalation).
    pub assigned_approver_id: String,
    /// Configured deputy approver for >24h escalation.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deputy_approver_id: Option<String>,
    /// Timestamp when escalation occurred, if escalated.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub escalated_at_secs: Option<i64>,
    /// Second approver principal ID once decided.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub second_approver_id: Option<String>,
    /// Second approver's `staff_epoch` captured at second decision.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub second_approver_staff_epoch: Option<u64>,
    /// Always `2` for dual control.
    pub required_count: u8,
    /// Current approval status.
    pub status: ApprovalStatus,
    /// Optional reason.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

/// Machine outcome of deciding a [`DualControlApproval`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DualControlDecisionOutcome {
    /// Updated approval record.
    pub approval: DualControlApproval,
    /// Exact machine code (`"APPROVED"`, `"REJECTED"`, `"REVOKED_BY_STAFF_EPOCH"`).
    pub machine_status: String,
}

/// In-memory repository for `authz_approval` enforcing distinct principals, operation binding,
/// `REVOKED_BY_STAFF_EPOCH`, 24h assignee-only escalation, and single-winner concurrency.
#[derive(Debug, Default, Clone)]
pub struct DualControlStore {
    approvals: BTreeMap<String, DualControlApproval>,
}

impl DualControlStore {
    /// Creates a pending dual-control approval record (`required_count = 2`).
    #[allow(clippy::too_many_arguments)]
    pub fn create_pending(
        &mut self,
        org_id: OrgId,
        resource_type: impl Into<String>,
        resource_id: impl Into<String>,
        ability_key: impl Into<String>,
        operation_digest: impl Into<String>,
        first_approver_id: impl Into<String>,
        first_approver_staff_epoch: u64,
        assigned_approver_id: impl Into<String>,
        deputy_approver_id: Option<String>,
        now_secs: i64,
        reason: Option<String>,
    ) -> Result<DualControlApproval, ProblemDetails> {
        let approval_id = generate_id_prefixed("apr")?;
        let record = DualControlApproval {
            approval_id: approval_id.clone(),
            org_id,
            resource_type: resource_type.into(),
            resource_id: resource_id.into(),
            ability_key: ability_key.into(),
            operation_digest: operation_digest.into(),
            first_approver_id: first_approver_id.into(),
            first_approved_at_secs: now_secs,
            first_approver_staff_epoch,
            assigned_approver_id: assigned_approver_id.into(),
            deputy_approver_id,
            escalated_at_secs: None,
            second_approver_id: None,
            second_approver_staff_epoch: None,
            required_count: 2,
            status: ApprovalStatus::PendingSecondApproval,
            reason,
        };
        self.approvals.insert(approval_id, record.clone());
        Ok(record)
    }

    /// Lists approvals visible for `org_id`.
    #[must_use]
    pub fn list_for_org(&self, org_id: &OrgId) -> Vec<DualControlApproval> {
        self.approvals
            .values()
            .filter(|a| &a.org_id == org_id)
            .cloned()
            .collect()
    }

    /// Escalates pending approvals older than 24h by updating `assigned_approver_id` to
    /// `deputy_approver_id` ONLY (never bypassing dual control or lowering `required_count`).
    pub fn run_24h_escalation(&mut self, now_secs: i64) -> usize {
        let mut escalated = 0usize;
        for rec in self.approvals.values_mut() {
            if rec.status == ApprovalStatus::PendingSecondApproval
                && now_secs.saturating_sub(rec.first_approved_at_secs)
                    > DUAL_CONTROL_ESCALATION_SECS
                && rec.escalated_at_secs.is_none()
                && let Some(deputy) = rec.deputy_approver_id.clone()
            {
                rec.assigned_approver_id = deputy;
                rec.escalated_at_secs = Some(now_secs);
                escalated += 1;
            }
        }
        escalated
    }

    /// Submits the second decision on `approval_id`, rechecking operation digest binding, distinct
    /// principal identity, first approver's live `staff_epoch`, and atomic state transition.
    pub fn decide<F>(
        &mut self,
        approval_id: &str,
        org_id: &OrgId,
        second_principal_id: &str,
        expected_operation_digest: &str,
        decision: ApprovalDecision,
        live_staff_epoch_for: F,
    ) -> Result<DualControlDecisionOutcome, ProblemDetails>
    where
        F: Fn(&str) -> u64,
    {
        let rec = self.approvals.get_mut(approval_id).ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("approval `{approval_id}` not found"),
            )
        })?;
        if &rec.org_id != org_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "approval belongs to a different organization",
            ));
        }
        if rec.status != ApprovalStatus::PendingSecondApproval {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!(
                    "approval `{approval_id}` already finalized with status `{:?}`; duplicate execution prevented",
                    rec.status
                ),
            ));
        }
        if rec.operation_digest != expected_operation_digest {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                "approval operation digest mismatch: both decisions must bind to the exact same operation",
            ));
        }
        if rec.first_approver_id == second_principal_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.sod_conflict",
                "second approver principal_id must differ from first_approver_id",
            ));
        }

        let current_first_epoch = live_staff_epoch_for(&rec.first_approver_id);
        if current_first_epoch != rec.first_approver_staff_epoch {
            rec.status = ApprovalStatus::RevokedByStaffEpoch;
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                format!(
                    "REVOKED_BY_STAFF_EPOCH: first approver `{}` staff_epoch changed {} -> {}",
                    rec.first_approver_id, rec.first_approver_staff_epoch, current_first_epoch
                ),
            ));
        }

        let second_epoch = live_staff_epoch_for(second_principal_id);
        rec.second_approver_id = Some(second_principal_id.to_owned());
        rec.second_approver_staff_epoch = Some(second_epoch);
        let machine_status = match decision {
            ApprovalDecision::Approve => {
                rec.status = ApprovalStatus::Approved;
                "APPROVED"
            }
            ApprovalDecision::Reject => {
                rec.status = ApprovalStatus::Rejected;
                "REJECTED"
            }
        };

        Ok(DualControlDecisionOutcome {
            approval: rec.clone(),
            machine_status: machine_status.to_owned(),
        })
    }

    /// Verifies that `approval_id` is in `Approved` state for `(org_id, ability_key, resource_id,
    /// expected_operation_digest)` with two distinct principals whose live `staff_epoch` values
    /// still match their signing epochs, and atomically marks it `Consumed` (single-use).
    pub fn verify_and_consume<F>(
        &mut self,
        approval_id: &str,
        org_id: &OrgId,
        ability_key: &str,
        resource_id: &str,
        expected_operation_digest: &str,
        live_staff_epoch_for: F,
    ) -> Result<DualControlApproval, ProblemDetails>
    where
        F: Fn(&str) -> u64,
    {
        let rec = self.approvals.get_mut(approval_id).ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.auth.dual_control_required",
                format!("unknown or unverified approvalId `{approval_id}`"),
            )
        })?;
        if &rec.org_id != org_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "approval belongs to a different organization",
            ));
        }
        if rec.ability_key != ability_key || rec.resource_id != resource_id {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!(
                    "approval `{approval_id}` is bound to ({}, {}), not ({ability_key}, {resource_id})",
                    rec.ability_key, rec.resource_id
                ),
            ));
        }
        if rec.operation_digest != expected_operation_digest {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                "approval operation digest mismatch: payload changed since approval",
            ));
        }
        match rec.status {
            ApprovalStatus::Approved => {}
            ApprovalStatus::PendingSecondApproval => {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.dual_control_required",
                    format!("approval `{approval_id}` is still pending second approver decision"),
                ));
            }
            ApprovalStatus::Rejected => {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.permission_denied",
                    format!("approval `{approval_id}` was rejected"),
                ));
            }
            ApprovalStatus::RevokedByStaffEpoch => {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.partner_staff_revoked",
                    format!("REVOKED_BY_STAFF_EPOCH: approval `{approval_id}` was revoked"),
                ));
            }
            ApprovalStatus::Consumed => {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    format!("approval `{approval_id}` has already been consumed (one-time use)"),
                ));
            }
        }
        let Some(second_id) = rec.second_approver_id.as_deref() else {
            return Err(ProblemDetails::from_code(
                "axioma.auth.dual_control_required",
                format!("approval `{approval_id}` missing second approver"),
            ));
        };
        if second_id == rec.first_approver_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.sod_conflict",
                "dual-control approval signers must be distinct principals",
            ));
        }
        let live_first = live_staff_epoch_for(&rec.first_approver_id);
        if live_first != rec.first_approver_staff_epoch {
            rec.status = ApprovalStatus::RevokedByStaffEpoch;
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                format!(
                    "REVOKED_BY_STAFF_EPOCH: first approver `{}` staff_epoch changed {} -> {}",
                    rec.first_approver_id, rec.first_approver_staff_epoch, live_first
                ),
            ));
        }
        let Some(expected_second_epoch) = rec.second_approver_staff_epoch else {
            rec.status = ApprovalStatus::RevokedByStaffEpoch;
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                "approval missing second approver staff_epoch",
            ));
        };
        let live_second = live_staff_epoch_for(second_id);
        if live_second != expected_second_epoch {
            rec.status = ApprovalStatus::RevokedByStaffEpoch;
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                format!(
                    "REVOKED_BY_STAFF_EPOCH: second approver `{second_id}` staff_epoch changed {expected_second_epoch} -> {live_second}"
                ),
            ));
        }

        rec.status = ApprovalStatus::Consumed;
        Ok(rec.clone())
    }

    /// Reverts a `Consumed` approval back to `Approved` if the wrapped mutation fails before commit.
    pub fn rollback_consumption(&mut self, approval_id: &str) {
        if let Some(rec) = self.approvals.get_mut(approval_id)
            && rec.status == ApprovalStatus::Consumed
        {
            rec.status = ApprovalStatus::Approved;
        }
    }
}

/// Persistent verification status for resource-change latches (e.g. first-payment verification).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ResourceLatchState {
    /// Created/modified by `creator_principal_id`; self-approval blocked until another
    /// principal confirms the first operation on this resource.
    UnverifiedFirstPayment {
        /// Principal who created/changed the resource.
        creator_principal_id: String,
        /// Timestamp when resource was created/modified.
        changed_at_secs: i64,
    },
    /// Confirmed by a distinct principal (`verified_by != creator_principal_id`).
    Verified {
        /// Principal who confirmed the first successful operation.
        verified_by_principal_id: String,
        /// Confirmation timestamp.
        verified_at_secs: i64,
    },
}

/// One-hop delegation record (`max_delegation_depth = 1`, `re_delegable = false`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DelegationRecord {
    /// Delegation ID (`del_...`).
    pub id: String,
    /// Organization ID.
    pub org_id: OrgId,
    /// Original delegating principal (`from_user_id`).
    pub from_user_id: String,
    /// Delegatee user (`to_user_id`).
    pub to_user_id: String,
    /// Delegated ability key.
    pub ability_key: String,
    /// Expiration timestamp.
    pub expires_at_secs: i64,
    /// Always `false` (`max_delegation_depth = 1`).
    pub re_delegable: bool,
    /// Delegator's `pool_epoch` at delegation issuance.
    pub delegator_pool_epoch: u64,
    /// Whether revoked (`Some(ts)`).
    pub revoked_at_secs: Option<i64>,
}

impl DelegationRecord {
    /// Validates creating a new 1-hop delegation (rejecting re-delegation and `ai_forbidden` rights).
    #[allow(clippy::too_many_arguments)]
    pub fn create_one_hop(
        catalog: &dyn AbilityCatalog,
        org_id: OrgId,
        from_user_id: impl Into<String>,
        to_user_id: impl Into<String>,
        ability_key: impl Into<String>,
        expires_at_secs: i64,
        delegator_pool_epoch: u64,
        from_is_already_delegated: bool,
        delegator_currently_holds_ability: bool,
    ) -> Result<Self, ProblemDetails> {
        if from_is_already_delegated {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "max_delegation_depth = 1: delegated rights cannot be re-delegated (re_delegable = false)",
            ));
        }
        let ability_key = ability_key.into();
        if catalog.lookup(&ability_key).is_none_or(|s| s.ai_forbidden)
            || catalog.is_ai_forbidden(&ability_key)
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!("ability `{ability_key}` cannot be delegated"),
            ));
        }
        if !delegator_currently_holds_ability {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "delegator does not currently hold the delegated ability",
            ));
        }
        Ok(Self {
            id: generate_id_prefixed("del")?,
            org_id,
            from_user_id: from_user_id.into(),
            to_user_id: to_user_id.into(),
            ability_key,
            expires_at_secs,
            re_delegable: false,
            delegator_pool_epoch,
            revoked_at_secs: None,
        })
    }

    /// Validates whether this delegation is active at `now_secs` with current delegator rights &
    /// matching `pool_epoch`, returning `(to_user_id, from_user_id)` for SoD checks.
    pub fn verify_active(
        &self,
        now_secs: i64,
        live_delegator_pool_epoch: u64,
        delegator_currently_holds_ability: bool,
    ) -> Result<BTreeSet<String>, ProblemDetails> {
        if self.revoked_at_secs.is_some() || self.expires_at_secs <= now_secs {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "delegation expired or revoked",
            ));
        }
        if self.delegator_pool_epoch != live_delegator_pool_epoch {
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                format!(
                    "delegator pool_epoch changed {} -> {}",
                    self.delegator_pool_epoch, live_delegator_pool_epoch
                ),
            ));
        }
        if !delegator_currently_holds_ability {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "delegator no longer holds delegated ability",
            ));
        }
        let mut principals = BTreeSet::new();
        principals.insert(self.to_user_id.clone());
        principals.insert(self.from_user_id.clone());
        Ok(principals)
    }
}

/// Execution status of a background `run_as` task.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum BackgroundJobStatus {
    /// Step allowed and executed.
    Completed,
    /// Suspended because initiator rights, `staff_epoch`, or `placement_epoch` were revoked.
    SuspendedAuthz,
}

/// Re-validates a background `run_as` step against a live [`GenericSubjectSnapshot`].
#[must_use]
#[allow(clippy::too_many_arguments)]
pub fn revalidate_background_step_generic(
    catalog: &dyn AbilityCatalog,
    ability_key: &str,
    abac: &crate::boundary_abac::AbacContext,
    queued_staff_epoch: u64,
    queued_placement_epoch: i64,
    live_snapshot: &GenericSubjectSnapshot,
    live_rules_version: i64,
    live_staff_epoch: u64,
    live_placement_epoch: i64,
) -> BackgroundJobStatus {
    if queued_staff_epoch != live_staff_epoch
        || queued_placement_epoch != live_placement_epoch
        || live_snapshot.rules_version != live_rules_version
    {
        return BackgroundJobStatus::SuspendedAuthz;
    }
    let decision = GenericPdp::evaluate(catalog, live_snapshot, ability_key, abac);
    if decision.effect == DecisionEffect::Allow {
        BackgroundJobStatus::Completed
    } else {
        BackgroundJobStatus::SuspendedAuthz
    }
}

/// Owner Break-Glass override input (for controlled matrix mode).
#[derive(Debug, Clone)]
pub struct GenericBreakGlassInput<'a> {
    /// Whether the caller holds the owner break-glass persona.
    pub is_owner_persona: bool,
    /// Caller actor kind (must be `ActorKind::Human`).
    pub actor_kind: ActorKind,
    /// Authenticated actor ID.
    pub actor_user_id: &'a ActorId,
    /// Active session ID.
    pub session_id: &'a SessionId,
    /// Textual justification (`trimmed chars >= 15`).
    pub reason: &'a str,
    /// Fresh `HumanActorProof` (`<= 300s`).
    pub proof: Option<&'a HumanActorProof>,
    /// Server-side MFA evidence.
    pub trusted_evidence: Option<&'a TrustedMfaEvidence>,
    /// Server timestamp.
    pub now_secs: i64,
}

/// Rule-specific obligation flags for adaptive SoD evaluation.
#[derive(Debug, Clone)]
pub struct GenericSodContext {
    /// Organization ID.
    pub org_id: OrgId,
    /// Governance mode (`SOLO_FASTTRACK` or `CONTROLLED_MATRIX`).
    pub mode: Option<SodGovernanceMode>,
    /// Resource type.
    pub resource_type: String,
    /// Target resource ID.
    pub resource_id: String,
    /// Ability key being executed.
    pub ability_key: String,
    /// Real human `principal_id`.
    pub principal_id: String,
    /// Additional principals linked via 1-hop delegation.
    pub delegated_from_principals: BTreeSet<String>,
    /// Prior step principal ID on the same resource lifecycle, if any.
    pub prior_step_principal_id: Option<String>,
    /// Prior step ability key, if any.
    pub prior_step_ability: Option<String>,
    /// Optional monetary amount in minor units.
    pub amount_minor: Option<i64>,
    /// Optional threshold for conditional rule bypass (`three_way_match_limit`).
    pub threshold_limit_minor: Option<i64>,
    /// Optional latched resource key (e.g. bank account key).
    pub latched_resource_key: Option<String>,
    /// Abilities that check the latched resource key.
    pub latch_checked_abilities: Vec<String>,
    /// Optional batch signing items checked for cross-entity mixing.
    pub batch_sign_items: Vec<BatchSignItem>,
    /// Optional reason string.
    pub reason: Option<String>,
    /// Whether publish gates passed.
    pub publish_gates_passed: bool,
    /// Retention lock expiration timestamp (`retain_until_secs > now_secs` blocks shred).
    pub statutory_retain_until_secs: Option<i64>,
    /// Fresh MFA status for solo mode.
    pub solo_mfa_verified: bool,
    /// Whether dual-control second approval is required.
    pub requires_dual_control: bool,
    /// Pre-existing completed approval ID if second approver already approved.
    pub completed_approval_id: Option<String>,
    /// Canonical JCS SHA-256 operation digest for dual control.
    pub operation_digest: Option<String>,
    /// Live `staff_epoch` map per principal.
    pub live_staff_epochs: BTreeMap<String, u64>,
    /// Current timestamp (Unix epoch seconds).
    pub now_secs: i64,
}

/// Outcome of [`GenericAdaptiveSodEngine::evaluate_and_record`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SodEvalOutcome {
    /// Whether the operation may proceed immediately.
    pub allowed: bool,
    /// Advisory alert raised on latched resource bypass.
    pub alert_raised: bool,
    /// Recorded audit action if bypass or Break-Glass occurred.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub audit_action: Option<String>,
}

/// Policy configuration hooking product-specific rule codes into [`GenericAdaptiveSodEngine`].
#[derive(Debug, Clone, Copy)]
pub struct SodPolicyHooks<'a> {
    /// Rule code for latched resource conflicts (e.g. `"SOD-01"`).
    pub latch_rule_code: &'a str,
    /// Rule code for conditional amount-threshold bypass (e.g. `"SOD-06"`).
    pub threshold_rule_code: &'a str,
    /// Rule code for MFA-gated solo bypasses (e.g. `&["SOD-03", "SOD-10"]`).
    pub mfa_solo_rules: &'a [&'a str],
    /// Rule code requiring non-empty reason in solo mode (e.g. `"SOD-04"`).
    pub reason_solo_rule: &'a str,
    /// Rule code requiring publish gates in solo mode (e.g. `"SOD-09"`).
    pub publish_gate_solo_rule: &'a str,
    /// Ability key blocked by statutory retention lock (e.g. `"pii.subject.shred"`).
    pub shred_ability_key: &'a str,
    /// Default fallback rule code when dual control is required without a dynamic conflict.
    pub default_dual_control_rule: &'a str,
    /// Error code for cross-entity batch signing denial.
    pub cross_entity_error_code: &'a str,
    /// Error code for retention lock denial.
    pub retention_lock_error_code: &'a str,
}

/// Domain-neutral Adaptive SoD engine parameterized over any [`SodRuleCatalog`].
#[derive(Debug, Default, Clone)]
pub struct GenericAdaptiveSodEngine {
    latches: BTreeMap<(String, String), ResourceLatchState>,
    /// `DualControlApproval` store.
    pub approvals: DualControlStore,
}

impl GenericAdaptiveSodEngine {
    /// Checks static SoD over `∪ abilities(user)` against `catalog`.
    pub fn check_static_role_union(
        catalog: &dyn SodRuleCatalog,
        mode: SodGovernanceMode,
        user_union_abilities: &[String],
    ) -> Result<Option<String>, ProblemDetails> {
        let set: BTreeSet<&str> = user_union_abilities.iter().map(String::as_str).collect();
        for rule in catalog.rules() {
            if rule.scope == SodScope::BatchExecution {
                continue;
            }
            let has_a = rule.ability_a.iter().any(|a| set.contains(a));
            let has_b = rule.ability_b.iter().any(|b| set.contains(b));
            if has_a && has_b {
                match mode {
                    SodGovernanceMode::ControlledMatrix => {
                        return Err(ProblemDetails::from_code(
                            "axioma.auth.sod_conflict",
                            format!(
                                "static union SoD violation `{}`: conflicting abilities across assigned roles",
                                rule.code
                            ),
                        )
                        .with_status(409)
                        .with_violations(vec![ProblemViolation {
                            field: "roles".to_owned(),
                            code: rule.code.to_owned(),
                            message: rule.rationale.to_owned(),
                        }]));
                    }
                    SodGovernanceMode::SoloFasttrack => {
                        return Ok(Some(format!("advisory_warn:{}", rule.code)));
                    }
                }
            }
        }
        Ok(None)
    }

    /// Latches a newly created or modified resource key.
    pub fn latch_resource_change(
        &mut self,
        org_id: &OrgId,
        resource_key: &str,
        creator_principal_id: &str,
        now_secs: i64,
    ) {
        self.latches.insert(
            (org_id.as_str().to_owned(), resource_key.to_owned()),
            ResourceLatchState::UnverifiedFirstPayment {
                creator_principal_id: creator_principal_id.to_owned(),
                changed_at_secs: now_secs,
            },
        );
    }

    /// Confirms the first successful operation on a latched resource by a distinct principal.
    pub fn confirm_first_operation(
        &mut self,
        org_id: &OrgId,
        resource_key: &str,
        approver_principal_id: &str,
        now_secs: i64,
    ) -> Result<(), ProblemDetails> {
        let key = (org_id.as_str().to_owned(), resource_key.to_owned());
        if let Some(ResourceLatchState::UnverifiedFirstPayment {
            creator_principal_id,
            ..
        }) = self.latches.get(&key)
            && creator_principal_id == approver_principal_id
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.sod_conflict",
                "first operation on new/changed resource must be confirmed by a different principal",
            ));
        }
        self.latches.insert(
            key,
            ResourceLatchState::Verified {
                verified_by_principal_id: approver_principal_id.to_owned(),
                verified_at_secs: now_secs,
            },
        );
        Ok(())
    }

    /// Returns current latch state for `(org_id, resource_key)`.
    #[must_use]
    pub fn resource_latch(
        &self,
        org_id: &OrgId,
        resource_key: &str,
    ) -> Option<&ResourceLatchState> {
        self.latches
            .get(&(org_id.as_str().to_owned(), resource_key.to_owned()))
    }

    /// Evaluates SoD rules at execution time and atomically writes any required audit record.
    pub fn evaluate_and_record<S: SodAuditSink>(
        &mut self,
        catalog: &dyn SodRuleCatalog,
        hooks: &SodPolicyHooks<'_>,
        ctx: &GenericSodContext,
        break_glass: Option<&GenericBreakGlassInput<'_>>,
        audit_sink: &mut S,
    ) -> Result<SodEvalOutcome, ProblemDetails> {
        let mode = ctx.mode.unwrap_or(SodGovernanceMode::ControlledMatrix);

        if !ctx.batch_sign_items.is_empty() {
            let mut distinct_tax_ids = BTreeSet::new();
            let mut distinct_orgs = BTreeSet::new();
            for item in &ctx.batch_sign_items {
                distinct_tax_ids.insert(item.entity_tax_id.trim());
                if let Some(oid) = &item.org_id {
                    distinct_orgs.insert(oid.as_str());
                }
            }
            if distinct_tax_ids.len() > 1 || distinct_orgs.len() > 1 {
                return Err(ProblemDetails::from_code(
                    hooks.cross_entity_error_code,
                    "batch signing across multiple legal entities is prohibited in all modes",
                )
                .with_violations(vec![ProblemViolation {
                    field: "targets".to_owned(),
                    code: "sod.batch.no_cross_entity_sign".to_owned(),
                    message: "All batch-signed documents must share one entity tax ID and org_id"
                        .to_owned(),
                }]));
            }
        }

        if ctx.ability_key == hooks.shred_ability_key
            && let Some(retain_until) = ctx.statutory_retain_until_secs
            && retain_until > ctx.now_secs
        {
            return Err(ProblemDetails::from_code(
                hooks.retention_lock_error_code,
                format!(
                    "retention deadline ({retain_until} > {}) is binding and cannot be bypassed",
                    ctx.now_secs
                ),
            ));
        }

        let conflict_rule = self.detect_dynamic_conflict(catalog, hooks, ctx);
        let Some(rule) = conflict_rule else {
            if mode == SodGovernanceMode::ControlledMatrix && ctx.requires_dual_control {
                if let Some(bg) = break_glass {
                    let rule_ref = catalog
                        .lookup_rule(hooks.default_dual_control_rule)
                        .or_else(|| catalog.rules().first())
                        .ok_or_else(|| {
                            ProblemDetails::from_code(
                                "axioma.validation.invalid_payload",
                                "empty SoD rule catalog",
                            )
                        })?;
                    return self.execute_owner_break_glass(hooks, rule_ref, ctx, bg, audit_sink);
                }
                let Some(approval_id) = ctx.completed_approval_id.as_deref() else {
                    return Err(ProblemDetails::from_code(
                        "axioma.auth.dual_control_required",
                        "DualControlObligation pending second approver decision",
                    ));
                };
                let expected_digest = ctx.operation_digest.as_deref().ok_or_else(|| {
                    ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        "dual-control execution requires canonical operation_digest",
                    )
                })?;
                self.approvals.verify_and_consume(
                    approval_id,
                    &ctx.org_id,
                    &ctx.ability_key,
                    &ctx.resource_id,
                    expected_digest,
                    |uid| ctx.live_staff_epochs.get(uid).copied().unwrap_or(1),
                )?;
            }
            return Ok(SodEvalOutcome {
                allowed: true,
                alert_raised: false,
                audit_action: None,
            });
        };

        if mode == SodGovernanceMode::SoloFasttrack {
            self.enforce_solo_obligations(hooks, rule.code, ctx)?;
            let action = "authz.sod.advisory_bypass".to_owned();
            audit_sink.record_in_tx(SodAuditRecord {
                action: action.clone(),
                severity: "advisory".to_owned(),
                org_id: ctx.org_id.clone(),
                principal_id: ctx.principal_id.clone(),
                rule_code: rule.code.to_owned(),
                object_id: ctx.resource_id.clone(),
                reason: ctx
                    .reason
                    .clone()
                    .unwrap_or_else(|| format!("solo advisory bypass for {}", rule.code)),
            })?;
            return Ok(SodEvalOutcome {
                allowed: true,
                alert_raised: rule.code == hooks.latch_rule_code,
                audit_action: Some(action),
            });
        }

        if let Some(bg) = break_glass {
            return self.execute_owner_break_glass(hooks, rule, ctx, bg, audit_sink);
        }

        if ctx.requires_dual_control && ctx.completed_approval_id.is_none() {
            return Err(ProblemDetails::from_code(
                "axioma.auth.dual_control_required",
                format!("{}: second approver required via authz_approval", rule.code),
            ));
        }

        Err(ProblemDetails::from_code(
            "axioma.auth.sod_conflict",
            format!(
                "{} violation: principal `{}` cannot perform both sides (`{}`)",
                rule.code, ctx.principal_id, rule.rationale
            ),
        )
        .with_violations(vec![ProblemViolation {
            field: "principalId".to_owned(),
            code: rule.code.to_owned(),
            message: rule.rationale.to_owned(),
        }]))
    }

    fn detect_dynamic_conflict<'a>(
        &self,
        catalog: &'a dyn SodRuleCatalog,
        hooks: &SodPolicyHooks<'_>,
        ctx: &GenericSodContext,
    ) -> Option<&'a SodRuleSpec> {
        if let Some(res_key) = ctx.latched_resource_key.as_deref()
            && ctx
                .latch_checked_abilities
                .iter()
                .any(|a| a == &ctx.ability_key)
            && let Some(ResourceLatchState::UnverifiedFirstPayment {
                creator_principal_id,
                ..
            }) = self.resource_latch(&ctx.org_id, res_key)
            && is_same_principal(ctx, creator_principal_id)
        {
            return catalog.lookup_rule(hooks.latch_rule_code);
        }

        let prior_principal = ctx.prior_step_principal_id.as_deref()?;
        if !is_same_principal(ctx, prior_principal) {
            return None;
        }
        let prior_ab = ctx.prior_step_ability.as_deref()?;

        for rule in catalog.rules() {
            if rule.scope == SodScope::BatchExecution {
                continue;
            }
            if rule.ability_a.contains(&prior_ab)
                && rule.ability_b.contains(&ctx.ability_key.as_str())
            {
                if rule.code == hooks.threshold_rule_code
                    && let (Some(amt), Some(limit)) = (ctx.amount_minor, ctx.threshold_limit_minor)
                    && amt <= limit
                {
                    return None;
                }
                return Some(rule);
            }
        }
        None
    }

    fn enforce_solo_obligations(
        &self,
        hooks: &SodPolicyHooks<'_>,
        rule_code: &str,
        ctx: &GenericSodContext,
    ) -> Result<(), ProblemDetails> {
        if hooks.mfa_solo_rules.contains(&rule_code) && !ctx.solo_mfa_verified {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!("{rule_code} in SOLO_FASTTRACK requires step-up MFA verification"),
            ));
        }
        if rule_code == hooks.reason_solo_rule
            && ctx
                .reason
                .as_deref()
                .map(str::trim)
                .is_none_or(str::is_empty)
        {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("{rule_code} requires non-empty reason (ReasonRequiredObligation)"),
            ));
        }
        if rule_code == hooks.publish_gate_solo_rule && !ctx.publish_gates_passed {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("{rule_code} in SOLO_FASTTRACK requires all publish gates to pass"),
            ));
        }
        Ok(())
    }

    fn execute_owner_break_glass<S: SodAuditSink>(
        &self,
        hooks: &SodPolicyHooks<'_>,
        rule: &SodRuleSpec,
        ctx: &GenericSodContext,
        bg: &GenericBreakGlassInput<'_>,
        audit_sink: &mut S,
    ) -> Result<SodEvalOutcome, ProblemDetails> {
        if !bg.is_owner_persona || bg.actor_kind != ActorKind::Human {
            return Err(ProblemDetails::from_code(
                "axioma.auth.sod_conflict",
                "Break-Glass override is restricted strictly to interactive human owner",
            ));
        }
        let trimmed_reason = bg.reason.trim();
        if trimmed_reason.chars().count() < BREAK_GLASS_MIN_REASON_CHARS {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!(
                    "Break-Glass reason must be at least {BREAK_GLASS_MIN_REASON_CHARS} non-whitespace characters"
                ),
            ));
        }
        let op_binding = OperationProofBinding {
            resource_scope: ctx
                .resource_id
                .parse()
                .ok()
                .map(|id| (ctx.org_id.clone(), id)),
            ability_key: ctx.ability_key.clone(),
            amount_minor: ctx.amount_minor,
            account: ctx.latched_resource_key.clone(),
        };
        HumanActorProofVerifier::verify(
            bg.proof,
            bg.trusted_evidence,
            bg.actor_user_id,
            bg.session_id,
            Some(&op_binding),
            bg.now_secs,
        )?;
        let action = "authz.sod.owner_break_glass".to_owned();
        audit_sink.record_in_tx(SodAuditRecord {
            action: action.clone(),
            severity: "critical".to_owned(),
            org_id: ctx.org_id.clone(),
            principal_id: ctx.principal_id.clone(),
            rule_code: rule.code.to_owned(),
            object_id: ctx.resource_id.clone(),
            reason: trimmed_reason.to_owned(),
        })?;
        Ok(SodEvalOutcome {
            allowed: true,
            alert_raised: rule.code == hooks.latch_rule_code,
            audit_action: Some(action),
        })
    }
}

fn is_same_principal(ctx: &GenericSodContext, other: &str) -> bool {
    ctx.principal_id == other || ctx.delegated_from_principals.contains(other)
}
