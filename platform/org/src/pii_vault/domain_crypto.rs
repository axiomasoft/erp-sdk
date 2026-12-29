//! Domain-separation labels for PII Vault cryptography and signed evidence envelopes.
//!
//! Defaults use the neutral `"axioma.pii.*"` namespace; vertical hosts may supply legacy
//! prefixes at runtime to preserve byte-compatibility with pre-existing ciphertexts and signatures.

/// Domain-separation strings used across AEAD wrapping, HKDF derivation, and Ed25519 signatures.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PiiCryptoDomain {
    /// AAD prefix for externally wrapped DEKs (appended with `":{slot.canonical_id()}"`).
    pub wrap_aad_prefix: String,
    /// HKDF `info` prefix for per-org blind-index keys (appended with `":{org_id}:v{version}"`).
    pub index_key_info_prefix: String,
    /// HKDF `info` tag for in-memory external retention slot KEK derivation.
    pub external_slot_kek_info: String,
    /// Version tag for signed WORM destruction act history logs.
    pub worm_history_format: String,
    /// Schema URI for signed scheduled retention mandates.
    pub retention_mandate_schema: String,
}

impl Default for PiiCryptoDomain {
    fn default() -> Self {
        Self {
            wrap_aad_prefix: "axioma.pii.wrap.v1".to_owned(),
            index_key_info_prefix: "axioma.pii.index_key.v1".to_owned(),
            external_slot_kek_info: "axioma.pii.external_slot_kek.v1".to_owned(),
            worm_history_format: "axioma.pii.worm_history.v1".to_owned(),
            retention_mandate_schema: "axioma.pii.scheduled_retention_mandate.v1".to_owned(),
        }
    }
}
