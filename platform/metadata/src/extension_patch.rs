//! Declarative non-invasive metadata extension patches (`MetadataExtensionPatch`).
//!
//! Allows an external module to add attributes, tabular sections, register dimensions, commands,
//! and validation rules to an entity owned by another module without editing core specs.

use std::collections::BTreeSet;

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

use crate::schema::{FieldSpec, MetadataBundle, TabularSectionSpec, validate_dotted_key};

/// Declarative validation rule attached by an extension patch.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PatchValidationRule {
    /// Unique rule identifier within the owning patch.
    pub rule_id: String,
    /// Expression checked against the object record (zero-float expression syntax).
    pub expression: String,
    /// Error code returned when the expression evaluates to `false`.
    pub error_code: String,
    /// Human-readable error message.
    pub message: String,
}

/// Additive command attached to a foreign entity by an extension patch.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PatchCommandSpec {
    /// Dotted command key dispatched on the host command bus.
    pub command_key: String,
    /// Button/menu label.
    pub label: String,
    /// Optional required ability key.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub required_ability: Option<String>,
}

/// Additive extension patch targeting an existing catalog, document, or register.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MetadataExtensionPatch {
    /// Unique patch identifier (dotted key, e.g. `"acme.sales_order_ext"`).
    pub patch_id: String,
    /// Owning module namespace prefix (e.g. `"acme"`).
    pub owner_module: String,
    /// Target entity or register key owned by another module.
    pub target_entity: String,
    /// Deterministic merge priority (lower runs first).
    #[serde(default)]
    pub priority: i32,
    /// Added header/catalog fields (or register attributes).
    #[serde(default)]
    pub add_fields: Vec<FieldSpec>,
    /// Added tabular sections (valid for catalogs and documents).
    #[serde(default)]
    pub add_tabular_sections: Vec<TabularSectionSpec>,
    /// Added register dimensions (valid for accumulation/info/calculation registers).
    #[serde(default)]
    pub add_dimensions: Vec<FieldSpec>,
    /// Added commands exposed on the target object.
    #[serde(default)]
    pub add_commands: Vec<PatchCommandSpec>,
    /// Added validation rules evaluated before save/post.
    #[serde(default)]
    pub add_validation_rules: Vec<PatchValidationRule>,
}

fn patch_conflict(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.metadata.patch_conflict", detail.into()).with_status(409)
}

fn invalid(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.into()).with_status(400)
}

impl MetadataExtensionPatch {
    /// Validates patch identifiers, namespace hygiene, and absence of internal duplicates.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_dotted_key(&self.patch_id)?;
        validate_dotted_key(&self.target_entity)?;
        if self.owner_module.trim().is_empty() {
            return Err(invalid(format!(
                "extension patch `{}` requires non-empty owner_module",
                self.patch_id
            )));
        }
        let mut field_keys = BTreeSet::new();
        for f in &self.add_fields {
            if f.key.trim().is_empty() || !field_keys.insert(f.key.as_str()) {
                return Err(patch_conflict(format!(
                    "extension patch `{}` has empty or duplicate field `{}`",
                    self.patch_id, f.key
                )));
            }
        }
        let mut dim_keys = BTreeSet::new();
        for d in &self.add_dimensions {
            if d.key.trim().is_empty() || !dim_keys.insert(d.key.as_str()) {
                return Err(patch_conflict(format!(
                    "extension patch `{}` has empty or duplicate dimension `{}`",
                    self.patch_id, d.key
                )));
            }
        }
        let mut sec_keys = BTreeSet::new();
        for s in &self.add_tabular_sections {
            if s.key.trim().is_empty() || !sec_keys.insert(s.key.as_str()) {
                return Err(patch_conflict(format!(
                    "extension patch `{}` has empty or duplicate tabular section `{}`",
                    self.patch_id, s.key
                )));
            }
        }
        let mut cmd_keys = BTreeSet::new();
        for c in &self.add_commands {
            validate_dotted_key(&c.command_key)?;
            if !cmd_keys.insert(c.command_key.as_str()) {
                return Err(patch_conflict(format!(
                    "extension patch `{}` has duplicate command `{}`",
                    self.patch_id, c.command_key
                )));
            }
            if let Some(ab) = &c.required_ability {
                validate_dotted_key(ab)?;
            }
        }
        let mut rule_ids = BTreeSet::new();
        for r in &self.add_validation_rules {
            if r.rule_id.trim().is_empty()
                || r.expression.trim().is_empty()
                || !rule_ids.insert(r.rule_id.as_str())
            {
                return Err(invalid(format!(
                    "extension patch `{}` has invalid or duplicate rule `{}`",
                    self.patch_id, r.rule_id
                )));
            }
        }
        Ok(())
    }
}

