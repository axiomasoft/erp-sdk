//! Universal, jurisdiction-neutral PII Vault engine parameterized by [`PiiVaultProfile`].
//!
//! Includes XChaCha20-Poly1305 envelope crypto, HKDF blind-index key derivation, in-memory
//! external retention keyring, pure `jiff` retention math, generic storage port & mandates,
//! zeroizing JSON payload partitioner, pluggable ledger sanitizer middleware, crash-safe
//! 5-phase destruction orchestrator, and fail-closed WORM replay & bundle migration.

pub mod blind_index;
pub mod domain_crypto;
pub mod envelope_crypto;
pub mod ledger_sanitizer;
pub mod profile;
pub mod records;
pub mod replay_and_bundle;
pub mod retention;
/// Zeroizing JSON value tree and RFC 8785 JCS serializer for sensitive PII payloads.
pub mod sensitive_value;
pub mod store_port;
pub mod subject_payload;
pub mod types;
pub mod vault_orchestrator;
pub mod vault_service;

pub use blind_index::{
    BlindIndexCanonicalizer, canonicalize_email, compute_blind_index_hmac_canonical,
    digits_to_string, extract_digits_allowing, is_valid_luhn_digits,
};
pub use domain_crypto::PiiCryptoDomain;
pub use envelope_crypto::{
    AadContextParts, DEK_LEN, InMemoryExternalRetentionKeyring, PiiEnvelopeCrypto, SubjectDekPair,
    XCHACHA_NONCE_LEN,
};
pub use ledger_sanitizer::{
    LedgerSanitizerPolicy, PII_LEAK_VIOLATION_CODE, PiiLeakFinding, PiiLedgerSanitizerMiddleware,
    sanitize_command_envelope_with_policy,
};
pub use profile::{
    BlindIndexInputPair, DestructionEvidenceBuilder, DestructionEvidenceInput,
    DestructionEvidenceMeta, PiiVaultProfile,
};
pub use records::{
    BlindIndexRecord, DestructionActRecord, RetentionHoldRecord, SubjectRecord, VaultCipherRecord,
    VaultKeyRecord,
};
pub use replay_and_bundle::{
    PiiVaultBundle, ReplayReport, SignedWormActEntry, SignedWormActHistory,
    WormDestructionHistorySink, export_pii_vault_bundle, import_pii_vault_bundle_and_reapply,
    reapply_post_cutoff_destruction_acts,
};
pub use retention::{
    check_full_shred_eligibility, check_full_shred_eligibility_raw,
    check_sod10_litigation_release_vs_shred, compute_act_retain_until,
    compute_candidate_30d_deadline, compute_release_retain_until, extend_retention_deadline,
    parse_iso_date, retention_bucket_for_iso_date, utc_date_from_epoch_secs,
};
pub use sensitive_value::{
    ZeroizingPiiValue, find_entry_str, serialize_zeroizing_object_jcs, upsert_zeroizing_entry,
};
pub use store_port::{
    ArchiveReadRequest, CreateSubjectInput, DestructionAuditAttribution, FencedDestructionState,
    LoadedSubjectState, OperationalReadRequest, PiiVaultAuthzContext, PiiVaultReadAuditEntry,
    PiiVaultStore, ScheduledRetentionMandate, SubjectPlaintextPayload,
};
pub use subject_payload::{
    SubjectSchemaPolicy, extract_zeroizing_str, partition_person_pii_payload_bytes_with_policy,
    validate_core_pii_has_no_operational_fields_with_policy,
};
pub use types::{
    CipherSlot, DEFAULT_DESTRUCTION_METHOD, DestructionSlot, KeySlot, PiiVaultError, VaultStatus,
};
pub use vault_orchestrator::{
    CrashBoundary, DestructionOpStage, DestructionOpState, DestructionOutcome, DestructionRequest,
    PiiDestructionOrchestrator, revoke_subject_keys,
};
pub use vault_service::{PiiVaultService, PreparedSubjectBundle};
