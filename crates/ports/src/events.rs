//! Universal event bus, subscriber, middleware, and transactional inbox ports (`Layer 0`).

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

use crate::BoxFuture;
use erp_sdk_core::{EventEnvelope, EventId, EventKind, EventMetadata, ProblemDetails, TenantCtx};

/// Typed internal bounded-context domain event marker.
pub trait DomainEvent: Serialize + DeserializeOwned + Send + Sync + 'static {
    /// Canonical dotted event type (e.g. `"credit_limit.updated"`).
    const EVENT_TYPE: &'static str;
    /// Schema version (`>= 1`).
    const SCHEMA_VERSION: u32 = 1;
    /// Event kind (always [`EventKind::Domain`]).
    const KIND: EventKind = EventKind::Domain;

    /// Converts this typed event into a canonical [`EventEnvelope`] bound to `ctx`.
    fn to_envelope(
        &self,
        ctx: &TenantCtx,
        producer: &str,
        occurred_at_utc_ms: i64,
    ) -> Result<EventEnvelope, ProblemDetails> {
        let meta = EventMetadata::from_tenant_ctx(
            ctx,
            Self::EVENT_TYPE,
            Self::SCHEMA_VERSION,
            Self::KIND,
            producer,
            occurred_at_utc_ms,
        );
        EventEnvelope::new_from_typed(meta, self)
    }
}

/// Typed cross-boundary integration event marker (mirrored to outbox).
pub trait IntegrationEvent: Serialize + DeserializeOwned + Send + Sync + 'static {
    /// Canonical dotted event type (e.g. `"credit_limit.breached"`).
    const EVENT_TYPE: &'static str;
    /// Schema version (`>= 1`).
    const SCHEMA_VERSION: u32 = 1;
    /// Event kind (always [`EventKind::Integration`]).
    const KIND: EventKind = EventKind::Integration;

    /// Converts this typed event into a canonical [`EventEnvelope`] bound to `ctx`.
    fn to_envelope(
        &self,
        ctx: &TenantCtx,
        producer: &str,
        occurred_at_utc_ms: i64,
    ) -> Result<EventEnvelope, ProblemDetails> {
        let meta = EventMetadata::from_tenant_ctx(
            ctx,
            Self::EVENT_TYPE,
            Self::SCHEMA_VERSION,
            Self::KIND,
            producer,
            occurred_at_utc_ms,
        );
        EventEnvelope::new_from_typed(meta, self)
    }
}

/// Port for publishing validated [`EventEnvelope`]s.
pub trait EventPublisher: Send + Sync {
    /// Publishes an event envelope within `ctx`.
    fn publish<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        event: EventEnvelope,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Subscriber receiving matching event envelopes dispatched by an [`EventBus`].
pub trait EventSubscriber: Send + Sync {
    /// Stable unique consumer name (used for inbox deduplication and diagnostics).
    fn subscriber_id(&self) -> &str;
    /// Topic pattern list (`"exact.event"`, `"prefix.*"`, or `"*"`).
    fn topic_patterns(&self) -> &[String];
    /// Processes a matching validated event envelope.
    fn on_event<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        event: &'a EventEnvelope,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Continuation passed to [`EventMiddleware`].
pub type NextEvent<'a> = Box<
    dyn FnOnce(&'a TenantCtx, EventEnvelope) -> BoxFuture<'a, Result<(), ProblemDetails>>
        + Send
        + 'a,
>;

/// Middleware executed around event publishing.
pub trait EventMiddleware: Send + Sync {
    /// Intercepts `event` before routing to subscribers/outbox.
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        event: EventEnvelope,
        next: NextEvent<'a>,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Full publish/subscribe event bus contract.
pub trait EventBus: EventPublisher {
    /// Registers a subscriber dynamically.
    fn subscribe(
        &self,
        subscriber: std::sync::Arc<dyn EventSubscriber>,
    ) -> Result<(), ProblemDetails>;
}

/// Result of attempting to claim an inbound event/message inside an [`InboxPort`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum InboxClaimVerdict {
    /// First delivery with this `(consumer, dedup_key)`; caller may process it.
    Admitted,
    /// Already processed with matching payload digest; skip cleanly.
    DuplicateCompleted,
    /// Another worker is currently processing this message.
    DuplicateInProgress,
    /// Key was previously seen with a different payload SHA-256 digest (conflict!).
    PayloadConflict,
}

/// Durable or in-memory inbox receipt tracking idempotent consumption.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InboxRecord {
    /// Consumer / subscriber identifier.
    pub consumer_id: String,
    /// Deduplication key (event ID or external idempotency key).
    pub dedup_key: String,
    /// Event identifier (`evt_...`).
    pub event_id: EventId,
    /// SHA-256 hex digest of the canonical JCS payload.
    pub payload_sha256: String,
    /// Claim timestamp in Unix epoch milliseconds.
    pub claimed_at_utc_ms: i64,
    /// Completion timestamp in Unix epoch milliseconds, if processed.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub processed_at_utc_ms: Option<i64>,
    /// Last recorded error detail when failed.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_error: Option<String>,
}

/// Transactional inbox port ensuring exactly-once handler side effects per consumer.
pub trait InboxPort: Send + Sync {
    /// Attempts to claim `(consumer_id, dedup_key)` for `payload_sha256`.
    fn claim_once<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
        event_id: &'a EventId,
        payload_sha256: &'a str,
    ) -> BoxFuture<'a, Result<InboxClaimVerdict, ProblemDetails>>;

    /// Marks a claimed inbox record as successfully processed.
    fn mark_processed<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Records failure details so the inbox record can be retried or dead-lettered.
    fn mark_failed<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
        reason: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;
}

/// Matches a dotted `topic` against `"*"`, exact match, or trailing `".*"` prefix wildcard.
#[must_use]
pub fn topic_matches(pattern: &str, topic: &str) -> bool {
    if pattern == "*" || pattern == topic {
        return true;
    }
    if let Some(prefix) = pattern.strip_suffix(".*") {
        return topic
            .strip_prefix(prefix)
            .is_some_and(|rest| rest.starts_with('.'));
    }
    false
}

#[cfg(test)]
mod tests {
    use super::topic_matches;

    #[test]
    fn wildcard_topic_matching_handles_exact_prefix_and_star() {
        assert!(topic_matches("*", "credit_limit.breached"));
        assert!(topic_matches(
            "credit_limit.breached",
            "credit_limit.breached"
        ));
        assert!(topic_matches("credit_limit.*", "credit_limit.breached"));
        assert!(topic_matches("credit_limit.*", "credit_limit.sub.event"));
        assert!(!topic_matches("credit_limit.*", "credit_limit"));
        assert!(!topic_matches(
            "credit_limit.*",
            "credit_limit_extra.breached"
        ));
        assert!(!topic_matches("a.b", "a.c"));
    }
}
