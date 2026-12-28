//! Compiler transforming [`MetadataBundle`], [`MetadataExtensionPatch`], list specs, and
//! [`ReportSpec`] definitions into validated `axioma.ui/v2` schemas within the cognitive budget.

use erp_sdk_core::ProblemDetails;
use erp_sdk_metadata::{
    CatalogSpec, DocumentSpec, FieldSpec, FieldType, MetadataBundle, MetadataExtensionPatch,
    ReportSpec, UiActionEmphasis, UiActionSpec, UiFieldKind, UiFormDocument, UiGridColumn, UiNode,
    apply_extension_patches,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Maximum section count enforced by Studio cognitive budget.
pub const MAX_STUDIO_SECTIONS: usize = 9;
/// Maximum control count enforced by Studio cognitive budget.
pub const MAX_STUDIO_CONTROLS: usize = 128;

/// Dynamic list view specification compiled into an `AfDataGrid` + `AfFilterBar` schema.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ListViewSpec {
    /// Target metadata entity key.
    pub entity_key: String,
    /// List title.
    pub title: String,
    /// Semantic query backing this list view.
    pub query_ref: String,
    /// Displayed columns in order.
    pub columns: Vec<UiGridColumn>,
    /// Enable tree rendering for hierarchical catalogs.
    #[serde(default)]
    pub tree_mode: bool,
    /// Optional bulk toolbar actions.
    #[serde(default)]
    pub bulk_actions: Vec<UiActionSpec>,
}

/// Result of compiling metadata objects into Studio `axioma.ui/v2` schemas.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompiledUiArtifact {
    /// Schema identifier.
    pub schema_id: String,
    /// Target metadata entity key.
    pub entity_key: String,
    /// Validated `axioma.ui/v2` JSON document.
    pub schema: Value,
    /// Section count verified against [`MAX_STUDIO_SECTIONS`].
    pub section_count: usize,
    /// Control count verified against [`MAX_STUDIO_CONTROLS`].
    pub control_count: usize,
}

fn field_type_to_ui_kind(ft: &FieldType) -> UiFieldKind {
    match ft {
        FieldType::Money => UiFieldKind::Money,
        FieldType::QtyMicro | FieldType::QtyScaled11 => UiFieldKind::Qty,
        FieldType::BusinessDate | FieldType::TimestampMs => UiFieldKind::Date,
        FieldType::Bool => UiFieldKind::Bool,
        FieldType::Enum { .. } => UiFieldKind::Enum,
        FieldType::Reference { .. } => UiFieldKind::Reference,
        FieldType::Int64 => UiFieldKind::Number,
        FieldType::Text { .. } | FieldType::JsonObject => UiFieldKind::Text,
    }
}

fn field_to_node(prefix: &str, f: &FieldSpec) -> UiNode {
    UiNode::Field {
        id: format!("{prefix}_{}", f.key),
        bind: format!("/{}", f.key),
        field_kind: field_type_to_ui_kind(&f.field_type),
        label: f.label.clone(),
        required: f.required,
        readonly: f.readonly,
        visible_if: None,
        readonly_if: None,
        reference_catalog: match &f.field_type {
            FieldType::Reference { target_entity } => Some(target_entity.clone()),
            _ => None,
        },
    }
}

fn count_budget(node: &Value, sections: &mut usize, controls: &mut usize) {
    let comp = node.get("component").and_then(Value::as_str);
    if comp == Some("AfSection") {
        *sections += 1;
    } else if comp != Some("AfPage") && comp.is_some() {
        *controls += 1;
    }
    if let Some(children) = node.get("children").and_then(Value::as_array) {
        for ch in children {
            count_budget(ch, sections, controls);
        }
    }
}

