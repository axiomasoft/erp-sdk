//! Core jurisdiction-neutral enums and error types for the PII Vault.

use erp_sdk_core::ProblemDetails;
use erp_sdk_ports::RetentionKeyringError;
use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Default destruction method description recorded on destruction acts.
pub const DEFAULT_DESTRUCTION_METHOD: &str =
    "Cryptographic key destruction (XChaCha20-Poly1305 DEK zeroization) + blind index purge";

/// Lifecycle state of `pii_vault_subject.vault_status`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum VaultStatus {
    /// Active subject: both `CORE_PII` and `OPERATIONAL_PII` accessible under read permission.
    Active,
    /// Consent revoked under legal hold: operational DEK destroyed, core archive-only.
    RestrictedLegalHold,
    /// Terminal state: all DEKs destroyed, ciphertexts NULL, 0 blind indexes, WORM act recorded.
    CryptoShredded,
}

impl VaultStatus {
    /// Database CHECK string literal.
    #[must_use]
    pub const fn as_sql(self) -> &'static str {
        match self {
            Self::Active => "ACTIVE",
            Self::RestrictedLegalHold => "RESTRICTED_LEGAL_HOLD",
            Self::CryptoShredded => "CRYPTO_SHREDDED",
        }
    }
}

/// Per-subject DEK slot (`pii_vault_key.key_slot`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum KeySlot {
    /// Statutory core DEK protected by retention holds.
    CoreStatutoryDek,
    /// Operational DEK destroyed immediately upon consent withdrawal.
    OptOperationalDek,
}

impl KeySlot {
    /// Database CHECK string literal.
    #[must_use]
    pub const fn as_sql(self) -> &'static str {
        match self {
            Self::CoreStatutoryDek => "CORE_STATUTORY_DEK",
            Self::OptOperationalDek => "OPT_OPERATIONAL_DEK",
        }
    }

    /// Corresponding payload cipher slot.
    #[must_use]
    pub const fn cipher_slot(self) -> CipherSlot {
        match self {
            Self::CoreStatutoryDek => CipherSlot::CorePii,
            Self::OptOperationalDek => CipherSlot::OperationalPii,
        }
    }
}

/// Payload container slot (`pii_vault_cipher.cipher_slot`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum CipherSlot {
    /// Statutory core PII payload (bound strictly to `CORE_STATUTORY_DEK`).
    CorePii,
    /// Operational PII payload (bound strictly to `OPT_OPERATIONAL_DEK`).
    OperationalPii,
}

impl CipherSlot {
    /// Database CHECK string literal.
    #[must_use]
    pub const fn as_sql(self) -> &'static str {
        match self {
            Self::CorePii => "CORE_PII",
            Self::OperationalPii => "OPERATIONAL_PII",
        }
    }

    /// Required key slot for slot-to-payload binding.
    #[must_use]
    pub const fn required_key_slot(self) -> KeySlot {
        match self {
            Self::CorePii => KeySlot::CoreStatutoryDek,
            Self::OperationalPii => KeySlot::OptOperationalDek,
        }
    }
}

/// Destruction scope recorded in `pii_vault_destruction_act.destroyed_slot`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum DestructionSlot {
    /// Partial destruction of operational slot only (consent withdrawal under legal hold).
    OptOperationalDek,
    /// Complete destruction of all subject keys, ciphertexts, and blind indexes.
    AllSubjectKeys,
}

impl DestructionSlot {
    /// Database CHECK string literal.
    #[must_use]
    pub const fn as_sql(self) -> &'static str {
        match self {
            Self::OptOperationalDek => "OPT_OPERATIONAL_DEK",
            Self::AllSubjectKeys => "ALL_SUBJECT_KEYS",
        }
    }
}

/// Domain errors for `erp-sdk-org::pii_vault`.
#[derive(Debug, Error)]
pub enum PiiVaultError {
    /// Active statutory or litigation hold blocks full destruction (`HTTP 423`).
    #[error("legal hold locked: {0}")]
    LegalHoldLocked(String),

    /// AI actor attempted a forbidden shred or restricted-subject read (`HTTP 403`).
    #[error("AI execution forbidden: {0}")]
    AiExecutionForbidden(String),

    /// Authorization or human MFA check failed (`HTTP 403`).
    #[error("access forbidden: {0}")]
    Forbidden(String),

