//! Authorization-first projection builder for accessible screen representations.
//!
//! Permissions are enforced BEFORE deriving titles, messages, tooltips, accessible names,
//! search tokens, action availability, or initial focus. Revoked fields never appear in any
//! derived surface, and missing focus targets fall back to the host menu.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::catalog_guard::CatalogGuard;
use super::screen_validator::{ScreenValidationError, validate_screen_envelope};

/// Prior client context used to detect role/org/locale/policy changes requiring reload.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScreenContextSnapshot {
    /// Previously active role.
    pub role: String,
    /// Previously active organization identifier.
    pub org_id: String,
    /// Previously active locale tag.
    pub locale: String,
    /// Previously validated context/policy revision.
    pub context_revision: String,
}

/// Effective authorization policy applied before building derived UI fields.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AccessPolicy {
    /// Active role after reload or switch.
    pub role: String,
    /// Active organization identifier.
    pub org_id: String,
    /// Active locale tag (e.g. `"ru-RU"` or `"en-US"`).
    pub locale: String,
    /// Monotonic policy revision.
    pub policy_revision: String,
    /// Node IDs visible to this role.
    pub allowed_nodes: BTreeSet<String>,
    /// Allowed projection value keys per visible node ID.
    pub allowed_fields: BTreeMap<String, BTreeSet<String>>,
    /// Action IDs permitted for this role.
    pub allowed_actions: BTreeSet<String>,
    /// Always-reachable menu identifier used when focus target disappears after access loss.
    pub fallback_menu_target: String,
    /// Localized non-leaking message shown when data or actions are restricted.
    pub restricted_message: String,
}

/// Single authorized node exposed to renderers, assistive tech, and local search.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthorizedNodeView {
    /// Document node identifier.
    pub id: String,
    /// Catalog component name.
    pub component: String,
    /// Safe label derived strictly from permitted data.
    pub label: String,
    /// Safe accessible name; never includes revoked field values.
    pub accessible_name: String,
    /// Safe tooltip/help text; redacted when any underlying value was withheld.
    pub help_hint: Option<String>,
    /// Projection state (`"ready"`, `"unavailable"`, etc.).
    pub state: Option<String>,
    /// Safe user-facing message; redacted when any field was filtered out.
    pub message: Option<String>,
    /// Filtered projection values containing only permitted keys.
    pub values: BTreeMap<String, Value>,
    /// Search tokens constructed solely from authorized content.
    pub search_tokens: Vec<String>,
}

/// Action descriptor re-resolved under the active policy.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthorizedActionView {
    /// Action identifier.
    pub action_id: String,
    /// Underlying operation reference.
    pub operation_ref: String,
    /// Effective availability after applying policy (`"enabled"` or `"disabled"`).
    pub availability: String,
    /// Reason shown when disabled (never leaks hidden values).
    pub reason: Option<String>,
    /// Emphasis (`"primary"`, `"secondary"`, `"destructive"`).
    pub emphasis: String,
}

/// Authorized screen projection safe for rendering, search indexing, and screen readers.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthorizedScreenView {
    /// Screen identifier.
    pub screen_id: String,
    /// Active role used to authorize this view.
    pub role: String,
    /// Active organization identifier.
    pub org_id: String,
    /// Active locale tag.
    pub locale: String,
    /// Policy revision that produced this view.
    pub policy_revision: String,
    /// Whether the client context was reloaded due to role/org/locale/revision drift.
    pub context_reloaded: bool,
    /// Authorized nodes only (revoked nodes are completely omitted).
    pub nodes: Vec<AuthorizedNodeView>,
    /// Re-resolved actions keyed by `actionId`.
    pub actions: BTreeMap<String, AuthorizedActionView>,
    /// Accessible names derived strictly after filtering.
    pub accessible_names: BTreeMap<String, String>,
    /// Tooltips/help hints derived strictly after filtering.
    pub tooltips: BTreeMap<String, String>,
    /// Flat search index constructed strictly after filtering.
    pub search_index: Vec<String>,
    /// Re-resolved initial focus target (falls back to `fallback_menu_target`).
    pub resolved_focus: String,
    /// Whether the navigation menu remains reachable even when target disappeared.
    pub menu_available: bool,
}

fn collect_document_nodes<'a>(node: &'a Value, out: &mut Vec<&'a Value>) {
    out.push(node);
    if let Some(children) = node.get("children").and_then(Value::as_array) {
        for child in children {
            collect_document_nodes(child, out);
        }
    }
}

