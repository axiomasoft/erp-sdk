//! Pure Durable Outbox / Inbox contracts and state-machine relay engine (`EventRelayEngine`).
//! Strictly zero Tokio/DB/HTTP dependencies.

use std::sync::Arc;

use erp_sdk_core::{EventEnvelope, ProblemDetails, TenantCtx};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};

/// Claimed durable outbox message bound to a lease and fencing epoch.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OutboxRecord {
    /// Durable outbox row identifier.
    pub outbox_id: String,
    /// Owning organization ID.
    pub org_id: String,
    /// Versioned event envelope persisted inside business TX2.
    pub event: EventEnvelope,
    /// Number of delivery attempts performed so far.
    pub attempt_count: u32,
    /// Monotonic fencing token issued when claiming this batch.
    pub fencing_token: u64,
}

/// Summary metrics emitted by a single [`EventRelayEngine::relay_once`] cycle.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct RelayTickReport {
    /// Rows claimed in this tick.
    pub claimed: usize,
    /// Rows fully dispatched and acknowledged.
    pub dispatched: usize,
    /// Rows scheduled for retry with exponential backoff.
    pub retried: usize,
    /// Rows moved to DLQ after exhausting attempts.
    pub dead_lettered: usize,
    /// Deliveries skipped because inbox already recorded `(org_id, subscriber_id, event_id)`.
    pub deduplicated: usize,
}

/// Durable transactional outbox storage port implemented by PG19 / SQLite host adapters.
pub trait DurableOutboxPort: Send + Sync {
    /// Enqueues an event envelope inside the active business transaction/store.
    fn enqueue<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        event: EventEnvelope,
    ) -> BoxFuture<'a, Result<String, ProblemDetails>>;

    /// Atomically claims up to `limit` pending records using a time-bounded lease.
    fn claim_batch<'a>(
        &'a self,
        worker_id: &'a str,
        now_ms: i64,
        lease_ms: i64,
        limit: u32,
    ) -> BoxFuture<'a, Result<Vec<OutboxRecord>, ProblemDetails>>;

    /// Marks an outbox row as dispatched (fenced by `fencing_token`).
    fn mark_dispatched<'a>(
        &'a self,
        outbox_id: &'a str,
        fencing_token: u64,
        now_ms: i64,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Schedules a failed row for retry at `next_attempt_at_ms` with diagnostic message.
    fn schedule_retry<'a>(
        &'a self,
        outbox_id: &'a str,
        fencing_token: u64,
        next_attempt_at_ms: i64,
        last_error: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Moves an unrecoverable row to the dead-letter queue (DLQ).
    fn move_to_dlq<'a>(
        &'a self,
        outbox_id: &'a str,
        fencing_token: u64,
        now_ms: i64,
        reason: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Exactly-once consumer deduplication port (`PRIMARY KEY (org_id, subscriber_id, event_id)`).
pub trait InboxDeduplicationPort: Send + Sync {
    /// Atomically claims `(org_id, subscriber_id, event_id)`. Returns `true` if first delivery.
    fn try_claim<'a>(
        &'a self,
        org_id: &'a str,
        subscriber_id: &'a str,
        event_id: &'a str,
        now_ms: i64,
    ) -> BoxFuture<'a, Result<bool, ProblemDetails>>;
}

/// Callback invoked by [`EventRelayEngine`] to fan out a claimed event to subscribers.
pub trait RelayDispatcher: Send + Sync {
    /// Returns subscriber IDs subscribed to `event`.
    fn matching_subscribers(&self, event: &EventEnvelope) -> Vec<String>;

    /// Delivers `event` to a single subscriber `subscriber_id`.
    fn deliver<'a>(
        &'a self,
        subscriber_id: &'a str,
        event: &'a EventEnvelope,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Backoff and retry configuration for [`EventRelayEngine`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RelayConfig {
    /// Worker identifier stamped on leases.
    pub worker_id: &'static str,
    /// Lease duration in milliseconds.
    pub lease_ms: i64,
    /// Maximum number of claimed rows per tick.
    pub batch_size: u32,
    /// Maximum delivery attempts before DLQ transition.
    pub max_attempts: u32,
    /// Base backoff delay in milliseconds.
    pub base_backoff_ms: i64,
    /// Maximum backoff cap in milliseconds.
    pub max_backoff_ms: i64,
}

impl Default for RelayConfig {
    fn default() -> Self {
        Self {
            worker_id: "erp-sdk-relay",
            lease_ms: 30_000,
            batch_size: 64,
            max_attempts: 5,
            base_backoff_ms: 1_000,
            max_backoff_ms: 300_000,
        }
    }
}

/// Pure outbox relay state-machine orchestrating lease claim, inbox dedup, retry, and DLQ.
pub struct EventRelayEngine {
    outbox: Arc<dyn DurableOutboxPort>,
    inbox: Arc<dyn InboxDeduplicationPort>,
    config: RelayConfig,
}

impl EventRelayEngine {
    /// Builds a new relay engine over durable outbox and inbox ports.
    #[must_use]
    pub fn new(
        outbox: Arc<dyn DurableOutboxPort>,
        inbox: Arc<dyn InboxDeduplicationPort>,
        config: RelayConfig,
    ) -> Self {
        Self {
            outbox,
            inbox,
            config,
        }
    }

