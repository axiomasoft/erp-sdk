//! Crash-safe, resumable PII destruction orchestrator using ONE durable `operation_id` per
//! destruction scope across fencing, external key revocation, evidence rendering, signing,
//! `FileCustodyPort` archival, write-ahead WORM history, and final guarded DB commit.

use std::sync::Arc;

use erp_sdk_core::{PrefixedUlid, canonicalize_jcs_string};
use erp_sdk_ports::{
    DocumentRenderPort, ExternalRetentionKeyringPort, FileCustodyPort, SubjectKeySlotRef,
};
use serde::{Deserialize, Serialize};

use crate::pii_vault::envelope_crypto::PiiEnvelopeCrypto;
use crate::pii_vault::profile::{
    DestructionEvidenceBuilder, DestructionEvidenceInput, PiiVaultProfile,
};
use crate::pii_vault::records::{DestructionActRecord, SubjectRecord, VaultKeyRecord};
use crate::pii_vault::replay_and_bundle::WormDestructionHistorySink;
use crate::pii_vault::retention::utc_date_from_epoch_secs;
use crate::pii_vault::store_port::{
    DestructionAuditAttribution, PiiVaultAuthzContext, PiiVaultStore,
};
use crate::pii_vault::types::{
    DEFAULT_DESTRUCTION_METHOD, DestructionSlot, KeySlot, PiiVaultError,
};

/// Injectable crash boundaries for deterministic crash-and-retry verification.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CrashBoundary {
    /// Crash immediately after DB Phase 1 fencing (before keyring revocation).
    AfterFenceBeforeKeyring,
    /// Crash immediately after external keyring revocation (before evidence render/custody).
    AfterKeyringBeforeEvidence,
    /// Crash immediately after durable custody storage (before external WORM write / final DB commit).
    AfterEvidenceBeforeDbCommit,
    /// Crash immediately after write-ahead external WORM history append+fsync (before final DB commit).
    AfterWormBeforeDbCommit,
}

/// Stage of a durable destruction operation persisted in `pii_vault_subject.pending_op_state_json`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum DestructionOpStage {
    /// Subject locked & fenced; external revocation not yet recorded.
    Fenced,
    /// Irreversible external keyring revocation completed.
    KeyringRevoked,
    /// Destruction act + signature + journal extract durably archived in `FileCustodyPort`.
    EvidenceDurable,
}

/// Durable crash-recovery state stored under one `operation_id`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    rename_all = "camelCase",
    bound(
        serialize = "P::BuiltEvidence: Serialize",
        deserialize = "P::BuiltEvidence: serde::de::DeserializeOwned"
    )
)]
pub struct DestructionOpState<P: PiiVaultProfile> {
    /// Durable operation ID (`cmd_...`).
    pub operation_id: String,
    /// Target destruction scope.
    pub target_slot: DestructionSlot,
    /// Current durable stage.
    pub stage: DestructionOpStage,
    /// Deterministic act number derived from `operation_id`.
    pub act_number: String,
    /// Deterministic `sys_audit_record.id` derived once for this `operation_id`.
    pub journal_audit_record_id: String,
    /// Deterministic `pii_vault_destruction_act.id`.
    pub act_id: String,
    /// Combined SHA-256 fingerprint of destroyed key(s).
    pub destroyed_key_sha256: String,
    /// Destruction timestamp (UTC epoch ms) captured when evidence is built.
    #[serde(default)]
    pub destroyed_at_ms: i64,
    /// UTC destruction calendar date (`YYYY-MM-DD`) paired with `destroyed_at_ms`.
    #[serde(default)]
    pub destroyed_date_utc: String,
    /// Built and custody-verified evidence once `EvidenceDurable` is reached.
    pub evidence: Option<P::BuiltEvidence>,
}

/// Input parameters for a crash-safe destruction run.
#[derive(Debug, Clone)]
pub struct DestructionRequest<P: PiiVaultProfile> {
    /// Verified authorization context.
    pub authz: PiiVaultAuthzContext,
    /// Target subject ID.
    pub subject_id: String,
    /// Scope (`OPT_OPERATIONAL_DEK` or `ALL_SUBJECT_KEYS`).
    pub target_slot: DestructionSlot,
    /// Statutory reason code.
    pub reason_code: P::DestructionReasonCode,
    /// Responsible signers for destruction act.
    pub signers: Vec<P::Signer>,
    /// Request correlation ID.
    pub correlation_id: String,
    /// Explicit audit attribution (`Human` interactive vs `Service` with verified officer mandate).
    pub audit_attribution: DestructionAuditAttribution,
    /// Optional fault-injection crash boundary (`None` in production).
    pub crash_at: Option<CrashBoundary>,
}

