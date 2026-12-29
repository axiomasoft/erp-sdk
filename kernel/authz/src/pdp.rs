//! Generic synchronous Policy Decision Point (`GenericPdp::evaluate`) parameterized by
//! [`AbilityCatalog`], plus canonical decision traces and catalog Merkle roots.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{ActorKind, DecisionRefId, OrgId, ProblemDetails, jcs_sha256_hex};
use serde::{Deserialize, Serialize};

use crate::ability::{AbilityBitMask, SensitivityLevel};
use crate::boundary_abac::{AbacCondition, AbacContext};
use crate::spi::AbilityCatalog;

/// Authorization obligations emitted by PDP evaluation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PdpObligations {
    /// Requires fresh `HumanActorProof` (`age <= 300s`).
    pub requires_mfa: bool,
    /// Requires synchronous WORM `authz_read_audit` in the same DB transaction.
    pub audit_read: bool,
    /// Sensitivity classification of the evaluated ability.
    pub sensitivity: SensitivityLevel,
}

/// Decision effect (`Allow` or `Deny`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DecisionEffect {
    /// Permitted (subject to returned obligations).
    Allow,
    /// Denied by system barrier or missing positive grant.
    Deny,
}

/// Domain-neutral precompiled subject snapshot evaluated by [`GenericPdp`].
#[derive(Debug, Clone)]
pub struct GenericSubjectSnapshot {
    /// Organization scope (`org_...`).
    pub org_id: OrgId,
    /// Authenticated user ID (`usr_...`).
    pub user_id: String,
    /// Actor kind (`Human`, `Ai`, `Service`).
    pub actor_kind: ActorKind,
    /// `true` if initiated or delegated by an AI agent.
    pub delegated_by_ai: bool,
    /// Canonical active persona key (`|active_persona| == 1`).
    pub active_persona: String,
    /// Effective ability bitmask (`user_abilities ∩ persona_mask`, stripped of `ai_forbidden` for AI).
    pub effective_mask: AbilityBitMask,
    /// Raw union of all user role abilities before persona masking.
    pub raw_user_mask: AbilityBitMask,
    /// Active persona ceiling bitmask.
    pub persona_mask: AbilityBitMask,
    /// Optional ABAC predicates per ability key (disjunction across granting roles).
    pub ability_conditions: BTreeMap<String, Vec<AbacCondition>>,
    /// Allowed direction IDs (`["*"]` = unrestricted).
    pub direction_scope: Vec<String>,
    /// Resource IDs explicitly granted via `authz_resource_grant`.
    pub executive_secret_grants: BTreeSet<String>,
    /// Live `authz_rules_version` at compile time (`0 TTL` invalidation key).
    pub rules_version: i64,
}

/// Synchronous result returned by [`GenericPdp::evaluate`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GenericPdpDecision {
    /// Unique decision reference (`dec_...`).
    pub decision_ref: DecisionRefId,
    /// `Allow` or `Deny`.
    pub effect: DecisionEffect,
    /// Human- and machine-readable reason code.
    pub reason: String,
    /// Evaluated ability key.
    pub ability_key: String,
    /// Active persona key evaluated.
    pub active_persona: String,
    /// Obligations to enforce if allowed.
    pub obligations: PdpObligations,
}

impl GenericPdpDecision {
    /// Converts a `Deny` verdict into canonical RFC 9457 `403` [`ProblemDetails`].
    #[must_use]
    pub fn into_problem(&self, code: &str) -> ProblemDetails {
        let mut pd = ProblemDetails::from_code(
            code,
            format!(
                "PDP denied `{}` under persona `{}`: {}",
                self.ability_key, self.active_persona, self.reason
            ),
        );
        pd.decision_ref = Some(self.decision_ref.to_string());
        pd
    }
}

