//! Source provenance, immutable plan bounds and a separate human confirmation session.

use base64::{Engine, engine::general_purpose::STANDARD};
use erp_sdk_core::{
    ActorKind, OrgId, PrefixedUlid, ProblemDetails, SessionId, TenantCtx, canonicalize_jcs_bytes,
    jcs_sha256_hex,
};
use erp_sdk_ports::{HitlDecision, HumanActorProof, Proposal};
use hmac::{Hmac, KeyInit, Mac};
use serde::{Deserialize, Serialize};
use sha2::Sha256;

use crate::{HumanActorProofVerifier, OperationProofBinding, TrustedMfaEvidence};

fn denied(reason: &str) -> ProblemDetails {
    ProblemDetails::from_code("axioma.auth.ai_execution_forbidden", reason)
}

fn invalid(reason: impl ToString) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", reason.to_string())
}

/// External bytes encoded as data, with a separate authenticated provenance field.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct SpotlightedData {
    source_id: PrefixedUlid,
    data_base64: String,
    #[serde(rename = "x-provenance")]
    provenance: String,
}

/// Authenticates external data under the particular plan and source it came from.
pub struct SpotlightingEncoder(Hmac<Sha256>);

impl SpotlightingEncoder {
    /// The caller supplies a trusted 256-bit provenance key.
    pub fn new(key: &[u8; 32]) -> Result<Self, ProblemDetails> {
        Hmac::new_from_slice(key).map(Self).map_err(invalid)
    }

    fn mac(
        &self,
        plan: &FrozenPlanBounds,
        data: &SpotlightedData,
    ) -> Result<Hmac<Sha256>, ProblemDetails> {
        let mut mac = self.0.clone();
        let message = (
            "x-provenance/v1",
            plan.plan_sha256(),
            &data.source_id,
            &data.data_base64,
        );
        mac.update(&canonicalize_jcs_bytes(&message).map_err(invalid)?);
        Ok(mac)
    }

    /// Enclose source bytes and attach their plan-bound HMAC.
    pub fn encode(
        &self,
        plan: &FrozenPlanBounds,
        source_id: PrefixedUlid,
        bytes: &[u8],
    ) -> Result<SpotlightedData, ProblemDetails> {
        let mut data = SpotlightedData {
            source_id,
            data_base64: STANDARD.encode(bytes),
            provenance: String::new(),
        };
        data.provenance = hex::encode(self.mac(plan, &data)?.finalize().into_bytes());
        Ok(data)
    }

    /// Admit data to the source session only after authenticating the source and tag.
    /// A successful verification quarantines the session before its caller can consume the data.
    pub fn verify(
        &self,
        plan: &FrozenPlanBounds,
        expected_source: &PrefixedUlid,
        session: &mut TwoSessionTaintAirlock,
        data: &SpotlightedData,
    ) -> Result<(), ProblemDetails> {
        if expected_source != &data.source_id
            || session.org_id != plan.proposal.org_id
            || session.session_id != plan.proposal.source_session_id
        {
            return Err(denied("Unexpected external data source"));
        }
        let mut tag = [0; 32];
        hex::decode_to_slice(&data.provenance, &mut tag)
            .map_err(|_| denied("Malformed x-provenance"))?;
        self.mac(plan, data)?
            .verify_slice(&tag)
            .map_err(|_| denied("Invalid x-provenance"))?;
        session.mark_tainted();
        Ok(())
    }
}

/// Session state loaded from trusted storage. Within a session taint only moves to true.
pub struct TwoSessionTaintAirlock {
    org_id: OrgId,
    session_id: SessionId,
    is_tainted: bool,
}

impl TwoSessionTaintAirlock {
    /// Restore the persisted session label.
    #[must_use]
    pub fn new(org_id: OrgId, session_id: SessionId, is_tainted: bool) -> Self {
        Self {
            org_id,
            session_id,
            is_tainted,
        }
    }

    /// Mark this session before exposing external data, including authenticated external data.
    pub fn mark_tainted(&mut self) {
        self.is_tainted = true;
    }

    /// True once external data has entered this session.
    #[must_use]
    pub const fn is_tainted(&self) -> bool {
        self.is_tainted
    }

    /// Once tainted, a session may only call `stage_*` draft tools (never commit tools).
    #[must_use]
    pub fn permits_tool(&self, tool_name: &str) -> bool {
        if !self.is_tainted {
            return true;
        }
        let Some(suffix) = tool_name.strip_prefix("stage_") else {
            return false;
        };
        !suffix.is_empty()
            && suffix
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    }

    /// Rejects tainted sessions from acting as a human confirmation session.
    pub fn ensure_clean_confirmation_session(
        &self,
        expected_org: &OrgId,
        expected_session: &SessionId,
    ) -> Result<(), ProblemDetails> {
        if self.is_tainted || &self.org_id != expected_org || &self.session_id != expected_session {
            return Err(denied(
                "Confirmation requires a clean untainted human session in the same organization",
            ));
        }
        Ok(())
    }
}

