//! RFC 9457 Problem Details bridge DTO for FRB v2 callers.

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

/// Canonical RFC 9457 Problem Details DTO for native client bridges.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProblemDetailsDto {
    /// RFC 9457 URN `urn:axioma:problem:<domain>:<reason>`.
    #[serde(rename = "type")]
    pub problem_type: String,
    /// Human-readable short summary.
    pub title: String,
    /// HTTP status code (`400..=599`).
    pub status: u16,
    /// Specific diagnostic detail.
    pub detail: String,
    /// Canonical machine code (`<product>.<domain>.<reason>`).
    pub code: String,
    /// Remediation hint for UI renderers.
    pub hint: Option<String>,
    /// Whether retrying is meaningful.
    pub retryable: bool,
}

impl ProblemDetailsDto {
    /// Converts a core [`ProblemDetails`] into a bridge DTO.
    #[must_use]
    pub fn from_core(problem: ProblemDetails) -> Self {
        Self {
            problem_type: problem.problem_type,
            title: problem.title,
            status: problem.status,
            detail: problem.detail,
            code: problem.code,
            hint: problem.hint,
            retryable: problem.retryable,
        }
    }

    /// Constructs a [`ProblemDetailsDto`] from explicit parts.
    #[must_use]
    pub fn from_parts(
        status: u16,
        problem_type: impl Into<String>,
        code: impl Into<String>,
        title: impl Into<String>,
        detail: impl Into<String>,
        hint: Option<String>,
    ) -> Self {
        Self {
            problem_type: problem_type.into(),
            title: title.into(),
            status,
            detail: detail.into(),
            code: code.into(),
            hint,
            retryable: false,
        }
    }
}
