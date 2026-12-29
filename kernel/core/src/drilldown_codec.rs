//! Generic canonical HMAC-SHA256 signed URI codec (`#![forbid(unsafe_code)]`, zero new deps).
//!
//! Uses RFC 8785 JCS canonicalization ([`crate::canonicalize_jcs_bytes`]), URL-safe base64
//! without padding, and pure RFC 2104 HMAC-SHA256 built directly over [`sha2::Sha256`] with
//! constant-time tag verification before deserializing any untrusted payload.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as BASE64};
use serde::{Serialize, de::DeserializeOwned};
use sha2::{Digest, Sha256};

use crate::jcs::canonicalize_jcs_bytes;
use crate::problem::ProblemDetails;

const HMAC_BLOCK_BYTES: usize = 64;
const HMAC_TAG_BYTES: usize = 32;
const SIG_SEPARATOR: &str = "&sig=";

/// Computes RFC 2104 HMAC-SHA256 over `message` using a 32-byte key.
#[must_use]
pub fn hmac_sha256(key: &[u8; 32], message: &[u8]) -> [u8; HMAC_TAG_BYTES] {
    let mut ipad = [0x36u8; HMAC_BLOCK_BYTES];
    let mut opad = [0x5cu8; HMAC_BLOCK_BYTES];
    for (idx, &k) in key.iter().enumerate() {
        ipad[idx] ^= k;
        opad[idx] ^= k;
    }

    let mut inner = Sha256::new();
    inner.update(ipad);
    inner.update(message);
    let inner_digest = inner.finalize();

    let mut outer = Sha256::new();
    outer.update(opad);
    outer.update(inner_digest);
    let outer_digest = outer.finalize();

    let mut tag = [0u8; HMAC_TAG_BYTES];
    tag.copy_from_slice(&outer_digest);
    tag
}

/// Constant-time byte-slice equality comparison preventing timing side channels.
#[must_use]
pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

fn invalid_sig(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.drilldown.invalid_signature", detail).with_status(403)
}

/// Canonicalizes `payload` via RFC 8785 JCS, base64url-encodes it, signs with HMAC-SHA256,
/// and returns `<uri_prefix><base64url(jcs)>&sig=<base64url(tag)>`.
pub fn encode_signed_uri<T: Serialize>(
    uri_prefix: &str,
    payload: &T,
    key: &[u8; 32],
) -> Result<String, ProblemDetails> {
    if uri_prefix.is_empty() {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "signed URI prefix must not be empty",
        )
        .with_status(400));
    }
    let jcs = canonicalize_jcs_bytes(payload).map_err(|e| {
        ProblemDetails::from_code("axioma.validation.invalid_payload", e.to_string())
            .with_status(400)
    })?;
    let tag = hmac_sha256(key, &jcs);
    let payload_len = base64::encoded_len(jcs.len(), false).ok_or_else(|| {
        ProblemDetails::from_code("axioma.validation.invalid_payload", "payload size overflow")
            .with_status(400)
    })?;
    let sig_b64 = BASE64.encode(tag);
    let capacity = uri_prefix
        .len()
        .checked_add(payload_len)
        .and_then(|n| n.checked_add(SIG_SEPARATOR.len()))
        .and_then(|n| n.checked_add(sig_b64.len()))
        .ok_or_else(|| {
            ProblemDetails::from_code("axioma.validation.invalid_payload", "URI capacity overflow")
                .with_status(400)
        })?;
    let mut uri = String::with_capacity(capacity);
    uri.push_str(uri_prefix);
    BASE64.encode_string(&jcs, &mut uri);
    uri.push_str(SIG_SEPARATOR);
    uri.push_str(&sig_b64);
    Ok(uri)
}

