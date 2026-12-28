//! Resumable 1 MiB chunked CAS store (`HEAD`, `PATCH` with `X-Chunk-Blake3`, data-first
//! `fsync`, full-blob BLAKE3 atomic promote, `GET Range` slicing, and strict tenant filesystem
//! isolation rejecting all traversal / malformed identifiers fail-closed).

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use erp_sdk_core::{PrefixedUlid, ProblemDetails};
use serde::{Deserialize, Serialize};

/// Resumable CAS chunk ceiling (`1 MiB`).
pub const CAS_CHUNK_BYTES: usize = 1_048_576;

/// Validates `org_id` strictly as a canonical `org_<ULID>` single path component.
pub fn validate_cas_org_id(org_id: &str) -> Result<(), ProblemDetails> {
    PrefixedUlid::parse_with_prefix("org", org_id).map_err(|_| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "invalid CAS organization identifier",
        )
    })?;
    Ok(())
}

/// Validates `upload_id` strictly as a single safe identifier (`1..=128` `[A-Za-z0-9_-]`, 0 dots/slashes).
pub fn validate_cas_upload_id(upload_id: &str) -> Result<(), ProblemDetails> {
    if upload_id.is_empty()
        || upload_id.len() > 128
        || !upload_id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
    {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "invalid CAS uploadId: only [A-Za-z0-9_-]{1,128} permitted",
        ));
    }
    Ok(())
}

/// Validates a 256-bit BLAKE3 hex digest strictly (`^[0-9a-fA-F]{64}$`) and returns lowercase hex.
pub fn validate_cas_blake3_hex(hex_str: &str) -> Result<String, ProblemDetails> {
    if hex_str.len() != 64 || !hex_str.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "invalid CAS BLAKE3 digest: expected exactly 64 hex characters",
        ));
    }
    Ok(hex_str.to_ascii_lowercase())
}

/// Verifies `X-Chunk-Blake3` and chunk size `1..=1 MiB` before persisting chunk bytes.
pub fn verify_cas_chunk_blake3(chunk: &[u8], expected_hex: &str) -> Result<(), &'static str> {
    if chunk.is_empty() || chunk.len() > CAS_CHUNK_BYTES {
        return Err("axioma.cas.invalid_chunk_size");
    }
    if expected_hex.len() != 64 || !expected_hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err("axioma.cas.chunk_blake3_mismatch");
    }
    let actual = blake3::hash(chunk).to_hex();
    if actual.as_str() != expected_hex.to_ascii_lowercase() {
        return Err("axioma.cas.chunk_blake3_mismatch");
    }
    Ok(())
}

/// Upload metadata tracked by [`ResumableCasStore`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CasUploadMeta {
    /// Owning org ID.
    pub org_id: String,
    /// Upload ID.
    pub upload_id: String,
    /// Expected full-blob BLAKE3 hex.
    pub expected_blake3_hex: String,
    /// Expected total byte size.
    pub total_bytes: u64,
    /// Confirmed durable byte offset (`Upload-Offset`).
    pub confirmed_offset: u64,
    /// Whether upload completed and promoted atomically.
    pub complete: bool,
}

/// `HEAD` status returned by [`ResumableCasStore::head_upload`].
pub type CasHeadState = CasUploadMeta;

type Session = Arc<Mutex<CasUploadMeta>>;

fn io_problem(err: std::io::Error) -> ProblemDetails {
    match err.kind() {
        std::io::ErrorKind::NotFound => {
            ProblemDetails::from_code("axioma.resource.not_found", "CAS object not found")
                .with_status(404)
        }
        std::io::ErrorKind::InvalidData => ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "expected a private regular CAS file",
        )
        .with_status(400),
        _ => ProblemDetails::from_code("axioma.infra.upstream_unavailable", err.to_string()),
    }
}

fn lock_problem<T>(_: std::sync::PoisonError<T>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.infra.upstream_unavailable", "CAS lock poisoned")
}

