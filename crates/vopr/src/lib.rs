//! Generic single-threaded deterministic stateful DST simulator kernel (`axioma-vopr`).
//!
//! Enforces `#![forbid(unsafe_code)]`, zero floating-point arithmetic, ordered collections only,
//! virtual `SimClock` (`±30_000 ms` + HLC), 3-stream `ChaCha8Rng`, `DST-F01..DST-F15` fault
//! injection, `ddmin` trace shrinking, and pure SPI traits (`FaultInjectionSeam`, `SimOracle`).

#![forbid(unsafe_code)]

pub mod clock_and_rng;
pub mod ports;
pub mod shrink;

pub use clock_and_rng::{
    DeterministicEventQueue, DstFaultCode, FixedPrefixedUlidGenerator, MAX_CLOCK_SKEW_MS,
    MAX_FAULT_PROB_BP, MIN_FAULT_PROB_BP, ScheduledEvent, SimClock, SimDisk, SwarmWeights,
    VoprSeed,
};
pub use ports::{FaultInjectionSeam, SimOracle, SimTraceStep};
pub use shrink::ddmin_shrink;

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-vopr";
