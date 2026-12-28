//! Exercise the generated DDL with the SDK's own SQLite build.
use erp_sdk_schema_gen::{
    ColumnSpec, DialectScope, LogicalType, MutabilityPolicy, RlsConfig, SyncClass, TableSpec,
    compile_all_sqlite_migration, compose_axioma_baseline_specs,
};
use rusqlite::Connection;

#[test]
fn baseline_installs_and_reapplies() -> Result<(), Box<dyn std::error::Error>> {
    let db = Connection::open_in_memory()?;
    let specs = compose_axioma_baseline_specs();
    let sql = compile_all_sqlite_migration(&specs)?;
    db.execute_batch(&sql)?;
    db.execute_batch(&sql)?;
    let count: i64 = db.query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
        r.get(0)
    })?;
    assert_eq!(count, 0);
    Ok(())
}

#[test]
fn existing_shared_catalog_freezes_ownership_after_upgrade()
-> Result<(), Box<dyn std::error::Error>> {
    let db = Connection::open_in_memory()?;
    let sql = compile_all_sqlite_migration(&[TableSpec {
        schema: "public",
        name: "ref_shared_catalog",
        columns: vec![
            ColumnSpec::not_null("id", LogicalType::CanonicalText),
            ColumnSpec::nullable("org_id", LogicalType::CanonicalText),
            ColumnSpec::not_null("label", LogicalType::CanonicalText),
        ],
        primary_key: vec!["id"],
        mutability: MutabilityPolicy::MutableTenant { allow_delete: true },
        rls: RlsConfig::shared_nullable_org(),
        indexes: vec![],
        sync_class: SyncClass::ClassCMasterData,
        dialect_scope: DialectScope::DualDb,
        constraints: vec![],
    }])?;
    db.execute_batch("CREATE TABLE ref_shared_catalog (id TEXT PRIMARY KEY, org_id TEXT, label TEXT NOT NULL) STRICT;
        CREATE TRIGGER trg_sqlite_shared_global_ref_shared_catalog_upd BEFORE UPDATE ON ref_shared_catalog
        WHEN OLD.org_id IS NULL BEGIN SELECT RAISE(ABORT,'legacy global guard'); END;
        INSERT INTO ref_shared_catalog VALUES ('1','a','local'),('2',NULL,'shared');")?;
    db.execute_batch(&sql)?;
    for change in [
        "UPDATE ref_shared_catalog SET org_id='b' WHERE id='1'",
        "UPDATE ref_shared_catalog SET org_id=NULL WHERE id='1'",
        "UPDATE ref_shared_catalog SET org_id='a' WHERE id='2'",
        "UPDATE ref_shared_catalog SET label='new' WHERE id='2'",
        "DELETE FROM ref_shared_catalog WHERE id='2'",
        "INSERT OR REPLACE INTO ref_shared_catalog VALUES ('1','b','other')",
        "INSERT OR REPLACE INTO ref_shared_catalog VALUES ('2','a','local')",
    ] {
        let err = db.execute(change, []).expect_err(change);
        assert_eq!(
            err.sqlite_error_code(),
            Some(rusqlite::ErrorCode::ConstraintViolation),
            "{change}"
        );
    }
    assert_eq!(
        db.execute("UPDATE ref_shared_catalog SET label='new' WHERE id='1'", [])?,
        1
    );
    assert_eq!(
        db.execute("DELETE FROM ref_shared_catalog WHERE id='1'", [])?,
        1
    );
    Ok(())
}

#[test]
fn shared_baseline_disallows_physical_deletes_in_both_dialects()
-> Result<(), Box<dyn std::error::Error>> {
    let mut spec = compose_axioma_baseline_specs()
        .into_iter()
        .find(|t| t.rls.shared_nullable_org)
        .ok_or("missing shared table")?;
    spec.columns = vec![
        ColumnSpec::not_null("id", LogicalType::CanonicalText),
        ColumnSpec::nullable("org_id", LogicalType::CanonicalText),
    ];
    spec.indexes.clear();
    let policy = erp_sdk_schema_gen::compile_pg19_rls_block(&spec);
    assert!(
        !policy
            .lines()
            .any(|line| line.starts_with("GRANT") && line.contains("DELETE"))
    );
    let name = spec.name;
    let db = Connection::open_in_memory()?;
    db.execute_batch(&compile_all_sqlite_migration(&[spec])?)?;
    db.execute(
        &format!("INSERT INTO {name} (id,org_id) VALUES ('1','a')"),
        [],
    )?;
    let err = db.execute(&format!("DELETE FROM {name}"), []).unwrap_err();
    assert_eq!(
        err.sqlite_error_code(),
        Some(rusqlite::ErrorCode::ConstraintViolation)
    );
    Ok(())
}

#[test]
fn sqlite_ids_match_prefixed_ulid_and_worm_rows_resist_replace()
-> Result<(), Box<dyn std::error::Error>> {
    let db = Connection::open_in_memory()?;
    let sql = compile_all_sqlite_migration(&[TableSpec {
        schema: "public",
        name: "core_history",
        columns: vec![
            ColumnSpec::not_null("id", LogicalType::PrefixedUlid),
            ColumnSpec::not_null("label", LogicalType::CanonicalText),
        ],
        primary_key: vec!["id"],
        mutability: MutabilityPolicy::AppendOnlyWorm,
        rls: RlsConfig::global_catalog(),
        indexes: vec![],
        sync_class: SyncClass::ClassALedgerWorm,
        dialect_scope: DialectScope::DualDb,
        constraints: vec![],
    }])?;
    db.execute_batch(&sql)?;
    for id in [
        "org_01J00000000000000000000001",
        "test_71J00000000000000000000001",
        "org_81J00000000000000000000001",
        "Org_01J00000000000000000000001",
        "org_01J0000000000000000000000I",
        "org_01J0000000000000000000000U",
        "org_01J00000000000000000000001\0tail",
        "org_01J000000000000000000000001",
    ] {
        let expected = erp_sdk_core::PrefixedUlid::parse(id).is_ok();
        let result = db.execute("INSERT INTO core_history VALUES (?1,'initial')", [id]);
        assert_eq!(result.is_ok(), expected, "{id:?}");
    }
    let err = db.execute("INSERT OR REPLACE INTO core_history VALUES ('org_01J00000000000000000000001','changed')", []).unwrap_err();
    assert_eq!(
        err.sqlite_error_code(),
        Some(rusqlite::ErrorCode::ConstraintViolation)
    );
    Ok(())
}