/// Computes a deterministic SHA-256 Merkle root over a sorted [`AbilityCatalog`].
pub fn compute_catalog_merkle_root(catalog: &dyn AbilityCatalog) -> Result<String, ProblemDetails> {
    let mut keys: Vec<(&str, u8, bool, bool)> = catalog
        .abilities()
        .iter()
        .map(|s| (s.key, s.bit_index, s.ai_forbidden, s.requires_mfa))
        .collect();
    keys.sort_unstable_by(|a, b| a.0.cmp(b.0));
    jcs_sha256_hex(&keys)
        .map_err(|e| ProblemDetails::from_code("axioma.validation.invalid_payload", e.to_string()))
}

/// Generic synchronous Policy Decision Point evaluating against any [`AbilityCatalog`].
pub struct GenericPdp;

impl GenericPdp {
    /// Evaluates `ability_key` for `snapshot` and `abac_ctx` against `catalog` in O(1) bitmask time.
    #[must_use]
    pub fn evaluate(
        catalog: &dyn AbilityCatalog,
        snapshot: &GenericSubjectSnapshot,
        ability_key: &str,
        abac_ctx: &AbacContext,
    ) -> GenericPdpDecision {
        let decision_ref = DecisionRefId::generate();
        let Some(spec) = catalog.lookup(ability_key) else {
            return deny_decision(
                decision_ref,
                ability_key,
                &snapshot.active_persona,
                SensitivityLevel::Internal,
                "unknown_ability_key",
            );
        };

        let is_ai = snapshot.actor_kind == ActorKind::Ai || snapshot.delegated_by_ai;
        if is_ai && catalog.is_ai_forbidden(ability_key) {
            return deny_decision(
                decision_ref,
                ability_key,
                &snapshot.active_persona,
                spec.sensitivity,
                "ai_execution_forbidden",
            );
        }

        if !snapshot.effective_mask.contains_bit(spec.bit_index) {
            let reason = if snapshot.raw_user_mask.contains_bit(spec.bit_index)
                && !snapshot.persona_mask.contains_bit(spec.bit_index)
            {
                "masked_by_active_persona"
            } else {
                "missing_ability_grant"
            };
            return deny_decision(
                decision_ref,
                ability_key,
                &snapshot.active_persona,
                spec.sensitivity,
                reason,
            );
        }

        if abac_ctx.is_executive_secret {
            let granted = abac_ctx
                .resource_id
                .as_ref()
                .is_some_and(|rid| snapshot.executive_secret_grants.contains(rid));
            if !granted {
                return deny_decision(
                    decision_ref,
                    ability_key,
                    &snapshot.active_persona,
                    spec.sensitivity,
                    "missing_executive_secret_resource_grant",
                );
            }
        }

        let conds = snapshot
            .ability_conditions
            .get(ability_key)
            .map(Vec::as_slice)
            .unwrap_or(&[]);

        if spec.amount_limit_required && conds.is_empty() {
            return deny_decision(
                decision_ref,
                ability_key,
                &snapshot.active_persona,
                spec.sensitivity,
                "missing_mandatory_amount_limit",
            );
        }

        if !conds.is_empty() {
            let satisfied = conds
                .iter()
                .any(|c| c.evaluate(&snapshot.user_id, &snapshot.direction_scope, abac_ctx));
            if !satisfied {
                return deny_decision(
                    decision_ref,
                    ability_key,
                    &snapshot.active_persona,
                    spec.sensitivity,
                    "abac_condition_unsatisfied",
                );
            }
        }

        GenericPdpDecision {
            decision_ref,
            effect: DecisionEffect::Allow,
            reason: "allow".to_owned(),
            ability_key: ability_key.to_owned(),
            active_persona: snapshot.active_persona.clone(),
            obligations: PdpObligations {
                requires_mfa: spec.requires_mfa,
                audit_read: spec.sensitivity.requires_audit_read(),
                sensitivity: spec.sensitivity,
            },
        }
    }
}

fn deny_decision(
    decision_ref: DecisionRefId,
    ability_key: &str,
    active_persona: &str,
    sensitivity: SensitivityLevel,
    reason: &str,
) -> GenericPdpDecision {
    GenericPdpDecision {
        decision_ref,
        effect: DecisionEffect::Deny,
        reason: reason.to_owned(),
        ability_key: ability_key.to_owned(),
        active_persona: active_persona.to_owned(),
        obligations: PdpObligations {
            requires_mfa: false,
            audit_read: false,
            sensitivity,
        },
    }
}

