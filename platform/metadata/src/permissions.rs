//! Declarative object-level and field-level security (FLS) permission specifications.

use std::collections::BTreeSet;

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

use crate::schema::validate_dotted_key;

/// Supported operations on metadata objects (catalogs, documents, registers, reports).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ObjectOperation {
    /// Read records or list views.
    Read,
    /// Create new records or drafts.
    Create,
    /// Update existing records or drafts.
    Update,
    /// Delete or mark records for deletion.
    Delete,
    /// Post a business document (generating movements/ledger legs).
    Post,
    /// Reverse or unpost a posted business document.
    Unpost,
    /// Export rows to XLSX, PDF/A, or API feeds.
    Export,
}

/// Object-level permission matrix declaring required ability keys per operation.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ObjectPermissionSpec {
    /// Dotted entity key this permission matrix governs.
    pub object_key: String,
    /// Ability key required for reading records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub read: Option<String>,
    /// Ability key required for creating records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub create: Option<String>,
    /// Ability key required for updating records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub update: Option<String>,
    /// Ability key required for deleting records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub delete: Option<String>,
    /// Ability key required for posting documents.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub post: Option<String>,
    /// Ability key required for unposting/reversing documents.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unpost: Option<String>,
    /// Ability key required for exporting data.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub export: Option<String>,
    /// Optional row-level scope attribute key (e.g. `"operational_unit_id"`, `"direction_id"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub row_scope_attr: Option<String>,
    /// Per-field security overrides (FLS).
    #[serde(default)]
    pub fields: Vec<FieldPermissionSpec>,
}

/// Field-level security (FLS) policy controlling visibility, editability, and masking.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FieldPermissionSpec {
    /// Field key (or `"<section>.<field>"` for tabular section columns).
    pub field_key: String,
    /// Whether the field is visible by default without an elevated ability.
    #[serde(default = "default_true")]
    pub visible: bool,
    /// Whether the field is editable by default without an elevated ability.
    #[serde(default = "default_true")]
    pub editable: bool,
    /// Whether values are masked when the caller lacks `read_sensitive_ability`.
    #[serde(default)]
    pub masked: bool,
    /// Ability required to see the field when `visible` is `false`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub view_ability: Option<String>,
    /// Ability required to edit the field when `editable` is `false`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub edit_ability: Option<String>,
    /// Ability required to read unmasked values when `masked` is `true`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unmask_ability: Option<String>,
}

const fn default_true() -> bool {
    true
}

impl ObjectPermissionSpec {
    /// Returns the ability key configured for `op`, if any.
    #[must_use]
    pub fn ability_for(&self, op: ObjectOperation) -> Option<&str> {
        match op {
            ObjectOperation::Read => self.read.as_deref(),
            ObjectOperation::Create => self.create.as_deref(),
            ObjectOperation::Update => self.update.as_deref(),
            ObjectOperation::Delete => self.delete.as_deref(),
            ObjectOperation::Post => self.post.as_deref(),
            ObjectOperation::Unpost => self.unpost.as_deref(),
            ObjectOperation::Export => self.export.as_deref(),
        }
    }

    /// Validates entity key format, ability keys, and uniqueness of field overrides.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_dotted_key(&self.object_key)?;
        for ability in [
            self.read.as_deref(),
            self.create.as_deref(),
            self.update.as_deref(),
            self.delete.as_deref(),
            self.post.as_deref(),
            self.unpost.as_deref(),
            self.export.as_deref(),
        ]
        .into_iter()
        .flatten()
        {
            validate_dotted_key(ability)?;
        }
        let mut seen = BTreeSet::new();
        for field in &self.fields {
            if field.field_key.trim().is_empty() || !seen.insert(field.field_key.as_str()) {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!(
                        "invalid or duplicate FLS field `{}` on `{}`",
                        field.field_key, self.object_key
                    ),
                )
                .with_status(400));
            }
            for ability in [
                field.view_ability.as_deref(),
                field.edit_ability.as_deref(),
                field.unmask_ability.as_deref(),
            ]
            .into_iter()
            .flatten()
            {
                validate_dotted_key(ability)?;
            }
        }
        Ok(())
    }

    /// Evaluates whether a field is visible given the caller's granted abilities.
    #[must_use]
    pub fn is_field_visible(&self, field_key: &str, granted: &BTreeSet<String>) -> bool {
        let Some(policy) = self.fields.iter().find(|f| f.field_key == field_key) else {
            return true;
        };
        if policy.visible {
            return true;
        }
        policy
            .view_ability
            .as_deref()
            .is_some_and(|ab| granted.contains(ab))
    }

    /// Evaluates whether a field is masked given the caller's granted abilities.
    #[must_use]
    pub fn is_field_masked(&self, field_key: &str, granted: &BTreeSet<String>) -> bool {
        let Some(policy) = self.fields.iter().find(|f| f.field_key == field_key) else {
            return false;
        };
        if !policy.masked {
            return false;
        }
        !policy
            .unmask_ability
            .as_deref()
            .is_some_and(|ab| granted.contains(ab))
    }
}