/// Outcome returned ONLY after durable evidence and final DB commit succeed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DestructionOutcome<P: PiiVaultProfile> {
    /// Final committed subject record.
    pub subject: SubjectRecord<P>,
    /// Committed immutable WORM act record.
    pub act: DestructionActRecord<P>,
    /// Built & verified custody evidence (present when built or resumed with evidence).
    pub evidence: Option<P::BuiltEvidence>,
    /// `true` if this call replayed an already-committed destruction idempotently.
    pub idempotent_replay: bool,
}

/// Orchestrator driving the 5-phase durable destruction protocol.
pub struct PiiDestructionOrchestrator<S: PiiVaultStore<P>, P: PiiVaultProfile> {
    store: Arc<S>,
    keyring: Arc<dyn ExternalRetentionKeyringPort>,
    renderer: Arc<dyn DocumentRenderPort>,
    custody: Arc<dyn FileCustodyPort>,
    evidence_builder: Arc<dyn DestructionEvidenceBuilder<P>>,
    worm_sink: Option<Arc<dyn WormDestructionHistorySink<P>>>,
}

impl<S: PiiVaultStore<P>, P: PiiVaultProfile> PiiDestructionOrchestrator<S, P> {
    /// Constructs a new [`PiiDestructionOrchestrator`].
    #[must_use]
    pub fn new(
        store: Arc<S>,
        keyring: Arc<dyn ExternalRetentionKeyringPort>,
        renderer: Arc<dyn DocumentRenderPort>,
        custody: Arc<dyn FileCustodyPort>,
        evidence_builder: Arc<dyn DestructionEvidenceBuilder<P>>,
    ) -> Self {
        Self {
            store,
            keyring,
            renderer,
            custody,
            evidence_builder,
            worm_sink: None,
        }
    }

    /// Attaches a write-ahead external [`WormDestructionHistorySink`].
    #[must_use]
    pub fn with_worm_sink(mut self, sink: Arc<dyn WormDestructionHistorySink<P>>) -> Self {
        self.worm_sink = Some(sink);
        self
    }

