//! Structural and semantic reference validation for resolved screen envelopes.
//!
//! Structural errors (dialect, metadata, URI scheme, missing `bind`, schema shape) are always
//! classified separately from semantic link errors (duplicate ids, dangling pointers, mismatched
//! action/operation bindings, stale draft values, disabled initial focus, multiple primary buttons).

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::catalog_guard::CatalogGuard;
use super::dialect::{DiagnosticCategory, DialectDiagnostic, DialectMap, TranslationOptions};

const SCREEN_PROFILE: &str = "axioma.screen/1-draft";
const REQUIRED_ENVELOPE_FIELDS: &[&str] = &[
    "profile",
    "screenId",
    "routeKey",
    "contextRevision",
    "locale",
    "layout",
    "requiredFeatures",
    "document",
    "copy",
    "projections",
    "actions",
    "initialFocus",
    "operationContext",
];
const ALLOWED_ENVELOPE_FIELDS: &[&str] = &[
    "profile",
    "screenId",
    "routeKey",
    "contextRevision",
    "locale",
    "layout",
    "requiredFeatures",
    "document",
    "copy",
    "projections",
    "actions",
    "initialFocus",
    "operationContext",
];
const ALLOWED_LAYOUTS: &[&str] = &["overview", "master-detail", "task", "form"];

/// Top-level distinction required by Z7 between structural and semantic rejections.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ScreenFailureKind {
    /// Failed outer envelope schema, dialect check, metadata, URI, or `bind` requirement.
    Structure,
    /// Passed structure, but violated internal references, action/operation parity, draft, or focus.
    Semantic,
}

/// Typed rejection returned before delivering a screen to any renderer.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScreenValidationError {
    /// Whether the failure is structural or semantic.
    pub failure_kind: ScreenFailureKind,
    /// Exact JSON Pointer diagnostics describing every violation found.
    pub diagnostics: Vec<DialectDiagnostic>,
    /// Signals the host to reload the screen with current permissions on broken references.
    pub reload_required: bool,
    /// Actionable rollback instruction for the author or host.
    pub rollback_hint: String,
}

/// Resolved action descriptor produced only after both structure and semantics pass.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ValidatedAction {
    /// Action identifier matching both toolbar button and envelope `actions` map.
    pub action_id: String,
    /// Resolved operation reference (`command == operationRef`).
    pub operation_ref: String,
    /// Action kind (`navigate`, `query`, `command`).
    pub kind: String,
    /// Whether explicit human proof is required.
    pub requires_human_proof: bool,
    /// Effective availability (`enabled` or `disabled`).
    pub availability: String,
    /// Optional reason required when disabled.
    pub reason: Option<String>,
    /// Emphasis (`primary`, `secondary`, `destructive`).
    pub emphasis: String,
    /// Resolved argument values with any supplied draft overlay applied.
    pub arguments: BTreeMap<String, Value>,
}

/// Validated screen ready for accessible representation (Y07b) and rendering.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ValidatedScreen {
    /// Screen identifier.
    pub screen_id: String,
    /// Context revision proving which permission/state snapshot was validated.
    pub context_revision: String,
    /// All validated node IDs in document order.
    pub node_ids: Vec<String>,
    /// Validated actions keyed by `actionId`.
    pub actions: BTreeMap<String, ValidatedAction>,
    /// Verified initial focus target (existing node or enabled action).
    pub initial_focus: String,
}

struct ButtonRef<'a> {
    path: String,
    action_id: &'a str,
    command: &'a str,
    emphasis: &'a str,
    requires_human_proof: bool,
}

fn diag(
    code: &str,
    category: DiagnosticCategory,
    path: impl Into<String>,
    message: impl Into<String>,
    expected: impl Into<String>,
    rollback_hint: &str,
) -> DialectDiagnostic {
    DialectDiagnostic {
        code: code.into(),
        category,
        path: path.into(),
        message: message.into(),
        expected: expected.into(),
        rollback_hint: rollback_hint.to_owned(),
    }
}

fn rollback_msg(screen: &Value) -> String {
    let prev = screen
        .pointer("/document/schemaVersion")
        .and_then(Value::as_str)
        .unwrap_or("previous");
    format!(
        "Reject this screen, keep the previous proven form (`{prev}`), and reload with current permissions."
    )
}

