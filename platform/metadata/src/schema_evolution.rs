//! Safe schema evolution diffing and migration planning between [`MetadataBundle`] versions.

use std::collections::BTreeMap;

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

use crate::schema::{
    AccumulationRegisterSpec, CalculationRegisterSpec, CatalogSpec, DocumentSpec, FieldSpec,
    FieldType, InfoRegisterSpec, MetadataBundle, TabularSectionSpec,
};

/// Kind of metadata entity participating in a schema diff.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiffEntityKind {
    /// Master-data catalog.
    Catalog,
    /// Business document.
    Document,
    /// Accumulation register.
    AccumulationRegister,
    /// Information register.
    InfoRegister,
    /// Calculation register.
    CalculationRegister,
}

/// Atomic change detected when comparing two versions of a [`MetadataBundle`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "change", rename_all = "snake_case")]
pub enum SchemaChange {
    /// New entity added (safe, additive).
    AddEntity {
        /// Entity category.
        kind: DiffEntityKind,
        /// Dotted entity key.
        entity_key: String,
    },
    /// Entity removed (destructive — requires explicit migration opt-in).
    DropEntity {
        /// Entity category.
        kind: DiffEntityKind,
        /// Dotted entity key.
        entity_key: String,
    },
    /// New field/dimension/resource added to an existing entity or tabular section.
    AddField {
        /// Entity key (or `"<entity>.<section>"`).
        owner: String,
        /// Added field descriptor.
        field: FieldSpec,
    },
    /// Existing field removed (destructive).
    DropField {
        /// Entity key (or `"<entity>.<section>"`).
        owner: String,
        /// Removed field key.
        field_key: String,
    },
    /// Field type widened compatibly (e.g. `Text { max_len: 64 } -> Text { max_len: 128 }`).
    WidenField {
        /// Entity key.
        owner: String,
        /// Field key.
        field_key: String,
        /// Previous type.
        from: FieldType,
        /// New wider type.
        to: FieldType,
    },
    /// Incompatible field type change (destructive).
    IncompatibleFieldType {
        /// Entity key.
        owner: String,
        /// Field key.
        field_key: String,
        /// Previous type.
        from: FieldType,
        /// New type.
        to: FieldType,
    },
    /// Existing nullable field made required (potentially destructive on existing rows).
    RequireField {
        /// Entity key.
        owner: String,
        /// Field key.
        field_key: String,
    },
    /// Secondary index added on an existing field.
    AddIndex {
        /// Entity key.
        owner: String,
        /// Indexed field key.
        field_key: String,
    },
    /// New tabular section added to an existing catalog or document.
    AddTabularSection {
        /// Entity key.
        owner: String,
        /// Added section spec.
        section: TabularSectionSpec,
    },
    /// Existing tabular section removed (destructive).
    DropTabularSection {
        /// Entity key.
        owner: String,
        /// Removed section key.
        section_key: String,
    },
}

impl SchemaChange {
    /// Returns `true` if applying this change could lose data or break running readers.
    #[must_use]
    pub const fn is_destructive(&self) -> bool {
        matches!(
            self,
            Self::DropEntity { .. }
                | Self::DropField { .. }
                | Self::IncompatibleFieldType { .. }
                | Self::RequireField { .. }
                | Self::DropTabularSection { .. }
        )
    }
}

/// Complete structural diff between two validated [`MetadataBundle`] revisions.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MetadataDiff {
    /// Ordered list of changes.
    pub changes: Vec<SchemaChange>,
}

impl MetadataDiff {
    /// Returns `true` when there are no schema changes.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.changes.is_empty()
    }

    /// Returns all destructive changes requiring explicit migration approval.
    #[must_use]
    pub fn destructive_changes(&self) -> Vec<&SchemaChange> {
        self.changes.iter().filter(|c| c.is_destructive()).collect()
    }

    /// Returns `true` if all changes are safe and backward compatible.
    #[must_use]
    pub fn is_backward_compatible(&self) -> bool {
        self.changes.iter().all(|c| !c.is_destructive())
    }
}

/// Executable schema evolution plan derived from a [`MetadataDiff`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SchemaEvolutionPlan {
    /// Canonical digest of the source bundle.
    pub from_digest: String,
    /// Canonical digest of the target bundle.
    pub to_digest: String,
    /// Ordered diff changes.
    pub diff: MetadataDiff,
    /// Whether destructive steps were explicitly authorized.
    pub allow_destructive: bool,
    /// Target bundle used to materialize additive tables and columns.
    pub target: MetadataBundle,
}

