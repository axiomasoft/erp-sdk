//! Generic role cloning, user role assignments, expiry enforcement, and monotonic
//! `authz_rules_version` tracking parameterized over [`AbilityCatalog`] and [`PersonaCatalog`].

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{OrgId, PrefixedUlid, ProblemDetails, ProblemViolation};
use serde::{Deserialize, Serialize};

use crate::ability::WriteTier;
use crate::spi::{AbilityCatalog, PersonaCatalog};

fn generate_id_prefixed(prefix: &'static str) -> Result<String, ProblemDetails> {
    PrefixedUlid::generate(prefix)
        .map(|u| u.to_string())
        .map_err(|e| ProblemDetails::from_code("axioma.infra.upstream_unavailable", e.to_string()))
}

/// Role origin (`builtin` immutable vs `custom` tenant-cloned).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RoleKind {
    /// Platform built-in immutable role (`org_id = None`).
    Builtin,
    /// Tenant-cloned role (`cloned_from_role_id = Some(...)`).
    Custom,
}

/// Positive ability binding in `authz_role_ability` (0 negative rules).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RoleAbilityGrant {
    /// Canonical ability key.
    pub ability_key: String,
    /// Typed ABAC constraint expression (`"unlimited"`, `"amount_minor <= 50000000"`, etc.).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub condition_axf: Option<String>,
}

/// Role definition in `authz_role`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RoleRecord {
    /// Role ID (`rol_...` or `builtin.*`).
    pub id: String,
    /// `None` for built-in roles, `Some(org_id)` for custom roles.
    pub org_id: Option<OrgId>,
    /// Unique key within org.
    pub key: String,
    /// `Builtin` or `Custom`.
    pub kind: RoleKind,
    /// Display title.
    pub title: String,
    /// Source role ID when cloned.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cloned_from_role_id: Option<String>,
    /// Default shell persona key mapped to this role.
    pub default_persona_key: String,
    /// Positive ability grants with optional ABAC conditions.
    pub abilities: Vec<RoleAbilityGrant>,
}

/// User-to-role assignment in `authz_user_role`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UserRoleAssignment {
    /// Assignment ID.
    pub id: String,
    /// Organization ID.
    pub org_id: OrgId,
    /// User ID (`usr_...`).
    pub user_id: String,
    /// Role ID.
    pub role_id: String,
    /// Start timestamp (Unix epoch seconds).
    pub valid_from_secs: i64,
    /// Mandatory expiry for time-bounded read-only personas (e.g. external auditor `<= 90d`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub valid_to_secs: Option<i64>,
    /// Grantor actor ID.
    pub granted_by: String,
    /// Grant reason.
    pub grant_reason: String,
}

/// Product policy parameters governing role mutation checks in [`GenericRoleRegistry`].
#[derive(Debug, Clone, Copy)]
pub struct RoleRegistryPolicy<'a> {
    /// Persona key requiring bounded expiry on grants (e.g. `"external_auditor"`).
    pub bounded_read_only_persona: &'a str,
    /// Maximum grant duration in seconds for `bounded_read_only_persona`.
    pub bounded_read_only_max_secs: i64,
    /// Persona key for instance-level admin isolation (e.g. `"instance_admin"`).
    pub instance_admin_persona: &'a str,
    /// Forbidden ability prefixes for admin roles (e.g. `&["bank."]`).
    pub admin_forbidden_prefixes: &'a [&'a str],
    /// Forbidden exact ability keys for admin roles.
    pub admin_forbidden_keys: &'a [&'a str],
}

/// Pure in-memory registry of built-in and cloned custom roles, assignments, and `authz_rules_version`.
#[derive(Debug, Clone, Default)]
pub struct GenericRoleRegistry {
    roles: BTreeMap<String, RoleRecord>,
    assignments: Vec<UserRoleAssignment>,
    last_active_personas: BTreeMap<(String, String), String>,
    rules_versions: BTreeMap<String, u64>,
}

