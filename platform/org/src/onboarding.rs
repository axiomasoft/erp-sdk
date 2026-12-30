//! Generic, jurisdiction-agnostic onboarding admission guard, isolated demo sandbox state,
//! and setup checklist tracker (`#![forbid(unsafe_code)]`, zero DB/HTTP deps).

use erp_sdk_core::{ProblemDetails, TenantCtx};
use serde::{Deserialize, Serialize};

/// Onboarding branch separating real tenant workspaces, isolated demos, and data migrations.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OnboardingBranch {
    /// Live production organization workspace.
    Workspace,
    /// Isolated training/evaluation sandbox database.
    Demo,
    /// Staging workspace preparing an external data import.
    Migration,
}

/// Fail-closed admission guard preventing live and demo organizations from sharing a database.
#[derive(Debug, Clone, Copy, Default)]
pub struct OnboardingScopeGuard;

impl OnboardingScopeGuard {
    /// Verifies whether `branch` may be initialized inside the current storage container.
    pub fn check_admission(
        branch: OnboardingBranch,
        has_existing_live_orgs: bool,
        has_existing_demo_state: bool,
    ) -> Result<(), ProblemDetails> {
        match branch {
            OnboardingBranch::Demo if has_existing_live_orgs => Err(ProblemDetails::from_code(
                "axioma.onboarding.demo_scope_collision",
                "cannot start demo inside a database with existing live organizations",
            )
            .with_status(409)),
            OnboardingBranch::Workspace | OnboardingBranch::Migration
                if has_existing_demo_state =>
            {
                Err(ProblemDetails::from_code(
                    "axioma.onboarding.demo_restricted",
                    "cannot initialize a live workspace inside a demo database",
                )
                .with_status(403))
            }
            _ => Ok(()),
        }
    }
}

/// Isolated state record governing an actor-bound demo sandbox lifecycle.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DemoSandboxState {
    /// Unique onboarding run identifier.
    pub onboarding_id: String,
    /// Organization ID assigned to the demo workspace.
    pub org_id: String,
    /// Owning actor ID permitted to mutate or reset this demo.
    pub actor_id: String,
    /// Count of mutating demo operations performed since creation.
    pub dirty_ops_count: u64,
    /// Optional archive timestamp (epoch ms) set when the demo is reset/retired.
    pub archived_at_ms: Option<i64>,
}

impl DemoSandboxState {
    /// Verifies that `ctx` matches the owning org/actor and that the demo is not archived.
    pub fn assert_active_for(&self, ctx: &TenantCtx) -> Result<(), ProblemDetails> {
        if self.org_id != ctx.org_id.as_str() || self.actor_id != ctx.actor_id.as_str() {
            return Err(ProblemDetails::from_code(
                "axioma.onboarding.demo_restricted",
                "demo context belongs to another organization or actor",
            )
            .with_status(403));
        }
        if self.archived_at_ms.is_some() {
            return Err(ProblemDetails::from_code(
                "axioma.onboarding.demo_archived",
                "demo context has been reset and archived",
            )
            .with_status(409));
        }
        Ok(())
    }

    /// Records a mutating operation against an active demo owned by `ctx`.
    pub fn record_op(&mut self, ctx: &TenantCtx) -> Result<u64, ProblemDetails> {
        self.assert_active_for(ctx)?;
        self.dirty_ops_count = self.dirty_ops_count.checked_add(1).ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.onboarding.invalid",
                "demo operation counter overflow",
            )
            .with_status(422)
        })?;
        Ok(self.dirty_ops_count)
    }

    /// Archives the demo idempotently and clears its dirty operation count.
    pub fn archive(&mut self, ctx: &TenantCtx, now_ms: i64) -> Result<(), ProblemDetails> {
        if self.org_id != ctx.org_id.as_str() || self.actor_id != ctx.actor_id.as_str() {
            return Err(ProblemDetails::from_code(
                "axioma.onboarding.demo_restricted",
                "demo context belongs to another organization or actor",
            )
            .with_status(403));
        }
        if self.archived_at_ms.is_none() {
            self.archived_at_ms = Some(now_ms);
            self.dirty_ops_count = 0;
        }
        Ok(())
    }
}

