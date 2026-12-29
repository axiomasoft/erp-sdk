//! Domain-neutral [`HumanActorProofVerifier`] reusing `erp_sdk_ports::HumanActorProof`.

use erp_sdk_core::{ActorId, OrgId, PrefixedUlid, ProblemDetails, SessionId};
use erp_sdk_ports::HumanActorProof;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Execution phase at which an `ai_forbidden` or step-up check is enforced.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ExecutionPhase {
    /// Pre-commit PDP admission check.
    PdpPrepare,
    /// Transactional commit guard inside write TX.
    Tx2Commit,
    /// MCP / tool registration barrier.
    McpRegister,
}

/// Verified server-side MFA evidence bound to an interactive human session.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TrustedMfaEvidence {
    /// Authenticated human actor ID (`usr_...`).
    pub actor_user_id: ActorId,
    /// Active session ID (`ses_...`).
    pub session_id: SessionId,
    /// Verified cryptographic factor (e.g. `"webauthn_passkey"`, `"totp"`, `"hardware_token"`).
    pub factor_kind: String,
    /// Must be `true` from trusted MFA verification backend (never self-asserted).
    pub verified: bool,
    /// Server-verified issuance timestamp (must match `HumanActorProof::issued_at_epoch_seconds`).
    pub issued_at_epoch_seconds: i64,
    /// Exact organization and target resource ID confirmed in the MFA ceremony.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resource_scope: Option<(OrgId, PrefixedUlid)>,
    /// Optional bound ability key (mandatory for strict Tier 3 ops).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bound_operation: Option<String>,
    /// Optional bound monetary minor units.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bound_amount_minor: Option<i64>,
    /// Optional bound account / destination identifier.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bound_account: Option<String>,
}

/// Operation binding expected for a [`HumanActorProof`] check.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OperationProofBinding {
    /// Organization and target resource selected by the authenticated command.
    pub resource_scope: Option<(OrgId, PrefixedUlid)>,
    /// Canonical ability key.
    pub ability_key: String,
    /// Target amount in minor units.
    pub amount_minor: Option<i64>,
    /// Target destination/source account.
    pub account: Option<String>,
}

impl OperationProofBinding {
    /// Resolves operation, amount, account, and target resource consistently at HTTP and commit boundaries.
    #[must_use]
    pub fn from_payload(ability: &str, org: &OrgId, payload: &Value) -> Self {
        Self {
            resource_scope: payload["orderId"]
                .as_str()
                .and_then(|s| PrefixedUlid::parse(s).ok())
                .map(|id| (org.clone(), id)),
            ability_key: ability.to_owned(),
            amount_minor: payload["amount"]["minor"]
                .as_str()
                .and_then(|s| s.parse().ok()),
            account: payload["bankAccount"].as_str().map(str::to_owned),
        }
    }
}

impl TrustedMfaEvidence {
    /// Requires the target authenticated by the factor before admitting an operation or replay.
    pub fn verify_resource_scope(&self, org: &OrgId, resource: &str) -> Result<(), ProblemDetails> {
        if self
            .resource_scope
            .as_ref()
            .is_some_and(|(o, r)| o == org && r.as_str() == resource)
        {
            Ok(())
        } else {
            Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "MFA does not authorize this target resource",
            ))
        }
    }
}

/// Fail-closed verifier for `erp_sdk_ports::HumanActorProof` (`0 <= age <= min(max_age, 300s)`).
pub struct HumanActorProofVerifier;

impl HumanActorProofVerifier {
    /// Verifies token presence, non-future age (`<= 300s`), trusted MFA evidence, actor/session
    /// binding, and operation/amount/account binding.
    pub fn verify(
        proof: Option<&HumanActorProof>,
        trusted_evidence: Option<&TrustedMfaEvidence>,
        expected_actor: &ActorId,
        expected_session: &SessionId,
        binding: Option<&OperationProofBinding>,
        now_epoch_seconds: i64,
    ) -> Result<(), ProblemDetails> {
        let Some(proof) = proof else {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "missing mandatory HumanActorProof",
            ));
        };

        if !proof.is_valid_at(now_epoch_seconds) {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "HumanActorProof is expired (> 300s), has non-positive max_age_seconds, empty token, or future timestamp",
            ));
        }

        if &proof.actor_user_id != expected_actor || &proof.session_id != expected_session {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "HumanActorProof actor or session mismatch",
            ));
        }

        let Some(evidence) = trusted_evidence else {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "missing server-verified TrustedMfaEvidence",
            ));
        };

        if !evidence.verified
            || evidence.factor_kind.trim().is_empty()
            || &evidence.actor_user_id != expected_actor
            || &evidence.session_id != expected_session
            || evidence.issued_at_epoch_seconds != proof.issued_at_epoch_seconds
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "unverified or mismatched TrustedMfaEvidence",
            ));
        }

        if let Some(bind) = binding {
            if evidence.bound_operation.as_deref() != Some(bind.ability_key.as_str()) {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.ai_execution_forbidden",
                    "TrustedMfaEvidence bound_operation mismatch",
                ));
            }
            if let Some((org, res)) = &bind.resource_scope {
                evidence.verify_resource_scope(org, res.as_str())?;
            }
            if let Some(amt) = bind.amount_minor
                && evidence.bound_amount_minor != Some(amt)
            {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.ai_execution_forbidden",
                    "TrustedMfaEvidence bound_amount_minor mismatch",
                ));
            }
            if let Some(acc) = bind.account.as_deref()
                && evidence.bound_account.as_deref() != Some(acc)
            {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.ai_execution_forbidden",
                    "TrustedMfaEvidence bound_account mismatch",
                ));
            }
        }

        Ok(())
    }
}