fn enforce_budget(schema: &Value, schema_id: &str) -> Result<(usize, usize), ProblemDetails> {
    let mut sections = 0usize;
    let mut controls = 0usize;
    if let Some(root) = schema.get("root") {
        count_budget(root, &mut sections, &mut controls);
    }
    if sections > MAX_STUDIO_SECTIONS || controls > MAX_STUDIO_CONTROLS {
        return Err(ProblemDetails::from_code(
            "axioma.studio.budget_exceeded",
            format!(
                "UI schema `{schema_id}` exceeds cognitive budget: {sections}/{MAX_STUDIO_SECTIONS} sections, {controls}/{MAX_STUDIO_CONTROLS} controls"
            ),
        )
        .with_status(422));
    }
    Ok((sections, controls))
}

/// Compiles a catalog metadata specification into an editable `axioma.ui/v2` item form.
pub fn compile_catalog_form(cat: &CatalogSpec) -> Result<CompiledUiArtifact, ProblemDetails> {
    let schema_id = format!("{}.form", cat.key);
    let mut fields: Vec<UiNode> = cat.fields.iter().map(|f| field_to_node("f", f)).collect();
    if fields.is_empty() {
        fields.push(UiNode::Field {
            id: "f_label".to_owned(),
            bind: "/label".to_owned(),
            field_kind: UiFieldKind::Text,
            label: "Name".to_owned(),
            required: true,
            readonly: false,
            visible_if: None,
            readonly_if: None,
            reference_catalog: None,
        });
    }
    let mut nodes = vec![
        UiNode::Toolbar {
            id: "tb_main".to_owned(),
            actions: vec![UiActionSpec {
                action_id: "save".to_owned(),
                label: "Save".to_owned(),
                command: format!("{}.save", cat.key),
                emphasis: UiActionEmphasis::Primary,
                required_ability: None,
            }],
        },
        UiNode::Section {
            id: "sec_main".to_owned(),
            title: cat.label.clone(),
            children: fields,
        },
    ];
    for sec in &cat.tabular_sections {
        nodes.push(UiNode::TabularPart {
            id: format!("tp_{}", sec.key),
            bind: format!("/{}", sec.key),
            title: sec.label.clone(),
            columns: sec
                .fields
                .iter()
                .map(|f| UiGridColumn {
                    key: f.key.clone(),
                    title: f.label.clone(),
                    kind: field_type_to_ui_kind(&f.field_type),
                    sortable: false,
                })
                .collect(),
            allow_add: true,
            allow_remove: true,
            footer_totals: vec![],
        });
    }
    let doc = UiFormDocument {
        schema_id: schema_id.clone(),
        entity_ref: cat.key.clone(),
        title: cat.label.clone(),
        named_slots: vec!["doc.common.extra_attributes".to_owned()],
        nodes,
    };
    let schema = doc.to_ui_schema_v2_value()?;
    let (section_count, control_count) = enforce_budget(&schema, &schema_id)?;
    Ok(CompiledUiArtifact {
        schema_id,
        entity_key: cat.key.clone(),
        schema,
        section_count,
        control_count,
    })
}

