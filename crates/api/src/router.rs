//! Composable `AxiomaRouterBuilder` over `utoipa_axum::router::OpenApiRouter`
//! enforcing the normative 9-barrier Tower order (`IdempotencyReplayProbe` strictly
//! before `KillSwitchAndLicenseGate`).

use axum::Router;
use utoipa::OpenApi;
use utoipa::openapi::OpenApi as OpenApiSpec;
use utoipa_axum::router::OpenApiRouter;

/// Hard streaming HTTP request body ceiling (`4 MiB`).
pub const MAX_HTTP_BODY_BYTES: usize = 4 * 1024 * 1024;
/// Default request deadline in seconds (`25 s`).
pub const DEFAULT_REQUEST_DEADLINE_SECS: u64 = 25;

/// Normative 9-barrier execution order enforced by [`AxiomaRouterBuilder`].
///
/// Barrier 6 (`IdempotencyReplayProbe`) MUST strictly precede Barrier 7 (`KillSwitchAndLicenseGate`)
/// so previously committed idempotent receipts replay deterministically even during license expiry
/// or kill-switch drain.
pub const NINE_BARRIER_ORDER: [&str; 9] = [
    "1_RequestIdAndTrace",
    "2_DeadlineAndBodyCap",
    "3_AuthAndSiblingOrWireSignature",
    "4_PlacementEpochAndRateLimit",
    "5_BoundaryFreePayloadAndJsonStrict",
    "6_IdempotencyReplayProbe",
    "7_KillSwitchAndLicenseGate",
    "8_PdpAnd8GucRlsPrologue",
    "9_DomainHygieneAndHandler",
];

/// Verifies that `order` is exactly [`NINE_BARRIER_ORDER`].
///
/// Pairwise `IdempotencyReplayProbe` before `KillSwitchAndLicenseGate` is not enough:
/// a two-element list satisfies that pair and still drops auth, the boundary check, and the PDP.
#[must_use]
pub fn verify_nine_barrier_order(order: &[&str]) -> bool {
    order == NINE_BARRIER_ORDER
}

/// Runtime configuration for the platform HTTP/WS/MCP host.
#[derive(Debug, Clone)]
pub struct ApiConfig {
    /// Worker pool migration guard (strictly `false` in production workers).
    pub enable_migrations: bool,
    /// Hard streaming HTTP body cap (`4 MiB`).
    pub max_body_bytes: usize,
    /// Request deadline in milliseconds (default `25_000 ms`).
    pub request_deadline_ms: u64,
    /// Optional custom idempotency lease TTL in seconds (default `30 s`).
    pub lease_ttl_secs: Option<i64>,
    /// Per-org WebSocket `RingBuffer` capacity.
    pub ws_ring_capacity: usize,
}

impl Default for ApiConfig {
    fn default() -> Self {
        Self {
            enable_migrations: false,
            max_body_bytes: MAX_HTTP_BODY_BYTES,
            request_deadline_ms: DEFAULT_REQUEST_DEADLINE_SECS * 1000,
            lease_ttl_secs: None,
            ws_ring_capacity: 64,
        }
    }
}

/// In-memory lock-free Kill-Switch snapshot swapped atomically (`< 5 ms` SLA).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct KillSwitchSnapshot {
    /// Whether mutation traffic is currently halted by Kill-Switch.
    pub engaged: bool,
    /// Machine reason (`ADMIN_PARK`, `COMPAT_GATE`, `SECURITY_REVOKED`).
    pub reason: String,
    /// Whether callers may safely retry with the same `Idempotency-Key`.
    pub retryable: bool,
}

/// Base OpenAPI 3.1 skeleton for platform-level routes.
#[derive(OpenApi)]
#[openapi(info(
    title = "Axioma Platform API",
    version = "0.2.0",
    description = "Platform-neutral ERP SDK v2 HTTP/WS/MCP transport contract"
))]
pub struct AxiomaOpenApi;

/// Composable HTTP + OpenAPI 3.1 router builder using `utoipa-axum` `.merge()` / `.nest()`
/// and `.split_for_parts()`.
pub struct AxiomaRouterBuilder<S>
where
    S: Clone + Send + Sync + 'static,
{
    inner: OpenApiRouter<S>,
}

