//! Pure SPI traits for deterministic simulation and fault injection.

use crate::clock_and_rng::DstFaultCode;

/// Pure fault-injection seam for `DST-F01..DST-F15` and `Heal Window`.
pub trait FaultInjectionSeam {
    /// Handles a deterministic fault at `step`.
    fn inject_fault(&mut self, fault: DstFaultCode, step: usize) -> Result<(), String>;
    /// Disables faults and drains deferred state during `Heal Window`.
    fn enter_heal_window(&mut self) -> Result<(), String>;
}

/// Generic trace step wrapper pairing an operation with an optional fault injection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SimTraceStep<Op> {
    /// Operation executed at this step.
    pub op: Op,
    /// Optional deterministic fault injected before/during the step.
    pub fault: Option<DstFaultCode>,
}

/// Pure simulation oracle SPI implemented by product domain oracles.
pub trait SimOracle<Op> {
    /// Applies one operation to the oracle and verifies invariants.
    fn step(&mut self, op: &Op) -> Result<(), String>;
}
