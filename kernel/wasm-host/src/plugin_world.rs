//! Versioned universal plugin world (`erp-sdk:plugin@1.0.0`), zero-float validator
//! (`422 WASM_FLOAT_FORBIDDEN`), capability-gated host callbacks, and `ModuleEpoch` checks.

use std::collections::BTreeSet;

use serde::{Deserialize, Serialize};

use crate::error::WasmProblemDetails;
use crate::executor::ExecutionProfile;
use crate::policy::{MAX_HOOK_WASM_BYTES, PolicyViolation, validate_wasm_policy};

/// Canonical plugin world identifier for dynamic ERP-SDK plugins.
pub const CANONICAL_PLUGIN_WORLD: &str = "erp-sdk:plugin@1.0.0";
/// Backward-compatible legacy posting-hook world identifier.
pub const LEGACY_POSTING_HOOK_WORLD: &str = "axioma:docs/doc-posting-hook@1.0.0";
/// Canonical RFC 9457 error code returned when a WASM module contains any float instruction or type.
pub const WASM_FLOAT_FORBIDDEN_CODE: &str = "WASM_FLOAT_FORBIDDEN";

/// Embedded WIT source for `erp-sdk:plugin@1.0.0`.
pub const ERP_SDK_PLUGIN_WIT: &str = include_str!("../wit/erp-sdk-plugin-1.0.wit");

fn zero_profile() -> ExecutionProfile {
    ExecutionProfile {
        instruction_count: 0,
        instruction_count_exact: true,
        memory_usage_kib: 0,
        module_size_kib: 0,
        wall_time_us: 0,
    }
}

fn plugin_problem(
    status: u16,
    problem_type: &'static str,
    code: &'static str,
    title: &'static str,
    detail: String,
    hint: &'static str,
) -> WasmProblemDetails {
    WasmProblemDetails {
        problem_type,
        code,
        title,
        status,
        retryable: false,
        detail,
        hint: hint.to_owned(),
        profile: zero_profile(),
    }
}

/// Capability-gated callback whitelist granted to a loaded plugin instance.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginCapabilityWhitelist {
    /// Entity keys the plugin may read through `host-callbacks.read-entity`.
    pub readable_entities: BTreeSet<String>,
    /// Register keys the plugin may query through `host-callbacks.query-register`.
    pub queryable_registers: BTreeSet<String>,
    /// Expected active `policy_epoch` required for host callbacks (fail-closed on mismatch).
    pub expected_policy_epoch: u64,
    /// Optional kill-switch flag; when `true`, all calls are rejected immediately.
    pub revoked: bool,
}

impl PluginCapabilityWhitelist {
    /// Checks whether reading `entity_key` under `policy_epoch` is permitted.
    pub fn check_read_entity(
        &self,
        entity_key: &str,
        policy_epoch: u64,
    ) -> Result<(), WasmProblemDetails> {
        self.check_active_epoch(policy_epoch)?;
        if !self.readable_entities.contains(entity_key) {
            return Err(plugin_problem(
                403,
                "urn:axioma:problem:wasm:capability_denied",
                "WASM_CAPABILITY_DENIED",
                "Plugin capability denied",
                format!("plugin is not permitted to read entity `{entity_key}`"),
                "Declare the entity in the plugin manifest capability whitelist.",
            ));
        }
        Ok(())
    }

    /// Checks whether querying `register_key` under `policy_epoch` is permitted.
    pub fn check_query_register(
        &self,
        register_key: &str,
        policy_epoch: u64,
    ) -> Result<(), WasmProblemDetails> {
        self.check_active_epoch(policy_epoch)?;
        if !self.queryable_registers.contains(register_key) {
            return Err(plugin_problem(
                403,
                "urn:axioma:problem:wasm:capability_denied",
                "WASM_CAPABILITY_DENIED",
                "Plugin capability denied",
                format!("plugin is not permitted to query register `{register_key}`"),
                "Declare the register in the plugin manifest capability whitelist.",
            ));
        }
        Ok(())
    }

