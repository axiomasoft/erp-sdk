use super::*;

/// Atomically writes `slot_state.json` (`tmp + fsync + rename + parent dir fsync` on POSIX).
pub fn commit_slot_state_atomic(state_path: &Path, state: &SlotState) -> std::io::Result<()> {
    if let Some(parent) = state_path.parent()
        && !parent.exists()
    {
        fs::create_dir_all(parent)?;
    }
    let tmp_path = state_path.with_file_name(format!(
        ".{}.{}.{}.tmp",
        state_path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("slot_state.json"),
        std::process::id(),
        LAUNCHER_TMP_COUNTER.fetch_add(1, Ordering::Relaxed)
    ));
    let bytes = canonicalize_jcs_bytes(state)
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
    {
        let mut f = File::create_new(&tmp_path)?;
        f.write_all(&bytes)?;
        f.sync_all()?;
    }
    atomic_replace_file(&tmp_path, state_path)
}

/// Reads persisted `slot_state.json`.
pub fn load_slot_state(state_path: &Path) -> Result<SlotState, LauncherError> {
    super::refuse_if_symlink(state_path)?;
    let bytes = fs::read(state_path).map_err(|e| LauncherError::Io(e.to_string()))?;
    serde_json::from_slice(&bytes).map_err(|e| LauncherError::Io(e.to_string()))
}

#[cfg(target_os = "windows")]
pub(super) fn atomic_replace_file(src: &Path, dst: &Path) -> std::io::Result<()> {
    std::fs::rename(src, dst)
}

#[cfg(not(target_os = "windows"))]
pub(super) fn atomic_replace_file(src: &Path, dst: &Path) -> std::io::Result<()> {
    std::fs::rename(src, dst)?;
    if let Some(parent) = dst.parent() {
        File::open(parent)?.sync_all()?;
    }
    Ok(())
}

/// macOS APFS atomic bundle swap (`renamex_np(RENAME_SWAP)` via safe `rustix::fs::renameat_with`).
#[cfg(target_os = "macos")]
pub fn macos_apfs_swap_bundles(active_app: &Path, next_app: &Path) -> std::io::Result<()> {
    use rustix::fs::{CWD, RenameFlags, renameat_with};
    renameat_with(CWD, active_app, CWD, next_app, RenameFlags::EXCHANGE)
        .map_err(std::io::Error::from)
}

/// Atomically points `<state_dir>/current` at `slots/slot_a` or `slots/slot_b`.
///
/// The link target is relative to `state_dir` (`slots/<slot>`). An absolute or cwd-relative
/// target would resolve against the symlink's directory and miss the slot when `state_dir`
/// itself is relative.
pub fn switch_current_pointer_atomic(
    state_dir: &Path,
    target_slot_dir: &Path,
) -> Result<(), LauncherError> {
    let slot_name = checked_slot(state_dir, target_slot_dir)?.dir_name();
    let link_target = Path::new("slots").join(slot_name);
    let current_path = state_dir.join("current");
    let tmp = state_dir.join(format!(
        ".current.{}.{}.tmp",
        std::process::id(),
        LAUNCHER_TMP_COUNTER.fetch_add(1, Ordering::Relaxed)
    ));

    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&link_target, &tmp)
            .map_err(|e| LauncherError::Io(e.to_string()))?;
        fs::rename(&tmp, &current_path).map_err(|e| LauncherError::Io(e.to_string()))?;
        File::open(state_dir)
            .and_then(|d| d.sync_all())
            .map_err(|e| LauncherError::Io(e.to_string()))?;
    }

    #[cfg(not(unix))]
    {
        {
            let mut f = File::create_new(&tmp).map_err(|e| LauncherError::Io(e.to_string()))?;
            f.write_all(link_target.to_string_lossy().as_bytes())
                .map_err(|e| LauncherError::Io(e.to_string()))?;
            f.sync_all().map_err(|e| LauncherError::Io(e.to_string()))?;
        }
        atomic_replace_file(&tmp, &current_path).map_err(|e| LauncherError::Io(e.to_string()))?;
    }

    Ok(())
}

/// Returns the SQLite WAL sidecar path (`<db_path>-wal`).
pub(super) fn wal_sidecar_path(base: &Path) -> PathBuf {
    let mut os = base.as_os_str().to_os_string();
    os.push("-wal");
    PathBuf::from(os)
}

