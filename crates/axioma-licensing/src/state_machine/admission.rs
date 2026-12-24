use super::*;
use crate::op_registry::{
    ADMISSION_PROFILE_VERSION_V1, AdmissionEntryPoint, is_known_command_key,
    is_known_http_operation,
};

/// Normalized admission decision captured at a single entry point (`HTTP`, `CommandBus`, or `Bridge`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryPointAdmissionDecision {
    /// Entry point that produced this decision.
    pub entry_point: AdmissionEntryPoint,
    /// Rule profile version used to evaluate this decision.
    pub profile_version: String,
    /// Effective license class selected for this operation.
    pub class: OperationLicenseClass,
    /// Whether the operation matched an explicit rule rather than a wildcard fallback.
    pub matched_explicit_rule: bool,
    /// Whether a concrete handler exists for this operation.
    pub handler_available: bool,
    /// Whether the caller role is allowed to execute this operation.
    pub role_allowed: bool,
    /// Evaluated license entitlement mode.
    pub license_mode: EntitlementMode,
    /// Evaluated Plane A state.
    pub plane_a_state: PlaneAState,
    /// Bound license envelope sequence / admission epoch when present.
    pub admission_epoch: Option<i64>,
    /// Final admission outcome (`true` means execution may proceed).
    pub allowed: bool,
    /// Exact rejection `ProblemDetails.code` when `allowed == false`.
    pub reason_code: Option<String>,
}

/// Shared input evaluated identically across `HTTP`, `CommandBus`, and `Bridge`.
#[derive(Debug, Clone)]
pub struct AdmissionComparisonRequest<'a> {
    /// Candidate profile version label under shadow comparison.
    pub candidate_profile_version: &'a str,
    /// Command key evaluated by `CommandBus` and `Bridge`.
    pub command_key: &'a str,
    /// HTTP method evaluated by the API barrier.
    pub http_method: &'a str,
    /// HTTP path evaluated by the API barrier.
    pub http_path: &'a str,
    /// Optional server-derived accounting period (`YYYY-MM`).
    pub target_period_ym: Option<&'a str>,
    /// Whether an open `close_run` exists for statutory completion.
    pub has_open_close_run: bool,
    /// Optional `.atcp` package publish timestamp for Plane B checks.
    pub package_published_at_secs: Option<i64>,
    /// Active TKS organization count for Plane B checks.
    pub active_tks_orgs_count: u32,
    /// Expected legacy license admission epoch.
    pub admission_epoch: Option<i64>,
    /// Whether a concrete handler is registered for the operation.
    pub handler_available: bool,
    /// Whether the caller role permits the operation.
    pub role_allowed: bool,
}

/// Single divergence blocking replacement of the active admission profile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AdmissionMismatch {
    /// Entry point where the mismatch occurred.
    pub entry_point: AdmissionEntryPoint,
    /// Divergent field name (`class`, `allowed`, `reason_code`, `plane_a_state`, `license_mode`, `admission_epoch`, `matched_explicit_rule`).
    pub field: &'static str,
    /// Legacy baseline decision value.
    pub legacy_value: String,
    /// Candidate profile decision value.
    pub candidate_value: String,
}

/// Result of shadow-comparing a candidate admission profile against legacy v1 across all three entry points.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreeEntryAdmissionComparison {
    /// Candidate profile version evaluated.
    pub candidate_profile_version: String,
    /// `true` only when HTTP, CommandBus, and Bridge match the legacy decision on every field.
    pub safe_to_promote: bool,
    /// Selected active profile (`candidate` when safe, otherwise fail-closed rollback to `ADMISSION_PROFILE_VERSION_V1`).
    pub selected_profile_version: String,
    /// Legacy decisions ordered `[Http, CommandBus, Bridge]`.
    pub legacy_decisions: [EntryPointAdmissionDecision; 3],
    /// Candidate decisions ordered `[Http, CommandBus, Bridge]`.
    pub candidate_decisions: [EntryPointAdmissionDecision; 3],
    /// All detected mismatches blocking promotion.
    pub mismatches: Vec<AdmissionMismatch>,
}