/// Catalog-parameterized AI-forbidden & Tier 3 step-up commit guard.
pub struct GenericAiForbiddenCommitGuard;

impl GenericAiForbiddenCommitGuard {
    /// Enforces Barrier 1 (`ai_forbidden` blocks AI / AI-delegated actors) and Barrier 3
    /// (Tier 3 / `requires_mfa` requires fresh `HumanActorProof`).
    #[allow(clippy::too_many_arguments)]
    pub fn check(
        catalog: &dyn crate::spi::AbilityCatalog,
        _phase: ExecutionPhase,
        ability_key: &str,
        actor_kind: erp_sdk_core::ActorKind,
        delegated_by_ai: bool,
        proof: Option<&HumanActorProof>,
        trusted_evidence: Option<&TrustedMfaEvidence>,
        expected_actor: &ActorId,
        expected_session: &SessionId,
        binding: Option<&OperationProofBinding>,
        now_epoch_seconds: i64,
    ) -> Result<(), ProblemDetails> {
        let Some(spec) = catalog.lookup(ability_key) else {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!("unknown ability `{ability_key}`"),
            ));
        };
        if (spec.ai_forbidden || catalog.is_ai_forbidden(ability_key))
            && (actor_kind == erp_sdk_core::ActorKind::Ai || delegated_by_ai)
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!(
                    "ability `{ability_key}` has ai_forbidden=true; AI and AI-delegated actors are forbidden"
                ),
            ));
        }
        if spec.write_tier == crate::ability::WriteTier::Tier3Critical || spec.requires_mfa {
            if actor_kind != erp_sdk_core::ActorKind::Human || delegated_by_ai {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.ai_execution_forbidden",
                    format!(
                        "ability `{ability_key}` requires interactive HumanActorProof; non-human or AI-delegated actor denied"
                    ),
                ));
            }
            HumanActorProofVerifier::verify(
                proof,
                trusted_evidence,
                expected_actor,
                expected_session,
                binding,
                now_epoch_seconds,
            )?;
        }
        Ok(())
    }
}

/// Descriptor for an MCP tool registered into a progressive-disclosure router.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct McpToolDescriptor {
    /// Unique MCP tool name.
    pub name: String,
    /// Backing ability key.
    pub ability_key: String,
    /// Tool description.
    pub description: String,
    /// JSON input schema (must be boundary-free).
    pub input_schema: Value,
}

/// Startup-validated MCP tool registry that rejects `ai_forbidden` abilities at registration.
#[derive(Debug, Clone, Default)]
pub struct GenericMcpToolRegistry {
    tools: std::collections::BTreeMap<String, McpToolDescriptor>,
}

impl GenericMcpToolRegistry {
    /// Registers a tool, rejecting unknown or `ai_forbidden` abilities and duplicate wire names.
    pub fn register_tool(
        &mut self,
        catalog: &dyn crate::spi::AbilityCatalog,
        tool: McpToolDescriptor,
        strip_prefix: Option<&str>,
    ) -> Result<(), ProblemDetails> {
        let logical_name = tool.name.replace("__", ".");
        let trimmed = strip_prefix
            .and_then(|p| logical_name.strip_prefix(p))
            .unwrap_or(&logical_name);
        if catalog.is_ai_forbidden(trimmed) || catalog.is_ai_forbidden(&tool.ability_key) {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!(
                    "MCP tool `{}` cannot be registered over ai_forbidden ability `{}`",
                    tool.name, tool.ability_key
                ),
            ));
        }
        if catalog.lookup(&tool.ability_key).is_none() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!(
                    "MCP tool `{}` references unknown ability `{}`",
                    tool.name, tool.ability_key
                ),
            ));
        }
        if self.tools.contains_key(&tool.name) {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("duplicate MCP wire name `{}`", tool.name),
            ));
        }
        self.tools.insert(tool.name.clone(), tool);
        Ok(())
    }

    /// Returns all registered non-`ai_forbidden` tools permitted by `effective_mask`.
    #[must_use]
    pub fn tools_list_for_mask(
        &self,
        catalog: &dyn crate::spi::AbilityCatalog,
        effective_mask: crate::ability::AbilityBitMask,
    ) -> Vec<McpToolDescriptor> {
        self.tools
            .values()
            .filter(|t| {
                !catalog.is_ai_forbidden(&t.ability_key)
                    && catalog
                        .lookup(&t.ability_key)
                        .is_some_and(|s| effective_mask.contains_bit(s.bit_index))
            })
            .cloned()
            .collect()
    }

    /// Returns all registered non-`ai_forbidden` tools.
    #[must_use]
    pub fn all_tools(&self, catalog: &dyn crate::spi::AbilityCatalog) -> Vec<McpToolDescriptor> {
        self.tools
            .values()
            .filter(|t| !catalog.is_ai_forbidden(&t.ability_key))
            .cloned()
            .collect()
    }

    /// Looks up a registered tool by name.
    #[must_use]
    pub fn get(&self, name: &str) -> Option<&McpToolDescriptor> {
        self.tools.get(name)
    }
}
