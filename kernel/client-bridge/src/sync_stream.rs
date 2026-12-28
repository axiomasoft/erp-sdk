//! Non-blocking `StreamSink` sync event seam for FRB v2 native clients.

use serde::{Deserialize, Serialize};
use tokio::sync::broadcast;
use tokio_util::sync::CancellationToken;

/// Discriminant for push intent/sync events streamed to the thin native UI.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IntentEventKind {
    /// Sync progress or watermark update.
    SyncProgress,
    /// Local or server document/entity mutation notification.
    EntityUpdated,
    /// License or entitlement state transition.
    EntitlementChanged,
    /// Session or staff epoch revocation notice.
    SessionRevoked,
}

/// Push intent event streamed non-blockingly via `SyncEventSink`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IntentEvent {
    /// Monotonic sequence number.
    pub seq: u64,
    /// Event classification.
    pub kind: IntentEventKind,
    /// Owning organization ID (`org_...`).
    pub org_id: String,
    /// Optional JCS JSON payload string.
    pub payload_jcs: String,
}

/// Non-blocking sink seam implemented by product FRB `StreamSink<T>` adapters.
pub trait SyncEventSink: Send + Sync + 'static {
    /// Pushes an event without blocking the caller; drops or reports error if closed.
    fn try_add(&self, event: IntentEvent) -> Result<(), String>;
}

/// Broadcast-backed non-blocking sync event bus.
#[derive(Clone)]
pub struct SyncEventBus {
    tx: broadcast::Sender<IntentEvent>,
}

impl SyncEventBus {
    /// Creates a new [`SyncEventBus`] with the given bounded channel capacity.
    #[must_use]
    pub fn new(capacity: usize) -> Self {
        let (tx, _) = broadcast::channel(capacity.max(1));
        Self { tx }
    }

    /// Publishes an event non-blockingly to all active subscribers.
    #[must_use]
    pub fn publish(&self, event: IntentEvent) -> usize {
        self.tx.send(event).unwrap_or(0)
    }

    /// Subscribes to live sync/intent events.
    #[must_use]
    pub fn subscribe(&self) -> broadcast::Receiver<IntentEvent> {
        self.tx.subscribe()
    }
}

/// Drives a [`SyncEventSink`] from a [`SyncEventBus`] until `cancel` is triggered or the sink closes.
pub async fn drive_non_blocking_sink<S: SyncEventSink>(
    bus: &SyncEventBus,
    sink: S,
    cancel: CancellationToken,
) {
    let mut rx = bus.subscribe();
    loop {
        tokio::select! {
            _ = cancel.cancelled() => break,
            recv = rx.recv() => {
                match recv {
                    Ok(ev) => {
                        if sink.try_add(ev).is_err() {
                            break;
                        }
                    }
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => break,
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    struct VecSink(Arc<Mutex<Vec<IntentEvent>>>);
    impl SyncEventSink for VecSink {
        fn try_add(&self, event: IntentEvent) -> Result<(), String> {
            self.0
                .lock()
                .map_err(|_| "poisoned".to_owned())?
                .push(event);
            Ok(())
        }
    }

    #[tokio::test]
    async fn sync_event_bus_forwards_non_blocking_until_cancelled() {
        let bus = SyncEventBus::new(16);
        let collected = Arc::new(Mutex::new(Vec::new()));
        let sink = VecSink(Arc::clone(&collected));
        let cancel = CancellationToken::new();
        let cancel_child = cancel.clone();
        let bus_clone = bus.clone();

        let task = tokio::spawn(async move {
            drive_non_blocking_sink(&bus_clone, sink, cancel_child).await;
        });

        tokio::task::yield_now().await;
        let _ = bus.publish(IntentEvent {
            seq: 1,
            kind: IntentEventKind::SyncProgress,
            org_id: "org_01J00000000000000000000001".to_owned(),
            payload_jcs: r#"{"done":true}"#.to_owned(),
        });
        tokio::task::yield_now().await;
        cancel.cancel();
        let _ = task.await;
        let count = collected.lock().map(|v| v.len()).unwrap_or(0);
        assert_eq!(count, 1);
    }
}
