//! Pure workflow, acyclic approval DAG, capability guard, document lifecycle,
//! multi-leg balanced posting plan, and scheduler contracts (`#![forbid(unsafe_code)]`,
//! zero runtime/DB/HTTP dependencies).

#![forbid(unsafe_code)]
#![deny(clippy::float_arithmetic)]

pub mod approval;
pub mod capability_guard;
pub mod document_lifecycle;
pub mod scheduler;

pub use approval::{
    ApprovalGraph, ApprovalInstance, ApprovalNode, EscalationEvent, StepState, TransitionOutcome,
    VersionedRecord,
};
pub use capability_guard::OptionalCapabilityGuard;
pub use document_lifecycle::{
    AccumulationDelta, DocumentLinkWrite, DocumentPostingHook, DocumentStatus, InfoRegisterWrite,
    LedgerLeg, PostingCommitPlan, PostingContext, PostingSide, RegisterSign,
};
pub use scheduler::{
    JobExecutionReceipt, JobSchedule, PeriodCloseHook, ScheduledJobHandler, ScheduledJobSpec,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-workflow";