/// Candidate decision override returned for shadow comparison against legacy v1.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CandidateClassification {
    /// Candidate license class.
    pub class: OperationLicenseClass,
    /// Whether candidate matched an explicit rule.
    pub matched_explicit_rule: bool,
    /// Candidate admission epoch (`None` if unbound).
    pub admission_epoch: Option<i64>,
}

impl EntitlementStateMachine {
    /// Evaluates one normalized admission decision preserving missing-handler and role checks
    /// independently from license state.
    #[allow(clippy::too_many_arguments)]
    #[must_use]
    pub fn evaluate_entry_point_decision(
        eval_res: &EntitlementEvaluationResult,
        entry_point: AdmissionEntryPoint,
        profile_version: &str,
        class: OperationLicenseClass,
        matched_explicit_rule: bool,
        target_period_ym: Option<&str>,
        has_open_close_run: bool,
        package_published_at_secs: Option<i64>,
        active_tks_orgs_count: u32,
        admission_epoch: Option<i64>,
        handler_available: bool,
        role_allowed: bool,
    ) -> EntryPointAdmissionDecision {
        let (allowed, reason_code) = if !handler_available {
            (false, Some("axioma.command.handler_missing".to_owned()))
        } else if !role_allowed {
            (false, Some("axioma.authz.forbidden".to_owned()))
        } else {
            match Self::check_operation_admission(
                eval_res,
                class,
                target_period_ym,
                has_open_close_run,
                package_published_at_secs,
                active_tks_orgs_count,
            ) {
                Ok(()) => (true, None),
                Err(problem) => (false, Some(problem.code)),
            }
        };
        EntryPointAdmissionDecision {
            entry_point,
            profile_version: profile_version.to_owned(),
            class,
            matched_explicit_rule,
            handler_available,
            role_allowed,
            license_mode: eval_res.mode,
            plane_a_state: eval_res.plane_a_state,
            admission_epoch,
            allowed,
            reason_code,
        }
    }

