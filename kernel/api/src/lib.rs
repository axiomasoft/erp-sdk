//! Generic Platform HTTP/WS/MCP host kernel (`Axum 0.8 + utoipa 6 + rmcp 3.12`).
//!
//! Enforces `#![forbid(unsafe_code)]`, the normative 9-barrier Tower pipeline order
//! (`IdempotencyReplayProbe` strictly before `KillSwitchAndLicenseGate`), RFC 8785 JCS
//! wire serialization, RFC 9457 Problem Details, stateless `rmcp` MCP seam, ticketed
//! WebSocket intent hub, and 5-phase `GracefulShutdown` server-kit.

#![forbid(unsafe_code)]

pub mod idempotency;
pub mod mcp;
pub mod router;
pub mod server_kit;
pub mod wire;
pub mod ws;

pub use idempotency::{
    DEFAULT_LEASE_TTL_SECONDS, IN_PROGRESS_RETRY_AFTER_SECONDS, IdempotencyProbeSeam,
    ReplayProbeResult, RequestTupleFingerprint, StoredReceiptOutcome, StreamingArtifactDescriptor,
    canonicalize_query_map, compute_request_fingerprint, compute_request_fingerprint_with_params,
    validate_idempotency_key,
};
pub use mcp::{
    McpJsonRpcRequest, McpJsonRpcResponse, McpToolDispatchSeam, mcp_method_not_allowed_response,
    rmcp_server_implementation,
};
pub use router::{
    ApiConfig, AxiomaOpenApi, AxiomaRouterBuilder, KillSwitchSnapshot, NINE_BARRIER_ORDER,
    verify_nine_barrier_order,
};
pub use server_kit::{GracefulShutdown, ServerReadiness, ShutdownPhase};
pub use wire::{
    JSON_CONTENT_TYPE, PROBLEM_JSON_CONTENT_TYPE, ResponseMeta, SuccessEnvelope, jcs_json_response,
    jcs_problem_response, jcs_problem_response_with_headers, parse_json_body_strict,
};
pub use ws::{
    IntentEvent, WS_CLOSE_GOING_AWAY, WS_CLOSE_POLICY_VIOLATION, WS_CLOSE_STAFF_EPOCH_REVOKED,
    WS_INTENTS_SUBPROTOCOL, WS_TICKET_TTL_SECONDS, WsIntentHub, WsTicketRecord,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-api";
