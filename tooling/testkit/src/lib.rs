//! Generic platform integration-test harnesses (`TestPg19`, Ed25519 license fixtures).

#![forbid(unsafe_code)]

pub mod license;
pub mod pg19;

pub use pg19::TestPg19;

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-testkit";
