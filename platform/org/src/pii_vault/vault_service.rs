//! Universal [`PiiVaultService`]: subject encryption, authorized audited decryption,
//! hold management, consent withdrawal vs full shredding, and scheduled expiry execution.

use std::sync::Arc;

use ed25519_dalek::VerifyingKey;
use erp_sdk_core::{ActorKind, PrefixedUlid};
use erp_sdk_ports::{
    DocumentRenderPort, ExternalRetentionKeyringPort, FileCustodyPort, SubjectKeySlotRef,
};
use jiff::Timestamp;
use zeroize::Zeroizing;

use crate::pii_vault::blind_index::compute_blind_index_hmac_canonical;
use crate::pii_vault::envelope_crypto::{AadContextParts, PiiEnvelopeCrypto};
use crate::pii_vault::profile::{DestructionEvidenceBuilder, PiiVaultProfile};
use crate::pii_vault::records::{
    BlindIndexRecord, RetentionHoldRecord, SubjectRecord, VaultCipherRecord, VaultKeyRecord,
};
use crate::pii_vault::replay_and_bundle::WormDestructionHistorySink;
use crate::pii_vault::retention::{
    check_full_shred_eligibility_raw, retention_bucket_for_iso_date, utc_date_from_epoch_secs,
};
use crate::pii_vault::store_port::{
    ArchiveReadRequest, CreateSubjectInput, DestructionAuditAttribution, OperationalReadRequest,
    PiiVaultAuthzContext, PiiVaultReadAuditEntry, PiiVaultStore, ScheduledRetentionMandate,
};
use crate::pii_vault::types::{CipherSlot, DestructionSlot, KeySlot, PiiVaultError, VaultStatus};
use crate::pii_vault::vault_orchestrator::{
    CrashBoundary, DestructionOutcome, DestructionRequest, PiiDestructionOrchestrator,
};

/// Prepared, encrypted PII Vault subject bundle ready to be persisted atomically inside one DB TX.
#[derive(Debug, Clone)]
pub struct PreparedSubjectBundle<P: PiiVaultProfile> {
    /// Subject metadata row.
    pub subject: SubjectRecord<P>,
    /// Wrapped DEK rows (`CORE_STATUTORY_DEK` + `OPT_OPERATIONAL_DEK`).
    pub keys: Vec<VaultKeyRecord>,
    /// XChaCha20-Poly1305 AEAD cipher rows (`CORE_PII` + `OPERATIONAL_PII`).
    pub ciphers: Vec<VaultCipherRecord>,
    /// HMAC-SHA256 blind index rows across all active blind-index key versions.
    pub blind_indexes: Vec<BlindIndexRecord<P>>,
}

