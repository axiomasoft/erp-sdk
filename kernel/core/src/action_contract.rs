//! Generic action-result recovery and client/core contract compatibility primitives.
//!
//! Shared across HTTP API gateways and embedded native bridges to classify client/core
//! version compatibility and verify caller bindings fail-closed on attempt recovery reads.

use serde::{Deserialize, Serialize};

use crate::context::TenantCtx;
use crate::problem::ProblemDetails;

/// Supported client/core compatibility regime for action-result recovery v1.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ActionCompatibilityMode {
    /// Current client matches current core (`read_allowed = true, write_allowed = true`).
    NewClientNewCore,
    /// Legacy read-only client talking to current core (`read_allowed = true, write_allowed = false`).
    OldClientNewCore,
    /// Incompatible client version (`read_allowed = false, write_allowed = false`).
    IncompatibleClientCore,
}

impl ActionCompatibilityMode {
    /// Canonical snake_case wire label.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::NewClientNewCore => "new_client_new_core",
            Self::OldClientNewCore => "old_client_new_core",
            Self::IncompatibleClientCore => "incompatible_client_core",
        }
    }
}

/// Decision returned by [`evaluate_client_core_compatibility`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ActionCompatibilityDecision {
    /// Evaluated compatibility mode.
    pub mode: ActionCompatibilityMode,
    /// Whether mutating commands are admitted.
    pub write_allowed: bool,
    /// Whether read-only recovery lookups are admitted.
    pub read_allowed: bool,
    /// Optional operator-facing remediation hint.
    pub action_prompt: Option<&'static str>,
}

/// Evaluates compatibility between a client contract version string and core `1.0`.
#[must_use]
pub fn evaluate_client_core_compatibility(client_version: &str) -> ActionCompatibilityDecision {
    match client_version.trim() {
        "1" | "1.0" => ActionCompatibilityDecision {
            mode: ActionCompatibilityMode::NewClientNewCore,
            write_allowed: true,
            read_allowed: true,
            action_prompt: None,
        },
        "0.9" => ActionCompatibilityDecision {
            mode: ActionCompatibilityMode::OldClientNewCore,
            write_allowed: false,
            read_allowed: true,
            action_prompt: Some("read prior outcome allowed; upgrade client for new writes"),
        },
        _ => ActionCompatibilityDecision {
            mode: ActionCompatibilityMode::IncompatibleClientCore,
            write_allowed: false,
            read_allowed: false,
            action_prompt: Some("use supported client entry for contract v1"),
        },
    }
}

/// Canonical recovery outcome classification for an idempotent command attempt.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ActionOutcomeKind {
    /// Command is durably accepted into execution queue.
    Queued,
    /// Outcome cannot be safely determined; caller must reconcile before retrying.
    UnknownOutcome,
    /// Command committed cleanly and its receipt is frozen.
    Accepted,
    /// Command was rejected with zero side effects.
    RejectedNoEffect,
}

/// Immutable caller binding captured at command admission and checked on recovery reads.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ActionAttemptBinding {
    /// Owning organization ID.
    pub org_id: String,
    /// Logical command key.
    pub command_key: String,
    /// Idempotency / attempt key.
    pub attempt_key: String,
    /// Original authenticated actor ID.
    pub actor_id: String,
    /// Original active persona/role ID.
    pub role_id: String,
    /// Original session ID.
    pub session_id: String,
    /// Policy epoch active when the attempt was recorded.
    pub policy_epoch: u64,
    /// Canonical SHA-256 digest of the submitted payload intent.
    pub intent_digest: String,
}

impl ActionAttemptBinding {
    /// Verifies that `ctx` and optional command/digest expectations strictly match the binding.
    ///
    /// Denies with `403` on organization, actor, role, or `policy_epoch` mismatch, and `409` on
    /// `command_key` or `intent_digest` mismatch.
    pub fn verify_caller(
        &self,
        ctx: &TenantCtx,
        expected_command: Option<&str>,
        expected_digest: Option<&str>,
    ) -> Result<(), ProblemDetails> {
        if self.org_id != ctx.org_id.as_str() {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "organization does not match original attempt binding",
            )
            .with_status(403));
        }
        if self.policy_epoch != ctx.policy_epoch {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_revoked",
                "details withheld after policy_epoch change",
            )
            .with_status(403));
        }
        if self.role_id != ctx.active_role_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "role does not match original attempt binding",
            )
            .with_status(403));
        }
        if self.actor_id != ctx.actor_id.as_str() {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "actor does not match original attempt binding",
            )
            .with_status(403));
        }
        if expected_command.is_some_and(|k| k != self.command_key) {
            return Err(ProblemDetails::from_code(
                "axioma.idempotency.payload_mismatch",
                "attemptKey is bound to a different command action",
            )
            .with_status(409));
        }
        if expected_digest.is_some_and(|d| d != self.intent_digest) {
            return Err(ProblemDetails::from_code(
                "axioma.idempotency.payload_mismatch",
                "attemptKey is bound to a different payload intentDigest",
            )
            .with_status(409));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::context::ActorKind;
    use crate::ulid::{ActorId, CommandReceiptId, OrgId, SessionId, TenantId};
    use std::collections::BTreeMap;

    fn sample_ctx(org: u64, actor: u64, role: &str, epoch: u64) -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, org),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, actor),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, actor),
            active_role_id: role.to_owned(),
            policy_epoch: epoch,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: String::new(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn evaluates_all_compatibility_modes() {
        let cur = evaluate_client_core_compatibility("1.0");
        assert_eq!(cur.mode, ActionCompatibilityMode::NewClientNewCore);
        assert!(cur.read_allowed && cur.write_allowed);
        assert!(cur.action_prompt.is_none());

        let legacy = evaluate_client_core_compatibility(" 0.9 ");
        assert_eq!(legacy.mode, ActionCompatibilityMode::OldClientNewCore);
        assert!(legacy.read_allowed && !legacy.write_allowed);
        assert!(legacy.action_prompt.is_some());

        let bad = evaluate_client_core_compatibility("2.0");
        assert_eq!(bad.mode, ActionCompatibilityMode::IncompatibleClientCore);
        assert!(!bad.read_allowed && !bad.write_allowed);
    }

    #[test]
    fn verifies_attempt_binding_fail_closed() {
        let ctx = sample_ctx(1, 2, "owner", 5);
        let binding = ActionAttemptBinding {
            org_id: ctx.org_id.as_str().to_owned(),
            command_key: "doc.post".to_owned(),
            attempt_key: "idem_0000000000000001".to_owned(),
            actor_id: ctx.actor_id.as_str().to_owned(),
            role_id: "owner".to_owned(),
            session_id: ctx.session_id.as_str().to_owned(),
            policy_epoch: 5,
            intent_digest: "sha256:abc".to_owned(),
        };

        assert!(binding.verify_caller(&ctx, Some("doc.post"), Some("sha256:abc")).is_ok());
        assert_eq!(
            binding
                .verify_caller(&sample_ctx(9, 2, "owner", 5), None, None)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            binding
                .verify_caller(&sample_ctx(1, 2, "owner", 6), None, None)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            binding
                .verify_caller(&sample_ctx(1, 2, "viewer", 5), None, None)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            binding
                .verify_caller(&sample_ctx(1, 9, "owner", 5), None, None)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            binding
                .verify_caller(&ctx, Some("doc.other"), None)
                .err()
                .map(|e| e.status),
            Some(409)
        );
        assert_eq!(
            binding
                .verify_caller(&ctx, None, Some("sha256:def"))
                .err()
                .map(|e| e.status),
            Some(409)
        );
    }
}
