//! Pure renderer-independent Managed Forms 2.0 (`axioma.ui/v2`) AST and deterministic JCS emitter.

use std::collections::BTreeSet;

use erp_sdk_core::{ProblemDetails, canonicalize_jcs_bytes, jcs_sha256_hex, validate_slot_id};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Strict UI field widget kinds supported by Managed Forms 2.0 renderers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UiFieldKind {
    /// Text input.
    Text,
    /// Exact minor-unit money input with currency.
    Money,
    /// Fixed-scale quantity input.
    Qty,
    /// Calendar date picker (`YYYY-MM-DD`).
    Date,
    /// Boolean toggle/checkbox.
    Bool,
    /// Closed enum selector.
    Enum,
    /// Catalog/document reference picker.
    Reference,
    /// Exact integer number input.
    Number,
}

/// Visual emphasis of a toolbar action button.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UiActionEmphasis {
    /// Primary commit action (e.g. Post, Save).
    Primary,
    /// Standard action (e.g. Print, Export).
    Secondary,
    /// Destructive/reversal action (e.g. Reverse, Reject).
    Danger,
}

/// Declarative toolbar action bound to a command key.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiActionSpec {
    /// Unique action identifier within its toolbar.
    pub action_id: String,
    /// Button label.
    pub label: String,
    /// Dispatched command key.
    pub command: String,
    /// Button emphasis style.
    pub emphasis: UiActionEmphasis,
    /// Optional ability required to enable/show the button.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required_ability: Option<String>,
}

/// Column definition inside a [`UiNode::DataGrid`] or [`UiNode::TabularPart`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiGridColumn {
    /// Stable column key matching query or row binding.
    pub key: String,
    /// Column header title.
    pub title: String,
    /// Renderer widget kind.
    pub kind: UiFieldKind,
    /// Whether interactive sorting is enabled.
    pub sortable: bool,
}

/// Typed AST node inside a Managed Forms 2.0 (`axioma.ui/v2`) document.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "component", rename_all = "camelCase")]
pub enum UiNode {
    /// Grouped section container.
    Section {
        /// Unique node ID.
        id: String,
        /// Section header title.
        title: String,
        /// Child nodes.
        children: Vec<UiNode>,
    },
    /// Bound data entry field.
    Field {
        /// Unique node ID.
        id: String,
        /// JSON Pointer binding starting with `/`.
        bind: String,
        /// Field widget kind.
        field_kind: UiFieldKind,
        /// Field label.
        label: String,
        /// Whether input is mandatory.
        required: bool,
        /// Whether field is read-only by default.
        readonly: bool,
        /// Optional CEL expression governing visibility.
        #[serde(skip_serializing_if = "Option::is_none")]
        visible_if: Option<String>,
        /// Optional CEL expression governing read-only state.
        #[serde(skip_serializing_if = "Option::is_none")]
        readonly_if: Option<String>,
        /// Optional catalog reference entity key for `UiFieldKind::Reference`.
        #[serde(skip_serializing_if = "Option::is_none")]
        reference_catalog: Option<String>,
    },
    /// Server-paged analytical/list grid.
    DataGrid {
        /// Unique node ID.
        id: String,
        /// Semantic query key backing this grid.
        query_ref: String,
        /// Grid columns.
        columns: Vec<UiGridColumn>,
    },
    /// Editable nested document/catalog tabular part.
    TabularPart {
        /// Unique node ID.
        id: String,
        /// JSON Pointer binding to the row array (e.g. `"/lines"`).
        bind: String,
        /// Section title.
        title: String,
        /// Row column definitions.
        columns: Vec<UiGridColumn>,
        /// Allow adding new rows.
        allow_add: bool,
        /// Allow removing rows.
        allow_remove: bool,
        /// Optional footer total binding keys.
        footer_totals: Vec<String>,
    },
    /// Command toolbar strip.
    Toolbar {
        /// Unique node ID.
        id: String,
        /// Actions rendered in order.
        actions: Vec<UiActionSpec>,
    },
    /// Status badge bound to a document/entity field.
    Badge {
        /// Unique node ID.
        id: String,
        /// JSON Pointer binding starting with `/`.
        bind: String,
        /// Human label prefix.
        label: String,
    },
    /// Approval workflow banner referencing a registered approval route.
    ApprovalBanner {
        /// Unique node ID.
        id: String,
        /// Approval route key.
        route_key: String,
        /// Banner heading.
        title: String,
    },
    /// Named extension point where modules may inject UI fragments.
    SlotPlaceholder {
        /// Unique node ID.
        id: String,
        /// Validated slot identifier.
        slot: String,
    },
}

