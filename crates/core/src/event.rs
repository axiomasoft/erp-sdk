//! Universal domain and integration event contracts (`Layer 0`).

use std::collections::BTreeMap;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::context::{ActorKind, TenantCtx};
use crate::jcs::{
    canonicalize_jcs_string, canonicalize_jcs_value, jcs_sha256_hex, scan_json_strict,
};
use crate::problem::ProblemDetails;
use crate::ulid::{ActorId, CommandReceiptId, EventId, OrgId, PrefixedUlid, TenantId};

/// Distinguishes internal domain events from cross-boundary integration events.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EventKind {
    /// Internal bounded-context fact published within the host process.
    Domain,
    /// Cross-boundary contract event mirrored to outbox / external subscribers.
    Integration,
}

/// Immutable metadata attached to every domain or integration event.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EventMetadata {
    /// Globally unique monotonic event identifier (`evt_...`).
    pub event_id: EventId,
    /// Dotted canonical event name (e.g. `"sales_order.saved"`).
    pub event_type: String,
    /// Monotonic payload schema version (`>= 1`).
    pub schema_version: u32,
    /// Event classification (`domain` vs `integration`).
    pub kind: EventKind,
    /// Owning tenant identifier (`ten_...`).
    pub tenant_id: TenantId,
    /// Owning organization identifier (`org_...`).
    pub org_id: OrgId,
    /// Authenticated actor that originated the event (`usr_...`).
    pub actor_id: ActorId,
    /// Actor classification (`human`, `ai`, `service`).
    pub actor_kind: ActorKind,
    /// End-to-end trace/command correlation identifier (`cmd_...`).
    pub correlation_id: CommandReceiptId,
    /// Optional upstream command or event ID that caused this event.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub causation_id: Option<PrefixedUlid>,
    /// Optional idempotency key for downstream deduplication (`16..=128` printable ASCII).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub idempotency_key: Option<String>,
    /// Creation timestamp in Unix epoch milliseconds.
    pub occurred_at_utc_ms: i64,
    /// Emitting module or service identifier.
    pub producer: String,
    /// Optional ordering/sharding key (e.g. aggregate ID).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub partition_key: Option<String>,
    /// Policy epoch active when the event was emitted.
    pub policy_epoch: u64,
    /// Extensible non-PII routing headers.
    #[serde(default)]
    pub headers: BTreeMap<String, String>,
}

impl EventMetadata {
    /// Constructs validated metadata anchored to an authenticated [`TenantCtx`].
    #[must_use]
    pub fn from_tenant_ctx(
        ctx: &TenantCtx,
        event_type: impl Into<String>,
        schema_version: u32,
        kind: EventKind,
        producer: impl Into<String>,
        occurred_at_utc_ms: i64,
    ) -> Self {
        Self {
            event_id: EventId::generate(),
            event_type: event_type.into(),
            schema_version,
            kind,
            tenant_id: ctx.tenant_id.clone(),
            org_id: ctx.org_id.clone(),
            actor_id: ctx.actor_id.clone(),
            actor_kind: ctx.actor_kind,
            correlation_id: ctx.correlation_id.clone(),
            causation_id: None,
            idempotency_key: None,
            occurred_at_utc_ms,
            producer: producer.into(),
            partition_key: None,
            policy_epoch: ctx.policy_epoch,
            headers: BTreeMap::new(),
        }
    }

    /// Sets the causation identifier (command or parent event ULID).
    #[must_use]
    pub fn with_causation(mut self, causation_id: PrefixedUlid) -> Self {
        self.causation_id = Some(causation_id);
        self
    }

    /// Sets the downstream deduplication idempotency key.
    #[must_use]
    pub fn with_idempotency_key(mut self, key: impl Into<String>) -> Self {
        self.idempotency_key = Some(key.into());
        self
    }

    /// Sets the ordering partition key.
    #[must_use]
    pub fn with_partition_key(mut self, key: impl Into<String>) -> Self {
        self.partition_key = Some(key.into());
        self
    }

    /// Inserts a non-PII routing header.
    #[must_use]
    pub fn with_header(mut self, key: impl Into<String>, value: impl Into<String>) -> Self {
        self.headers.insert(key.into(), value.into());
        self
    }

    /// Validates required invariants before dispatch or persistence.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        let invalid = |msg: &str| {
            ProblemDetails::from_code("axioma.validation.invalid_payload", msg).with_status(400)
        };
        if self.event_type.is_empty()
            || self.event_type.len() > 128
            || !self.event_type.bytes().all(|b| {
                b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-')
            })
        {
            return Err(invalid("eventType must be 1..=128 chars of [a-z0-9._-]"));
        }
        if self.schema_version == 0 {
            return Err(invalid("event schemaVersion must be >= 1"));
        }
        if self.producer.trim().is_empty() {
            return Err(invalid("event producer must not be empty"));
        }
        if let Some(key) = &self.idempotency_key
            && (!(16..=128).contains(&key.len())
                || !key.bytes().all(|b| (0x21..=0x7E).contains(&b)))
        {
            return Err(invalid(
                "event idempotencyKey must be 16..=128 printable ASCII bytes",
            ));
        }
        Ok(())
    }
}

