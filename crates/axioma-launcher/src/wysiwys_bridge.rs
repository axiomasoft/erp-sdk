//! WYSIWYS Browser Native Messaging & `127.0.0.1` loopback signing bridge seam.
//!
//! Implements Chrome/Firefox Native Messaging 4-byte little-endian length-prefixed JSON framing
//! and fail-closed verification of [`SigningIntentEnvelope`] (`<= 120s` TTL, server Ed25519
//! signature, payload SHA-256 binding, and 4-digit SAS confirmation match).

#![forbid(unsafe_code)]

use std::io::{self, Read, Write};

use axioma_core::canonicalize_jcs_bytes;
use axioma_ports::{SigningBridgeTransport, SigningIntentEnvelope, is_valid_sas_code};
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use thiserror::Error;

/// Maximum Native Messaging frame size (1 MiB Chrome/Firefox hard cap).
pub const MAX_NATIVE_MESSAGING_FRAME_BYTES: usize = 1024 * 1024;

/// Allowed local loopback bind address for fallback signing bridge (`127.0.0.1` only).
pub const WYSIWYS_LOOPBACK_ADDR: &str = "127.0.0.1";

/// Errors emitted by the WYSIWYS Native Messaging / loopback signing bridge seam.
#[derive(Debug, Error)]
pub enum WysiwysBridgeError {
    /// Framing or I/O error reading/writing Native Messaging packets.
    #[error("native messaging frame error: {0}")]
    Framing(String),
    /// Intent failed structural, TTL (`<= 120s`), or SHA-256 validation.
    #[error("invalid signing intent: {0}")]
    InvalidIntent(String),
    /// Server Ed25519 signature over the signing intent failed verification.
    #[error("signing intent server signature invalid: {0}")]
    InvalidServerSignature(String),
    /// Operator-entered 4-digit SAS confirmation did not match the intent's SAS code.
    #[error("WYSIWYS 4-digit SAS confirmation mismatch")]
    SasMismatch,
    /// Origin or transport rejected by host policy.
    #[error("bridge origin or transport rejected: {0}")]
    OriginRejected(String),
}

/// Incoming request sent by the browser extension over Native Messaging or `127.0.0.1` bridge.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum NativeSigningBridgeRequest {
    /// Health / version ping returning supported transport capabilities.
    Ping,
    /// Present and confirm a server-signed WYSIWYS [`SigningIntentEnvelope`].
    ConfirmIntent {
        /// Server-signed WYSIWYS intent envelope.
        envelope: Box<SigningIntentEnvelope>,
        /// Four-digit SAS entered or verified by the human operator on the native dialog.
        operator_sas_code: String,
    },
}

/// Outgoing response written back over Native Messaging or `127.0.0.1` bridge.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeSigningBridgeResponse {
    /// Whether verification and confirmation succeeded.
    pub ok: bool,
    /// Active transport channel.
    pub transport: SigningBridgeTransport,
    /// Verified payload SHA-256 hex (present on confirmed intents).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verified_payload_sha256_hex: Option<String>,
    /// Optional human-readable error detail.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Canonical signing payload signed by the server Ed25519 key for a [`SigningIntentEnvelope`].
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct CanonicalIntentSignable<'a> {
    intent_id: &'a str,
    org_id: &'a str,
    actor_id: &'a str,
    payload_sha256_hex: &'a str,
    issued_at_epoch_seconds: i64,
    ttl_seconds: i64,
    sas_code: &'a str,
    server_key_id: &'a str,
}

/// Builds the deterministic RFC 8785 JCS bytes signed by the server Ed25519 key.
pub fn canonical_intent_signing_bytes(
    envelope: &SigningIntentEnvelope,
) -> Result<Vec<u8>, WysiwysBridgeError> {
    let signable = CanonicalIntentSignable {
        intent_id: envelope.intent_id.as_str(),
        org_id: envelope.org_id.as_str(),
        actor_id: envelope.actor_id.as_str(),
        payload_sha256_hex: &envelope.payload_sha256_hex,
        issued_at_epoch_seconds: envelope.issued_at_epoch_seconds,
        ttl_seconds: envelope.ttl_seconds,
        sas_code: &envelope.sas_code,
        server_key_id: &envelope.server_key_id,
    };
    canonicalize_jcs_bytes(&signable)
        .map_err(|e| WysiwysBridgeError::InvalidIntent(format!("JCS canonicalization failed: {e}")))
}

