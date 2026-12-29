//! Fail-closed transactional read-audit obligation helpers (`AuditReadTx`, `ReadAuditEntry`).

use erp_sdk_core::{ActorKind, OrgId, PrefixedUlid, ProblemDetails};
use serde::{Deserialize, Serialize};

use crate::ability::SensitivityLevel;
use crate::pdp::GenericSubjectSnapshot;

/// WORM audit entry inserted into `authz_read_audit` inside the same transaction as the read.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReadAuditEntry {
    /// Entry ULID (`aud_...`).
    pub id: String,
    /// Organization ID.
    pub org_id: OrgId,
    /// Authenticated user ID.
    pub user_id: String,
    /// Caller actor kind.
    pub actor_kind: ActorKind,
    /// Optional initiator user ID.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub initiator_user_id: Option<String>,
    /// Resource type.
    pub resource_type: String,
    /// Resource ID.
    pub resource_id: String,
    /// Sensitivity classification.
    pub sensitivity: SensitivityLevel,
    /// Timestamp (Unix epoch ms).
    pub occurred_at_ms: i64,
    /// Delivery channel (`flutter_ui`, `web_ui`, `rest_export`, `mcp_tool`).
    pub channel: String,
    /// Number of protected records/rows accessed.
    pub row_count: i64,
}

/// Transactional storage port for fail-closed `AuditReadObligation`.
pub trait AuditReadTx {
    /// Inserts the WORM `authz_read_audit` row inside the open read/export transaction.
    fn insert_read_audit(&mut self, entry: &ReadAuditEntry) -> Result<(), ProblemDetails>;
    /// Commits the transaction BEFORE any protected byte is returned to caller.
    fn commit(self) -> Result<(), ProblemDetails>;
    /// Rolls back the transaction on failure.
    fn rollback(self);
}

/// Returns `true` iff `AuditReadObligation` is mandatory for this read/export.
#[must_use]
pub fn requires_audit_read_for_persona(
    active_persona: &str,
    audit_personas: &[&str],
    sensitivity: SensitivityLevel,
) -> bool {
    sensitivity.requires_audit_read() || audit_personas.contains(&active_persona)
}

/// Executes a protected read or pre-committed export under fail-closed audit logging:
/// inserts into `authz_read_audit` AND commits BEFORE releasing any protected result byte.
#[allow(clippy::too_many_arguments)]
pub fn execute_fail_closed_audited_read<Tx, T, F>(
    mut tx: Tx,
    snapshot: &GenericSubjectSnapshot,
    audit_personas: &[&str],
    initiator_user_id: Option<&str>,
    resource_type: &str,
    resource_id: &str,
    sensitivity: SensitivityLevel,
    channel: &str,
    occurred_at_ms: i64,
    read_fn: F,
) -> Result<T, ProblemDetails>
where
    Tx: AuditReadTx,
    F: FnOnce(&mut Tx) -> Result<(T, i64), ProblemDetails>,
{
    let (payload, row_count) = match read_fn(&mut tx) {
        Ok(res) => res,
        Err(err) => {
            tx.rollback();
            return Err(err);
        }
    };

    if requires_audit_read_for_persona(&snapshot.active_persona, audit_personas, sensitivity) {
        let id = match PrefixedUlid::generate("aud") {
            Ok(id) => id.to_string(),
            Err(err) => {
                tx.rollback();
                return Err(ProblemDetails::from_code(
                    "axioma.infra.upstream_unavailable",
                    err.to_string(),
                ));
            }
        };
        let entry = ReadAuditEntry {
            id,
            org_id: snapshot.org_id.clone(),
            user_id: snapshot.user_id.clone(),
            actor_kind: snapshot.actor_kind,
            initiator_user_id: initiator_user_id.map(str::to_owned),
            resource_type: resource_type.to_owned(),
            resource_id: resource_id.to_owned(),
            sensitivity,
            occurred_at_ms,
            channel: channel.to_owned(),
            row_count,
        };
        if let Err(err) = tx.insert_read_audit(&entry) {
            tx.rollback();
            return Err(err);
        }
    }

    tx.commit()?;
    Ok(payload)
}
