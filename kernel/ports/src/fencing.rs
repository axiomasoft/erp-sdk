//! Universal lease, fencing, epoch guard, and idempotency store ports (`Layer 0`).

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::BoxFuture;
use erp_sdk_core::{
    FencingToken, IdempotencyDecision, LeaseId, LeaseRecord, OutcomeState, ProblemDetails,
    TenantCtx,
};

/// Exclusive resource lease port protected by monotonic [`FencingToken`]s.
pub trait LeasePort: Send + Sync {
    /// Acquires or takes over an expired lease on `resource_key`.
    fn acquire_lease<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        resource_key: &'a str,
        owner_id: &'a str,
        ttl_ms: i64,
    ) -> BoxFuture<'a, Result<LeaseRecord, ProblemDetails>>;

    /// Renews an active lease iff `fencing` matches the current holder generation/sequence.
    fn renew_lease<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        lease_id: &'a LeaseId,
        fencing: FencingToken,
        ttl_ms: i64,
    ) -> BoxFuture<'a, Result<LeaseRecord, ProblemDetails>>;

    /// Releases an active lease iff `fencing` matches the current holder.
    fn release_lease<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        lease_id: &'a LeaseId,
        fencing: FencingToken,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Verifies that `fencing` is still the active non-expired token for `resource_key`.
    fn verify_fencing<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        resource_key: &'a str,
        fencing: FencingToken,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Fail-closed policy & staff epoch verification port.
pub trait EpochGuardPort: Send + Sync {
    /// Returns the authoritative active `policy_epoch` for the caller's organization.
    fn current_policy_epoch<'a>(
        &'a self,
        ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<u64, ProblemDetails>>;

    /// Returns the authoritative active `staff_epoch` for the caller.
    fn current_staff_epoch<'a>(
        &'a self,
        ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<u64, ProblemDetails>>;

    /// Verifies that `ctx.policy_epoch` and `ctx.staff_epoch` are current (fail-closed).
    fn verify_context_epochs<'a>(
        &'a self,
        ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Outcome returned when probing/claiming an idempotency key.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdempotencyClaim {
    /// Routing decision produced by the idempotency store.
    pub decision: IdempotencyDecision,
    /// Current persisted outcome state, if any.
    pub state: OutcomeState,
    /// Stored canonical JSON result when `decision == ReplayConfirmed`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stored_result: Option<Value>,
}

/// Transport-independent idempotency store port modeling replay, conflicts, and unknown outcomes.
pub trait IdempotencyStorePort: Send + Sync {
    /// Probes or claims `(org_id, command_key, idempotency_key)` bound to `payload_sha256`.
    fn probe_or_claim<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        payload_sha256: &'a str,
    ) -> BoxFuture<'a, Result<IdempotencyClaim, ProblemDetails>>;

    /// Marks an in-flight key as confirmed and stores its canonical JSON outcome.
    fn complete<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        payload_sha256: &'a str,
        result_json: Value,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Parks an in-flight key as [`OutcomeState::UnknownOutcome`] to block blind retries.
    fn mark_unknown_outcome<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        reason: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Releases an in-flight lease after a deterministic non-committed failure.
    fn release<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}
