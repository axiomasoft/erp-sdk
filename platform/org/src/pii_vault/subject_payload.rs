//! Generic zeroizing JSON payload partitioner separating statutory `CORE_PII` from
//! operational `OPERATIONAL_PII` without leaving unzeroized plaintext copies on drop.

use zeroize::Zeroizing;

use crate::pii_vault::sensitive_value::{
    ZeroizingPiiValue, find_entry_str, serialize_zeroizing_object_jcs, upsert_zeroizing_entry,
};
use crate::pii_vault::types::PiiVaultError;

/// Policy defining which top-level keys are allowed in `CORE_PII` and which nested tokens
/// are forbidden operational contact fields.
pub trait SubjectSchemaPolicy {
    /// Blind-index field kind produced from extracted keys.
    type BlindIndexFieldKind;

    /// Allowlisted top-level statutory keys permitted in `CORE_PII`.
    fn core_allowed_keys(&self) -> &[&str];

    /// Substring tokens forbidden inside nested objects of `CORE_PII`.
    fn forbidden_nested_operational_tokens(&self) -> &[&str];

    /// Exact lowercase keys forbidden inside nested objects of `CORE_PII`.
    fn forbidden_nested_exact_keys(&self) -> &[&str] {
        &["tel"]
    }

    /// Extracts blind-index input pairs `(kind, value)` from partitioned core & operational entries.
    fn extract_blind_indexes(
        &self,
        core_entries: &[(Zeroizing<String>, ZeroizingPiiValue)],
        opt_entries: &[(Zeroizing<String>, ZeroizingPiiValue)],
    ) -> Vec<(Self::BlindIndexFieldKind, Zeroizing<String>)>;
}

fn is_core_allowed(policy: &[&str], key: &str) -> bool {
    policy.iter().any(|a| a.eq_ignore_ascii_case(key))
}

fn is_forbidden_nested(exact: &[&str], tokens: &[&str], key: &str) -> bool {
    let lower = key.to_ascii_lowercase();
    exact.iter().any(|e| lower == *e) || tokens.iter().any(|tok| lower.contains(tok))
}

fn check_no_nested_operational(
    exact: &[&str],
    tokens: &[&str],
    val: &ZeroizingPiiValue,
) -> Result<(), PiiVaultError> {
    match val {
        ZeroizingPiiValue::Object(entries) => {
            for (k, v) in entries {
                if is_forbidden_nested(exact, tokens, k.as_str()) {
                    return Err(PiiVaultError::InvalidIdentifier(format!(
                        "operational contact field '{}' must be stored in OPERATIONAL_PII, not CORE_PII",
                        k.as_str()
                    )));
                }
                check_no_nested_operational(exact, tokens, v)?;
            }
            Ok(())
        }
        ZeroizingPiiValue::Array(items) => {
            for item in items {
                check_no_nested_operational(exact, tokens, item)?;
            }
            Ok(())
        }
        _ => Ok(()),
    }
}

/// Partitions a person's raw `piiPayload` UTF-8 JSON bytes into strictly separated, zeroizing
/// `(core_pii_json, operational_pii_json, blind_index_fields)` according to `policy`.
#[allow(clippy::type_complexity)]
pub fn partition_person_pii_payload_bytes_with_policy<S: SubjectSchemaPolicy>(
    raw_json_bytes: Option<&[u8]>,
    policy: &S,
) -> Result<
    (
        Zeroizing<Vec<u8>>,
        Zeroizing<Vec<u8>>,
        Vec<(S::BlindIndexFieldKind, Zeroizing<String>)>,
    ),
    PiiVaultError,
