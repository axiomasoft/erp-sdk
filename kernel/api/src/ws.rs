//! Two-step ticketed WebSocket `/ws/v1/intents` poke hub seam:
//! - 32-byte single-use ticket (`TTL = 30 s`)
//! - `orgId` channel isolation -> close `1008`
//! - `resume` / `resync_required` backed by `erp_sdk_core::RingBuffer`
//! - Instant close `4001` upon `staff_epoch` bump; `1001 Going Away` on shutdown.

use std::collections::HashMap;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use erp_sdk_core::{
    ActorId, CommandReceiptId, OrgId, ProblemDetails, RingBuffer, RingBufferResume, SessionId,
};
use serde::{Deserialize, Serialize};
use tokio::sync::{broadcast, watch};
use tokio_util::sync::CancellationToken;

/// Canonical WebSocket subprotocol echoed in the 101 Switching Protocols response.
pub const WS_INTENTS_SUBPROTOCOL: &str = "axioma.intents.v1";
/// Single-use WS ticket time-to-live (`30 s`).
pub const WS_TICKET_TTL_SECONDS: i64 = 30;
/// Close code for instant revocation on `staff_epoch` bump.
pub const WS_CLOSE_STAFF_EPOCH_REVOKED: u16 = 4001;
/// RFC 6455 close code for Policy Violation (`orgId` isolation breach).
pub const WS_CLOSE_POLICY_VIOLATION: u16 = 1008;
/// RFC 6455 close code for Graceful Shutdown (`Going Away`).
pub const WS_CLOSE_GOING_AWAY: u16 = 1001;

/// Bound ticket metadata stored for single-use redemption.
#[derive(Debug, Clone)]
pub struct WsTicketRecord {
    /// Owning organization ID (`org_...`).
    pub org_id: OrgId,
    /// Authenticated actor ID (`usr_...`).
    pub actor_id: ActorId,
    /// Active session ID (`ses_...`).
    pub session_id: SessionId,
    /// `staff_epoch` captured when ticket was issued.
    pub staff_epoch: u64,
    /// Ticket expiration Unix epoch seconds.
    pub expires_at_epoch_secs: i64,
}

/// Live intent event stored in [`RingBuffer`] and fanned out to org-scoped WS subscribers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IntentEvent {
    /// Monotonic event sequence number.
    pub seq: u64,
    /// Prefixed ULID event identifier (`cmd_...`).
    pub event_id: String,
    /// Owning organization ID (`org_...`).
    pub org_id: String,
    /// Channel topic.
    pub channel: String,
    /// Intent event type.
    pub intent_type: String,
    /// Structured JSON payload.
    pub payload: serde_json::Value,
}

/// Shared WebSocket intent hub managing single-use tickets, per-org `RingBuffer`, and epoch revocations.
pub struct WsIntentHub {
    tickets: Mutex<HashMap<String, WsTicketRecord>>,
    rings: Mutex<HashMap<String, RingBuffer<IntentEvent>>>,
    actor_staff_epochs: Mutex<HashMap<String, u64>>,
    ring_capacity: usize,
    event_tx: broadcast::Sender<IntentEvent>,
    epoch_rev_tx: watch::Sender<u64>,
    event_seq: AtomicU64,
    active_connections: AtomicU64,
    shutdown_token: CancellationToken,
}

impl WsIntentHub {
    /// Creates a new WebSocket hub with per-org ring buffer capacity and shutdown token.
    #[must_use]
    pub fn new(ring_capacity: usize, shutdown_token: CancellationToken) -> Self {
        let (event_tx, _) = broadcast::channel(256);
        let (epoch_rev_tx, _) = watch::channel(0u64);
        Self {
            tickets: Mutex::new(HashMap::new()),
            rings: Mutex::new(HashMap::new()),
            actor_staff_epochs: Mutex::new(HashMap::new()),
            ring_capacity: ring_capacity.max(1),
            event_tx,
            epoch_rev_tx,
            event_seq: AtomicU64::new(1),
            active_connections: AtomicU64::new(0),
            shutdown_token,
        }
    }