    /// Executes or resumes a durable destruction operation for `(org_id, subject_id, target_slot)`.
    pub async fn execute(
        &self,
        req: DestructionRequest<P>,
    ) -> Result<DestructionOutcome<P>, PiiVaultError> {
        let org_s = req.authz.org_id.as_str();
        let now_ms = req.authz.now_epoch_secs.saturating_mul(1000);
        let today_utc = utc_date_from_epoch_secs(req.authz.now_epoch_secs);

        if let Some(existing_act) = self
            .store
            .load_destruction_act(org_s, &req.subject_id, req.target_slot)
            .await?
        {
            let (subj, _, _, _) = self
                .store
                .load_subject_state(org_s, &req.subject_id)
                .await?;
            return Ok(DestructionOutcome {
                subject: subj,
                act: existing_act,
                evidence: None,
                idempotent_replay: true,
            });
        }

        let cand_op_id = PrefixedUlid::generate("cmd")
            .map_err(|e| PiiVaultError::Storage(e.to_string()))?
            .to_string();
        let cand_act_id = PrefixedUlid::generate("pii")
            .map_err(|e| PiiVaultError::Storage(e.to_string()))?
            .to_string();
        let cand_journal_id = PrefixedUlid::generate("aud")
            .map_err(|e| PiiVaultError::Storage(e.to_string()))?
            .to_string();

        let init_state: DestructionOpState<P> = DestructionOpState {
            operation_id: cand_op_id.clone(),
            target_slot: req.target_slot,
            stage: DestructionOpStage::Fenced,
            act_number: format!("{}{cand_op_id}", P::act_number_prefix()),
            journal_audit_record_id: cand_journal_id,
            act_id: cand_act_id,
            destroyed_key_sha256: String::new(),
            destroyed_at_ms: now_ms,
            destroyed_date_utc: today_utc.clone(),
            evidence: None,
        };
        let init_json = canonicalize_jcs_string(&init_state)
            .map_err(|e| PiiVaultError::Storage(format!("op state JCS error: {e}")))?;

        let (fenced_subj, keys, _holds) = self
            .store
            .fence_destruction_operation(
                org_s,
                &req.subject_id,
                req.target_slot,
                &req.audit_attribution.initiator_user_id,
                &cand_op_id,
                &init_json,
                &today_utc,
            )
            .await?;

        if fenced_subj.pending_destruction_slot != Some(req.target_slot) {
            return Err(PiiVaultError::EvidenceVerification(format!(
                "pending destruction scope {:?} does not match requested scope {:?}",
                fenced_subj.pending_destruction_slot, req.target_slot
            )));
        }

        let mut op_state: DestructionOpState<P> = fenced_subj
            .pending_op_state_json
            .as_deref()
            .and_then(|j| serde_json::from_str(j).ok())
            .unwrap_or(init_state);

        if op_state.target_slot != req.target_slot {
            return Err(PiiVaultError::EvidenceVerification(format!(
                "pending operation '{}' target_slot {:?} conflicts with requested scope {:?}",
                op_state.operation_id, op_state.target_slot, req.target_slot
            )));
        }

        if op_state.destroyed_key_sha256.is_empty() {
            op_state.destroyed_key_sha256 = compute_scope_key_digest(&keys, op_state.target_slot)?;
        }

        if req.crash_at == Some(CrashBoundary::AfterFenceBeforeKeyring) {
            return Err(PiiVaultError::Storage(
                "injected crash after Phase 1 fencing (before keyring revocation)".to_owned(),
            ));
        }

        if op_state.stage == DestructionOpStage::Fenced {
            revoke_subject_keys(self.keyring.as_ref(), &keys, op_state.target_slot)?;
            op_state.stage = DestructionOpStage::KeyringRevoked;
            let state_json = canonicalize_jcs_string(&op_state)
                .map_err(|e| PiiVaultError::Storage(e.to_string()))?;
            self.store
                .save_pending_op_state(org_s, &req.subject_id, &op_state.operation_id, &state_json)
                .await?;
        }

        if req.crash_at == Some(CrashBoundary::AfterKeyringBeforeEvidence) {
            return Err(PiiVaultError::Storage(
                "injected crash after Phase 2 keyring revocation (before destruction evidence)"
                    .to_owned(),
            ));
        }

        if op_state.stage == DestructionOpStage::KeyringRevoked || op_state.evidence.is_none() {
            op_state.destroyed_at_ms = now_ms;
            op_state.destroyed_date_utc = today_utc.clone();
            let destroyed_at_iso = jiff::Timestamp::from_second(req.authz.now_epoch_secs)
                .unwrap_or(jiff::Timestamp::UNIX_EPOCH)
                .to_string();
            let ev_input = DestructionEvidenceInput::<P> {
                org_id: req.authz.org_id.clone(),
                operation_id: op_state.operation_id.clone(),
                act_number: op_state.act_number.clone(),
                subject_id: req.subject_id.clone(),
                destroyed_slot: op_state.target_slot,
                destroyed_key_sha256: op_state.destroyed_key_sha256.clone(),
                reason_code: req.reason_code,
                destroyed_date_utc: op_state.destroyed_date_utc.clone(),
                destroyed_at_utc_iso: destroyed_at_iso,
                journal_audit_record_id: op_state.journal_audit_record_id.clone(),
                signers: req.signers.clone(),
            };
            let built = self
                .evidence_builder
                .build_and_custody(&ev_input, self.renderer.as_ref(), self.custody.as_ref())
                .await?;
            op_state.evidence = Some(built);
            op_state.stage = DestructionOpStage::EvidenceDurable;
            let state_json = canonicalize_jcs_string(&op_state)
                .map_err(|e| PiiVaultError::Storage(e.to_string()))?;
            self.store
                .save_pending_op_state(org_s, &req.subject_id, &op_state.operation_id, &state_json)
                .await?;
        }

        if req.crash_at == Some(CrashBoundary::AfterEvidenceBeforeDbCommit) {
            return Err(PiiVaultError::Storage(
                "injected crash after Phase 3 durable custody (before final DB commit)".to_owned(),
            ));
        }

        let evidence = op_state.evidence.clone().ok_or_else(|| {
            PiiVaultError::EvidenceVerification("missing durable destruction evidence".to_owned())
        })?;
        let meta = P::extract_evidence_meta(&evidence);
        let commit_ts_ms = if op_state.destroyed_at_ms > 0 {
            op_state.destroyed_at_ms
        } else {
            now_ms
        };

        let act = DestructionActRecord::<P> {
            id: op_state.act_id.clone(),
            org_id: org_s.to_owned(),
            operation_id: op_state.operation_id.clone(),
            act_number: op_state.act_number.clone(),
            subject_id: req.subject_id.clone(),
            destroyed_slot: op_state.target_slot,
            destroyed_key_sha256: op_state.destroyed_key_sha256.clone(),
            destruction_reason_code: req.reason_code,
            system_identifier: P::system_identifier().to_owned(),
            destruction_method: DEFAULT_DESTRUCTION_METHOD.to_owned(),
            executed_by_actor_id: req.audit_attribution.actor_id.clone(),
            signature_id: Some(meta.signature_blob_ref.0),
            vaulter_pdfa_node_ref: Some(meta.pdfa_blob_ref.0),
            journal_extract_node_ref: Some(meta.journal_extract_blob_ref.0),
            pdfa_sha256_hex: Some(meta.pdfa_sha256_hex),
            signature_sha256_hex: Some(meta.signature_sha256_hex),
            journal_audit_record_id: op_state.journal_audit_record_id.clone(),
            retain_act_until: meta.retain_act_until,
            created_at: commit_ts_ms,
        };

        if let Some(ref sink) = self.worm_sink {
            sink.append_and_fsync_act(&act, &meta.journal_extract_jcs, commit_ts_ms)?;
        }

        if req.crash_at == Some(CrashBoundary::AfterWormBeforeDbCommit) {
            return Err(PiiVaultError::Storage(
                "injected crash after Phase 3.5 external WORM fsync (before final DB commit)"
                    .to_owned(),
            ));
        }

        let committed_subject = self
            .store
            .commit_destruction_guarded(
                &act,
                commit_ts_ms,
                &meta.journal_extract_jcs,
                &req.correlation_id,
                &req.audit_attribution,
            )
            .await?;

        Ok(DestructionOutcome {
            subject: committed_subject,
            act,
            evidence: Some(evidence),
            idempotent_replay: false,
        })
    }
}