fn mismatch() -> ProblemDetails {
    ProblemDetails::from_code(
        "axioma.cas.chunk_blake3_mismatch",
        "CAS object length or BLAKE3 mismatch",
    )
    .with_status(409)
}

fn verify_blob(file: &mut File, len: u64, hash: &str) -> Result<(), ProblemDetails> {
    if file.metadata().map_err(io_problem)?.len() != len {
        return Err(mismatch());
    }
    file.rewind().map_err(io_problem)?;
    let mut hasher = blake3::Hasher::new();
    let count = std::io::copy(file, &mut hasher).map_err(io_problem)?;
    if count != len || hasher.finalize().to_hex().as_str() != hash {
        return Err(mismatch());
    }
    Ok(())
}

// All names here are single components constructed from validated IDs. Pin the
// directory for an entire operation so checking and opening cannot cross orgs.
struct OrgDir {
    #[cfg(unix)]
    dir: File,
    #[cfg(not(unix))]
    dir: PathBuf,
}

impl OrgDir {
    fn open(path: PathBuf) -> std::io::Result<Self> {
        #[cfg(unix)]
        {
            use rustix::fs::{Mode, OFlags, open};
            let dir = open(
                path,
                OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
                Mode::empty(),
            )?;
            Ok(Self { dir: dir.into() })
        }
        #[cfg(not(unix))]
        {
            if !fs::symlink_metadata(&path)?.is_dir() {
                return Err(std::io::ErrorKind::InvalidData.into());
            }
            Ok(Self { dir: path })
        }
    }

