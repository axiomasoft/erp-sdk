//! Generic atomic RFC 8785 JCS file persistence for signed privacy evidence.

use std::fs;
use std::io::Write;
use std::path::Path;

use erp_sdk_core::canonicalize_jcs_bytes;
use serde::Serialize;
use serde::de::DeserializeOwned;

use crate::pii_vault::types::PiiVaultError;

/// Loads and deserializes a JSON snapshot file from `path`.
pub fn load_json_evidence_file<T: DeserializeOwned>(
    path: &Path,
    kind: &str,
) -> Result<T, PiiVaultError> {
    let bytes = fs::read(path).map_err(|e| {
        PiiVaultError::WormHistoryUnverifiable(format!(
            "failed to read external {kind} '{}': {e}",
            path.display()
        ))
    })?;
    serde_json::from_slice(&bytes).map_err(|e| {
        PiiVaultError::WormHistoryUnverifiable(format!(
            "corrupted external {kind} '{}': {e}",
            path.display()
        ))
    })
}

/// Atomically writes `value` as canonical RFC 8785 JCS to `path` with file + directory `fsync`.
pub fn replace_jcs_atomic<T: Serialize + ?Sized>(
    path: &Path,
    value: &T,
    kind: &str,
) -> Result<(), PiiVaultError> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let storage = |e: std::io::Error| {
        PiiVaultError::Storage(format!("persist {kind} '{}': {e}", path.display()))
    };
    let jcs = canonicalize_jcs_bytes(value)
        .map_err(|e| PiiVaultError::Storage(format!("{kind} JCS encode: {e}")))?;
    fs::create_dir_all(parent).map_err(storage)?;
    #[cfg(unix)]
    let directory = fs::File::open(parent).map_err(storage)?;
    let mut tmp = tempfile::NamedTempFile::new_in(parent).map_err(storage)?;
    tmp.write_all(&jcs).map_err(storage)?;
    tmp.as_file().sync_all().map_err(storage)?;
    tmp.persist(path).map_err(|e| storage(e.error))?;
    #[cfg(unix)]
    directory.sync_all().map_err(storage)?;
    Ok(())
}
