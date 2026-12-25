//! S05 / Y4: Durable single-issuer license issuance receipt recovery across all three crash
//! boundaries (before commit, after commit before response, after delivery before activation),
//! idempotency conflict without expiry extension, single-issuer pinning, revocation blocking
//! delivery/activation while preserving history, and S04 snapshot receipt linkage.

#![forbid(unsafe_code)]

use std::sync::atomic::{AtomicBool, Ordering};

use axioma_core::ProblemDetails;
use axioma_licensing::{
    AxlicIssueParams, AxlicIssuerService, BeginIssuanceDecision, CommitIssuedFields, FundingMode,
    InMemoryIssuanceJournal, InstanceContour, IssuanceJournalStore, IssuanceReceipt,
    IssuanceRequest, IssuanceStatus, LeaseMode, PlaneCQuotasV1, TarifflerSignedSnapshotV1,
    TarifflerSnapshotPayloadV1, TarifflerSnapshotProfile, TksSubmissionProvider, TrustedKeyRing,
};
use ed25519_dalek::SigningKey;

const ISSUER_KEY_ID: &str = "issuer-s05-primary";
const SECOND_ISSUER_KEY_ID: &str = "issuer-s05-secondary";
const TRF_KEY_ID: &str = "trf-s05-key-1";
const ISSUER_SEED: [u8; 32] = [0x41u8; 32];
const SECOND_ISSUER_SEED: [u8; 32] = [0x42u8; 32];
const TRF_SEED: [u8; 32] = [0x43u8; 32];

fn make_issuer(key_id: &str, seed: [u8; 32]) -> (AxlicIssuerService, SigningKey) {
    let trf_sk = SigningKey::from_bytes(&TRF_SEED);
    let mut trf_ring = TrustedKeyRing::empty();
    trf_ring.insert(TRF_KEY_ID, trf_sk.verifying_key());
    let issuer = AxlicIssuerService::new(key_id, SigningKey::from_bytes(&seed), trf_ring);
    (issuer, trf_sk)
}

fn make_snapshot(
    trf_sk: &SigningKey,
    revision_id: &str,
    policy_epoch: i64,
    seats: u32,
) -> Result<TarifflerSignedSnapshotV1, ProblemDetails> {
    let payload = TarifflerSnapshotPayloadV1 {
        schema: "entitlement.snapshot.v1".to_owned(),
        product_code: Some("aifina".to_owned()),
        edition: Some("standard".to_owned()),
        account_id: "01JEC9Q7K1M4N8P2R6S9T3V5WX".to_owned(),
        assignment_revision_id: revision_id.to_owned(),
        policy_epoch,
        funding_mode: FundingMode::Direct,
        active_slots: ["app:accounting".to_owned()].into_iter().collect(),
        slot_paid_through: None,
        airgap_local_ai_ed25519_pub: None,
        quotas: PlaneCQuotasV1 {
            max_active_orgs: Some(2),
            max_concurrent_seats: Some(seats),
            max_active_venues: None,
            max_storage_bytes: "107374182400".to_owned(),
            monthly_ai_credits_minor: "5".to_owned(),
            extra_quotas: Default::default(),
        },
        scope_key: Some("venue:ven_01JEC9M4R8W2X7K5N3P6Q1V8YZ".to_owned()),
        scope_attrs: None,
    };
    AxlicIssuerService::sign_tariffler_snapshot(TRF_KEY_ID, trf_sk, payload)
}

