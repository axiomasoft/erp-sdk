//! Fail-closed scope, policy_epoch, staff_epoch, entitlement, and capability guard (`Layer 0`).

use std::collections::BTreeSet;

use erp_sdk_core::{AccessRequirement, ActorKind, OrgId, ProblemDetails, TenantCtx, TenantId};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};

use crate::capability::{CapabilitySet, ModularAbilityRegistry};

/// Authoritative snapshot against which [`ScopeGuard`] evaluates fail-closed authorization.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScopePolicySnapshot {
    /// Expected tenant identifier (`ten_...`).
    pub tenant_id: TenantId,
    /// Expected organization identifier (`org_...`).
    pub org_id: OrgId,
    /// Current authoritative `policy_epoch` (mismatch -> HTTP 409).
    pub expected_policy_epoch: u64,
    /// Current authoritative `staff_epoch` (mismatch -> HTTP 403).
    pub expected_staff_epoch: u64,
    /// Granted unbounded capability set.
    pub granted_abilities: CapabilitySet,
    /// Active commercial entitlement slots.
    #[serde(default)]
    pub active_entitlement_slots: BTreeSet<String>,
    /// Enabled runtime feature flags.
    #[serde(default)]
    pub enabled_feature_flags: BTreeSet<String>,
    /// Permitted operational units (empty = unrestricted unless scope demands explicit unit).
    #[serde(default)]
    pub allowed_operational_units: BTreeSet<String>,
    /// Deployment contour identifier (e.g. `"cloud"`, `"on_prem"`, `"standalone"`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub active_contour: Option<String>,
    /// Whether the current call carries a verified `HumanActorProof`.
    #[serde(default)]
    pub human_proof_verified: bool,
}

/// Async resolver supplying authoritative live [`ScopePolicySnapshot`]s for `TenantCtx`.
pub trait PolicySnapshotProvider: Send + Sync {
    /// Resolves the live policy snapshot for `ctx` (must fail closed on error).
    fn resolve_snapshot<'a>(
        &'a self,
        ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<ScopePolicySnapshot, ProblemDetails>>;
}

/// Fail-closed authorization guard checking tenant/org isolation, epochs, entitlements,
/// feature flags, operational units, personas, AI bans, and capabilities.
pub struct ScopeGuard;

impl ScopeGuard {
    /// Verifies tenant, org, `policy_epoch`, and `staff_epoch` match `snapshot` strictly.
    pub fn verify_isolation_and_epochs(
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
    ) -> Result<(), ProblemDetails> {
        if ctx.tenant_id != snapshot.tenant_id || ctx.org_id != snapshot.org_id {
            return Err(ProblemDetails::from_code(
                "axioma.security.rls_violation",
                "caller tenant/org context does not match authoritative policy scope",
            )
            .with_status(403));
        }
        if ctx.policy_epoch != snapshot.expected_policy_epoch {
            return Err(ProblemDetails::from_code(
                "axioma.auth.policy_epoch_stale",
                format!(
                    "policy_epoch stale: caller={}, authoritative={}",
                    ctx.policy_epoch, snapshot.expected_policy_epoch
                ),
            )
            .with_status(409));
        }
        if ctx.staff_epoch != snapshot.expected_staff_epoch {
            return Err(ProblemDetails::from_code(
                "axioma.auth.partner_staff_revoked",
                format!(
                    "staff_epoch mismatch: caller={}, authoritative={}",
                    ctx.staff_epoch, snapshot.expected_staff_epoch
                ),
            )
            .with_status(403));
        }
        Ok(())
    }

