//! Domain contracts for `axioma-chaos` (integer SLOs, RFC 8785 JCS reports).

use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Execution profile for chaos runs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ChaosRunMode {
    /// Fast in-process workspace-primitive run (`< 5 s`, no Docker).
    FastCore,
    /// Full qualification mode.
    FullQualification,
}

/// Integer-only SLO measurements collected during a chaos probe.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChaosSloMetrics {
    /// Cutover / placement CAS latency in ms (`<= 4000 ms`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cutover_ms: Option<u64>,
    /// Kill-switch engagement latency in ms (`< 5 ms`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub killswitch_ms: Option<u64>,
    /// Staff epoch revocation propagation latency in ms (`< 1000 ms`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub staff_revoke_ms: Option<u64>,
    /// Malicious WASM trap latency in ms (`<= 15 ms`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wasm_trap_ms: Option<u64>,
}

/// Result of executing a single chaos probe.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChaosProbeReport {
    /// Probe identifier (e.g. `"P01_sqlite_wal_rollback"`).
    pub probe_id: String,
    /// Whether functional invariants passed.
    pub passed: bool,
    /// Whether integer SLO budgets passed.
    pub slo_ok: bool,
    /// Measured integer SLO metrics.
    pub metrics: ChaosSloMetrics,
    /// Diagnostic summary.
    pub detail: String,
}

/// Aggregated report for a `ChaosSuiteBuilder` run.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChaosSuiteReport {
    /// Execution mode.
    pub mode: ChaosRunMode,
    /// Overall pass status.
    pub passed: bool,
    /// Total probes executed.
    pub probes_run: usize,
    /// Total probes passed.
    pub probes_passed: usize,
    /// Per-probe reports.
    pub reports: Vec<ChaosProbeReport>,
}

/// Errors returned by `axioma-chaos`.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum ChaosError {
    /// Probe list was empty or invalid.
    #[error("invalid chaos suite configuration: {0}")]
    InvalidConfiguration(String),
    /// A probe failed its functional assertion.
    #[error("chaos probe `{probe}` failed: {detail}")]
    ProbeFailed {
        /// Probe identifier.
        probe: String,
        /// Failure reason.
        detail: String,
    },
    /// A probe breached an integer SLO ceiling.
    #[error("SLO violated in `{probe}`: {metric}={observed_ms}ms > {limit_ms}ms")]
    SloViolated {
        /// Probe identifier.
        probe: String,
        /// Metric name.
        metric: &'static str,
        /// Observed latency.
        observed_ms: u64,
        /// Normative ceiling.
        limit_ms: u64,
    },
}
