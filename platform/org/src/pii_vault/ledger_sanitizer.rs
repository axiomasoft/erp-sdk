//! Generic `PiiLedgerSanitizerMiddleware` parameterized by a jurisdiction/product policy.

use std::sync::Arc;

use erp_sdk_core::{ProblemDetails, ProblemViolation, TenantCtx};
use erp_sdk_ports::{BoxFuture, CommandBus, CommandEnvelope, CommandReceipt};
use serde_json::Value;

/// Canonical machine violation code for raw PII rejected before ledger/audit persistence.
pub const PII_LEAK_VIOLATION_CODE: &str = "pii_raw_leak_in_ledger_forbidden";

/// Detected raw PII leak finding (strictly without echoing the raw sensitive value!).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PiiLeakFinding {
    /// JSON field path where the leak was found.
    pub field: String,
    /// Stable PII class tag.
    pub kind: &'static str,
}

/// Product/jurisdiction policy plugged into [`PiiLedgerSanitizerMiddleware`].
pub trait LedgerSanitizerPolicy: Send + Sync {
    /// Returns the surrogate display name for a person party ID.
    fn person_surrogate_name(&self, party_id: &str) -> String;
    /// Returns `true` if `command_key` upserts a party record whose `kind == "person"` requires
    /// surrogate naming.
    fn is_party_upsert_command(&self, command_key: &str) -> bool {
        matches!(
            command_key,
            "org.party.upsert" | "party.upsert" | "party.create"
        )
    }
    /// Returns `true` if a field key inside a sole-proprietor context may hold a public tax ID.
    fn is_exempt_public_tax_id_field(&self, key: &str, is_sole_proprietor_ctx: bool) -> bool;
    /// Scans free text and returns detected PII class tags without echoing matched values.
    fn scan_text(&self, input: &str, allow_public_tax_id: bool) -> Vec<&'static str>;
    /// Problem code emitted on rejection (default `"axioma.validation.invalid_payload"`).
    fn invalid_payload_code(&self) -> &str {
        "axioma.validation.invalid_payload"
    }
}

/// Shared [`CommandBus`] middleware blocking raw PII from entering ledger/document/audit writes.
pub struct PiiLedgerSanitizerMiddleware {
    inner: Arc<dyn CommandBus>,
    policy: Arc<dyn LedgerSanitizerPolicy>,
}

impl PiiLedgerSanitizerMiddleware {
    /// Wraps an inner [`CommandBus`] with zero-ledger PII sanitization using `policy`.
    #[must_use]
    pub fn new(inner: Arc<dyn CommandBus>, policy: Arc<dyn LedgerSanitizerPolicy>) -> Self {
        Self { inner, policy }
    }
}

impl CommandBus for PiiLedgerSanitizerMiddleware {
    fn dispatch<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        mut cmd: CommandEnvelope,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            sanitize_command_envelope_with_policy(&mut cmd, self.policy.as_ref())?;
            self.inner.dispatch(ctx, cmd).await
        })
    }
}

/// Enforces person surrogate naming and recursively scans every field in `cmd.payload`.
pub fn sanitize_command_envelope_with_policy(
    cmd: &mut CommandEnvelope,
    policy: &dyn LedgerSanitizerPolicy,
) -> Result<(), ProblemDetails> {
    if policy.is_party_upsert_command(&cmd.command_key) {
        enforce_person_party_surrogate(&mut cmd.payload, policy)?;
    }

    let mut findings = Vec::new();
    let is_sole_proprietor_ctx = payload_is_sole_proprietor(&cmd.payload);
    scan_json_value(
        &cmd.payload,
        "",
        is_sole_proprietor_ctx,
        policy,
        &mut findings,
    );

    if !findings.is_empty() {
        let mut problem = ProblemDetails::from_code(
            policy.invalid_payload_code(),
            "raw personal data is forbidden in CommandBus/outbox/ledger/audit payloads; encrypt in PII Vault and pass piiSubjectId instead",
        )
        .with_status(422);
        problem.violations = findings
            .into_iter()
            .map(|f| ProblemViolation {
                field: f.field,
                code: PII_LEAK_VIOLATION_CODE.to_owned(),
                message: format!(
                    "detected forbidden raw PII class '{}' in CommandBus payload (value redacted)",
                    f.kind
                ),
            })
            .collect();
        return Err(problem);
    }

    Ok(())
}