/// Returns the SQLite SHM sidecar path (`<db_path>-shm`).
pub(super) fn shm_sidecar_path(base: &Path) -> PathBuf {
    let mut os = base.as_os_str().to_os_string();
    os.push("-shm");
    PathBuf::from(os)
}

/// Validates that `candidate_bin_rel_path` is strictly a safe relative path composed solely of
/// normal path segments (rejecting empty paths, NUL bytes, backslashes, absolute paths, `.`, `..`).
pub fn validate_candidate_bin_rel_path(
    candidate_bin_rel_path: &str,
) -> Result<PathBuf, LauncherError> {
    if candidate_bin_rel_path.is_empty()
        || candidate_bin_rel_path.contains('\0')
        || candidate_bin_rel_path.contains(['\\', ':'])
        || candidate_bin_rel_path
            .split('/')
            .any(|s| matches!(s, "" | "." | ".."))
    {
        return Err(LauncherError::InvalidCandidateBinaryPath(
            candidate_bin_rel_path.to_owned(),
        ));
    }
    let rel = Path::new(candidate_bin_rel_path);
    if rel.is_absolute() {
        return Err(LauncherError::InvalidCandidateBinaryPath(format!(
            "absolute path forbidden: '{candidate_bin_rel_path}'"
        )));
    }
    let mut normalized = PathBuf::new();
    let mut segment_count = 0usize;
    for comp in rel.components() {
        match comp {
            Component::Normal(seg) => {
                normalized.push(seg);
                segment_count += 1;
            }
            Component::ParentDir
            | Component::RootDir
            | Component::Prefix(_)
            | Component::CurDir => {
                return Err(LauncherError::InvalidCandidateBinaryPath(format!(
                    "non-normal path component forbidden: '{candidate_bin_rel_path}'"
                )));
            }
        }
    }
    if segment_count == 0 {
        return Err(LauncherError::InvalidCandidateBinaryPath(
            "empty relative candidate binary path".to_owned(),
        ));
    }
    Ok(normalized)
}

/// Resolves and verifies that `candidate_bin_rel_path` refers strictly to a regular non-symlink
/// file extracted from the TUF-verified archive inside `inactive_dir`, and re-verifies its
/// SHA-256 digest against the exact entry extracted from the verified bundle (`B3`).
pub(super) fn resolve_verified_candidate_bin_in_slot(
    inactive_dir: &Path,
    candidate_bin_rel_path: &str,
    extracted_files: &BTreeMap<PathBuf, [u8; 32]>,
) -> Result<PathBuf, LauncherError> {
    let normalized_rel = validate_candidate_bin_rel_path(candidate_bin_rel_path)?;
    let Some(expected_digest) = extracted_files.get(&normalized_rel) else {
        return Err(LauncherError::InvalidCandidateBinaryPath(format!(
            "candidate binary '{}' was not part of the TUF-verified .aup bundle",
            normalized_rel.display()
        )));
    };
    let joined = inactive_dir.join(&normalized_rel);
    let meta = fs::symlink_metadata(&joined).map_err(|_| {
        LauncherError::InvalidCandidateBinaryPath(format!(
            "candidate binary missing in slot: {}",
            joined.display()
        ))
    })?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return Err(LauncherError::InvalidCandidateBinaryPath(format!(
            "candidate binary must be a regular non-symlink file inside slot: {}",
            joined.display()
        )));
    }
    let canon_slot =
        fs::canonicalize(inactive_dir).map_err(|e| LauncherError::Io(e.to_string()))?;
    let canon_bin = fs::canonicalize(&joined).map_err(|e| LauncherError::Io(e.to_string()))?;
    if !canon_bin.starts_with(&canon_slot) || canon_bin == canon_slot {
        return Err(LauncherError::InvalidCandidateBinaryPath(format!(
            "canonical candidate binary '{}' escapes slot '{}'",
            canon_bin.display(),
            canon_slot.display()
        )));
    }
    let on_disk = fs::read(&canon_bin).map_err(|e| LauncherError::Io(e.to_string()))?;
    let actual_digest: [u8; 32] = Sha256::digest(&on_disk).into();
    if &actual_digest != expected_digest {
        return Err(TufVerifyError::DigestMismatch {
            expected: hex::encode(expected_digest),
            actual: hex::encode(actual_digest),
        }
        .into());
    }
    Ok(canon_bin)
}