/// Compiles a document metadata specification into an editable `axioma.ui/v2` document form.
pub fn compile_document_form(
    doc_spec: &DocumentSpec,
) -> Result<CompiledUiArtifact, ProblemDetails> {
    let schema_id = format!("{}.form", doc_spec.key);
    let mut header_nodes: Vec<UiNode> = doc_spec
        .header_fields
        .iter()
        .map(|f| field_to_node("h", f))
        .collect();
    if header_nodes.is_empty() {
        header_nodes.push(UiNode::Field {
            id: "h_doc_number".to_owned(),
            bind: "/doc_number".to_owned(),
            field_kind: UiFieldKind::Text,
            label: "Number".to_owned(),
            required: false,
            readonly: true,
            visible_if: None,
            readonly_if: None,
            reference_catalog: None,
        });
    }
    let mut actions = vec![UiActionSpec {
        action_id: "save".to_owned(),
        label: "Save".to_owned(),
        command: format!("{}.save", doc_spec.key),
        emphasis: UiActionEmphasis::Secondary,
        required_ability: None,
    }];
    if doc_spec.posts_to_ledger || !doc_spec.target_registers.is_empty() {
        actions.push(UiActionSpec {
            action_id: "post".to_owned(),
            label: "Post".to_owned(),
            command: format!("{}.post", doc_spec.key),
            emphasis: UiActionEmphasis::Primary,
            required_ability: None,
        });
    }
    let mut nodes = vec![
        UiNode::Toolbar {
            id: "tb_doc".to_owned(),
            actions,
        },
        UiNode::Section {
            id: "sec_header".to_owned(),
            title: doc_spec.label.clone(),
            children: header_nodes,
        },
    ];
    for sec in &doc_spec.tabular_sections {
        nodes.push(UiNode::TabularPart {
            id: format!("tp_{}", sec.key),
            bind: format!("/{}", sec.key),
            title: sec.label.clone(),
            columns: sec
                .fields
                .iter()
                .map(|f| UiGridColumn {
                    key: f.key.clone(),
                    title: f.label.clone(),
                    kind: field_type_to_ui_kind(&f.field_type),
                    sortable: false,
                })
                .collect(),
            allow_add: true,
            allow_remove: true,
            footer_totals: vec![],
        });
    }
    let doc = UiFormDocument {
        schema_id: schema_id.clone(),
        entity_ref: doc_spec.key.clone(),
        title: doc_spec.label.clone(),
        named_slots: vec!["doc.common.extra_attributes".to_owned()],
        nodes,
    };
    let schema = doc.to_ui_schema_v2_value()?;
    let (section_count, control_count) = enforce_budget(&schema, &schema_id)?;
    Ok(CompiledUiArtifact {
        schema_id,
        entity_key: doc_spec.key.clone(),
        schema,
        section_count,
        control_count,
    })
}

/// Compiles a dynamic list specification into an `axioma.ui/v2` list view.
pub fn compile_list_view(spec: &ListViewSpec) -> Result<CompiledUiArtifact, ProblemDetails> {
    let schema_id = format!("{}.list", spec.entity_key);
    let cols: Vec<Value> = spec
        .columns
        .iter()
        .map(|c| {
            json!({
                "key": c.key,
                "title": c.title,
                "kind": match c.kind {
                    UiFieldKind::Money => "money",
                    UiFieldKind::Qty => "qty_micro",
                    UiFieldKind::Date => "date",
                    UiFieldKind::Reference => "ref",
                    _ => "text",
                },
            })
        })
        .collect();
    let mut children = vec![json!({
        "id": "grid_main",
        "component": "AfDataGrid",
        "queryRef": spec.query_ref,
        "treeMode": spec.tree_mode,
        "columns": cols,
    })];
    if !spec.bulk_actions.is_empty() {
        children.insert(
            0,
            json!({
                "id": "tb_list",
                "component": "AfToolbar",
                "actions": spec.bulk_actions.iter().map(|a| json!({
                    "actionId": a.action_id,
                    "label": a.label,
                    "emphasis": match a.emphasis {
                        UiActionEmphasis::Primary => "primary",
                        UiActionEmphasis::Secondary => "secondary",
                        UiActionEmphasis::Danger => "destructive",
                    },
                    "command": a.command,
                })).collect::<Vec<_>>(),
            }),
        );
    }
    let schema = json!({
        "schemaVersion": "axioma.ui/v2",
        "schemaId": schema_id,
        "revisionId": "cst_01J9Z8Y7X6W5V4T3S2R1Q0P9N8",
        "entityRef": spec.entity_key,
        "title": spec.title,
        "brandOklch": ["0.62", "0.18", "250"],
        "root": {
            "id": "page_root",
            "component": "AfPage",
            "children": children,
        }
    });
    let (section_count, control_count) = enforce_budget(&schema, &schema_id)?;
    Ok(CompiledUiArtifact {
        schema_id,
        entity_key: spec.entity_key.clone(),
        schema,
        section_count,
        control_count,
    })
}

