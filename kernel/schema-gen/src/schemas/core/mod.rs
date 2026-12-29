//! Universal Axioma Platform [`SchemaModule`] definitions:
//! - [`AxiomaCoreSchema`] (`ref_currency`, `core_*`, 12 `authz_*`, `mode_migration_run`, `sync_authority`, `cmd_receipt`)
//! - [`sync::AxiomaSyncSchema`]
//! - [`edo::AxiomaEdoSchema`]
//! - [`banking::AxiomaBankingSchema`]
//! - [`integrations::AxiomaIntegrationsSchema`]
//! - [`pinning_and_cas::BitemporalPackPinSchema`], [`pinning_and_cas::LeakFreeCasSchema`]
//! - [`multi_country::MultiCountrySchema`]

pub mod agent_tables;
pub mod ai_chat_tables;
pub mod archive;
pub mod assistant_metering_tables;
pub mod banking;
mod core_tables;
pub mod edo;
pub mod integrations;
pub mod metadata_tables;
pub mod multi_country;
pub mod pinning_and_cas;
pub mod reghub_tables;
pub mod scenario_tables;
pub mod seat_lease_tables;
pub mod sibling_basis;
pub mod sync;

pub use core_tables::axioma_core_tables;

use super::SchemaModule;
use crate::dual_db_ddl_generator::{SchemaNamespace, TableSpec};

/// Universal Axioma Platform core & authz baseline tables (`0` product/country tokens).
pub struct AxiomaCoreSchema;

impl SchemaModule for AxiomaCoreSchema {
    fn module_id(&self) -> &'static str {
        "core.axioma"
    }

    fn namespace(&self) -> SchemaNamespace {
        SchemaNamespace::Core
    }

    fn tables(&self) -> Vec<TableSpec> {
        axioma_core_tables()
    }
}
