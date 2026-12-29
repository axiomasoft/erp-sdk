//! Backend-agnostic async [`PiiVaultStore`] storage trait and service request/audit DTOs.

mod mandates;
pub use mandates::ScheduledRetentionMandate;

use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use erp_sdk_core::{ActorId, ActorKind, OrgId, canonicalize_jcs_bytes};
use erp_sdk_ports::{BoxFuture, HumanActorProof};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use zeroize::{Zeroize, ZeroizeOnDrop, Zeroizing};

use crate::pii_vault::domain_crypto::PiiCryptoDomain;
use crate::pii_vault::profile::PiiVaultProfile;
use crate::pii_vault::records::{
    BlindIndexRecord, DestructionActRecord, RetentionHoldRecord, SubjectRecord, VaultCipherRecord,
    VaultKeyRecord,
};
use crate::pii_vault::types::{CipherSlot, DestructionSlot, PiiVaultError};

/// Plaintext core and operational PII payloads encrypted into separate DEK slots.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct SubjectPlaintextPayload {
    /// Core statutory payload encrypted under `CORE_STATUTORY_DEK` (`CORE_PII`).
    pub core_pii_json: Vec<u8>,
    /// Operational payload encrypted under `OPT_OPERATIONAL_DEK` (`OPERATIONAL_PII`).
    pub operational_pii_json: Vec<u8>,
}

/// Input for creating a new PII vault subject with independent CORE & OPT DEKs and blind indexes.
#[derive(Debug, Clone)]
pub struct CreateSubjectInput<P: PiiVaultProfile> {
    /// Organization ID.
    pub org_id: OrgId,
    /// Subject ULID (`pii_...`).
    pub subject_id: String,
    /// Optional linked `party_party.id`.
    pub party_id: Option<String>,
    /// Category.
    pub subject_category: P::SubjectCategory,
    /// Highest retention basis.
    pub max_retention_basis: P::RetentionBasis,
    /// Optional known deadline (`YYYY-MM-DD`; `None` permitted only when hold flag is true).
    pub effective_retain_until: Option<String>,
    /// Statutory retention hold flag.
    pub active_statutory_hold: bool,
    /// Litigation hold flag.
    pub litigation_hold: bool,
    /// Core statutory plaintext JSON bytes (zeroized on drop).
    pub core_pii_json: Zeroizing<Vec<u8>>,
    /// Operational plaintext JSON bytes (zeroized on drop).
    pub operational_pii_json: Zeroizing<Vec<u8>>,
    /// Blind index entries `(field_kind, raw_value)` (raw values zeroized on drop).
    pub blind_index_fields: Vec<(P::BlindIndexFieldKind, Zeroizing<String>)>,
    /// KEK version (`>= 1`).
    pub kek_version: u32,
    /// Active blind-index key versions `(index_key_version, key_32_bytes)` (zeroized on drop).
    pub active_index_keys: Vec<(u32, Zeroizing<[u8; 32]>)>,
    /// Creation UTC epoch ms.
    pub created_at_ms: i64,
    /// ISO date used to pick quarterly bucket when `effective_retain_until` is `None`.
    pub creation_date_utc: String,
}

/// Explicit audit attribution recorded in `sys_audit_record` on PII destruction.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DestructionAuditAttribution {
    /// Executing actor kind (`Human` for interactive revocation, `Service` for scheduled expiry).
    pub actor_kind: ActorKind,
    /// Executing actor identifier (`usr_...` or `svc_retention_scheduler`).
    pub actor_id: String,
    /// Authorizing human officer ID recorded in `sys_audit_record.initiator_user_id`.
    pub initiator_user_id: String,
}

impl DestructionAuditAttribution {
    /// Human-initiated interactive destruction attribution.
    #[must_use]
    pub fn human(actor_id: impl Into<String>) -> Self {
        let id = actor_id.into();
        Self {
            actor_kind: ActorKind::Human,
            actor_id: id.clone(),
            initiator_user_id: id,
        }
    }

    /// Scheduled automated retention-expiry service attribution backed by a verified officer mandate.
    #[must_use]
    pub fn scheduled_service(
        service_actor_id: impl Into<String>,
        authorizing_officer_id: impl Into<String>,
    ) -> Self {
        Self {
            actor_kind: ActorKind::Service,
            actor_id: service_actor_id.into(),
            initiator_user_id: authorizing_officer_id.into(),
        }
    }

    /// Lowercase SQL `sys_audit_record.actor_kind` string.
    #[must_use]
    pub fn actor_kind_sql(&self) -> &'static str {
        match self.actor_kind {
            ActorKind::Human => "human",
            ActorKind::Service => "service",
            ActorKind::Ai => "ai",
        }
    }
}