    /// Computes capped exponential backoff in milliseconds for 1-based `attempt`.
    #[must_use]
    pub fn backoff_ms(&self, attempt: u32) -> i64 {
        let exp = attempt.saturating_sub(1).min(20);
        let mult = 1_i64.checked_shl(exp).unwrap_or(i64::MAX);
        self.config
            .base_backoff_ms
            .saturating_mul(mult)
            .min(self.config.max_backoff_ms)
    }

    /// Executes a single claim-dispatch-ack cycle.
    pub async fn relay_once(
        &self,
        dispatcher: &dyn RelayDispatcher,
        now_ms: i64,
    ) -> Result<RelayTickReport, ProblemDetails> {
        let claimed = self
            .outbox
            .claim_batch(
                self.config.worker_id,
                now_ms,
                self.config.lease_ms,
                self.config.batch_size,
            )
            .await?;
        let mut report = RelayTickReport {
            claimed: claimed.len(),
            ..RelayTickReport::default()
        };

        for rec in claimed {
            let subs = dispatcher.matching_subscribers(&rec.event);
            let mut failed: Option<String> = None;
            for sub in subs {
                let first = self
                    .inbox
                    .try_claim(
                        &rec.org_id,
                        &sub,
                        &rec.event.meta.event_id.to_string(),
                        now_ms,
                    )
                    .await?;
                if !first {
                    report.deduplicated += 1;
                    continue;
                }
                if let Err(err) = dispatcher.deliver(&sub, &rec.event).await {
                    failed = Some(format!("{sub}: {}: {}", err.code, err.detail));
                    break;
                }
            }
            match failed {
                None => {
                    self.outbox
                        .mark_dispatched(&rec.outbox_id, rec.fencing_token, now_ms)
                        .await?;
                    report.dispatched += 1;
                }
                Some(reason) => {
                    let next_attempt = rec.attempt_count.saturating_add(1);
                    if next_attempt >= self.config.max_attempts {
                        self.outbox
                            .move_to_dlq(&rec.outbox_id, rec.fencing_token, now_ms, &reason)
                            .await?;
                        report.dead_lettered += 1;
                    } else {
                        let next_at = now_ms.saturating_add(self.backoff_ms(next_attempt));
                        self.outbox
                            .schedule_retry(&rec.outbox_id, rec.fencing_token, next_at, &reason)
                            .await?;
                        report.retried += 1;
                    }
                }
            }
        }
        Ok(report)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::block_on_sync;
    use erp_sdk_core::{
        ActorId, ActorKind, CommandReceiptId, EventKind, EventMetadata, OrgId, SessionId, TenantId,
    };
    use std::collections::{BTreeMap, BTreeSet};
    use std::sync::Mutex;

    #[derive(Default)]
    struct MockOutbox {
        rows: Mutex<Vec<(OutboxRecord, bool, bool)>>,
    }

    impl DurableOutboxPort for MockOutbox {
        fn enqueue<'a>(
            &'a self,
            ctx: &'a TenantCtx,
            event: EventEnvelope,
        ) -> BoxFuture<'a, Result<String, ProblemDetails>> {
            Box::pin(async move {
                let mut rows = self.rows.lock().map_err(|_| err("lock"))?;
                let id = format!("ob_{}", rows.len() + 1);
                rows.push((
                    OutboxRecord {
                        outbox_id: id.clone(),
                        org_id: ctx.org_id.as_str().to_owned(),
                        event,
                        attempt_count: 0,
                        fencing_token: 1,
                    },
                    false,
                    false,
                ));
                Ok(id)
            })
        }

