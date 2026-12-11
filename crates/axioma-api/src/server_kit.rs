//! Server-kit: 5-phase `GracefulShutdown` coordinator and readiness probe state.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use tokio::sync::Mutex;
use tokio_util::sync::CancellationToken;

/// Strict ordered phase labels recorded during [`GracefulShutdown::execute_ordered_shutdown`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShutdownPhase {
    /// Phase 1: `/readyz` flipped to `503`.
    ReadyzSet503,
    /// Phase 2: HTTP listener stopped accepting new connections & drained (`<= 20 s`).
    HttpAcceptStoppedAndDrained,
    /// Phase 3: Active in-flight transactions drained (`<= 10 s`).
    ActiveTxDrained,
    /// Phase 4: Active WebSocket connections closed with `1001 Going Away`.
    WsClosedGoingAway,
    /// Phase 5: Storage & runtime pools closed cleanly.
    PoolsClosed,
}

/// Shared readiness and active transaction counters observed by [`GracefulShutdown`].
pub struct ServerReadiness {
    /// Readiness flag flipped to `false` on shutdown (`GET /readyz` -> `503`).
    pub ready: AtomicBool,
    /// Active in-flight transaction counter drained during shutdown.
    pub active_tx_count: AtomicU64,
}

impl Default for ServerReadiness {
    fn default() -> Self {
        Self {
            ready: AtomicBool::new(true),
            active_tx_count: AtomicU64::new(0),
        }
    }
}

/// Cross-platform shutdown coordinator enforcing the strict 5-phase drain sequence.
#[derive(Clone)]
pub struct GracefulShutdown {
    http_stop: CancellationToken,
    http_drain_timeout: Duration,
    tx_drain_timeout: Duration,
    ws_drain_timeout: Duration,
    phases: Arc<Mutex<Vec<ShutdownPhase>>>,
}

impl GracefulShutdown {
    /// Creates a coordinator with production timeouts (`20 s` HTTP, `10 s` TX, `2 s` WS close).
    #[must_use]
    pub fn production() -> Self {
        Self::with_timeouts(
            Duration::from_secs(20),
            Duration::from_secs(10),
            Duration::from_secs(2),
        )
    }

    /// Creates a coordinator with explicit drain timeouts (for deterministic tests).
    #[must_use]
    pub fn with_timeouts(
        http_drain_timeout: Duration,
        tx_drain_timeout: Duration,
        ws_drain_timeout: Duration,
    ) -> Self {
        Self {
            http_stop: CancellationToken::new(),
            http_drain_timeout,
            tx_drain_timeout,
            ws_drain_timeout,
            phases: Arc::new(Mutex::new(Vec::new())),
        }
    }

    /// Returns the cancellation token passed to `axum::serve(...).with_graceful_shutdown(...)`.
    #[must_use]
    pub fn http_shutdown_token(&self) -> CancellationToken {
        self.http_stop.clone()
    }

    /// Returns the exact ordered sequence of shutdown phases executed so far.
    pub async fn recorded_phases(&self) -> Vec<ShutdownPhase> {
        self.phases.lock().await.clone()
    }

    /// Executes the strict 5-phase graceful shutdown sequence.
    pub async fn execute_ordered_shutdown<F, Fut, W, A>(
        &self,
        readiness: &ServerReadiness,
        http_server_done: Fut,
        trigger_ws_shutdown: W,
        active_ws_count: A,
        close_pools: F,
    ) -> Vec<ShutdownPhase>
    where
        Fut: std::future::Future<Output = ()>,
        W: FnOnce(),
        A: Fn() -> u64,
        F: FnOnce(),
    {
        readiness.ready.store(false, Ordering::Release);
        self.record(ShutdownPhase::ReadyzSet503).await;

        self.http_stop.cancel();
        let _ = tokio::time::timeout(self.http_drain_timeout, http_server_done).await;
        self.record(ShutdownPhase::HttpAcceptStoppedAndDrained)
            .await;

        let tx_deadline = Instant::now() + self.tx_drain_timeout;
        while readiness.active_tx_count.load(Ordering::Acquire) > 0 && Instant::now() < tx_deadline
        {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        self.record(ShutdownPhase::ActiveTxDrained).await;

        trigger_ws_shutdown();
        let ws_deadline = Instant::now() + self.ws_drain_timeout;
        while active_ws_count() > 0 && Instant::now() < ws_deadline {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        self.record(ShutdownPhase::WsClosedGoingAway).await;

        close_pools();
        self.record(ShutdownPhase::PoolsClosed).await;
        self.recorded_phases().await
    }

    async fn record(&self, phase: ShutdownPhase) {
        self.phases.lock().await.push(phase);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn graceful_shutdown_executes_five_ordered_phases() {
        let gs = GracefulShutdown::with_timeouts(
            Duration::from_millis(20),
            Duration::from_millis(20),
            Duration::from_millis(20),
        );
        let readiness = ServerReadiness::default();
        let phases = gs
            .execute_ordered_shutdown(&readiness, async {}, || {}, || 0, || {})
            .await;
        assert_eq!(
            phases,
            vec![
                ShutdownPhase::ReadyzSet503,
                ShutdownPhase::HttpAcceptStoppedAndDrained,
                ShutdownPhase::ActiveTxDrained,
                ShutdownPhase::WsClosedGoingAway,
                ShutdownPhase::PoolsClosed,
            ]
        );
    }
}
