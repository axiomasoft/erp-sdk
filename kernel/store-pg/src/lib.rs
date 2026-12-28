//! PostgreSQL 19.0 / `Pg18Compat` + `sqlx 0.9.1` storage kernel for Axioma Platform ERP SDK
//! (`#![forbid(unsafe_code)]`, 0 `rusqlite`, 0 `axioma-store-sqlite`, 0 product tokens).
//!
//! Provides:
//! - [`kernel`]: PII-free [`SanitizedDbError`] wrapping, leak-free per-tenant `HMAC-SHA256` CAS
//!   OIDs, and direct-port `lock_timeout` + `NOT VALID` safe migrator guards.
//! - [`pool_factory`]: Fail-closed `sqlx` pool factory with role profile enforcement & [`WorkerPool`].
//! - [`token_bucket`]: Per-org shared-pod OLTP concurrency shield ([`PerOrgTokenBucket`]).
//! - [`tenant_tx`]: 1-RTT 8-GUC [`TenantTx`] prologue + [`erp_sdk_ports::DualDbSqlTx`].
//! - [`outbox`]: Atomic `cmd_receipt` CAS + chunked transactional `sys_outbox` + [`PgCommandUnitOfWork`].
//! - [`placement_router`]: Generic PG pod routing (`WAIT FOR LSN` standby fallback & L1 route cache).
//! - [`sync`]: Late-locked `sys_tenant_sync_seq` / `sync_entity_changelog` delta-pull & resumable CAS.

#![forbid(unsafe_code)]

pub mod kernel;
pub mod outbox;
pub mod placement_router;
pub mod pool_factory;
pub mod sync;
pub mod tenant_tx;
pub mod token_bucket;

pub use kernel::{
    CAS_OID_HEX_LEN, KNOWN_POOLER_PORTS, PG_DIRECT_MIGRATOR_DEFAULT_PORT,
    PG_MIGRATOR_MAX_LOCK_TIMEOUT_MS, PgDirectMigratorConfig, PgNotValidConstraintPlan,
    compute_tenant_cas_oid, derive_tenant_cas_salt, sanitize_sqlx_error,
    sanitize_sqlx_error_without_sql, scrub_pg_driver_message, tenant_cas_object_path,
    validate_safe_ddl_statement,
};
pub use outbox::{
    ClaimReceiptPg19Outcome, IdempotentClaimOutcome, OutboxCursor, PgBoundOutbox,
    PgCommandUnitOfWork, PgOutboxStore, batch_insert_outbox_chunked,
    batch_insert_outbox_chunked_on_worker, begin_commit_cmd_receipt_pg19,
    begin_commit_cmd_receipt_scoped_pg19, claim_cmd_receipt_pg19, claim_cmd_receipt_scoped_pg19,
    claim_idempotency_lease_pg19, claim_idempotency_lease_scoped_pg19,
    complete_cmd_receipt_cas_pg19, complete_cmd_receipt_cas_scoped_pg19,
    compose_scoped_idempotency_key, enqueue_outbox_event_on_conn, list_pending_outbox_dynamic,
    list_pending_outbox_with_cursor, mark_cmd_receipt_ambiguous_pg19, probe_cmd_receipt_pg19,
    probe_cmd_receipt_scoped_pg19, record_cmd_receipt_wal_lsn_pg19, release_cmd_receipt_lease_pg19,
    release_cmd_receipt_lease_scoped_pg19, t07_safe_chunk_rows,
};
pub use placement_router::{
    DEFAULT_WAIT_FOR_LSN_TIMEOUT_MS, PlacementFreezeState, PlacementLookupPort, PlacementRouter,
    PodRoute, PodTierKind, ReadRouteTarget, acquire_consistent_ro_or_primary,
    normalize_pg19_wal_lsn, parse_valid_pg_lsn,
};
pub use pool_factory::{
    DataPlanePoolFactory, PgRoleBranding, PgStoreError, PoolFactoryConfig, PoolProfile, WorkerPool,
};
pub use sqlx::PgPool;
pub use sqlx::postgres::PgListener;
pub use sync::{
    CAS_CHUNK_BYTES, CasHeadState, CasUploadMeta, DELTA_PULL_MAX_LIMIT, DeltaItem, DeltaPage,
    OfflineOutboxPushItem, OfflinePushOutcome, OfflineSyncOperation, PullCursor, ResumableCasStore,
    SYNC_ENTITY_CHANGELOG_TABLE, SYNC_SEQUENCE_TABLE, SyncChangelogDraft, append_sync_changelog,
    assert_cloud_offline_allowed, assert_offline_push_command_admissible, bump_tenant_sync_seq,
    commit_tenant_tx_with_sync_seq, pull_tenant_deltas, push_outbox_t14_idempotent,
    validate_cas_blake3_hex, validate_cas_org_id, validate_cas_upload_id, verify_cas_chunk_blake3,
};
pub use tenant_tx::{
    ERR_PLG_MODULE_EPOCH_STALE, MAX_OLTP_STATEMENT_TIMEOUT_MS, MIN_OLTP_STATEMENT_TIMEOUT_MS,
    TenantPrologueCtx, TenantTx, TenantTxPrologue, begin_read_tx, begin_read_tx_on_conn,
    begin_read_tx_with_timeout, begin_write_tx, begin_write_tx_with_timeout,
    canonicalize_active_persona, capture_post_commit_wal_lsn, current_authz_valid_until_ms,
    map_sqlx_error, with_authz_valid_until_ms,
};
pub use token_bucket::{
    HARD_MAX_CONCURRENT_OLTP_PER_ORG, HARD_MAX_WAIT_MS_PER_ORG, PerOrgTokenBucket,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-store-pg";
