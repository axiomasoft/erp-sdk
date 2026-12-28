//! Generic Native Rust <-> Flutter bridge kernel (FRB v2-compatible, Desktop & Mobile ONLY;
//! generated `flutter_rust_bridge` bindings live in product crates).
//!
//! Provides the product-neutral FRB v2 DTO kernel (`ProblemDetailsDto`, `IntentEvent`,
//! `IntentEventKind`), snapshot-fenced grid session kernel, and non-blocking `StreamSink`
//! sync event seam (`SyncEventBus` / `SyncEventSink`). Zero `chrono`, zero Flutter Web WASM,
//! zero product-specific routes.

#![deny(unsafe_code)]

pub mod grid_kernel;
pub mod problem_dto;
pub mod sync_stream;

pub use grid_kernel::{GridSessionError, GridSessionSnapshot};
pub use problem_dto::ProblemDetailsDto;
pub use sync_stream::{
    IntentEvent, IntentEventKind, SyncEventBus, SyncEventSink, drive_non_blocking_sink,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-client-bridge";