fn check_envelope_structure(screen: &Value, hint: &str, out: &mut Vec<DialectDiagnostic>) {
    let Some(obj) = screen.as_object() else {
        out.push(diag(
            "axioma.studio.invalid_screen",
            DiagnosticCategory::Structure,
            "",
            "screen envelope must be a JSON object",
            "object",
            hint,
        ));
        return;
    };
    for &req in REQUIRED_ENVELOPE_FIELDS {
        if !obj.contains_key(req) {
            out.push(diag(
                "axioma.studio.missing_envelope_field",
                DiagnosticCategory::Structure,
                format!("/{req}"),
                format!("required envelope field `{req}` is missing"),
                "present field per axioma.screen/1-draft",
                hint,
            ));
        }
    }
    let allowed: BTreeSet<&str> = ALLOWED_ENVELOPE_FIELDS.iter().copied().collect();
    for key in obj.keys() {
        if !allowed.contains(key.as_str()) {
            out.push(diag(
                "axioma.studio.unexpected_envelope_field",
                DiagnosticCategory::Structure,
                format!("/{key}"),
                format!("unknown envelope field `{key}`"),
                "field defined by axioma.screen/1-draft",
                hint,
            ));
        }
    }
    if let Some(p) = obj.get("profile").and_then(Value::as_str)
        && p != SCREEN_PROFILE
    {
        out.push(diag(
            "axioma.studio.invalid_screen_profile",
            DiagnosticCategory::Structure,
            "/profile",
            format!("unsupported screen profile `{p}`"),
            SCREEN_PROFILE,
            hint,
        ));
    }
    if let Some(layout) = obj.get("layout").and_then(Value::as_str)
        && !ALLOWED_LAYOUTS.contains(&layout)
    {
        out.push(diag(
            "axioma.studio.invalid_layout",
            DiagnosticCategory::Structure,
            "/layout",
            format!("unsupported layout `{layout}`"),
            ALLOWED_LAYOUTS.join(" | "),
            hint,
        ));
    }
    if let Some(ctx) = obj.get("operationContext").and_then(Value::as_object) {
        if ctx.is_empty() {
            out.push(diag(
                "axioma.studio.empty_operation_context",
                DiagnosticCategory::Structure,
                "/operationContext",
                "operationContext must contain at least one field",
                "snapshotId or (targetRef + expectedVersion)",
                hint,
            ));
        }
        if ctx.contains_key("targetRef") != ctx.contains_key("expectedVersion") {
            out.push(diag(
                "axioma.studio.incomplete_target_context",
                DiagnosticCategory::Structure,
                "/operationContext",
                "targetRef and expectedVersion must be supplied together",
                "both targetRef and expectedVersion present",
                hint,
            ));
        }
    }
    if let Some(actions) = obj.get("actions").and_then(Value::as_object) {
        for (id, spec) in actions {
            if spec.get("availability").and_then(Value::as_str) == Some("disabled")
                && !spec
                    .get("reason")
                    .and_then(Value::as_str)
                    .is_some_and(|s| !s.is_empty())
            {
                out.push(diag(
                    "axioma.studio.missing_disabled_reason",
                    DiagnosticCategory::Structure,
                    format!("/actions/{id}/reason"),
                    "disabled action must declare a non-empty reason",
                    "non-empty reason string",
                    hint,
                ));
            }
            if spec.get("kind").and_then(Value::as_str) == Some("command")
                && spec.get("operationIdPolicy").and_then(Value::as_str)
                    != Some("allocateOnceOnSubmit")
            {
                out.push(diag(
                    "axioma.studio.missing_operation_id_policy",
                    DiagnosticCategory::Structure,
                    format!("/actions/{id}/operationIdPolicy"),
                    "command action must use allocateOnceOnSubmit",
                    "allocateOnceOnSubmit",
                    hint,
                ));
            }
        }
    }
}