    /// Separation-of-duties violation between hold release and shred (`HTTP 403`).
    #[error("SOD-10 violation: {0}")]
    Sod10Violation(String),

    /// Subject or key is fenced by an in-flight destruction operation (`HTTP 409`).
    #[error("subject slot fenced by pending destruction operation '{0}'")]
    DestructionPendingFence(String),

    /// Subject or key is already terminally shredded (`HTTP 409`).
    #[error("subject or key is already crypto-shredded: {0}")]
    AlreadyShredded(String),

    /// Cryptographic authentication, nonce, or AAD verification failure.
    #[error("cryptographic failure: {0}")]
    Crypto(String),

    /// External retention keyring error.
    #[error("external retention keyring error: {0}")]
    Keyring(#[from] RetentionKeyringError),

    /// Invalid blind-index input or checksum failure (`HTTP 422`).
    #[error("invalid PII identifier: {0}")]
    InvalidIdentifier(String),

    /// WORM history missing, tampered, or stale during restore/import replay (fail-closed!).
    #[error("unverifiable WORM destruction history (service remains closed): {0}")]
    WormHistoryUnverifiable(String),

    /// Destruction evidence verification failed.
    #[error("destruction evidence verification failed: {0}")]
    EvidenceVerification(String),

    /// The subject is absent from the queried organization or restored snapshot.
    #[error("subject not found: {0}")]
    SubjectNotFound(String),

    /// Audit read or storage backend failure (fail-closed).
    #[error("vault storage or audit failure: {0}")]
    Storage(String),

    /// Structured RFC 9457 ProblemDetails pass-through.
    #[error("{0:?}")]
    Problem(Box<ProblemDetails>),
}

impl PiiVaultError {
    /// Converts a [`PiiVaultError`] into a canonical RFC 9457 [`ProblemDetails`] using the
    /// neutral `"axioma.*"` problem code prefix.
    #[must_use]
    pub fn to_problem_details(&self) -> ProblemDetails {
        self.to_problem_details_with_prefix("axioma")
    }

    /// Converts a [`PiiVaultError`] into a canonical RFC 9457 [`ProblemDetails`] using a
    /// caller-supplied product prefix (e.g. `"axioma"`).
    #[must_use]
    pub fn to_problem_details_with_prefix(&self, prefix: &str) -> ProblemDetails {
        match self {
            Self::LegalHoldLocked(msg) => ProblemDetails::from_code(
                &format!("{prefix}.archive.legal_hold_locked"),
                msg.clone(),
            )
            .with_status(423),
            Self::AiExecutionForbidden(msg) => ProblemDetails::from_code(
                &format!("{prefix}.auth.ai_execution_forbidden"),
                msg.clone(),
            ),
            Self::Forbidden(msg) => {
                ProblemDetails::from_code(&format!("{prefix}.auth.permission_denied"), msg.clone())
            }
            Self::Sod10Violation(msg) => {
                ProblemDetails::from_code(&format!("{prefix}.auth.sod_conflict"), msg.clone())
            }
            Self::DestructionPendingFence(op) => ProblemDetails::from_code(
                &format!("{prefix}.idempotency.command_in_progress"),
                format!("subject slot fenced while destruction operation {op} is pending"),
            ),
            Self::AlreadyShredded(msg) => ProblemDetails::from_code(
                &format!("{prefix}.archive.legal_hold_locked"),
                msg.clone(),
            )
            .with_status(409),
            Self::InvalidIdentifier(msg) => ProblemDetails::from_code(
                &format!("{prefix}.validation.invalid_payload"),
                msg.clone(),
            ),
            Self::WormHistoryUnverifiable(msg) => ProblemDetails::from_code(
                &format!("{prefix}.sys.fenced_reconciliation"),
                msg.clone(),
            ),
            Self::Crypto(msg)
            | Self::EvidenceVerification(msg)
            | Self::Storage(msg)
            | Self::SubjectNotFound(msg) => ProblemDetails::from_code(
                &format!("{prefix}.infra.upstream_unavailable"),
                msg.clone(),
            ),
            Self::Keyring(err) => ProblemDetails::from_code(
                &format!("{prefix}.infra.upstream_unavailable"),
                format!("external retention keyring denied key unwrap: {err}"),
            ),
            Self::Problem(prob) => (**prob).clone(),
        }
    }
}