fn collect_search_tokens(value: &Value, out: &mut Vec<String>) {
    match value {
        Value::String(s) if !s.trim().is_empty() => out.push(s.trim().to_owned()),
        Value::Object(map) => {
            for v in map.values() {
                collect_search_tokens(v, out);
            }
        }
        Value::Array(items) => {
            for v in items {
                collect_search_tokens(v, out);
            }
        }
        _ => {}
    }
}

fn is_target_available(
    target: &str,
    node_set: &BTreeSet<&str>,
    actions: &BTreeMap<String, AuthorizedActionView>,
) -> bool {
    if node_set.contains(target) {
        return true;
    }
    actions
        .get(target)
        .is_some_and(|a| a.availability == "enabled")
}

/// Validates `screen` via Y07a, applies `policy` BEFORE computing any derived fields
/// (accessible names, tooltips, messages, search tokens), and re-resolves actions and focus.
pub fn build_authorized_screen(
    guard: &CatalogGuard,
    screen: &Value,
    policy: &AccessPolicy,
    previous_ctx: Option<&ScreenContextSnapshot>,
    requested_link_target: Option<&str>,
    draft_overlay: &BTreeMap<String, Value>,
) -> Result<AuthorizedScreenView, ScreenValidationError> {
    let validated = validate_screen_envelope(guard, screen, draft_overlay, None)?;

    let context_reloaded = previous_ctx.is_some_and(|prev| {
        prev.role != policy.role
            || prev.org_id != policy.org_id
            || prev.locale != policy.locale
            || prev.context_revision != policy.policy_revision
    });

    let mut raw_nodes = Vec::new();
    collect_document_nodes(&screen["document"]["root"], &mut raw_nodes);

    let mut nodes = Vec::new();
    let mut visible_node_ids = BTreeSet::new();
    let mut accessible_names = BTreeMap::new();
    let mut tooltips = BTreeMap::new();
    let mut search_index = Vec::new();

    for node in raw_nodes {
        let Some(id) = node.get("id").and_then(Value::as_str) else {
            continue;
        };
        // Step 1: Drop unauthorized nodes completely before reading copy, projections, or labels.
        if !policy.allowed_nodes.contains(id) {
            continue;
        }
        visible_node_ids.insert(id);

        let component = node
            .get("component")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        let copy = screen.pointer(&format!("/copy/{id}"));
        let proj = screen.pointer(&format!("/projections/{id}"));

        // Step 2: Filter projection values strictly BEFORE deriving message, help, name, or search.
        let mut values = BTreeMap::new();
        let mut filtered_any = false;
        let allowed_for_node = policy.allowed_fields.get(id);
        if let Some(raw_vals) = proj
            .and_then(|p| p.get("values"))
            .and_then(Value::as_object)
        {
            for (k, v) in raw_vals {
                if allowed_for_node.is_some_and(|set| set.contains(k)) {
                    let effective = draft_overlay
                        .get(&format!("/projections/{id}/values/{k}"))
                        .unwrap_or(v);
                    values.insert(k.clone(), effective.clone());
                } else {
                    filtered_any = true;
                }
            }
        }

        let label = copy
            .and_then(|c| c.get("title"))
            .or_else(|| node.get("label"))
            .or_else(|| node.get("title"))
            .and_then(Value::as_str)
            .unwrap_or(id)
            .to_owned();

        // If any underlying field was revoked, redact pre-baked message and help text so no hidden
        // value (e.g., an amount baked into a narrative string) can leak into tooltips or search.
        let (state, message, help_hint) = if filtered_any {
            (
                Some("unavailable".to_owned()),
                Some(policy.restricted_message.clone()),
                Some(policy.restricted_message.clone()),
            )
        } else {
            let st = proj
                .and_then(|p| p.get("state"))
                .and_then(Value::as_str)
                .map(str::to_owned);
            let msg = proj
                .and_then(|p| p.get("message"))
                .and_then(Value::as_str)
                .map(str::to_owned);
            let help = copy
                .and_then(|c| c.get("help"))
                .and_then(Value::as_str)
                .map(str::to_owned);
            (st, msg, help)
        };

        let mut search_tokens = vec![label.clone()];
        if let Some(m) = &message {
            search_tokens.push(m.clone());
        }
        if let Some(h) = &help_hint {
            search_tokens.push(h.clone());
        }
        for v in values.values() {
            collect_search_tokens(v, &mut search_tokens);
        }

        let accessible_name = match &message {
            Some(m) if !m.is_empty() && !filtered_any => format!("{label}: {m}"),
            _ if filtered_any => format!("{label}: {}", policy.restricted_message),
            _ => label.clone(),
        };

        accessible_names.insert(id.to_owned(), accessible_name.clone());
        if let Some(h) = &help_hint {
            tooltips.insert(id.to_owned(), h.clone());
        }
        search_index.extend(search_tokens.iter().cloned());

        nodes.push(AuthorizedNodeView {
            id: id.to_owned(),
            component,
            label,
            accessible_name,
            help_hint,
            state,
            message,
            values,
            search_tokens,
        });
    }

    // Step 3: Re-resolve every action under the active policy.
    let mut actions = BTreeMap::new();
    for (id, act) in &validated.actions {
        let permitted = policy.allowed_actions.contains(id) && act.availability == "enabled";
        let (availability, reason) = if permitted {
            ("enabled".to_owned(), None)
        } else if !policy.allowed_actions.contains(id) {
            (
                "disabled".to_owned(),
                Some(policy.restricted_message.clone()),
            )
        } else {
            (act.availability.clone(), act.reason.clone())
        };
        actions.insert(
            id.clone(),
            AuthorizedActionView {
                action_id: id.clone(),
                operation_ref: act.operation_ref.clone(),
                availability,
                reason,
                emphasis: act.emphasis.clone(),
            },
        );
    }

    // Step 4: Re-resolve focus target (requested old link -> initialFocus -> first enabled action
    // -> first visible node -> fallback menu).
    let candidate = requested_link_target.unwrap_or(&validated.initial_focus);
    let resolved_focus = if is_target_available(candidate, &visible_node_ids, &actions) {
        candidate.to_owned()
    } else if is_target_available(&validated.initial_focus, &visible_node_ids, &actions) {
        validated.initial_focus.clone()
    } else if let Some((id, _)) = actions.iter().find(|(_, a)| a.availability == "enabled") {
        id.clone()
    } else if let Some(first_node) = visible_node_ids.iter().next() {
        (*first_node).to_owned()
    } else {
        policy.fallback_menu_target.clone()
    };

    Ok(AuthorizedScreenView {
        screen_id: validated.screen_id,
        role: policy.role.clone(),
        org_id: policy.org_id.clone(),
        locale: policy.locale.clone(),
        policy_revision: policy.policy_revision.clone(),
        context_reloaded,
        nodes,
        actions,
        accessible_names,
        tooltips,
        search_index,
        resolved_focus,
        menu_available: true,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn owner_cash_screen() -> Value {
        json!({
            "profile": "axioma.screen/1-draft",
            "screenId": "aifina.owner.cash",
            "routeKey": "cash",
            "contextRevision": "demo-owner-3",
            "locale": "ru-RU",
            "layout": "overview",
            "requiredFeatures": ["kpi.v1"],
            "document": {
                "schemaVersion": "axioma.ui/v2",
                "schemaId": "owner.cash",
                "revisionId": "cst_01J9Z8K4M2N6P8Q0R2S4T6V8W2",
                "title": "Forecast",
                "entityRef": "treasury.forecast",
                "brandOklch": ["0.62", "0.14", "245"],
                "root": {
                    "id": "page",
                    "component": "AfPage",
                    "children": [
                        { "id": "low_point", "component": "AfKpi", "label": "Forecast", "metricKey": "cash.minimum" },
                        {
                            "id": "doc_form",
                            "component": "AfForm",
                            "children": [
                                { "id": "secret_doc", "component": "AfField", "bind": "/doc_secret", "fieldKind": "text", "label": "Primary contract" }
                            ]
                        },
                        {
                            "id": "tools",
                            "component": "AfToolbar",
                            "actions": [{
                                "actionId": "open_due",
                                "label": "Open due",
                                "emphasis": "primary",
                                "command": "cash.open_due",
                                "requiresHumanProof": false
                            }]
                        }
                    ]
                }
            },
            "copy": {
                "low_point": { "title": "Cash forecast", "help": "Shortfall 120 000 RUB on 2026-12-28." },
                "secret_doc": { "title": "Contract #SECRET-991", "help": "Confidential vendor terms SECRET-991." }
            },
            "projections": {
                "low_point": {
                    "state": "ready",
                    "source": "cash.minimum",
                    "asOf": "2026-12-21T09:00:00Z",
                    "message": "28 декабря не хватит 120 000 ₽.",
                    "values": {
                        "amount": { "minor": "-12000000", "currency": "RUB" },
                        "date": "2026-12-28"
                    },
                    "nextAction": "open_due"
                },
                "secret_doc": {
                    "state": "ready",
                    "source": "docs.primary",
                    "asOf": "2026-12-21T09:00:00Z",
                    "message": "SECRET-991 confidential",
                    "values": { "number": "SECRET-991" }
                }
            },
            "actions": {
                "open_due": {
                    "operationRef": "cash.open_due",
                    "kind": "navigate",
                    "requiresHumanProof": false,
                    "availability": "enabled"
                }
            },
            "initialFocus": "open_due",
            "operationContext": { "snapshotId": "forecast-demo-2048" }
        })
    }

    fn assert_absent_everywhere(view: &AuthorizedScreenView, needle: &str) {
        let serialized = serde_json::to_string(view).unwrap_or_default();
        assert!(
            !serialized.contains(needle),
            "forbidden value `{needle}` leaked into authorized view: {serialized}"
        );
    }

    #[test]
    fn z8_amount_without_document_then_full_revoke_old_link_and_locale_switch() -> Result<(), String>
    {
        let guard = CatalogGuard::from_schema().map_err(|e| format!("{e:?}"))?;
        let screen = owner_cash_screen();
        let empty = BTreeMap::new();

        // Phase 1: Owner sees amount (`low_point`) but NOT the primary document (`secret_doc`).
        let p1 = AccessPolicy {
            role: "owner".into(),
            org_id: "org_01J0000000000000000000000A".into(),
            locale: "ru-RU".into(),
            policy_revision: "pol-1".into(),
            allowed_nodes: BTreeSet::from(["low_point".into()]),
            allowed_fields: BTreeMap::from([(
                "low_point".into(),
                BTreeSet::from(["amount".into(), "date".into()]),
            )]),
            allowed_actions: BTreeSet::from(["open_due".into()]),
            fallback_menu_target: "menu.root".into(),
            restricted_message: "Нет доступа".into(),
        };
        let v1 = build_authorized_screen(&guard, &screen, &p1, None, None, &empty)
            .map_err(|e| format!("{e:?}"))?;
        assert!(v1.nodes.iter().any(|n| n.id == "low_point"));
        assert!(!v1.nodes.iter().any(|n| n.id == "secret_doc"));
        assert_absent_everywhere(&v1, "SECRET-991");
        assert_eq!(v1.resolved_focus, "open_due");

        // Phase 2: Revoke amount too, navigate via old link to `secret_doc`, switch locale to en-US.
        let prev = ScreenContextSnapshot {
            role: p1.role.clone(),
            org_id: p1.org_id.clone(),
            locale: p1.locale.clone(),
            context_revision: p1.policy_revision.clone(),
        };
        let p2 = AccessPolicy {
            role: "guest_viewer".into(),
            org_id: "org_01J0000000000000000000000A".into(),
            locale: "en-US".into(),
            policy_revision: "pol-2".into(),
            allowed_nodes: BTreeSet::from(["low_point".into()]),
            allowed_fields: BTreeMap::from([("low_point".into(), BTreeSet::from(["date".into()]))]),
            allowed_actions: BTreeSet::new(),
            fallback_menu_target: "menu.root".into(),
            restricted_message: "Access restricted".into(),
        };
        let v2 = build_authorized_screen(
            &guard,
            &screen,
            &p2,
            Some(&prev),
            Some("secret_doc"),
            &empty,
        )
        .map_err(|e| format!("{e:?}"))?;
        assert!(v2.context_reloaded);
        assert_eq!(v2.locale, "en-US");
        assert!(v2.menu_available);
        assert_eq!(v2.actions["open_due"].availability, "disabled");
        assert_eq!(
            v2.actions["open_due"].reason.as_deref(),
            Some("Access restricted")
        );
        assert_eq!(v2.resolved_focus, "low_point");
        assert_absent_everywhere(&v2, "SECRET-991");
        assert_absent_everywhere(&v2, "-12000000");
        assert_absent_everywhere(&v2, "120 000");

        // Phase 3: Revoke even the node -> old link falls back cleanly to menu.
        let p3 = AccessPolicy {
            allowed_nodes: BTreeSet::new(),
            allowed_fields: BTreeMap::new(),
            policy_revision: "pol-3".into(),
            ..p2.clone()
        };
        let v3 = build_authorized_screen(
            &guard,
            &screen,
            &p3,
            Some(&prev),
            Some("secret_doc"),
            &empty,
        )
        .map_err(|e| format!("{e:?}"))?;
        assert_eq!(v3.resolved_focus, "menu.root");
        assert!(v3.menu_available);
        assert!(v3.nodes.is_empty());
        assert_absent_everywhere(&v3, "SECRET-991");
        assert_absent_everywhere(&v3, "-12000000");
        // Repeat yields identical authorized projection.
        let retry = build_authorized_screen(
            &guard,
            &screen,
            &p3,
            Some(&prev),
            Some("secret_doc"),
            &empty,
        )
        .map_err(|e| format!("{e:?}"))?;
        assert_eq!(retry, v3);
        Ok(())
    }
}