fn collect_nodes_and_buttons<'a>(
    node: &'a Value,
    path: &str,
    node_ids: &mut Vec<String>,
    seen_ids: &mut BTreeSet<&'a str>,
    buttons: &mut Vec<ButtonRef<'a>>,
    hint: &str,
    sem_errs: &mut Vec<DialectDiagnostic>,
) {
    if let Some(id) = node.get("id").and_then(Value::as_str) {
        if !seen_ids.insert(id) {
            sem_errs.push(diag(
                "axioma.studio.duplicate_node_id",
                DiagnosticCategory::Structure,
                format!("{path}/id"),
                format!("duplicate node id `{id}`"),
                "unique node id across screen document",
                hint,
            ));
        } else {
            node_ids.push(id.to_owned());
        }
    }
    if let Some(actions) = node.get("actions").and_then(Value::as_array) {
        for (i, a) in actions.iter().enumerate() {
            let a_path = format!("{path}/actions/{i}");
            if let (Some(action_id), Some(command), Some(emphasis)) = (
                a.get("actionId").and_then(Value::as_str),
                a.get("command").and_then(Value::as_str),
                a.get("emphasis").and_then(Value::as_str),
            ) {
                buttons.push(ButtonRef {
                    path: a_path,
                    action_id,
                    command,
                    emphasis,
                    requires_human_proof: a
                        .get("requiresHumanProof")
                        .and_then(Value::as_bool)
                        .unwrap_or(false),
                });
            }
        }
    }
    if let Some(children) = node.get("children").and_then(Value::as_array) {
        for (i, child) in children.iter().enumerate() {
            collect_nodes_and_buttons(
                child,
                &format!("{path}/children/{i}"),
                node_ids,
                seen_ids,
                buttons,
                hint,
                sem_errs,
            );
        }
    }
}

fn check_no_float_money(value: &Value, path: &str, hint: &str, errs: &mut Vec<DialectDiagnostic>) {
    match value {
        Value::Object(map) => {
            if let Some(minor) = map.get("minor")
                && map.contains_key("currency")
                && !minor.is_string()
            {
                errs.push(diag(
                    "axioma.studio.float_money_forbidden",
                    DiagnosticCategory::Structure,
                    format!("{path}/minor"),
                    "money minor units must be a decimal string, never a JSON number",
                    "decimal string",
                    hint,
                ));
            }
            for (k, v) in map {
                check_no_float_money(v, &format!("{path}/{k}"), hint, errs);
            }
        }
        Value::Array(items) => {
            for (i, v) in items.iter().enumerate() {
                check_no_float_money(v, &format!("{path}/{i}"), hint, errs);
            }
        }
        _ => {}
    }
}