/// Idempotently revokes the external keyring slots covered by a destruction request or signed act.
pub fn revoke_subject_keys(
    keyring: &dyn ExternalRetentionKeyringPort,
    keys: &[VaultKeyRecord],
    scope: DestructionSlot,
) -> Result<(), PiiVaultError> {
    for key in target_keys(keys, scope) {
        keyring.revoke_subject_slot(&SubjectKeySlotRef::new(
            &key.org_id,
            &key.retention_bucket_id,
            &key.subject_id,
            key.key_slot.as_sql(),
        ))?;
    }
    Ok(())
}

fn target_keys(
    keys: &[VaultKeyRecord],
    slot: DestructionSlot,
) -> impl Iterator<Item = &VaultKeyRecord> {
    keys.iter().filter(move |key| match slot {
        DestructionSlot::OptOperationalDek => key.key_slot == KeySlot::OptOperationalDek,
        DestructionSlot::AllSubjectKeys => true,
    })
}

fn compute_scope_key_digest(
    keys: &[VaultKeyRecord],
    slot: DestructionSlot,
) -> Result<String, PiiVaultError> {
    let targeted: Vec<_> = target_keys(keys, slot).collect();
    if targeted.is_empty() {
        return Err(PiiVaultError::Storage(
            "subject has no DEK rows for destruction scope".to_owned(),
        ));
    }
    if targeted.len() == 1 {
        return Ok(targeted[0].dek_sha256_hex.clone());
    }
    let digests: Vec<&str> = targeted.iter().map(|k| k.dek_sha256_hex.as_str()).collect();
    Ok(PiiEnvelopeCrypto::combine_destroyed_key_digests(&digests))
}
