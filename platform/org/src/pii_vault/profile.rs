//! Vertical/jurisdiction profile SPI for the universal PII Vault engine.

use std::fmt::Debug;
use std::hash::Hash;

use erp_sdk_core::OrgId;
use erp_sdk_ports::{BoxFuture, CustodyBlobRef, DocumentRenderPort, FileCustodyPort};
use serde::Serialize;
use serde::de::DeserializeOwned;
use zeroize::Zeroizing;

use crate::pii_vault::domain_crypto::PiiCryptoDomain;
use crate::pii_vault::types::{DestructionSlot, PiiVaultError};

/// Jurisdiction-neutral metadata extracted from a built destruction evidence bundle.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DestructionEvidenceMeta {
    /// Custody blob reference for the rendered PDF/A destruction act.
    pub pdfa_blob_ref: CustodyBlobRef,
    /// Custody blob reference for the detached electronic signature.
    pub signature_blob_ref: CustodyBlobRef,
    /// Custody blob reference for the journal extract.
    pub journal_extract_blob_ref: CustodyBlobRef,
    /// SHA-256 hex digest of the rendered PDF/A bytes.
    pub pdfa_sha256_hex: String,
    /// SHA-256 hex digest of the signature bytes.
    pub signature_sha256_hex: String,
    /// Canonical RFC 8785 JCS journal extract string.
    pub journal_extract_jcs: String,
    /// Mandatory act retention deadline (`YYYY-MM-DD`).
    pub retain_act_until: String,
}

/// Input handed to [`DestructionEvidenceBuilder::build_and_custody`] during Phase 3.
#[derive(Debug, Clone)]
pub struct DestructionEvidenceInput<P: PiiVaultProfile> {
    /// Organization ID.
    pub org_id: OrgId,
    /// Durable operation ID.
    pub operation_id: String,
    /// Act number string.
    pub act_number: String,
    /// Target subject ID.
    pub subject_id: String,
    /// Destroyed key slot scope.
    pub destroyed_slot: DestructionSlot,
    /// Combined SHA-256 hex digest of destroyed DEK(s).
    pub destroyed_key_sha256: String,
    /// Profile-specific destruction reason code.
    pub reason_code: P::DestructionReasonCode,
    /// UTC calendar date (`YYYY-MM-DD`).
    pub destroyed_date_utc: String,
    /// UTC ISO-8601 timestamp.
    pub destroyed_at_utc_iso: String,
    /// Paired audit record ID.
    pub journal_audit_record_id: String,
    /// Profile-specific signer descriptors.
    pub signers: Vec<P::Signer>,
}

/// Async Phase-3 hook building, signing, and storing statutory destruction evidence in custody.
pub trait DestructionEvidenceBuilder<P: PiiVaultProfile>: Send + Sync {
    /// Renders, signs, stores in `custody`, and returns verified profile-specific evidence.
    fn build_and_custody<'a>(
        &'a self,
        input: &'a DestructionEvidenceInput<P>,
        renderer: &'a dyn DocumentRenderPort,
        custody: &'a dyn FileCustodyPort,
    ) -> BoxFuture<'a, Result<P::BuiltEvidence, PiiVaultError>>;
}

/// Product/jurisdiction SPI parameterizing the universal PII Vault types, storage port,
/// crypto domain labels, blind-index canonicalization, and destruction orchestrator.
pub trait PiiVaultProfile: Clone + Send + Sync + 'static {
    /// Subject category classification (e.g. employee, contractor, client, candidate).
    type SubjectCategory: Copy
        + Eq
        + Hash
        + Debug
        + Serialize
        + DeserializeOwned
        + Send
        + Sync
        + 'static;
    /// Statutory retention basis classification.
    type RetentionBasis: Copy
        + Eq
        + Hash
        + Debug
        + Serialize
        + DeserializeOwned
        + Send
        + Sync
        + 'static;
    /// Event-driven legal/retention hold basis classification.
    type HoldBasis: Copy + Eq + Hash + Debug + Serialize + DeserializeOwned + Send + Sync + 'static;
    /// Statutory destruction reason code.
    type DestructionReasonCode: Copy
        + Eq
        + Hash
        + Debug
        + Serialize
        + DeserializeOwned
        + Send
        + Sync
        + 'static;
    /// Authorized purpose for statutory archive reads.
    type ArchivePurpose: Copy
        + Eq
        + Hash
        + Debug
        + Serialize
        + DeserializeOwned
        + Send
        + Sync
        + 'static;
    /// Blind-index field kind classification.
    type BlindIndexFieldKind: Copy
        + Eq
        + Ord
        + Hash
        + Debug
        + Serialize
        + DeserializeOwned
        + Send
        + Sync
        + 'static;
    /// Profile-specific destruction act signer descriptor.
    type Signer: Clone + Eq + Debug + Send + Sync + 'static;
    /// Profile-specific verified destruction evidence artifact.
    type BuiltEvidence: Clone + Eq + Debug + Serialize + DeserializeOwned + Send + Sync + 'static;

    /// Returns the crypto domain-separation labels for this profile.
    fn crypto_domain() -> PiiCryptoDomain {
        PiiCryptoDomain::default()
    }

    /// Returns the default system/store identifier recorded on destruction acts.
    fn system_identifier() -> &'static str;

    /// Returns the prefix for generated act numbers (formatted `"{prefix}{operation_id}"`).
    fn act_number_prefix() -> &'static str {
        "ACT-DESTRUCT-"
    }

    /// Returns the problem-code prefix emitted by `PiiVaultError::to_problem_details_with_prefix`.
    fn problem_prefix() -> &'static str {
        "axioma"
    }

    /// Returns the canonical SQL/wire label for a blind-index field kind.
    fn blind_index_sql_label(kind: Self::BlindIndexFieldKind) -> &'static str;

    /// Canonicalizes a raw blind-index input value for HMAC hashing.
    fn canonicalize_blind_index(
        kind: Self::BlindIndexFieldKind,
        raw: &str,
    ) -> Result<String, PiiVaultError>;

    /// Returns `true` when `basis` represents a litigation hold subject to hold-release SoD.
    fn is_litigation_hold(basis: Self::HoldBasis) -> bool;

    /// Returns the destruction reason code emitted on consent withdrawal.
    fn consent_revoked_reason() -> Self::DestructionReasonCode;

    /// Returns the destruction reason code emitted on scheduled retention expiry.
    fn retention_expired_reason() -> Self::DestructionReasonCode;

    /// Validates that `core_pii_json` contains only statutory/core fields (no operational contacts).
    fn validate_core_pii(core_bytes: &[u8]) -> Result<(), PiiVaultError>;

    /// Extracts universal custody/digest metadata from profile-specific built destruction evidence.
    fn extract_evidence_meta(evidence: &Self::BuiltEvidence) -> DestructionEvidenceMeta;
}

/// Convenience helper for extracting zeroized blind-index input pairs.
pub type BlindIndexInputPair<P> = (
    <P as PiiVaultProfile>::BlindIndexFieldKind,
    Zeroizing<String>,
);
