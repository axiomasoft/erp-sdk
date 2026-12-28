//! Distributed lease-fenced scheduled jobs runtime (`SchedulerPort`, `SchedulerRuntime`).
//! Strictly zero Tokio/DB/HTTP dependencies.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_core::{ModuleEpochRecord, ModuleEpochStatus, ProblemDetails, TenantCtx};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};

/// Policy applied when one or more scheduled ticks were missed while workers were offline.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MisfirePolicy {
    /// Drop missed ticks and wait for the next future slot.
    #[default]
    Skip,
    /// Execute exactly one catch-up run for the missed window.
    CatchUpOne,
}

/// Declarative registration specification for a recurring background job.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScheduledJobSpec {
    /// Unique dotted job key (e.g. `"billing.sync_invoices"`).
    pub job_key: String,
    /// Owning module ID checked against [`ModuleEpochRecord`] before execution.
    pub module_id: String,
    /// Fixed interval in seconds (`0` for manual-only).
    pub interval_secs: u64,
    /// Policy when executions fall behind schedule.
    #[serde(default)]
    pub misfire_policy: MisfirePolicy,
    /// Lease duration in milliseconds guarding concurrent cluster workers.
    pub lease_ms: i64,
}

/// Lease token returned when a worker wins exclusive execution of a job slot.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobLease {
    /// Job key.
    pub job_key: String,
    /// Owning organization ID.
    pub org_id: String,
    /// Idempotent run key uniquely identifying this scheduled slot.
    pub run_key: String,
    /// Monotonic fencing token.
    pub fencing_token: u64,
    /// Lease expiry timestamp in epoch milliseconds.
    pub lease_until_ms: i64,
}

/// Final outcome recorded in the durable job execution audit log.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JobRunStatus {
    /// Completed successfully.
    Succeeded,
    /// Failed with an error.
    Failed,
    /// Skipped because the owning module was parked or revoked.
    SkippedRevoked,
}

/// Audit record persisted for every attempted scheduled job execution.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobRunRecord {
    /// Job key.
    pub job_key: String,
    /// Owning organization ID.
    pub org_id: String,
    /// Idempotent run key.
    pub run_key: String,
    /// Worker identifier.
    pub worker_id: String,
    /// Start timestamp in epoch milliseconds.
    pub started_at_ms: i64,
    /// Completion timestamp in epoch milliseconds.
    pub finished_at_ms: i64,
    /// Execution status.
    pub status: JobRunStatus,
    /// Optional failure or skip diagnostic.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub diagnostic: Option<String>,
}

/// Callback implemented by scheduled job handlers.
pub trait JobCallback: Send + Sync {
    /// Executes the job under `ctx` with idempotent `run_key`.
    fn run<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        run_key: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Durable lease and execution-log persistence port implemented by PG19 / SQLite adapters.
pub trait SchedulerPort: Send + Sync {
    /// Upserts job metadata into the scheduler registry table.
    fn register_job<'a>(
        &'a self,
        spec: &'a ScheduledJobSpec,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Attempts to acquire an exclusive lease for `(job_key, org_id, run_key)`.
    /// Returns `Ok(None)` when another worker holds an active lease or `run_key` already finished.
    fn try_acquire_lease<'a>(
        &'a self,
        job_key: &'a str,
        org_id: &'a str,
        run_key: &'a str,
        worker_id: &'a str,
        now_ms: i64,
        lease_ms: i64,
    ) -> BoxFuture<'a, Result<Option<JobLease>, ProblemDetails>>;

