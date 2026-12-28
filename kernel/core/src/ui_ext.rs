//! Declarative navigation, menu, route, search, notification, and UI slot contracts (`Layer 0`).

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::module::{ModuleId, TrustTier};
use crate::problem::ProblemDetails;

/// Forbidden boundary keys inside untrusted declarative UI extension schemas.
pub const UI_FORBIDDEN_BOUNDARY_KEYS: &[&str] = &[
    "org_id",
    "orgId",
    "tenant_id",
    "tenantId",
    "actor_id",
    "actorId",
    "company_id",
    "companyId",
    "policy_epoch",
    "policyEpoch",
    "placement_epoch",
    "placementEpoch",
];

/// Tenant/org/unit/contour/persona placement rules for an extension surface.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlacementScope {
    /// Requires tenant isolation.
    pub tenant_scoped: bool,
    /// Requires organization isolation.
    pub org_scoped: bool,
    /// Requires an active operational unit (branch/venue/warehouse) on `TenantCtx`.
    #[serde(default)]
    pub operational_unit_scoped: bool,
    /// Non-empty list restricts visibility to matching deployment contours.
    #[serde(default)]
    pub allowed_contours: Vec<String>,
    /// Non-empty list restricts visibility to matching active persona/role identifiers.
    #[serde(default)]
    pub allowed_personas: Vec<String>,
}

impl Default for PlacementScope {
    fn default() -> Self {
        Self {
            tenant_scoped: true,
            org_scoped: true,
            operational_unit_scoped: false,
            allowed_contours: Vec::new(),
            allowed_personas: Vec::new(),
        }
    }
}

/// Fail-closed authorization, entitlement, feature-flag, and placement requirement.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AccessRequirement {
    /// All listed ability keys must be held.
    #[serde(default)]
    pub required_abilities: Vec<String>,
    /// If non-empty, at least one listed ability key must be held.
    #[serde(default)]
    pub any_ability: Vec<String>,
    /// Optional commercial entitlement slot required to surface/execute this element.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required_entitlement_slot: Option<String>,
    /// Optional runtime feature flag key that must be enabled.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required_feature_flag: Option<String>,
    /// Whether `ActorKind::Ai` may see or invoke this element (fail-closed `false`).
    #[serde(default)]
    pub allow_ai: bool,
    /// Placement isolation constraints.
    #[serde(default)]
    pub placement: PlacementScope,
}

impl AccessRequirement {
    /// Requires an authenticated human/service session within tenant/org scope.
    #[must_use]
    pub fn authenticated() -> Self {
        Self {
            required_abilities: Vec::new(),
            any_ability: Vec::new(),
            required_entitlement_slot: None,
            required_feature_flag: None,
            allow_ai: false,
            placement: PlacementScope::default(),
        }
    }

    /// Requires a single named ability key (fail-closed against AI actors by default).
    #[must_use]
    pub fn require_ability(ability_key: impl Into<String>) -> Self {
        let mut req = Self::authenticated();
        req.required_abilities.push(ability_key.into());
        req
    }

    /// Adds a required entitlement slot.
    #[must_use]
    pub fn with_entitlement_slot(mut self, slot: impl Into<String>) -> Self {
        self.required_entitlement_slot = Some(slot.into());
        self
    }

    /// Adds a required runtime feature flag.
    #[must_use]
    pub fn with_feature_flag(mut self, flag: impl Into<String>) -> Self {
        self.required_feature_flag = Some(flag.into());
        self
    }

    /// Restricts access to the listed active persona/role identifiers.
    #[must_use]
    pub fn with_personas(mut self, personas: Vec<String>) -> Self {
        self.placement.allowed_personas = personas;
        self
    }

    /// Enables or disables AI actor access.
    #[must_use]
    pub const fn with_allow_ai(mut self, allow_ai: bool) -> Self {
        self.allow_ai = allow_ai;
        self
    }

    /// Marks this requirement as requiring an active operational unit on `TenantCtx`.
    #[must_use]
    pub const fn with_operational_unit_scope(mut self, required: bool) -> Self {
        self.placement.operational_unit_scoped = required;
        self
    }
}

/// Top-level declarative navigation menu group.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MenuGroupDescriptor {
    /// Canonical menu group identifier (e.g. `"treasury"`).
    pub id: String,
    /// Localization key or display label.
    pub title: String,
    /// Optional icon identifier token.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// Deterministic display ordering (lower sorts first).
    pub order: i32,
    /// Access guard controlling group visibility.
    pub access: AccessRequirement,
}

/// Declarative navigation menu item linked to a route and owning module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NavigationItemDescriptor {
    /// Unique navigation item identifier.
    pub id: String,
    /// Owning module identifier.
    pub module_id: ModuleId,
    /// Parent menu group identifier.
    pub group_id: String,
    /// Human-readable title or i18n key.
    pub title: String,
    /// Target route path (e.g. `"/treasury/credit-limits"`).
    pub route_path: String,
    /// Optional icon token.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// Deterministic display order within the group.
    pub order: i32,
    /// Access guard controlling visibility.
    pub access: AccessRequirement,
}

/// Declarative client/UI route binding a path to a managed screen key.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RouteDescriptor {
    /// Unique route identifier.
    pub id: String,
    /// Owning module identifier.
    pub module_id: ModuleId,
    /// Canonical URL path pattern (must start with `/`).
    pub path: String,
    /// Managed screen or view key.
    pub screen_key: String,
    /// Page title or i18n key.
    pub title: String,
    /// Access guard enforced before navigation/projection.
    pub access: AccessRequirement,
}

