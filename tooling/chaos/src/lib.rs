//! Open platform chaos resilience harness (`axioma-chaos`) with `ChaosSuiteBuilder`
//! and 9 live platform probes (`P01..P09`) reporting integer SLOs in RFC 8785 JCS.

#![forbid(unsafe_code)]

pub mod builder;
pub mod domain;
pub mod probes;

pub use builder::{
    ChaosProbe, ChaosSuiteBuilder, MAX_CUTOVER_MS, MAX_KILLSWITCH_MS, MAX_STAFF_REVOKE_MS,
    MAX_WASM_TRAP_MS, check_slo,
};
pub use domain::{ChaosError, ChaosProbeReport, ChaosRunMode, ChaosSloMetrics, ChaosSuiteReport};
pub use probes::platform_probes;

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-chaos";