/// Applies ordered [`MetadataExtensionPatch`]es to `bundle`, failing closed on name collisions
/// or missing target entities.
pub fn apply_extension_patches(
    bundle: &MetadataBundle,
    patches: &[MetadataExtensionPatch],
) -> Result<MetadataBundle, ProblemDetails> {
    let mut ordered: Vec<&MetadataExtensionPatch> = patches.iter().collect();
    ordered.sort_by(|a, b| {
        a.priority
            .cmp(&b.priority)
            .then_with(|| a.patch_id.cmp(&b.patch_id))
    });

    let mut result = bundle.clone();
    for patch in ordered {
        patch.validate()?;
        apply_single_patch(&mut result, patch)?;
    }
    result.validate()?;
    Ok(result)
}

fn push_unique_fields(
    target_entity: &str,
    patch_id: &str,
    existing: &mut Vec<FieldSpec>,
    added: &[FieldSpec],
) -> Result<(), ProblemDetails> {
    for f in added {
        if existing.iter().any(|cur| cur.key == f.key) {
            return Err(patch_conflict(format!(
                "patch `{patch_id}` conflicts with existing field `{}.{}`",
                target_entity, f.key
            )));
        }
        existing.push(f.clone());
    }
    Ok(())
}

fn push_unique_sections(
    target_entity: &str,
    patch_id: &str,
    existing: &mut Vec<TabularSectionSpec>,
    added: &[TabularSectionSpec],
) -> Result<(), ProblemDetails> {
    for s in added {
        if existing.iter().any(|cur| cur.key == s.key) {
            return Err(patch_conflict(format!(
                "patch `{patch_id}` conflicts with existing tabular section `{}.{}`",
                target_entity, s.key
            )));
        }
        existing.push(s.clone());
    }
    Ok(())
}

fn apply_single_patch(
    bundle: &mut MetadataBundle,
    patch: &MetadataExtensionPatch,
) -> Result<(), ProblemDetails> {
    if let Some(cat) = bundle
        .catalogs
        .iter_mut()
        .find(|c| c.key == patch.target_entity)
    {
        if !patch.add_dimensions.is_empty() {
            return Err(invalid(format!(
                "patch `{}` cannot add dimensions to catalog `{}`",
                patch.patch_id, patch.target_entity
            )));
        }
        push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut cat.fields,
            &patch.add_fields,
        )?;
        return push_unique_sections(
            &patch.target_entity,
            &patch.patch_id,
            &mut cat.tabular_sections,
            &patch.add_tabular_sections,
        );
    }
    if let Some(doc) = bundle
        .documents
        .iter_mut()
        .find(|d| d.key == patch.target_entity)
    {
        if !patch.add_dimensions.is_empty() {
            return Err(invalid(format!(
                "patch `{}` cannot add dimensions to document `{}`",
                patch.patch_id, patch.target_entity
            )));
        }
        push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut doc.header_fields,
            &patch.add_fields,
        )?;
        return push_unique_sections(
            &patch.target_entity,
            &patch.patch_id,
            &mut doc.tabular_sections,
            &patch.add_tabular_sections,
        );
    }
    if let Some(reg) = bundle
        .accumulation_registers
        .iter_mut()
        .find(|r| r.key == patch.target_entity)
    {
        push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.dimensions,
            &patch.add_dimensions,
        )?;
        return push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.resources,
            &patch.add_fields,
        );
    }
    if let Some(reg) = bundle
        .info_registers
        .iter_mut()
        .find(|r| r.key == patch.target_entity)
    {
        push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.dimensions,
            &patch.add_dimensions,
        )?;
        return push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.attributes,
            &patch.add_fields,
        );
    }
    if let Some(reg) = bundle
        .calculation_registers
        .iter_mut()
        .find(|r| r.key == patch.target_entity)
    {
        push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.dimensions,
            &patch.add_dimensions,
        )?;
        return push_unique_fields(
            &patch.target_entity,
            &patch.patch_id,
            &mut reg.resources,
            &patch.add_fields,
        );
    }
    Err(patch_conflict(format!(
        "extension patch `{}` targets unknown entity `{}`",
        patch.patch_id, patch.target_entity
    )))
}