    /// Persists completion status in `job_runs` and releases the lease.
    fn record_run<'a>(
        &'a self,
        lease: &'a JobLease,
        record: JobRunRecord,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

type RegisteredJob = (ScheduledJobSpec, Arc<dyn JobCallback>);

/// Pure scheduled job orchestrator enforcing leases, idempotent run keys, and module epochs.
pub struct SchedulerRuntime {
    port: Arc<dyn SchedulerPort>,
    jobs: RwLock<BTreeMap<String, RegisteredJob>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
}

impl SchedulerRuntime {
    /// Creates a new scheduler runtime over `port`.
    #[must_use]
    pub fn new(port: Arc<dyn SchedulerPort>) -> Self {
        Self {
            port,
            jobs: RwLock::new(BTreeMap::new()),
            epochs: RwLock::new(BTreeMap::new()),
        }
    }

    /// Registers a job spec and handler locally and in the durable [`SchedulerPort`].
    pub async fn register(
        &self,
        spec: ScheduledJobSpec,
        callback: Arc<dyn JobCallback>,
    ) -> Result<(), ProblemDetails> {
        self.port.register_job(&spec).await?;
        let mut guard = self.jobs.write().map_err(|_| lock_err())?;
        guard.insert(spec.job_key.clone(), (spec, callback));
        Ok(())
    }

    /// Updates authoritative module epoch state; revoked/parked modules are skipped fail-closed.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| lock_err())?;
        if let Some(prev) = epochs.get(record.module_id.as_str())
            && prev.status == ModuleEpochStatus::SecurityRevoked
        {
            return Ok(());
        }
        epochs.insert(record.module_id.as_str().to_owned(), record);
        Ok(())
    }

    /// Executes a single scheduled slot for `job_key` under `ctx` with lease fencing.
    /// Returns `Ok(Some(record))` if this worker executed/logged the slot, `Ok(None)` if leased elsewhere.
    pub async fn run_job_slot(
        &self,
        ctx: &TenantCtx,
        job_key: &str,
        run_key: &str,
        worker_id: &str,
        now_ms: i64,
    ) -> Result<Option<JobRunRecord>, ProblemDetails> {
        let (spec, cb) = {
            let guard = self.jobs.read().map_err(|_| lock_err())?;
            guard.get(job_key).cloned().ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.scheduler.unknown_job",
                    format!("scheduled job `{job_key}` is not registered"),
                )
                .with_status(404)
            })?
        };

        let Some(lease) = self
            .port
            .try_acquire_lease(
                job_key,
                ctx.org_id.as_str(),
                run_key,
                worker_id,
                now_ms,
                spec.lease_ms,
            )
            .await?
        else {
            return Ok(None);
        };

        let is_revoked = self
            .epochs
            .read()
            .map_err(|_| lock_err())?
            .get(&spec.module_id)
            .is_some_and(|e| e.status != ModuleEpochStatus::Active);

        let record = if is_revoked {
            JobRunRecord {
                job_key: job_key.to_owned(),
                org_id: ctx.org_id.as_str().to_owned(),
                run_key: run_key.to_owned(),
                worker_id: worker_id.to_owned(),
                started_at_ms: now_ms,
                finished_at_ms: now_ms,
                status: JobRunStatus::SkippedRevoked,
                diagnostic: Some(format!(
                    "module `{}` is not active; skipped fail-closed",
                    spec.module_id
                )),
            }
        } else {
            match cb.run(ctx, run_key).await {
                Ok(()) => JobRunRecord {
                    job_key: job_key.to_owned(),
                    org_id: ctx.org_id.as_str().to_owned(),
                    run_key: run_key.to_owned(),
                    worker_id: worker_id.to_owned(),
                    started_at_ms: now_ms,
                    finished_at_ms: now_ms,
                    status: JobRunStatus::Succeeded,
                    diagnostic: None,
                },
                Err(err) => JobRunRecord {
                    job_key: job_key.to_owned(),
                    org_id: ctx.org_id.as_str().to_owned(),
                    run_key: run_key.to_owned(),
                    worker_id: worker_id.to_owned(),
                    started_at_ms: now_ms,
                    finished_at_ms: now_ms,
                    status: JobRunStatus::Failed,
                    diagnostic: Some(format!("{}: {}", err.code, err.detail)),
                },
            }
        };

        self.port.record_run(&lease, record.clone()).await?;
        Ok(Some(record))
    }
}