impl SchemaEvolutionPlan {
    /// Validates that no unauthorized destructive changes are present.
    pub fn validate_safety(&self) -> Result<(), ProblemDetails> {
        let destructive = self.diff.destructive_changes();
        if !destructive.is_empty() && !self.allow_destructive {
            return Err(ProblemDetails::from_code(
                "axioma.schema.destructive_change_forbidden",
                format!(
                    "schema evolution from {} to {} contains {} destructive change(s) without explicit migration opt-in",
                    self.from_digest,
                    self.to_digest,
                    destructive.len()
                ),
            )
            .with_status(409));
        }
        Ok(())
    }
}

/// Computes the deterministic diff between `old` and `new` metadata bundles.
#[must_use]
pub fn diff_bundles(old: &MetadataBundle, new: &MetadataBundle) -> MetadataDiff {
    let mut changes = Vec::new();
    diff_catalogs(&old.catalogs, &new.catalogs, &mut changes);
    diff_documents(&old.documents, &new.documents, &mut changes);
    diff_accum(
        &old.accumulation_registers,
        &new.accumulation_registers,
        &mut changes,
    );
    diff_info(&old.info_registers, &new.info_registers, &mut changes);
    diff_calc(
        &old.calculation_registers,
        &new.calculation_registers,
        &mut changes,
    );
    MetadataDiff { changes }
}

/// Builds and validates a [`SchemaEvolutionPlan`] from `old` to `new`.
pub fn plan_evolution(
    old: &MetadataBundle,
    new: &MetadataBundle,
    allow_destructive: bool,
) -> Result<SchemaEvolutionPlan, ProblemDetails> {
    let from_digest = old.validate()?;
    let to_digest = new.validate()?;
    let diff = diff_bundles(old, new);
    let plan = SchemaEvolutionPlan {
        from_digest,
        to_digest,
        diff,
        allow_destructive,
        target: new.clone(),
    };
    plan.validate_safety()?;
    Ok(plan)
}

fn diff_catalogs(old: &[CatalogSpec], new: &[CatalogSpec], out: &mut Vec<SchemaChange>) {
    let old_map: BTreeMap<&str, &CatalogSpec> = old.iter().map(|c| (c.key.as_str(), c)).collect();
    let new_map: BTreeMap<&str, &CatalogSpec> = new.iter().map(|c| (c.key.as_str(), c)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropEntity {
                kind: DiffEntityKind::Catalog,
                entity_key: (*key).to_owned(),
            });
        }
    }
    for (key, nc) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddEntity {
                kind: DiffEntityKind::Catalog,
                entity_key: key.to_owned(),
            }),
            Some(oc) => {
                diff_fields(key, &oc.fields, &nc.fields, out);
                diff_sections(key, &oc.tabular_sections, &nc.tabular_sections, out);
            }
        }
    }
}

fn diff_documents(old: &[DocumentSpec], new: &[DocumentSpec], out: &mut Vec<SchemaChange>) {
    let old_map: BTreeMap<&str, &DocumentSpec> = old.iter().map(|c| (c.key.as_str(), c)).collect();
    let new_map: BTreeMap<&str, &DocumentSpec> = new.iter().map(|c| (c.key.as_str(), c)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropEntity {
                kind: DiffEntityKind::Document,
                entity_key: (*key).to_owned(),
            });
        }
    }
    for (key, nd) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddEntity {
                kind: DiffEntityKind::Document,
                entity_key: key.to_owned(),
            }),
            Some(od) => {
                diff_fields(key, &od.header_fields, &nd.header_fields, out);
                diff_sections(key, &od.tabular_sections, &nd.tabular_sections, out);
            }
        }
    }
}

fn diff_accum(
    old: &[AccumulationRegisterSpec],
    new: &[AccumulationRegisterSpec],
    out: &mut Vec<SchemaChange>,
) {
    let old_map: BTreeMap<&str, &AccumulationRegisterSpec> =
        old.iter().map(|r| (r.key.as_str(), r)).collect();
    let new_map: BTreeMap<&str, &AccumulationRegisterSpec> =
        new.iter().map(|r| (r.key.as_str(), r)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropEntity {
                kind: DiffEntityKind::AccumulationRegister,
                entity_key: (*key).to_owned(),
            });
        }
    }
    for (key, nr) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddEntity {
                kind: DiffEntityKind::AccumulationRegister,
                entity_key: key.to_owned(),
            }),
            Some(or) => {
                diff_fields(key, &or.dimensions, &nr.dimensions, out);
                diff_fields(key, &or.resources, &nr.resources, out);
            }
        }
    }
}

