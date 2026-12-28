//! Signed test entitlement fixtures for generic platform hosts.

use base64::Engine as _;
use ed25519_dalek::{Signer as _, SigningKey};
use erp_sdk_core::canonicalize_jcs_bytes;

/// Publisher key shared by the test signer and host verifier.
#[must_use]
pub fn test_signing_key() -> SigningKey {
    SigningKey::from_bytes(b"axioma-lic-ed25519-2026-q4-test1")
}

/// Installs the public verification key in the test store directory.
pub fn write_test_axlic_keys(app_dir: &std::path::Path) -> Result<SigningKey, String> {
    let sk = test_signing_key();
    let pub_b64 = base64::engine::general_purpose::STANDARD.encode(sk.verifying_key().to_bytes());
    let json_str = serde_json::json!({
        "keys": {
            "axioma-lic-ed25519-2026-q4": pub_b64
        }
    })
    .to_string();
    std::fs::write(app_dir.join("axlic-verifying-keys.json"), json_str)
        .map_err(|e| e.to_string())?;
    Ok(sk)
}

/// Signs a generic test entitlement payload for `account_id`.
pub fn signed_license_for_account(
    sk: &SigningKey,
    account_id: &str,
    seq: i64,
    cutoff: &str,
) -> Result<String, String> {
    let payload = serde_json::json!({
        "schema": "axioma.entitlement.envelope.v1",
        "envelopeId": "env_01J9Z8K4M2N6P8Q0R2S4T6V8W0",
        "envelopeSeq": seq,
        "accountId": account_id,
        "issuedAt": "2026-01-01T00:00:00Z",
        "planeAInstance": {
            "contour": "smb_team",
            "instanceId": null,
            "leaseMode": "perpetual",
            "expiresAt": null,
            "paidThroughPeriod": "2027-12",
            "graceDays": 14,
            "warnBeforeDays": 14,
            "monotonicClockAnchorEpochSec": 1_700_000_000i64,
            "hwBinding": null
        },
        "planeBRegcontent": {
            "channels": ["stable"],
            "updatesUntil": cutoff,
            "lawWatchDeltasEnabled": false,
            "tksSubmissionProvider": "generic_oem_primary",
            "tksSubmissionOrgsQuota": 10,
            "stalePackReadWriteAllowed": true
        },
        "planeCTariffler": {
            "assignmentRevisionId": "trf_rev_01J9Z8K4M2N6P8Q0R2S4T6V8W0",
            "tarifflerPolicyEpoch": 1,
            "fundingMode": "direct",
            "activeSlots": ["app:core", "addon:platform"],
            "airgapLocalAiEd25519Pub": null,
            "quotas": {
                "maxActiveOrgs": 10,
                "maxConcurrentSeats": 10
            }
        }
    });
    let canonical = canonicalize_jcs_bytes(&payload).map_err(|e| e.to_string())?;
    let sig = sk.sign(&canonical);
    let sig_b64 = base64::engine::general_purpose::STANDARD.encode(sig.to_bytes());
    let envelope = serde_json::json!({
        "payload": payload,
        "signature": {
            "kid": "axioma-lic-ed25519-2026-q4",
            "alg": "Ed25519",
            "sig": sig_b64
        }
    });
    Ok(envelope.to_string())
}