        fn claim_batch<'a>(
            &'a self,
            _worker_id: &'a str,
            _now_ms: i64,
            _lease_ms: i64,
            limit: u32,
        ) -> BoxFuture<'a, Result<Vec<OutboxRecord>, ProblemDetails>> {
            Box::pin(async move {
                let mut rows = self.rows.lock().map_err(|_| err("lock"))?;
                let mut out = Vec::new();
                for (rec, done, dlq) in rows.iter_mut() {
                    if !*done && !*dlq && out.len() < limit as usize {
                        rec.fencing_token += 1;
                        out.push(rec.clone());
                    }
                }
                Ok(out)
            })
        }

        fn mark_dispatched<'a>(
            &'a self,
            outbox_id: &'a str,
            _fencing_token: u64,
            _now_ms: i64,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async move {
                let mut rows = self.rows.lock().map_err(|_| err("lock"))?;
                if let Some((_, done, _)) =
                    rows.iter_mut().find(|(r, _, _)| r.outbox_id == outbox_id)
                {
                    *done = true;
                }
                Ok(())
            })
        }

        fn schedule_retry<'a>(
            &'a self,
            outbox_id: &'a str,
            _fencing_token: u64,
            _next_attempt_at_ms: i64,
            _last_error: &'a str,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async move {
                let mut rows = self.rows.lock().map_err(|_| err("lock"))?;
                if let Some((rec, _, _)) =
                    rows.iter_mut().find(|(r, _, _)| r.outbox_id == outbox_id)
                {
                    rec.attempt_count += 1;
                }
                Ok(())
            })
        }

        fn move_to_dlq<'a>(
            &'a self,
            outbox_id: &'a str,
            _fencing_token: u64,
            _now_ms: i64,
            _reason: &'a str,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async move {
                let mut rows = self.rows.lock().map_err(|_| err("lock"))?;
                if let Some((_, _, dlq)) =
                    rows.iter_mut().find(|(r, _, _)| r.outbox_id == outbox_id)
                {
                    *dlq = true;
                }
                Ok(())
            })
        }
    }

    #[derive(Default)]
    struct MockInbox {
        seen: Mutex<BTreeSet<(String, String, String)>>,
    }

    impl InboxDeduplicationPort for MockInbox {
        fn try_claim<'a>(
            &'a self,
            org_id: &'a str,
            subscriber_id: &'a str,
            event_id: &'a str,
            _now_ms: i64,
        ) -> BoxFuture<'a, Result<bool, ProblemDetails>> {
            Box::pin(async move {
                let mut seen = self.seen.lock().map_err(|_| err("lock"))?;
                Ok(seen.insert((
                    org_id.to_owned(),
                    subscriber_id.to_owned(),
                    event_id.to_owned(),
                )))
            })
        }
    }

    struct MockDisp {
        fail: bool,
        calls: Mutex<usize>,
    }

    impl RelayDispatcher for MockDisp {
        fn matching_subscribers(&self, _event: &EventEnvelope) -> Vec<String> {
            vec!["sub.a".to_owned()]
        }
        fn deliver<'a>(
            &'a self,
            _subscriber_id: &'a str,
            _event: &'a EventEnvelope,
        ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
            Box::pin(async move {
                *self.calls.lock().map_err(|_| err("lock"))? += 1;
                if self.fail { Err(err("boom")) } else { Ok(()) }
            })
        }
    }

    fn err(msg: &str) -> ProblemDetails {
        ProblemDetails::from_code("axioma.test.err", msg.to_owned()).with_status(500)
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

    fn event(seq: u64) -> EventEnvelope {
        EventEnvelope {
            meta: EventMetadata {
                event_id: erp_sdk_core::EventId::from_parts(1_700_000_000_000, 0, seq),
                event_type: "doc.posted".to_owned(),
                schema_version: 1,
                kind: EventKind::Integration,
                tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
                org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
                actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
                actor_kind: ActorKind::Human,
                correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 1),
                causation_id: None,
                idempotency_key: Some(format!("idem-key-000000000{seq}")),
                occurred_at_utc_ms: 1_700_000_000_000,
                producer: "erp.test".to_owned(),
                partition_key: None,
                policy_epoch: 1,
                headers: BTreeMap::new(),
            },
            payload: serde_json::json!({"ok": true}),
        }
    }

    #[test]
    fn relay_dispatches_dedups_retries_and_dlqs() -> Result<(), Box<dyn std::error::Error>> {
        let outbox = Arc::new(MockOutbox::default());
        let inbox = Arc::new(MockInbox::default());
        let engine = EventRelayEngine::new(
            Arc::clone(&outbox) as _,
            Arc::clone(&inbox) as _,
            RelayConfig {
                max_attempts: 2,
                base_backoff_ms: 100,
                max_backoff_ms: 1_000,
                ..RelayConfig::default()
            },
        );
        assert_eq!(engine.backoff_ms(1), 100);
        assert_eq!(engine.backoff_ms(2), 200);
        assert_eq!(engine.backoff_ms(20), 1_000);

        let c = ctx();
        block_on_sync(outbox.enqueue(&c, event(1)))?;
        let ok_disp = MockDisp {
            fail: false,
            calls: Mutex::new(0),
        };
        let r1 = block_on_sync(engine.relay_once(&ok_disp, 1_000))?;
        assert_eq!(r1.dispatched, 1);
        assert_eq!(*ok_disp.calls.lock().map_err(|_| err("lock"))?, 1);

        // Duplicate event ID is skipped by inbox dedup.
        block_on_sync(outbox.enqueue(&c, event(1)))?;
        let r2 = block_on_sync(engine.relay_once(&ok_disp, 2_000))?;
        assert_eq!(r2.deduplicated, 1);
        assert_eq!(r2.dispatched, 1);
        assert_eq!(*ok_disp.calls.lock().map_err(|_| err("lock"))?, 1);

        // Failing subscriber retries then DLQs after max_attempts.
        block_on_sync(outbox.enqueue(&c, event(2)))?;
        let fail_disp = MockDisp {
            fail: true,
            calls: Mutex::new(0),
        };
        let r3 = block_on_sync(engine.relay_once(&fail_disp, 3_000))?;
        assert_eq!(r3.retried, 1);
        // Reset inbox so retry attempt actually invokes deliver again.
        inbox.seen.lock().map_err(|_| err("lock"))?.clear();
        let r4 = block_on_sync(engine.relay_once(&fail_disp, 4_000))?;
        assert_eq!(r4.dead_lettered, 1);
        Ok(())
    }
}
