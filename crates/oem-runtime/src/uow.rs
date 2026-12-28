//! Shared unit-of-work boundary for headless OEM engines.

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

use erp_sdk_core::{ProblemDetails, UnitOfWork};

/// Atomic counters tracking commits and rollbacks across local OEM units of work.
#[derive(Debug, Clone, Default)]
pub struct UnitOfWorkCounters {
    /// Total committed units of work.
    pub commits: Arc<AtomicU64>,
    /// Total rolled-back units of work.
    pub rollbacks: Arc<AtomicU64>,
}

/// Shared unit-of-work boundary enforcing commit-or-rollback on drop.
#[derive(Debug)]
pub struct LocalUnitOfWork {
    counters: UnitOfWorkCounters,
    finalized: bool,
}

impl LocalUnitOfWork {
    /// Begins a new [`LocalUnitOfWork`] attached to `counters`.
    #[must_use]
    pub const fn begin(counters: UnitOfWorkCounters) -> Self {
        Self {
            counters,
            finalized: false,
        }
    }
}

impl UnitOfWork for LocalUnitOfWork {
    fn commit(mut self) -> Result<(), ProblemDetails> {
        if self.finalized {
            return Err(
                ProblemDetails::from_code("axioma.oem.transaction_closed", "closed")
                    .with_status(409),
            );
        }
        self.finalized = true;
        self.counters.commits.fetch_add(1, Ordering::SeqCst);
        Ok(())
    }

    fn rollback(mut self) -> Result<(), ProblemDetails> {
        if !self.finalized {
            self.finalized = true;
            self.counters.rollbacks.fetch_add(1, Ordering::SeqCst);
        }
        Ok(())
    }
}

impl Drop for LocalUnitOfWork {
    fn drop(&mut self) {
        if !self.finalized {
            self.finalized = true;
            self.counters.rollbacks.fetch_add(1, Ordering::SeqCst);
        }
    }
}