/// Verifies a [`SigningIntentEnvelope`] fail-closed:
/// 1. Structural & `<= 120 s` TTL validation (`envelope.validate(now_epoch_seconds)`).
/// 2. `SHA-256(canonical_payload_jcs) == payload_sha256_hex`.
/// 3. Server Ed25519 signature over [`canonical_intent_signing_bytes`].
/// 4. Exact 4-digit WYSIWYS SAS code match with `operator_sas_code`.
pub fn verify_signing_intent_envelope(
    envelope: &SigningIntentEnvelope,
    operator_sas_code: &str,
    server_verifying_key: &VerifyingKey,
    now_epoch_seconds: i64,
) -> Result<String, WysiwysBridgeError> {
    envelope
        .validate(now_epoch_seconds)
        .map_err(|p| WysiwysBridgeError::InvalidIntent(p.detail))?;

    let computed_sha = hex::encode(Sha256::digest(envelope.canonical_payload_jcs.as_bytes()));
    if !computed_sha.eq_ignore_ascii_case(&envelope.payload_sha256_hex) {
        return Err(WysiwysBridgeError::InvalidIntent(
            "payload_sha256_hex does not match canonical_payload_jcs".to_owned(),
        ));
    }

    let sig_bytes = decode_base64_standard(&envelope.server_ed25519_sig_base64)
        .map_err(WysiwysBridgeError::InvalidServerSignature)?;
    let sig_arr: [u8; 64] = sig_bytes.try_into().map_err(|_| {
        WysiwysBridgeError::InvalidServerSignature("expected 64-byte Ed25519 sig".into())
    })?;
    let sig = Signature::from_bytes(&sig_arr);
    let signable = canonical_intent_signing_bytes(envelope)?;
    server_verifying_key
        .verify(&signable, &sig)
        .map_err(|e| WysiwysBridgeError::InvalidServerSignature(e.to_string()))?;

    if !is_valid_sas_code(operator_sas_code) || operator_sas_code != envelope.sas_code {
        return Err(WysiwysBridgeError::SasMismatch);
    }

    Ok(computed_sha)
}

/// Reads a single Chrome/Firefox Native Messaging frame (`[4B LE u32 length][UTF-8 JSON]`).
pub fn read_native_message<R: Read>(reader: &mut R) -> Result<Vec<u8>, WysiwysBridgeError> {
    let mut len_buf = [0u8; 4];
    reader
        .read_exact(&mut len_buf)
        .map_err(|e| WysiwysBridgeError::Framing(format!("failed to read frame length: {e}")))?;
    let len = usize::try_from(u32::from_le_bytes(len_buf))
        .map_err(|_| WysiwysBridgeError::Framing("frame length overflow".to_owned()))?;
    if len == 0 || len > MAX_NATIVE_MESSAGING_FRAME_BYTES {
        return Err(WysiwysBridgeError::Framing(format!(
            "native message frame length {len} out of bounds (1..={MAX_NATIVE_MESSAGING_FRAME_BYTES})"
        )));
    }
    let mut buf = vec![0u8; len];
    reader
        .read_exact(&mut buf)
        .map_err(|e| WysiwysBridgeError::Framing(format!("failed to read frame body: {e}")))?;
    Ok(buf)
}

/// Writes a single Chrome/Firefox Native Messaging frame (`[4B LE u32 length][UTF-8 JSON]`).
pub fn write_native_message<W: Write>(
    writer: &mut W,
    json_payload: &[u8],
) -> Result<(), WysiwysBridgeError> {
    if json_payload.is_empty() || json_payload.len() > MAX_NATIVE_MESSAGING_FRAME_BYTES {
        return Err(WysiwysBridgeError::Framing(format!(
            "outgoing native message length {} out of bounds",
            json_payload.len()
        )));
    }
    let len = u32::try_from(json_payload.len())
        .map_err(|_| WysiwysBridgeError::Framing("outgoing length overflow".to_owned()))?;
    writer
        .write_all(&len.to_le_bytes())
        .and_then(|()| writer.write_all(json_payload))
        .and_then(|()| writer.flush())
        .map_err(|e: io::Error| WysiwysBridgeError::Framing(e.to_string()))
}