fn lock_err() -> ProblemDetails {
    ProblemDetails::from_code("axioma.infra.lock_poisoned", "scheduler lock poisoned")
        .with_status(500)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::block_on_sync;
    use erp_sdk_core::{
        ActorId, ActorKind, CommandReceiptId, ModuleId, OrgId, SessionId, TenantId,
    };
    use std::collections::BTreeSet;
    use std::sync::Mutex;

    #[derive(Default)]
    struct MockSchedulerPort {
        active_leases: Mutex<BTreeSet<(String, String, String)>>,
        runs: Mutex<Vec<JobRunRecord>>,
    }

    impl SchedulerPort for MockSchedulerPort {
        fn register_job<'a>(
            &'a self,
            _spec: &'a ScheduledJobSpec,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async { Ok(()) })
        }

        fn try_acquire_lease<'a>(
            &'a self,
            job_key: &'a str,
            org_id: &'a str,
            run_key: &'a str,
            _worker_id: &'a str,
            now_ms: i64,
            lease_ms: i64,
        ) -> BoxFuture<'a, Result<Option<JobLease>, ProblemDetails>> {
            Box::pin(async move {
                let mut set = self.active_leases.lock().map_err(|_| lock_err())?;
                if !set.insert((job_key.to_owned(), org_id.to_owned(), run_key.to_owned())) {
                    return Ok(None);
                }
                Ok(Some(JobLease {
                    job_key: job_key.to_owned(),
                    org_id: org_id.to_owned(),
                    run_key: run_key.to_owned(),
                    fencing_token: 1,
                    lease_until_ms: now_ms + lease_ms,
                }))
            })
        }

        fn record_run<'a>(
            &'a self,
            _lease: &'a JobLease,
            record: JobRunRecord,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async move {
                self.runs.lock().map_err(|_| lock_err())?.push(record);
                Ok(())
            })
        }
    }

    struct OkJob;
    impl JobCallback for OkJob {
        fn run<'a>(
            &'a self,
            _ctx: &'a TenantCtx,
            _run_key: &'a str,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async { Ok(()) })
        }
    }

    fn ctx() -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
            active_role_id: "owner".to_owned(),
            policy_epoch: 1,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
            visible_direction_ids: "*".to_owned(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn scheduler_enforces_lease_and_skips_revoked_module() -> Result<(), Box<dyn std::error::Error>>
    {
        let port = Arc::new(MockSchedulerPort::default());
        let rt = SchedulerRuntime::new(Arc::clone(&port) as _);
        block_on_sync(rt.register(
            ScheduledJobSpec {
                job_key: "acme.nightly".to_owned(),
                module_id: "acme.mod".to_owned(),
                interval_secs: 60,
                misfire_policy: MisfirePolicy::Skip,
                lease_ms: 10_000,
            },
            Arc::new(OkJob),
        ))?;

        let c = ctx();
        let first = block_on_sync(rt.run_job_slot(&c, "acme.nightly", "slot-1", "w1", 1000))?;
        assert_eq!(first.map(|r| r.status), Some(JobRunStatus::Succeeded));
        // Duplicate run_key is excluded by active lease.
        let dup = block_on_sync(rt.run_job_slot(&c, "acme.nightly", "slot-1", "w2", 1001))?;
        assert!(dup.is_none());

        rt.apply_module_epoch(ModuleEpochRecord {
            module_id: ModuleId::parse("acme.mod")?,
            generation: 2,
            status: ModuleEpochStatus::SecurityRevoked,
        })?;
        let revoked = block_on_sync(rt.run_job_slot(&c, "acme.nightly", "slot-2", "w1", 2000))?;
        assert_eq!(
            revoked.map(|r| r.status),
            Some(JobRunStatus::SkippedRevoked)
        );
        Ok(())
    }
}
