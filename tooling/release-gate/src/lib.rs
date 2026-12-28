//! Generic GA release qualification, reproducible build verification, and SBOM/license auditing.

#![forbid(unsafe_code)]

pub mod docs_portal;
pub mod kit_manifest;
pub mod offline_search;
mod portal_assets;
pub mod shared_index;
pub mod shared_sections;

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};
use thiserror::Error;

pub use erp_sdk_ci::EXIT_INVALID_CLI_OR_DAG;

/// Exit code when negative canary gate fails (`EXIT 11`).
pub const EXIT_CANARY_SILENT_FAILURE: i32 = 11;
/// Exit code when zero-skip gate detects skipped tests (`EXIT 12`).
pub const EXIT_ZERO_SKIP_VIOLATION: i32 = 12;

/// Exit code when Git ancestor lineage is broken.
pub const EXIT_ANCESTOR_BROKEN: i32 = 62;
/// Exit code on `HARD STOP D6-4` (`author_history` collision).
pub const EXIT_AUTHOR_HISTORY_COLLISION: i32 = 64;
/// General release-gate failure exit code.
pub const EXIT_GATE_FAILED: i32 = 1;

/// Canonical error type for all release-gate checks.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum ReleaseGateError {
    /// Negative canary gate failed (`EXIT 11`).
    #[error("canary gate failed: {0}")]
    CanaryFailed(String),
    /// Zero-skip gate detected ignored/skipped tests (`EXIT 12`).
    #[error("zero-skip violated: {0}")]
    ZeroSkipViolated(String),
    /// Ancestor chain check detected a rebased or orphaned phase commit (`EXIT 62`).
    #[error("ancestor lineage broken: {0}")]
    AncestorBroken(String),
    /// Reviewer model collided with `author_history` (`EXIT 64`, `D6-4`).
    #[error("author history collision (D6-4): {0}")]
    AuthorHistoryCollision(String),
    /// Byte-for-byte SHA-256 mismatch between `build-a` and `build-b` (`EXIT 1`).
    #[error("repro mismatch for `{artifact}`: a={sha_a} b={sha_b}")]
    ReproMismatch {
        /// Logical artifact identifier.
        artifact: String,
        /// SHA-256 hex digest from build A.
        sha_a: String,
        /// SHA-256 hex digest from build B.
        sha_b: String,
    },
    /// Forbidden license, banned crate, or unpinned git source.
    #[error("SBOM/license violation: {0}")]
    SbomLicenseViolation(String),
    /// 5-OS ABI, signing, or release-profile gate failed.
    #[error("binary ABI gate failed: {0}")]
    BinaryAbiGateFailed(String),
    /// 3-contour E2E matrix, UiSchemaV2 parity, or Thin UI guard failed.
    #[error("E2E qualification failed: {0}")]
    E2eMatrixFailed(String),
    /// Performance threshold or evidence manifest completeness check failed.
    #[error("evidence/perf gate failed: {0}")]
    EvidenceInvalid(String),
    /// PureEdDSA Ed25519 signature, digest, or SLSA payload verification failed.
    #[error("axioma.release.ed25519_invalid: {0}")]
    Ed25519Invalid(String),
    /// RFC 8785 JCS canonicalization or strict JSON scan failure.
    #[error("JCS/JSON failure: {0}")]
    JcsFailed(String),
    /// Port command execution or read-only artifact I/O failure.
    #[error("port execution failed: {0}")]
    PortFailed(String),
}

impl ReleaseGateError {
    const fn meta(&self) -> (i32, &'static str, u16) {
        match self {
            Self::CanaryFailed(_) => (EXIT_CANARY_SILENT_FAILURE, "canary_failed", 422),
            Self::ZeroSkipViolated(_) => (EXIT_ZERO_SKIP_VIOLATION, "zero_skip_violated", 422),
            Self::AncestorBroken(_) => (EXIT_ANCESTOR_BROKEN, "ancestor_broken", 409),
            Self::AuthorHistoryCollision(_) => (
                EXIT_AUTHOR_HISTORY_COLLISION,
                "author_history_collision",
                403,
            ),
            Self::ReproMismatch { .. } => (EXIT_GATE_FAILED, "repro_mismatch", 409),
            Self::SbomLicenseViolation(_) => (EXIT_GATE_FAILED, "sbom_license_violation", 422),
            Self::BinaryAbiGateFailed(_) => (EXIT_GATE_FAILED, "binary_abi_gate_failed", 422),
            Self::E2eMatrixFailed(_) => (EXIT_GATE_FAILED, "e2e_matrix_failed", 422),
            Self::EvidenceInvalid(_) => (EXIT_GATE_FAILED, "evidence_invalid", 422),
            Self::Ed25519Invalid(_) => (EXIT_GATE_FAILED, "ed25519_invalid", 422),
            Self::JcsFailed(_) => (EXIT_GATE_FAILED, "jcs_failed", 422),
            Self::PortFailed(_) => (EXIT_GATE_FAILED, "port_failed", 500),
        }
    }

