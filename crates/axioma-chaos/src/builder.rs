//! Open [`ChaosSuiteBuilder`] and integer SLO enforcement.

use crate::domain::{
    ChaosError, ChaosProbeReport, ChaosRunMode, ChaosSloMetrics, ChaosSuiteReport,
};
use crate::probes::platform_probes;

/// Hard ceiling for online cutover (`<= 4000 ms`).
pub const MAX_CUTOVER_MS: u64 = 4_000;
/// Hard ceiling for kill-switch engagement (`< 5 ms`).
pub const MAX_KILLSWITCH_MS: u64 = 4;
/// Hard ceiling for partner staff epoch revocation (`< 1000 ms`).
pub const MAX_STAFF_REVOKE_MS: u64 = 999;
/// Hard ceiling for malicious WASM trap (`<= 15 ms`).
pub const MAX_WASM_TRAP_MS: u64 = 15;

/// Open SPI trait implemented by platform and product chaos probes.
pub trait ChaosProbe: Send + Sync {
    /// Unique probe identifier.
    fn id(&self) -> &'static str;
    /// Executes the probe under `mode`.
    fn execute(&self, mode: ChaosRunMode) -> Result<ChaosProbeReport, ChaosError>;
}

/// Open builder for composing platform probes (`P01..P09`) with product-specific probes.
#[derive(Default)]
pub struct ChaosSuiteBuilder {
    probes: Vec<Box<dyn ChaosProbe>>,
}

impl ChaosSuiteBuilder {
    /// Creates an empty [`ChaosSuiteBuilder`].
    #[must_use]
    pub fn new() -> Self {
        Self { probes: Vec::new() }
    }

    /// Registers the 9 canonical platform probes (`P01..P09`).
    #[must_use]
    pub fn with_platform_probes(mut self) -> Self {
        for probe in platform_probes() {
            self.probes.push(probe);
        }
        self
    }

    /// Registers an additional custom or product-specific [`ChaosProbe`].
    #[must_use]
    pub fn register<P: ChaosProbe + 'static>(mut self, probe: P) -> Self {
        self.probes.push(Box::new(probe));
        self
    }

    /// Executes all registered probes in order, failing closed on any functional or SLO breach.
    pub fn run(&self, mode: ChaosRunMode) -> Result<ChaosSuiteReport, ChaosError> {
        if self.probes.is_empty() {
            return Err(ChaosError::InvalidConfiguration(
                "no chaos probes registered".to_owned(),
            ));
        }
        let mut reports = Vec::with_capacity(self.probes.len());
        for probe in &self.probes {
            let mut report = probe.execute(mode)?;
            check_slo(probe.id(), &report.metrics)?;
            report.slo_ok = true;
            if !report.passed {
                return Err(ChaosError::ProbeFailed {
                    probe: probe.id().to_owned(),
                    detail: report.detail,
                });
            }
            reports.push(report);
        }
        let n = reports.len();
        Ok(ChaosSuiteReport {
            mode,
            passed: true,
            probes_run: n,
            probes_passed: n,
            reports,
        })
    }
}

/// Validates every present integer SLO metric against its normative ceiling.
pub fn check_slo(probe: &str, m: &ChaosSloMetrics) -> Result<(), ChaosError> {
    for (metric, observed, limit_ms) in [
        ("cutover_ms", m.cutover_ms, MAX_CUTOVER_MS),
        ("killswitch_ms", m.killswitch_ms, MAX_KILLSWITCH_MS),
        ("staff_revoke_ms", m.staff_revoke_ms, MAX_STAFF_REVOKE_MS),
        ("wasm_trap_ms", m.wasm_trap_ms, MAX_WASM_TRAP_MS),
    ] {
        if let Some(observed_ms) = observed
            && observed_ms > limit_ms
        {
            return Err(ChaosError::SloViolated {
                probe: probe.to_owned(),
                metric,
                observed_ms,
                limit_ms,
            });
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn platform_probes_count_is_nine_and_all_pass() {
        let suite = ChaosSuiteBuilder::new().with_platform_probes();
        let report = suite.run(ChaosRunMode::FastCore);
        assert!(report.is_ok(), "platform chaos suite failed: {report:?}");
        if let Ok(r) = report {
            assert_eq!(r.probes_run, 9);
            assert_eq!(r.probes_passed, 9);
        }
    }
}
