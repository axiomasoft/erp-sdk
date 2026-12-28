//! PG19 integration checks for Dual-DB sync delta-pull and scoped idempotency (`422` mismatch).

#![forbid(unsafe_code)]

use std::sync::OnceLock;

use erp_sdk_core::PrefixedUlid;
use erp_sdk_schema_gen::{
    PG19_PREREQUISITES, compile_all_pg19_migration, compose_axioma_baseline_specs,
};
use erp_sdk_store_pg::{
    DataPlanePoolFactory, IdempotentClaimOutcome, PgStoreError, PoolFactoryConfig, PoolProfile,
    PullCursor, SYNC_ENTITY_CHANGELOG_TABLE, SYNC_SEQUENCE_TABLE, SyncChangelogDraft,
    TenantPrologueCtx, TenantTx, TenantTxPrologue, claim_idempotency_lease_scoped_pg19,
    pull_tenant_deltas,
};
use erp_sdk_testkit::TestPg19;
use sqlx::PgPool;
use sqlx::postgres::PgPoolOptions;

struct SharedPgFixture {
    server: TestPg19,
    password: String,
    database: String,
}

static SHARED_PG19: OnceLock<Result<SharedPgFixture, String>> = OnceLock::new();

fn runtime_dsn(fixture: &SharedPgFixture) -> String {
    format!(
        "postgres://axioma_runtime:{}@127.0.0.1:{}/{}",
        fixture.password,
        fixture.server.port(),
        fixture.database
    )
}

async fn ensure_shared_pg19() -> Result<PgPool, String> {
    let res = SHARED_PG19.get_or_init(|| {
        let database = "axioma_sync_pg19_test".to_owned();
        let password = "axioma-pg19-test-pass".to_owned();
        let mut last_err = String::new();
        for _attempt in 0..3 {
            match TestPg19::start("sync-pg19", &database, &password) {
                Ok(server) => {
                    return Ok(SharedPgFixture {
                        server,
                        password,
                        database,
                    });
                }
                Err(err) => {
                    last_err = err;
                    std::thread::sleep(std::time::Duration::from_millis(250));
                }
            }
        }
        Err(last_err)
    });
    let fixture = match res {
        Ok(f) => f,
        Err(msg) => return Err(msg.clone()),
    };

    static INIT_ONCE: tokio::sync::OnceCell<Result<(), String>> =
        tokio::sync::OnceCell::const_new();
    let init_res = INIT_ONCE
        .get_or_init(|| async {
            let admin_url = fixture.server.url(&fixture.database, &fixture.password);
            let deadline = std::time::Instant::now() + std::time::Duration::from_secs(30);
            let admin_pool = loop {
                match PgPoolOptions::new().max_connections(2).connect(&admin_url).await {
                    Ok(pool) => break pool,
                    Err(e) if std::time::Instant::now() < deadline => {
                        let _ = e;
                        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
                    }
                    Err(e) => return Err(format!("connect admin pool failed: {e}")),
                }
            };

            let roles_sql = format!(
                "DO $$
                BEGIN
                    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_owner') THEN CREATE ROLE axioma_owner; END IF;
                    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_app') THEN CREATE ROLE axioma_app; END IF;
                    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_ledger_guard') THEN CREATE ROLE axioma_ledger_guard; END IF;
                    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_runtime') THEN
                        CREATE ROLE axioma_runtime LOGIN PASSWORD '{pw}' IN ROLE axioma_app;
                    END IF;
                    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axioma_worker') THEN
                        CREATE ROLE axioma_worker LOGIN PASSWORD '{pw}' IN ROLE axioma_app;
                    END IF;
                END
                $$;",
                pw = fixture.password
            );
            sqlx::raw_sql(sqlx::AssertSqlSafe(roles_sql))
                .execute(&admin_pool)
                .await
                .map_err(|e| format!("create roles failed: {e}"))?;

            sqlx::raw_sql(PG19_PREREQUISITES)
                .execute(&admin_pool)
                .await
                .map_err(|e| format!("apply PG19 prerequisites failed: {e}"))?;

            let ddl = compile_all_pg19_migration(&compose_axioma_baseline_specs())
                .map_err(|e| format!("compile_all_pg19_migration failed: {e}"))?;
            sqlx::raw_sql(sqlx::AssertSqlSafe(ddl))
                .execute(&admin_pool)
                .await
                .map_err(|e| format!("apply PG19 baseline DDL failed: {e}"))?;

            Ok(())
        })
        .await;

    if let Err(msg) = init_res {
        return Err(msg.clone());
    }

    DataPlanePoolFactory::connect(&PoolFactoryConfig {
        dsn: runtime_dsn(fixture),
        profile: PoolProfile::HttpOltp,
        max_connections: 4,
        acquire_timeout_ms: 5_000,
        enable_migrations: false,
    })
    .await
    .map_err(|e| format!("connect runtime pool failed: {e}"))
}