> {
    let allowed = policy.core_allowed_keys();
    let exact = policy.forbidden_nested_exact_keys();
    let tokens = policy.forbidden_nested_operational_tokens();

    let parsed: Option<ZeroizingPiiValue> = match raw_json_bytes {
        Some(bytes) if !bytes.is_empty() => Some(serde_json::from_slice(bytes).map_err(|e| {
            PiiVaultError::InvalidIdentifier(format!("invalid person piiPayload JSON: {e}"))
        })?),
        _ => None,
    };
    let mut core_entries: Vec<(Zeroizing<String>, ZeroizingPiiValue)> = Vec::new();
    let mut opt_entries: Vec<(Zeroizing<String>, ZeroizingPiiValue)> = Vec::new();

    match parsed {
        None | Some(ZeroizingPiiValue::Null) => {}
        Some(ZeroizingPiiValue::Object(top_entries)) => {
            let mut explicit_core: Option<Vec<(Zeroizing<String>, ZeroizingPiiValue)>> = None;
            let mut explicit_opt: Option<Vec<(Zeroizing<String>, ZeroizingPiiValue)>> = None;
            let mut remaining: Vec<(Zeroizing<String>, ZeroizingPiiValue)> = Vec::new();

            for (k, v) in top_entries {
                if k.as_str() == "core" {
                    if explicit_core.is_some() {
                        return Err(PiiVaultError::InvalidIdentifier(
                            "duplicate 'core' section in person piiPayload is forbidden".to_owned(),
                        ));
                    }
                    match v {
                        ZeroizingPiiValue::Null => {}
                        ZeroizingPiiValue::Object(entries) => explicit_core = Some(entries),
                        _ => {
                            return Err(PiiVaultError::InvalidIdentifier(
                                "explicit 'core' section in piiPayload must be a JSON object"
                                    .to_owned(),
                            ));
                        }
                    }
                } else if k.as_str() == "operational" {
                    if explicit_opt.is_some() {
                        return Err(PiiVaultError::InvalidIdentifier(
                            "duplicate 'operational' section in person piiPayload is forbidden"
                                .to_owned(),
                        ));
                    }
                    match v {
                        ZeroizingPiiValue::Null => {}
                        ZeroizingPiiValue::Object(entries) => explicit_opt = Some(entries),
                        _ => {
                            return Err(PiiVaultError::InvalidIdentifier(
                                "explicit 'operational' section in piiPayload must be a JSON object"
                                    .to_owned(),
                            ));
                        }
                    }
                } else {
                    remaining.push((k, v));
                }
            }

            if let Some(core_sub) = explicit_core {
                for (k, v) in core_sub {
                    if !is_core_allowed(allowed, k.as_str()) {
                        return Err(PiiVaultError::InvalidIdentifier(format!(
                            "field '{}' is not on the statutory CORE_PII allowlist; operational/contact fields must be placed in OPERATIONAL_PII",
                            k.as_str()
                        )));
                    }
                    check_no_nested_operational(exact, tokens, &v)?;
                    upsert_zeroizing_entry(&mut core_entries, k, v);
                }
            }
            if let Some(opt_sub) = explicit_opt {
                for (k, v) in opt_sub {
                    upsert_zeroizing_entry(&mut opt_entries, k, v);
                }
            }
            for (k, v) in remaining {
                if is_core_allowed(allowed, k.as_str()) {
                    check_no_nested_operational(exact, tokens, &v)?;
                    upsert_zeroizing_entry(&mut core_entries, k, v);
                } else {
                    upsert_zeroizing_entry(&mut opt_entries, k, v);
                }
            }
        }
        Some(_) => {
            return Err(PiiVaultError::InvalidIdentifier(
                "person piiPayload must be a JSON object".to_owned(),
            ));
        }
    }

    let blind_fields = policy.extract_blind_indexes(&core_entries, &opt_entries);
    let core_bytes = serialize_zeroizing_object_jcs(core_entries)?;
    let opt_bytes = serialize_zeroizing_object_jcs(opt_entries)?;
    Ok((core_bytes, opt_bytes, blind_fields))
}

/// Validates that a `CORE_PII` JSON payload contains only allowlisted fields and zero nested
/// operational contact fields.
pub fn validate_core_pii_has_no_operational_fields_with_policy<S: SubjectSchemaPolicy>(
    core_bytes: &[u8],
    policy: &S,
) -> Result<(), PiiVaultError> {
    if core_bytes.is_empty() {
        return Ok(());
    }
    let allowed = policy.core_allowed_keys();
    let exact = policy.forbidden_nested_exact_keys();
    let tokens = policy.forbidden_nested_operational_tokens();
    let val: ZeroizingPiiValue = serde_json::from_slice(core_bytes).map_err(|e| {
        PiiVaultError::InvalidIdentifier(format!("invalid CORE_PII JSON payload: {e}"))
    })?;
    match val {
        ZeroizingPiiValue::Object(entries) => {
            for (k, v) in &entries {
                if !is_core_allowed(allowed, k.as_str()) {
                    return Err(PiiVaultError::InvalidIdentifier(format!(
                        "field '{}' is not on the statutory CORE_PII allowlist; operational/contact fields must be stored in OPERATIONAL_PII",
                        k.as_str()
                    )));
                }
                check_no_nested_operational(exact, tokens, v)?;
            }
            Ok(())
        }
        _ => Err(PiiVaultError::InvalidIdentifier(
            "CORE_PII payload must be a JSON object".to_owned(),
        )),
    }
}

/// Convenience helper extracting a trimmed string value from zeroizing entries.
#[must_use]
pub fn extract_zeroizing_str(
    entries: &[(Zeroizing<String>, ZeroizingPiiValue)],
    key: &str,
) -> Option<Zeroizing<String>> {
    find_entry_str(entries, key).map(|s| Zeroizing::new(s.to_owned()))
}