    fn file(&self, name: &str, write: bool) -> std::io::Result<File> {
        #[cfg(unix)]
        let file = {
            use rustix::fs::{Mode, OFlags, openat};
            let access = if write {
                OFlags::RDWR | OFlags::CREATE
            } else {
                OFlags::RDONLY
            };
            File::from(openat(
                &self.dir,
                name,
                access | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
                Mode::RUSR | Mode::WUSR,
            )?)
        };
        #[cfg(not(unix))]
        let file = {
            let path = self.dir.join(name);
            let mut opts = fs::OpenOptions::new();
            #[cfg(windows)]
            {
                use std::os::windows::fs::OpenOptionsExt;
                opts.custom_flags(0x0020_0000); // FILE_FLAG_OPEN_REPARSE_POINT
            }
            opts.create(write).read(true).write(write).open(path)?
        };
        let meta = file.metadata()?;
        if !meta.is_file() {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        #[cfg(unix)]
        if std::os::unix::fs::MetadataExt::nlink(&meta) != 1 {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        Ok(file)
    }

    fn discard_part(&self, part: &str) -> std::io::Result<()> {
        #[cfg(unix)]
        {
            rustix::fs::unlinkat(&self.dir, part, rustix::fs::AtFlags::empty())?;
            self.dir.sync_all()
        }
        #[cfg(not(unix))]
        fs::remove_file(self.dir.join(part))
    }

    fn promote(&self, part: &str, blob: &str) -> std::io::Result<()> {
        #[cfg(unix)]
        {
            rustix::fs::renameat(&self.dir, part, &self.dir, blob)?;
            self.dir.sync_all()
        }
        #[cfg(not(unix))]
        fs::rename(self.dir.join(part), self.dir.join(blob))
    }
}

/// Disk-backed resumable 1 MiB CAS upload & range download store (data-first `fsync`, receipt-second).
pub struct ResumableCasStore {
    root_dir: PathBuf,
    sessions: Mutex<HashMap<(String, String), Session>>,
}

impl ResumableCasStore {
    /// Creates a resumable CAS store rooted at `root_dir`.
    pub fn new(root_dir: impl Into<PathBuf>) -> Result<Self, String> {
        let root_dir = root_dir.into();
        fs::create_dir_all(&root_dir).map_err(|e| format!("cas dir create failed: {e}"))?;
        Ok(Self {
            root_dir: root_dir.canonicalize().map_err(|e| e.to_string())?,
            sessions: Mutex::new(HashMap::new()),
        })
    }

    fn org_dir_checked(&self, org_id: &str) -> Result<PathBuf, ProblemDetails> {
        validate_cas_org_id(org_id)?;
        let org_dir = self.root_dir.join(org_id);
        if org_dir.parent() != Some(self.root_dir.as_path()) {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "CAS org path escaped store root",
            ));
        }
        if let Ok(meta) = fs::symlink_metadata(&org_dir)
            && meta.file_type().is_symlink()
        {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "CAS org path escaped store root",
            ));
        }
        Ok(org_dir)
    }

    /// Rejects symlinks and files whose canonical path leaves `org_id`'s directory.
    fn open_blob(&self, org_id: &str, digest: &str) -> Result<File, ProblemDetails> {
        let hash = validate_cas_blake3_hex(digest)?;
        let dir = OrgDir::open(self.org_dir_checked(org_id)?).map_err(io_problem)?;
        dir.file(&format!("{hash}.blob"), false).map_err(io_problem)
    }

    /// Validated final blob path strictly confined inside `<root_dir>/<org_id>/<blake3_hex>.blob`.
    pub fn final_blob_path_checked(
        &self,
        org_id: &str,
        blake3_hex: &str,
    ) -> Result<PathBuf, ProblemDetails> {
        let org_dir = self.org_dir_checked(org_id)?;
        let clean_hex = validate_cas_blake3_hex(blake3_hex)?;
        let p = org_dir.join(format!("{clean_hex}.blob"));
        if p.parent() != Some(org_dir.as_path()) {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "CAS blob path escaped org directory",
            ));
        }
        Ok(p)
    }

    /// Returns the total byte length of a finalized blob strictly within `org_id`'s directory.
    pub fn blob_len(&self, org_id: &str, blake3_hex: &str) -> Result<u64, ProblemDetails> {
        Ok(self
            .open_blob(org_id, blake3_hex)?
            .metadata()
            .map_err(io_problem)?
            .len())
    }

    /// Initiates or deduplicates a resumable upload session.
    pub fn init_upload(
        &self,
        org_id: &str,
        upload_id: &str,
        expected_blake3_hex: &str,
        total_bytes: u64,
    ) -> Result<CasUploadMeta, ProblemDetails> {
        validate_cas_upload_id(upload_id)?;
        let clean_hex = validate_cas_blake3_hex(expected_blake3_hex)?;
        if total_bytes == 0 {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "CAS upload must contain at least one byte",
            )
            .with_status(400));
        }
        let dedup = match self.open_blob(org_id, &clean_hex) {
            Ok(mut file) => {
                verify_blob(&mut file, total_bytes, &clean_hex)?;
                true
            }
            Err(err) if err.status == 404 => false,
            Err(err) => return Err(err),
        };
        let key = (org_id.to_owned(), upload_id.to_owned());
        let session = self
            .sessions
            .lock()
            .map_err(lock_problem)?
            .entry(key)
            .or_insert_with(|| {
                Arc::new(Mutex::new(CasUploadMeta {
                    org_id: org_id.to_owned(),
                    upload_id: upload_id.to_owned(),
                    expected_blake3_hex: clean_hex.clone(),
                    total_bytes,
                    confirmed_offset: if dedup { total_bytes } else { 0 },
                    complete: dedup,
                }))
            })
            .clone();
        let meta = session.lock().map_err(lock_problem)?;
        if meta.expected_blake3_hex != clean_hex || meta.total_bytes != total_bytes {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "upload id already bound to different content",
            )
            .with_status(409));
        }
        // The completion may race the first filesystem lookup. Re-open
        // under the upload lock before acknowledging a missing final blob.
        if meta.complete && !dedup {
            verify_blob(
                &mut self.open_blob(org_id, &clean_hex)?,
                total_bytes,
                &clean_hex,
            )?;
        }
        Ok(meta.clone())
    }

    fn session(&self, org_id: &str, upload_id: &str) -> Result<Session, ProblemDetails> {
        validate_cas_org_id(org_id)?;
        validate_cas_upload_id(upload_id)?;
        self.sessions
            .lock()
            .map_err(lock_problem)?
            .get(&(org_id.to_owned(), upload_id.to_owned()))
            .cloned()
            .ok_or_else(|| {
                ProblemDetails::from_code("axioma.resource.not_found", "upload not found")
                    .with_status(404)
            })
    }

    /// Returns the last durable offset for an upload.
    pub fn head_upload(
        &self,
        org_id: &str,
        upload_id: &str,
    ) -> Result<CasHeadState, ProblemDetails> {
        Ok(self
            .session(org_id, upload_id)?
            .lock()
            .map_err(lock_problem)?
            .clone())
    }

    /// Serializes offset checks, writes and completion per upload, never across organizations.
    pub fn patch_chunk(
        &self,
        org_id: &str,
        upload_id: &str,
        offset: u64,
        chunk: &[u8],
        chunk_blake3_hex: &str,
    ) -> Result<CasUploadMeta, ProblemDetails> {
        let session = self.session(org_id, upload_id)?;
        verify_cas_chunk_blake3(chunk, chunk_blake3_hex)
            .map_err(|code| ProblemDetails::from_code(code, "CAS chunk validation failed"))?;
        let mut meta = session.lock().map_err(lock_problem)?;
        if meta.complete {
            return Ok(meta.clone());
        }
        let end = offset
            .checked_add(chunk.len() as u64)
            .ok_or_else(mismatch)?;
        if offset != meta.confirmed_offset || end > meta.total_bytes {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!(
                    "offset mismatch: got {offset}, expected {}",
                    meta.confirmed_offset
                ),
            )
            .with_status(409));
        }
        let path = self.org_dir_checked(org_id)?;
        fs::create_dir_all(&path).map_err(io_problem)?;
        let dir = OrgDir::open(path).map_err(io_problem)?;
        let part = format!("{upload_id}.part");
        let mut file = dir.file(&part, true).map_err(io_problem)?;
        if file.metadata().map_err(io_problem)?.len() < offset {
            meta.confirmed_offset = 0;
            return Err(mismatch());
        }
        file.seek(SeekFrom::Start(offset))
            .and_then(|_| file.write_all(chunk))
            .and_then(|_| file.set_len(end))
            .and_then(|_| file.sync_all())
            .map_err(io_problem)?;
        if end == meta.total_bytes {
            if let Err(err) = verify_blob(&mut file, end, &meta.expected_blake3_hex) {
                meta.confirmed_offset = 0;
                return Err(err);
            }
            let blob = format!("{}.blob", meta.expected_blake3_hex);
            drop(file);
            match dir.file(&blob, false) {
                Ok(mut existing) => {
                    verify_blob(&mut existing, end, &meta.expected_blake3_hex)?;
                    dir.discard_part(&part).map_err(io_problem)?;
                }
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
                    dir.promote(&part, &blob).map_err(io_problem)?;
                }
                Err(err) => return Err(io_problem(err)),
            }
            meta.complete = true;
        }
        meta.confirmed_offset = end;
        Ok(meta.clone())
    }

    /// Reads an inclusive byte range from a finalized blob.
    pub fn read_blob_slice(
        &self,
        org_id: &str,
        blake3_hex: &str,
        start: u64,
        end_inc: u64,
    ) -> Result<Vec<u8>, ProblemDetails> {
        let mut f = self.open_blob(org_id, blake3_hex)?;
        let len = f.metadata().map_err(io_problem)?.len();
        if start >= len || end_inc < start || end_inc >= len {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "range not satisfiable",
            )
            .with_status(416));
        }
        let count = usize::try_from(end_inc - start + 1).map_err(|_| mismatch())?;
        let mut buf = Vec::new();
        buf.try_reserve_exact(count).map_err(|_| {
            ProblemDetails::from_code("axioma.validation.invalid_payload", "CAS range too large")
                .with_status(416)
        })?;
        buf.resize(count, 0);
        f.seek(SeekFrom::Start(start))
            .and_then(|_| f.read_exact(&mut buf))
            .map_err(|e| {
                ProblemDetails::from_code("axioma.infra.upstream_unavailable", e.to_string())
            })?;
        Ok(buf)
    }
}

