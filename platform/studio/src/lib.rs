//! Universal Managed Forms 2.0 & Semantic UI Slots engine (`#![forbid(unsafe_code)]`).
#![forbid(unsafe_code)]

pub mod adapters;
pub mod application;
pub mod compat_catalog;
pub mod domain;
pub mod ports;
pub mod promote;
pub mod ui_plugin_l1;

#[cfg(test)]
mod studio_authoring_tests;

/// Deterministic posting lifecycle and savepoint ports.
pub mod hooks {
    pub mod lifecycle_runner;
    pub mod savepoint_hook_dispatcher;
}
/// Lossless synchronization of authored sources.
pub mod sync {
    pub mod ast_patcher;
}
/// Constrained Studio authoring.
pub mod copilot {
    pub mod studio_vibe_agent;
}
