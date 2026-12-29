//! Standalone encrypted SQLite3MC storage kernel (`sqlite3mc 2.7.1` on SQLite `3.54.1`) for
//! Axioma Platform ERP SDK (`#![deny(unsafe_code)]`, 0 product tokens, 0 country tokens).
//!
//! Provides:
//! - [`branding`]: Product-agnostic [`StorageBranding`] (`.axlock`, `.axkeystore`, `.axbak`).
//! - [`kernel`]: Single-writer `BEGIN IMMEDIATE`, `VACUUM INTO` pre-backup, 12-step table rebuild
//!   guard, and PII-free [`sanitize_rusqlite_error`].
//! - [`storage_safety_gate`]: 4-step OS-level network/cloud FS & exclusive lockfile guard.
//! - [`os_secret_store`]: 5-OS [`erp_sdk_ports::OsSecretStorePort`] backends.
//! - [`three_slot_keystore`]: 3-slot canonical RFC 8785 JCS keystore (`XChaCha20-Poly1305` +
//!   `Argon2id` + 24-word BIP-39) and `ExternalRetentionKeyringPort`.
//! - [`standalone_db_opener`]: `sqlite3_key_v2` opener with 3 fail-closed barriers,
//!   `BEGIN IMMEDIATE` writer transactions, `DualDbSqlTx`, `shutdown_graceful`, and mobile
//!   `suspend_storage` (`0xdead10cc` guard).
//! - [`local_authority_anchor`] & [`authority_keychain`]: Ed25519-signed `seal.jcs` anti-clone
//!   and DR reconciliation.
//! - [`local_vault_cas_adapter`]: Local encrypted `FileCustodyPort` (`HKDF-SHA256`,
//!   `XChaCha20-Poly1305`, `423 Locked` WORM legal hold).
//! - [`encrypted_vacuum_backup`]: Self-contained encrypted backup (`VACUUM INTO`, Zip-Slip guard,
//!   CAS verification, optional post-restore hook).
//! - [`migration_cdc`]: Generic SQLite CDC, snapshot export, and `PRAGMA foreign_key_check`.

#![deny(unsafe_code)]

pub use axioma_tenant_sqlite;
pub mod authority_keychain;
pub mod branding;
pub mod encrypted_vacuum_backup;
pub mod kernel;
pub mod local_authority_anchor;
pub mod local_vault_cas_adapter;
pub mod migration_cdc;
pub mod os_secret_store;
pub mod standalone_db_opener;
pub mod storage_safety_gate;
pub mod three_slot_keystore;

pub use branding::StorageBranding;
pub use kernel::{
    MIN_MIGRATOR_BUSY_TIMEOUT_MS, SqliteMigrationBackup, create_vacuum_into_pre_backup,
    enforce_single_writer_immediate_sql, execute_12_step_table_rebuild, sanitize_rusqlite_error,
};
pub use rusqlite;

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-store-sqlite";