fn payload_is_sole_proprietor(payload: &Value) -> bool {
    payload
        .get("kind")
        .or_else(|| payload.get("partyKind"))
        .and_then(Value::as_str)
        .is_some_and(|k| k.eq_ignore_ascii_case("sole_proprietor"))
}

fn enforce_person_party_surrogate(
    payload: &mut Value,
    policy: &dyn LedgerSanitizerPolicy,
) -> Result<(), ProblemDetails> {
    let Some(obj) = payload.as_object_mut() else {
        return Ok(());
    };
    let is_person = obj
        .get("kind")
        .and_then(Value::as_str)
        .is_some_and(|k| k.eq_ignore_ascii_case("person"));
    if !is_person {
        return Ok(());
    }
    let party_id = obj
        .get("partyId")
        .or_else(|| obj.get("id"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .ok_or_else(|| {
            ProblemDetails::from_code(
                policy.invalid_payload_code(),
                "person party requires partyId (pty_...) to construct surrogate name",
            )
            .with_status(422)
        })?;
    let surrogate = policy.person_surrogate_name(&party_id);
    obj.insert("name".to_owned(), Value::String(surrogate.clone()));
    obj.insert("nameSortKey".to_owned(), Value::String(surrogate));
    Ok(())
}

fn is_always_scanned_text_key(key: &str) -> bool {
    matches!(
        key,
        "description"
            | "memo"
            | "reason"
            | "comment"
            | "note"
            | "notes"
            | "narration"
            | "purpose"
            | "paymentPurpose"
            | "breakGlassReason"
            | "text"
            | "title"
            | "name"
    )
}

fn scan_json_value(
    value: &Value,
    path: &str,
    is_sole_proprietor_ctx: bool,
    policy: &dyn LedgerSanitizerPolicy,
    out: &mut Vec<PiiLeakFinding>,
) {
    match value {
        Value::Object(map) => {
            let local_sp = is_sole_proprietor_ctx || payload_is_sole_proprietor(value);
            for (k, v) in map {
                let child_path = if path.is_empty() {
                    k.clone()
                } else {
                    format!("{path}.{k}")
                };
                if k == "piiPayload" && !v.is_null() {
                    out.push(PiiLeakFinding {
                        field: child_path,
                        kind: "raw_pii_payload",
                    });
                    continue;
                }
                if let Value::String(s) = v {
                    let allow_public = policy.is_exempt_public_tax_id_field(k, local_sp);
                    if is_always_scanned_text_key(k) || !allow_public {
                        for kind in policy.scan_text(s, allow_public) {
                            out.push(PiiLeakFinding {
                                field: child_path.clone(),
                                kind,
                            });
                        }
                    }
                } else {
                    scan_json_value(v, &child_path, local_sp, policy, out);
                }
            }
        }
        Value::Array(arr) => {
            for (idx, item) in arr.iter().enumerate() {
                let child_path = format!("{path}[{idx}]");
                if let Value::String(s) = item {
                    for kind in policy.scan_text(s, false) {
                        out.push(PiiLeakFinding {
                            field: child_path.clone(),
                            kind,
                        });
                    }
                } else {
                    scan_json_value(item, &child_path, is_sole_proprietor_ctx, policy, out);
                }
            }
        }
        Value::String(s) => {
            for kind in policy.scan_text(s, false) {
                out.push(PiiLeakFinding {
                    field: path.to_owned(),
                    kind,
                });
            }
        }
        _ => {}
    }
}