/// Reads which [`SlotId`] the persisted `<state_dir>/current` pointer currently targets.
///
/// The pointer must resolve lexically to `<state_dir>/slots/slot_a` or `slot_b`. A link whose
/// last component is `slot_a` but which lives outside `slots/` is rejected.
pub fn read_current_pointer_slot(state_dir: &Path) -> Result<Option<SlotId>, LauncherError> {
    let current_path = state_dir.join("current");
    let target_path = {
        #[cfg(unix)]
        {
            match fs::read_link(&current_path) {
                Ok(p) => p,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
                Err(e) => return Err(LauncherError::Io(e.to_string())),
            }
        }
        #[cfg(not(unix))]
        {
            super::refuse_if_symlink(&current_path)?;
            match fs::read_to_string(&current_path) {
                Ok(s) => PathBuf::from(s.trim()),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
                Err(e) => return Err(LauncherError::Io(e.to_string())),
            }
        }
    };
    // Relative targets are resolved from the directory that contains `current`.
    let resolved = if target_path.is_absolute() {
        target_path
    } else {
        state_dir.join(target_path)
    };
    checked_slot(state_dir, &resolved).map(Some)
}

// Compare complete paths without collapsing parent segments across a link.
// The base supplied by the caller may itself be relative (including "../").
fn checked_slot(state_dir: &Path, target: &Path) -> Result<SlotId, LauncherError> {
    let slots = state_dir.join("slots");
    super::refuse_if_symlink(&slots)?;
    for slot in [SlotId::SlotA, SlotId::SlotB] {
        let candidate = slots.join(slot.dir_name());
        if target == candidate
            || (target.is_absolute()
                && !candidate.is_absolute()
                && std::path::absolute(&candidate).is_ok_and(|abs| target == abs))
        {
            super::refuse_if_symlink(&candidate)?;
            if candidate.is_dir() {
                return Ok(slot);
            }
        }
    }
    Err(LauncherError::Io(format!(
        "invalid or missing slot directory: {}",
        target.display()
    )))
}

#[cfg(all(test, unix))]
mod tests {
    use std::fs;
    use std::os::unix::fs::symlink;
    use std::path::PathBuf;
    use std::time::Duration;

    use super::read_current_pointer_slot;
    use crate::slot_ab_coordinator::{LauncherUpdateMode, SlotAbCoordinator};

    #[test]
    fn slot_symlink_current_pointer_rejects_outside_target()
    -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let state = dir.path();
        let outside = dir.path().join("outside");
        fs::create_dir_all(outside.join("slot_a"))?;
        symlink(outside.join("slot_a"), state.join("current"))?;

        let result = read_current_pointer_slot(state);
        assert!(
            result.is_err(),
            "current -> outside/slot_a must not count as Slot A, got {result:?}"
        );
        Ok(())
    }

    #[test]
    fn slot_symlink_relative_state_dir_current_resolves_to_slot()
    -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir_in(".")?;
        let rel = PathBuf::from(temp.path().file_name().ok_or("missing name")?);
        let coord = SlotAbCoordinator::new(
            &rel,
            LauncherUpdateMode::SelfManagedSlots,
            Duration::from_secs(1),
        );
        coord.initialize_baseline("1.0.0")?;
        assert_eq!(read_current_pointer_slot(&rel)?, Some(super::SlotId::SlotA));
        let resolved = fs::canonicalize(rel.join("current"))?;
        let expected = fs::canonicalize(rel.join("slots/slot_a"))?;
        assert_eq!(resolved, expected);
        Ok(())
    }

    #[test]
    fn current_requires_an_existing_slot_and_no_parent_steps()
    -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let state = temp.path();
        symlink("slots/slot_a", state.join("current"))?;
        assert!(read_current_pointer_slot(state).is_err());
        fs::remove_file(state.join("current"))?;
        fs::create_dir_all(state.join("slots/slot_a"))?;
        symlink("other/../slots/slot_a", state.join("current"))?;
        assert!(read_current_pointer_slot(state).is_err());
        Ok(())
    }
}