/// Complete typed Managed Forms 2.0 document emitting canonical `axioma.ui/v2` JSON.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiFormDocument {
    /// Stable schema identifier (e.g. `"procurement.goods_receipt.form"`).
    pub schema_id: String,
    /// Target metadata entity key (e.g. `"procurement.goods_receipt"`).
    pub entity_ref: String,
    /// Form title.
    pub title: String,
    /// Declared named extension slots.
    pub named_slots: Vec<String>,
    /// Top-level AST nodes.
    pub nodes: Vec<UiNode>,
}

fn invalid(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.into()).with_status(400)
}

fn validate_binding(node_id: &str, bind: &str) -> Result<(), ProblemDetails> {
    if !bind.starts_with('/') || bind.len() < 2 {
        return Err(invalid(format!(
            "form node `{node_id}` binding `{bind}` must be a JSON Pointer starting with '/'"
        )));
    }
    Ok(())
}

fn validate_node_tree(
    node: &UiNode,
    seen_ids: &mut BTreeSet<String>,
    declared_slots: &BTreeSet<&str>,
) -> Result<(), ProblemDetails> {
    let id = match node {
        UiNode::Section { id, children, .. } => {
            if !seen_ids.insert(id.clone()) {
                return Err(invalid(format!("duplicate form node id `{id}`")));
            }
            for child in children {
                validate_node_tree(child, seen_ids, declared_slots)?;
            }
            return Ok(());
        }
        UiNode::Field { id, bind, .. } => {
            validate_binding(id, bind)?;
            id
        }
        UiNode::DataGrid {
            id,
            query_ref,
            columns,
        } => {
            if query_ref.trim().is_empty() || columns.is_empty() {
                return Err(invalid(format!(
                    "data grid `{id}` requires a query_ref and at least one column"
                )));
            }
            id
        }
        UiNode::TabularPart {
            id, bind, columns, ..
        } => {
            validate_binding(id, bind)?;
            if columns.is_empty() {
                return Err(invalid(format!(
                    "tabular part `{id}` requires at least one column"
                )));
            }
            id
        }
        UiNode::Toolbar { id, actions } => {
            if actions.is_empty() {
                return Err(invalid(format!(
                    "toolbar `{id}` requires at least one action"
                )));
            }
            let mut action_ids = BTreeSet::new();
            for action in actions {
                if action.action_id.trim().is_empty()
                    || action.command.trim().is_empty()
                    || !action_ids.insert(action.action_id.as_str())
                {
                    return Err(invalid(format!(
                        "toolbar `{id}` contains invalid or duplicate action `{}`",
                        action.action_id
                    )));
                }
            }
            id
        }
        UiNode::Badge { id, bind, .. } => {
            validate_binding(id, bind)?;
            id
        }
        UiNode::ApprovalBanner { id, route_key, .. } => {
            if route_key.trim().is_empty() {
                return Err(invalid(format!(
                    "approval banner `{id}` requires a non-empty route_key"
                )));
            }
            id
        }
        UiNode::SlotPlaceholder { id, slot } => {
            validate_slot_id(slot).map_err(|e| invalid(e.detail))?;
            if !declared_slots.contains(slot.as_str()) {
                return Err(invalid(format!(
                    "slot placeholder `{id}` references undeclared slot `{slot}`"
                )));
            }
            id
        }
    };
    if id.trim().is_empty() || !seen_ids.insert(id.clone()) {
        return Err(invalid(format!(
            "form node id `{id}` is empty or duplicated"
        )));
    }
    Ok(())
}

