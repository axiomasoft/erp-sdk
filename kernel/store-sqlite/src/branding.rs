//! Product-agnostic storage branding configuration for local SQLite3MC files.
//!
//! Defaults to canonical Axioma v2 extensions (`.axlock`, `.axkeystore`, `.axbak`) while
//! allowing downstream vertical products to override extensions and archive labels for
//! backward compatibility with existing installations.

use std::path::{Path, PathBuf};

/// Product-configurable filenames, extensions, and format tags for local SQLite storage.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StorageBranding {
    /// Lock file suffix appended to canonical DB path (default: `".axlock"`).
    pub lock_ext: String,
    /// 3-slot keystore suffix appended to DB path (default: `".axkeystore"`).
    pub keystore_ext: String,
    /// Encrypted backup archive suffix (default: `".axbak"`).
    pub backup_ext: String,
    /// Temporary backup directory prefix used during atomic restore swaps.
    pub restore_prev_prefix: String,
    /// Embedded database filename inside encrypted backup archives (default: `"db.axioma"`).
    pub archive_db_entry: String,
    /// Embedded keystore filename inside encrypted backup archives (default: `"db.axioma.keystore"`).
    pub archive_keystore_entry: String,
    /// Backup format version identifier (default: `"axioma.backup.v1"`).
    pub backup_format_version: String,
    /// Authority seal filename (default: `"seal.jcs"`).
    pub seal_filename: String,
    /// Product/application namespace for OS secret store service names (default: `"axioma"`).
    pub app_namespace: String,
}

impl StorageBranding {
    /// Canonical Layer-0 Axioma platform storage branding (`.axlock`, `.axkeystore`, `.axbak`).
    #[must_use]
    pub fn axioma_default() -> Self {
        Self {
            lock_ext: ".axlock".to_owned(),
            keystore_ext: ".axkeystore".to_owned(),
            backup_ext: ".axbak".to_owned(),
            restore_prev_prefix: ".axioma_restore_prev_".to_owned(),
            archive_db_entry: "db.axioma".to_owned(),
            archive_keystore_entry: "db.axioma.keystore".to_owned(),
            backup_format_version: "axioma.backup.v1".to_owned(),
            seal_filename: "seal.jcs".to_owned(),
            app_namespace: "axioma".to_owned(),
        }
    }

    /// Computes `<canonical_db_path><lock_ext>`.
    #[must_use]
    pub fn lock_path_for(&self, canonical_db_path: &Path) -> PathBuf {
        let mut os = canonical_db_path.as_os_str().to_os_string();
        os.push(&self.lock_ext);
        PathBuf::from(os)
    }

    /// Computes `<db_path><keystore_ext>`.
    #[must_use]
    pub fn keystore_path_for(&self, db_path: &Path) -> PathBuf {
        let mut os = db_path.as_os_str().to_os_string();
        os.push(&self.keystore_ext);
        PathBuf::from(os)
    }
}

impl Default for StorageBranding {
    fn default() -> Self {
        Self::axioma_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn axioma_default_branding_builds_expected_paths() {
        let b = StorageBranding::axioma_default();
        assert_eq!(
            b.lock_path_for(Path::new("/var/data/org.db")),
            PathBuf::from("/var/data/org.db.axlock")
        );
        assert_eq!(
            b.keystore_path_for(Path::new("/var/data/org.db")),
            PathBuf::from("/var/data/org.db.axkeystore")
        );
        assert_eq!(b.backup_ext, ".axbak");
    }
}