fn diff_info(old: &[InfoRegisterSpec], new: &[InfoRegisterSpec], out: &mut Vec<SchemaChange>) {
    let old_map: BTreeMap<&str, &InfoRegisterSpec> =
        old.iter().map(|r| (r.key.as_str(), r)).collect();
    let new_map: BTreeMap<&str, &InfoRegisterSpec> =
        new.iter().map(|r| (r.key.as_str(), r)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropEntity {
                kind: DiffEntityKind::InfoRegister,
                entity_key: (*key).to_owned(),
            });
        }
    }
    for (key, nr) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddEntity {
                kind: DiffEntityKind::InfoRegister,
                entity_key: key.to_owned(),
            }),
            Some(or) => {
                diff_fields(key, &or.dimensions, &nr.dimensions, out);
                diff_fields(key, &or.attributes, &nr.attributes, out);
            }
        }
    }
}

fn diff_calc(
    old: &[CalculationRegisterSpec],
    new: &[CalculationRegisterSpec],
    out: &mut Vec<SchemaChange>,
) {
    let old_map: BTreeMap<&str, &CalculationRegisterSpec> =
        old.iter().map(|r| (r.key.as_str(), r)).collect();
    let new_map: BTreeMap<&str, &CalculationRegisterSpec> =
        new.iter().map(|r| (r.key.as_str(), r)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropEntity {
                kind: DiffEntityKind::CalculationRegister,
                entity_key: (*key).to_owned(),
            });
        }
    }
    for (key, nr) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddEntity {
                kind: DiffEntityKind::CalculationRegister,
                entity_key: key.to_owned(),
            }),
            Some(or) => {
                diff_fields(key, &or.dimensions, &nr.dimensions, out);
                diff_fields(key, &or.resources, &nr.resources, out);
            }
        }
    }
}

fn diff_sections(
    owner: &str,
    old: &[TabularSectionSpec],
    new: &[TabularSectionSpec],
    out: &mut Vec<SchemaChange>,
) {
    let old_map: BTreeMap<&str, &TabularSectionSpec> =
        old.iter().map(|s| (s.key.as_str(), s)).collect();
    let new_map: BTreeMap<&str, &TabularSectionSpec> =
        new.iter().map(|s| (s.key.as_str(), s)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropTabularSection {
                owner: owner.to_owned(),
                section_key: (*key).to_owned(),
            });
        }
    }
    for (key, ns) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddTabularSection {
                owner: owner.to_owned(),
                section: ns.clone(),
            }),
            Some(os) => {
                diff_fields(&format!("{owner}.{key}"), &os.fields, &ns.fields, out);
            }
        }
    }
}

fn diff_fields(owner: &str, old: &[FieldSpec], new: &[FieldSpec], out: &mut Vec<SchemaChange>) {
    let old_map: BTreeMap<&str, &FieldSpec> = old.iter().map(|f| (f.key.as_str(), f)).collect();
    let new_map: BTreeMap<&str, &FieldSpec> = new.iter().map(|f| (f.key.as_str(), f)).collect();
    for key in old_map.keys() {
        if !new_map.contains_key(key) {
            out.push(SchemaChange::DropField {
                owner: owner.to_owned(),
                field_key: (*key).to_owned(),
            });
        }
    }
    for (key, nf) in new_map {
        match old_map.get(key) {
            None => out.push(SchemaChange::AddField {
                owner: owner.to_owned(),
                field: nf.clone(),
            }),
            Some(of) => {
                if of.field_type != nf.field_type {
                    if is_compatible_widening(&of.field_type, &nf.field_type) {
                        out.push(SchemaChange::WidenField {
                            owner: owner.to_owned(),
                            field_key: key.to_owned(),
                            from: of.field_type.clone(),
                            to: nf.field_type.clone(),
                        });
                    } else {
                        out.push(SchemaChange::IncompatibleFieldType {
                            owner: owner.to_owned(),
                            field_key: key.to_owned(),
                            from: of.field_type.clone(),
                            to: nf.field_type.clone(),
                        });
                    }
                }
                if !of.required && nf.required {
                    out.push(SchemaChange::RequireField {
                        owner: owner.to_owned(),
                        field_key: key.to_owned(),
                    });
                }
                if !of.indexed && nf.indexed {
                    out.push(SchemaChange::AddIndex {
                        owner: owner.to_owned(),
                        field_key: key.to_owned(),
                    });
                }
            }
        }
    }
}

fn is_compatible_widening(from: &FieldType, to: &FieldType) -> bool {
    match (from, to) {
        (FieldType::Text { max_len: a }, FieldType::Text { max_len: b }) => b >= a,
        (FieldType::Enum { variants: a }, FieldType::Enum { variants: b }) => {
            a.iter().all(|v| b.contains(v))
        }
        (FieldType::QtyMicro, FieldType::QtyScaled11) => true,
        _ => false,
    }
}
