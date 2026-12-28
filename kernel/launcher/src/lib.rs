//! Native Rust TUF `.axup` / `.aup` auto-updater (`tough >= 0.24.1`), `Slot A / Slot B`
//! atomic launcher, sovereign TLS (`rustls-platform-verifier`), and WYSIWYS Browser Native
//! Messaging / `127.0.0.1` signing bridge seam (`#![forbid(unsafe_code)]`, 0 product tokens).

#![forbid(unsafe_code)]

pub mod slot_ab_coordinator;
pub mod sovereign_tls;
pub mod tuf_aup_bundle_verifier;
pub mod wysiwys_bridge;

pub use sovereign_tls::{
    SovereignTlsConfig, SovereignTlsError, SovereignTlsReadiness,
    build_sovereign_tls_client_config, probe_sovereign_tls_readiness,
};
pub use wysiwys_bridge::{
    MAX_NATIVE_MESSAGING_FRAME_BYTES, NativeSigningBridgeRequest, NativeSigningBridgeResponse,
    WYSIWYS_LOOPBACK_ADDR, WysiwysBridgeError, canonical_intent_signing_bytes, read_native_message,
    verify_signing_intent_envelope, write_native_message,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-launcher";