    fn check_active_epoch(&self, policy_epoch: u64) -> Result<(), WasmProblemDetails> {
        if self.revoked {
            return Err(plugin_problem(
                403,
                "urn:axioma:problem:wasm:module_revoked",
                "WASM_MODULE_REVOKED",
                "Plugin module revoked",
                "plugin execution blocked: module is revoked".to_owned(),
                "Do not retry a revoked plugin; contact host administrator.",
            ));
        }
        if policy_epoch != self.expected_policy_epoch {
            return Err(plugin_problem(
                409,
                "urn:axioma:problem:wasm:policy_epoch_stale",
                "WASM_POLICY_EPOCH_STALE",
                "Stale policy epoch",
                format!(
                    "stale policy_epoch {policy_epoch}; expected {}",
                    self.expected_policy_epoch
                ),
                "Reload policy snapshot and retry with the current policy_epoch.",
            ));
        }
        Ok(())
    }
}

/// Validates a dynamic posting-hook or ERP-SDK plugin module with mandatory zero-float enforcement.
/// Returns HTTP `422` with code `WASM_FLOAT_FORBIDDEN` whenever any float opcode or type is found.
pub fn validate_posting_hook_module(wasm_bytes: &[u8]) -> Result<(), WasmProblemDetails> {
    validate_wasm_policy(wasm_bytes, MAX_HOOK_WASM_BYTES, true).map_err(|err| match err {
        PolicyViolation::FloatOpcodeForbidden { .. }
        | PolicyViolation::FloatTypeForbidden { .. } => plugin_problem(
            422,
            "urn:axioma:problem:wasm:float_forbidden",
            WASM_FLOAT_FORBIDDEN_CODE,
            "Floating-point instructions forbidden",
            err.to_string(),
            "Compile the plugin without f32/f64 using integer minor units and rational rates.",
        ),
        other => plugin_problem(
            422,
            "urn:axioma:problem:wasm:policy_violation",
            "WASM_POLICY_VIOLATION",
            "WASM policy violation",
            other.to_string(),
            "Ensure the plugin targets the restricted ERP-SDK plugin sandbox.",
        ),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_float_instructions_with_422_and_checks_capabilities() {
        let mut wl = PluginCapabilityWhitelist {
            expected_policy_epoch: 5,
            ..PluginCapabilityWhitelist::default()
        };
        wl.readable_entities.insert("docs.sales_order".to_owned());
        assert!(wl.check_read_entity("docs.sales_order", 5).is_ok());
        assert_eq!(
            wl.check_read_entity("docs.secret", 5)
                .err()
                .map(|e| e.status),
            Some(403)
        );
        assert_eq!(
            wl.check_read_entity("docs.sales_order", 4)
                .err()
                .map(|e| e.status),
            Some(409)
        );
        wl.revoked = true;
        assert_eq!(
            wl.check_read_entity("docs.sales_order", 5)
                .err()
                .map(|e| e.code),
            Some("WASM_MODULE_REVOKED")
        );

        // Minimal core WASM containing an f64.const instruction.
        let float_wasm: &[u8] = &[
            0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, // magic + version
            0x01, 0x05, 0x01, 0x60, 0x00, 0x01, 0x7c, // type () -> f64
            0x03, 0x02, 0x01, 0x00, // function 0: type 0
            0x0a, 0x0c, 0x01, 0x0a, 0x00, 0x44, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf0, 0x3f,
            0x0b, // code: f64.const 1.0; end
        ];
        let err = validate_posting_hook_module(float_wasm);
        assert!(err.is_err());
        if let Err(prob) = err {
            assert_eq!(prob.status, 422);
            assert_eq!(prob.code, WASM_FLOAT_FORBIDDEN_CODE);
        }
    }
}
