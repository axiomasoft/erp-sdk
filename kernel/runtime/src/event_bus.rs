//! Modular event bus supporting middlewares, wildcard routing, outbox mirroring, and inbox dedup.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_core::{
    EventEnvelope, EventKind, ModuleEpochRecord, ModuleEpochStatus, ModuleId, ProblemDetails,
    TenantCtx,
};
use erp_sdk_ports::{
    BoxFuture, EventBus, EventMiddleware, EventPublisher, EventSubscriber, InboxClaimVerdict,
    InboxPort, NextEvent, OutboxEvent, OutboxPort, topic_matches,
};

/// Error propagation strategy when dispatching an event to subscribers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum DeliveryMode {
    /// Stop and return the first subscriber error (fail-closed).
    #[default]
    StrictFailClosed,
    /// Record subscriber failures in tracing/inbox and continue delivering remaining subscribers.
    ContinueOnError,
}

struct RegisteredSubscriber {
    module_id: Option<ModuleId>,
    subscriber: Arc<dyn EventSubscriber>,
}

/// Publish/subscribe event bus supporting middlewares, outbox mirroring, and inbox deduplication.
pub struct ModularEventBus {
    subscribers: RwLock<Vec<RegisteredSubscriber>>,
    middlewares: RwLock<Vec<Arc<dyn EventMiddleware>>>,
    outbox: RwLock<Option<Arc<dyn OutboxPort>>>,
    inbox: RwLock<Option<Arc<dyn InboxPort>>>,
    epochs: RwLock<BTreeMap<String, ModuleEpochRecord>>,
    delivery_mode: DeliveryMode,
}

impl Default for ModularEventBus {
    fn default() -> Self {
        Self::new(DeliveryMode::StrictFailClosed)
    }
}

impl ModularEventBus {
    /// Creates an event bus with the given [`DeliveryMode`].
    #[must_use]
    pub fn new(delivery_mode: DeliveryMode) -> Self {
        Self {
            subscribers: RwLock::new(Vec::new()),
            middlewares: RwLock::new(Vec::new()),
            outbox: RwLock::new(None),
            inbox: RwLock::new(None),
            epochs: RwLock::new(BTreeMap::new()),
            delivery_mode,
        }
    }

