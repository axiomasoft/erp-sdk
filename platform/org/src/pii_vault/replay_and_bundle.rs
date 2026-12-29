//! Pre-traffic backup/PITR resurrection guard and portable `pii_vault_bundle` export/import.

mod bundle;
pub use bundle::{PiiVaultBundle, export_pii_vault_bundle, import_pii_vault_bundle_and_reapply};

use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use erp_sdk_core::canonicalize_jcs_bytes;
use erp_sdk_ports::{ExternalRetentionKeyringPort, SubjectKeySlotRef};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::pii_vault::envelope_crypto::PiiEnvelopeCrypto;
use crate::pii_vault::profile::PiiVaultProfile;
use crate::pii_vault::records::{
    BlindIndexRecord, DestructionActRecord, RetentionHoldRecord, SubjectRecord, VaultCipherRecord,
    VaultKeyRecord,
};
use crate::pii_vault::store_port::PiiVaultStore;
use crate::pii_vault::types::PiiVaultError;
use crate::pii_vault::vault_orchestrator::revoke_subject_keys;

/// Durable write-ahead external WORM destruction history sink invoked strictly BEFORE
/// Phase 4 database destruction commit.
pub trait WormDestructionHistorySink<P: PiiVaultProfile>: Send + Sync {
    /// Durably appends and fsyncs `act` + `journal_payload_jcs` to external signed WORM history.
    fn append_and_fsync_act(
        &self,
        act: &DestructionActRecord<P>,
        journal_payload_jcs: &str,
        verified_through_utc_ms: i64,
    ) -> Result<(), PiiVaultError>;
}

/// Single hash-chained entry inside an independently surviving external WORM destruction log.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    rename_all = "camelCase",
    bound(
        serialize = "P::DestructionReasonCode: Serialize",
        deserialize = "P::DestructionReasonCode: serde::de::DeserializeOwned"
    )
)]
pub struct SignedWormActEntry<P: PiiVaultProfile> {
    /// Monotonic sequence number (`>= 1`).
    pub seq: u64,
    /// Previous entry hash (`"GENESIS"` for `seq == 1`).
    pub prev_entry_hash: String,
    /// Canonical WORM destruction act record.
    pub act: DestructionActRecord<P>,
    /// Canonical JCS journal extract string paired with `act`.
    pub journal_payload_jcs: String,
    /// SHA-256 hex of `(seq, prev_entry_hash, act, journal_payload_jcs)`.
    pub entry_hash: String,
}

/// Independently surviving, Ed25519-signed WORM destruction act history stored outside DB backups.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    rename_all = "camelCase",
    bound(
        serialize = "P::DestructionReasonCode: Serialize",
        deserialize = "P::DestructionReasonCode: serde::de::DeserializeOwned"
    )
)]
pub struct SignedWormActHistory<P: PiiVaultProfile> {
    /// Format tag (from `P::crypto_domain().worm_history_format`).
    pub format_version: String,
    /// Trusted cutoff UTC epoch ms through which this WORM history is authoritative.
    pub verified_through_utc_ms: i64,
    /// Ordered hash-chained WORM destruction act entries.
    pub entries: Vec<SignedWormActEntry<P>>,
    /// Final chain head hash (`"GENESIS"` if `entries` is empty).
    pub head_hash: String,
    /// Lowercase hex Ed25519 signature over `(format_version, verified_through_utc_ms, head_hash)`.
    pub signature_hex: String,
}

impl<P: PiiVaultProfile> SignedWormActHistory<P> {
    /// Builds and signs a canonical [`SignedWormActHistory`] from ordered destruction acts.
    pub fn build_signed(
        verified_through_utc_ms: i64,
        acts: &[(DestructionActRecord<P>, String)],
        signing_key: &SigningKey,
    ) -> Result<Self, PiiVaultError> {
        let mut entries = Vec::with_capacity(acts.len());
        let mut prev = "GENESIS".to_owned();
        for (idx, (act, journal_jcs)) in acts.iter().enumerate() {
            let seq = u64::try_from(idx + 1)
                .map_err(|_| PiiVaultError::WormHistoryUnverifiable("seq overflow".to_owned()))?;
            let entry_hash = compute_entry_hash(seq, &prev, act, journal_jcs)?;
            entries.push(SignedWormActEntry {
                seq,
                prev_entry_hash: prev,
                act: act.clone(),
                journal_payload_jcs: journal_jcs.clone(),
                entry_hash: entry_hash.clone(),
            });
            prev = entry_hash;
        }
        let head_hash = prev;
        let format_version = P::crypto_domain().worm_history_format;
        let digest =
            compute_history_sig_digest(&format_version, verified_through_utc_ms, &head_hash);
        let sig = signing_key.sign(&digest);
        Ok(Self {
            format_version,
            verified_through_utc_ms,
            entries,
            head_hash,
            signature_hex: hex::encode(sig.to_bytes()),
        })
    }