fn make_prologue(tenant_id: &str, org_id: &str, actor_id: &str) -> TenantPrologueCtx {
    TenantPrologueCtx {
        tenant_id: tenant_id.to_owned(),
        org_id: org_id.to_owned(),
        actor_id: actor_id.to_owned(),
        active_persona: "owner".to_owned(),
        visible_direction_ids: "*".to_owned(),
        read_sensitive: false,
        sandbox: false,
        placement_epoch: 1,
    }
}

#[tokio::test]
async fn tenant_tx_commit_stages_and_pulls_deltas_with_forced_rls() -> Result<(), String> {
    assert_eq!(SYNC_SEQUENCE_TABLE, "sys_tenant_sync_seq");
    assert_eq!(SYNC_ENTITY_CHANGELOG_TABLE, "sync_entity_changelog");

    let pool = ensure_shared_pg19().await?;
    let tenant_id = PrefixedUlid::generate("ten")
        .map_err(|e| e.to_string())?
        .to_string();
    let org_1 = PrefixedUlid::generate("org")
        .map_err(|e| e.to_string())?
        .to_string();
    let org_2 = PrefixedUlid::generate("org")
        .map_err(|e| e.to_string())?
        .to_string();
    let actor_id = PrefixedUlid::generate("usr")
        .map_err(|e| e.to_string())?
        .to_string();
    let doc_id = PrefixedUlid::generate("doc")
        .map_err(|e| e.to_string())?
        .to_string();

    let ctx_1 = make_prologue(&tenant_id, &org_1, &actor_id);
    let mut tx_w = TenantTx::begin(&pool, TenantTxPrologue::write(ctx_1.clone()))
        .await
        .map_err(|e| e.to_string())?;
    tx_w.stage_sync_change(
        SyncChangelogDraft {
            entity_table: "acc_document".to_owned(),
            id: doc_id.clone(),
            op_kind: "UPSERT".to_owned(),
            row_version: 1,
            payload_jcs: r#"{"amount":{"currency":"RUB","minor":"10000"}}"#.to_owned(),
        },
        1_796_000_000_000,
    );
    tx_w.commit().await.map_err(|e| e.to_string())?;

    // Pull from org_1 returns committed delta with monotonic server_commit_seq == 1.
    let mut tx_r1 = TenantTx::begin(&pool, TenantTxPrologue::read(ctx_1))
        .await
        .map_err(|e| e.to_string())?;
    let page1 = pull_tenant_deltas(
        tx_r1.conn(),
        &org_1,
        &PullCursor {
            server_commit_seq: 0,
            last_entity_id: String::new(),
        },
        500,
    )
    .await
    .map_err(|e| e.to_string())?;
    tx_r1.commit().await.map_err(|e| e.to_string())?;

    assert_eq!(page1.items.len(), 1);
    assert_eq!(page1.items[0].id, doc_id);
    assert_eq!(page1.items[0].server_commit_seq, 1);
    assert!(!page1.has_more);

    // Pull from sibling org_2 under FORCE RLS sees 0 rows.
    let ctx_2 = make_prologue(&tenant_id, &org_2, &actor_id);
    let mut tx_r2 = TenantTx::begin(&pool, TenantTxPrologue::read(ctx_2))
        .await
        .map_err(|e| e.to_string())?;
    let page2 = pull_tenant_deltas(
        tx_r2.conn(),
        &org_2,
        &PullCursor {
            server_commit_seq: 0,
            last_entity_id: String::new(),
        },
        500,
    )
    .await
    .map_err(|e| e.to_string())?;
    tx_r2.commit().await.map_err(|e| e.to_string())?;
    assert!(page2.items.is_empty());

    Ok(())
}