impl<P: PiiVaultProfile> PreparedSubjectBundle<P> {
    /// Validates, encrypts, wraps both subject slots, and computes blind indexes.
    pub fn encrypt(
        keyring: &dyn ExternalRetentionKeyringPort,
        input: CreateSubjectInput<P>,
    ) -> Result<Self, PiiVaultError> {
        P::validate_core_pii(input.core_pii_json.as_slice())?;
        let domain = P::crypto_domain();
        let deks = PiiEnvelopeCrypto::generate_subject_deks()?;
        let bucket_date = input
            .effective_retain_until
            .as_deref()
            .unwrap_or(&input.creation_date_utc);
        let bucket_id = retention_bucket_for_iso_date(bucket_date)?;

        let org_s = input.org_id.as_str().to_owned();
        let (core_key, core_cipher) = Self::build_slot_key_and_cipher(
            keyring,
            &domain.wrap_aad_prefix,
            &org_s,
            &input.subject_id,
            &bucket_id,
            input.kek_version,
            KeySlot::CoreStatutoryDek,
            &deks.core_zeroizing(),
            input.core_pii_json.as_slice(),
            input.created_at_ms,
        )?;
        let (opt_key, opt_cipher) = Self::build_slot_key_and_cipher(
            keyring,
            &domain.wrap_aad_prefix,
            &org_s,
            &input.subject_id,
            &bucket_id,
            input.kek_version,
            KeySlot::OptOperationalDek,
            &deks.opt_zeroizing(),
            input.operational_pii_json.as_slice(),
            input.created_at_ms,
        )?;

        let subject = SubjectRecord::<P> {
            id: input.subject_id.clone(),
            org_id: org_s.clone(),
            party_id: input.party_id.clone(),
            subject_category: input.subject_category,
            vault_status: VaultStatus::Active,
            max_retention_basis: input.max_retention_basis,
            effective_retain_until: input.effective_retain_until.clone(),
            active_statutory_hold: input.active_statutory_hold,
            litigation_hold: input.litigation_hold,
            pending_destruction_op_id: None,
            pending_destruction_slot: None,
            pending_op_state_json: None,
            consent_revoked_at: None,
            shredded_at: None,
            created_at: input.created_at_ms,
        };
        let keys = vec![core_key, opt_key];
        let ciphers = vec![core_cipher, opt_cipher];

        let mut blind_indexes = Vec::new();
        for (index_key_version, key_bytes) in &input.active_index_keys {
            for (field_kind, raw_val) in &input.blind_index_fields {
                let canonical = P::canonicalize_blind_index(*field_kind, raw_val.as_str())?;
                let label = P::blind_index_sql_label(*field_kind);
                let hmac_hex = compute_blind_index_hmac_canonical(key_bytes, label, &canonical)?;
                blind_indexes.push(BlindIndexRecord::<P> {
                    id: gen_pii_ulid()?,
                    org_id: org_s.clone(),
                    subject_id: input.subject_id.clone(),
                    field_kind: *field_kind,
                    index_key_version: *index_key_version,
                    hmac_sha256_hex: hmac_hex,
                    created_at: input.created_at_ms,
                });
            }
        }

        Ok(Self {
            subject,
            keys,
            ciphers,
            blind_indexes,
        })
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "both AEAD slots bind the same subject and retention coordinates"
    )]
    fn build_slot_key_and_cipher(
        keyring: &dyn ExternalRetentionKeyringPort,
        wrap_aad_prefix: &str,
        org_id: &str,
        subject_id: &str,
        bucket_id: &str,
        kek_version: u32,
        key_slot: KeySlot,
        dek: &[u8; 32],
        plaintext: &[u8],
        now_ms: i64,
    ) -> Result<(VaultKeyRecord, VaultCipherRecord), PiiVaultError> {
        let key_id = gen_pii_ulid()?;
        let slot_ref = SubjectKeySlotRef::new(org_id, bucket_id, subject_id, key_slot.as_sql());
        let wrapped = PiiEnvelopeCrypto::wrap_dek_external_with_prefix(
            keyring,
            &slot_ref,
            dek,
            wrap_aad_prefix,
        )?;
        let (nonce, aad, ct) = PiiEnvelopeCrypto::encrypt_payload(
            dek,
            &AadContextParts {
                org_id,
                subject_id,
                key_id: &key_id,
                schema_version: 1,
            },
            plaintext,
        )?;
        let key = VaultKeyRecord {
            id: key_id.clone(),
            org_id: org_id.to_owned(),
            subject_id: subject_id.to_owned(),
            key_slot,
            kek_version,
            retention_bucket_id: bucket_id.to_owned(),
            wrapped_dek_blob: Some(wrapped),
            dek_sha256_hex: PiiEnvelopeCrypto::dek_sha256_hex(dek),
            active: true,
            created_at: now_ms,
            destroyed_at: None,
        };
        let cipher = VaultCipherRecord {
            id: gen_pii_ulid()?,
            org_id: org_id.to_owned(),
            subject_id: subject_id.to_owned(),
            key_id,
            key_slot,
            cipher_slot: key_slot.cipher_slot(),
            schema_version: 1,
            nonce_24b: Some(nonce.to_vec()),
            aad_context: aad,
            ciphertext_blob: Some(ct),
            updated_at: now_ms,
        };
        Ok((key, cipher))
    }
}

/// High-level PII Vault domain service coordinating crypto, authorization, audit, and custody.
pub struct PiiVaultService<S: PiiVaultStore<P>, P: PiiVaultProfile> {
    store: Arc<S>,
    keyring: Arc<dyn ExternalRetentionKeyringPort>,
    renderer: Arc<dyn DocumentRenderPort>,
    custody: Arc<dyn FileCustodyPort>,
    evidence_builder: Arc<dyn DestructionEvidenceBuilder<P>>,
    worm_sink: Option<Arc<dyn WormDestructionHistorySink<P>>>,
}

impl<S: PiiVaultStore<P>, P: PiiVaultProfile> PiiVaultService<S, P> {
    /// Constructs a [`PiiVaultService`].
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

    /// Validates, encrypts, wraps DEKs, and builds blind indexes without yet committing.
    pub fn prepare_subject_bundle(
        &self,
        input: CreateSubjectInput<P>,
    ) -> Result<PreparedSubjectBundle<P>, PiiVaultError> {
        PreparedSubjectBundle::encrypt(self.keyring.as_ref(), input)
    }

