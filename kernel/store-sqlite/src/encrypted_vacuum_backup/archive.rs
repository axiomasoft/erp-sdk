//! Close the CAS manifest over the sealed artifacts in the exact VACUUM snapshot.
use super::*;
use crate::local_vault_cas_adapter::LocalVaultCasAdapter;
use erp_sdk_core::OrgId;

fn corrupt(e: impl ToString) -> BackupError {
    BackupError::CasBlobMissingOrCorrupt(e.to_string())
}
fn visit_legacy(
    conn: &Connection,
    mut consume: impl FnMut(&OrgId, &str, &str, &[u8]) -> Result<(), BackupError>,
) -> Result<(), BackupError> {
    let installed: bool = conn
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name='doc_archive_artifact')",
            [],
            |r| r.get(0),
        )
        .map_err(corrupt)?;
    if !installed {
        return Ok(());
    }
    let mut q=conn.prepare("SELECT DISTINCT a.org_id,a.blob_ref,lower(hex(a.artifact_sha256)),c.payload_bytes FROM doc_archive_artifact a LEFT JOIN custody_blob c ON c.org_id=a.org_id AND c.blob_ref=a.blob_ref").map_err(corrupt)?;
    let mut rows = q.query([]).map_err(corrupt)?;
    while let Some(row) = rows.next().map_err(corrupt)? {
        let org = OrgId::parse(&row.get::<_, String>(0).map_err(corrupt)?).map_err(corrupt)?;
        let blob: String = row.get(1).map_err(corrupt)?;
        let sha: String = row.get(2).map_err(corrupt)?;
        let bytes = hex::decode(row.get::<_, String>(3).map_err(corrupt)?).map_err(corrupt)?;
        if hex::encode(Sha256::digest(&bytes)) != sha || blob != format!("vault://sha256/{sha}") {
            return Err(corrupt("sealed digest mismatch"));
        }
        consume(&org, &sha, &format!("cas/sha256/{org}/{sha}.enc"), &bytes)?;
    }
    Ok(())
}

struct Seal {
    org: OrgId,
    sha: String,
    size: u64,
    hold: i64,
}

impl Seal {
    fn path(&self) -> String {
        format!("cas/sha256/{}/{}.enc", self.org, self.sha)
    }
    fn meta_prefix(&self) -> String {
        format!("cas/meta/{}/{}/", self.org, self.sha)
    }
}

// A repeated blob can appear in several documents. Restore the longest
// applicable retention and require an open hold if any manifest is open.
fn seals(conn: &Connection) -> Result<Option<Vec<Seal>>, BackupError> {
    let current: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pragma_table_info('doc_archive_artifact') WHERE name='sha256_hex')",
        [], |r| r.get(0)).map_err(corrupt)?;
    if !current {
        return Ok(None);
    }
    let mut statement = conn.prepare(
        "SELECT a.org_id,a.blob_ref,a.sha256_hex,a.size_bytes,
                max(coalesce(unixepoch(m.retain_until) + 86399, 9223372036854775807)), count(*) = count(m.id)
         FROM doc_archive_artifact a LEFT JOIN doc_archive_manifest m
           ON a.org_id=m.org_id AND a.manifest_id=m.id
         GROUP BY a.org_id,a.blob_ref,a.sha256_hex,a.size_bytes"
    ).map_err(corrupt)?;
    let mut rows = statement.query([]).map_err(corrupt)?;
    let mut items = Vec::new();
    while let Some(row) = rows.next().map_err(corrupt)? {
        let org = OrgId::parse(&row.get::<_, String>(0).map_err(corrupt)?).map_err(corrupt)?;
        let blob = erp_sdk_ports::CustodyBlobRef(row.get(1).map_err(corrupt)?);
        let sha = crate::local_vault_cas_adapter::parse_vault_sha256_uri(&blob).map_err(corrupt)?;
        if sha != row.get::<_, String>(2).map_err(corrupt)?
            || !row.get::<_, bool>(5).map_err(corrupt)?
        {
            return Err(corrupt("unbound sealed artifact"));
        }
        items.push(Seal {
            org,
            sha: sha.to_owned(),
            size: u64::try_from(row.get::<_, i64>(3).map_err(corrupt)?).map_err(corrupt)?,
            hold: row.get(4).map_err(corrupt)?,
        });
    }
    Ok(Some(items))
}

pub(super) fn collect(
    conn: &Connection,
    source: Option<&LocalVaultCasAdapter>,
    cas: &LocalVaultCasAdapter,
    files: &mut BTreeMap<String, Vec<u8>>,
    blobs: &mut BTreeMap<String, ArchiveEntryDigest>,
) -> Result<(), BackupError> {
    if let Some(items) = seals(conn)? {
        for item in items {
            let vault =
                source.ok_or_else(|| corrupt("sealed artifacts require the live custody vault"))?;
            let (bytes, meta) = vault
                .snapshot_blob(&item.org, &item.sha, item.size, item.hold)
                .map_err(corrupt)?;
            let encrypted = cas
                .encrypt_content(&item.org, &item.sha, &bytes)
                .map_err(corrupt)?;
            let digest = hex::encode(Sha256::digest(&meta));
            let header = cas
                .encrypt_content(&item.org, &digest, &meta)
                .map_err(corrupt)?;
            files.insert(format!("{}{digest}.enc", item.meta_prefix()), header);
            blobs.insert(item.path(), digest_bytes(&encrypted));
            files.insert(item.path(), encrypted);
        }
        return Ok(());
    }
    visit_legacy(conn, |org, sha, path, bytes| {
        let encrypted = cas.encrypt_content(org, sha, bytes).map_err(corrupt)?;
        blobs.insert(path.into(), digest_bytes(&encrypted));
        files.insert(path.into(), encrypted);
        Ok(())
    })
}
pub(super) fn verify(
    conn: &Connection,
    cas: &LocalVaultCasAdapter,
    entries: &BTreeMap<String, Vec<u8>>,
    manifest: &CasManifest,
) -> Result<(), BackupError> {
    if let Some(items) = seals(conn)? {
        for item in items {
            let path = item.path();
            let encrypted = entries
                .get(&path)
                .filter(|_| manifest.blobs.contains_key(&path))
                .ok_or_else(|| corrupt(&path))?;
            let prefix = item.meta_prefix();
            let mut matching = entries
                .range(prefix.clone()..)
                .take_while(|(k, _)| k.starts_with(&prefix));
            let (key, header) = matching
                .next()
                .ok_or_else(|| corrupt("missing custody metadata"))?;
            let digest = key[prefix.len()..]
                .strip_suffix(".enc")
                .ok_or_else(|| corrupt("invalid metadata path"))?;
            if digest.len() != 64 || matching.next().is_some() {
                return Err(corrupt("ambiguous custody metadata"));
            }
            let meta = cas
                .decrypt_content(&item.org, digest, header)
                .map_err(corrupt)?;
            cas.restore_sealed_blob(&item.org, &item.sha, encrypted, &meta, item.size, item.hold)
                .map_err(corrupt)?;
        }
        return Ok(());
    }
    visit_legacy(conn, |org, sha, path, bytes| {
        let encrypted = entries
            .get(path)
            .filter(|_| manifest.blobs.contains_key(path))
            .ok_or_else(|| corrupt(path))?;
        if cas.decrypt_content(org, sha, encrypted).map_err(corrupt)? != bytes {
            return Err(corrupt(path));
        }
        Ok(())
    })
}