impl GenericRoleRegistry {
    /// Creates a registry seeded from `persona_catalog`, applying `default_condition` for each grant.
    #[must_use]
    pub fn from_persona_catalog<T, C>(
        persona_catalog: &dyn PersonaCatalog,
        ability_catalog: &dyn AbilityCatalog,
        title_for: T,
        default_condition: C,
    ) -> Self
    where
        T: Fn(&str) -> String,
        C: Fn(&str, &str) -> Option<String>,
    {
        let mut roles = BTreeMap::new();
        for spec in persona_catalog.personas() {
            let abilities = spec
                .ability_mask
                .to_sorted_keys_in(ability_catalog)
                .into_iter()
                .map(|key| RoleAbilityGrant {
                    ability_key: key.to_owned(),
                    condition_axf: default_condition(spec.key, key),
                })
                .collect();
            let role_key = spec.builtin_role_key.to_owned();
            roles.insert(
                role_key.clone(),
                RoleRecord {
                    id: role_key.clone(),
                    org_id: None,
                    key: role_key,
                    kind: RoleKind::Builtin,
                    title: title_for(spec.key),
                    cloned_from_role_id: None,
                    default_persona_key: spec.key.to_owned(),
                    abilities,
                },
            );
        }
        Self {
            roles,
            assignments: Vec::new(),
            last_active_personas: BTreeMap::new(),
            rules_versions: BTreeMap::new(),
        }
    }

    /// Inserts or replaces a role record directly (used by product seeders).
    pub fn insert_role(&mut self, role: RoleRecord) {
        self.roles.insert(role.id.clone(), role);
    }

    /// Returns the current monotonic `authz_rules_version` for `org_id` (starts at `1`).
    #[must_use]
    pub fn rules_version(&self, org_id: &OrgId) -> u64 {
        self.rules_versions
            .get(org_id.as_str())
            .copied()
            .unwrap_or(1)
    }

    /// Atomically bumps `authz_rules_version` for `org_id` (`0 TTL` cache invalidation).
    pub fn bump_rules_version(&mut self, org_id: &OrgId) -> u64 {
        let entry = self
            .rules_versions
            .entry(org_id.as_str().to_owned())
            .or_insert(1);
        *entry = entry.saturating_add(1);
        *entry
    }

    /// Looks up a role by ID or key.
    #[must_use]
    pub fn get_role(&self, role_id: &str) -> Option<&RoleRecord> {
        self.roles.get(role_id)
    }