/// Single step in a guided workspace onboarding checklist.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OnboardingChecklistStep {
    /// Stable step key.
    pub key: String,
    /// Human-readable label.
    pub label: String,
    /// Whether the step has been completed.
    pub completed: bool,
    /// Whether completion is required before marking onboarding done.
    pub required: bool,
}

/// Ordered setup checklist guiding users through initial workspace configuration.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OnboardingProgress {
    /// Ordered checklist steps.
    pub steps: Vec<OnboardingChecklistStep>,
}

impl OnboardingProgress {
    /// Returns the first incomplete required step, if any.
    #[must_use]
    pub fn next_required_step(&self) -> Option<&OnboardingChecklistStep> {
        self.steps.iter().find(|s| s.required && !s.completed)
    }

    /// Marks the step matching `key` as completed; returns `false` if no matching step exists.
    pub fn complete(&mut self, key: &str) -> bool {
        if let Some(step) = self.steps.iter_mut().find(|s| s.key == key) {
            step.completed = true;
            true
        } else {
            false
        }
    }

    /// Returns `true` when every required step has been completed.
    #[must_use]
    pub fn is_complete(&self) -> bool {
        self.next_required_step().is_none()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use erp_sdk_core::{ActorId, ActorKind, CommandReceiptId, OrgId, SessionId, TenantId};
    use std::collections::BTreeMap;

    fn ctx_for(org: u64, actor: u64) -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, org),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, actor),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, actor),
            active_role_id: "owner".to_owned(),
            policy_epoch: 1,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: String::new(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn scope_guard_prevents_demo_and_live_collision() {
        assert!(OnboardingScopeGuard::check_admission(OnboardingBranch::Demo, false, false).is_ok());
        assert_eq!(
            OnboardingScopeGuard::check_admission(OnboardingBranch::Demo, true, false)
                .err()
                .map(|e| e.status),
            Some(409)
        );
        assert_eq!(
            OnboardingScopeGuard::check_admission(OnboardingBranch::Workspace, false, true)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            OnboardingScopeGuard::check_admission(OnboardingBranch::Migration, false, true)
                .err()
                .map(|e| e.status),
            Some(403)
        );
    }

    #[test]
    fn demo_state_enforces_actor_isolation_and_archive_lock() -> Result<(), ProblemDetails> {
        let owner = ctx_for(1, 10);
        let stranger = ctx_for(1, 11);
        let mut demo = DemoSandboxState {
            onboarding_id: "onb_1".to_owned(),
            org_id: owner.org_id.as_str().to_owned(),
            actor_id: owner.actor_id.as_str().to_owned(),
            dirty_ops_count: 0,
            archived_at_ms: None,
        };
        assert_eq!(demo.record_op(&owner)?, 1);
        assert_eq!(demo.record_op(&stranger).err().map(|e| e.status), Some(403));
        demo.archive(&owner, 1_700_000_005_000)?;
        assert_eq!(demo.dirty_ops_count, 0);
        assert_eq!(demo.record_op(&owner).err().map(|e| e.status), Some(409));
        // Second archive keeps original timestamp.
        demo.archive(&owner, 1_700_000_099_000)?;
        assert_eq!(demo.archived_at_ms, Some(1_700_000_005_000));
        Ok(())
    }

    #[test]
    fn onboarding_progress_tracks_required_steps() {
        let mut progress = OnboardingProgress {
            steps: vec![
                OnboardingChecklistStep {
                    key: "profile".to_owned(),
                    label: "Company Profile".to_owned(),
                    completed: false,
                    required: true,
                },
                OnboardingChecklistStep {
                    key: "branding".to_owned(),
                    label: "Optional Branding".to_owned(),
                    completed: false,
                    required: false,
                },
            ],
        };
        assert_eq!(
            progress.next_required_step().map(|s| s.key.as_str()),
            Some("profile")
        );
        assert!(!progress.is_complete());
        assert!(progress.complete("profile"));
        assert!(!progress.complete("unknown"));
        assert!(progress.is_complete());
    }
}