/// Compiles an analytical [`ReportSpec`] into an `axioma.ui/v2` report view.
pub fn compile_report_view(report: &ReportSpec) -> Result<CompiledUiArtifact, ProblemDetails> {
    let schema_id = format!("{}.report", report.key);
    let schema = json!({
        "schemaVersion": "axioma.ui/v2",
        "schemaId": schema_id,
        "revisionId": "cst_01J9Z8Y7X6W5V4T3S2R1Q0P9N8",
        "entityRef": report.source_key,
        "title": report.title,
        "brandOklch": ["0.62", "0.18", "250"],
        "root": {
            "id": "page_root",
            "component": "AfPage",
            "children": [{
                "id": "rep_main",
                "component": "AfReportSkd",
                "reportCode": report.key,
                "enableDrillDown": true,
                "exportFormats": ["xlsx_streaming", "pdf_a2u"],
            }],
        }
    });
    let (section_count, control_count) = enforce_budget(&schema, &schema_id)?;
    Ok(CompiledUiArtifact {
        schema_id,
        entity_key: report.key.clone(),
        schema,
        section_count,
        control_count,
    })
}

/// Applies all [`MetadataExtensionPatch`]es and compiles item/document forms and report views.
pub fn compile_bundle_ui(
    bundle: &MetadataBundle,
    patches: &[MetadataExtensionPatch],
    reports: &[ReportSpec],
) -> Result<Vec<CompiledUiArtifact>, ProblemDetails> {
    let patched = apply_extension_patches(bundle, patches)?;
    let mut out = Vec::new();
    for cat in &patched.catalogs {
        out.push(compile_catalog_form(cat)?);
    }
    for doc in &patched.documents {
        out.push(compile_document_form(doc)?);
    }
    for rep in reports {
        out.push(compile_report_view(rep)?);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use erp_sdk_core::AccessRequirement;
    use erp_sdk_metadata::CatalogHierarchyMode;

    #[test]
    fn compiles_patched_bundle_within_studio_budget() -> Result<(), Box<dyn std::error::Error>> {
        let bundle = MetadataBundle {
            catalogs: vec![CatalogSpec {
                key: "trade.item".to_owned(),
                label: "Item".to_owned(),
                hierarchical: false,
                hierarchy_mode: CatalogHierarchyMode::None,
                owner_catalog: None,
                code_length: 12,
                fields: vec![FieldSpec {
                    key: "title".to_owned(),
                    label: "Title".to_owned(),
                    field_type: FieldType::Text { max_len: 100 },
                    required: true,
                    indexed: true,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                tabular_sections: vec![],
                numbering: None,
                access: AccessRequirement::authenticated(),
            }],
            ..MetadataBundle::default()
        };
        let patch = MetadataExtensionPatch {
            patch_id: "acme.item_ext".to_owned(),
            owner_module: "acme".to_owned(),
            target_entity: "trade.item".to_owned(),
            priority: 10,
            add_fields: vec![FieldSpec {
                key: "sku_alias".to_owned(),
                label: "SKU Alias".to_owned(),
                field_type: FieldType::Text { max_len: 40 },
                required: false,
                indexed: false,
                unique: false,
                readonly: false,
                sensitive: false,
            }],
            ..MetadataExtensionPatch::default()
        };

        let compiled = compile_bundle_ui(&bundle, &[patch], &[])?;
        assert_eq!(compiled.len(), 1);
        assert!(compiled[0].section_count <= MAX_STUDIO_SECTIONS);
        assert!(compiled[0].control_count <= MAX_STUDIO_CONTROLS);
        let serialized = serde_json::to_string(&compiled[0].schema)?;
        assert!(serialized.contains("sku_alias"));
        assert!(serialized.contains("axioma.ui/v2"));

        let schema_json: Value =
            serde_json::from_str(include_str!("../../schemas/ui-schema-v2.schema.json"))?;
        let validator = jsonschema::validator_for(&schema_json)?;
        validator
            .validate(&compiled[0].schema)
            .map_err(|e| format!("ui-schema-v2 validation failed: {e}"))?;
        Ok(())
    }
}