impl<S> AxiomaRouterBuilder<S>
where
    S: Clone + Send + Sync + 'static,
{
    /// Starts a new [`AxiomaRouterBuilder`] seeded with the base [`AxiomaOpenApi`] skeleton.
    #[must_use]
    pub fn new() -> Self {
        Self::with_openapi(AxiomaOpenApi::openapi())
    }

    /// Starts a new [`AxiomaRouterBuilder`] seeded with a product-supplied OpenAPI skeleton.
    #[must_use]
    pub fn with_openapi(spec: OpenApiSpec) -> Self {
        Self {
            inner: OpenApiRouter::with_openapi(spec),
        }
    }

    /// Merges a composable per-crate or per-domain [`OpenApiRouter`] into the top-level router.
    #[must_use]
    pub fn merge_openapi(mut self, module_router: OpenApiRouter<S>) -> Self {
        self.inner = self.inner.merge(module_router);
        self
    }

    /// Nests a composable per-crate or per-domain [`OpenApiRouter`] under `path_prefix`.
    #[must_use]
    pub fn nest_openapi(mut self, path_prefix: &str, module_router: OpenApiRouter<S>) -> Self {
        self.inner = self.inner.nest(path_prefix, module_router);
        self
    }

    /// Merges a plain Axum sub-router into the composed [`OpenApiRouter`].
    #[must_use]
    pub fn merge_axum(mut self, sub: Router<S>) -> Self {
        self.inner = self.inner.merge(OpenApiRouter::from(sub));
        self
    }

    /// Installs all nine host-supplied barriers on the merged routes. Axum
    /// executes the last layer added first, so installation runs in reverse.
    /// Each invocation must either call `next.run(request)` or return an early response.
    pub fn finish_with_barriers<F, Fut>(self, state: S, handle: F) -> (Router, OpenApiSpec)
    where
        F: Fn(&'static str, axum::extract::Request, axum::middleware::Next) -> Fut
            + Clone
            + Send
            + Sync
            + 'static,
        Fut: std::future::Future<Output = axum::response::Response> + Send + 'static,
    {
        let (mut router, spec) = self.inner.split_for_parts();
        for name in NINE_BARRIER_ORDER.into_iter().rev() {
            let handler = handle.clone();
            router = router.layer(axum::middleware::from_fn(
                move |request: axum::extract::Request, next: axum::middleware::Next| {
                    handler(name, request, next)
                },
            ));
        }
        (router.with_state(state), spec)
    }

    /// Low-level escape hatch. The caller controls ordering and completeness.
    /// Use [`Self::finish_with_barriers`] for the platform pipeline.
    pub fn finish_with_layers<F>(self, state: S, bind_layers: F) -> (Router, OpenApiSpec)
    where
        F: FnOnce(Router<S>, S) -> Router,
    {
        let (axum_router, openapi_spec) = self.inner.split_for_parts();
        let layered = bind_layers(axum_router, state);
        (layered, openapi_spec)
    }

    /// Splits the composed [`OpenApiRouter`] into an unlayered `Router<S>` and `OpenApiSpec`.
    pub fn split_for_parts(self) -> (Router<S>, OpenApiSpec) {
        self.inner.split_for_parts()
    }
}

impl<S> Default for AxiomaRouterBuilder<S>
where
    S: Clone + Send + Sync + 'static,
{
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use utoipa_axum::routes;

    #[utoipa::path(
        get,
        path = "/ping",
        responses((status = 200, description = "Ping"))
    )]
    async fn ping() -> &'static str {
        "pong"
    }

    #[test]
    fn nine_barrier_order_keeps_idempotency_probe_before_killswitch_and_license_gate() {
        assert!(verify_nine_barrier_order(&NINE_BARRIER_ORDER));
    }

    #[test]
    fn nine_barrier_order_rejects_a_pipeline_that_only_keeps_idempotency_before_killswitch() {
        assert!(!verify_nine_barrier_order(&[
            "6_IdempotencyReplayProbe",
            "7_KillSwitchAndLicenseGate",
        ]));
        let mut swapped = NINE_BARRIER_ORDER;
        swapped.swap(2, 4);
        assert!(
            !verify_nine_barrier_order(&swapped),
            "Auth must stay before the boundary check"
        );
    }

    #[test]
    fn axioma_router_builder_merges_nests_and_splits_openapi_parts() {
        let nested = OpenApiRouter::<()>::new().routes(routes!(ping));
        let (_router, spec) = AxiomaRouterBuilder::<()>::new()
            .nest_openapi("/api/v1/ext-test", nested)
            .finish_with_layers((), |r, s| r.with_state(s));
        assert!(
            spec.paths.paths.contains_key("/api/v1/ext-test/ping"),
            "split_for_parts() must preserve nested OpenAPI paths"
        );
    }

    #[tokio::test]
    async fn nested_requests_execute_in_order_and_replays_short_circuit()
    -> Result<(), Box<dyn std::error::Error>> {
        use axum::{body::Body, http::Request, response::IntoResponse};
        use std::sync::{Arc, Mutex};
        use tower::ServiceExt;
        for replay in [false, true] {
            let seen = Arc::new(Mutex::new(Vec::new()));
            let log = Arc::clone(&seen);
            let nested = OpenApiRouter::<()>::new().routes(routes!(ping));
            let (router, _) = AxiomaRouterBuilder::new()
                .nest_openapi("/api", nested)
                .finish_with_barriers((), move |name, request, next| {
                    let log = Arc::clone(&log);
                    async move {
                        log.lock().unwrap().push(name);
                        if replay && name == "6_IdempotencyReplayProbe" {
                            return "replayed".into_response();
                        }
                        next.run(request).await
                    }
                });
            let response = router
                .oneshot(Request::get("/api/ping").body(Body::empty())?)
                .await?;
            let body = axum::body::to_bytes(response.into_body(), 64).await?;
            assert_eq!(body, if replay { "replayed" } else { "pong" });
            let count = if replay { 6 } else { 9 };
            assert_eq!(*seen.lock().unwrap(), NINE_BARRIER_ORDER[..count]);
        }
        Ok(())
    }
}
