use super::*;
use crate::local_vault_cas_adapter::LocalVaultCasAdapter;

/// Creates a complete self-contained `.axbak` ZIP archive from a live `sqlite3mc`
/// connection (strictly excluding `retention-keyring`).
pub fn create_backup_archive(
    live_conn: &Connection,
    backup_dek: &Zeroizing<[u8; 32]>,
    output_archive_path: &Path,
    staging_dir: &Path,
    inputs: &BackupBundleInputs<'_>,
) -> Result<BackupManifest, BackupError> {
    create_backup_archive_with_vault(
        live_conn,
        backup_dek,
        output_archive_path,
        staging_dir,
        inputs,
        None,
    )
}

/// Includes filesystem-backed sealed content and retention metadata from the
/// supplied live vault. The target vault is re-encrypted under the backup key.
pub fn create_backup_archive_with_vault(
    live_conn: &Connection,
    backup_dek: &Zeroizing<[u8; 32]>,
    output_archive_path: &Path,
    staging_dir: &Path,
    inputs: &BackupBundleInputs<'_>,
    source: Option<&LocalVaultCasAdapter>,
) -> Result<BackupManifest, BackupError> {
    fs::create_dir_all(staging_dir).map_err(|e| BackupError::Io(e.to_string()))?;
    let scratch = tempfile::tempdir_in(staging_dir).map_err(|e| BackupError::Io(e.to_string()))?;
    let staging_db = scratch.path().join("db.axioma");
    create_encrypted_vacuum_snapshot(live_conn, &staging_db, backup_dek)?;

    let db_bytes = fs::read(&staging_db).map_err(|e| BackupError::Io(e.to_string()))?;

    let keystore_bytes =
        fs::read(inputs.keystore_path).map_err(|e| BackupError::Io(e.to_string()))?;

    let mut payload_files: BTreeMap<String, Vec<u8>> = BTreeMap::new();
    let mut cas_blobs_manifest: BTreeMap<String, ArchiveEntryDigest> = BTreeMap::new();

    payload_files.insert("db.axioma".to_owned(), db_bytes);
    payload_files.insert("db.axioma.keystore".to_owned(), keystore_bytes);
    payload_files.insert(
        "tuf-state.jcs.json".to_owned(),
        inputs.tuf_state_jcs.to_vec(),
    );
    payload_files.insert(
        "external-receipts-ledger.jcs.json".to_owned(),
        inputs.external_receipts_ledger_jcs.to_vec(),
    );

    if let Some(cas_dir) = inputs.cas_sha256_dir
        && cas_dir.exists()
    {
        let mut entries: Vec<PathBuf> = fs::read_dir(cas_dir)
            .map_err(|e| BackupError::Io(e.to_string()))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| BackupError::Io(e.to_string()))?
            .into_iter()
            .map(|e| e.path())
            // Only sealed blobs belong in the archive; the per-blob `<sha>.lock` files that
            // `LocalVaultCasAdapter` leaves beside them are runtime state, not content.
            .filter(|p| p.is_file() && p.extension().is_some_and(|ext| ext == "enc"))
            .collect();
        entries.sort();
        for blob_file in entries {
            let Some(file_name) = blob_file.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            if is_forbidden_retention_keyring_name(file_name) {
                continue;
            }
            let rel = format!("cas/sha256/{file_name}");
            validate_archive_entry_path(Path::new(&rel))?;
            let data = fs::read(&blob_file).map_err(|e| BackupError::Io(e.to_string()))?;
            cas_blobs_manifest.insert(rel.clone(), digest_bytes(&data));
            payload_files.insert(rel, data);
        }
    }

    if let Some(reg_dir) = inputs.regcontent_dir
        && reg_dir.exists()
    {
        let mut entries: Vec<PathBuf> = fs::read_dir(reg_dir)
            .map_err(|e| BackupError::Io(e.to_string()))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| BackupError::Io(e.to_string()))?
            .into_iter()
            .map(|e| e.path())
            .filter(|p| p.is_file() && p.extension().is_some_and(|ext| ext == "atcp"))
            .collect();
        entries.sort();
        for pack_file in entries {
            let Some(file_name) = pack_file.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            let rel = format!("regcontent/{file_name}");
            validate_archive_entry_path(Path::new(&rel))?;
            let data = fs::read(&pack_file).map_err(|e| BackupError::Io(e.to_string()))?;
            payload_files.insert(rel, data);
        }
    }

    {
        let (snapshot, _guard) = open_hardened_connection(
            &staging_db,
            backup_dek,
            true,
            SyncProfile::Normal,
            DeviceProfile::Desktop,
        )
        .map_err(|e| BackupError::QuickCheckFailed(e.to_string()))?;
        let cas = crate::local_vault_cas_adapter::LocalVaultCasAdapter::new(
            scratch.path(),
            backup_dek.clone(),
        )
        .map_err(|e| BackupError::Io(e.to_string()))?;
        archive::collect(
            &snapshot,
            source,
            &cas,
            &mut payload_files,
            &mut cas_blobs_manifest,
        )?;
    }
    scratch
        .close()
        .map_err(|e| BackupError::Io(e.to_string()))?;
    let cas_manifest = CasManifest {
        format_version: BACKUP_FORMAT_VERSION.to_owned(),
        blobs: cas_blobs_manifest,
    };
    let cas_manifest_bytes = canonicalize_jcs_bytes(&cas_manifest)
        .map_err(|e| BackupError::ManifestInvalid(e.to_string()))?;
    payload_files.insert("cas-manifest.jcs.json".to_owned(), cas_manifest_bytes);

    let mut entry_digests = BTreeMap::new();
    for (name, data) in &payload_files {
        if is_forbidden_retention_keyring_name(name) {
            return Err(BackupError::ForbiddenRetentionKeyring(name.clone()));
        }
        entry_digests.insert(name.clone(), digest_bytes(data));
    }

    let db_sha256_hex = entry_digests
        .get("db.axioma")
        .map(|d| d.sha256_hex.clone())
        .ok_or_else(|| BackupError::ManifestInvalid("missing db.axioma".into()))?;
    let keystore_sha256_hex = entry_digests
        .get("db.axioma.keystore")
        .map(|d| d.sha256_hex.clone())
        .ok_or_else(|| BackupError::ManifestInvalid("missing db.axioma.keystore".into()))?;
    let cas_manifest_sha256_hex = entry_digests
        .get("cas-manifest.jcs.json")
        .map(|d| d.sha256_hex.clone())
        .ok_or_else(|| BackupError::ManifestInvalid("missing cas-manifest.jcs.json".into()))?;

    let manifest = BackupManifest {
        format_version: BACKUP_FORMAT_VERSION.to_owned(),
        created_at_utc_ms: jiff::Timestamp::now().as_millisecond(),
        db_sha256_hex,
        keystore_sha256_hex,
        cas_manifest_sha256_hex,
        entries: entry_digests,
    };
    let manifest_bytes = canonicalize_jcs_bytes(&manifest)
        .map_err(|e| BackupError::ManifestInvalid(e.to_string()))?;

    if let Some(parent) = output_archive_path.parent()
        && !parent.exists()
    {
        fs::create_dir_all(parent).map_err(|e| BackupError::Io(e.to_string()))?;
    }
    let parent = output_archive_path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let mut tmp_archive =
        tempfile::NamedTempFile::new_in(parent).map_err(|e| BackupError::Io(e.to_string()))?;
    {
        let mut zip = ZipWriter::new(tmp_archive.as_file_mut());
        let opts = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);

        zip.start_file("backup-manifest.jcs.json", opts)
            .map_err(|e| BackupError::Io(e.to_string()))?;
        zip.write_all(&manifest_bytes)
            .map_err(|e| BackupError::Io(e.to_string()))?;

        for (name, data) in &payload_files {
            zip.start_file(name, opts)
                .map_err(|e| BackupError::Io(e.to_string()))?;
            zip.write_all(data)
                .map_err(|e| BackupError::Io(e.to_string()))?;
        }
        let finished = zip.finish().map_err(|e| BackupError::Io(e.to_string()))?;
        finished
            .sync_all()
            .map_err(|e| BackupError::Io(e.to_string()))?;
    }
    tmp_archive
        .persist(output_archive_path)
        .map_err(|e| BackupError::Io(e.to_string()))?;
    sync_dir_best_effort(parent);
    Ok(manifest)
}