    /// Issues a cryptographically random 32-byte single-use base64url ticket (`TTL = 30s`).
    pub fn issue_ticket(
        &self,
        org_id: OrgId,
        actor_id: ActorId,
        session_id: SessionId,
        staff_epoch: u64,
        now_epoch_secs: i64,
    ) -> Result<(String, i64), ProblemDetails> {
        let mut raw = [0u8; 32];
        getrandom::fill(&mut raw).map_err(|_| {
            ProblemDetails::from_code("axioma.infra.rng_unavailable", "OS RNG unavailable")
                .with_status(503)
        })?;
        let token = URL_SAFE_NO_PAD.encode(raw);
        let expires = now_epoch_secs.saturating_add(WS_TICKET_TTL_SECONDS);
        let record = WsTicketRecord {
            org_id,
            actor_id,
            session_id,
            staff_epoch,
            expires_at_epoch_secs: expires,
        };
        if let Ok(mut guard) = self.tickets.lock() {
            guard.insert(token.clone(), record);
        }
        Ok((token, expires))
    }

    /// Consumes a single-use ticket if valid and unexpired.
    #[must_use]
    pub fn consume_ticket(&self, token: &str, now_epoch_secs: i64) -> Option<WsTicketRecord> {
        let record = self.tickets.lock().ok()?.remove(token)?;
        (record.expires_at_epoch_secs >= now_epoch_secs).then_some(record)
    }

    /// Publishes an org-scoped intent event into the `RingBuffer` and broadcast channel.
    pub fn publish_event(
        &self,
        org_id: &OrgId,
        channel: impl Into<String>,
        intent_type: impl Into<String>,
        payload: serde_json::Value,
    ) -> IntentEvent {
        let seq = self.event_seq.fetch_add(1, Ordering::Relaxed);
        let event_id = CommandReceiptId::generate().to_string();
        let event = IntentEvent {
            seq,
            event_id: event_id.clone(),
            org_id: org_id.to_string(),
            channel: channel.into(),
            intent_type: intent_type.into(),
            payload,
        };
        if let Ok(mut rings) = self.rings.lock() {
            let ring = rings
                .entry(org_id.to_string())
                .or_insert_with(|| RingBuffer::new(self.ring_capacity));
            ring.push(event_id, event.clone());
        }
        let _ = self.event_tx.send(event.clone());
        event
    }

    /// Resumes missed events for `org_id` strictly after `last_event_id`.
    #[must_use]
    pub fn resume_after(
        &self,
        org_id: &OrgId,
        last_event_id: &str,
    ) -> RingBufferResume<IntentEvent> {
        self.rings
            .lock()
            .ok()
            .and_then(|rings| {
                rings
                    .get(org_id.as_str())
                    .map(|r| r.resume_after(last_event_id))
            })
            .unwrap_or(RingBufferResume::Resumed(Vec::new()))
    }

    /// Bumps an actor's `staff_epoch` and notifies active WS watchers.
    pub fn bump_staff_epoch(&self, actor_id: &ActorId, new_staff_epoch: u64) {
        if let Ok(mut guard) = self.actor_staff_epochs.lock() {
            guard.insert(actor_id.to_string(), new_staff_epoch);
        }
        let _ = self.epoch_rev_tx.send(new_staff_epoch);
    }

    /// Triggers graceful WS shutdown (`1001 Going Away`).
    pub fn trigger_shutdown(&self) {
        self.shutdown_token.cancel();
    }

    /// Returns active WebSocket connection count.
    #[must_use]
    pub fn active_connection_count(&self) -> u64 {
        self.active_connections.load(Ordering::Acquire)
    }

    /// Subscribes to live broadcast events.
    #[must_use]
    pub fn subscribe(&self) -> broadcast::Receiver<IntentEvent> {
        self.event_tx.subscribe()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_use_ticket_and_org_ring_resume() {
        let hub = WsIntentHub::new(8, CancellationToken::new());
        let (org, actor, sess) = (
            OrgId::generate(),
            ActorId::generate(),
            SessionId::generate(),
        );
        let ticket_res = hub.issue_ticket(org.clone(), actor, sess, 1, 100);
        assert!(ticket_res.is_ok());
        if let Ok((ticket, _)) = ticket_res {
            assert!(hub.consume_ticket(&ticket, 110).is_some());
            assert!(hub.consume_ticket(&ticket, 110).is_none());
        }

        let ev1 = hub.publish_event(&org, "inbox", "doc.ready", serde_json::json!({"ok": true}));
        let ev2 = hub.publish_event(&org, "inbox", "doc.ready", serde_json::json!({"ok": true}));
        assert_eq!(ev1.seq, 1);
        assert_eq!(ev2.seq, 2);
        assert!(matches!(
            hub.resume_after(&org, &ev1.event_id),
            RingBufferResume::Resumed(v) if v.len() == 1 && v[0].event_id == ev2.event_id
        ));
    }
}