/// Stage at which server-side direction and context checks are enforced.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ScopeCheckStage {
    /// Before aggregating a summary/report.
    BeforeAggregation,
    /// When drilling down from a summary row into a primary document.
    RowDrilldown,
    /// When preparing or committing a write operation.
    WriteCommit,
}

/// Safe recovery step returned when a context-bound authorization check fails.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ContextRecoveryAction {
    /// Operation is authorized and may proceed.
    Proceed,
    /// Unknown scope or org mismatch: stop query and return to company selection.
    ReturnToOrgSelection,
    /// Context/epoch/assignment changed or direction denied: cancel write and re-read in new context.
    CancelWriteAndReRead,
}

/// Parses `TenantCtx::visible_direction_ids` fail-closed.
/// Empty or malformed scopes are rejected with `axioma.auth.direction_scope_unknown`.
pub fn parse_direction_scope(raw: &str) -> Result<Vec<String>, ProblemDetails> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(ProblemDetails::from_code(
            "axioma.auth.direction_scope_unknown",
            "visible_direction_ids is empty or unknown; stop query and select organization",
        ));
    }
    let mut out = Vec::new();
    for part in trimmed.split(',') {
        let token = part.trim();
        if token.is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.auth.direction_scope_unknown",
                format!("malformed visible_direction_ids `{raw}` contains empty direction entry"),
            ));
        }
        out.push(token.to_owned());
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ability::{AbilitySpec, WriteTier};

    struct SampleCatalog;
    const SAMPLE_ABILITIES: &[AbilitySpec] = &[
        AbilitySpec {
            bit_index: 0,
            key: "doc.order.read",
            resource_type: "doc_header",
            write_tier: WriteTier::Tier0Read,
            sensitivity: SensitivityLevel::Commercial,
            ai_forbidden: false,
            requires_mfa: false,
            amount_limit_required: false,
        },
        AbilitySpec {
            bit_index: 1,
            key: "doc.order.sign",
            resource_type: "doc_header",
            write_tier: WriteTier::Tier3Critical,
            sensitivity: SensitivityLevel::Commercial,
            ai_forbidden: true,
            requires_mfa: true,
            amount_limit_required: false,
        },
    ];

    impl AbilityCatalog for SampleCatalog {
        fn abilities(&self) -> &[AbilitySpec] {
            SAMPLE_ABILITIES
        }
        fn ai_forbidden_keys(&self) -> &[&'static str] {
            &["doc.order.sign"]
        }
    }

    #[test]
    fn generic_pdp_enforces_persona_mask_and_ai_forbidden_lock() {
        let mask = AbilityBitMask::EMPTY.with_bit(0).with_bit(1);
        let snap = GenericSubjectSnapshot {
            org_id: OrgId::generate(),
            user_id: "usr_01".to_owned(),
            actor_kind: ActorKind::Ai,
            delegated_by_ai: false,
            active_persona: "operator".to_owned(),
            effective_mask: mask,
            raw_user_mask: mask,
            persona_mask: mask,
            ability_conditions: BTreeMap::new(),
            direction_scope: vec!["*".to_owned()],
            executive_secret_grants: BTreeSet::new(),
            rules_version: 1,
        };
        let read_verdict = GenericPdp::evaluate(
            &SampleCatalog,
            &snap,
            "doc.order.read",
            &AbacContext::default(),
        );
        assert_eq!(read_verdict.effect, DecisionEffect::Allow);

        let sign_verdict = GenericPdp::evaluate(
            &SampleCatalog,
            &snap,
            "doc.order.sign",
            &AbacContext::default(),
        );
        assert_eq!(sign_verdict.effect, DecisionEffect::Deny);
        assert_eq!(sign_verdict.reason, "ai_execution_forbidden");

        let root = compute_catalog_merkle_root(&SampleCatalog).expect("merkle root");
        assert_eq!(root.len(), 64);
    }
}