/// Validates a screen envelope strictly in two phases:
/// 1. Structure (envelope shape + Y06 canonical document dialect/catalog check).
/// 2. Semantics (unique IDs, copy/projection refs, button/action parity, primary budget,
///    pointer resolution, draft overlay consistency, `nextAction`, and enabled `initialFocus`).
pub fn validate_screen_envelope(
    _guard: &CatalogGuard,
    screen: &Value,
    draft_overlay: &BTreeMap<String, Value>,
    expected_draft_values: Option<&BTreeMap<String, Value>>,
) -> Result<ValidatedScreen, ScreenValidationError> {
    let hint = rollback_msg(screen);
    let mut struct_errs = Vec::new();
    check_envelope_structure(screen, &hint, &mut struct_errs);

    if let Some(doc) = screen.get("document") {
        let detected = doc
            .get("schemaVersion")
            .and_then(Value::as_str)
            .unwrap_or("<missing>");
        if detected != "axioma.ui/v2" {
            struct_errs.push(diag(
                "axioma.studio.unexpected_dialect",
                DiagnosticCategory::UnknownDialect,
                "/document/schemaVersion",
                format!("screen envelope requires canonical `axioma.ui/v2`, got `{detected}`"),
                "axioma.ui/v2",
                &hint,
            ));
        }
        match DialectMap::bundled() {
            Ok(map) => {
                let report = map.inspect_and_translate(doc, TranslationOptions::default());
                for mut d in report.diagnostics {
                    d.path = format!("/document{}", d.path);
                    struct_errs.push(d);
                }
            }
            Err(e) => struct_errs.push(diag(
                "axioma.studio.dialect_map_error",
                DiagnosticCategory::Structure,
                "/document",
                e,
                "valid bundled dialect map",
                &hint,
            )),
        }
    }
    if let Some(projs) = screen.get("projections") {
        check_no_float_money(projs, "/projections", &hint, &mut struct_errs);
    }
    if !struct_errs.is_empty() {
        return Err(ScreenValidationError {
            failure_kind: ScreenFailureKind::Structure,
            diagnostics: struct_errs,
            reload_required: false,
            rollback_hint: hint,
        });
    }

    // Phase 2: Semantic reference & consistency checks.
    let mut sem_errs = Vec::new();
    let mut node_ids = Vec::new();
    let mut seen_ids = BTreeSet::new();
    let mut buttons = Vec::new();
    collect_nodes_and_buttons(
        &screen["document"]["root"],
        "/document/root",
        &mut node_ids,
        &mut seen_ids,
        &mut buttons,
        &hint,
        &mut sem_errs,
    );

    let copy_obj = screen["copy"].as_object();
    for key in copy_obj.into_iter().flat_map(|m| m.keys()) {
        if !seen_ids.contains(key.as_str()) {
            sem_errs.push(diag(
                "axioma.studio.dangling_copy_ref",
                DiagnosticCategory::Structure,
                format!("/copy/{key}"),
                format!("copy entry `{key}` does not match any document node id"),
                "existing node id in /document/root",
                &hint,
            ));
        }
    }
    let proj_obj = screen["projections"].as_object();
    for key in proj_obj.into_iter().flat_map(|m| m.keys()) {
        if !seen_ids.contains(key.as_str()) {
            sem_errs.push(diag(
                "axioma.studio.dangling_projection_ref",
                DiagnosticCategory::Structure,
                format!("/projections/{key}"),
                format!("projection `{key}` does not match any document node id"),
                "existing node id in /document/root",
                &hint,
            ));
        }
    }

    let actions_map = screen["actions"].as_object();
    let mut seen_button_ids = BTreeSet::new();
    let mut primary_count = 0usize;
    let mut button_by_id = BTreeMap::new();
    for b in &buttons {
        if !seen_button_ids.insert(b.action_id) {
            sem_errs.push(diag(
                "axioma.studio.duplicate_action_id",
                DiagnosticCategory::Structure,
                &b.path,
                format!("duplicate actionId `{}`", b.action_id),
                "unique actionId across screen",
                &hint,
            ));
            continue;
        }
        if b.emphasis == "primary" {
            primary_count += 1;
        }
        button_by_id.insert(b.action_id, b);
    }
    if primary_count > 1 {
        sem_errs.push(diag(
            "axioma.studio.multiple_primary_actions",
            DiagnosticCategory::Structure,
            "/document/root",
            format!("found {primary_count} primary actions; at most 1 is allowed"),
            "<= 1 primary emphasis action",
            &hint,
        ));
    }

    let envelope_ids: BTreeSet<&str> = actions_map
        .into_iter()
        .flat_map(|m| m.keys().map(String::as_str))
        .collect();
    for id in seen_button_ids.difference(&envelope_ids) {
        sem_errs.push(diag(
            "axioma.studio.missing_action_spec",
            DiagnosticCategory::Structure,
            format!("/actions/{id}"),
            format!("toolbar button `{id}` has no matching entry in /actions"),
            "matching action specification",
            &hint,
        ));
    }
    for id in envelope_ids.difference(&seen_button_ids) {
        sem_errs.push(diag(
            "axioma.studio.orphaned_action_spec",
            DiagnosticCategory::Structure,
            format!("/actions/{id}"),
            format!("action specification `{id}` has no matching toolbar button"),
            "corresponding AfToolbar action",
            &hint,
        ));
    }

    for (key, proj) in proj_obj.into_iter().flat_map(|m| m.iter()) {
        if let Some(next) = proj.get("nextAction").and_then(Value::as_str)
            && !envelope_ids.contains(next)
        {
            sem_errs.push(diag(
                "axioma.studio.dangling_next_action",
                DiagnosticCategory::Structure,
                format!("/projections/{key}/nextAction"),
                format!("nextAction `{next}` does not reference a defined action"),
                "defined actionId in /actions",
                &hint,
            ));
        }
    }

    let mut validated_actions = BTreeMap::new();
    for (id, spec) in actions_map.into_iter().flat_map(|m| m.iter()) {
        let Some(b) = button_by_id.get(id.as_str()) else {
            continue;
        };
        let op_ref = spec["operationRef"].as_str().unwrap_or("");
        if b.command != op_ref {
            sem_errs.push(diag(
                "axioma.studio.operation_mismatch",
                DiagnosticCategory::UnsupportedCommand,
                format!("/actions/{id}/operationRef"),
                format!(
                    "button command `{}` does not match operationRef `{op_ref}`",
                    b.command
                ),
                b.command,
                &hint,
            ));
        }
        let spec_hp = spec["requiresHumanProof"].as_bool().unwrap_or(false);
        if b.requires_human_proof != spec_hp {
            sem_errs.push(diag(
                "axioma.studio.human_proof_mismatch",
                DiagnosticCategory::UnsupportedCommand,
                format!("/actions/{id}/requiresHumanProof"),
                "button requiresHumanProof diverges from action specification",
                spec_hp.to_string(),
                &hint,
            ));
        }
        let mut resolved_args = BTreeMap::new();
        if let Some(args_from) = spec.get("argumentsFrom").and_then(Value::as_object) {
            for (arg, ptr_val) in args_from {
                let ptr = ptr_val.as_str().unwrap_or("");
                let Some(base_val) = screen.pointer(ptr) else {
                    sem_errs.push(diag(
                        "axioma.studio.unresolved_argument_pointer",
                        DiagnosticCategory::Structure,
                        format!("/actions/{id}/argumentsFrom/{arg}"),
                        format!("pointer `{ptr}` does not resolve in screen"),
                        "resolvable RFC 6901 JSON Pointer",
                        &hint,
                    ));
                    continue;
                };
                let effective = draft_overlay.get(ptr).unwrap_or(base_val);
                if let Some(expected) = expected_draft_values.and_then(|m| m.get(ptr))
                    && effective != expected
                {
                    sem_errs.push(diag(
                        "axioma.studio.stale_draft_projection",
                        DiagnosticCategory::LossyField,
                        ptr,
                        format!(
                            "resolved argument `{arg}` is stale ({effective}), expected {expected}"
                        ),
                        expected.to_string(),
                        &hint,
                    ));
                }
                resolved_args.insert(arg.clone(), effective.clone());
            }
        }
        validated_actions.insert(
            id.clone(),
            ValidatedAction {
                action_id: id.clone(),
                operation_ref: op_ref.to_owned(),
                kind: spec["kind"].as_str().unwrap_or("").to_owned(),
                requires_human_proof: spec_hp,
                availability: spec["availability"].as_str().unwrap_or("").to_owned(),
                reason: spec
                    .get("reason")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                emphasis: b.emphasis.to_owned(),
                arguments: resolved_args,
            },
        );
    }

    let focus = screen["initialFocus"].as_str().unwrap_or("");
    if !seen_ids.contains(focus) && !envelope_ids.contains(focus) {
        sem_errs.push(diag(
            "axioma.studio.invalid_initial_focus",
            DiagnosticCategory::Structure,
            "/initialFocus",
            format!("initialFocus `{focus}` does not match any node or action id"),
            "existing node id or enabled action id",
            &hint,
        ));
    } else if let Some(act) = validated_actions.get(focus)
        && act.availability != "enabled"
    {
        sem_errs.push(diag(
            "axioma.studio.disabled_initial_focus",
            DiagnosticCategory::Structure,
            "/initialFocus",
            format!("initialFocus action `{focus}` is disabled"),
            "enabled action or focusable node id",
            &hint,
        ));
    }

    if !sem_errs.is_empty() {
        return Err(ScreenValidationError {
            failure_kind: ScreenFailureKind::Semantic,
            diagnostics: sem_errs,
            reload_required: true,
            rollback_hint: hint,
        });
    }

    Ok(ValidatedScreen {
        screen_id: screen["screenId"].as_str().unwrap_or("").to_owned(),
        context_revision: screen["contextRevision"].as_str().unwrap_or("").to_owned(),
        node_ids,
        actions: validated_actions,
        initial_focus: focus.to_owned(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn sample_owner_screen() -> Value {
        json!({
            "profile": "axioma.screen/1-draft",
            "screenId": "aifina.owner.cash",
            "routeKey": "cash",
            "contextRevision": "demo-owner-3",
            "locale": "ru-RU",
            "layout": "overview",
            "requiredFeatures": ["kpi.v1", "grid.window.v1"],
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
            "copy": { "low_point": { "title": "Forecast", "help": "Cash summary." } },
            "projections": {
                "low_point": {
                    "state": "ready",
                    "source": "cash.minimum",
                    "asOf": "2026-12-21T09:00:00Z",
                    "message": "Shortfall",
                    "values": { "amount": { "minor": "-12000000", "currency": "RUB" }, "date": "2026-12-28" },
                    "nextAction": "open_due"
                }
            },
            "actions": {
                "open_due": {
                    "operationRef": "cash.open_due",
                    "kind": "navigate",
                    "requiresHumanProof": false,
                    "availability": "enabled",
                    "argumentsFrom": { "day": "/projections/low_point/values/date" }
                }
            },
            "initialFocus": "open_due",
            "operationContext": { "snapshotId": "forecast-demo-2048" }
        })
    }

    fn sample_pickup_screen() -> Value {
        json!({
            "profile": "axioma.screen/1-draft",
            "screenId": "orders.staff.pickup",
            "routeKey": "pickup",
            "contextRevision": "demo-staff-2",
            "locale": "ru-RU",
            "layout": "task",
            "requiredFeatures": ["enum.v1", "command.receipt.v1"],
            "document": {
                "schemaVersion": "axioma.ui/v2",
                "schemaId": "orders.pickup",
                "revisionId": "cst_01J9Z8K4M2N6P8Q0R2S4T6V8W3",
                "title": "Pickup",
                "entityRef": "orders.order",
                "brandOklch": ["0.60", "0.12", "165"],
                "root": {
                    "id": "page",
                    "component": "AfPage",
                    "children": [
                        {
                            "id": "pickup_form",
                            "component": "AfForm",
                            "columns": 1,
                            "children": [{ "id": "counter", "component": "AfField", "bind": "/counter", "fieldKind": "enum", "label": "Counter", "focusOrder": 1 }]
                        },
                        {
                            "id": "tools",
                            "component": "AfToolbar",
                            "actions": [{
                                "actionId": "save_counter",
                                "label": "Save",
                                "emphasis": "primary",
                                "command": "orders.set_counter",
                                "requiresHumanProof": false
                            }]
                        }
                    ]
                }
            },
            "copy": { "counter": { "title": "Counter", "help": "Pick counter." } },
            "projections": {
                "counter": {
                    "state": "ready",
                    "source": "orders.counters",
                    "asOf": "2026-12-21T09:00:00Z",
                    "message": "Two counters",
                    "values": { "counter": 1 }
                }
            },
            "actions": {
                "save_counter": {
                    "operationRef": "orders.set_counter",
                    "kind": "command",
                    "requiresHumanProof": false,
                    "availability": "enabled",
                    "argumentsFrom": { "counter": "/projections/counter/values/counter" },
                    "operationIdPolicy": "allocateOnceOnSubmit"
                }
            },
            "initialFocus": "counter",
            "operationContext": { "targetRef": "rord_01J9Z8K4M2N6P8Q0R2S4T6V8W3", "expectedVersion": "12" }
        })
    }

    #[test]
    fn z7_all_eight_cases_distinguish_structure_from_semantics() -> Result<(), String> {
        let guard = CatalogGuard::from_schema().map_err(|e| format!("{e:?}"))?;
        let empty = BTreeMap::new();
        let owner = sample_owner_screen();
        let pickup = sample_pickup_screen();

        // Happy paths
        assert!(validate_screen_envelope(&guard, &owner, &empty, None).is_ok());
        let overlay =
            BTreeMap::from([("/projections/counter/values/counter".to_owned(), json!(2))]);
        let ok_pickup = validate_screen_envelope(&guard, &pickup, &overlay, Some(&overlay))
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(
            ok_pickup.actions["save_counter"].arguments["counter"],
            json!(2)
        );

        // 1..4 MUST be Structure
        let mut c1 = pickup.clone();
        c1["document"]["schemaVersion"] = json!("aifina.ui/v2");
        let e1 = validate_screen_envelope(&guard, &c1, &empty, None).unwrap_err();
        assert_eq!(e1.failure_kind, ScreenFailureKind::Structure);

        let mut c2 = pickup.clone();
        for k in ["revisionId", "entityRef", "brandOklch"] {
            c2["document"].as_object_mut().ok_or("obj")?.remove(k);
        }
        let e2 = validate_screen_envelope(&guard, &c2, &empty, None).unwrap_err();
        assert_eq!(e2.failure_kind, ScreenFailureKind::Structure);

        let mut c3 = pickup.clone();
        c3["document"]["root"]["children"]
            .as_array_mut()
            .ok_or("arr")?
            .push(json!({
                "id": "slot", "component": "AfWebViewSlot",
                "extensionId": "ext_01J9Z8K4M2N6P8Q0R2S4T6V8W3",
                "resourceUri": "https://example.invalid/widget", "minHeightPx": 120
            }));
        let e3 = validate_screen_envelope(&guard, &c3, &empty, None).unwrap_err();
        assert_eq!(e3.failure_kind, ScreenFailureKind::Structure);

        let mut c4 = pickup.clone();
        c4["document"]["root"]["children"][0]["children"][0]
            .as_object_mut()
            .ok_or("obj")?
            .remove("bind");
        let e4 = validate_screen_envelope(&guard, &c4, &empty, None).unwrap_err();
        assert_eq!(e4.failure_kind, ScreenFailureKind::Structure);

        // 5..8 MUST be Semantic with reload_required = true
        let mut c5 = pickup.clone();
        c5["actions"]["save_counter"]["operationRef"] = json!("orders.cancel");
        let e5 = validate_screen_envelope(&guard, &c5, &overlay, None).unwrap_err();
        assert_eq!(e5.failure_kind, ScreenFailureKind::Semantic);
        assert!(e5.reload_required);
        assert!(
            e5.diagnostics
                .iter()
                .any(|d| d.path == "/actions/save_counter/operationRef")
        );

        // 6: stale read (empty overlay when draft expects 2)
        let e6 = validate_screen_envelope(&guard, &pickup, &empty, Some(&overlay)).unwrap_err();
        assert_eq!(e6.failure_kind, ScreenFailureKind::Semantic);
        assert!(
            e6.diagnostics
                .iter()
                .any(|d| d.path == "/projections/counter/values/counter")
        );

        // 7: disabled initialFocus
        let mut c7 = owner.clone();
        c7["actions"]["open_due"]["availability"] = json!("disabled");
        c7["actions"]["open_due"]["reason"] = json!("no access");
        let e7 = validate_screen_envelope(&guard, &c7, &empty, None).unwrap_err();
        assert_eq!(e7.failure_kind, ScreenFailureKind::Semantic);
        assert!(e7.diagnostics.iter().any(|d| d.path == "/initialFocus"));

        // 8: two primary buttons
        let mut c8 = owner.clone();
        c8["document"]["root"]["children"][1]["actions"]
            .as_array_mut()
            .ok_or("arr")?
            .push(json!({
                "actionId": "export_cash", "label": "Export", "emphasis": "primary",
                "command": "cash.export", "requiresHumanProof": false
            }));
        c8["actions"]["export_cash"] = json!({
            "operationRef": "cash.export", "kind": "navigate",
            "requiresHumanProof": false, "availability": "enabled"
        });
        let e8 = validate_screen_envelope(&guard, &c8, &empty, None).unwrap_err();
        assert_eq!(e8.failure_kind, ScreenFailureKind::Semantic);
        assert!(
            e8.diagnostics
                .iter()
                .any(|d| d.code == "axioma.studio.multiple_primary_actions")
        );
        Ok(())
    }

    #[test]
    fn broken_refs_float_money_and_repeat_stability() -> Result<(), String> {
        let guard = CatalogGuard::from_schema().map_err(|e| format!("{e:?}"))?;
        let empty = BTreeMap::new();
        let mut bad = sample_owner_screen();
        bad["copy"]["ghost"] = json!({ "title": "Ghost", "help": "Missing node" });
        bad["projections"]["low_point"]["nextAction"] = json!("missing_action");
        let err = validate_screen_envelope(&guard, &bad, &empty, None).unwrap_err();
        assert_eq!(err.failure_kind, ScreenFailureKind::Semantic);
        assert!(err.diagnostics.iter().any(|d| d.path == "/copy/ghost"));
        assert!(
            err.diagnostics
                .iter()
                .any(|d| d.path == "/projections/low_point/nextAction")
        );
        // Repeat yields identical rejection.
        assert_eq!(
            validate_screen_envelope(&guard, &bad, &empty, None).unwrap_err(),
            err
        );

        let mut float_money = sample_owner_screen();
        float_money["projections"]["low_point"]["values"]["amount"]["minor"] = json!(120.5);
        let mf_err = validate_screen_envelope(&guard, &float_money, &empty, None).unwrap_err();
        assert_eq!(mf_err.failure_kind, ScreenFailureKind::Structure);
        assert!(
            mf_err
                .diagnostics
                .iter()
                .any(|d| d.code == "axioma.studio.float_money_forbidden")
        );
        Ok(())
    }
}