/// Server-verified caller authorization context for PII vault operations.
#[derive(Debug, Clone)]
pub struct PiiVaultAuthzContext {
    /// Tenant organization ID.
    pub org_id: OrgId,
    /// Authenticated actor ID (`usr_...` / `ai_...`).
    pub actor_id: String,
    /// Actor kind (`Human`, `Ai`, `Service`).
    pub actor_kind: ActorKind,
    /// Whether caller holds `pii.subject.read`.
    pub can_read_subject: bool,
    /// Whether caller holds `pii.statutory_archive.read`.
    pub can_read_statutory_archive: bool,
    /// Whether caller holds `pii.subject.shred`.
    pub can_shred_subject: bool,
    /// Verified `HumanActorProof` when step-up MFA succeeded.
    pub human_proof: Option<HumanActorProof>,
    /// Current server UTC epoch seconds.
    pub now_epoch_secs: i64,
}

impl PiiVaultAuthzContext {
    /// Checks `HumanActorProof` presence, actor match, and freshness (`<= 300s`).
    pub fn verify_human_mfa(&self, ability_key: &str) -> Result<(), PiiVaultError> {
        let Some(ref proof) = self.human_proof else {
            return Err(PiiVaultError::Forbidden(format!(
                "{ability_key} requires verified HumanActorProof (step-up MFA)"
            )));
        };
        if proof.actor_user_id.as_str() != self.actor_id {
            return Err(PiiVaultError::Forbidden(
                "HumanActorProof actor_user_id does not match authenticated caller".to_owned(),
            ));
        }
        if !proof.is_valid_at(self.now_epoch_secs) {
            return Err(PiiVaultError::Forbidden(
                "HumanActorProof is expired or invalid".to_owned(),
            ));
        }
        Ok(())
    }

    /// Checks `pii.subject.shred` authorization (`ai_forbidden = true` + `HumanActorProof`).
    pub fn verify_shred_actor_and_mfa(&self) -> Result<(), PiiVaultError> {
        if self.actor_kind == ActorKind::Ai {
            return Err(PiiVaultError::AiExecutionForbidden(
                "pii.subject.shred is ai_forbidden = true (human execution only)".to_owned(),
            ));
        }
        if !self.can_shred_subject {
            return Err(PiiVaultError::Forbidden(
                "missing pii.subject.shred ability".to_owned(),
            ));
        }
        self.verify_human_mfa("pii.subject.shred")
    }
}

/// Request to read operational/active subject PII.
#[derive(Debug, Clone)]
pub struct OperationalReadRequest {
    /// Target subject ID.
    pub subject_id: String,
    /// Target cipher slot (`CORE_PII` or `OPERATIONAL_PII`).
    pub cipher_slot: CipherSlot,
    /// Correlation ID for `authz_read_audit`.
    pub correlation_id: String,
}

/// Request to read statutory archive `CORE_PII` of a `RESTRICTED_LEGAL_HOLD` subject.
#[derive(Debug, Clone)]
pub struct ArchiveReadRequest<P: PiiVaultProfile> {
    /// Target subject ID.
    pub subject_id: String,
    /// Allowed statutory purpose (mandatory!).
    pub statutory_purpose: P::ArchivePurpose,
    /// Correlation ID for `authz_read_audit`.
    pub correlation_id: String,
}

/// Durable `authz_read_audit` entry recorded BEFORE plaintext leaves the vault.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PiiVaultReadAuditEntry {
    /// Organization ID.
    pub org_id: String,
    /// Actor ID.
    pub actor_id: String,
    /// Subject ID (`pii_...`, 0 raw PII!).
    pub subject_id: String,
    /// Cipher slot accessed.
    pub cipher_slot: CipherSlot,
    /// Ability used (`pii.subject.read` or `pii.statutory_archive.read`).
    pub ability_key: String,
    /// Optional statutory archive purpose label.
    pub statutory_purpose: Option<String>,
    /// Correlation ID.
    pub correlation_id: String,
    /// UTC epoch ms.
    pub recorded_at_ms: i64,
}

/// Loaded tuple for a subject's full vault state.
pub type LoadedSubjectState<P> = (
    SubjectRecord<P>,
    Vec<VaultKeyRecord>,
    Vec<VaultCipherRecord>,
    Vec<RetentionHoldRecord<P>>,
);

/// Loaded tuple returned after fencing a destruction operation under subject lock.
pub type FencedDestructionState<P> = (
    SubjectRecord<P>,
    Vec<VaultKeyRecord>,
    Vec<RetentionHoldRecord<P>>,
);

