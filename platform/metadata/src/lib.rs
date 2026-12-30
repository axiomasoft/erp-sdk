//! Pure declarative ERP metadata, Managed Forms 2.0 AST, Query DSL, permissions, extension
//! patches, schema evolution, report, and print template engine for Axioma Platform ERP SDK
//! (`#![forbid(unsafe_code)]`, zero runtime/DB/HTTP dependencies).

#![forbid(unsafe_code)]
#![deny(clippy::float_arithmetic)]

pub mod extension_patch;
pub mod forms;
pub mod numbering;
pub mod permissions;
pub mod query_dsl;
pub mod reporting;
pub mod schema;
pub mod schema_evolution;

pub use erp_sdk_core::AccessRequirement;
pub use extension_patch::{
    MetadataExtensionPatch, PatchCommandSpec, PatchValidationRule, apply_extension_patches,
};
pub use forms::{
    UiActionEmphasis, UiActionSpec, UiFieldKind, UiFormDocument, UiGridColumn, UiNode,
};
pub use numbering::{
    NumberSequenceTracker, format_series_number, parse_series_sequence, period_bucket_key,
};
pub use permissions::{FieldPermissionSpec, ObjectOperation, ObjectPermissionSpec};
pub use query_dsl::{
    AggregateSpec, CompareOp, DrilldownTarget, FieldRef, FilterExpr, FilterValue, JoinKind,
    JoinSpec, OrderBySpec, QueryAggregateOp, QueryDslSpec, QuerySourceSpec, SortDirection,
    VirtualTableKind,
};
pub use reporting::{
    PrintOutputFormat, PrintTemplateSpec, ReportAggregate, ReportFilterSpec, ReportMeasureSpec,
    ReportSpec,
};
pub use schema::{
    AccumulationKind, AccumulationRegisterSpec, BalanceGuardMode, CalculationRegisterSpec,
    CatalogHierarchyMode, CatalogSpec, DeleteBehavior, DocumentMovementsSpec, DocumentSpec,
    FieldSpec, FieldType, InfoRegisterSpec, MetadataBundle, MetadataKind, ModuleLinkSpec,
    NumberCollisionPolicy, NumberResetScope, NumberingSeriesSpec, ReferenceSpec,
    TabularSectionSpec, validate_dotted_key,
};
pub use schema_evolution::{
    DiffEntityKind, MetadataDiff, SchemaChange, SchemaEvolutionPlan, diff_bundles, plan_evolution,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-metadata";

#[cfg(test)]
mod tests {
    use super::*;
    use erp_sdk_core::AccessRequirement;
    use std::collections::BTreeSet;

    fn sample_cat(key: &str, owner: Option<&str>) -> CatalogSpec {
        CatalogSpec {
            key: key.to_owned(),
            label: key.to_owned(),
            hierarchical: false,
            hierarchy_mode: CatalogHierarchyMode::None,
            owner_catalog: owner.map(ToOwned::to_owned),
            code_length: 16,
            fields: vec![FieldSpec {
                key: "title".to_owned(),
                label: "Title".to_owned(),
                field_type: FieldType::Text { max_len: 64 },
                required: true,
                indexed: false,
                unique: false,
                readonly: false,
                sensitive: false,
            }],
            tabular_sections: vec![],
            numbering: None,
            access: AccessRequirement::authenticated(),
        }
    }

    #[test]
    fn validates_query_dsl_permissions_patches_evolution_and_owner_cycles()
    -> Result<(), Box<dyn std::error::Error>> {
        let q = QueryDslSpec {
            query_key: "trade.stock_summary".to_owned(),
            primary: QuerySourceSpec {
                alias: "s".to_owned(),
                entity_key: "trade.stock".to_owned(),
                virtual_table: VirtualTableKind::Turnovers,
                from_param: Some("from_date".to_owned()),
                as_of_param: Some("to_date".to_owned()),
            },
            joins: vec![],
            filter: Some(FilterExpr::Compare {
                field: FieldRef {
                    alias: "s".to_owned(),
                    field: "item".to_owned(),
                },
                cmp: CompareOp::IsNotNull,
                values: vec![],
            }),
            group_by: vec![FieldRef {
                alias: "s".to_owned(),
                field: "item".to_owned(),
            }],
            aggregates: vec![AggregateSpec {
                output_key: "qty_total".to_owned(),
                op: QueryAggregateOp::Sum,
                field: FieldRef {
                    alias: "s".to_owned(),
                    field: "qty".to_owned(),
                },
            }],
            order_by: vec![],
            max_rows: 100,
            enforce_scope_attrs: vec!["operational_unit_id".to_owned()],
            drilldown: None,
        };
        q.validate()?;

        let perm = ObjectPermissionSpec {
            object_key: "trade.item".to_owned(),
            read: Some("trade.item.read".to_owned()),
            fields: vec![FieldPermissionSpec {
                field_key: "cost".to_owned(),
                visible: false,
                editable: false,
                masked: true,
                view_ability: Some("trade.cost.view".to_owned()),
                edit_ability: None,
                unmask_ability: Some("trade.cost.unmask".to_owned()),
            }],
            ..ObjectPermissionSpec::default()
        };
        perm.validate()?;
        let empty = BTreeSet::new();
        assert!(!perm.is_field_visible("cost", &empty));
        assert!(perm.is_field_masked("cost", &empty));

        let base = MetadataBundle {
            catalogs: vec![sample_cat("trade.item", None)],
            ..MetadataBundle::default()
        };
        let patch = MetadataExtensionPatch {
            patch_id: "acme.ext_item".to_owned(),
            owner_module: "acme".to_owned(),
            target_entity: "trade.item".to_owned(),
            priority: 1,
            add_fields: vec![FieldSpec {
                key: "note".to_owned(),
                label: "Note".to_owned(),
                field_type: FieldType::Text { max_len: 120 },
                required: false,
                indexed: false,
                unique: false,
                readonly: false,
                sensitive: false,
            }],
            ..MetadataExtensionPatch::default()
        };
        let patched = apply_extension_patches(&base, std::slice::from_ref(&patch))?;
        assert_eq!(patched.catalogs[0].fields.len(), 2);
        // Re-applying same patch conflicts on duplicate field key.
        assert!(apply_extension_patches(&patched, &[patch]).is_err());

        // Destructive diff rejected without opt-in.
        assert!(plan_evolution(&patched, &base, false).is_err());
        assert!(plan_evolution(&patched, &base, true).is_ok());

        // Owner catalog cycle rejected.
        let cycle = MetadataBundle {
            catalogs: vec![
                sample_cat("trade.a", Some("trade.b")),
                sample_cat("trade.b", Some("trade.a")),
            ],
            ..MetadataBundle::default()
        };
        assert!(cycle.validate().is_err());
        Ok(())
    }
}