    /// Evaluates a declarative [`AccessRequirement`] fail-closed.
    pub fn authorize_access(
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
        req: &AccessRequirement,
    ) -> Result<(), ProblemDetails> {
        Self::verify_isolation_and_epochs(ctx, snapshot)?;

        if ctx.actor_kind == ActorKind::Ai && !req.allow_ai {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                "AI actor is not permitted to access this surface",
            )
            .with_status(403));
        }
        if !req.placement.allowed_personas.is_empty()
            && !req
                .placement
                .allowed_personas
                .iter()
                .any(|p| p == &ctx.active_role_id)
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!("persona `{}` is not permitted", ctx.active_role_id),
            )
            .with_status(403));
        }
        if !req.placement.allowed_contours.is_empty() {
            let allowed = snapshot
                .active_contour
                .as_ref()
                .is_some_and(|c| req.placement.allowed_contours.contains(c));
            if !allowed {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.permission_denied",
                    "deployment contour is not permitted for this extension",
                )
                .with_status(403));
            }
        }
        if req.placement.operational_unit_scoped {
            let unit_ok = ctx.operational_unit_id.as_ref().is_some_and(|u| {
                !u.is_empty()
                    && (snapshot.allowed_operational_units.is_empty()
                        || snapshot.allowed_operational_units.contains(u))
            });
            if !unit_ok {
                return Err(ProblemDetails::from_code(
                    "axioma.security.rls_violation",
                    "active operational unit is missing or outside allowed scope",
                )
                .with_status(403));
            }
        }
        if let Some(flag) = &req.required_feature_flag
            && !snapshot.enabled_feature_flags.contains(flag)
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!("required feature flag `{flag}` is disabled"),
            )
            .with_status(403));
        }
        if let Some(slot) = &req.required_entitlement_slot
            && !snapshot.active_entitlement_slots.contains(slot)
        {
            return Err(ProblemDetails::from_code(
                "axioma.license.slot_not_entitled",
                format!("required entitlement slot `{slot}` is not active"),
            )
            .with_status(402));
        }
        if !snapshot.granted_abilities.has_all(&req.required_abilities)
            || !snapshot.granted_abilities.has_any(&req.any_ability)
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "missing required capability/ability",
            )
            .with_status(403));
        }
        Ok(())
    }

    /// Authorizes execution of a named ability registered in `registry` (fail-closed on unknown).
    pub fn authorize_ability(
        ctx: &TenantCtx,
        snapshot: &ScopePolicySnapshot,
        ability_key: &str,
        registry: &ModularAbilityRegistry,
    ) -> Result<(), ProblemDetails> {
        Self::verify_isolation_and_epochs(ctx, snapshot)?;
        let Some(spec) = registry.lookup(ability_key) else {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!("unknown ability `{ability_key}` rejected (fail-closed)"),
            )
            .with_status(403));
        };
        if ctx.actor_kind == ActorKind::Ai && spec.ai_forbidden {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!("AI actor forbidden from executing `{ability_key}`"),
            )
            .with_status(403));
        }
        if spec.requires_human_proof && !snapshot.human_proof_verified {
            return Err(ProblemDetails::from_code(
                "axioma.auth.ai_execution_forbidden",
                format!("ability `{ability_key}` requires a verified HumanActorProof"),
            )
            .with_status(403));
        }
        if !snapshot.granted_abilities.has(ability_key) {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!("caller lacks ability `{ability_key}`"),
            )
            .with_status(403));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use erp_sdk_core::{ActorId, CommandReceiptId, ModuleId, SessionId};
    use erp_sdk_ports::{AbilityDeclaration, AbilitySensitivity, AbilityWriteTier};
    use std::collections::BTreeMap;

    fn ctx_and_snap() -> (TenantCtx, ScopePolicySnapshot) {
        let tenant_id = TenantId::from_parts(1_700_000_000_000, 0, 1);
        let org_id = OrgId::from_parts(1_700_000_000_000, 0, 1);
        let ctx = TenantCtx {
            tenant_id: tenant_id.clone(),
            org_id: org_id.clone(),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
            active_role_id: "owner".to_owned(),
            policy_epoch: 5,
            staff_epoch: 2,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: String::new(),
            read_sensitive: false,
            operational_unit_id: Some("unit_1".to_owned()),
            scope_attrs: BTreeMap::new(),
        };
        let snap = ScopePolicySnapshot {
            tenant_id,
            org_id,
            expected_policy_epoch: 5,
            expected_staff_epoch: 2,
            granted_abilities: CapabilitySet::from_keys(["orders.write"]),
            active_entitlement_slots: BTreeSet::from(["conf:enterprise".to_owned()]),
            enabled_feature_flags: BTreeSet::from(["orders.v2".to_owned()]),
            allowed_operational_units: BTreeSet::from(["unit_1".to_owned()]),
            active_contour: Some("cloud".to_owned()),
            human_proof_verified: false,
        };
        (ctx, snap)
    }

    #[test]
    fn scope_guard_fails_closed_on_epoch_tenant_ai_entitlement_and_unknown_ability()
    -> Result<(), ProblemDetails> {
        let (mut ctx, snap) = ctx_and_snap();
        let req = AccessRequirement::require_ability("orders.write")
            .with_entitlement_slot("conf:enterprise")
            .with_feature_flag("orders.v2")
            .with_operational_unit_scope(true);
        ScopeGuard::authorize_access(&ctx, &snap, &req)?;

        ctx.policy_epoch = 4;
        assert_eq!(
            ScopeGuard::authorize_access(&ctx, &snap, &req)
                .err()
                .map(|e| e.status),
            Some(409)
        );
        ctx.policy_epoch = 5;
        ctx.staff_epoch = 1;
        assert_eq!(
            ScopeGuard::authorize_access(&ctx, &snap, &req)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        ctx.staff_epoch = 2;
        ctx.actor_kind = ActorKind::Ai;
        assert_eq!(
            ScopeGuard::authorize_access(&ctx, &snap, &req)
                .err()
                .map(|e| e.status),
            Some(403)
        );

        let mut reg = ModularAbilityRegistry::new();
        reg.register_declaration(AbilityDeclaration {
            key: "orders.write".to_owned(),
            module_id: ModuleId::parse("core.orders")?,
            write_tier: AbilityWriteTier::Critical,
            sensitivity: AbilitySensitivity::Confidential,
            ai_forbidden: true,
            requires_human_proof: true,
            description: "Write orders".to_owned(),
        })?;
        assert_eq!(
            ScopeGuard::authorize_ability(&ctx, &snap, "orders.write", &reg)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        ctx.actor_kind = ActorKind::Human;
        assert_eq!(
            ScopeGuard::authorize_ability(&ctx, &snap, "orders.unknown", &reg)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        // Human proof missing on Critical ability -> denied!
        assert_eq!(
            ScopeGuard::authorize_ability(&ctx, &snap, "orders.write", &reg)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        let mut verified = snap;
        verified.human_proof_verified = true;
        ScopeGuard::authorize_ability(&ctx, &verified, "orders.write", &reg)?;
        Ok(())
    }
}
