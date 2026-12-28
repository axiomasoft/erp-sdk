//! Guard for optional configuration capabilities preserving historical document reads.

use std::collections::BTreeSet;

use erp_sdk_core::ProblemDetails;

use crate::approval::VersionedRecord;

/// Disabling an optional capability blocks *new* records requiring it while preserving
/// read access to existing historical records.
#[derive(Debug, Clone, Default)]
pub struct OptionalCapabilityGuard {
    enabled: BTreeSet<String>,
}

impl OptionalCapabilityGuard {
    /// Creates a guard with the given initially enabled capability flags.
    #[must_use]
    pub fn new(caps: impl IntoIterator<Item = String>) -> Self {
        Self {
            enabled: caps.into_iter().collect(),
        }
    }

    /// Enables an optional capability.
    pub fn enable(&mut self, cap: impl Into<String>) {
        self.enabled.insert(cap.into());
    }

    /// Disables an optional capability.
    pub fn disable(&mut self, cap: &str) {
        self.enabled.remove(cap);
    }

    /// Checks whether a capability is currently enabled.
    #[must_use]
    pub fn is_enabled(&self, cap: &str) -> bool {
        self.enabled.contains(cap)
    }

    /// Guards creation of a new record requiring an optional capability.
    pub fn check_create(&self, required: Option<&str>) -> Result<(), ProblemDetails> {
        if let Some(cap) = required
            && !self.enabled.contains(cap)
        {
            return Err(ProblemDetails::from_code(
                "axioma.workflow.capability_disabled",
                format!("Capability `{cap}` is disabled for new records"),
            )
            .with_status(409));
        }
        Ok(())
    }

    /// Reading an existing historical record is always permitted even after disabling its capability.
    pub fn check_read_historical(&self, _record: &VersionedRecord) -> Result<(), ProblemDetails> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disabling_capability_blocks_new_but_preserves_historical_reads()
    -> Result<(), Box<dyn std::error::Error>> {
        let mut guard = OptionalCapabilityGuard::new(["cap.approval.sla".to_owned()]);
        let existing = VersionedRecord::new(
            "rec_1",
            1,
            1_000,
            Some("cap.approval.sla".to_owned()),
            "sha256:hist",
        )?;

        guard.check_create(existing.required_capability.as_deref())?;
        guard.disable("cap.approval.sla");
        assert_eq!(
            guard
                .check_create(existing.required_capability.as_deref())
                .err()
                .ok_or("expected disabled error")?
                .code
                .as_str(),
            "axioma.workflow.capability_disabled"
        );
        guard.check_read_historical(&existing)?;
        Ok(())
    }
}
