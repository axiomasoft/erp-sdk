//! Emit the default tables and policies after installing the PostgreSQL prerequisites.
use erp_sdk_schema_gen::{
    SchemaGenError, compile_all_pg19_migration, compose_axioma_baseline_specs,
};

fn main() -> Result<(), SchemaGenError> {
    print!(
        "{}",
        compile_all_pg19_migration(&compose_axioma_baseline_specs())?
    );
    Ok(())
}
