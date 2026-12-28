//! Product-agnostic Online Mode Migration engine isolating [`erp_sdk_store_pg`] and
//! [`erp_sdk_store_sqlite`] behind [`MigrationTableCatalog`] and [`PostCutoverVerifier`] SPIs.
//!
//! Strictly `#![forbid(unsafe_code)]`, 0 product tokens, 0 country tokens. This crate is the
//! sole Tier-1 boundary allowed to depend on both `axioma-store-pg` and `axioma-store-sqlite`.

#![forbid(unsafe_code)]

pub mod catalog;
pub mod digest_verifier;
pub mod orchestrator;

pub use catalog::{
    AxiomaBaselineMigrationCatalog, MigrationTableCatalog, MigrationTableMeta,
    NoopPostCutoverVerifier, PostCutoverCheck, PostCutoverVerifier,
};
pub use digest_verifier::{
    TableMerkleVerifier, hash_canonical_row_blake3, precompute_table_buckets, row_bucket_key,
    stringify_row_numbers, ulid_bucket_key, verify_pg_referential_integrity,
};
pub use orchestrator::{
    CATCHUP_TAIL_MAX_ROWS, CUTOVER_HARD_WATCHDOG_MS, CUTOVER_LOCK_TIMEOUT_MS,
    CUTOVER_SOFT_ABORT_MS, CUTOVER_STATEMENT_TIMEOUT_MS, CutoverOutcome, FaultInjectionHooks,
    MigrationDirection, MigrationEndpoint, MigrationReport, OnlineModeMigrationOrchestrator,
    SnapshotPackage, check_cutover_deadline, remaining_budget_ms, statement_cap_ms,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-mode-migration";