    /// Canonical process exit code for this failure.
    #[must_use]
    pub const fn exit_code(&self) -> i32 {
        self.meta().0
    }

    /// Canonical RFC 9457 `urn:axioma:problem:release:*` URI.
    #[must_use]
    pub fn problem_type(&self) -> String {
        format!("urn:axioma:problem:release:{}", self.meta().1)
    }

    /// Converts this gate failure into RFC 9457 [`ProblemDetails`].
    #[must_use]
    pub fn to_problem(&self) -> ProblemDetails {
        let (_, code, status) = self.meta();
        ProblemDetails::from_code(&format!("axioma.release.{code}"), self.to_string())
            .with_status(status)
    }
}

/// Summary report emitted by a generic release gate check.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReleaseGateCheckReport {
    /// Gate check identifier.
    pub check_id: String,
    /// Whether the check passed.
    pub passed: bool,
    /// Diagnostic summary.
    pub detail: String,
}

/// Open SPI trait for release qualification checks.
pub trait ReleaseGateCheck: Send + Sync {
    /// Unique check identifier.
    fn id(&self) -> &'static str;
    /// Executes the release gate check.
    fn verify(&self) -> Result<ReleaseGateCheckReport, ReleaseGateError>;
}

/// Canonical lowercase SHA-256 hex (64 chars). Uppercase and placeholders are rejected.
fn is_canonical_sha256_hex(digest: &str) -> bool {
    digest.len() == 64
        && digest
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// Verifies byte-for-byte SHA-256 reproducibility between two artifact digests.
///
/// Equal strings are not enough: a broken build that emits `""` or `"pending"` for
/// both sides must fail closed. Digests must be canonical 64-char lowercase hex.
pub fn verify_repro_digest(
    artifact: &str,
    sha_a: &str,
    sha_b: &str,
) -> Result<ReleaseGateCheckReport, ReleaseGateError> {
    if sha_a != sha_b {
        return Err(ReleaseGateError::ReproMismatch {
            artifact: artifact.to_owned(),
            sha_a: sha_a.to_owned(),
            sha_b: sha_b.to_owned(),
        });
    }
    if !is_canonical_sha256_hex(sha_a) {
        return Err(ReleaseGateError::EvidenceInvalid(format!(
            "artifact `{artifact}` sha256 must be 64 lowercase hex chars, got `{sha_a}`"
        )));
    }
    Ok(ReleaseGateCheckReport {
        check_id: format!("repro:{artifact}"),
        passed: true,
        detail: format!("sha256={sha_a}"),
    })
}

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-release-gate";

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repro_digest_mismatch_returns_exit_code_one() {
        let err = verify_repro_digest("server", "aaa", "bbb");
        assert!(matches!(err, Err(ReleaseGateError::ReproMismatch { .. })));
        if let Err(e) = err {
            assert_eq!(e.exit_code(), EXIT_GATE_FAILED);
        }
    }

    #[test]
    fn repro_digest_rejects_identical_non_sha256_placeholders() {
        let empty = verify_repro_digest("broken.bin", "", "");
        assert!(
            empty.is_err(),
            "equal empty digests must not certify a missing artifact: {empty:?}"
        );
        let placeholder = verify_repro_digest("broken.bin", "pending", "pending");
        assert!(
            placeholder.is_err(),
            "equal non-sha256 placeholders must not pass: {placeholder:?}"
        );
        let sha = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
        assert!(verify_repro_digest("empty.bin", sha, sha).is_ok());
    }
}
