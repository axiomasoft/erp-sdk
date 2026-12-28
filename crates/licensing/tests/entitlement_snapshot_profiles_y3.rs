//! S03c: Verify both S03a entitlement snapshot wire formats (`paritone_closed_v1` and
//! `tariffler_php_extended_v1`) in `axioma-licensing`, including fail-closed rejection of
//! extra closed-profile fields, mixed envelope roots, duplicate escaped keys, foreign
//! `productCode` / `scope_key`, metadata mirroring mismatches, untrusted keys, tampered
//! payloads, expiry enforcement via `EntitlementStateMachine`, retry of original bytes,
//! and rollback parity onto the legacy `v1` reader path.

#![forbid(unsafe_code)]

use std::collections::BTreeSet;
use std::path::PathBuf;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64_STANDARD;
use ed25519_dalek::{Signer as _, SigningKey};
use erp_sdk_core::{canonicalize_jcs_bytes, canonicalize_jcs_string};
use erp_sdk_licensing::{
    AXLIC_PAYLOAD_SCHEMA_V1, AXLIC_PAYLOAD_SCHEMA_V1_1, AxlicIssueParams, AxlicIssuerService,
    AxlicVerifyOptions, ClockAnchorCheckInput, EntitlementEvaluationInput, EntitlementStateMachine,
    InstanceContour, LeaseMode, PlaneAState, TarifflerSignedSnapshotV1, TarifflerSnapshotProfile,
    TksSubmissionProvider, TrustedKeyRing, decode_ed25519_verifying_key_b64,
    parse_and_verify_axlic_for_product, parse_and_verify_axlic_with_options,
    parse_iso_utc_epoch_secs,
};
use erp_sdk_ports::EntitlementMode;
use serde_json::{Value, json};
use sha2::{Digest as _, Sha256};

const ISSUER_KEY_ID: &str = "issuer-s03c-test-1";
const ISSUER_SEED: [u8; 32] = [0x29u8; 32];

fn y3_fixture_path() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../paritone/fixtures/v1/entitlement-snapshot-y3.v1.json")
}

fn load_y3_fixture() -> Result<Value, String> {
    let path = y3_fixture_path();
    let raw = std::fs::read_to_string(&path)
        .map_err(|e| format!("failed to read Y3 fixture {}: {e}", path.display()))?;
    serde_json::from_str(&raw).map_err(|e| format!("invalid Y3 fixture JSON: {e}"))
}