fn base_params(expires_at: &str) -> AxlicIssueParams {
    AxlicIssueParams {
        product_code: Some("aifina".to_owned()),
        edition: Some("standard".to_owned()),
        envelope_id: "ext_01JEC9P0A4B8C2D6E1F5G9H3JN".to_owned(),
        previous_envelope_seq: 0,
        issued_at: "2026-12-25T08:00:00Z".to_owned(),
        contour: InstanceContour::CorpHolding,
        instance_id: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WX".to_owned()),
        lease_mode: LeaseMode::MonthlyCloudSlice,
        expires_at: Some(expires_at.to_owned()),
        paid_through_period: Some("2027-12".to_owned()),
        grace_days: 14,
        warn_before_days: 14,
        monotonic_clock_anchor_epoch_sec: 1_798_185_600,
        hw_binding: None,
        hub_identity_pub_key: None,
        online_lease_until: None,
        activation_hold_until: None,
        rebind_lineage_parent: None,
        channels: vec![],
        updates_until: "2027-12-03T23:59:59Z".to_owned(),
        law_watch_deltas_enabled: false,
        tks_submission_provider: TksSubmissionProvider::OfflineXmlPdf417Only,
        tks_submission_orgs_quota: 0,
    }
}

fn base_request(op_key: &str) -> IssuanceRequest {
    IssuanceRequest {
        scope: "space:s05-tenant-1".to_owned(),
        issue_kind: "axlic_license".to_owned(),
        operation_key: op_key.to_owned(),
        recipient_id: "inst_01JEC9Q7K1M4N8P2R6S9T3V5WX".to_owned(),
        requested_at: "2026-12-25T08:00:00Z".to_owned(),
    }
}

struct FailOnceCommitStore {
    inner: InMemoryIssuanceJournal,
    fail_next_commit: AtomicBool,
}

impl FailOnceCommitStore {
    fn new(fail_next_commit: bool) -> Self {
        Self {
            inner: InMemoryIssuanceJournal::new(),
            fail_next_commit: AtomicBool::new(fail_next_commit),
        }
    }
}

impl IssuanceJournalStore for FailOnceCommitStore {
    fn begin_or_lookup(
        &self,
        preparing: IssuanceReceipt,
    ) -> Result<BeginIssuanceDecision, ProblemDetails> {
        self.inner.begin_or_lookup(preparing)
    }

    fn commit_issued(
        &self,
        scope: &str,
        operation_key: &str,
        request_fingerprint_sha256: &str,
        issuer_key_id: &str,
        issued: CommitIssuedFields,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        if self.fail_next_commit.swap(false, Ordering::SeqCst) {
            return Err(ProblemDetails::from_code(
                "axioma.storage.unavailable",
                "simulated crash before issuance commit",
            ));
        }
        self.inner.commit_issued(
            scope,
            operation_key,
            request_fingerprint_sha256,
            issuer_key_id,
            issued,
        )
    }

    fn mark_delivered(
        &self,
        scope: &str,
        operation_key: &str,
        delivered_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        self.inner
            .mark_delivered(scope, operation_key, delivered_at)
    }

    fn confirm_activation(
        &self,
        scope: &str,
        operation_key: &str,
        activation_receipt_id: &str,
        activated_at: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        self.inner
            .confirm_activation(scope, operation_key, activation_receipt_id, activated_at)
    }

    fn revoke(
        &self,
        scope: &str,
        operation_key: &str,
        revoked_at: &str,
        reason: &str,
    ) -> Result<IssuanceReceipt, ProblemDetails> {
        self.inner.revoke(scope, operation_key, revoked_at, reason)
    }

    fn get(
        &self,
        scope: &str,
        operation_key: &str,
    ) -> Result<Option<IssuanceReceipt>, ProblemDetails> {
        self.inner.get(scope, operation_key)
    }

    fn list_by_scope(&self, scope: &str) -> Result<Vec<IssuanceReceipt>, ProblemDetails> {
        self.inner.list_by_scope(scope)
    }
}