impl UiFormDocument {
    /// Validates structural invariants, unique IDs, bindings, and slot identifiers.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        if self.schema_id.trim().is_empty() || self.entity_ref.trim().is_empty() {
            return Err(invalid("form schema_id and entity_ref must be non-empty"));
        }
        let mut declared_slots = BTreeSet::new();
        for slot in &self.named_slots {
            validate_slot_id(slot).map_err(|e| invalid(e.detail))?;
            if !declared_slots.insert(slot.as_str()) {
                return Err(invalid(format!("duplicate named slot `{slot}`")));
            }
        }
        let mut seen_ids = BTreeSet::new();
        for node in &self.nodes {
            validate_node_tree(node, &mut seen_ids, &declared_slots)?;
        }
        Ok(())
    }

    /// Emits a validated `axioma.ui/v2` JSON value compatible with Studio's closed 12-component
    /// `ui-schema-v2.schema.json` contract and thin renderers.
    pub fn to_ui_schema_v2_value(&self) -> Result<Value, ProblemDetails> {
        self.validate()?;
        let mut children: Vec<Value> = Vec::new();
        for node in &self.nodes {
            if let Some(mapped) = node_to_v2_json(node) {
                children.push(mapped);
            }
        }
        // Studio `AfPageNode.children` requires at least 1 item.
        if children.is_empty() {
            children.push(json!({
                "id": "sec_empty",
                "component": "AfSection",
                "title": self.title,
                "children": [{
                    "id": "kpi_placeholder",
                    "component": "AfKpi",
                    "label": self.title,
                    "metricKey": "status",
                }],
            }));
        }
        // Wrap bare top-level AfField nodes into an AfForm so AfPage only receives valid children.
        let mut normalized: Vec<Value> = Vec::new();
        let mut bare_fields: Vec<Value> = Vec::new();
        for item in children {
            if item.get("component").and_then(Value::as_str) == Some("AfField") {
                bare_fields.push(item);
            } else {
                if !bare_fields.is_empty() {
                    normalized.push(json!({
                        "id": format!("form_auto_{}", normalized.len()),
                        "component": "AfForm",
                        "columns": 2,
                        "children": std::mem::take(&mut bare_fields),
                    }));
                }
                normalized.push(item);
            }
        }
        if !bare_fields.is_empty() {
            normalized.push(json!({
                "id": format!("form_auto_{}", normalized.len()),
                "component": "AfForm",
                "columns": 2,
                "children": bare_fields,
            }));
        }
        Ok(json!({
            "schemaVersion": "axioma.ui/v2",
            "schemaId": self.schema_id,
            "revisionId": "cst_01J9Z8Y7X6W5V4T3S2R1Q0P9N8",
            "entityRef": self.entity_ref,
            "title": self.title,
            "brandOklch": ["0.62", "0.18", "250"],
            "namedSlots": self.named_slots,
            "root": {
                "id": "page_root",
                "component": "AfPage",
                "children": normalized,
            }
        }))
    }

    /// Emits canonical RFC 8785 JCS bytes for this form document.
    pub fn to_canonical_jcs_bytes(&self) -> Result<Vec<u8>, ProblemDetails> {
        let value = self.to_ui_schema_v2_value()?;
        canonicalize_jcs_bytes(&value)
            .map_err(|e| invalid(format!("failed to canonicalize form schema: {e}")))
    }

    /// Computes deterministic SHA-256 hex digest over the canonical JCS form bytes.
    pub fn canonical_sha256_hex(&self) -> Result<String, ProblemDetails> {
        let value = self.to_ui_schema_v2_value()?;
        jcs_sha256_hex(&value).map_err(|e| invalid(format!("failed to hash form schema: {e}")))
    }
}

fn v2_field_kind(kind: UiFieldKind) -> &'static str {
    match kind {
        UiFieldKind::Text | UiFieldKind::Number => "text",
        UiFieldKind::Money => "money",
        UiFieldKind::Qty => "qty_micro",
        UiFieldKind::Date => "date",
        UiFieldKind::Bool => "bool",
        UiFieldKind::Enum => "enum",
        UiFieldKind::Reference => "ref",
    }
}

fn v2_column_kind(kind: UiFieldKind) -> &'static str {
    match kind {
        UiFieldKind::Text | UiFieldKind::Number | UiFieldKind::Bool | UiFieldKind::Enum => "text",
        UiFieldKind::Money => "money",
        UiFieldKind::Qty => "qty_micro",
        UiFieldKind::Date => "date",
        UiFieldKind::Reference => "ref",
    }
}

fn v2_emphasis(emphasis: UiActionEmphasis) -> &'static str {
    match emphasis {
        UiActionEmphasis::Primary => "primary",
        UiActionEmphasis::Secondary => "secondary",
        UiActionEmphasis::Danger => "destructive",
    }
}

