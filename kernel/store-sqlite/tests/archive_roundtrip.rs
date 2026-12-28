//! Exercise the same sealing SQL and custody adapter used in standalone mode.
use erp_sdk_archive::{RetentionRule, SealArtifactInput, WormSealRequest, seal_worm_document};
use erp_sdk_core::{
    ActorId, ActorKind, BusinessDate, CommandReceiptId, DocumentId, OrgId, SessionId, TenantCtx,
    TenantId,
};
use erp_sdk_ports::FileCustodyPort;
use erp_sdk_schema_gen::{compile_all_sqlite_migration, compose_axioma_baseline_specs};
use erp_sdk_store_sqlite::{
    encrypted_vacuum_backup::{
        BackupBundleInputs, BackupError, create_backup_archive, create_backup_archive_with_vault,
        restore_and_verify_backup,
    },
    local_vault_cas_adapter::LocalVaultCasAdapter,
    standalone_db_opener::{DeviceProfile, SqliteLifecycleHost, SqliteOpenError, SyncProfile},
};
use zeroize::Zeroizing;

#[tokio::test]
async fn standalone_requires_sqlite3mc_and_retains_sealed_artifacts_across_restore()
-> Result<(), Box<dyn std::error::Error>> {
    let dir = tempfile::tempdir()?;
    let ctx = TenantCtx {
        tenant_id: TenantId::generate(),
        org_id: OrgId::generate(),
        actor_id: ActorId::generate(),
        actor_kind: ActorKind::Human,
        session_id: SessionId::generate(),
        active_role_id: "operator".into(),
        policy_epoch: 1,
        staff_epoch: 1,
        correlation_id: CommandReceiptId::generate(),
        visible_direction_ids: "*".into(),
        read_sensitive: false,
        operational_unit_id: None,
        scope_attrs: Default::default(),
    };
    let dek = Zeroizing::new([12; 32]);
    let db = SqliteLifecycleHost::open(
        dir.path().join("live.axioma"),
        &dek,
        SyncProfile::Normal,
        DeviceProfile::Desktop,
        0,
    );
    if libsqlite3_sys::USES_SQLCIPHER {
        assert!(
            matches!(db, Err(SqliteOpenError::CodecNotLinked(ref reason))
            if reason.contains("expected chacha20") && reason.contains("aes-256-cbc"))
        );
        return Ok(());
    }
    let db = db?;
    let vault = LocalVaultCasAdapter::new(dir.path().join("live"), Zeroizing::new([13; 32]))?;
    let mut tx = db.begin_immediate_write().await?;
    tx.conn()?.execute_batch(&compile_all_sqlite_migration(
        &compose_axioma_baseline_specs(),
    )?)?;
    tx.conn()?.execute("INSERT INTO core_organization (id,tenant_account_id,created_at,name,country_jurisdiction_id,functional_currency,org_kind,placement_epoch,write_fence_state,settings)
        VALUES (?1,?2,1,'Local','XX','XXX','LEGAL_ENTITY',1,'ACTIVE','{}')", [ctx.org_id.as_str(),ctx.tenant_id.as_str()])?;
    let today = BusinessDate::new(2026, 1, 1)?;
    let request = WormSealRequest {
        document_id: DocumentId::generate(),
        retention_rule: RetentionRule::OpenHold,
        period_end: today,
        event_date: None,
        artifacts: vec![SealArtifactInput {
            filename: "note.txt".into(),
            content_type: "text/plain".into(),
            bytes: b"sealed".to_vec(),
        }],
    };
    let result = seal_worm_document(&mut tx, &vault, &ctx, request.clone(), today, 1).await?;
    let blob = &result.artifacts[0].blob_ref;
    assert_eq!(
        vault
            .delete_blob(&ctx.org_id, blob)
            .await
            .unwrap_err()
            .status,
        423
    );
    assert_eq!(
        seal_worm_document(&mut tx, &vault, &ctx, request, today, 2)
            .await
            .unwrap_err()
            .status,
        423
    );
    assert!(
        tx.conn()?
            .execute("DELETE FROM doc_archive_artifact", [])
            .is_err()
    );
    tx.commit()?;
    let staging = dir.path().join("snapshot");
    std::fs::create_dir(&staging)?;
    let sentinel = staging.join("db.axioma");
    std::fs::write(&sentinel, b"existing file")?;
    let archive_path = dir.path().join("sealed.axbak");
    let restored = dir.path().join("restored");
    let keystore = dir.path().join("test.keystore");
    std::fs::write(&keystore, b"fixture")?;
    let backup_key = Zeroizing::new([14; 32]);
    let backup_path = archive_path.clone();
    let key = backup_key.clone();
    db.with_writer_connection(move |conn| {
        let inputs = BackupBundleInputs {
            keystore_path: &keystore,
            cas_sha256_dir: None,
            regcontent_dir: None,
            tuf_state_jcs: b"{}",
            external_receipts_ledger_jcs: b"{}",
        };
        let missing = create_backup_archive(conn, &key, &backup_path, &staging, &inputs);
        assert!(matches!(
            missing,
            Err(BackupError::CasBlobMissingOrCorrupt(_))
        ));
        assert!(!backup_path.exists());
        Ok(create_backup_archive_with_vault(
            conn,
            &key,
            &backup_path,
            &staging,
            &inputs,
            Some(&vault),
        ))
    })
    .await??;
    assert_eq!(std::fs::read(sentinel)?, b"existing file");
    let wrong_key = Zeroizing::new([15; 32]);
    assert!(restore_and_verify_backup(&archive_path, &restored, &wrong_key).is_err());
    assert!(!restored.exists());
    let summary = restore_and_verify_backup(&archive_path, &restored, &backup_key)?;
    assert_eq!(summary.restored_cas_blob_count, 1);
    let restored_vault = LocalVaultCasAdapter::new(restored, backup_key)?;
    assert_eq!(
        restored_vault
            .get_blob_stream(&ctx.org_id, blob, None, None)
            .await?,
        b"sealed"
    );
    assert_eq!(
        restored_vault
            .delete_blob(&ctx.org_id, blob)
            .await
            .unwrap_err()
            .status,
        423
    );
    Ok(())
}
