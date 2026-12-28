//! Generic Platform Developer CLI Kernel (`axioma-cli`).
//!
//! Enforces `#![forbid(unsafe_code)]`, strict JSON input scanning, RFC 8785 JCS
//! report emission, RFC 9457 Problem Details errors, and an extensible command registry.

#![forbid(unsafe_code)]

use std::collections::BTreeMap;
use std::future::Future;
use std::pin::Pin;

use erp_sdk_core::{ProblemDetails, canonicalize_jcs_string, scan_json_strict};
use serde_json::Value;

/// Canonical result type for CLI kernel operations.
pub type CliResult<T> = std::result::Result<T, ProblemDetails>;

/// Constructs a canonical 422 RFC 9457 validation error for CLI inputs.
#[must_use]
pub fn invalid_payload(detail: impl ToString) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.to_string())
        .with_status(422)
        .with_hint("Inspect the command arguments or JSON payload and retry.")
}

/// Strictly scans and parses a JSON payload string.
pub fn parse_json_strict(raw: &str) -> CliResult<Value> {
    scan_json_strict(raw.as_bytes()).map_err(invalid_payload)?;
    serde_json::from_str(raw).map_err(invalid_payload)
}

/// Canonicalizes a JSON report as RFC 8785 JCS string.
pub fn format_jcs_report(report: &Value) -> CliResult<String> {
    canonicalize_jcs_string(report).map_err(invalid_payload)
}

/// Async CLI subcommand handler trait.
pub trait CliSubcommand: Send + Sync {
    /// Subcommand name (e.g. `"schema-check"`).
    fn name(&self) -> &'static str;
    /// Executes the subcommand with remaining arguments, returning a JSON report.
    fn execute<'a>(
        &'a self,
        args: &'a [String],
    ) -> Pin<Box<dyn Future<Output = CliResult<Value>> + Send + 'a>>;
}

/// Open registry of platform and product CLI subcommands.
#[derive(Default)]
pub struct CliKernel {
    commands: BTreeMap<String, Box<dyn CliSubcommand>>,
}

impl CliKernel {
    /// Creates an empty [`CliKernel`].
    #[must_use]
    pub fn new() -> Self {
        Self {
            commands: BTreeMap::new(),
        }
    }

    /// Registers a subcommand handler.
    #[must_use]
    pub fn register<C: CliSubcommand + 'static>(mut self, cmd: C) -> Self {
        self.commands.insert(cmd.name().to_owned(), Box::new(cmd));
        self
    }

    /// Dispatches `argv` and returns the canonical JCS output string.
    pub async fn dispatch(&self, argv: &[String]) -> CliResult<String> {
        let Some(cmd_name) = argv.first() else {
            let names: Vec<&str> = self.commands.keys().map(String::as_str).collect();
            return format_jcs_report(&serde_json::json!({
                "cli": "axioma",
                "commands": names,
            }));
        };
        let handler = self
            .commands
            .get(cmd_name)
            .ok_or_else(|| invalid_payload(format!("unknown subcommand `{cmd_name}`")))?;
        let report = handler.execute(&argv[1..]).await?;
        format_jcs_report(&report)
    }
}

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-cli";

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn cli_kernel_lists_commands_in_jcs() {
        let kernel = CliKernel::new();
        let out = kernel.dispatch(&[]).await;
        assert!(out.is_ok());
        if let Ok(json) = out {
            assert_eq!(json, r#"{"cli":"axioma","commands":[]}"#);
        }
    }
}