/// Declarative registration of a global command-palette/search source.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchSourceDescriptor {
    /// Unique search source identifier.
    pub id: String,
    /// Owning module identifier.
    pub module_id: ModuleId,
    /// Human-readable source label.
    pub label: String,
    /// Result item kinds yielded by this source (e.g. `["document", "command"]`).
    pub kinds: Vec<String>,
    /// Access guard evaluated before invoking the source.
    pub access: AccessRequirement,
}

/// Declarative notification template registered by a module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NotificationTemplateDescriptor {
    /// Canonical template key (e.g. `"credit_limit.breach.v1"`).
    pub key: String,
    /// Owning module identifier.
    pub module_id: ModuleId,
    /// Supported delivery channels (`"in_app"`, `"email"`, `"webhook"`, `"push"`).
    pub channels: Vec<String>,
    /// Short title template string.
    pub title_template: String,
    /// Body template string.
    pub body_template: String,
    /// Access guard for reading/managing this template.
    pub access: AccessRequirement,
}

/// Host-declared UI extension slot contract.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiSlotDeclaration {
    /// Canonical dot-separated slot ID (e.g. `"doc.sales_invoice.header.right"`).
    pub slot_id: String,
    /// Operator-facing description of where this slot renders.
    pub description: String,
    /// Whether `Verified`/`Community` modules may mount into this slot.
    pub allow_third_party: bool,
    /// Whether this slot is deprecated (new mounts reroute to `fallback_slot_id`).
    #[serde(default)]
    pub deprecated: bool,
    /// Optional fallback slot ID when deprecated or unknown.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fallback_slot_id: Option<String>,
    /// Maximum allowed contributions rendered in this slot (`0` = unlimited).
    #[serde(default)]
    pub max_contributions: usize,
}

/// Declarative UI slot contribution mounted by a module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiSlotContribution {
    /// Unique contribution identifier.
    pub id: String,
    /// Owning module identifier (bound to `ModuleEpochRecord` kill-switch).
    pub module_id: ModuleId,
    /// Target host UI slot identifier.
    pub slot_id: String,
    /// Trust tier governing slot bans and deterministic sort order.
    pub trust_tier: TrustTier,
    /// Deterministic ordering priority within the same trust tier (lower sorts first).
    pub priority: i32,
    /// Short title for host rendering / accessibility.
    pub title: String,
    /// Declarative UI schema payload (zero floats, zero forbidden boundary keys, zero XPath).
    pub ui_schema: Value,
    /// Access guard evaluated before exposing this contribution.
    pub access: AccessRequirement,
}

/// Live kill-switch / lifecycle status mirrored for UI slots and runtime hooks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ModuleEpochStatus {
    /// Active and eligible for rendering and execution.
    Active,
    /// Administratively parked; hidden synchronously from UI and hooks.
    Parked,
    /// Permanently revoked for security reasons (sticky once set).
    SecurityRevoked,
}

/// Versioned epoch record driving synchronous `< 50 ms` module kill-switches.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleEpochRecord {
    /// Canonical module identifier.
    pub module_id: ModuleId,
    /// Monotonically increasing epoch generation (`>= 1`).
    pub generation: u64,
    /// Current module status.
    pub status: ModuleEpochStatus,
}

/// Validates a dot-separated UI slot identifier (`2..=6` segments of `[a-z0-9_]`).
pub fn validate_slot_id(slot_id: &str) -> Result<(), ProblemDetails> {
    let segments: Vec<&str> = slot_id.split('.').collect();
    let valid_count = (2..=6).contains(&segments.len());
    let valid_segments = segments.iter().all(|s| {
        !s.is_empty()
            && s.bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    });
    if !valid_count || !valid_segments {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!(
                "invalid UI slot id `{slot_id}`: expected 2..=6 dot-separated [a-z0-9_] segments"
            ),
        )
        .with_status(400));
    }
    Ok(())
}

/// Validates an untrusted UI contribution JSON tree (rejects floats, boundary keys, XPath).
pub fn validate_ui_contribution_schema(value: &Value) -> Result<(), ProblemDetails> {
    match value {
        Value::Number(n) if n.is_f64() && !n.is_i64() && !n.is_u64() => {
            Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "floating-point numbers are forbidden inside UI contribution schemas",
            )
            .with_status(400))
        }
        Value::Array(items) => items.iter().try_for_each(validate_ui_contribution_schema),
        Value::Object(map) => {
            for (k, v) in map {
                if UI_FORBIDDEN_BOUNDARY_KEYS.contains(&k.as_str()) {
                    return Err(ProblemDetails::from_code(
                        "axioma.validation.boundary_arg_forbidden",
                        format!("forbidden boundary key `{k}` in UI contribution schema"),
                    )
                    .with_status(403));
                }
                if k.eq_ignore_ascii_case("xpath") || k.contains("//") {
                    return Err(ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        format!("XPath selector `{k}` is forbidden in UI contribution schema"),
                    )
                    .with_status(400));
                }
                validate_ui_contribution_schema(v)?;
            }
            Ok(())
        }
        _ => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn slot_id_and_schema_validation_reject_boundary_keys_and_xpath() {
        assert!(validate_slot_id("doc.sales_invoice.header.right").is_ok());
        assert!(validate_slot_id("nav.sidebar.after").is_ok());
        assert!(validate_slot_id("bad").is_err());
        assert!(validate_slot_id("Doc.Bad").is_err());

        assert!(
            validate_ui_contribution_schema(&json!({
                "component": "AfSection",
                "title": "Credit Limit",
                "children": [{"component": "AfField", "bind": "limit"}]
            }))
            .is_ok()
        );
        assert!(validate_ui_contribution_schema(&json!({"org_id": "org_1"})).is_err());
        assert!(validate_ui_contribution_schema(&json!({"tenantId": "ten_1"})).is_err());
        assert!(validate_ui_contribution_schema(&json!({"//div": "hack"})).is_err());
    }
}