#[test]
fn y4_recovers_across_all_three_crash_points_with_single_committed_receipt() -> Result<(), String> {
    let (issuer, trf_sk) = make_issuer(ISSUER_KEY_ID, ISSUER_SEED);
    let snapshot_b = make_snapshot(&trf_sk, "trf_rev_01JEC9R2T5V8W1X4Y7Z0A3B6C9", 7, 1)
        .map_err(|e| format!("snapshot failed: {e:?}"))?;
    let params = base_params("2027-12-01T00:00:00Z");
    let request = base_request("op-y4-main");

    // Crash Point 1: interrupted BEFORE commit -> journal stays Preparing ("Подготавливаем").
    let store_p1 = FailOnceCommitStore::new(true);
    let err = issuer
        .issue_with_journal(&store_p1, &request, &snapshot_b, &params)
        .err()
        .ok_or_else(|| "expected simulated crash before commit".to_owned())?;
    assert_eq!(err.code, "axioma.storage.unavailable");

    let prep = store_p1
        .get(&request.scope, &request.operation_key)
        .map_err(|e| format!("{e:?}"))?
        .ok_or_else(|| "expected Preparing record in journal".to_owned())?;
    assert_eq!(prep.status, IssuanceStatus::Preparing);
    assert_eq!(prep.display_label(), "Подготавливаем");
    assert!(!prep.can_open());
    assert!(prep.envelope_sha256.is_none());
    assert!(prep.signed_envelope_jcs.is_none());

    // Cannot deliver before commit.
    let deliver_err = AxlicIssuerService::deliver_from_journal(
        &store_p1,
        &request.scope,
        &request.operation_key,
        "2026-12-25T08:01:00Z",
    )
    .err()
    .ok_or_else(|| "uncommitted issuance must not be deliverable".to_owned())?;
    assert_eq!(deliver_err.code, "axioma.license.issuance_not_committed");

    // Restart from persisted journal JSON and recover Crash Point 1 -> commits single Issued record.
    let persisted_after_p1 = store_p1.inner.export_json().map_err(|e| format!("{e:?}"))?;
    let journal_after_p1 =
        InMemoryIssuanceJournal::import_json(&persisted_after_p1).map_err(|e| format!("{e:?}"))?;
    let (restarted_issuer_1, _) = make_issuer(ISSUER_KEY_ID, ISSUER_SEED);
    let committed = restarted_issuer_1
        .issue_with_journal(&journal_after_p1, &request, &snapshot_b, &params)
        .map_err(|e| format!("recovery commit failed: {e:?}"))?;
    assert!(!committed.replayed);
    assert_eq!(committed.receipt.status, IssuanceStatus::Issued);
    assert_eq!(committed.receipt.display_label(), "Выдано");
    assert!(!committed.receipt.can_open());
    let issued_env_sha = committed
        .receipt
        .envelope_sha256
        .clone()
        .ok_or_else(|| "missing envelope_sha256".to_owned())?;
    assert_ne!(
        committed.receipt.tariffler_snapshot_sha256, issued_env_sha,
        "S04 snapshot receipt and S05 license receipt must be distinct digests"
    );
    assert_eq!(committed.receipt.envelope_seq, Some(1));
    assert_eq!(
        journal_after_p1
            .list_by_scope(&request.scope)
            .map_err(|e| format!("{e:?}"))?
            .len(),
        1
    );

    // Crash Point 2: response lost AFTER commit -> restart and replay returns exact same receipt.
    let persisted_after_p2 = journal_after_p1
        .export_json()
        .map_err(|e| format!("{e:?}"))?;
    let journal_after_p2 =
        InMemoryIssuanceJournal::import_json(&persisted_after_p2).map_err(|e| format!("{e:?}"))?;
    let (restarted_issuer_2, _) = make_issuer(ISSUER_KEY_ID, ISSUER_SEED);
    let replayed_p2 = restarted_issuer_2
        .issue_with_journal(&journal_after_p2, &request, &snapshot_b, &params)
        .map_err(|e| format!("post-commit replay failed: {e:?}"))?;
    assert!(replayed_p2.replayed);
    assert_eq!(replayed_p2.receipt.status, IssuanceStatus::Issued);
    assert_eq!(
        replayed_p2.receipt.envelope_sha256,
        Some(issued_env_sha.clone())
    );
    assert_eq!(replayed_p2.receipt.envelope_seq, Some(1));
    assert_eq!(
        replayed_p2.receipt.expires_at.as_deref(),
        Some("2027-12-01T00:00:00Z")
    );
    assert!(replayed_p2.verified_envelope.is_some());

    // Deliver separately -> Delivered is still "Выдано" and NOT "Можно открыть".
    let delivered = AxlicIssuerService::deliver_from_journal(
        &journal_after_p2,
        &request.scope,
        &request.operation_key,
        "2026-12-25T08:02:00Z",
    )
    .map_err(|e| format!("delivery failed: {e:?}"))?;
    assert_eq!(delivered.status, IssuanceStatus::Delivered);
    assert_eq!(delivered.display_label(), "Выдано");
    assert!(!delivered.can_open());

    // Activation must NOT succeed before delivery (checked below on separate record).
    // Crash Point 3: interrupted AFTER delivery, BEFORE activation -> restart, redeliver idempotently,
    // then confirm installation separately.
    let persisted_after_p3 = journal_after_p2
        .export_json()
        .map_err(|e| format!("{e:?}"))?;
    let journal_after_p3 =
        InMemoryIssuanceJournal::import_json(&persisted_after_p3).map_err(|e| format!("{e:?}"))?;
    let redelivered = AxlicIssuerService::deliver_from_journal(
        &journal_after_p3,
        &request.scope,
        &request.operation_key,
        "2026-12-25T08:09:00Z",
    )
    .map_err(|e| format!("redelivery failed: {e:?}"))?;
    assert_eq!(
        redelivered.delivered_at.as_deref(),
        Some("2026-12-25T08:02:00Z")
    );
    assert_eq!(redelivered.envelope_sha256, Some(issued_env_sha.clone()));

    let activated = AxlicIssuerService::confirm_activation(
        &journal_after_p3,
        &request.scope,
        &request.operation_key,
        "act_01JEC9Z9A1B2C3D4E5F6G7H8J9",
        "2026-12-25T08:03:00Z",
    )
    .map_err(|e| format!("activation failed: {e:?}"))?;
    assert_eq!(activated.status, IssuanceStatus::Activated);
    assert_eq!(activated.display_label(), "Можно открыть");
    assert!(activated.can_open());
    assert_eq!(
        activated.activation_receipt_id.as_deref(),
        Some("act_01JEC9Z9A1B2C3D4E5F6G7H8J9")
    );

    // Same activation receipt is idempotent; different receipt conflicts.
    let act_replay = AxlicIssuerService::confirm_activation(
        &journal_after_p3,
        &request.scope,
        &request.operation_key,
        "act_01JEC9Z9A1B2C3D4E5F6G7H8J9",
        "2026-12-25T08:10:00Z",
    )
    .map_err(|e| format!("{e:?}"))?;
    assert_eq!(
        act_replay.activated_at.as_deref(),
        Some("2026-12-25T08:03:00Z")
    );

    let act_conflict = AxlicIssuerService::confirm_activation(
        &journal_after_p3,
        &request.scope,
        &request.operation_key,
        "act_01JEC9Z9OTHERRECEIPT000000",
        "2026-12-25T08:11:00Z",
    )
    .err()
    .ok_or_else(|| "expected conflict for different activation receipt".to_owned())?;
    assert_eq!(act_conflict.code, "axioma.license.issuance_conflict");

    // Journal still contains strictly ONE record for the entire lifecycle.
    assert_eq!(
        journal_after_p3
            .list_by_scope(&request.scope)
            .map_err(|e| format!("{e:?}"))?
            .len(),
        1
    );
    Ok(())
}