#[cfg(test)]
mod tests {
    use super::ResumableCasStore;

    #[test]
    fn cas_rejects_path_traversal_and_malformed_digests() -> Result<(), String> {
        let dir = std::env::temp_dir().join(format!("axioma-cas-iso-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let store = ResumableCasStore::new(&dir)?;
        let org_a = "org_01J00000000000000000000001";
        let org_b = "org_01J00000000000000000000002";
        let secret_hex = blake3::hash(b"org-b-secret").to_hex().to_string();

        // Write a real blob into org_b
        let m = store
            .init_upload(org_b, "up_secret", &secret_hex, 12)
            .map_err(|p| p.detail)?;
        assert!(!m.complete);
        let m2 = store
            .patch_chunk(org_b, "up_secret", 0, b"org-b-secret", &secret_hex)
            .map_err(|p| p.detail)?;
        assert!(m2.complete);

        // Org A tries traversal in upload_id and blob_id -> MUST be rejected with 400!
        let bad_up = store.init_upload(
            org_a,
            "../org_01J00000000000000000000002/x",
            &secret_hex,
            12,
        );
        assert!(bad_up.is_err());
        let bad_blob = store.read_blob_slice(org_a, &format!("../{org_b}/{secret_hex}"), 0, 5);
        assert!(bad_blob.is_err());
        let bad_len = store.blob_len(org_a, &format!("../{org_b}/{secret_hex}"));
        assert!(bad_len.is_err());
        let bad_hex = store.init_upload(org_a, "up_ok", "not-a-hex-digest", 10);
        assert!(bad_hex.is_err());
        let bad_org = store.init_upload("../escape", "up_ok", &secret_hex, 10);
        assert!(bad_org.is_err());

        let _ = std::fs::remove_dir_all(&dir);
        Ok(())
    }

    #[cfg(unix)]
    #[test]
    fn cas_refuses_symlink_that_escapes_the_org_directory() -> Result<(), String> {
        use std::os::unix::fs::symlink;

        let dir = std::env::temp_dir().join(format!(
            "axioma-cas-symlink-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map_err(|e| e.to_string())?
                .as_nanos()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let store = ResumableCasStore::new(&dir)?;
        let org_a = "org_01J00000000000000000000001";
        let org_b = "org_01J00000000000000000000002";
        let secret = b"org-b-secret-bytes";
        let secret_hex = blake3::hash(secret).to_hex().to_string();

        store
            .init_upload(org_b, "up_secret", &secret_hex, secret.len() as u64)
            .map_err(|p| p.detail)?;
        let done = store
            .patch_chunk(org_b, "up_secret", 0, secret, &secret_hex)
            .map_err(|p| p.detail)?;
        assert!(done.complete);

        let org_a_dir = dir.join(org_a);
        std::fs::create_dir_all(&org_a_dir).map_err(|e| e.to_string())?;
        let leaked_link = org_a_dir.join(format!("{secret_hex}.blob"));
        let real_blob = dir.join(org_b).join(format!("{secret_hex}.blob"));
        symlink(&real_blob, &leaked_link).map_err(|e| e.to_string())?;

        let end = u64::try_from(secret.len() - 1).map_err(|e| e.to_string())?;
        let leaked = store.read_blob_slice(org_a, &secret_hex, 0, end);
        assert!(
            leaked.is_err(),
            "org A must not read org B through a symlink blob, got {leaked:?}"
        );

        let outside = dir.join("outside-victim");
        std::fs::write(&outside, b"do-not-overwrite").map_err(|e| e.to_string())?;
        let part_link = org_a_dir.join("up_escape.part");
        symlink(&outside, &part_link).map_err(|e| e.to_string())?;
        let chunk = b"owned-chunk";
        let chunk_hex = blake3::hash(chunk).to_hex().to_string();
        store
            .init_upload(org_a, "up_escape", &chunk_hex, chunk.len() as u64)
            .map_err(|p| p.detail)?;
        let written = store.patch_chunk(org_a, "up_escape", 0, chunk, &chunk_hex);
        let victim = std::fs::read(&outside).map_err(|e| e.to_string())?;
        assert_eq!(
            victim, b"do-not-overwrite",
            "chunk write must not follow a symlink out of the org directory"
        );
        assert!(
            written.is_err(),
            "symlink part file must be rejected, got {written:?}"
        );

        let _ = std::fs::remove_dir_all(&dir);
        Ok(())
    }

    #[test]
    fn concurrent_chunks_only_advance_the_same_offset_once() -> Result<(), String> {
        let dir = tempfile::tempdir().map_err(|e| e.to_string())?;
        let store = ResumableCasStore::new(dir.path())?;
        let org = "org_01J00000000000000000000001";
        let digest = blake3::hash(b"abcd").to_hex().to_string();
        store
            .init_upload(org, "u", &digest, 4)
            .map_err(|p| p.detail)?;
        let chunk = blake3::hash(b"ab").to_hex().to_string();
        let start = std::sync::Barrier::new(2);
        let write = || {
            start.wait();
            store
                .patch_chunk(org, "u", 0, b"ab", &chunk)
                .map(|m| m.confirmed_offset)
                .map_err(|e| e.status)
        };
        std::thread::scope(|scope| {
            let other = scope.spawn(write);
            let mut offsets = [write(), other.join().unwrap()];
            offsets.sort();
            assert_eq!(offsets, [Ok(2), Err(409)]);
        });
        Ok(())
    }

    #[test]
    fn upload_identity_and_dedup_require_matching_digest_and_length() -> Result<(), String> {
        let dir = tempfile::tempdir().map_err(|e| e.to_string())?;
        let store = ResumableCasStore::new(dir.path())?;
        let org = "org_01J00000000000000000000001";
        let hash = |data: &[u8]| blake3::hash(data).to_hex().to_string();
        let digest = hash(b"abcd");
        store
            .init_upload(org, "u", &digest, 4)
            .map_err(|p| p.detail)?;
        assert!(store.init_upload(org, "u", &digest, 5).is_err());
        assert!(store.init_upload(org, "u", &hash(b"efgh"), 4).is_err());
        store
            .patch_chunk(org, "u", 0, b"xx", &hash(b"xx"))
            .map_err(|p| p.detail)?;
        assert!(store.patch_chunk(org, "u", 2, b"cd", &hash(b"cd")).is_err());
        assert_eq!(
            store
                .head_upload(org, "u")
                .map_err(|p| p.detail)?
                .confirmed_offset,
            0
        );
        store
            .patch_chunk(org, "u", 0, b"abcd", &digest)
            .map_err(|p| p.detail)?;
        assert_eq!(
            store
                .read_blob_slice(org, &digest, 1, 2)
                .map_err(|p| p.detail)?,
            b"bc"
        );
        assert!(
            store
                .init_upload(org, "dup", &digest, 4)
                .map_err(|p| p.detail)?
                .complete
        );
        assert!(store.init_upload(org, "wrong_size", &digest, 5).is_err());
        let path = store
            .final_blob_path_checked(org, &digest)
            .map_err(|p| p.detail)?;
        std::fs::write(&path, b"else").map_err(|e| e.to_string())?;
        assert!(store.init_upload(org, "corrupt", &digest, 4).is_err());
        std::fs::remove_file(path).map_err(|e| e.to_string())?;
        assert!(store.init_upload(org, "u", &digest, 4).is_err());
        Ok(())
    }
}