/// Immutable agent proposal sealed by its canonical RFC 8785 JCS SHA-256 hash.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FrozenPlanBounds {
    proposal: Proposal,
    plan_sha256: String,
}

impl FrozenPlanBounds {
    /// Freezes `proposal` and seals its canonical JCS digest.
    pub fn freeze(proposal: Proposal) -> Result<Self, ProblemDetails> {
        if proposal.ability_key.trim().is_empty() || proposal.revision == 0 {
            return Err(invalid(
                "proposal requires non-empty ability_key and revision >= 1",
            ));
        }
        let plan_sha256 = jcs_sha256_hex(&proposal).map_err(invalid)?;
        Ok(Self {
            proposal,
            plan_sha256,
        })
    }

    /// Returns the sealed proposal.
    #[must_use]
    pub const fn proposal(&self) -> &Proposal {
        &self.proposal
    }

    /// Returns the 64-hex RFC 8785 JCS SHA-256 digest of the sealed proposal.
    #[must_use]
    pub fn plan_sha256(&self) -> &str {
        &self.plan_sha256
    }

    /// Derives a [`PendingDecision`] bound to an explicit human [`HitlDecision`].
    pub fn decision(&self, decision: &HitlDecision) -> Result<PendingDecision, ProblemDetails> {
        let (plan, verb) = match decision {
            HitlDecision::Approve => (self.clone(), "approve"),
            HitlDecision::Reject => (self.clone(), "reject"),
            HitlDecision::EditAndCommit { after } => {
                let mut edited = self.proposal.clone();
                if edited.preview.after.currency != after.currency {
                    return Err(invalid("edited amount currency mismatch"));
                }
                edited.preview.after = *after;
                edited.revision = edited
                    .revision
                    .checked_add(1)
                    .ok_or_else(|| invalid("proposal revision overflow"))?;
                (Self::freeze(edited)?, "edit_and_commit")
            }
        };
        let challenge = format!("hitl:{verb}:{}", plan.plan_sha256());
        Ok(PendingDecision {
            plan,
            decision: decision.clone(),
            challenge,
        })
    }
}

/// Unverified human decision bound to a [`FrozenPlanBounds`] challenge string.
#[derive(Clone, Debug)]
pub struct PendingDecision {
    plan: FrozenPlanBounds,
    decision: HitlDecision,
    challenge: String,
}

/// Verified outcome of a human-in-the-loop confirmation step.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ConfirmedDecision {
    /// Human approved (or edited and committed) the frozen plan.
    Commit(Box<FrozenPlanBounds>),
    /// Human explicitly rejected the proposal.
    Rejected,
}

impl PendingDecision {
    /// Returns the frozen plan associated with this pending decision.
    #[must_use]
    pub const fn plan(&self) -> &FrozenPlanBounds {
        &self.plan
    }

    /// Returns the MFA challenge operation string bound to this exact plan hash and verb.
    #[must_use]
    pub fn challenge(&self) -> &str {
        &self.challenge
    }

    /// Verifies human actor, SoD separation from initiator, clean untainted confirmation session,
    /// and fresh [`HumanActorProof`] + [`TrustedMfaEvidence`] bound to [`Self::challenge`].
    pub fn verify(
        self,
        ctx: &TenantCtx,
        confirmation_session: &TwoSessionTaintAirlock,
        proof: &HumanActorProof,
        evidence: &TrustedMfaEvidence,
        now_epoch_seconds: i64,
    ) -> Result<ConfirmedDecision, ProblemDetails> {
        if ctx.actor_kind != ActorKind::Human {
            return Err(denied(
                "HITL confirmation requires an authenticated human actor",
            ));
        }
        if ctx.org_id != self.plan.proposal.org_id {
            return Err(denied("HITL confirmation organization mismatch"));
        }
        if ctx.actor_id == self.plan.proposal.initiator_actor_id {
            return Err(denied(
                "SoD violation: initiator cannot self-approve proposal",
            ));
        }
        if ctx.session_id == self.plan.proposal.source_session_id {
            return Err(denied(
                "HITL confirmation must occur in a separate human session",
            ));
        }
        confirmation_session.ensure_clean_confirmation_session(&ctx.org_id, &ctx.session_id)?;

        let binding = OperationProofBinding {
            resource_scope: None,
            ability_key: self.challenge.clone(),
            amount_minor: None,
            account: None,
        };
        HumanActorProofVerifier::verify(
            Some(proof),
            Some(evidence),
            &ctx.actor_id,
            &ctx.session_id,
            Some(&binding),
            now_epoch_seconds,
        )?;

        match self.decision {
            HitlDecision::Approve | HitlDecision::EditAndCommit { .. } => {
                Ok(ConfirmedDecision::Commit(Box::new(self.plan)))
            }
            HitlDecision::Reject => Ok(ConfirmedDecision::Rejected),
        }
    }
}