fn base_issue_params(product_code: Option<&str>) -> AxlicIssueParams {
    AxlicIssueParams {
        product_code: product_code.map(ToOwned::to_owned),
        edition: None,
        envelope_id: "ext_01JEC9P0A4B8C2D6E1F5G9H3JN".to_owned(),
        previous_envelope_seq: 0,
        issued_at: "2026-12-15T10:05:00Z".to_owned(),
        contour: InstanceContour::CorpHolding,
        instance_id: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WX".to_owned()),
        lease_mode: LeaseMode::MonthlyCloudSlice,
        expires_at: Some("2027-12-03T23:59:59Z".to_owned()),
        paid_through_period: None,
        grace_days: 14,
        warn_before_days: 14,
        monotonic_clock_anchor_epoch_sec: 1_797_329_100,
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

fn make_issuer(
    key_id: &str,
    pub_b64: &str,
) -> Result<(AxlicIssuerService, TrustedKeyRing), String> {
    let vk = decode_ed25519_verifying_key_b64(pub_b64).map_err(|e| e.to_string())?;
    let mut trf_ring = TrustedKeyRing::empty();
    trf_ring.insert(key_id, vk);
    let issuer = AxlicIssuerService::new(
        ISSUER_KEY_ID,
        SigningKey::from_bytes(&ISSUER_SEED),
        trf_ring,
    );
    let mut cp_ring = TrustedKeyRing::empty();
    cp_ring.insert(ISSUER_KEY_ID, issuer.issuer_verifying_key());
    Ok((issuer, cp_ring))
}

fn check_snapshot_fields(
    id: &str,
    snap: &TarifflerSignedSnapshotV1,
    exp: &serde_json::Map<String, Value>,
) -> Result<(), String> {
    let exp_account = exp["account_id"]
        .as_str()
        .ok_or_else(|| format!("{id}: missing expected account_id"))?;
    let exp_rev = exp["assignment_revision_id"]
        .as_str()
        .ok_or_else(|| format!("{id}: missing expected assignment_revision_id"))?;
    let exp_epoch = exp["policy_epoch"]
        .as_i64()
        .ok_or_else(|| format!("{id}: missing expected policy_epoch"))?;
    let exp_funding = exp["funding_mode"]
        .as_str()
        .ok_or_else(|| format!("{id}: missing expected funding_mode"))?;
    let exp_slots: BTreeSet<String> = exp["active_slots"]
        .as_array()
        .ok_or_else(|| format!("{id}: missing expected active_slots"))?
        .iter()
        .map(|v| {
            v.as_str()
                .map(ToOwned::to_owned)
                .ok_or_else(|| format!("{id}: slot must be string"))
        })
        .collect::<Result<_, _>>()?;

    assert_eq!(snap.payload.account_id, exp_account, "{id}: account_id");
    assert_eq!(
        snap.payload.assignment_revision_id, exp_rev,
        "{id}: assignment_revision_id"
    );
    assert_eq!(snap.payload.policy_epoch, exp_epoch, "{id}: policy_epoch");
    let act_funding = serde_json::to_value(snap.payload.funding_mode).map_err(|e| e.to_string())?;
    assert_eq!(
        act_funding.as_str(),
        Some(exp_funding),
        "{id}: funding_mode"
    );
    assert_eq!(snap.payload.active_slots, exp_slots, "{id}: active_slots");
    assert_eq!(
        snap.payload.product_code.as_deref(),
        exp["product_code"].as_str(),
        "{id}: product_code"
    );
    assert_eq!(
        snap.payload.edition.as_deref(),
        exp["edition"].as_str(),
        "{id}: edition"
    );
    assert_eq!(
        snap.payload.scope_key.as_deref(),
        exp["scope_key"].as_str(),
        "{id}: scope_key"
    );
    assert_eq!(
        snap.expires_at(),
        exp["expires_at"].as_str(),
        "{id}: expires_at"
    );
    if let Some(exp_paid) = exp["slot_paid_through"].as_object() {
        let act_paid = snap
            .payload
            .slot_paid_through
            .as_ref()
            .ok_or_else(|| format!("{id}: missing slot_paid_through"))?;
        assert_eq!(
            act_paid.len(),
            exp_paid.len(),
            "{id}: slot_paid_through len"
        );
        for (k, v) in exp_paid {
            assert_eq!(
                act_paid.get(k).map(String::as_str),
                v.as_str(),
                "{id}: slot_paid_through[{k}]"
            );
        }
    } else {
        assert_eq!(
            snap.payload.slot_paid_through, None,
            "{id}: expected no slot_paid_through"
        );
    }
    Ok(())
}

#[test]
fn verifies_s03a_y3_matrix_strictly_across_both_profiles_and_closes_gaps() -> Result<(), String> {
    let fixture = load_y3_fixture()?;
    let key_id = fixture["signing_key_id"]
        .as_str()
        .ok_or_else(|| "missing signing_key_id".to_owned())?;
    let pub_b64 = fixture["signing_public_key_b64"]
        .as_str()
        .ok_or_else(|| "missing signing_public_key_b64".to_owned())?;
    let (issuer, cp_ring) = make_issuer(key_id, pub_b64)?;
    let params = base_issue_params(Some("aifina"));

    let cases = fixture["cases"]
        .as_array()
        .ok_or_else(|| "fixture missing cases array".to_owned())?;
    assert_eq!(cases.len(), 12, "expected all 12 S03a Y3 cases");

    let mut report_rows = Vec::new();
    let mut seen_ids = BTreeSet::new();

    for case in cases {
        let id = case["id"]
            .as_str()
            .ok_or_else(|| "case missing id".to_owned())?;
        assert!(seen_ids.insert(id.to_owned()), "duplicate case id {id}");
        let raw_json = case["raw_json"]
            .as_str()
            .ok_or_else(|| format!("{id}: missing raw_json"))?;
        let raw_sha = case["raw_sha256"]
            .as_str()
            .ok_or_else(|| format!("{id}: missing raw_sha256"))?;
        let profile_label = case["profile"]
            .as_str()
            .ok_or_else(|| format!("{id}: missing profile"))?;

        let actual_raw_sha = hex::encode(Sha256::digest(raw_json.as_bytes()));
        assert_eq!(actual_raw_sha, raw_sha, "{id}: raw_sha256 mismatch");

        let exp_closed_ok = case["php_s03b_closed_reader"]
            .as_bool()
            .ok_or_else(|| format!("{id}: missing php_s03b_closed_reader"))?;
        let exp_ext_ok = case["php_s03b_extended_reader"]
            .as_bool()
            .ok_or_else(|| format!("{id}: missing php_s03b_extended_reader"))?;
        let exp_any_ok = exp_closed_ok || exp_ext_ok;

        let closed_res = TarifflerSignedSnapshotV1::from_json_with_profile(
            raw_json,
            TarifflerSnapshotProfile::ParitoneClosedV1,
        )
        .and_then(|snap| issuer.compile_and_sign(&snap, &params).map(|c| (snap, c)));
        let ext_res = TarifflerSignedSnapshotV1::from_json_with_profile(
            raw_json,
            TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
        )
        .and_then(|snap| issuer.compile_and_sign(&snap, &params).map(|c| (snap, c)));
        let auto_res = serde_json::from_str::<TarifflerSignedSnapshotV1>(raw_json)
            .map_err(|e| e.to_string())
            .and_then(|snap| {
                issuer
                    .compile_and_sign(&snap, &params)
                    .map(|c| (snap, c))
                    .map_err(|e| e.to_string())
            });

        assert_eq!(
            closed_res.is_ok(),
            exp_closed_ok,
            "{id}: ParitoneClosedV1 parity mismatch with S03b PHP reader: {:?}",
            closed_res.as_ref().err()
        );
        assert_eq!(
            ext_res.is_ok(),
            exp_ext_ok,
            "{id}: TarifflerPhpExtendedV1 parity mismatch with S03b PHP reader: {:?}",
            ext_res.as_ref().err()
        );
        assert_eq!(
            auto_res.is_ok(),
            exp_any_ok,
            "{id}: serde auto-detect parity mismatch with S03b PHP reader: {:?}",
            auto_res.as_ref().err()
        );

        let accepted = closed_res.as_ref().ok().or_else(|| ext_res.as_ref().ok());
        if let Some((snap, compiled)) = accepted {
            let exp_fields = case["expected_fields"]
                .as_object()
                .ok_or_else(|| format!("{id}: accepted case must have expected_fields"))?;
            check_snapshot_fields(id, snap, exp_fields)?;
            assert_eq!(
                snap.raw_bytes(),
                Some(raw_json),
                "{id}: raw_bytes preserved"
            );
            assert_eq!(
                snap.raw_sha256(),
                Some(raw_sha),
                "{id}: raw_sha256 preserved"
            );
            assert_eq!(
                snap.profile().map(TarifflerSnapshotProfile::as_str),
                Some(profile_label),
                "{id}: profile preserved"
            );

            let verified = parse_and_verify_axlic_for_product(
                &compiled.envelope_jcs,
                &cp_ring,
                None,
                "aifina",
            )
            .map_err(|e| e.to_string())?;
            assert_eq!(verified.envelope.payload.schema, AXLIC_PAYLOAD_SCHEMA_V1_1);
            assert_eq!(
                verified
                    .envelope
                    .payload
                    .plane_c_tariffler
                    .tariffler_policy_epoch,
                4
            );
        }

        report_rows.push(json!({
            "id": id,
            "profile": profile_label,
            "raw_sha256": raw_sha,
            "raw_len": raw_json.len(),
            "rust_s03c_closed_reader": closed_res.is_ok(),
            "rust_s03c_closed_error": closed_res.as_ref().err().map(ToString::to_string),
            "rust_s03c_extended_reader": ext_res.is_ok(),
            "rust_s03c_extended_error": ext_res.as_ref().err().map(ToString::to_string),
            "rust_s03c_auto_reader": auto_res.is_ok(),
            "rust_s03c_auto_error": auto_res.as_ref().err().cloned(),
            "php_s03b_closed_reader": exp_closed_ok,
            "php_s03b_extended_reader": exp_ext_ok,
            "s03a_baseline_rust_accepted": case["rust_erp_sdk_accepts"].as_bool(),
        }));
    }

    // Explicitly verify the two previously open S03a gaps are now closed fail-closed:
    let extra_row = report_rows
        .iter()
        .find(|r| r["id"] == "y3_closed_paritone_v1_negative_extra_field")
        .ok_or_else(|| "missing extra_field row".to_owned())?;
    assert_eq!(extra_row["rust_s03c_closed_reader"], false);
    assert_eq!(extra_row["rust_s03c_auto_reader"], false);
    assert!(
        extra_row["rust_s03c_closed_error"]
            .as_str()
            .is_some_and(|s| s.contains("scopeKey")),
        "extra field error must name scopeKey: {extra_row}"
    );

    let mixed_row = report_rows
        .iter()
        .find(|r| r["id"] == "y3_mixed_root_negative")
        .ok_or_else(|| "missing mixed_root row".to_owned())?;
    assert_eq!(mixed_row["rust_s03c_closed_reader"], false);
    assert_eq!(mixed_row["rust_s03c_extended_reader"], false);
    assert_eq!(mixed_row["rust_s03c_auto_reader"], false);
    assert!(
        mixed_row["rust_s03c_auto_error"]
            .as_str()
            .is_some_and(|s| s.contains("mixed")),
        "mixed root error must report mixed keys: {mixed_row}"
    );

    println!(
        "S03C_Y3_MATRIX_JSON={}",
        serde_json::to_string(&json!({
            "cases_total": report_rows.len(),
            "cases": report_rows,
        }))
        .map_err(|e| e.to_string())?
    );

    Ok(())
}

#[test]
fn enforces_foreign_product_scope_duplicate_key_untrusted_retry_and_rollback() -> Result<(), String>
{
    let fixture = load_y3_fixture()?;
    let cases = fixture["cases"]
        .as_array()
        .ok_or_else(|| "fixture missing cases".to_owned())?;
    let find_raw = |id: &str| -> Result<&str, String> {
        cases
            .iter()
            .find(|c| c["id"] == id)
            .and_then(|c| c["raw_json"].as_str())
            .ok_or_else(|| format!("missing fixture case {id}"))
    };

    let key_id = fixture["signing_key_id"]
        .as_str()
        .ok_or_else(|| "missing signing_key_id".to_owned())?;
    let pub_b64 = fixture["signing_public_key_b64"]
        .as_str()
        .ok_or_else(|| "missing signing_public_key_b64".to_owned())?;
    let (issuer, cp_ring) = make_issuer(key_id, pub_b64)?;

    let closed_valid_raw = find_raw("y3_closed_paritone_v1_valid")?;
    let closed_opt_raw = find_raw("y3_closed_paritone_v1_with_optional_fields")?;
    let php_valid_raw = find_raw("y3_php_extended_v1_valid")?;

    // 1. Foreign productCode rejected with 403 axioma.license.product_mismatch
    let php_snap = TarifflerSignedSnapshotV1::from_json_with_profile(
        php_valid_raw,
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
    )
    .map_err(|e| e.to_string())?;
    let foreign_err = issuer
        .compile_and_sign(&php_snap, &base_issue_params(Some("airesto")))
        .err()
        .ok_or_else(|| "foreign productCode must fail".to_owned())?;
    assert_eq!(foreign_err.status, 403);
    assert_eq!(foreign_err.code, "axioma.license.product_mismatch");

    // 2. Duplicate escaped key and float literal rejected by scan_json_strict
    let dup_escaped = closed_valid_raw.replace(
        "\"policyEpoch\":4",
        "\"policy\\u0045poch\":4,\"policyEpoch\":4",
    );
    let dup_err = TarifflerSignedSnapshotV1::from_json_with_profile(
        &dup_escaped,
        TarifflerSnapshotProfile::ParitoneClosedV1,
    )
    .err()
    .ok_or_else(|| "duplicate escaped key must fail".to_owned())?;
    assert_eq!(dup_err.code, "axioma.validation.invalid_payload");

    let float_epoch = closed_valid_raw.replace("\"policyEpoch\":4", "\"policyEpoch\":4.0");
    let float_err = TarifflerSignedSnapshotV1::from_json_with_profile(
        &float_epoch,
        TarifflerSnapshotProfile::ParitoneClosedV1,
    )
    .err()
    .ok_or_else(|| "float policyEpoch must fail".to_owned())?;
    assert_eq!(float_err.code, "axioma.validation.invalid_payload");

    // 3. Re-signed php_extended_v1 with mismatched scope_key vs metadata.scope_key fails closed
    let attacker_sk = SigningKey::from_bytes(&[0x55u8; 32]);
    let mut attacker_ring = TrustedKeyRing::empty();
    attacker_ring.insert("trf-y3-resign", attacker_sk.verifying_key());
    let mut resigned: Value = serde_json::from_str(php_valid_raw).map_err(|e| e.to_string())?;
    resigned["key_id"] = json!("trf-y3-resign");
    resigned["payload"]["scope_key"] = json!("venue:ven_99999999999999999999999999");
    let resigned_canon =
        canonicalize_jcs_string(&resigned["payload"]).map_err(|e| e.to_string())?;
    resigned["canonical_json"] = json!(resigned_canon);
    resigned["signature"] =
        json!(B64_STANDARD.encode(attacker_sk.sign(resigned_canon.as_bytes()).to_bytes()));
    let resigned_raw = serde_json::to_string(&resigned).map_err(|e| e.to_string())?;
    let mirror_err = TarifflerSignedSnapshotV1::from_json_with_profile(
        &resigned_raw,
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
    )
    .err()
    .ok_or_else(|| "re-signed metadata scope_key mismatch must fail".to_owned())?;
    assert!(
        mirror_err.detail.contains("metadata.scope_key"),
        "expected metadata.scope_key mismatch error, got: {}",
        mirror_err.detail
    );

    // 4. Untrusted key_id rejected fail-closed with 403
    let empty_issuer = AxlicIssuerService::new(
        ISSUER_KEY_ID,
        SigningKey::from_bytes(&ISSUER_SEED),
        TrustedKeyRing::empty(),
    );
    let untrusted_err = empty_issuer
        .compile_and_sign(&php_snap, &base_issue_params(Some("aifina")))
        .err()
        .ok_or_else(|| "untrusted key must fail".to_owned())?;
    assert_eq!(untrusted_err.status, 403);

    // 5. Re-read original after failures (retry safety, no state mutation)
    let orig_reloaded = TarifflerSignedSnapshotV1::from_json_with_profile(
        php_valid_raw,
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
    )
    .map_err(|e| e.to_string())?;
    assert_eq!(orig_reloaded.raw_bytes(), Some(php_valid_raw));
    assert_eq!(orig_reloaded.raw_sha256(), php_snap.raw_sha256());
    assert_eq!(orig_reloaded.payload.policy_epoch, 4);
    assert_eq!(
        orig_reloaded.payload.scope_key.as_deref(),
        Some("venue:ven_01JEC9M4R8W2X7K5N3P6Q1V8YZ")
    );

    // 6. Rollback check: closed_v1 without productCode compiles into legacy `.axlic` v1 and
    //    verifies cleanly under AxlicVerifyOptions::legacy_v1_unscoped()
    let closed_snap = TarifflerSignedSnapshotV1::from_json_with_profile(
        closed_valid_raw,
        TarifflerSnapshotProfile::ParitoneClosedV1,
    )
    .map_err(|e| e.to_string())?;
    let legacy_compiled = issuer
        .compile_and_sign(&closed_snap, &base_issue_params(None))
        .map_err(|e| e.to_string())?;
    assert_eq!(
        legacy_compiled.envelope.payload.schema,
        AXLIC_PAYLOAD_SCHEMA_V1
    );
    let legacy_verified = parse_and_verify_axlic_with_options(
        &legacy_compiled.envelope_jcs,
        &cp_ring,
        None,
        AxlicVerifyOptions::legacy_v1_unscoped(),
    )
    .map_err(|e| e.to_string())?;
    assert_eq!(
        legacy_verified.envelope.payload.account_id,
        "ten_01JEC9Q7K1M4N8P2R6S9T3V5WX"
    );

    // 7. Cross-format equivalence between closed_with_optional and php_extended on shared claims
    let closed_opt_snap = TarifflerSignedSnapshotV1::from_json_with_profile(
        closed_opt_raw,
        TarifflerSnapshotProfile::ParitoneClosedV1,
    )
    .map_err(|e| e.to_string())?;
    assert_eq!(
        closed_opt_snap.payload.product_code,
        orig_reloaded.payload.product_code
    );
    assert_eq!(
        closed_opt_snap.payload.account_id,
        orig_reloaded.payload.account_id
    );
    assert_eq!(
        closed_opt_snap.payload.assignment_revision_id,
        orig_reloaded.payload.assignment_revision_id
    );
    assert_eq!(
        closed_opt_snap.payload.policy_epoch,
        orig_reloaded.payload.policy_epoch
    );
    assert_eq!(
        closed_opt_snap.payload.funding_mode,
        orig_reloaded.payload.funding_mode
    );
    assert_eq!(
        closed_opt_snap.payload.active_slots,
        orig_reloaded.payload.active_slots
    );
    assert_eq!(
        closed_opt_snap.payload.slot_paid_through,
        orig_reloaded.payload.slot_paid_through
    );

    // 8. Expiry prohibition preserved across EntitlementStateMachine (active vs past grace)
    let compiled_php = issuer
        .compile_and_sign(&orig_reloaded, &base_issue_params(Some("aifina")))
        .map_err(|e| e.to_string())?;
    let active_now = parse_iso_utc_epoch_secs("2026-12-25T10:00:00Z").map_err(|e| e.to_string())?;
    let expired_now =
        parse_iso_utc_epoch_secs("2028-01-15T00:00:00Z").map_err(|e| e.to_string())?;

    let active_eval = EntitlementStateMachine::evaluate_state(&EntitlementEvaluationInput {
        payload: &compiled_php.envelope.payload,
        now_secs: active_now,
        expected_instance_id: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WX"),
        local_hw_traits: None,
        clock_input: ClockAnchorCheckInput {
            os_now_epoch_secs: active_now,
            stored_hwm_epoch_secs: active_now - 60,
            signed_receipt_utc_secs: None,
            journal_max_posted_secs: None,
            lic_state_updated_secs: None,
            envelope_clock_anchor_secs: Some(
                compiled_php
                    .envelope
                    .payload
                    .plane_a_instance
                    .monotonic_clock_anchor_epoch_sec,
            ),
            monotonic_timer_sample: None,
            persisted_tamper_detected: false,
        },
        persisted_conflict_quarantine: false,
        over_quota_demoted: false,
        all_paid_periods_closed: true,
    })
    .map_err(|e| e.to_string())?;
    assert_eq!(active_eval.plane_a_state, PlaneAState::Valid);
    assert_eq!(active_eval.mode, EntitlementMode::Active);

    let expired_eval = EntitlementStateMachine::evaluate_state(&EntitlementEvaluationInput {
        payload: &compiled_php.envelope.payload,
        now_secs: expired_now,
        expected_instance_id: Some("inst_01JEC9Q7K1M4N8P2R6S9T3V5WX"),
        local_hw_traits: None,
        clock_input: ClockAnchorCheckInput {
            os_now_epoch_secs: expired_now,
            stored_hwm_epoch_secs: expired_now - 60,
            signed_receipt_utc_secs: None,
            journal_max_posted_secs: None,
            lic_state_updated_secs: None,
            envelope_clock_anchor_secs: Some(
                compiled_php
                    .envelope
                    .payload
                    .plane_a_instance
                    .monotonic_clock_anchor_epoch_sec,
            ),
            monotonic_timer_sample: None,
            persisted_tamper_detected: false,
        },
        persisted_conflict_quarantine: false,
        over_quota_demoted: false,
        all_paid_periods_closed: true,
    })
    .map_err(|e| e.to_string())?;
    assert_eq!(expired_eval.plane_a_state, PlaneAState::ReadOnlyExpired);
    assert_eq!(expired_eval.mode, EntitlementMode::ExpiredReadExportOnly);

    // 9. Sanity check: expired_at <= issued_at inside php_extended_v1 fails closed on parse
    let mut inverted: Value = serde_json::from_str(php_valid_raw).map_err(|e| e.to_string())?;
    inverted["payload"]["expires_at"] = json!("2026-12-03T18:00:00.000000Z");
    let inv_jcs = canonicalize_jcs_bytes(&inverted["payload"]).map_err(|e| e.to_string())?;
    inverted["canonical_json"] = json!(String::from_utf8(inv_jcs).map_err(|e| e.to_string())?);
    let inv_raw = serde_json::to_string(&inverted).map_err(|e| e.to_string())?;
    let inv_err = TarifflerSignedSnapshotV1::from_json_with_profile(
        &inv_raw,
        TarifflerSnapshotProfile::TarifflerPhpExtendedV1,
    )
    .err()
    .ok_or_else(|| "expires_at <= issued_at must fail".to_owned())?;
    assert!(
        inv_err.detail.contains("expires_at"),
        "expected expires_at validation error, got: {}",
        inv_err.detail
    );

    Ok(())
}
