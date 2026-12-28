//! Pure declarative 1C-grade metadata, Managed Forms 2.0 AST, report, and print template engine
//! for Axioma Platform ERP SDK (`#![forbid(unsafe_code)]`, zero runtime/DB/HTTP dependencies).

#![forbid(unsafe_code)]
#![deny(clippy::float_arithmetic)]

pub mod forms;
pub mod reporting;
pub mod schema;

pub use forms::{
    UiActionEmphasis, UiActionSpec, UiFieldKind, UiFormDocument, UiGridColumn, UiNode,
};
pub use reporting::{
    PrintOutputFormat, PrintTemplateSpec, ReportAggregate, ReportFilterSpec, ReportMeasureSpec,
    ReportSpec,
};
pub use schema::{
    AccumulationKind, AccumulationRegisterSpec, BalanceGuardMode, CalculationRegisterSpec,
    CatalogSpec, DocumentSpec, FieldSpec, FieldType, InfoRegisterSpec, MetadataBundle,
    MetadataKind, ModuleLinkSpec, NumberResetScope, NumberingSeriesSpec, TabularSectionSpec,
    validate_dotted_key,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-metadata";