fn decode_base64_standard(input: &str) -> Result<Vec<u8>, String> {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let clean: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if clean.is_empty() || !clean.len().is_multiple_of(4) {
        return Err("invalid base64 length".to_owned());
    }
    let mut out = Vec::with_capacity((clean.len() / 4) * 3);
    let (chunks, _) = clean.as_chunks::<4>();
    for chunk in chunks {
        let mut vals = [0u8; 4];
        let mut pad = 0usize;
        for (idx, &b) in chunk.iter().enumerate() {
            if b == b'=' {
                pad += 1;
                vals[idx] = 0;
            } else if let Some(pos) = TABLE.iter().position(|&c| c == b) {
                vals[idx] = u8::try_from(pos).unwrap_or(0);
            } else {
                return Err("invalid base64 character".to_owned());
            }
        }
        out.push((vals[0] << 2) | (vals[1] >> 4));
        if pad < 2 {
            out.push((vals[1] << 4) | (vals[2] >> 2));
        }
        if pad < 1 {
            out.push((vals[2] << 6) | vals[3]);
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;
    use std::io::Cursor;

    use axioma_core::{ActorId, OrgId, PrefixedUlid};
    use axioma_ports::SigningDisplayMetadata;
    use ed25519_dalek::{Signer, SigningKey};

    use super::*;

    fn encode_base64_standard(data: &[u8]) -> String {
        const TABLE: &[u8; 64] =
            b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = String::new();
        for chunk in data.chunks(3) {
            let b0 = chunk[0];
            let b1 = *chunk.get(1).unwrap_or(&0);
            let b2 = *chunk.get(2).unwrap_or(&0);
            out.push(TABLE[usize::from(b0 >> 2)] as char);
            out.push(TABLE[usize::from(((b0 & 0x03) << 4) | (b1 >> 4))] as char);
            if chunk.len() > 1 {
                out.push(TABLE[usize::from(((b1 & 0x0F) << 2) | (b2 >> 6))] as char);
            } else {
                out.push('=');
            }
            if chunk.len() > 2 {
                out.push(TABLE[usize::from(b2 & 0x3F)] as char);
            } else {
                out.push('=');
            }
        }
        out
    }

    #[test]
    fn wysiwys_intent_verification_and_native_messaging_framing_roundtrip()
    -> Result<(), Box<dyn std::error::Error>> {
        let sk = SigningKey::from_bytes(&[7u8; 32]);
        let vk = sk.verifying_key();
        let payload = r#"{"amount":"1250050","currency":"USD"}"#;
        let sha = hex::encode(Sha256::digest(payload.as_bytes()));

        let mut env = SigningIntentEnvelope {
            intent_id: PrefixedUlid::parse("int_01J00000000000000000000001")?,
            org_id: OrgId::parse("org_01J00000000000000000000001")?,
            actor_id: ActorId::parse("usr_01J00000000000000000000001")?,
            canonical_payload_jcs: payload.to_owned(),
            payload_sha256_hex: sha.clone(),
            metadata: SigningDisplayMetadata {
                document_id: PrefixedUlid::parse("doc_01J00000000000000000000001")?,
                document_type: "primary_document".to_owned(),
                title: "Confirm Document #1".to_owned(),
                counterparty_label: Some("Acme Corp".to_owned()),
                summary_fields: BTreeMap::from([("total".to_owned(), "12500.50 USD".to_owned())]),
            },
            issued_at_epoch_seconds: 1_700_000_000,
            ttl_seconds: 120,
            transport: SigningBridgeTransport::NativeMessaging,
            sas_code: "4829".to_owned(),
            server_key_id: "srv-key-1".to_owned(),
            server_ed25519_sig_base64: String::new(),
        };
        let signable = canonical_intent_signing_bytes(&env)?;
        let sig = sk.sign(&signable);
        env.server_ed25519_sig_base64 = encode_base64_standard(&sig.to_bytes());

        assert_eq!(
            verify_signing_intent_envelope(&env, "4829", &vk, 1_700_000_060)?,
            sha
        );
        assert!(matches!(
            verify_signing_intent_envelope(&env, "9999", &vk, 1_700_000_060),
            Err(WysiwysBridgeError::SasMismatch)
        ));
        assert!(verify_signing_intent_envelope(&env, "4829", &vk, 1_700_000_200).is_err());

        let req = NativeSigningBridgeRequest::ConfirmIntent {
            envelope: Box::new(env),
            operator_sas_code: "4829".to_owned(),
        };
        let encoded = serde_json::to_vec(&req)?;
        let mut wire = Vec::new();
        write_native_message(&mut wire, &encoded)?;
        let mut cursor = Cursor::new(wire);
        let decoded_bytes = read_native_message(&mut cursor)?;
        let decoded: NativeSigningBridgeRequest = serde_json::from_slice(&decoded_bytes)?;
        assert_eq!(decoded, req);
        Ok(())
    }
}
