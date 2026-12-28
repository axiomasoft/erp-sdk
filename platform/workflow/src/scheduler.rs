//! Scheduled background jobs and accounting period-close hook contracts.

use erp_sdk_core::{FencingToken, OutcomeState, ProblemDetails, RetryPolicy, TenantCtx};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Trigger cadence for a scheduled background job.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", content = "value", rename_all = "snake_case")]
pub enum JobSchedule {
    /// Standard 5-field cron expression.
    Cron(String),
    /// Fixed interval in seconds.
    IntervalSecs(u64),
    /// Triggered explicitly by an operator or command.
    ManualOnly,
}

/// Declarative specification for a recurring or manual background job.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScheduledJobSpec {
    /// Unique dotted job key.
    pub job_key: String,
    /// Human-readable job title.
    pub title: String,
    /// Execution schedule.
    pub schedule: JobSchedule,
    /// Checked integer retry policy.
    pub retry_policy: RetryPolicy,
    /// Optional ability required to trigger manually.
    pub required_ability: Option<String>,
    /// Optional schema reference describing payload structure.
    pub payload_schema_ref: Option<String>,
}

/// Outcome receipt returned by a [`ScheduledJobHandler`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobExecutionReceipt {
    /// Job key that executed.
    pub job_key: String,
    /// Idempotency key protecting this execution.
    pub idempotency_key: String,
    /// Final or unknown/reconciliation-required outcome.
    pub outcome: OutcomeState,
    /// Short operator-facing summary.
    pub summary: String,
}

/// Handler executing a fenced, idempotent scheduled job.
pub trait ScheduledJobHandler: Send + Sync {
    /// Returns the declarative job specification.
    fn spec(&self) -> &ScheduledJobSpec;

    /// Executes the job under `ctx`, `idempotency_key`, and exclusive `fencing`.
    fn execute<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        idempotency_key: &'a str,
        fencing: &'a FencingToken,
        payload: Value,
    ) -> BoxFuture<'a, Result<JobExecutionReceipt, ProblemDetails>>;
}

/// Extension hook participating in accounting period close verification and sealing.
pub trait PeriodCloseHook: Send + Sync {
    /// Unique hook identifier.
    fn hook_id(&self) -> &str;

    /// Execution priority (lower runs first).
    fn priority(&self) -> i32 {
        100
    }

    /// Fail-closed pre-close validation check for `period` (`"YYYY-MM"`).
    fn pre_close_check<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        period: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Runs when `period` closes (`hard_seal = true` indicates irreversible lock).
    fn on_period_close<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        period: &'a str,
        hard_seal: bool,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}