    /// Creates a new subject atomically in storage.
    pub async fn create_subject(
        &self,
        input: CreateSubjectInput<P>,
    ) -> Result<SubjectRecord<P>, PiiVaultError> {
        let bundle = self.prepare_subject_bundle(input)?;
        self.store
            .insert_subject_bundle(
                &bundle.subject,
                &bundle.keys,
                &bundle.ciphers,
                &bundle.blind_indexes,
            )
            .await?;
        Ok(bundle.subject)
    }

    /// Reads ordinary subject PII (`pii.subject.read`).
    pub async fn read_subject_pii(
        &self,
        authz: &PiiVaultAuthzContext,
        req: &OperationalReadRequest,
    ) -> Result<Zeroizing<Vec<u8>>, PiiVaultError> {
        if !authz.can_read_subject {
            return Err(PiiVaultError::Forbidden(
                "missing pii.subject.read ability".to_owned(),
            ));
        }
        let (subject, keys, ciphers, _holds) = self
            .store
            .load_subject_state(authz.org_id.as_str(), &req.subject_id)
            .await?;
        if subject.vault_status == VaultStatus::RestrictedLegalHold {
            return Err(PiiVaultError::Forbidden(
                "subject is under RESTRICTED_LEGAL_HOLD; ordinary pii.subject.read and AI access are denied"
                    .to_owned(),
            ));
        }
        if subject.vault_status == VaultStatus::CryptoShredded {
            return Err(PiiVaultError::AlreadyShredded(format!(
                "subject {} is CRYPTO_SHREDDED",
                subject.id
            )));
        }
        check_pending_read_fence(&subject, req.cipher_slot)?;

        self.store
            .record_read_audit_durable(&PiiVaultReadAuditEntry {
                org_id: authz.org_id.as_str().to_owned(),
                actor_id: authz.actor_id.clone(),
                subject_id: subject.id.clone(),
                cipher_slot: req.cipher_slot,
                ability_key: "pii.subject.read".to_owned(),
                statutory_purpose: None,
                correlation_id: req.correlation_id.clone(),
                recorded_at_ms: authz.now_epoch_secs.saturating_mul(1000),
            })
            .await?;

        self.decrypt_slot_bytes(&subject, &keys, &ciphers, req.cipher_slot)
    }

    /// Reads statutory archive `CORE_PII` of a `RESTRICTED_LEGAL_HOLD` subject.
    pub async fn read_statutory_archive_pii(
        &self,
        authz: &PiiVaultAuthzContext,
        req: &ArchiveReadRequest<P>,
    ) -> Result<Zeroizing<Vec<u8>>, PiiVaultError> {
        if authz.actor_kind == ActorKind::Ai {
            return Err(PiiVaultError::AiExecutionForbidden(
                "AI actors are strictly denied access to RESTRICTED_LEGAL_HOLD statutory archives"
                    .to_owned(),
            ));
        }
        if !authz.can_read_statutory_archive {
            return Err(PiiVaultError::Forbidden(
                "missing pii.statutory_archive.read ability".to_owned(),
            ));
        }
        authz.verify_human_mfa("pii.statutory_archive.read")?;

        let (subject, keys, ciphers, _holds) = self
            .store
            .load_subject_state(authz.org_id.as_str(), &req.subject_id)
            .await?;
        if subject.vault_status == VaultStatus::CryptoShredded {
            return Err(PiiVaultError::AlreadyShredded(format!(
                "subject {} is CRYPTO_SHREDDED",
                subject.id
            )));
        }
        check_pending_read_fence(&subject, CipherSlot::CorePii)?;

        self.store
            .record_read_audit_durable(&PiiVaultReadAuditEntry {
                org_id: authz.org_id.as_str().to_owned(),
                actor_id: authz.actor_id.clone(),
                subject_id: subject.id.clone(),
                cipher_slot: CipherSlot::CorePii,
                ability_key: "pii.statutory_archive.read".to_owned(),
                statutory_purpose: Some(format!("{:?}", req.statutory_purpose)),
                correlation_id: req.correlation_id.clone(),
                recorded_at_ms: authz.now_epoch_secs.saturating_mul(1000),
            })
            .await?;

        self.decrypt_slot_bytes(&subject, &keys, &ciphers, CipherSlot::CorePii)
    }

    /// Registers an event-driven retention hold under the subject lock.
    pub async fn register_hold(
        &self,
        hold: &RetentionHoldRecord<P>,
    ) -> Result<SubjectRecord<P>, PiiVaultError> {
        self.store.register_retention_hold(hold).await
    }

