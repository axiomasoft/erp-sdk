//! Single-Source Dual-DB Rust Schema Compiler (`PG 19 FORCE RLS` <-> `SQLite 3.54 STRICT`).
//!
//! Generates deterministic PostgreSQL (`Pg18Compat` / PG 19) and SQLite 3.54+ `STRICT` migrations
//! from declarative [`TableSpec`] manifests and composable [`SchemaModule`] units
//! (`AxiomaCoreSchema`, `AxiomaSyncSchema`, `AxiomaEdoSchema`, `AxiomaBankingSchema`,
//! `AxiomaIntegrationsSchema`, `BitemporalPackPinSchema`, `LeakFreeCasSchema`, `MultiCountrySchema`).

#![forbid(unsafe_code)]

pub mod dual_db_ddl_generator;
pub mod entity_envelope;
pub mod metadata_compiler;
pub mod promote_ddl;
pub mod rls_compiler;
pub mod schemas;
pub mod sync_registry;

pub use metadata_compiler::{
    DualDbColumnSpec, DualDbIndexSpec, DualDbTableSpec, MetadataCompilerError, SqlMigrationStep,
    compile_evolution_plan, compile_metadata_to_tables, physical_table_name, validate_sql_ident,
};

pub use dual_db_ddl_generator::{
    ColumnSemantic, ColumnSpec, DdlCompilerHooks, DialectScope, DualDbDdlCompiler, IndexSpec,
    LogicalType, MutabilityPolicy, NamedConstraint, NoopDdlCompilerHooks, PgRoleNames,
    PiiColumnMeta, PiiTier, RlsConfig, SchemaGenError, SchemaNamespace, SyncClass, TableSpec,
    classify_table_namespace, validate_pg18_compat, validate_plugin_ddl,
    validate_sqlite_text_json_only, validate_strict_namespace,
};
pub use rls_compiler::{
    PG19_PREREQUISITES, RlsCompiledArtifact, compile_all_pg19_migration,
    compile_all_pg19_migration_with_hooks, compile_all_sqlite_migration,
    compile_all_sqlite_migration_with_hooks, compile_pg19_rls_block,
    compile_pg19_rls_block_with_hooks, compile_studio_branch_policy,
};
pub use schemas::{
    SchemaModule, SchemaRegistry, axioma_baseline_schema_registry, compose_axioma_baseline_specs,
    core::AxiomaCoreSchema,
    core::archive::ArchiveSealSchema,
    core::banking::{AXIOMA_BANKING_TABLES, AxiomaBankingSchema},
    core::edo::{AXIOMA_EDO_TABLES, AxiomaEdoSchema},
    core::integrations::{AxiomaIntegrationsSchema, INTEGRATIONS_TABLES},
    core::multi_country::MultiCountrySchema,
    core::pinning_and_cas::{BitemporalPackPinSchema, LeakFreeCasSchema},
    core::sync::{AxiomaSyncSchema, PG_SYNC_TABLES, SQLITE_SYNC_TABLES},
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-schema-gen";