/// Backend-agnostic async storage port implemented by PostgreSQL 19 and SQLite STRICT stores.
pub trait PiiVaultStore<P: PiiVaultProfile>: Send + Sync {
    /// Inserts subject, both DEK rows, both AEAD cipher rows, and blind indexes atomically.
    fn insert_subject_bundle<'a>(
        &'a self,
        subject: &'a SubjectRecord<P>,
        keys: &'a [VaultKeyRecord],
        ciphers: &'a [VaultCipherRecord],
        blind_indexes: &'a [BlindIndexRecord<P>],
    ) -> BoxFuture<'a, Result<(), PiiVaultError>>;

    /// Loads subject, keys, ciphers, and holds for `(org_id, subject_id)`.
    fn load_subject_state<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
    ) -> BoxFuture<'a, Result<LoadedSubjectState<P>, PiiVaultError>>;

    /// Loads an existing WORM destruction act by `(org_id, subject_id, destroyed_slot)`.
    fn load_destruction_act<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
        slot: DestructionSlot,
    ) -> BoxFuture<'a, Result<Option<DestructionActRecord<P>>, PiiVaultError>>;

    /// Persists a durable `authz_read_audit` entry atomically; failure MUST deny disclosure!
    fn record_read_audit_durable<'a>(
        &'a self,
        entry: &'a PiiVaultReadAuditEntry,
    ) -> BoxFuture<'a, Result<(), PiiVaultError>>;

    /// Registers an event-driven retention hold under the subject lock.
    fn register_retention_hold<'a>(
        &'a self,
        hold: &'a RetentionHoldRecord<P>,
    ) -> BoxFuture<'a, Result<SubjectRecord<P>, PiiVaultError>>;

    /// Releases an open hold under the subject lock and extends `effective_retain_until`.
    fn release_retention_hold<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
        hold_id: &'a str,
        released_by_actor_id: &'a str,
        release_year: i16,
        released_at_ms: i64,
    ) -> BoxFuture<'a, Result<SubjectRecord<P>, PiiVaultError>>;

    /// Phase 1 of crash-safe destruction: locks subject row and persists durable fence.
    #[allow(clippy::too_many_arguments)]
    fn fence_destruction_operation<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
        slot: DestructionSlot,
        shred_actor_id: &'a str,
        candidate_op_id: &'a str,
        initial_state_json: &'a str,
        today_utc_iso: &'a str,
    ) -> BoxFuture<'a, Result<FencedDestructionState<P>, PiiVaultError>>;

    /// Updates durable `pending_op_state_json` after an irreversible external step.
    fn save_pending_op_state<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
        operation_id: &'a str,
        state_json: &'a str,
    ) -> BoxFuture<'a, Result<(), PiiVaultError>>;

    /// Phase 4 final guarded transaction committing terminal destruction state and WORM act.
    fn commit_destruction_guarded<'a>(
        &'a self,
        act: &'a DestructionActRecord<P>,
        destroyed_at_ms: i64,
        journal_payload_jcs: &'a str,
        correlation_id: &'a str,
        audit_attribution: &'a DestructionAuditAttribution,
    ) -> BoxFuture<'a, Result<SubjectRecord<P>, PiiVaultError>>;

    /// Loads all blind index rows for `(org_id, subject_id)`.
    fn load_subject_blind_indexes<'a>(
        &'a self,
        org_id: &'a str,
        subject_id: &'a str,
    ) -> BoxFuture<'a, Result<Vec<BlindIndexRecord<P>>, PiiVaultError>>;

    /// Searches blind indexes for `(org_id, field_kind, hmac_sha256_hex)`.
    fn lookup_subjects_by_blind_index<'a>(
        &'a self,
        org_id: &'a str,
        field_kind: P::BlindIndexFieldKind,
        hmac_sha256_hex: &'a str,
    ) -> BoxFuture<'a, Result<Vec<String>, PiiVaultError>>;

    /// Replays a verified post-cutoff WORM destruction act idempotently on a restored DB.
    fn replay_verified_destruction_act<'a>(
        &'a self,
        act: &'a DestructionActRecord<P>,
        journal_payload_jcs: &'a str,
    ) -> BoxFuture<'a, Result<bool, PiiVaultError>>;

    /// Lists subjects eligible for scheduled expiry.
    fn list_expired_subject_ids<'a>(
        &'a self,
        org_id: &'a str,
        today_utc_iso: &'a str,
    ) -> BoxFuture<'a, Result<Vec<String>, PiiVaultError>>;

    /// Lists all committed destruction acts for `org_id`.
    fn list_committed_destruction_acts<'a>(
        &'a self,
        org_id: &'a str,
    ) -> BoxFuture<'a, Result<Vec<DestructionActRecord<P>>, PiiVaultError>>;
}
