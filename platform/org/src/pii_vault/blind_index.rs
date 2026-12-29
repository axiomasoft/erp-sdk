//! Jurisdiction-neutral blind-index utilities (`HMAC-SHA256`, Luhn, email normalization,
//! and digit extraction helpers).

use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;

use crate::pii_vault::envelope_crypto::DEK_LEN;
use crate::pii_vault::types::PiiVaultError;

type HmacSha256 = Hmac<Sha256>;

/// Validates Luhn checksum for payment card PANs (`13..=19` digits).
#[must_use]
pub fn is_valid_luhn_digits(d: &[u8]) -> bool {
    if !(13..=19).contains(&d.len()) || d.iter().any(|&x| x > 9) {
        return false;
    }
    let mut sum = 0u32;
    let mut double = false;
    for &digit in d.iter().rev() {
        let mut val = u32::from(digit);
        if double {
            val *= 2;
            if val > 9 {
                val -= 9;
            }
        }
        sum += val;
        double = !double;
    }
    sum.is_multiple_of(10)
}

/// Extracts ASCII digits from `raw`, permitting only `allowed_seps`.
pub fn extract_digits_allowing(raw: &str, allowed_seps: &[char]) -> Result<Vec<u8>, PiiVaultError> {
    let mut digits = Vec::with_capacity(raw.len());
    for ch in raw.chars() {
        if ch.is_ascii_digit() {
            digits.push((ch as u8) - b'0');
        } else if !allowed_seps.contains(&ch) {
            return Err(PiiVaultError::InvalidIdentifier(
                "unexpected character in numeric PII identifier".to_owned(),
            ));
        }
    }
    Ok(digits)
}

/// Converts a slice of single decimal digits (`0..=9`) into an ASCII digit string.
#[must_use]
pub fn digits_to_string(digits: &[u8]) -> String {
    digits.iter().map(|&d| char::from(b'0' + d)).collect()
}

/// Canonicalizes email address via `trim().to_lowercase()` with structural validation.
pub fn canonicalize_email(raw: &str) -> Result<String, PiiVaultError> {
    let norm = raw.trim().to_lowercase();
    if norm.is_empty() || norm.chars().any(char::is_whitespace) {
        return Err(PiiVaultError::InvalidIdentifier(
            "email contains whitespace or is empty".to_owned(),
        ));
    }
    let Some((local, domain)) = norm.split_once('@') else {
        return Err(PiiVaultError::InvalidIdentifier(
            "email missing '@' separator".to_owned(),
        ));
    };
    if local.is_empty()
        || domain.is_empty()
        || domain.contains('@')
        || !domain.contains('.')
        || domain.starts_with('.')
        || domain.ends_with('.')
    {
        return Err(PiiVaultError::InvalidIdentifier(
            "invalid email local/domain syntax".to_owned(),
        ));
    }
    Ok(norm)
}

/// Computes `HMAC-SHA256(index_key, "{field_label}:{canonical_value}")` as 64-char lowercase hex.
pub fn compute_blind_index_hmac_canonical(
    index_key: &[u8; DEK_LEN],
    field_label: &str,
    canonical_value: &str,
) -> Result<String, PiiVaultError> {
    let mut mac = HmacSha256::new_from_slice(index_key)
        .map_err(|_| PiiVaultError::Crypto("HMAC-SHA256 key init failed".to_owned()))?;
    mac.update(field_label.as_bytes());
    mac.update(b":");
    mac.update(canonical_value.as_bytes());
    Ok(hex::encode(mac.finalize().into_bytes()))
}

/// SPI trait for jurisdiction-specific blind-index field canonicalization.
pub trait BlindIndexCanonicalizer: Send + Sync {
    /// Returns the stable SQL/label identifier for this field kind.
    fn field_label(&self) -> &str;
    /// Canonicalizes a raw input string into its normalized HMAC input.
    fn canonicalize(&self, raw_value: &str) -> Result<String, PiiVaultError>;
}