    /// Verifies signature, hash chain integrity, and trusted cutoff coverage.
    pub fn verify_through_cutoff(
        &self,
        required_cutoff_utc_ms: i64,
        verifying_key: &VerifyingKey,
    ) -> Result<(), PiiVaultError> {
        let expected_format = P::crypto_domain().worm_history_format;
        if self.format_version != expected_format {
            return Err(PiiVaultError::WormHistoryUnverifiable(
                "unsupported WORM history format_version".to_owned(),
            ));
        }
        if self.verified_through_utc_ms < required_cutoff_utc_ms {
            return Err(PiiVaultError::WormHistoryUnverifiable(format!(
                "WORM history verified_through_utc_ms ({}) < required trusted cutoff ({required_cutoff_utc_ms})",
                self.verified_through_utc_ms
            )));
        }

        let mut expected_prev = "GENESIS".to_owned();
        for (idx, entry) in self.entries.iter().enumerate() {
            let expected_seq = u64::try_from(idx + 1).unwrap_or(0);
            if entry.seq != expected_seq || entry.prev_entry_hash != expected_prev {
                return Err(PiiVaultError::WormHistoryUnverifiable(format!(
                    "broken WORM hash chain at seq {}",
                    entry.seq
                )));
            }
            let recomputed = compute_entry_hash(
                entry.seq,
                &entry.prev_entry_hash,
                &entry.act,
                &entry.journal_payload_jcs,
            )?;
            if recomputed != entry.entry_hash {
                return Err(PiiVaultError::WormHistoryUnverifiable(format!(
                    "tampered WORM entry hash at seq {}",
                    entry.seq
                )));
            }
            expected_prev = recomputed;
        }

        if expected_prev != self.head_hash {
            return Err(PiiVaultError::WormHistoryUnverifiable(
                "WORM history head_hash mismatch".to_owned(),
            ));
        }

        let sig_bytes = hex::decode(&self.signature_hex).map_err(|_| {
            PiiVaultError::WormHistoryUnverifiable("invalid signature hex".to_owned())
        })?;
        let sig_arr: [u8; 64] = sig_bytes.try_into().map_err(|_| {
            PiiVaultError::WormHistoryUnverifiable("signature must be 64 bytes".to_owned())
        })?;
        let sig = Signature::from_bytes(&sig_arr);
        let digest = compute_history_sig_digest(
            &self.format_version,
            self.verified_through_utc_ms,
            &self.head_hash,
        );
        verifying_key.verify(&digest, &sig).map_err(|_| {
            PiiVaultError::WormHistoryUnverifiable(
                "WORM history Ed25519 signature invalid".to_owned(),
            )
        })
    }

    /// Appends one committed destruction act idempotently and re-signs the chain head.
    pub fn append_act_and_sign(
        &self,
        act: DestructionActRecord<P>,
        journal_payload_jcs: String,
        verified_through_utc_ms: i64,
        signing_key: &SigningKey,
    ) -> Result<Self, PiiVaultError> {
        self.verify_through_cutoff(self.verified_through_utc_ms, &signing_key.verifying_key())?;
        let mut acts: Vec<(DestructionActRecord<P>, String)> = self
            .entries
            .iter()
            .map(|e| (e.act.clone(), e.journal_payload_jcs.clone()))
            .collect();
        let already = acts.iter().any(|(existing, _)| {
            existing.org_id == act.org_id
                && existing.subject_id == act.subject_id
                && existing.destroyed_slot == act.destroyed_slot
        });
        if !already {
            acts.push((act, journal_payload_jcs));
        }
        let cutoff = self.verified_through_utc_ms.max(verified_through_utc_ms);
        Self::build_signed(cutoff, &acts, signing_key)
    }
}