/// Canonical untyped event envelope carrying validated metadata and RFC 8785 JCS JSON payload.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EventEnvelope {
    /// Immutable event metadata.
    pub meta: EventMetadata,
    /// Canonical JCS JSON payload (zero floats).
    pub payload: Value,
}

impl EventEnvelope {
    /// Builds a validated envelope from a typed serializable payload, enforcing zero floats via
    /// strict lexical JSON scanning and RFC 8785 JCS canonicalization.
    pub fn new_from_typed<T: Serialize>(
        meta: EventMetadata,
        payload: &T,
    ) -> Result<Self, ProblemDetails> {
        meta.validate()?;
        let raw_value = serde_json::to_value(payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to serialize event payload: {e}"),
            )
            .with_status(400)
        })?;
        let canonical_jcs = canonicalize_jcs_value(&raw_value).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to canonicalize event payload: {e}"),
            )
            .with_status(400)
        })?;
        scan_json_strict(canonical_jcs.as_bytes()).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("event payload violated strict I-JSON rules: {e}"),
            )
            .with_status(400)
        })?;
        let payload: Value = serde_json::from_str(&canonical_jcs).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to parse canonical event payload: {e}"),
            )
            .with_status(400)
        })?;
        Ok(Self { meta, payload })
    }

    /// Validates metadata and ensures the JSON payload passes strict lexical I-JSON checks.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        self.meta.validate()?;
        let jcs = self.payload_jcs()?;
        scan_json_strict(jcs.as_bytes()).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("event payload violated strict I-JSON rules: {e}"),
            )
            .with_status(400)
        })
    }

    /// Serializes `payload` as a canonical RFC 8785 JCS string.
    pub fn payload_jcs(&self) -> Result<String, ProblemDetails> {
        canonicalize_jcs_string(&self.payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to serialize event payload as JCS: {e}"),
            )
            .with_status(400)
        })
    }

    /// Computes the SHA-256 hex digest of the canonical RFC 8785 JCS payload.
    pub fn payload_sha256(&self) -> Result<String, ProblemDetails> {
        jcs_sha256_hex(&self.payload).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("failed to hash event payload: {e}"),
            )
            .with_status(400)
        })
    }

    /// Deserializes the payload into a concrete type `T`.
    pub fn deserialize_payload<T: DeserializeOwned>(&self) -> Result<T, ProblemDetails> {
        serde_json::from_value(self.payload.clone()).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("event payload deserialization failed: {e}"),
            )
            .with_status(400)
        })
    }
}

/// Strongly-typed event envelope pairing [`EventMetadata`] with payload `T`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TypedEventEnvelope<T> {
    /// Immutable event metadata.
    pub meta: EventMetadata,
    /// Strongly-typed event payload.
    pub payload: T,
}

impl<T: Serialize + DeserializeOwned> TypedEventEnvelope<T> {
    /// Converts this typed envelope into a validated canonical [`EventEnvelope`].
    pub fn into_envelope(self) -> Result<EventEnvelope, ProblemDetails> {
        EventEnvelope::new_from_typed(self.meta, &self.payload)
    }

    /// Parses a canonical [`EventEnvelope`] into a typed envelope.
    pub fn try_from_envelope(env: EventEnvelope) -> Result<Self, ProblemDetails> {
        env.validate()?;
        let payload = env.deserialize_payload()?;
        Ok(Self {
            meta: env.meta,
            payload,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ulid::{ActorId, OrgId, SessionId, TenantId};

    #[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
    struct SampleEvent {
        amount_minor: String,
    }

    fn test_ctx() -> TenantCtx {
        TenantCtx {
            tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
            org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
            actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
            actor_kind: ActorKind::Human,
            session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
            active_role_id: "owner".to_owned(),
            policy_epoch: 2,
            staff_epoch: 1,
            correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 9),
            visible_direction_ids: String::new(),
            read_sensitive: false,
            operational_unit_id: None,
            scope_attrs: BTreeMap::new(),
        }
    }

    #[test]
    fn event_envelope_roundtrips_with_jcs_digest_and_rejects_bad_meta() -> Result<(), ProblemDetails>
    {
        let meta = EventMetadata::from_tenant_ctx(
            &test_ctx(),
            "order.created",
            1,
            EventKind::Integration,
            "vendor.orders",
            1_700_000_000_123,
        )
        .with_idempotency_key("evt_idem_key_00001")
        .with_partition_key("ord_01");
        let env = EventEnvelope::new_from_typed(
            meta,
            &SampleEvent {
                amount_minor: "15000".to_owned(),
            },
        )?;
        assert_eq!(env.payload_sha256()?.len(), 64);
        let typed: TypedEventEnvelope<SampleEvent> = TypedEventEnvelope::try_from_envelope(env)?;
        assert_eq!(typed.payload.amount_minor, "15000");

        let bad_meta = EventMetadata::from_tenant_ctx(
            &test_ctx(),
            "INVALID TYPE",
            0,
            EventKind::Domain,
            "",
            0,
        );
        assert!(bad_meta.validate().is_err());
        Ok(())
    }
}
