//! Stateless Streamable HTTP MCP seam over `rmcp = "=3.12.1"` (0 `chrono`).

use std::future::Future;
use std::pin::Pin;

use axum::body::Body;
use axum::http::Response;
use erp_sdk_core::{ProblemDetails, TenantCtx};
use rmcp::model::Implementation;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::wire::jcs_problem_response_with_headers;

/// JSON-RPC 2.0 request envelope accepted by stateless `POST /mcp/v1`.
#[derive(Debug, Clone, Deserialize)]
pub struct McpJsonRpcRequest {
    /// Strictly `"2.0"`.
    pub jsonrpc: String,
    /// Optional request identifier.
    pub id: Option<Value>,
    /// MCP method name (`initialize`, `ping`, `tools/list`, `tools/call`).
    pub method: String,
    /// Optional method parameters.
    #[serde(default)]
    pub params: Value,
}

/// JSON-RPC 2.0 response envelope returned in canonical RFC 8785 JCS.
#[derive(Debug, Clone, Serialize)]
pub struct McpJsonRpcResponse {
    /// `"2.0"`.
    pub jsonrpc: &'static str,
    /// Echoed request ID.
    pub id: Value,
    /// Result payload on success.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
    /// Error object on JSON-RPC error.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<Value>,
}

/// Returns `405 Method Not Allowed` RFC 9457 with `Allow: POST` for `GET`/`DELETE /mcp/v1`.
#[must_use]
pub fn mcp_method_not_allowed_response(method: &str) -> Response<Body> {
    let prob = ProblemDetails::from_code(
        "axioma.http.method_not_allowed",
        format!("{method} /mcp/v1 is disabled; stateless MCP accepts POST only"),
    )
    .with_status(405)
    .with_hint("Send POST without Mcp-Session-Id.");
    jcs_problem_response_with_headers(&prob, None, Some("POST"))
}

/// Builds a canonical `rmcp` [`Implementation`] server descriptor.
#[must_use]
pub fn rmcp_server_implementation(
    name: impl Into<String>,
    version: impl Into<String>,
) -> Implementation {
    Implementation::new(name, version)
}

/// Product SPI seam for dispatching stateless MCP requests after security barriers.
pub trait McpToolDispatchSeam: Send + Sync {
    /// Dispatches a validated MCP JSON-RPC request under the verified [`TenantCtx`].
    fn dispatch_mcp<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        req: McpJsonRpcRequest,
        now_secs: i64,
    ) -> Pin<Box<dyn Future<Output = Response<Body>> + Send + 'a>>;
}
