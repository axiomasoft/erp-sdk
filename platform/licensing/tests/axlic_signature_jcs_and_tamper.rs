//! §4.1: Cryptographic verification of both `axioma-entitlement-envelope.v1.schema.json`
//! examples using test key `F9Hg7VbhXvAxW3kvhHR79vCTn16ZQqgtNS7CN2biCnE=` over RFC 8785 JCS,
//! 1-byte tamper rejection across all 3 planes, `envelopeSeq` anti-replay (`7 -> 8 -> 7` under
//! skewed wall-clock `issuedAt`), and `AxlicIssuerService` single-signer compilation.

#![forbid(unsafe_code)]

use std::collections::{BTreeMap, BTreeSet};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64_STANDARD;
use ed25519_dalek::{Signer as _, SigningKey};
use erp_sdk_licensing::{
    AXLIC_PAYLOAD_SCHEMA_V1, AXLIC_PAYLOAD_SCHEMA_V1_1, AXLIC_SCHEMA_JSON, AxlicIssueParams,
    AxlicIssuerService, AxlicVerifyOptions, EnvelopeSeqOutcome, ExtraQuotaValue, FundingMode,
    InstanceContour, LeaseMode, OrgQuotaCandidate, PlaneCQuotasV1, TarifflerSignedSnapshotV1,
    TarifflerSnapshotPayloadV1, ThreePlaneEvaluator, TksSubmissionProvider, TrustedKeyRing,
    axlic_issuer::sign_payload_value_as_axlic, decode_ed25519_verifying_key_b64,
    evaluate_envelope_seq, parse_and_verify_axlic, parse_and_verify_axlic_for_product,
    parse_and_verify_axlic_with_options, select_active_orgs_under_optional_quota,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

const TEST_KEY_ID: &str = "axioma-lic-ed25519-2026-q4";
const TEST_PUBKEY_B64: &str = "F9Hg7VbhXvAxW3kvhHR79vCTn16ZQqgtNS7CN2biCnE=";
const TEST_SEED_UTF8: &[u8] = b"axioma-lic-ed25519-2026-q4-test-seed-v1";

fn test_signing_key() -> SigningKey {
    let digest = Sha256::digest(TEST_SEED_UTF8);
    let mut seed = [0u8; 32];
    seed.copy_from_slice(&digest);
    SigningKey::from_bytes(&seed)
}

fn test_key_ring() -> Result<TrustedKeyRing, String> {
    let mut ring = TrustedKeyRing::empty();
    let vk = decode_ed25519_verifying_key_b64(TEST_PUBKEY_B64).map_err(|e| e.to_string())?;
    ring.insert(TEST_KEY_ID, vk);
    Ok(ring)
}

fn load_schema_examples() -> Result<Vec<Value>, String> {
    let schema: Value = serde_json::from_str(AXLIC_SCHEMA_JSON).map_err(|e| e.to_string())?;
    let examples = schema
        .get("examples")
        .and_then(Value::as_array)
        .ok_or_else(|| "schema missing examples array".to_owned())?;
    Ok(examples.clone())
}

#[test]
fn verifies_both_schema_examples_and_rejects_1byte_tamper_across_all_3_planes() -> Result<(), String>
{
    let ring = test_key_ring()?;
    let examples = load_schema_examples()?;
    assert_eq!(examples.len(), 2, "expected 2 canonical schema examples");

    let sk = test_signing_key();
    assert_eq!(
        &sk.verifying_key(),
        ring.get(TEST_KEY_ID)
            .ok_or_else(|| "missing test pubkey in ring".to_owned())?,
        "test seed SHA-256 must match F9Hg7VbhXvAxW3kvhHR79vCTn16ZQqgtNS7CN2biCnE="
    );

    // 1. Verify partner_b2b2c (envelopeSeq: 8, tarifflerPolicyEpoch: 12)
    //    and onprem_enterprise (envelopeSeq: 5, tarifflerPolicyEpoch: 4)
    let ex0_raw = erp_sdk_core::canonicalize_jcs_string(&examples[0]).map_err(|e| e.to_string())?;
    let v0 = parse_and_verify_axlic(&ex0_raw, &ring, None).map_err(|e| e.to_string())?;
    assert_eq!(v0.envelope.payload.envelope_seq, 8);
    assert_eq!(
        v0.envelope.payload.plane_c_tariffler.tariffler_policy_epoch,
        12
    );

    let ex1_raw = erp_sdk_core::canonicalize_jcs_string(&examples[1]).map_err(|e| e.to_string())?;
    let v1 = parse_and_verify_axlic(&ex1_raw, &ring, None).map_err(|e| e.to_string())?;
    assert_eq!(v1.envelope.payload.envelope_seq, 5);
    assert_eq!(
        v1.envelope.payload.plane_c_tariffler.tariffler_policy_epoch,
        4
    );

    // 2. 1-byte tamper in Plane C (`planeCTariffler.tarifflerPolicyEpoch`) -> 403 fail-closed
    let mut mut_c = examples[0].clone();
    mut_c["payload"]["planeCTariffler"]["tarifflerPolicyEpoch"] = json!(13);
    let raw_c = erp_sdk_core::canonicalize_jcs_string(&mut_c).map_err(|e| e.to_string())?;
    let err_c = parse_and_verify_axlic(&raw_c, &ring, None)
        .err()
        .ok_or_else(|| "Plane C mutant must fail".to_owned())?;
    assert_eq!(err_c.status, 403);
    assert_eq!(err_c.code, "axioma.license.clock_rollback_detected");

    // 3. 1-byte tamper in Plane B (`planeBRegcontent.tksSubmissionOrgsQuota`) -> 403 fail-closed
    let mut mut_b = examples[0].clone();
    mut_b["payload"]["planeBRegcontent"]["tksSubmissionOrgsQuota"] = json!(501);
    let raw_b = erp_sdk_core::canonicalize_jcs_string(&mut_b).map_err(|e| e.to_string())?;
    let err_b = parse_and_verify_axlic(&raw_b, &ring, None)
        .err()
        .ok_or_else(|| "Plane B mutant must fail".to_owned())?;
    assert_eq!(err_b.status, 403);
    assert_eq!(err_b.code, "axioma.license.clock_rollback_detected");

    // 4. 1-byte tamper in Plane A (`planeAInstance.expiresAt`) -> 403 fail-closed
    let mut mut_a = examples[0].clone();
    mut_a["payload"]["planeAInstance"]["expiresAt"] = json!("2027-12-03T23:59:58Z");
    let raw_a = erp_sdk_core::canonicalize_jcs_string(&mut_a).map_err(|e| e.to_string())?;
    let err_a = parse_and_verify_axlic(&raw_a, &ring, None)
        .err()
        .ok_or_else(|| "Plane A mutant must fail".to_owned())?;
    assert_eq!(err_a.status, 403);
    assert_eq!(err_a.code, "axioma.license.clock_rollback_detected");

    Ok(())
}

#[test]
fn enforces_monotonic_envelope_seq_7_to_8_to_7_with_skewed_issued_at() -> Result<(), String> {
    let ring = test_key_ring()?;
    let sk = test_signing_key();
    let examples = load_schema_examples()?;
    let base_payload = examples[0]["payload"].clone();

    // Envelope seq 7 with artificially LATER issuedAt (`2026-12-10T18:00:00Z`)
    let mut p7 = base_payload.clone();
    p7["envelopeSeq"] = json!(7);
    p7["issuedAt"] = json!("2026-12-10T18:00:00Z");
    let env7 =
        sign_payload_value_as_axlic(TEST_KEY_ID, &sk, &p7, &ring).map_err(|e| e.to_string())?;

    // Envelope seq 8 with artificially EARLIER issuedAt (`2026-12-03T18:00:00Z`)
    let mut p8 = base_payload.clone();
    p8["envelopeSeq"] = json!(8);
    p8["issuedAt"] = json!("2026-12-03T18:00:00Z");
    let env8 =
        sign_payload_value_as_axlic(TEST_KEY_ID, &sk, &p8, &ring).map_err(|e| e.to_string())?;

    // Step 1: accept seq 7 (stored_seq = 0 -> 7)
    assert_eq!(
        evaluate_envelope_seq(
            0,
            None,
            env7.envelope.payload.envelope_seq,
            &env7.payload_sha256_hex
        ),
        EnvelopeSeqOutcome::AcceptedAdvance
    );
    let mut stored_seq = env7.envelope.payload.envelope_seq;
    let mut stored_sha = env7.payload_sha256_hex.clone();

    // Step 2: accept seq 8 even though issuedAt is older than seq 7
    assert_eq!(
        evaluate_envelope_seq(
            stored_seq,
            Some(&stored_sha),
            env8.envelope.payload.envelope_seq,
            &env8.payload_sha256_hex
        ),
        EnvelopeSeqOutcome::AcceptedAdvance
    );
    stored_seq = env8.envelope.payload.envelope_seq;
    stored_sha = env8.payload_sha256_hex.clone();

    // Step 3: replay seq 7 after seq 8 -> StaleRejected (409 STALE_ENVELOPE_SEQ, NOT tamper!)
    assert_eq!(
        evaluate_envelope_seq(
            stored_seq,
            Some(&stored_sha),
            env7.envelope.payload.envelope_seq,
            &env7.payload_sha256_hex
        ),
        EnvelopeSeqOutcome::StaleRejected {
            stored_seq: 8,
            incoming_seq: 7,
        }
    );

    // Step 4: idempotent repeat of seq 8 -> IdempotentNoop
    assert_eq!(
        evaluate_envelope_seq(
            stored_seq,
            Some(&stored_sha),
            env8.envelope.payload.envelope_seq,
            &env8.payload_sha256_hex
        ),
        EnvelopeSeqOutcome::IdempotentNoop
    );

    // Step 5: conflicting valid-signed seq 8 with modified payload -> ConflictQuarantine
    let mut p8_conflict = p8;
    p8_conflict["planeCTariffler"]["tarifflerPolicyEpoch"] = json!(99);
    let env8_conflict = sign_payload_value_as_axlic(TEST_KEY_ID, &sk, &p8_conflict, &ring)
        .map_err(|e| e.to_string())?;
    assert_eq!(
        evaluate_envelope_seq(
            stored_seq,
            Some(&stored_sha),
            env8_conflict.envelope.payload.envelope_seq,
            &env8_conflict.payload_sha256_hex
        ),
        EnvelopeSeqOutcome::ConflictQuarantine
    );

    Ok(())
}

#[test]
fn axlic_issuer_service_verifies_tariffler_snapshot_and_signs_jcs() -> Result<(), String> {
    let trf_sk = SigningKey::from_bytes(&[0x44u8; 32]);
    let mut trf_ring = TrustedKeyRing::empty();
    trf_ring.insert("trf-snap-key-1", trf_sk.verifying_key());

    let cp_sk = test_signing_key();
    let issuer = AxlicIssuerService::new(TEST_KEY_ID, cp_sk, trf_ring);

    let snapshot = AxlicIssuerService::sign_tariffler_snapshot(
        "trf-snap-key-1",
        &trf_sk,
        TarifflerSnapshotPayloadV1 {
            schema: "entitlement.snapshot.v1".to_owned(),
            product_code: None,
            edition: None,
            account_id: "ten_01JEC9M4R8W2X7K5N3P6Q1V8YZ".to_owned(),
            assignment_revision_id: "trf_rev_01JEC9N8Z1A2B3C4D5E6F7G8H9".to_owned(),
            policy_epoch: 15,
            funding_mode: FundingMode::Direct,
            active_slots: BTreeSet::from([
                "app:accounting".to_owned(),
                "conf:construction".to_owned(),
            ]),
            slot_paid_through: Some(BTreeMap::from([(
                "conf:construction".to_owned(),
                "2027-12".to_owned(),
            )])),
            airgap_local_ai_ed25519_pub: None,
            quotas: PlaneCQuotasV1 {
                max_active_orgs: Some(5),
                max_concurrent_seats: Some(10),
                max_active_venues: None,
                max_storage_bytes: "10737418240".to_owned(),
                monthly_ai_credits_minor: "500000".to_owned(),
                extra_quotas: BTreeMap::new(),
            },
            scope_key: None,
            scope_attrs: None,
        },
    )
    .map_err(|e| e.to_string())?;

    let params = AxlicIssueParams {
        product_code: None,
        edition: None,
        envelope_id: "ext_01JEC9P0A4B8C2D6E1F5G9H3JM".to_owned(),
        previous_envelope_seq: 11,
        issued_at: "2026-12-03T18:00:00Z".to_owned(),
        contour: InstanceContour::SmbTeam,
        instance_id: None,
        lease_mode: LeaseMode::MonthlyCloudSlice,
        expires_at: Some("2027-12-03T23:59:59Z".to_owned()),
        paid_through_period: Some("2027-12".to_owned()),
        grace_days: 14,
        warn_before_days: 14,
        monotonic_clock_anchor_epoch_sec: 1_796_320_800,
        hw_binding: None,
        hub_identity_pub_key: None,
        online_lease_until: None,
        activation_hold_until: None,
        rebind_lineage_parent: None,
        channels: vec!["ru-federal-2026+".to_owned()],
        updates_until: "2027-12-03T23:59:59Z".to_owned(),
        law_watch_deltas_enabled: true,
        tks_submission_provider: TksSubmissionProvider::AstralOemPrimary,
        tks_submission_orgs_quota: 5,
    };

    let compiled = issuer
        .compile_and_sign(&snapshot, &params)
        .map_err(|e| e.to_string())?;
    assert_eq!(compiled.envelope.payload.envelope_seq, 12);
    assert_eq!(
        compiled
            .envelope
            .payload
            .plane_c_tariffler
            .tariffler_policy_epoch,
        15
    );

    // Tampered Tariffler snapshot MUST be rejected fail-closed!
    let mut bad_snapshot = snapshot;
    bad_snapshot.payload.policy_epoch = 999;
    let err = issuer
        .compile_and_sign(&bad_snapshot, &params)
        .err()
        .ok_or_else(|| "tampered Tariffler snapshot must be rejected".to_owned())?;
    assert_eq!(err.status, 403);

    Ok(())
}

#[test]
fn tariffler_policy_epoch_monotonicity_and_local_hw_probe_roundtrip() -> Result<(), String> {
    // Major 1: policy epoch must be monotonically non-decreasing across advancing envelopeSeq.
    erp_sdk_licensing::evaluate_tariffler_policy_epoch(12, 12).map_err(|e| e.to_string())?;
    erp_sdk_licensing::evaluate_tariffler_policy_epoch(12, 13).map_err(|e| e.to_string())?;
    let rb = erp_sdk_licensing::evaluate_tariffler_policy_epoch(12, 11)
        .err()
        .ok_or_else(|| "decreasing tarifflerPolicyEpoch must fail 409".to_owned())?;
    assert_eq!(rb.status, 409);
    assert_eq!(rb.code, "axioma.license.stale_policy_epoch");

    // Major 2: real host hardware probe must populate canonical traits and satisfy 3-of-5 quorum.
    let probed = erp_sdk_licensing::probe_local_hw_traits();
    assert!(
        probed.len() >= 3,
        "host hardware probe must read at least 3 canonical traits, got {:?}",
        probed.keys().collect::<Vec<_>>()
    );
    if probed.len() == 5 {
        let salt = "00112233445566778899aabbccddeeff";
        let binding = erp_sdk_licensing::build_hw_binding_from_traits(salt, &probed)
            .map_err(|e| e.to_string())?;
        let verdict = erp_sdk_licensing::verify_hw_quorum(&binding, "inst_probe_1", 1, &probed)
            .map_err(|e| e.to_string())?;
        assert!(
            matches!(
                verdict,
                erp_sdk_licensing::HwQuorumVerdict::Valid {
                    matched_count: 5,
                    ..
                }
            ),
            "unchanged host traits must match 5/5: {verdict:?}"
        );
    }
    Ok(())
}

#[test]
fn axlic_v1_1_enforces_product_code_supports_snake_case_tariffler_and_v1_1_extensions()
-> Result<(), String> {
    let trf_sk = SigningKey::from_bytes(&[0x33u8; 32]);
    let mut trf_ring = TrustedKeyRing::empty();
    trf_ring.insert("trf-v11-key", trf_sk.verifying_key());

    let hub_sk = SigningKey::from_bytes(&[0x66u8; 32]);
    let hub_pub_b64 = B64_STANDARD.encode(hub_sk.verifying_key().to_bytes());
    let airgap_sk = SigningKey::from_bytes(&[0x77u8; 32]);
    let airgap_pub_b64 = B64_STANDARD.encode(airgap_sk.verifying_key().to_bytes());

    let cp_sk = test_signing_key();
    let issuer = AxlicIssuerService::new(TEST_KEY_ID, cp_sk, trf_ring);
    let mut cp_ring = test_key_ring()?;
    cp_ring.insert(TEST_KEY_ID, issuer.issuer_verifying_key());

    // Simulate Tariffler SignedSnapshot PHP snake_case export with unlimited quotas (null),
    // max_active_venues, extra_quotas, product_code, edition, scope_key, scope_attrs, and metering fields.
    let trf_payload_val = json!({
        "schema": "entitlement.snapshot.v1",
        "space_id": "spc_01JEC9M4R8W2X7K5N3P6Q1V8YZ",
        "subject": {
            "namespace": "tenant",
            "type": "account",
            "external_id": "ten_01JEC9M4R8W2X7K5N3P6Q1V8YZ"
        },
        "assignment_revision_id": "trf_rev_01JEC9N8Z1A2B3C4D5E6F7G8H9",
        "policy_epoch": 21,
        "funding_mode": "direct",
        "active_slots": [
            "app:venue_core",
            "mod:kiosk_ordering"
        ],
        "issued_at": "2026-12-15T10:00:00.000000Z",
        "expires_at": "2027-12-15T23:59:59.000000Z",
        "features": {
            "app:venue_core": { "outcome": "allow" }
        },
        "quotas": {
            "max_active_orgs": null,
            "max_concurrent_seats": 16,
            "max_active_venues": 5,
            "max_storage_bytes": "53687091200",
            "monthly_ai_credits_minor": "250000",
            "occupied_seats": 4,
            "extra_quotas": {
                "max_kiosks": 24,
                "max_daily_labels": "1000000",
                "unrestricted_menu_items": null
            },
            "storage_gauge": {
                "max_storage_bytes": "53687091200",
                "used_storage_bytes": "1024"
            }
        },
        "policy_content_sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "slot_paid_through": {
            "mod:kiosk_ordering": "2027-12"
        },
        "metadata": {
            "airgap_local_ai_ed25519_pub": airgap_pub_b64
        },
        "product_code": "product_alpha",
        "edition": "pro",
        "scope_key": "venue:ven_01JEC9M4R8W2X7K5N3P6Q1V8YZ",
        "scope_attrs": {
            "region": "eu-central"
        }
    });
    let trf_canonical =
        erp_sdk_core::canonicalize_jcs_string(&trf_payload_val).map_err(|e| e.to_string())?;
    let trf_sig_b64 = B64_STANDARD.encode(trf_sk.sign(trf_canonical.as_bytes()).to_bytes());
    let trf_snapshot_json = json!({
        "schema": "entitlement.snapshot.v1",
        "algorithm": "Ed25519",
        "canonicalization": "rfc8785-jcs",
        "key_id": "trf-v11-key",
        "canonical_json": trf_canonical,
        "signature": trf_sig_b64,
        "policy_content_sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "merkle_root": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "merkle_proofs": {},
        "payload": trf_payload_val
    });

    let snapshot: TarifflerSignedSnapshotV1 =
        serde_json::from_value(trf_snapshot_json).map_err(|e| e.to_string())?;
    assert_eq!(
        snapshot.payload.product_code.as_deref(),
        Some("product_alpha")
    );
    assert_eq!(snapshot.payload.edition.as_deref(), Some("pro"));
    assert_eq!(snapshot.payload.quotas.max_active_orgs, None);
    assert_eq!(snapshot.payload.quotas.max_concurrent_seats, Some(16));
    assert_eq!(snapshot.payload.quotas.max_active_venues, Some(5));
    assert_eq!(
        snapshot.payload.quotas.extra_quotas.get("max_kiosks"),
        Some(&Some(ExtraQuotaValue::SafeInt(24)))
    );

    let params = AxlicIssueParams {
        product_code: None, // Inherited cleanly from Tariffler snapshot
        edition: None,
        envelope_id: "ext_01JEC9P0A4B8C2D6E1F5G9H3JN".to_owned(),
        previous_envelope_seq: 0,
        issued_at: "2026-12-15T10:05:00Z".to_owned(),
        contour: InstanceContour::VenueFleet,
        instance_id: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WX".to_owned()),
        lease_mode: LeaseMode::MonthlyCloudSlice,
        expires_at: Some("2027-12-15T23:59:59Z".to_owned()),
        paid_through_period: Some("2027-12".to_owned()),
        grace_days: 14,
        warn_before_days: 14,
        monotonic_clock_anchor_epoch_sec: 1_797_329_100,
        hw_binding: None,
        hub_identity_pub_key: Some(hub_pub_b64.clone()),
        online_lease_until: Some("2026-12-22T10:05:00Z".to_owned()),
        activation_hold_until: Some("2026-12-18T10:05:00Z".to_owned()),
        rebind_lineage_parent: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WY".to_owned()),
        channels: vec![],
        updates_until: "2027-12-15T23:59:59Z".to_owned(),
        law_watch_deltas_enabled: false,
        tks_submission_provider: TksSubmissionProvider::OfflineXmlPdf417Only,
        tks_submission_orgs_quota: 0,
    };

    let compiled = issuer
        .compile_and_sign(&snapshot, &params)
        .map_err(|e| e.to_string())?;
    assert_eq!(compiled.envelope.payload.schema, AXLIC_PAYLOAD_SCHEMA_V1_1);
    assert_eq!(
        compiled.envelope.payload.product_code.as_deref(),
        Some("product_alpha")
    );
    assert_eq!(compiled.envelope.payload.edition.as_deref(), Some("pro"));
    assert_eq!(
        compiled.envelope.payload.plane_a_instance.contour,
        InstanceContour::VenueFleet
    );

    // 1. Accepting own productCode ("product_alpha") succeeds:
    let verified_own =
        parse_and_verify_axlic_for_product(&compiled.envelope_jcs, &cp_ring, None, "product_alpha")
            .map_err(|e| e.to_string())?;
    let verdict =
        ThreePlaneEvaluator::evaluate(&verified_own.envelope.payload, 1_797_329_200, None, None)
            .map_err(|e| e.to_string())?;
    assert_eq!(
        verdict.plane_a.hub_identity_pub_key.as_deref(),
        Some(hub_pub_b64.as_str())
    );
    assert!(verdict.plane_a.online_lease_until_epoch_secs.is_some());
    assert!(verdict.plane_a.activation_hold_until_epoch_secs.is_some());
    assert_eq!(
        verdict.plane_a.rebind_lineage_parent.as_deref(),
        Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WY")
    );
    assert_eq!(verdict.plane_c.max_active_orgs, None);
    assert_eq!(verdict.plane_c.max_active_venues, Some(5));
    assert_eq!(
        verdict.plane_c.scope_key.as_deref(),
        Some("venue:ven_01JEC9M4R8W2X7K5N3P6Q1V8YZ")
    );
    let (active, over) = select_active_orgs_under_optional_quota(
        &[
            OrgQuotaCandidate {
                org_id: "org_1".to_owned(),
                quota_rank: 1,
                created_at_secs: 1,
                has_open_close_run: false,
            },
            OrgQuotaCandidate {
                org_id: "org_2".to_owned(),
                quota_rank: 2,
                created_at_secs: 2,
                has_open_close_run: false,
            },
        ],
        verdict.plane_c.max_active_orgs,
    );
    assert_eq!(active.len(), 2);
    assert!(over.is_empty());

    // 2. Rejecting foreign productCode ("product_beta") fails closed with 403 axioma.license.product_mismatch:
    let foreign_err =
        parse_and_verify_axlic_for_product(&compiled.envelope_jcs, &cp_ring, None, "product_beta")
            .err()
            .ok_or_else(|| "foreign productCode must fail closed".to_owned())?;
    assert_eq!(foreign_err.status, 403);
    assert_eq!(foreign_err.code, "axioma.license.product_mismatch");

    // 3. Rejects legacy v1 lacking productCode unless explicit opt-in is enabled:
    let examples = load_schema_examples()?;
    let legacy_raw =
        erp_sdk_core::canonicalize_jcs_string(&examples[0]).map_err(|e| e.to_string())?;
    let legacy_rejected = parse_and_verify_axlic_with_options(
        &legacy_raw,
        &cp_ring,
        None,
        AxlicVerifyOptions::for_product("product_alpha"),
    )
    .err()
    .ok_or_else(|| "legacy v1 without productCode must fail strict v1.1 check".to_owned())?;
    assert_eq!(legacy_rejected.status, 403);

    let legacy_ok = parse_and_verify_axlic_with_options(
        &legacy_raw,
        &cp_ring,
        None,
        AxlicVerifyOptions::for_product_with_legacy_v1("product_alpha"),
    )
    .map_err(|e| e.to_string())?;
    assert_eq!(legacy_ok.envelope.payload.schema, AXLIC_PAYLOAD_SCHEMA_V1);

    // 4. Post-deserialization in-memory mutation of snake_case snapshot still fails closed:
    let mut tampered_snapshot = snapshot;
    tampered_snapshot.payload.policy_epoch = 999;
    let tamper_err = issuer
        .compile_and_sign(&tampered_snapshot, &params)
        .err()
        .ok_or_else(|| "mutated snake_case snapshot must fail".to_owned())?;
    assert_eq!(tamper_err.status, 403);

    // 5. KioskPos contour with deliveryChannel wire key (v1.1 interoperability) verifies cleanly:
    let kiosk_payload = json!({
        "schema": "axioma.entitlement.envelope.v1.1",
        "productCode": "product_alpha",
        "envelopeId": "ext_01JEC9P0A4B8C2D6E1F5G9H3JP",
        "envelopeSeq": 2,
        "accountId": "ten_01JEC9M4R8W2X7K5N3P6Q1V8YZ",
        "issuedAt": "2026-12-15T10:00:00Z",
        "planeAInstance": {
            "contour": "kiosk_pos",
            "instanceId": "inst_01JEC9Q7K1M4N8P2R6S9T3V5WX",
            "leaseMode": "monthly_cloud_slice",
            "expiresAt": "2027-12-15T23:59:59Z",
            "graceDays": 14,
            "warnBeforeDays": 14,
            "monotonicClockAnchorEpochSec": 1_797_328_800i64,
            "hwBinding": null
        },
        "planeBRegcontent": {
            "channels": [],
            "updatesUntil": "2027-12-15T23:59:59Z",
            "lawWatchDeltasEnabled": false,
            "deliveryChannel": "fiscal_cloud",
            "tksSubmissionOrgsQuota": 0,
            "stalePackReadWriteAllowed": true
        },
        "planeCTariffler": {
            "assignmentRevisionId": "trf_rev_01JEC9N8Z1A2B3C4D5E6F7G8H9",
            "tarifflerPolicyEpoch": 7,
            "fundingMode": "direct",
            "activeSlots": ["mod:pos_kiosk"],
            "airgapLocalAiEd25519Pub": null,
            "quotas": {
                "maxActiveOrgs": null,
                "maxConcurrentSeats": 8,
                "maxStorageBytes": "0",
                "monthlyAiCreditsMinor": "0",
                "productLimits": { "maxVenues": 2 }
            }
        }
    });
    let kiosk_env =
        sign_payload_value_as_axlic(TEST_KEY_ID, &test_signing_key(), &kiosk_payload, &cp_ring)
            .map_err(|e| e.to_string())?;
    let verified_kiosk = parse_and_verify_axlic_for_product(
        &kiosk_env.envelope_jcs,
        &cp_ring,
        None,
        "product_alpha",
    )
    .map_err(|e| e.to_string())?;
    assert_eq!(
        verified_kiosk.envelope.payload.plane_a_instance.contour,
        InstanceContour::KioskPos
    );

    Ok(())
}