#[test]
fn y4_conflict_preserves_expiry_pins_single_issuer_and_revocation_blocks_delivery()
-> Result<(), String> {
    let (issuer, trf_sk) = make_issuer(ISSUER_KEY_ID, ISSUER_SEED);
    let (second_issuer, _) = make_issuer(SECOND_ISSUER_KEY_ID, SECOND_ISSUER_SEED);
    let snapshot_b = make_snapshot(&trf_sk, "trf_rev_01JEC9R2T5V8W1X4Y7Z0A3B6C9", 7, 1)
        .map_err(|e| format!("{e:?}"))?;
    let snapshot_a = make_snapshot(&trf_sk, "trf_rev_01JEC9R2T5V8W1X4Y7Z0A3B6C8", 6, 2)
        .map_err(|e| format!("{e:?}"))?;

    let journal = InMemoryIssuanceJournal::new();
    let request = base_request("op-y4-conflict");
    let params = base_params("2027-12-01T00:00:00Z");

    let first = issuer
        .issue_with_journal(&journal, &request, &snapshot_b, &params)
        .map_err(|e| format!("{e:?}"))?;
    assert_eq!(first.receipt.status, IssuanceStatus::Issued);
    let original_sha = first.receipt.envelope_sha256.clone();

    // Activation before delivery must fail closed.
    let early_act = AxlicIssuerService::confirm_activation(
        &journal,
        &request.scope,
        &request.operation_key,
        "act_01JEC9EARLY000000000000000",
        "2026-12-25T08:01:00Z",
    )
    .err()
    .ok_or_else(|| "expected rejection when activating before delivery".to_owned())?;
    assert_eq!(early_act.code, "axioma.license.issuance_not_delivered");

    // Mutated body (trying to extend expiry) under same key -> 409 conflict, expiry unchanged.
    let extended_params = base_params("2028-12-01T00:00:00Z");
    let conflict_ext = issuer
        .issue_with_journal(&journal, &request, &snapshot_b, &extended_params)
        .err()
        .ok_or_else(|| "expected conflict on expiry extension attempt".to_owned())?;
    assert_eq!(conflict_ext.code, "axioma.license.issuance_conflict");

    // Mutated snapshot (old edition A with 2 seats) under same key -> conflict.
    let conflict_snap = issuer
        .issue_with_journal(&journal, &request, &snapshot_a, &params)
        .err()
        .ok_or_else(|| "expected conflict on changed snapshot basis".to_owned())?;
    assert_eq!(conflict_snap.code, "axioma.license.issuance_conflict");

    // Second issuer attempting to take over the same key -> conflict.
    let conflict_issuer = second_issuer
        .issue_with_journal(&journal, &request, &snapshot_b, &params)
        .err()
        .ok_or_else(|| "expected conflict on second issuer takeover attempt".to_owned())?;
    assert_eq!(conflict_issuer.code, "axioma.license.issuance_conflict");

    // Verify original record and expiry are completely intact.
    let stored = journal
        .get(&request.scope, &request.operation_key)
        .map_err(|e| format!("{e:?}"))?
        .ok_or_else(|| "missing record".to_owned())?;
    assert_eq!(stored.expires_at.as_deref(), Some("2027-12-01T00:00:00Z"));
    assert_eq!(stored.envelope_sha256, original_sha);

    // Revoke after issuance, BEFORE delivery -> delivery, activation, and replay all fail closed.
    let revoked = AxlicIssuerService::revoke_issuance(
        &journal,
        &request.scope,
        &request.operation_key,
        "2026-12-25T08:04:00Z",
        "basis_revoked",
    )
    .map_err(|e| format!("{e:?}"))?;
    assert_eq!(revoked.status, IssuanceStatus::Revoked);
    assert_eq!(revoked.display_label(), "Отозвано");
    assert!(!revoked.can_open());
    // History is retained verbatim.
    assert_eq!(revoked.envelope_sha256, original_sha);
    assert_eq!(
        revoked.tariffler_snapshot_sha256,
        first.receipt.tariffler_snapshot_sha256
    );

    let deliver_revoked = AxlicIssuerService::deliver_from_journal(
        &journal,
        &request.scope,
        &request.operation_key,
        "2026-12-25T08:05:00Z",
    )
    .err()
    .ok_or_else(|| "revoked issuance must not be delivered".to_owned())?;
    assert_eq!(deliver_revoked.code, "axioma.license.issuance_revoked");

    let activate_revoked = AxlicIssuerService::confirm_activation(
        &journal,
        &request.scope,
        &request.operation_key,
        "act_01JEC9REVOKED0000000000000",
        "2026-12-25T08:06:00Z",
    )
    .err()
    .ok_or_else(|| "revoked issuance must not be activated".to_owned())?;
    assert_eq!(activate_revoked.code, "axioma.license.issuance_revoked");

    let replay_revoked = issuer
        .issue_with_journal(&journal, &request, &snapshot_b, &params)
        .err()
        .ok_or_else(|| "revoked issuance must not replay as active".to_owned())?;
    assert_eq!(replay_revoked.code, "axioma.license.issuance_revoked");

    Ok(())
}