fn compute_entry_hash<P: PiiVaultProfile>(
    seq: u64,
    prev_hash: &str,
    act: &DestructionActRecord<P>,
    journal_jcs: &str,
) -> Result<String, PiiVaultError> {
    let payload = serde_json::json!({
        "seq": seq,
        "prevEntryHash": prev_hash,
        "act": act,
        "journalPayloadJcs": journal_jcs,
    });
    let jcs = canonicalize_jcs_bytes(&payload)
        .map_err(|e| PiiVaultError::WormHistoryUnverifiable(format!("JCS error: {e}")))?;
    Ok(hex::encode(Sha256::digest(&jcs)))
}

fn compute_history_sig_digest(
    format_version: &str,
    verified_through_utc_ms: i64,
    head_hash: &str,
) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(format_version.as_bytes());
    h.update(b"\n");
    h.update(verified_through_utc_ms.to_le_bytes());
    h.update(b"\n");
    h.update(head_hash.as_bytes());
    h.finalize().into()
}

/// Summary of a pre-traffic post-cutoff destruction act replay pass.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReplayReport {
    /// Total verified acts inspected for `org_id`.
    pub verified_acts_scanned: usize,
    /// Acts that actively remediated resurrected keys/ciphertexts/indexes.
    pub reapplied_count: usize,
    /// Acts that were already satisfied (idempotent no-op).
    pub already_applied_count: usize,
}

/// Fail-closed pre-traffic guard replaying all verified WORM destruction acts for `org_id`.
pub async fn reapply_post_cutoff_destruction_acts<S: PiiVaultStore<P>, P: PiiVaultProfile>(
    store: &S,
    keyring: &dyn ExternalRetentionKeyringPort,
    org_id: &str,
    required_cutoff_utc_ms: i64,
    worm_history: Option<&SignedWormActHistory<P>>,
    verifying_key: &VerifyingKey,
) -> Result<ReplayReport, PiiVaultError> {
    let history = worm_history.ok_or_else(|| {
        PiiVaultError::WormHistoryUnverifiable(
            "missing independently surviving WORM destruction act history; refusing to open traffic"
                .to_owned(),
        )
    })?;
    let committed_acts = store.list_committed_destruction_acts(org_id).await?;
    let db_last_destruction_ms = committed_acts
        .iter()
        .map(|a| a.created_at)
        .max()
        .unwrap_or(0);
    let effective_cutoff_ms = required_cutoff_utc_ms.max(db_last_destruction_ms);
    history.verify_through_cutoff(effective_cutoff_ms, verifying_key)?;

    for db_act in &committed_acts {
        let present = history.entries.iter().any(|e| {
            e.act.org_id == db_act.org_id
                && e.act.subject_id == db_act.subject_id
                && e.act.destroyed_slot == db_act.destroyed_slot
                && e.act.act_number == db_act.act_number
                && e.act.destroyed_key_sha256 == db_act.destroyed_key_sha256
        });
        if !present {
            return Err(PiiVaultError::WormHistoryUnverifiable(format!(
                "committed DB destruction act '{}' ({}, {:?}) is missing from external WORM history",
                db_act.act_number, db_act.subject_id, db_act.destroyed_slot
            )));
        }
    }

    let mut report = ReplayReport {
        verified_acts_scanned: 0,
        reapplied_count: 0,
        already_applied_count: 0,
    };

    for entry in &history.entries {
        if entry.act.org_id != org_id {
            continue;
        }
        report.verified_acts_scanned += 1;

        let keys = match store
            .load_subject_state(org_id, &entry.act.subject_id)
            .await
        {
            Ok((_, keys, _, _)) => keys,
            Err(PiiVaultError::SubjectNotFound(_)) => {
                report.already_applied_count += 1;
                continue;
            }
            Err(err) => return Err(err),
        };
        revoke_subject_keys(keyring, &keys, entry.act.destroyed_slot)?;

        let mutated = store
            .replay_verified_destruction_act(&entry.act, &entry.journal_payload_jcs)
            .await?;
        if mutated {
            report.reapplied_count += 1;
        } else {
            report.already_applied_count += 1;
        }
    }

    Ok(report)
}