    /// Clones a built-in or custom role into a new mutable custom role and bumps `authz_rules_version`.
    pub fn clone_role(
        &mut self,
        source_role_id: &str,
        org_id: &OrgId,
        new_key: &str,
        title: &str,
    ) -> Result<RoleRecord, ProblemDetails> {
        let source = self.roles.get(source_role_id).cloned().ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("source role `{source_role_id}` not found"),
            )
        })?;
        let new_id = generate_id_prefixed("rol")?;
        let cloned = RoleRecord {
            id: new_id.clone(),
            org_id: Some(org_id.clone()),
            key: new_key.to_owned(),
            kind: RoleKind::Custom,
            title: title.to_owned(),
            cloned_from_role_id: Some(source.id),
            default_persona_key: source.default_persona_key,
            abilities: source.abilities,
        };
        self.roles.insert(new_id, cloned.clone());
        self.bump_rules_version(org_id);
        Ok(cloned)
    }

    /// Updates abilities on a custom role (built-in roles are immutable -> `409`) and bumps
    /// `authz_rules_version`. Evaluates `sod_check` over both the role and `∪ abilities(user)`.
    #[allow(clippy::too_many_arguments)]
    pub fn update_custom_role_abilities<F>(
        &mut self,
        ability_catalog: &dyn AbilityCatalog,
        persona_catalog: &dyn PersonaCatalog,
        policy: &RoleRegistryPolicy<'_>,
        role_id: &str,
        org_id: &OrgId,
        abilities: Vec<RoleAbilityGrant>,
        sod_check: F,
    ) -> Result<RoleRecord, ProblemDetails>
    where
        F: Fn(&[String]) -> Result<(), ProblemDetails>,
    {
        let existing = self.roles.get(role_id).cloned().ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("role `{role_id}` not found"),
            )
        })?;
        if existing.kind == RoleKind::Builtin {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!("builtin role `{role_id}` is immutable; clone it first"),
            ));
        }
        if existing.org_id.as_ref() != Some(org_id) {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "custom role belongs to a different organization",
            ));
        }
        let is_admin_role = persona_catalog
            .lookup_persona(&existing.default_persona_key)
            .is_some_and(|p| p.is_access_admin);
        for g in &abilities {
            let spec = ability_catalog.lookup(&g.ability_key).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("unknown ability key `{}`", g.ability_key),
                )
            })?;
            if existing.default_persona_key == policy.bounded_read_only_persona
                && spec.write_tier > WriteTier::Tier0Read
            {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.permission_denied",
                    format!(
                        "{} role cannot hold write ability `{}`",
                        policy.bounded_read_only_persona, g.ability_key
                    ),
                ));
            }
            if is_admin_role
                && (policy.admin_forbidden_keys.contains(&spec.key)
                    || policy
                        .admin_forbidden_prefixes
                        .iter()
                        .any(|p| spec.key.starts_with(p)))
            {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.sod_conflict",
                    format!("SoD forbids admin role from holding `{}`", g.ability_key),
                )
                .with_status(409));
            }
        }
        let ability_keys: Vec<String> = abilities.iter().map(|a| a.ability_key.clone()).collect();
        sod_check(&ability_keys)?;

        let affected_users: BTreeSet<String> = self
            .assignments
            .iter()
            .filter(|a| &a.org_id == org_id && a.role_id == role_id)
            .map(|a| a.user_id.clone())
            .collect();
        for user_id in affected_users {
            let mut union_keys: BTreeSet<String> = ability_keys.iter().cloned().collect();
            for assign in &self.assignments {
                if &assign.org_id == org_id
                    && assign.user_id == user_id
                    && assign.role_id != role_id
                    && let Some(r) = self.roles.get(&assign.role_id)
                {
                    for g in &r.abilities {
                        union_keys.insert(g.ability_key.clone());
                    }
                }
            }
            let union_vec: Vec<String> = union_keys.into_iter().collect();
            sod_check(&union_vec)?;
        }

        let mut updated = existing;
        updated.abilities = abilities;
        self.roles.insert(role_id.to_owned(), updated.clone());
        self.bump_rules_version(org_id);
        Ok(updated)
    }

    /// Grants a role to `user_id` in `org_id`, enforcing bounded read-only expiry,
    /// running `sod_check` over `∪ abilities(user)`, and bumping `authz_rules_version`.
    pub fn grant_role_to_user<F>(
        &mut self,
        policy: &RoleRegistryPolicy<'_>,
        assignment: UserRoleAssignment,
        sod_check: F,
    ) -> Result<u64, ProblemDetails>
    where
        F: FnOnce(&[String]) -> Result<(), ProblemDetails>,
    {
        let role = self.roles.get(&assignment.role_id).ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("role `{}` not found", assignment.role_id),
            )
        })?;
        if let Some(role_org) = &role.org_id
            && role_org != &assignment.org_id
        {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "cannot grant custom role across organizations",
            ));
        }

        if role.default_persona_key == policy.bounded_read_only_persona {
            let Some(valid_to) = assignment.valid_to_secs else {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!(
                        "{} grant MUST specify expires_at (valid_to_secs <= {}s)",
                        policy.bounded_read_only_persona, policy.bounded_read_only_max_secs
                    ),
                )
                .with_violations(vec![ProblemViolation {
                    field: "validToSecs".to_owned(),
                    code: "auditor_expiry_required".to_owned(),
                    message: "bounded read-only access must have an explicit expiry".to_owned(),
                }]));
            };
            let span = valid_to.saturating_sub(assignment.valid_from_secs);
            if span <= 0 || span > policy.bounded_read_only_max_secs {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!(
                        "{} grant duration {span}s exceeds ceiling ({}s)",
                        policy.bounded_read_only_persona, policy.bounded_read_only_max_secs
                    ),
                ));
            }
        }

        let mut union_keys: BTreeSet<String> = role
            .abilities
            .iter()
            .map(|a| a.ability_key.clone())
            .collect();
        let mut has_existing = false;
        for existing in &self.assignments {
            if existing.org_id == assignment.org_id
                && existing.user_id == assignment.user_id
                && existing
                    .valid_to_secs
                    .is_none_or(|t| t > assignment.valid_from_secs)
                && let Some(r) = self.roles.get(&existing.role_id)
            {
                has_existing = true;
                for g in &r.abilities {
                    union_keys.insert(g.ability_key.clone());
                }
            }
        }
        if role.kind == RoleKind::Custom || has_existing {
            let union_vec: Vec<String> = union_keys.into_iter().collect();
            sod_check(&union_vec)?;
        }

        let org_id = assignment.org_id.clone();
        self.assignments.push(assignment);
        Ok(self.bump_rules_version(&org_id))
    }

    /// Returns `true` if an assignment with `(org_id, id)` is already loaded.
    #[must_use]
    pub fn has_assignment_id(&self, org_id: &OrgId, id: &str) -> bool {
        self.assignments
            .iter()
            .any(|a| &a.org_id == org_id && a.id == id)
    }

    /// Revokes a user's role grant and bumps `authz_rules_version` atomically.
    pub fn revoke_user_role(&mut self, org_id: &OrgId, user_id: &str, role_id: &str) -> u64 {
        self.assignments
            .retain(|a| !(&a.org_id == org_id && a.user_id == user_id && a.role_id == role_id));
        self.bump_rules_version(org_id)
    }

    /// Returns active roles assigned to `user_id` in `org_id` at `now_secs`.
    #[must_use]
    pub fn active_user_roles(
        &self,
        org_id: &OrgId,
        user_id: &str,
        now_secs: i64,
    ) -> Vec<&RoleRecord> {
        self.assignments
            .iter()
            .filter(|a| {
                &a.org_id == org_id
                    && a.user_id == user_id
                    && a.valid_from_secs <= now_secs
                    && a.valid_to_secs.is_none_or(|exp| exp > now_secs)
            })
            .filter_map(|a| self.roles.get(&a.role_id))
            .collect()
    }

    /// Returns the earliest timestamp strictly greater than `now_secs` at which any role assignment
    /// for `(org_id, user_id)` activates or expires.
    #[must_use]
    pub fn next_assignment_transition_secs(
        &self,
        org_id: &OrgId,
        user_id: &str,
        now_secs: i64,
    ) -> Option<i64> {
        let mut earliest: Option<i64> = None;
        for a in &self.assignments {
            if &a.org_id != org_id || a.user_id != user_id {
                continue;
            }
            if a.valid_from_secs > now_secs {
                earliest = Some(earliest.map_or(a.valid_from_secs, |e| e.min(a.valid_from_secs)));
            }
            if let Some(exp) = a.valid_to_secs
                && exp > now_secs
            {
                earliest = Some(earliest.map_or(exp, |e| e.min(exp)));
            }
        }
        earliest
    }

    /// Returns allowed persona keys derived strictly from the user's active assigned roles.
    #[must_use]
    pub fn allowed_persona_keys(
        &self,
        org_id: &OrgId,
        user_id: &str,
        now_secs: i64,
    ) -> Vec<String> {
        let mut set = BTreeSet::new();
        for role in self.active_user_roles(org_id, user_id, now_secs) {
            set.insert(role.default_persona_key.clone());
        }
        set.into_iter().collect()
    }

    /// Persists `last_active_persona` after verifying `target_persona_key` is permitted.
    pub fn activate_persona(
        &mut self,
        org_id: &OrgId,
        user_id: &str,
        target_persona_key: &str,
        now_secs: i64,
    ) -> Result<(), ProblemDetails> {
        let allowed = self.allowed_persona_keys(org_id, user_id, now_secs);
        if !allowed.iter().any(|k| k == target_persona_key) {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                format!(
                    "persona `{target_persona_key}` is not permitted by assigned roles for user `{user_id}`"
                ),
            ));
        }
        self.last_active_personas.insert(
            (org_id.as_str().to_owned(), user_id.to_owned()),
            target_persona_key.to_owned(),
        );
        Ok(())
    }

    /// Reads persisted `last_active_persona` if still valid among current assignments.
    #[must_use]
    pub fn last_active_persona(
        &self,
        org_id: &OrgId,
        user_id: &str,
        now_secs: i64,
    ) -> Option<String> {
        let allowed = self.allowed_persona_keys(org_id, user_id, now_secs);
        let saved = self
            .last_active_personas
            .get(&(org_id.as_str().to_owned(), user_id.to_owned()))?;
        allowed.iter().any(|k| k == saved).then(|| saved.clone())
    }

    /// Verifies that `(org_id, user_id)` holds an active assignment mapping to `persona_key` at `now_secs`.
    pub fn verify_active_assignment(
        &self,
        org_id: &OrgId,
        user_id: &str,
        persona_key: &str,
        now_secs: i64,
    ) -> Result<u64, ProblemDetails> {
        if self
            .allowed_persona_keys(org_id, user_id, now_secs)
            .iter()
            .any(|k| k == persona_key)
        {
            return Ok(self.rules_version(org_id));
        }
        let had_expired_grant = self.assignments.iter().any(|a| {
            &a.org_id == org_id
                && a.user_id == user_id
                && a.valid_to_secs.is_some_and(|exp| exp <= now_secs)
                && self
                    .roles
                    .get(&a.role_id)
                    .is_some_and(|role| role.default_persona_key == persona_key)
        });
        if had_expired_grant {
            return Err(ProblemDetails::from_code(
                "axioma.auth.assignment_expired",
                format!(
                    "assignment for persona `{persona_key}` in org `{org_id}` expired at or before {now_secs}"
                ),
            ));
        }
        Err(ProblemDetails::from_code(
            "axioma.auth.permission_denied",
            format!(
                "user `{user_id}` has no active assignment for persona `{persona_key}` in org `{org_id}`"
            ),
        ))
    }

    /// Lists role definitions visible in either organization scope or installation scope.
    #[must_use]
    pub fn list_roles_for_scope(
        &self,
        org_id: &OrgId,
        instance_admin_persona: &str,
        instance_scope: bool,
    ) -> Vec<&RoleRecord> {
        self.roles
            .values()
            .filter(|role| {
                let is_instance = role.default_persona_key == instance_admin_persona;
                is_instance == instance_scope && role.org_id.as_ref().is_none_or(|o| o == org_id)
            })
            .collect()
    }

    /// Lists role assignments scoped strictly to `org_id` and separated by installation scope.
    #[must_use]
    pub fn list_assignments_for_scope(
        &self,
        org_id: &OrgId,
        instance_admin_persona: &str,
        instance_scope: bool,
    ) -> Vec<&UserRoleAssignment> {
        self.assignments
            .iter()
            .filter(|a| {
                if &a.org_id != org_id {
                    return false;
                }
                let is_instance_role = self
                    .roles
                    .get(&a.role_id)
                    .is_some_and(|r| r.default_persona_key == instance_admin_persona);
                is_instance_role == instance_scope
            })
            .collect()
    }
}