/// Verifies URI prefix, decodes payload/signature, performs constant-time HMAC-SHA256
/// verification **before** JSON parsing, deserializes `T`, and confirms the signed bytes
/// match canonical RFC 8785 JCS serialization of the decoded value.
pub fn verify_signed_uri<T: Serialize + DeserializeOwned>(
    uri: &str,
    uri_prefix: &str,
    key: &[u8; 32],
) -> Result<T, ProblemDetails> {
    let rest = uri
        .strip_prefix(uri_prefix)
        .ok_or_else(|| invalid_sig("invalid signed URI prefix"))?;
    let (payload_b64, sig_b64) = rest
        .split_once(SIG_SEPARATOR)
        .ok_or_else(|| invalid_sig("missing signature separator"))?;
    let payload_bytes = BASE64
        .decode(payload_b64)
        .map_err(|e| invalid_sig(format!("invalid base64url payload: {e}")))?;
    let sig_bytes = BASE64
        .decode(sig_b64)
        .map_err(|e| invalid_sig(format!("invalid base64url signature: {e}")))?;
    let expected = hmac_sha256(key, &payload_bytes);
    if !ct_eq(&expected, &sig_bytes) {
        return Err(invalid_sig("HMAC-SHA256 signature verification failed"));
    }
    let decoded: T = serde_json::from_slice(&payload_bytes)
        .map_err(|e| invalid_sig(format!("invalid signed JSON payload: {e}")))?;
    let recanon = canonicalize_jcs_bytes(&decoded)
        .map_err(|e| invalid_sig(format!("canonicalization failed: {e}")))?;
    if recanon != payload_bytes {
        return Err(invalid_sig("signed payload is not canonical RFC 8785 JCS"));
    }
    Ok(decoded)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct SamplePayload {
        org_id: String,
        seq: String,
    }

    #[test]
    fn rfc4231_case1_hmac_sha256_vector() {
        // RFC 4231 §4.2 Test Case 1 (zero-padded 20-byte key of 0x0b to 32 bytes).
        let mut key = [0u8; 32];
        for b in key.iter_mut().take(20) {
            *b = 0x0b;
        }
        let tag = hmac_sha256(&key, b"Hi There");
        assert_eq!(
            hex::encode(tag),
            "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
        );
        assert!(ct_eq(&tag, &tag));
        let mut other = tag;
        other[0] ^= 1;
        assert!(!ct_eq(&tag, &other));
    }

    #[test]
    fn encode_verify_roundtrip_and_tamper_rejections() -> Result<(), Box<dyn std::error::Error>> {
        let prefix = "axioma://drilldown/v1?payload=";
        let key = [42u8; 32];
        let payload = SamplePayload {
            org_id: "org_1".to_owned(),
            seq: "99".to_owned(),
        };
        let uri = encode_signed_uri(prefix, &payload, &key)?;
        let decoded: SamplePayload = verify_signed_uri(&uri, prefix, &key)?;
        assert_eq!(decoded, payload);

        // Wrong key.
        assert_eq!(
            verify_signed_uri::<SamplePayload>(&uri, prefix, &[43u8; 32])
                .err()
                .map(|e| e.status),
            Some(403)
        );
        // Wrong prefix.
        assert!(verify_signed_uri::<SamplePayload>(&uri, "other://v1?p=", &key).is_err());

        // Tampered signature byte.
        let (head, sig) = uri.split_once(SIG_SEPARATOR).ok_or("missing sig")?;
        let mut sig_raw = BASE64.decode(sig)?;
        sig_raw[0] ^= 0xff;
        let bad_sig_uri = format!("{head}{SIG_SEPARATOR}{}", BASE64.encode(sig_raw));
        assert!(verify_signed_uri::<SamplePayload>(&bad_sig_uri, prefix, &key).is_err());

        // Tampered payload byte.
        let tampered_payload = BASE64.encode(br#"{"orgId":"org_2","seq":"99"}"#);
        let bad_payload_uri = format!("{prefix}{tampered_payload}{SIG_SEPARATOR}{sig}");
        assert!(verify_signed_uri::<SamplePayload>(&bad_payload_uri, prefix, &key).is_err());

        // Valid signature over non-canonical JSON (reversed key order) MUST be rejected.
        let non_canonical = br#"{"seq":"99","orgId":"org_1"}"#;
        let nc_sig = BASE64.encode(hmac_sha256(&key, non_canonical));
        let nc_uri = format!("{prefix}{}{SIG_SEPARATOR}{nc_sig}", BASE64.encode(non_canonical));
        assert!(verify_signed_uri::<SamplePayload>(&nc_uri, prefix, &key).is_err());
        Ok(())
    }
}
