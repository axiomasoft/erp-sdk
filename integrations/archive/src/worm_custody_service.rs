//! Shared mutation precondition and sealed manifest hashing.

use erp_sdk_core::{BusinessDate, ProblemDetails, canonicalize_jcs_bytes, scan_json_strict};

/// Operations affecting the retained document, including revision pointer changes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CustodyMutation {
    /// Delete the archived object.
    DeleteBlob,
    /// Replace the current version.
    CommitNewVersion,
    /// Reinstate an older revision.
    RestoreRevision,
}

/// Check an existing archive row before any destructive custody operation.
pub fn guard_mutation(
    operation: CustodyMutation,
    retain_until: Option<BusinessDate>,
    today: BusinessDate,
) -> Result<(), ProblemDetails> {
    if retain_until.is_none_or(|end| today <= end) {
        return Err(ProblemDetails::from_code(
            "axioma.archive.legal_hold_locked",
            format!("{operation:?} blocked by archive retention"),
        )
        .with_status(423));
    }
    Ok(())
}

/// Hash the canonical bytes of a manifest object after strict I-JSON validation.
pub fn manifest_blake3(json: &[u8]) -> Result<[u8; 32], ProblemDetails> {
    scan_json_strict(json).map_err(crate::invalid)?;
    let manifest: serde_json::Map<String, serde_json::Value> =
        serde_json::from_slice(json).map_err(crate::invalid)?;
    let canonical = canonicalize_jcs_bytes(&manifest).map_err(crate::invalid)?;
    Ok(*blake3::hash(&canonical).as_bytes())
}