    /// Shadow-compares a candidate profile against legacy `ADMISSION_PROFILE_VERSION_V1` across
    /// HTTP, `CommandBus`, and `Bridge`. Any mismatch in class, allowance, reason code, scope,
    /// license state, explicit-rule flag, or epoch blocks promotion and retains v1.
    #[must_use]
    pub fn compare_three_entry_admission(
        eval_res: &EntitlementEvaluationResult,
        req: &AdmissionComparisonRequest<'_>,
        candidate_classify: impl Fn(AdmissionEntryPoint, &str, &str, &str) -> CandidateClassification,
    ) -> ThreeEntryAdmissionComparison {
        let http_legacy = classify_http_operation(req.http_method, req.http_path);
        let http_legacy_known = is_known_http_operation(req.http_method, req.http_path);
        let cmd_legacy = classify_command_operation(req.command_key);
        let cmd_legacy_known = is_known_command_key(req.command_key);

        let eval_legacy = |ep, class, known| {
            Self::evaluate_entry_point_decision(
                eval_res,
                ep,
                ADMISSION_PROFILE_VERSION_V1,
                class,
                known,
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                req.admission_epoch,
                req.handler_available,
                req.role_allowed,
            )
        };
        let legacy_decisions = [
            eval_legacy(AdmissionEntryPoint::Http, http_legacy, http_legacy_known),
            eval_legacy(
                AdmissionEntryPoint::CommandBus,
                cmd_legacy,
                cmd_legacy_known,
            ),
            eval_legacy(AdmissionEntryPoint::Bridge, cmd_legacy, cmd_legacy_known),
        ];

        let eval_cand = |ep| {
            let cand = candidate_classify(ep, req.http_method, req.http_path, req.command_key);
            Self::evaluate_entry_point_decision(
                eval_res,
                ep,
                req.candidate_profile_version,
                cand.class,
                cand.matched_explicit_rule,
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                cand.admission_epoch,
                req.handler_available,
                req.role_allowed,
            )
        };
        let candidate_decisions = [
            eval_cand(AdmissionEntryPoint::Http),
            eval_cand(AdmissionEntryPoint::CommandBus),
            eval_cand(AdmissionEntryPoint::Bridge),
        ];

        let mut mismatches = Vec::new();
        for (legacy, cand) in legacy_decisions.iter().zip(candidate_decisions.iter()) {
            let ep = legacy.entry_point;
            if legacy.class != cand.class {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "class",
                    legacy_value: format!("{:?}", legacy.class),
                    candidate_value: format!("{:?}", cand.class),
                });
            }
            if legacy.matched_explicit_rule != cand.matched_explicit_rule {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "matched_explicit_rule",
                    legacy_value: legacy.matched_explicit_rule.to_string(),
                    candidate_value: cand.matched_explicit_rule.to_string(),
                });
            }
            if legacy.allowed != cand.allowed {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "allowed",
                    legacy_value: legacy.allowed.to_string(),
                    candidate_value: cand.allowed.to_string(),
                });
            }
            if legacy.reason_code != cand.reason_code {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "reason_code",
                    legacy_value: format!("{:?}", legacy.reason_code),
                    candidate_value: format!("{:?}", cand.reason_code),
                });
            }
            if legacy.plane_a_state != cand.plane_a_state {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "plane_a_state",
                    legacy_value: legacy.plane_a_state.as_sql_str().to_owned(),
                    candidate_value: cand.plane_a_state.as_sql_str().to_owned(),
                });
            }
            if legacy.license_mode != cand.license_mode {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "license_mode",
                    legacy_value: format!("{:?}", legacy.license_mode),
                    candidate_value: format!("{:?}", cand.license_mode),
                });
            }
            if legacy.admission_epoch != cand.admission_epoch {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "admission_epoch",
                    legacy_value: format!("{:?}", legacy.admission_epoch),
                    candidate_value: format!("{:?}", cand.admission_epoch),
                });
            }
        }

        let safe_to_promote = mismatches.is_empty();
        let selected_profile_version = if safe_to_promote {
            req.candidate_profile_version.to_owned()
        } else {
            ADMISSION_PROFILE_VERSION_V1.to_owned()
        };
        ThreeEntryAdmissionComparison {
            candidate_profile_version: req.candidate_profile_version.to_owned(),
            safe_to_promote,
            selected_profile_version,
            legacy_decisions,
            candidate_decisions,
            mismatches,
        }
    }
}