    /// Releases an open hold under the subject lock (human + MFA only).
    pub async fn release_hold(
        &self,
        authz: &PiiVaultAuthzContext,
        subject_id: &str,
        hold_id: &str,
    ) -> Result<SubjectRecord<P>, PiiVaultError> {
        if authz.actor_kind == ActorKind::Ai {
            return Err(PiiVaultError::AiExecutionForbidden(
                "AI actors are forbidden from releasing PII retention holds".to_owned(),
            ));
        }
        if authz.actor_kind != ActorKind::Human {
            return Err(PiiVaultError::Forbidden(
                "releasing a PII retention hold requires an authenticated human actor".to_owned(),
            ));
        }
        authz.verify_human_mfa("pii.retention_hold.release")?;

        let release_year = Timestamp::from_second(authz.now_epoch_secs)
            .map_err(|e| PiiVaultError::InvalidIdentifier(format!("invalid release epoch: {e}")))?
            .to_zoned(jiff::tz::TimeZone::UTC)
            .year();
        let released_at_ms = authz.now_epoch_secs.saturating_mul(1000);

        self.store
            .release_retention_hold(
                authz.org_id.as_str(),
                subject_id,
                hold_id,
                &authz.actor_id,
                release_year,
                released_at_ms,
            )
            .await
    }

    /// Consent withdrawal: destroys operational slot under hold, or all keys when expired.
    pub async fn withdraw_consent(
        &self,
        authz: &PiiVaultAuthzContext,
        subject_id: &str,
        signers: Vec<P::Signer>,
        correlation_id: &str,
        crash_at: Option<CrashBoundary>,
    ) -> Result<DestructionOutcome<P>, PiiVaultError> {
        authz.verify_shred_actor_and_mfa()?;
        let today_utc = utc_date_from_epoch_secs(authz.now_epoch_secs);
        let (subj, _, _, holds) = self
            .store
            .load_subject_state(authz.org_id.as_str(), subject_id)
            .await?;
        let open_holds = holds.iter().filter(|h| h.released_at.is_none()).count();
        let target_slot = match check_full_shred_eligibility_raw(
            &subj.id,
            subj.active_statutory_hold,
            subj.litigation_hold,
            subj.effective_retain_until.as_deref(),
            open_holds,
            &today_utc,
        ) {
            Ok(()) => DestructionSlot::AllSubjectKeys,
            Err(PiiVaultError::LegalHoldLocked(_)) => DestructionSlot::OptOperationalDek,
            Err(other) => return Err(other),
        };
        let attribution = DestructionAuditAttribution::human(&authz.actor_id);
        self.orchestrator()
            .execute(DestructionRequest {
                authz: authz.clone(),
                subject_id: subject_id.to_owned(),
                target_slot,
                reason_code: P::consent_revoked_reason(),
                signers,
                correlation_id: correlation_id.to_owned(),
                audit_attribution: attribution,
                crash_at,
            })
            .await
    }

    /// Explicit full crypto-shredding (`ALL_SUBJECT_KEYS`).
    pub async fn shred_subject_all_keys(
        &self,
        authz: &PiiVaultAuthzContext,
        subject_id: &str,
        reason_code: P::DestructionReasonCode,
        signers: Vec<P::Signer>,
        correlation_id: &str,
        crash_at: Option<CrashBoundary>,
    ) -> Result<DestructionOutcome<P>, PiiVaultError> {
        authz.verify_shred_actor_and_mfa()?;
        let attribution = DestructionAuditAttribution::human(&authz.actor_id);
        self.orchestrator()
            .execute(DestructionRequest {
                authz: authz.clone(),
                subject_id: subject_id.to_owned(),
                target_slot: DestructionSlot::AllSubjectKeys,
                reason_code,
                signers,
                correlation_id: correlation_id.to_owned(),
                audit_attribution: attribution,
                crash_at,
            })
            .await
    }