    /// Applies an authoritative [`ModuleEpochRecord`]; inactive module subscribers stop receiving events.
    pub fn apply_module_epoch(&self, record: ModuleEpochRecord) -> Result<(), ProblemDetails> {
        let mut epochs = self.epochs.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "event bus poisoned")
                .with_status(500)
        })?;
        if let Some(prev) = epochs.get(record.module_id.as_str())
            && prev.status == ModuleEpochStatus::SecurityRevoked
        {
            return Ok(());
        }
        epochs.insert(record.module_id.as_str().to_owned(), record);
        Ok(())
    }

    /// Configures an [`OutboxPort`] receiving every [`EventKind::Integration`] event automatically.
    pub fn set_outbox(&self, outbox: Arc<dyn OutboxPort>) {
        if let Ok(mut guard) = self.outbox.write() {
            *guard = Some(outbox);
        }
    }

    /// Configures an [`InboxPort`] for per-subscriber idempotent consumption.
    pub fn set_inbox(&self, inbox: Arc<dyn InboxPort>) {
        if let Ok(mut guard) = self.inbox.write() {
            *guard = Some(inbox);
        }
    }

    /// Adds an event publishing middleware.
    pub fn add_middleware(&self, mw: Arc<dyn EventMiddleware>) {
        if let Ok(mut list) = self.middlewares.write() {
            list.push(mw);
        }
    }

    /// Registers a subscriber optionally owned by `module_id`.
    pub fn register_subscriber(
        &self,
        module_id: Option<ModuleId>,
        subscriber: Arc<dyn EventSubscriber>,
    ) -> Result<(), ProblemDetails> {
        let mut list = self.subscribers.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "event bus poisoned")
                .with_status(500)
        })?;
        let id = subscriber.subscriber_id();
        if list.iter().any(|s| s.subscriber.subscriber_id() == id) {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!("event subscriber `{id}` is already registered"),
            )
            .with_status(409));
        }
        list.push(RegisteredSubscriber {
            module_id,
            subscriber,
        });
        Ok(())
    }

    /// Removes all subscribers owned by `module_id`.
    pub fn unregister_module(&self, module_id: &ModuleId) {
        if let Ok(mut list) = self.subscribers.write() {
            list.retain(|entry| entry.module_id.as_ref() != Some(module_id));
        }
    }

    fn execute_chain<'b>(
        &'b self,
        mws: &'b [Arc<dyn EventMiddleware>],
        ctx: &'b TenantCtx,
        event: EventEnvelope,
    ) -> BoxFuture<'b, Result<(), ProblemDetails>> {
        Box::pin(async move {
            if let Some((first, rest)) = mws.split_first() {
                let next: NextEvent<'b> = Box::new(move |c: &'b TenantCtx, e: EventEnvelope| {
                    self.execute_chain(rest, c, e)
                });
                return first.intercept(ctx, event, next).await;
            }
            self.deliver(ctx, &event).await
        })
    }

    async fn deliver(&self, ctx: &TenantCtx, event: &EventEnvelope) -> Result<(), ProblemDetails> {
        event.validate()?;

        if event.meta.kind == EventKind::Integration {
            let outbox = self.outbox.read().ok().and_then(|g| g.clone());
            if let Some(ob) = outbox {
                let outbox_event = OutboxEvent {
                    event_id: event.meta.event_id.clone().into(),
                    org_id: event.meta.org_id.clone(),
                    topic: event.meta.event_type.clone(),
                    payload_jcs: event.payload_jcs()?,
                    occurred_at_utc_ms: event.meta.occurred_at_utc_ms,
                };
                ob.enqueue_event(ctx, outbox_event).await?;
            }
        }

        let targets: Vec<Arc<dyn EventSubscriber>> = {
            let revoked = self.epochs.read().ok();
            self.subscribers
                .read()
                .map(|list| {
                    list.iter()
                        .filter(|entry| {
                            let active = entry.module_id.as_ref().is_none_or(|mid| {
                                revoked
                                    .as_ref()
                                    .and_then(|m| m.get(mid.as_str()))
                                    .is_none_or(|rec| rec.status == ModuleEpochStatus::Active)
                            });
                            active
                                && entry
                                    .subscriber
                                    .topic_patterns()
                                    .iter()
                                    .any(|pat| topic_matches(pat, &event.meta.event_type))
                        })
                        .map(|entry| Arc::clone(&entry.subscriber))
                        .collect()
                })
                .unwrap_or_default()
        };

        let inbox = self.inbox.read().ok().and_then(|g| g.clone());
        let dedup_key = event
            .meta
            .idempotency_key
            .clone()
            .unwrap_or_else(|| event.meta.event_id.to_string());
        let payload_sha = event.payload_sha256()?;

        for sub in targets {
            let consumer_id = sub.subscriber_id().to_owned();
            if let Some(ib) = &inbox {
                match ib
                    .claim_once(
                        ctx,
                        &consumer_id,
                        &dedup_key,
                        &event.meta.event_id,
                        &payload_sha,
                    )
                    .await?
                {
                    InboxClaimVerdict::Admitted => {}
                    InboxClaimVerdict::DuplicateCompleted => continue,
                    InboxClaimVerdict::DuplicateInProgress => {
                        let err = ProblemDetails::from_code(
                            "axioma.idempotency.command_in_progress",
                            format!("event already being processed by `{consumer_id}`"),
                        )
                        .with_status(409)
                        .with_retryable(true);
                        if self.delivery_mode == DeliveryMode::StrictFailClosed {
                            return Err(err);
                        }
                        continue;
                    }
                    InboxClaimVerdict::PayloadConflict => {
                        let err = ProblemDetails::from_code(
                            "axioma.idempotency.fingerprint_mismatch",
                            format!("inbox payload mismatch for consumer `{consumer_id}`"),
                        )
                        .with_status(422);
                        if self.delivery_mode == DeliveryMode::StrictFailClosed {
                            return Err(err);
                        }
                        continue;
                    }
                }
            }

            match sub.on_event(ctx, event).await {
                Ok(()) => {
                    if let Some(ib) = &inbox {
                        ib.mark_processed(ctx, &consumer_id, &dedup_key).await?;
                    }
                }
                Err(err) => {
                    if let Some(ib) = &inbox {
                        let _ = ib
                            .mark_failed(ctx, &consumer_id, &dedup_key, &err.detail)
                            .await;
                    }
                    if self.delivery_mode == DeliveryMode::StrictFailClosed {
                        return Err(err);
                    }
                    tracing::warn!(
                        consumer_id = %consumer_id,
                        event_type = %event.meta.event_type,
                        code = %err.code,
                        "event subscriber failed in continue-on-error mode"
                    );
                }
            }
        }
        Ok(())
    }
}

impl EventPublisher for ModularEventBus {
    fn publish<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        event: EventEnvelope,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async move {
            let mws: Vec<Arc<dyn EventMiddleware>> = self
                .middlewares
                .read()
                .map(|g| g.clone())
                .unwrap_or_default();
            self.execute_chain(&mws, ctx, event).await
        })
    }
}

impl EventBus for ModularEventBus {
    fn subscribe(&self, subscriber: Arc<dyn EventSubscriber>) -> Result<(), ProblemDetails> {
        self.register_subscriber(None, subscriber)
    }
}