impl EntitlementStateMachine {
    /// Checks whether `op` is permitted under `eval_res`.
    /// Uses `target_period_ym` (server-derived from DB/command business date) and `has_open_close_run`
    /// (from `lic_close_run_admission`) for `LEGACY_STATUTORY_COMPLETION`.
    pub fn check_operation_admission(
        eval_res: &EntitlementEvaluationResult,
        op: OperationLicenseClass,
        target_period_ym: Option<&str>,
        has_open_close_run: bool,
        package_published_at_secs: Option<i64>,
        active_tks_orgs_count: u32,
    ) -> Result<(), ProblemDetails> {
        if matches!(op, OperationLicenseClass::EntitlementDiagnostics) {
            return Ok(());
        }

        if eval_res.plane_a_state == PlaneAState::TamperFailClosed {
            return Err(ProblemDetails::from_code(
                "axioma.license.clock_rollback_detected",
                format!(
                    "TAMPER_FAIL_CLOSED ({}): all operations locked pending clock sync / valid re-activation",
                    eval_res.reason_code
                ),
            )
            .with_violations(vec![ProblemViolation {
                field: "planeAState".to_owned(),
                code: "TAMPER_FAIL_CLOSED".to_owned(),
                message: "Node is in TAMPER_FAIL_CLOSED state.".to_owned(),
            }]));
        }

        match op {
            OperationLicenseClass::EntitlementDiagnostics
            | OperationLicenseClass::ReadOrExport
            | OperationLicenseClass::LicenseActivation
            | OperationLicenseClass::ControlPlaneNonCommercial => Ok(()),

            OperationLicenseClass::InstalledPackTaxCalculation => {
                // INV-REGC-9: installed .atcp packs compute indefinitely even if Plane B updatesUntil expired,
                // as long as Plane A is not read-only expired/quarantined.
                match eval_res.mode {
                    EntitlementMode::Active | EntitlementMode::GraceFull => {
                        ThreePlaneEvaluator::require_slot(
                            &eval_res.verdict.plane_c,
                            "app:accounting",
                        )
                    }
                    EntitlementMode::LegacyStatutoryCompletion => {
                        check_statutory_period(eval_res, None, target_period_ym, has_open_close_run)
                    }
                    EntitlementMode::ExpiredReadExportOnly
                    | EntitlementMode::ReadOnlyDeterministic => Err(read_only_grace_expired(
                        eval_res,
                        "commercial writes paused in read-only mode; reads & exports remain 200 OK",
                    )),
                }
            }

            OperationLicenseClass::PlaneBCloudDownloadOrTks => {
                match eval_res.mode {
                    EntitlementMode::Active | EntitlementMode::GraceFull => {}
                    _ => {
                        return Err(read_only_grace_expired(
                            eval_res,
                            "Plane A license expired; Plane B cloud downloads/TKS blocked (offline XML/PDF417 export remains 200 OK)",
                        ));
                    }
                }
                let is_tks = package_published_at_secs.is_none();
                ThreePlaneEvaluator::require_plane_b_for_download_or_tks(
                    &eval_res.verdict.plane_b,
                    package_published_at_secs,
                    is_tks,
                    active_tks_orgs_count,
                )
            }

            OperationLicenseClass::StatutoryCompletion { slot_hint } => match eval_res.mode {
                EntitlementMode::Active | EntitlementMode::GraceFull => {
                    if let Some(slot) = slot_hint {
                        if eval_res.verdict.plane_c.active_slots.contains(slot) {
                            return Ok(());
                        }
                        return check_slot_paid_through_fallback(
                            eval_res,
                            slot,
                            target_period_ym,
                            has_open_close_run,
                        );
                    }
                    ThreePlaneEvaluator::require_slot(&eval_res.verdict.plane_c, "app:accounting")
                }
                EntitlementMode::LegacyStatutoryCompletion => check_statutory_period(
                    eval_res,
                    slot_hint,
                    target_period_ym,
                    has_open_close_run,
                ),
                EntitlementMode::ExpiredReadExportOnly | EntitlementMode::ReadOnlyDeterministic => {
                    Err(read_only_grace_expired(
                        eval_res,
                        "statutory completion window closed; reads & exports remain 200 OK",
                    ))
                }
            },

            OperationLicenseClass::SlotScopedMutation { required_slot } => match eval_res.mode {
                EntitlementMode::Active | EntitlementMode::GraceFull => {
                    ThreePlaneEvaluator::require_slot(&eval_res.verdict.plane_c, required_slot)
                }
                EntitlementMode::LegacyStatutoryCompletion
                | EntitlementMode::ExpiredReadExportOnly
                | EntitlementMode::ReadOnlyDeterministic => {
                    if !eval_res
                        .verdict
                        .plane_c
                        .active_slots
                        .contains(required_slot)
                    {
                        return ThreePlaneEvaluator::require_slot(
                            &eval_res.verdict.plane_c,
                            required_slot,
                        );
                    }
                    Err(read_only_grace_expired(
                        eval_res,
                        "new operational mutations blocked after grace expiration; reads & exports remain 200 OK",
                    ))
                }
            },

            OperationLicenseClass::StandardCommercialMutation => match eval_res.mode {
                EntitlementMode::Active | EntitlementMode::GraceFull => {
                    ThreePlaneEvaluator::require_slot(&eval_res.verdict.plane_c, "app:accounting")
                }
                EntitlementMode::LegacyStatutoryCompletion
                | EntitlementMode::ExpiredReadExportOnly
                | EntitlementMode::ReadOnlyDeterministic => Err(read_only_grace_expired(
                    eval_res,
                    "new primary operational mutations blocked after grace expiration; reads & exports remain 200 OK",
                )),
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::envelope_codec::{InstanceContour, LeaseMode};
    use crate::op_registry::{resolve_command_profile_rule, resolve_http_profile_rule};
    use crate::three_plane_evaluator::{PlaneAVerdict, PlaneBVerdict, PlaneCVerdict};
    use std::collections::BTreeSet;

    fn eval_fixture(
        plane_a_state: PlaneAState,
        mode: EntitlementMode,
        contour: InstanceContour,
        paid_through_period: Option<&str>,
        slots: &[&str],
    ) -> EntitlementEvaluationResult {
        EntitlementEvaluationResult {
            plane_a_state,
            mode,
            next_clock_hwm_secs: 1_774_000_000,
            verdict: ThreePlaneVerdict {
                plane_a: PlaneAVerdict {
                    contour,
                    lease_mode: LeaseMode::Perpetual,
                    expires_at_epoch_secs: Some(1_775_000_000),
                    grace_until_epoch_secs: Some(1_775_500_000),
                    warn_from_epoch_secs: None,
                    paid_through_period: paid_through_period.map(str::to_owned),
                    hub_identity_pub_key: None,
                    online_lease_until_epoch_secs: None,
                    activation_hold_until_epoch_secs: None,
                    rebind_lineage_parent: None,
                    hw_matched_count: Some(5),
                    hw_drift: false,
                    hw_mismatched_traits: vec![],
                },
                plane_b: PlaneBVerdict {
                    updates_until_epoch_secs: 1_775_000_000,
                    updates_expired: false,
                    stale_pack_read_write_allowed: true,
                    delivery_channel: "offline_xml_pdf417_only".to_owned(),
                    tks_submission_orgs_quota: 0,
                },
                plane_c: PlaneCVerdict {
                    tariffler_policy_epoch: 1,
                    active_slots: slots
                        .iter()
                        .map(|s| (*s).to_owned())
                        .collect::<BTreeSet<_>>(),
                    slot_paid_through: BTreeMap::new(),
                    max_active_orgs: None,
                    max_concurrent_seats: None,
                    max_active_venues: None,
                    max_storage_bytes: 0,
                    monthly_ai_credits_minor: 0,
                    extra_quotas: BTreeMap::new(),
                    scope_key: None,
                    scope_attrs: BTreeMap::new(),
                },
            },
            reason_code: plane_a_state.as_sql_str().to_owned(),
        }
    }

    fn exact_legacy_candidate(
        ep: AdmissionEntryPoint,
        method: &str,
        path: &str,
        cmd: &str,
    ) -> CandidateClassification {
        let rule = match ep {
            AdmissionEntryPoint::Http => resolve_http_profile_rule(method, path),
            AdmissionEntryPoint::CommandBus | AdmissionEntryPoint::Bridge => {
                resolve_command_profile_rule(ep, cmd)
            }
        };
        CandidateClassification {
            class: rule.class,
            matched_explicit_rule: rule.matched_explicit_rule,
            admission_epoch: Some(7),
        }
    }

    #[test]
    fn h14_three_entry_matrix_matches_across_active_autonomous_and_expired_modes() {
        let active = eval_fixture(
            PlaneAState::Valid,
            EntitlementMode::Active,
            InstanceContour::CorpHolding,
            Some("2026-03"),
            &["app:accounting"],
        );
        let autonomous = eval_fixture(
            PlaneAState::LegacyStatutoryCompletion,
            EntitlementMode::LegacyStatutoryCompletion,
            InstanceContour::OnpremEnterprise,
            Some("2026-03"),
            &["app:accounting"],
        );
        let expired = eval_fixture(
            PlaneAState::ReadOnlyExpired,
            EntitlementMode::ExpiredReadExportOnly,
            InstanceContour::OnpremEnterprise,
            None,
            &["app:accounting"],
        );

        let ops = [
            // (label, method, path, cmd, target_period, open_close, handler_ok, role_ok, expected_known, active_ok, auto_ok, expired_ok)
            (
                "export",
                "GET",
                "/api/v1/reports/export/xlsx",
                "reports.export_xlsx",
                None,
                false,
                true,
                true,
                true,
                true,
                true,
                true,
            ),
            (
                "tax_calc",
                "POST",
                "/api/v1/tax/calculations/run",
                "tax.calculation.run",
                Some("2026-03"),
                false,
                true,
                true,
                true,
                true,
                true,
                false,
            ),
            (
                "complete_started_period",
                "POST",
                "/api/v1/ledger/periods/2026-03/close",
                "ledger.month_close.run",
                Some("2026-03"),
                true,
                true,
                true,
                true,
                true,
                true,
                false,
            ),
            (
                "start_new_period",
                "POST",
                "/api/v1/ledger/periods/2026-04/open",
                "ledger.month_close.run",
                Some("2026-04"),
                false,
                true,
                true,
                true,
                true,
                false,
                false,
            ),
            (
                "red_storno",
                "POST",
                "/api/v1/ledger/entries/1/red-storno",
                "ledger.red_storno",
                Some("2026-03"),
                false,
                true,
                true,
                true,
                true,
                true,
                false,
            ),
            (
                "payroll_run_post",
                "POST",
                "/api/v1/payroll/runs/post",
                "payroll.run.post",
                Some("2026-03"),
                false,
                true,
                true,
                false, // HTTP route falls through wildcard while command key is explicit
                true,
                false,
                false,
            ),
            (
                "unknown_key_missing_handler",
                "POST",
                "/api/v1/unknown/op",
                "unknown.unregistered.op",
                Some("2026-03"),
                false,
                false,
                true,
                false,
                false,
                false,
                false,
            ),
        ];

        for (state_idx, state) in [&active, &autonomous, &expired].into_iter().enumerate() {
            for (
                label,
                method,
                path,
                cmd,
                period,
                open_close,
                handler_ok,
                role_ok,
                http_known,
                act_ok,
                auto_ok,
                exp_ok,
            ) in ops
            {
                let expected_ok = match state_idx {
                    0 => act_ok,
                    1 => auto_ok,
                    _ => exp_ok,
                };
                let req = AdmissionComparisonRequest {
                    candidate_profile_version: "axioma.admission.v2-shadow",
                    command_key: cmd,
                    http_method: method,
                    http_path: path,
                    target_period_ym: period,
                    has_open_close_run: open_close,
                    package_published_at_secs: None,
                    active_tks_orgs_count: 0,
                    admission_epoch: Some(7),
                    handler_available: handler_ok,
                    role_allowed: role_ok,
                };
                let cmp = EntitlementStateMachine::compare_three_entry_admission(
                    state,
                    &req,
                    exact_legacy_candidate,
                );
                assert!(
                    cmp.safe_to_promote,
                    "{label} state={state_idx} unexpected mismatch: {:?}",
                    cmp.mismatches
                );
                assert_eq!(cmp.selected_profile_version, "axioma.admission.v2-shadow");
                assert_eq!(cmp.legacy_decisions[0].matched_explicit_rule, http_known);
                for decision in &cmp.legacy_decisions {
                    assert_eq!(
                        decision.allowed, expected_ok,
                        "{label} state={state_idx} entry={:?}",
                        decision.entry_point
                    );
                }
                if !handler_ok {
                    assert!(cmp.legacy_decisions.iter().all(|d| {
                        d.reason_code.as_deref() == Some("axioma.command.handler_missing")
                    }));
                    assert!(!cmp.legacy_decisions[1].matched_explicit_rule);
                }
            }
        }
    }

    #[test]
    fn h14_mismatch_in_reason_scope_or_epoch_blocks_promotion_and_preserves_role_denial() {
        let expired = eval_fixture(
            PlaneAState::ReadOnlyExpired,
            EntitlementMode::ExpiredReadExportOnly,
            InstanceContour::OnpremEnterprise,
            None,
            &["app:accounting"],
        );
        let active = eval_fixture(
            PlaneAState::Valid,
            EntitlementMode::Active,
            InstanceContour::CorpHolding,
            Some("2026-03"),
            &["app:accounting"],
        );

        // 1. Widening HTTP POST export (as aifina-store-pg downgrades non-GET ReadOrExport) or widening payroll.run.post blocks promotion.
        let payroll_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-bad-payroll",
            command_key: "payroll.run.post",
            http_method: "POST",
            http_path: "/api/v1/payroll/runs/post",
            target_period_ym: Some("2026-03"),
            has_open_close_run: false,
            package_published_at_secs: None,
            active_tks_orgs_count: 0,
            admission_epoch: Some(7),
            handler_available: true,
            role_allowed: true,
        };
        let bad_reason = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = exact_legacy_candidate(ep, method, path, cmd);
                if ep == AdmissionEntryPoint::Bridge {
                    c.class = OperationLicenseClass::ReadOrExport;
                }
                c
            },
        );
        assert!(!bad_reason.safe_to_promote);
        assert_eq!(
            bad_reason.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            bad_reason
                .mismatches
                .iter()
                .any(|m| m.entry_point == AdmissionEntryPoint::Bridge && m.field == "reason_code")
        );

        // 2. Epoch mismatch blocks promotion even when allowance matches.
        let bad_epoch = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = exact_legacy_candidate(ep, method, path, cmd);
                c.admission_epoch = Some(8);
                c
            },
        );
        assert!(!bad_epoch.safe_to_promote);
        assert_eq!(
            bad_epoch.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            bad_epoch
                .mismatches
                .iter()
                .all(|m| m.field == "admission_epoch")
        );

        // 3. Reclassifying unknown key as explicit rule blocks promotion (scope drift).
        let unknown_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-bad-unknown",
            command_key: "unknown.unregistered.op",
            http_method: "POST",
            http_path: "/api/v1/unknown/op",
            target_period_ym: None,
            has_open_close_run: false,
            package_published_at_secs: None,
            active_tks_orgs_count: 0,
            admission_epoch: Some(7),
            handler_available: true,
            role_allowed: false,
        };
        let bad_scope = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &unknown_req,
            |ep, method, path, cmd| {
                let mut c = exact_legacy_candidate(ep, method, path, cmd);
                if ep == AdmissionEntryPoint::CommandBus {
                    c.matched_explicit_rule = true;
                }
                c
            },
        );
        assert!(!bad_scope.safe_to_promote);
        assert_eq!(
            bad_scope.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            bad_scope
                .legacy_decisions
                .iter()
                .all(|d| !d.allowed && d.reason_code.as_deref() == Some("axioma.authz.forbidden"))
        );

        // 4. POST export HTTP override mismatch caught cleanly (mirrors aifina-store-pg behavior).
        let post_export_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-post-export-guard",
            command_key: "reports.export_xlsx",
            http_method: "POST",
            http_path: "/api/v1/reports/export/xlsx",
            target_period_ym: None,
            has_open_close_run: false,
            package_published_at_secs: None,
            active_tks_orgs_count: 0,
            admission_epoch: Some(7),
            handler_available: true,
            role_allowed: true,
        };
        let post_export_cmp = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &post_export_req,
            |ep, method, path, cmd| {
                let mut c = exact_legacy_candidate(ep, method, path, cmd);
                if ep == AdmissionEntryPoint::Http && !matches!(method, "GET" | "HEAD") {
                    c.class = OperationLicenseClass::StandardCommercialMutation;
                }
                c
            },
        );
        assert!(!post_export_cmp.safe_to_promote);
        assert_eq!(
            post_export_cmp.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            post_export_cmp
                .mismatches
                .iter()
                .any(|m| m.entry_point == AdmissionEntryPoint::Http && m.field == "allowed")
        );

        // 5. Retry after rollback with compatible profile succeeds cleanly.
        let retry_ok = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &payroll_req,
            exact_legacy_candidate,
        );
        assert!(retry_ok.safe_to_promote);
        assert_eq!(
            retry_ok.selected_profile_version,
            "axioma.admission.v2-bad-payroll"
        );
    }
}