    /// Scheduled retention-expiry crypto-shredding authorized by an officer-signed mandate.
    #[allow(clippy::too_many_arguments)]
    pub async fn shred_expired_subject_by_schedule(
        &self,
        mandate: &ScheduledRetentionMandate,
        officer_verifying_key: &VerifyingKey,
        subject_id: &str,
        signers: Vec<P::Signer>,
        correlation_id: &str,
        now_epoch_secs: i64,
    ) -> Result<DestructionOutcome<P>, PiiVaultError> {
        let domain = P::crypto_domain();
        mandate.verify_with_schema(
            &domain.retention_mandate_schema,
            &mandate.org_id,
            officer_verifying_key,
            now_epoch_secs,
        )?;
        let service_actor_id = "svc_retention_scheduler";
        let service_ctx = PiiVaultAuthzContext {
            org_id: mandate.org_id.clone(),
            actor_id: service_actor_id.to_owned(),
            actor_kind: ActorKind::Service,
            can_read_subject: false,
            can_read_statutory_archive: false,
            can_shred_subject: true,
            human_proof: None,
            now_epoch_secs,
        };
        let attribution = DestructionAuditAttribution::scheduled_service(
            service_actor_id,
            mandate.authorized_by_officer_id.as_str(),
        );
        self.orchestrator()
            .execute(DestructionRequest {
                authz: service_ctx,
                subject_id: subject_id.to_owned(),
                target_slot: DestructionSlot::AllSubjectKeys,
                reason_code: P::retention_expired_reason(),
                signers,
                correlation_id: correlation_id.to_owned(),
                audit_attribution: attribution,
                crash_at: None,
            })
            .await
    }

    fn orchestrator(&self) -> PiiDestructionOrchestrator<S, P> {
        let orch = PiiDestructionOrchestrator::new(
            Arc::clone(&self.store),
            Arc::clone(&self.keyring),
            Arc::clone(&self.renderer),
            Arc::clone(&self.custody),
            Arc::clone(&self.evidence_builder),
        );
        match self.worm_sink {
            Some(ref sink) => orch.with_worm_sink(Arc::clone(sink)),
            None => orch,
        }
    }

    fn decrypt_slot_bytes(
        &self,
        subject: &SubjectRecord<P>,
        keys: &[VaultKeyRecord],
        ciphers: &[VaultCipherRecord],
        cipher_slot: CipherSlot,
    ) -> Result<Zeroizing<Vec<u8>>, PiiVaultError> {
        let domain = P::crypto_domain();
        let req_key_slot = cipher_slot.required_key_slot();
        let key = keys
            .iter()
            .find(|k| k.key_slot == req_key_slot)
            .ok_or_else(|| PiiVaultError::AlreadyShredded("subject key slot missing".to_owned()))?;
        if !key.active {
            return Err(PiiVaultError::AlreadyShredded(format!(
                "key slot {} is DESTROYED",
                req_key_slot.as_sql()
            )));
        }
        let wrapped = key
            .wrapped_dek_blob
            .as_deref()
            .ok_or_else(|| PiiVaultError::AlreadyShredded("wrapped_dek_blob is NULL".to_owned()))?;
        let cipher = ciphers
            .iter()
            .find(|c| c.cipher_slot == cipher_slot)
            .ok_or_else(|| PiiVaultError::AlreadyShredded("cipher slot missing".to_owned()))?;
        let (Some(nonce), Some(ct)) = (
            cipher.nonce_24b.as_deref(),
            cipher.ciphertext_blob.as_deref(),
        ) else {
            return Err(PiiVaultError::AlreadyShredded(
                "ciphertext_blob / nonce_24b is NULL".to_owned(),
            ));
        };

        let slot_ref = SubjectKeySlotRef::new(
            &subject.org_id,
            &key.retention_bucket_id,
            &subject.id,
            key.key_slot.as_sql(),
        );
        let dek = PiiEnvelopeCrypto::unwrap_dek_external_with_prefix(
            self.keyring.as_ref(),
            &slot_ref,
            wrapped,
            &domain.wrap_aad_prefix,
        )?;
        let aad = AadContextParts {
            org_id: &subject.org_id,
            subject_id: &subject.id,
            key_id: &key.id,
            schema_version: cipher.schema_version,
        };
        PiiEnvelopeCrypto::decrypt_payload(&dek, &aad, nonce, ct)
    }
}

fn check_pending_read_fence<P: PiiVaultProfile>(
    subject: &SubjectRecord<P>,
    cipher_slot: CipherSlot,
) -> Result<(), PiiVaultError> {
    if let (Some(op_id), Some(pending_slot)) = (
        subject.pending_destruction_op_id.as_deref(),
        subject.pending_destruction_slot,
    ) {
        let fenced = match pending_slot {
            DestructionSlot::AllSubjectKeys => true,
            DestructionSlot::OptOperationalDek => cipher_slot == CipherSlot::OperationalPii,
        };
        if fenced {
            return Err(PiiVaultError::DestructionPendingFence(op_id.to_owned()));
        }
    }
    Ok(())
}

fn gen_pii_ulid() -> Result<String, PiiVaultError> {
    PrefixedUlid::generate("pii")
        .map(|u| u.to_string())
        .map_err(|e| PiiVaultError::Storage(e.to_string()))
}
