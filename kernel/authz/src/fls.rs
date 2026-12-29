//! Universal field-level security obligations and reporting modes.

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

/// Canonical semantic rejection code for protected drill-down.
pub const ERR_SENSITIVE_SCOPE_DENIED: &str = "ERR_SENSITIVE_SCOPE_DENIED";

/// Reporting obligations returned alongside every `SemanticQuery` / report result.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportingObligations {
    /// `true` iff one or more sensitive journal entries or rows were withheld.
    pub masked_sensitive_rows: bool,
    /// `true` iff subgroup rows were rolled up for `k`-anonymity protection.
    pub anonymized_payroll_rollup: bool,
}

/// Semantic rejection emitted when drilling down directly into a withheld sensitive node.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SensitiveScopeDeniedError {
    /// Stable rejection code (`"ERR_SENSITIVE_SCOPE_DENIED"`).
    pub code: String,
    /// Diagnostic explanation.
    pub message: String,
}

impl SensitiveScopeDeniedError {
    /// Converts into canonical RFC 9457 [`ProblemDetails`] (`HTTP 403`).
    #[must_use]
    pub fn to_problem_details(&self) -> ProblemDetails {
        self.to_problem_details_with_code("axioma.auth.permission_denied")
    }

    /// Converts into canonical RFC 9457 [`ProblemDetails`] with an explicit error code.
    #[must_use]
    pub fn to_problem_details_with_code(&self, error_code: &str) -> ProblemDetails {
        ProblemDetails::from_code(error_code, format!("{}: {}", self.code, self.message))
    }
}

/// Execution context for field-level security rewriters across live queries, exports, and sandboxes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct QuerySecurityMode {
    /// `true` inside an ephemeral simulation / `What-If` sandbox (`is_sandbox = 1`).
    pub is_sandbox: bool,
    /// `true` for XLSX/PDF/CSV exports (`report.export.download`).
    pub is_export: bool,
}
