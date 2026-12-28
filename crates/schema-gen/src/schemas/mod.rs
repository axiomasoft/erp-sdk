//! Composable domain `SchemaModule` registry for Axioma Platform ERP SDK.

pub mod core;

use crate::dual_db_ddl_generator::{SchemaNamespace, TableSpec};

/// Composable single-source schema unit contributed by a platform, vertical, or country pack crate.
pub trait SchemaModule: Send + Sync {
    /// Stable module identifier (e.g. `"core.axioma"`, `"core.axioma_sync"`).
    fn module_id(&self) -> &'static str;

    /// Clean Core namespace ownership of this module.
    fn namespace(&self) -> SchemaNamespace;

    /// Dependency-ordered [`TableSpec`] definitions contributed by this module.
    fn tables(&self) -> Vec<TableSpec>;

    /// Applies this module onto the accumulated catalog (supports in-place augmentations).
    fn apply_to(&self, specs: &mut Vec<TableSpec>) {
        specs.extend(self.tables());
    }
}

/// Ordered registry composing independent [`SchemaModule`] instances into one deterministic catalog.
#[derive(Default)]
pub struct SchemaRegistry {
    modules: Vec<Box<dyn SchemaModule>>,
}

impl SchemaRegistry {
    /// Creates an empty registry.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Appends a [`SchemaModule`] preserving registration dependency order.
    pub fn register<M: SchemaModule + 'static>(&mut self, module: M) -> &mut Self {
        self.modules.push(Box::new(module));
        self
    }

    /// Returns registered module identifiers in registration order.
    #[must_use]
    pub fn module_ids(&self) -> Vec<&'static str> {
        self.modules.iter().map(|m| m.module_id()).collect()
    }

    /// Composes all registered modules into a single ordered [`TableSpec`] vector.
    #[must_use]
    pub fn compose(&self) -> Vec<TableSpec> {
        let mut out = Vec::new();
        for module in &self.modules {
            module.apply_to(&mut out);
        }
        out
    }
}

/// Builds the universal Axioma Platform ERP SDK baseline [`SchemaRegistry`].
#[must_use]
pub fn axioma_baseline_schema_registry() -> SchemaRegistry {
    let mut reg = SchemaRegistry::new();
    reg.register(core::AxiomaCoreSchema)
        .register(core::sync::AxiomaSyncSchema)
        .register(core::pinning_and_cas::BitemporalPackPinSchema)
        .register(core::pinning_and_cas::LeakFreeCasSchema)
        .register(core::integrations::AxiomaIntegrationsSchema)
        .register(core::archive::ArchiveSealSchema)
        .register(core::edo::AxiomaEdoSchema)
        .register(core::banking::AxiomaBankingSchema);
    reg
}

/// Composes the full universal Axioma Platform baseline table list.
#[must_use]
pub fn compose_axioma_baseline_specs() -> Vec<TableSpec> {
    axioma_baseline_schema_registry().compose()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rls_compiler::{compile_all_pg19_migration, compile_all_sqlite_migration};

    #[test]
    fn axioma_baseline_compiles_for_both_pg19_and_sqlite_strict()
    -> Result<(), Box<dyn std::error::Error>> {
        let reg = axioma_baseline_schema_registry();
        assert_eq!(
            reg.module_ids(),
            vec![
                "core.axioma",
                "core.axioma_sync",
                "core.bitemporal_pack_pins",
                "core.leak_free_cas",
                "core.erp_sdk_integrations",
                "core.archive_seal",
                "core.erp_sdk_edo",
                "core.erp_sdk_banking",
            ]
        );
        let specs = reg.compose();
        assert!(specs.len() >= 40);
        let pg = compile_all_pg19_migration(&specs)?;
        let sq = compile_all_sqlite_migration(&specs)?;
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.core_organization"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.sync_changelog"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.sys_tenant_sync_seq"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.sync_entity_changelog"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.edo_envelope"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.bank_connection"));
        assert!(pg.contains("CREATE TABLE IF NOT EXISTS public.integ_webhook_receipt"));
        assert!(sq.contains("CREATE TABLE IF NOT EXISTS core_organization"));
        assert!(sq.contains("CREATE TABLE IF NOT EXISTS sync_state"));
        assert!(sq.contains("CREATE TABLE IF NOT EXISTS sys_tenant_sync_seq"));
        assert!(sq.contains("CREATE TABLE IF NOT EXISTS sync_entity_changelog"));
        assert!(sq.contains("STRICT;"));
        Ok(())
    }
}