#[tokio::test]
async fn scoped_idempotency_isolates_scopes_and_maps_mismatch_to_422() -> Result<(), String> {
    let pool = ensure_shared_pg19().await?;
    let tenant_id = PrefixedUlid::generate("ten")
        .map_err(|e| e.to_string())?
        .to_string();
    let org_id = PrefixedUlid::generate("org")
        .map_err(|e| e.to_string())?
        .to_string();
    let actor_id = PrefixedUlid::generate("usr")
        .map_err(|e| e.to_string())?
        .to_string();
    let ctx = make_prologue(&tenant_id, &org_id, &actor_id);

    let sha_org = "1111111111111111111111111111111111111111111111111111111111111111";
    let sha_a = "2222222222222222222222222222222222222222222222222222222222222222";
    let sha_b = "3333333333333333333333333333333333333333333333333333333333333333";

    let mut tx1 = TenantTx::begin(&pool, TenantTxPrologue::write(ctx.clone()))
        .await
        .map_err(|e| e.to_string())?;
    let c_org = claim_idempotency_lease_scoped_pg19(
        tx1.conn(),
        &org_id,
        None,
        "POS_CLOSE",
        "idem-001",
        sha_org,
        1_796_000_000,
        30,
    )
    .await
    .map_err(|e| e.to_string())?;
    let c_a = claim_idempotency_lease_scoped_pg19(
        tx1.conn(),
        &org_id,
        Some("cashier_a"),
        "POS_CLOSE",
        "idem-001",
        sha_a,
        1_796_000_000,
        30,
    )
    .await
    .map_err(|e| e.to_string())?;
    let c_b = claim_idempotency_lease_scoped_pg19(
        tx1.conn(),
        &org_id,
        Some("cashier_b"),
        "POS_CLOSE",
        "idem-001",
        sha_b,
        1_796_000_000,
        30,
    )
    .await
    .map_err(|e| e.to_string())?;
    tx1.commit().await.map_err(|e| e.to_string())?;

    assert!(matches!(c_org, IdempotentClaimOutcome::ClaimedFresh { .. }));
    assert!(matches!(c_a, IdempotentClaimOutcome::ClaimedFresh { .. }));
    assert!(matches!(c_b, IdempotentClaimOutcome::ClaimedFresh { .. }));

    // Reusing the same scoped key with a different payload hash MUST yield 422 IdempotencyPayloadMismatch.
    let mut tx2 = TenantTx::begin(&pool, TenantTxPrologue::write(ctx))
        .await
        .map_err(|e| e.to_string())?;
    let mismatch = claim_idempotency_lease_scoped_pg19(
        tx2.conn(),
        &org_id,
        Some("cashier_a"),
        "POS_CLOSE",
        "idem-001",
        sha_b,
        1_796_000_005,
        30,
    )
    .await;
    tx2.rollback().await.map_err(|e| e.to_string())?;

    match mismatch {
        Err(err @ PgStoreError::IdempotencyPayloadMismatch) => {
            let problem = err.to_problem_details();
            assert_eq!(problem.status, 422);
            assert_eq!(problem.code, "axioma.idempotency.fingerprint_mismatch");
        }
        other => {
            return Err(format!(
                "expected IdempotencyPayloadMismatch (422), got {other:?}"
            ));
        }
    }

    Ok(())
}