fn sanitize_node_id(raw: &str) -> String {
    let mut out: String = raw
        .chars()
        .map(|c| {
            if c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    if out.len() < 2 {
        out.push_str("_n");
    }
    if !out.starts_with(|c: char| c.is_ascii_lowercase()) {
        out.insert(0, 'n');
    }
    out.truncate(64);
    out
}

fn sanitize_command_name(raw: &str) -> String {
    let parts: Vec<&str> = raw.split('.').collect();
    if parts.len() == 2 {
        return raw.to_owned();
    }
    if parts.len() > 2 {
        return format!("{}.{}", parts[0], parts[1..].join("_"));
    }
    format!("cmd.{raw}")
}

fn node_to_v2_json(node: &UiNode) -> Option<Value> {
    match node {
        UiNode::Section {
            id,
            title,
            children,
        } => {
            let mapped: Vec<Value> = children.iter().filter_map(node_to_v2_json).collect();
            if mapped.is_empty() {
                return None;
            }
            Some(json!({
                "id": sanitize_node_id(id),
                "component": "AfSection",
                "title": title,
                "children": mapped,
            }))
        }
        UiNode::Field {
            id,
            bind,
            field_kind,
            label,
            required: _,
            readonly: _,
            visible_if,
            readonly_if,
            reference_catalog,
        } => {
            let mut obj = json!({
                "id": sanitize_node_id(id),
                "component": "AfField",
                "bind": bind,
                "fieldKind": v2_field_kind(*field_kind),
                "label": label,
            });
            if let Some(expr) = visible_if {
                obj["visibleIf"] = json!(expr);
            }
            if let Some(expr) = readonly_if {
                obj["readonlyIf"] = json!(expr);
            }
            if let Some(cat) = reference_catalog {
                obj["refEntity"] = json!(cat);
            }
            Some(obj)
        }
        UiNode::DataGrid {
            id,
            query_ref,
            columns,
        } => Some(json!({
            "id": sanitize_node_id(id),
            "component": "AfDataGrid",
            "queryRef": query_ref,
            "columns": columns.iter().map(|c| json!({
                "key": sanitize_node_id(&c.key),
                "title": c.title,
                "kind": v2_column_kind(c.kind),
            })).collect::<Vec<_>>(),
        })),
        UiNode::TabularPart {
            id,
            bind,
            title: _,
            columns,
            allow_add: _,
            allow_remove: _,
            footer_totals: _,
        } => Some(json!({
            "id": sanitize_node_id(id),
            "component": "AfDataGrid",
            "queryRef": format!("tabular.{}", bind.trim_start_matches('/').replace('/', ".")),
            "columns": columns.iter().map(|c| json!({
                "key": sanitize_node_id(&c.key),
                "title": c.title,
                "kind": v2_column_kind(c.kind),
                "editable": true,
            })).collect::<Vec<_>>(),
        })),
        UiNode::Toolbar { id, actions } => Some(json!({
            "id": sanitize_node_id(id),
            "component": "AfToolbar",
            "actions": actions.iter().map(|a| json!({
                "actionId": sanitize_node_id(&a.action_id),
                "label": a.label,
                "emphasis": v2_emphasis(a.emphasis),
                "command": sanitize_command_name(&a.command),
            })).collect::<Vec<_>>(),
        })),
        UiNode::Badge { id, bind, label } => Some(json!({
            "id": sanitize_node_id(id),
            "component": "AfKpi",
            "label": label,
            "metricKey": sanitize_node_id(bind.trim_start_matches('/')),
        })),
        UiNode::ApprovalBanner {
            id,
            route_key,
            title,
        } => Some(json!({
            "id": sanitize_node_id(id),
            "component": "AfKpi",
            "label": title,
            "metricKey": format!("approval.{}", sanitize_node_id(route_key)),
        })),
        UiNode::SlotPlaceholder { id: _, slot: _ } => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn emits_canonical_ui_schema_v2_and_rejects_bad_bindings()
    -> Result<(), Box<dyn std::error::Error>> {
        let doc = UiFormDocument {
            schema_id: "trade.receipt.form".to_owned(),
            entity_ref: "trade.receipt".to_owned(),
            title: "Goods Receipt".to_owned(),
            named_slots: vec!["doc.sales_invoice.header.right".to_owned()],
            nodes: vec![
                UiNode::Toolbar {
                    id: "tb_main".to_owned(),
                    actions: vec![UiActionSpec {
                        action_id: "post".to_owned(),
                        label: "Post".to_owned(),
                        command: "trade.receipt.post".to_owned(),
                        emphasis: UiActionEmphasis::Primary,
                        required_ability: Some("doc.primary.commit".to_owned()),
                    }],
                },
                UiNode::Field {
                    id: "f_total".to_owned(),
                    bind: "/total".to_owned(),
                    field_kind: UiFieldKind::Money,
                    label: "Total".to_owned(),
                    required: true,
                    readonly: true,
                    visible_if: None,
                    readonly_if: None,
                    reference_catalog: None,
                },
                UiNode::SlotPlaceholder {
                    id: "s_ext".to_owned(),
                    slot: "doc.sales_invoice.header.right".to_owned(),
                },
            ],
        };

        let val = doc.to_ui_schema_v2_value()?;
        assert_eq!(val["schemaVersion"], "axioma.ui/v2");
        assert_eq!(doc.canonical_sha256_hex()?.len(), 64);

        let bad_bind = UiFormDocument {
            schema_id: "bad".to_owned(),
            entity_ref: "bad.entity".to_owned(),
            title: "Bad".to_owned(),
            named_slots: vec![],
            nodes: vec![UiNode::Field {
                id: "f1".to_owned(),
                bind: "missing_slash".to_owned(),
                field_kind: UiFieldKind::Text,
                label: "Bad".to_owned(),
                required: false,
                readonly: false,
                visible_if: None,
                readonly_if: None,
                reference_catalog: None,
            }],
        };
        assert!(bad_bind.validate().is_err());
        Ok(())
    }
}