#[test]
fn s04_live_pg19_uuid_revision_gap_fails_closed_under_strict_schema() -> Result<(), String> {
    let raw_uuid_env = serde_json::json!({
        "algorithm": "Ed25519",
        "canonical_json": "{}",
        "canonicalization": "rfc8785-jcs",
        "key_id": "trf-s04-y1",
        "merkle_proofs": {},
        "merkle_root": "0000000000000000000000000000000000000000000000000000000000000000",
        "payload": {
            "active_slots": ["app:accounting"],
            "assignment_revision_id": "7e2abb7c-6ff7-44e7-bea6-9457da78833e",
            "expires_at": "2027-12-01T00:00:00.000000Z",
            "features": {},
            "funding_mode": "direct",
            "issued_at": "2026-12-25T07:58:46.235249Z",
            "policy_content_sha256": "0000000000000000000000000000000000000000000000000000000000000000",
            "policy_epoch": 7,
            "quotas": {
                "max_concurrent_seats": 1,
                "max_storage_bytes": "107374182400",
                "monthly_ai_credits_minor": "5"
            },
            "schema": "entitlement.snapshot.v1",
            "space_id": "50400000-0000-4000-8000-000000000001",
            "subject": {
                "external_id": "01JEC9Q7K1M4N8P2R6S9T3V5WX",
                "namespace": "org",
                "type": "account"
            }
        },
        "policy_content_sha256": "0000000000000000000000000000000000000000000000000000000000000000",
        "schema": "entitlement.snapshot.v1",
        "signature": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
    })
    .to_string();

    let snap_b_raw = match std::env::var("S04_PROOF_IN") {
        Ok(path) if !path.is_empty() => {
            let raw = std::fs::read_to_string(&path)
                .map_err(|e| format!("failed to read S04 proof bundle {path}: {e}"))?;
            let val: serde_json::Value =
                serde_json::from_str(&raw).map_err(|e| format!("invalid S04 proof JSON: {e}"))?;
            val["snapshot_b_raw_json"]
                .as_str()
                .ok_or_else(|| "missing snapshot_b_raw_json".to_owned())?
                .to_owned()
        }
        _ => raw_uuid_env,
    };

    // Documented cross-repo gap: Tariffler PG19 emits UUID `assignment_revision_id`, while
    // axioma-entitlement-envelope.v1.schema.json + axlic_issuer.rs strictly require trf_rev_<ULID>
    // or <prefix>_<ULID>. Must fail closed without weakening the schema.
    let err = TarifflerSignedSnapshotV1::from_json_with_profile(
        &snap_b_raw,
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
    )
    .err()
    .ok_or_else(|| "expected strict rejection of raw UUID assignment_revision_id".to_owned())?;
    assert!(
        err.detail.contains("assignment_revision_id"),
        "unexpected error for UUID revision ID: {}",
        err.detail
    );
    Ok(())
}
