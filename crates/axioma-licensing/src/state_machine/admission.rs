use super::*;
use crate::op_registry::{
    ADMISSION_PROFILE_VERSION_V1, AdmissionEntryPoint, is_known_command_key,
    is_known_http_operation, payroll_write_class,
};

/// Explicit license admission scope compared independently from class and explicit-rule flags.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AdmissionScope {
    /// Optional scope key from `plane_c.scope_key`.
    pub scope_key: Option<String>,
    /// Optional qualifying attributes from `plane_c.scope_attrs`.
    pub scope_attrs: BTreeMap<String, String>,
}

impl AdmissionScope {
    /// Extracts the evaluated Plane C license scope from `eval_res`.
    #[must_use]
    pub fn from_eval(eval_res: &EntitlementEvaluationResult) -> Self {
        Self {
            scope_key: eval_res.verdict.plane_c.scope_key.clone(),
            scope_attrs: eval_res.verdict.plane_c.scope_attrs.clone(),
        }
    }
}

/// Legacy consumer entry-point semantics captured for baseline shadow comparisons.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LegacyEntryPointSemantics {
    /// Whether HTTP downgrades non-`GET`/`HEAD` `ReadOrExport` routes to
    /// `StandardCommercialMutation` (as `aifina-store-pg` `enforce_http_admission` does).
    pub http_downgrades_non_get_read_or_export: bool,
    /// Whether Bridge bypasses license lookup for `ReadOrExport`, `EntitlementDiagnostics`, and
    /// `ControlPlaneNonCommercial`, returning `admission_epoch = None`
    /// (as `aifina-client-bridge` `SqliteLocalCommandBus::admit` does).
    pub bridge_bypasses_non_commercial_without_epoch: bool,
    /// Whether CommandBus and Bridge resolve `payroll_write_class` and record the
    /// `payroll.engine_mode` side effect when admitted.
    pub command_entries_apply_payroll_engine_mode: bool,
    /// Whether HTTP skips license lookup (`admission_epoch = None`) for diagnostics, activation,
    /// and control-plane non-commercial routes.
    pub http_skips_epoch_for_non_commercial: bool,
    /// Whether CommandBus skips license lookup (`admission_epoch = None`) for license activation
    /// and control-plane non-commercial commands.
    pub command_bus_skips_epoch_for_activation_and_control: bool,
}

impl LegacyEntryPointSemantics {
    /// Semantics pinned to consumer `aifina@7cf50438d54071c21835021ff4ec6414e870c3c1`
    /// (`aifina-store-pg`, `aifina-store-sqlite`, `aifina-client-bridge`).
    #[must_use]
    pub const fn aifina_pinned_v1() -> Self {
        Self {
            http_downgrades_non_get_read_or_export: true,
            bridge_bypasses_non_commercial_without_epoch: true,
            command_entries_apply_payroll_engine_mode: true,
            http_skips_epoch_for_non_commercial: true,
            command_bus_skips_epoch_for_activation_and_control: true,
        }
    }
}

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
    /// Actual license admission scope (`scope_key` and `scope_attrs`).
    pub scope: AdmissionScope,
    /// Bound license envelope sequence / admission epoch when present.
    pub admission_epoch: Option<i64>,
    /// Optional admission side effect (e.g. `payroll.engine_mode=M1_LITE` / `ZUP_FULL`).
    pub side_effect: Option<String>,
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
    /// Divergent field name (`class`, `matched_explicit_rule`, `handler_available`, `role_allowed`, `allowed`, `reason_code`, `plane_a_state`, `license_mode`, `scope_key`, `scope_attrs`, `admission_epoch`, `side_effect`).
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
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CandidateClassification {
    /// Candidate license class.
    pub class: OperationLicenseClass,
    /// Whether candidate matched an explicit rule.
    pub matched_explicit_rule: bool,
    /// Candidate admission scope evaluated independently from legacy scope.
    pub scope: AdmissionScope,
    /// Candidate admission epoch (`None` if unbound).
    pub admission_epoch: Option<i64>,
    /// Optional admission side effect emitted when admitted.
    pub side_effect: Option<String>,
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
        Self::evaluate_entry_point_decision_with_scope(
            eval_res,
            entry_point,
            profile_version,
            class,
            matched_explicit_rule,
            AdmissionScope::from_eval(eval_res),
            target_period_ym,
            has_open_close_run,
            package_published_at_secs,
            active_tks_orgs_count,
            admission_epoch,
            None,
            handler_available,
            role_allowed,
            false,
        )
    }

    /// Evaluates one normalized admission decision with explicit `scope`, optional `side_effect`,
    /// and optional bypass matching consumer early-return guards (after handler/role checks).
    #[allow(clippy::too_many_arguments)]
    #[must_use]
    pub fn evaluate_entry_point_decision_with_scope(
        eval_res: &EntitlementEvaluationResult,
        entry_point: AdmissionEntryPoint,
        profile_version: &str,
        class: OperationLicenseClass,
        matched_explicit_rule: bool,
        scope: AdmissionScope,
        target_period_ym: Option<&str>,
        has_open_close_run: bool,
        package_published_at_secs: Option<i64>,
        active_tks_orgs_count: u32,
        admission_epoch: Option<i64>,
        side_effect: Option<String>,
        handler_available: bool,
        role_allowed: bool,
        bypass_license_check: bool,
    ) -> EntryPointAdmissionDecision {
        let (allowed, reason_code) = if !handler_available {
            (false, Some("axioma.command.handler_missing".to_owned()))
        } else if !role_allowed {
            (false, Some("axioma.authz.forbidden".to_owned()))
        } else if bypass_license_check {
            (true, None)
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
        let effective_epoch = if bypass_license_check {
            None
        } else {
            admission_epoch
        };
        let effective_side_effect = if allowed { side_effect } else { None };
        EntryPointAdmissionDecision {
            entry_point,
            profile_version: profile_version.to_owned(),
            class,
            matched_explicit_rule,
            handler_available,
            role_allowed,
            license_mode: eval_res.mode,
            plane_a_state: eval_res.plane_a_state,
            scope,
            admission_epoch: effective_epoch,
            side_effect: effective_side_effect,
            allowed,
            reason_code,
        }
    }

    /// Evaluates the three legacy baseline decisions (`[Http, CommandBus, Bridge]`) using the
    /// supplied consumer [`LegacyEntryPointSemantics`].
    #[must_use]
    pub fn evaluate_legacy_three_entry_decisions(
        eval_res: &EntitlementEvaluationResult,
        req: &AdmissionComparisonRequest<'_>,
        semantics: LegacyEntryPointSemantics,
    ) -> [EntryPointAdmissionDecision; 3] {
        let raw_http = classify_http_operation(req.http_method, req.http_path);
        let http_known = is_known_http_operation(req.http_method, req.http_path);
        let http_class = if semantics.http_downgrades_non_get_read_or_export
            && matches!(raw_http, OperationLicenseClass::ReadOrExport)
            && !(req.http_method.eq_ignore_ascii_case("GET")
                || req.http_method.eq_ignore_ascii_case("HEAD"))
        {
            OperationLicenseClass::StandardCommercialMutation
        } else {
            raw_http
        };
        let http_bypass = semantics.http_skips_epoch_for_non_commercial
            && matches!(
                http_class,
                OperationLicenseClass::EntitlementDiagnostics
                    | OperationLicenseClass::LicenseActivation
                    | OperationLicenseClass::ControlPlaneNonCommercial
            );

        let raw_cmd = classify_command_operation(req.command_key);
        let cmd_known = is_known_command_key(req.command_key);
        let payroll = if semantics.command_entries_apply_payroll_engine_mode {
            payroll_write_class(req.command_key, eval_res)
        } else {
            None
        };
        let cmd_class = payroll.map_or(raw_cmd, |(class, _)| class);
        let cmd_effect = payroll.map(|(_, mode)| format!("payroll.engine_mode={mode}"));

        let bus_bypass = semantics.command_bus_skips_epoch_for_activation_and_control
            && matches!(
                cmd_class,
                OperationLicenseClass::LicenseActivation
                    | OperationLicenseClass::ControlPlaneNonCommercial
            );
        let bridge_bypass = semantics.bridge_bypasses_non_commercial_without_epoch
            && matches!(
                raw_cmd,
                OperationLicenseClass::EntitlementDiagnostics
                    | OperationLicenseClass::ReadOrExport
                    | OperationLicenseClass::ControlPlaneNonCommercial
            )
            && req.command_key != "lic.envelope.override";

        let scope = AdmissionScope::from_eval(eval_res);
        [
            Self::evaluate_entry_point_decision_with_scope(
                eval_res,
                AdmissionEntryPoint::Http,
                ADMISSION_PROFILE_VERSION_V1,
                http_class,
                http_known,
                scope.clone(),
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                req.admission_epoch,
                None,
                req.handler_available,
                req.role_allowed,
                http_bypass,
            ),
            Self::evaluate_entry_point_decision_with_scope(
                eval_res,
                AdmissionEntryPoint::CommandBus,
                ADMISSION_PROFILE_VERSION_V1,
                cmd_class,
                cmd_known,
                scope.clone(),
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                req.admission_epoch,
                cmd_effect.clone(),
                req.handler_available,
                req.role_allowed,
                bus_bypass,
            ),
            Self::evaluate_entry_point_decision_with_scope(
                eval_res,
                AdmissionEntryPoint::Bridge,
                ADMISSION_PROFILE_VERSION_V1,
                cmd_class,
                cmd_known,
                scope,
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                req.admission_epoch,
                cmd_effect,
                req.handler_available,
                req.role_allowed,
                bridge_bypass,
            ),
        ]
    }

    /// Shadow-compares a candidate profile against legacy `ADMISSION_PROFILE_VERSION_V1` across
    /// HTTP, `CommandBus`, and `Bridge` using pinned `aifina@7cf50438d54071c21835021ff4ec6414e870c3c1`
    /// entry-point semantics. Any mismatch in class, allowance, reason code, handler/role flags,
    /// scope (`scope_key` / `scope_attrs`), license state, explicit-rule flag, side effect, or
    /// epoch blocks promotion and retains v1.
    #[must_use]
    pub fn compare_three_entry_admission(
        eval_res: &EntitlementEvaluationResult,
        req: &AdmissionComparisonRequest<'_>,
        candidate_classify: impl Fn(AdmissionEntryPoint, &str, &str, &str) -> CandidateClassification,
    ) -> ThreeEntryAdmissionComparison {
        let legacy_decisions = Self::evaluate_legacy_three_entry_decisions(
            eval_res,
            req,
            LegacyEntryPointSemantics::aifina_pinned_v1(),
        );
        let eval_cand = |ep| {
            let cand = candidate_classify(ep, req.http_method, req.http_path, req.command_key);
            Self::evaluate_entry_point_decision_with_scope(
                eval_res,
                ep,
                req.candidate_profile_version,
                cand.class,
                cand.matched_explicit_rule,
                cand.scope,
                req.target_period_ym,
                req.has_open_close_run,
                req.package_published_at_secs,
                req.active_tks_orgs_count,
                cand.admission_epoch,
                cand.side_effect,
                req.handler_available,
                req.role_allowed,
                false,
            )
        };
        let candidate_decisions = [
            eval_cand(AdmissionEntryPoint::Http),
            eval_cand(AdmissionEntryPoint::CommandBus),
            eval_cand(AdmissionEntryPoint::Bridge),
        ];
        Self::compare_three_entry_decisions(
            req.candidate_profile_version,
            legacy_decisions,
            candidate_decisions,
        )
    }

    /// Compares two independently produced `[Http, CommandBus, Bridge]` decision sets on every
    /// admission attribute (class, rule flag, handler/role gates, allowance, reason, state, mode,
    /// scope key/attrs, epoch, and side effect). Any divergence forces rollback to v1.
    #[must_use]
    pub fn compare_three_entry_decisions(
        candidate_profile_version: &str,
        legacy_decisions: [EntryPointAdmissionDecision; 3],
        candidate_decisions: [EntryPointAdmissionDecision; 3],
    ) -> ThreeEntryAdmissionComparison {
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
            if legacy.handler_available != cand.handler_available {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "handler_available",
                    legacy_value: legacy.handler_available.to_string(),
                    candidate_value: cand.handler_available.to_string(),
                });
            }
            if legacy.role_allowed != cand.role_allowed {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "role_allowed",
                    legacy_value: legacy.role_allowed.to_string(),
                    candidate_value: cand.role_allowed.to_string(),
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
            if legacy.scope.scope_key != cand.scope.scope_key {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "scope_key",
                    legacy_value: format!("{:?}", legacy.scope.scope_key),
                    candidate_value: format!("{:?}", cand.scope.scope_key),
                });
            }
            if legacy.scope.scope_attrs != cand.scope.scope_attrs {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "scope_attrs",
                    legacy_value: format!("{:?}", legacy.scope.scope_attrs),
                    candidate_value: format!("{:?}", cand.scope.scope_attrs),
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
            if legacy.side_effect != cand.side_effect {
                mismatches.push(AdmissionMismatch {
                    entry_point: ep,
                    field: "side_effect",
                    legacy_value: format!("{:?}", legacy.side_effect),
                    candidate_value: format!("{:?}", cand.side_effect),
                });
            }
        }

        let safe_to_promote = mismatches.is_empty();
        let selected_profile_version = if safe_to_promote {
            candidate_profile_version.to_owned()
        } else {
            ADMISSION_PROFILE_VERSION_V1.to_owned()
        };
        ThreeEntryAdmissionComparison {
            candidate_profile_version: candidate_profile_version.to_owned(),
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
        eval_fixture_with_scope(
            plane_a_state,
            mode,
            contour,
            paid_through_period,
            slots,
            Some("org:acme"),
            &[("region", "RU")],
        )
    }

    fn eval_fixture_with_scope(
        plane_a_state: PlaneAState,
        mode: EntitlementMode,
        contour: InstanceContour,
        paid_through_period: Option<&str>,
        slots: &[&str],
        scope_key: Option<&str>,
        scope_attrs: &[(&str, &str)],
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
                    scope_key: scope_key.map(str::to_owned),
                    scope_attrs: scope_attrs
                        .iter()
                        .map(|(k, v)| ((*k).to_owned(), (*v).to_owned()))
                        .collect(),
                },
            },
            reason_code: plane_a_state.as_sql_str().to_owned(),
        }
    }

    /// Mirrors pinned `aifina@7cf50438d54071c21835021ff4ec6414e870c3c1` legacy behavior per entry point:
    /// - HTTP (`aifina-store-pg/src/licensing/state/admission.rs:27-40`): downgrades non-GET/HEAD `ReadOrExport` to `StandardCommercialMutation`.
    /// - CommandBus (`aifina-store-pg/src/licensing/state/admission.rs:97-154` & `state.rs:320-340`): applies `payroll_write_class` and `payroll.engine_mode`.
    /// - Bridge (`aifina-client-bridge/src/core/licensing.rs:132-138` & `aifina-store-sqlite/src/licensing/enforce.rs:157-175`): returns `admission_epoch = None` for `ReadOrExport`/non-commercial bypass; applies `payroll.engine_mode` otherwise.
    fn aifina_pinned_candidate(
        eval_res: &EntitlementEvaluationResult,
        ep: AdmissionEntryPoint,
        method: &str,
        path: &str,
        cmd: &str,
    ) -> CandidateClassification {
        let scope = AdmissionScope::from_eval(eval_res);
        match ep {
            AdmissionEntryPoint::Http => {
                let rule = resolve_http_profile_rule(method, path);
                let class = if matches!(rule.class, OperationLicenseClass::ReadOrExport)
                    && !(method.eq_ignore_ascii_case("GET") || method.eq_ignore_ascii_case("HEAD"))
                {
                    OperationLicenseClass::StandardCommercialMutation
                } else {
                    rule.class
                };
                let admission_epoch = if matches!(
                    class,
                    OperationLicenseClass::EntitlementDiagnostics
                        | OperationLicenseClass::LicenseActivation
                        | OperationLicenseClass::ControlPlaneNonCommercial
                ) {
                    None
                } else {
                    Some(7)
                };
                CandidateClassification {
                    class,
                    matched_explicit_rule: rule.matched_explicit_rule,
                    scope,
                    admission_epoch,
                    side_effect: None,
                }
            }
            AdmissionEntryPoint::CommandBus => {
                let rule = resolve_command_profile_rule(ep, cmd);
                let payroll = payroll_write_class(cmd, eval_res);
                let class = payroll.map_or(rule.class, |(c, _)| c);
                let admission_epoch = if matches!(
                    class,
                    OperationLicenseClass::LicenseActivation
                        | OperationLicenseClass::ControlPlaneNonCommercial
                ) {
                    None
                } else {
                    Some(7)
                };
                let side_effect = payroll.map(|(_, mode)| format!("payroll.engine_mode={mode}"));
                CandidateClassification {
                    class,
                    matched_explicit_rule: rule.matched_explicit_rule,
                    scope,
                    admission_epoch,
                    side_effect,
                }
            }
            AdmissionEntryPoint::Bridge => {
                let rule = resolve_command_profile_rule(ep, cmd);
                let bypass = matches!(
                    rule.class,
                    OperationLicenseClass::EntitlementDiagnostics
                        | OperationLicenseClass::ReadOrExport
                        | OperationLicenseClass::ControlPlaneNonCommercial
                ) && cmd != "lic.envelope.override";
                let payroll = payroll_write_class(cmd, eval_res);
                let class = payroll.map_or(rule.class, |(c, _)| c);
                let admission_epoch = if bypass { None } else { Some(7) };
                let side_effect = payroll.map(|(_, mode)| format!("payroll.engine_mode={mode}"));
                CandidateClassification {
                    class,
                    matched_explicit_rule: rule.matched_explicit_rule,
                    scope,
                    admission_epoch,
                    side_effect,
                }
            }
        }
    }

    #[test]
    fn h14_three_entry_matrix_matches_pinned_aifina_across_active_autonomous_and_expired_modes() {
        let active = eval_fixture(
            PlaneAState::Valid,
            EntitlementMode::Active,
            InstanceContour::CorpHolding,
            Some("2026-03"),
            &["app:accounting"],
        );
        let active_zup = eval_fixture(
            PlaneAState::Valid,
            EntitlementMode::Active,
            InstanceContour::CorpHolding,
            Some("2026-03"),
            &["app:accounting", "conf:payroll_zup"],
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

        #[derive(Clone, Copy)]
        struct OpCase {
            label: &'static str,
            method: &'static str,
            path: &'static str,
            cmd: &'static str,
            period: Option<&'static str>,
            open_close: bool,
            handler_ok: bool,
            role_ok: bool,
            http_known: bool,
            // (http, command_bus, bridge) expected allowed
            active_ok: (bool, bool, bool),
            auto_ok: (bool, bool, bool),
            expired_ok: (bool, bool, bool),
            // (http, command_bus, bridge) expected epoch
            expected_epochs: (Option<i64>, Option<i64>, Option<i64>),
            expected_cmd_effect: Option<&'static str>,
        }

        let ops = [
            OpCase {
                label: "export_get",
                method: "GET",
                path: "/api/v1/reports/export/xlsx",
                cmd: "reports.export_xlsx",
                period: None,
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (true, true, true),
                expired_ok: (true, true, true),
                expected_epochs: (Some(7), Some(7), None), // Bridge returns Ok((tx, None))
                expected_cmd_effect: None,
            },
            OpCase {
                label: "export_post_http_downgrade",
                method: "POST",
                path: "/api/v1/reports/export/xlsx",
                cmd: "reports.export_xlsx",
                period: None,
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (false, true, true), // aifina-store-pg downgrades POST ReadOrExport -> StandardCommercialMutation
                expired_ok: (false, true, true),
                expected_epochs: (Some(7), Some(7), None),
                expected_cmd_effect: None,
            },
            OpCase {
                label: "tax_calc",
                method: "POST",
                path: "/api/v1/tax/calculations/run",
                cmd: "tax.calculation.run",
                period: Some("2026-03"),
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (true, true, true),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: None,
            },
            OpCase {
                label: "complete_started_period",
                method: "POST",
                path: "/api/v1/ledger/periods/2026-03/close",
                cmd: "ledger.month_close.run",
                period: Some("2026-03"),
                open_close: true,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (true, true, true),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: None,
            },
            OpCase {
                label: "start_new_period",
                method: "POST",
                path: "/api/v1/ledger/periods/2026-04/open",
                cmd: "ledger.month_close.run",
                period: Some("2026-04"),
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (false, false, false),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: None,
            },
            OpCase {
                label: "red_storno",
                method: "POST",
                path: "/api/v1/ledger/entries/1/red-storno",
                cmd: "ledger.red_storno",
                period: Some("2026-03"),
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: true,
                active_ok: (true, true, true),
                auto_ok: (true, true, true),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: None,
            },
            OpCase {
                label: "payroll_run_post",
                method: "POST",
                path: "/api/v1/payroll/runs/post",
                cmd: "payroll.run.post",
                period: Some("2026-03"),
                open_close: false,
                handler_ok: true,
                role_ok: true,
                http_known: false, // HTTP route falls through wildcard while command key is explicit
                active_ok: (true, true, true),
                auto_ok: (false, false, false),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: Some("payroll.engine_mode=M1_LITE"),
            },
            OpCase {
                label: "unknown_key_missing_handler",
                method: "POST",
                path: "/api/v1/unknown/op",
                cmd: "unknown.unregistered.op",
                period: Some("2026-03"),
                open_close: false,
                handler_ok: false,
                role_ok: true,
                http_known: false,
                active_ok: (false, false, false),
                auto_ok: (false, false, false),
                expired_ok: (false, false, false),
                expected_epochs: (Some(7), Some(7), Some(7)),
                expected_cmd_effect: None,
            },
        ];

        for (state_idx, state) in [&active, &autonomous, &expired].into_iter().enumerate() {
            for case in ops {
                let (exp_http, exp_bus, exp_bridge) = match state_idx {
                    0 => case.active_ok,
                    1 => case.auto_ok,
                    _ => case.expired_ok,
                };
                let req = AdmissionComparisonRequest {
                    candidate_profile_version: "axioma.admission.v2-shadow",
                    command_key: case.cmd,
                    http_method: case.method,
                    http_path: case.path,
                    target_period_ym: case.period,
                    has_open_close_run: case.open_close,
                    package_published_at_secs: None,
                    active_tks_orgs_count: 0,
                    admission_epoch: Some(7),
                    handler_available: case.handler_ok,
                    role_allowed: case.role_ok,
                };
                let cmp = EntitlementStateMachine::compare_three_entry_admission(
                    state,
                    &req,
                    |ep, method, path, cmd| aifina_pinned_candidate(state, ep, method, path, cmd),
                );
                assert!(
                    cmp.safe_to_promote,
                    "{} state={state_idx} unexpected mismatch: {:?}",
                    case.label, cmp.mismatches
                );
                assert_eq!(cmp.selected_profile_version, "axioma.admission.v2-shadow");
                assert_eq!(
                    cmp.legacy_decisions[0].matched_explicit_rule,
                    case.http_known
                );
                assert_eq!(
                    (
                        cmp.legacy_decisions[0].allowed,
                        cmp.legacy_decisions[1].allowed,
                        cmp.legacy_decisions[2].allowed
                    ),
                    (exp_http, exp_bus, exp_bridge),
                    "{} state={state_idx}",
                    case.label
                );
                assert_eq!(
                    (
                        cmp.legacy_decisions[0].admission_epoch,
                        cmp.legacy_decisions[1].admission_epoch,
                        cmp.legacy_decisions[2].admission_epoch
                    ),
                    case.expected_epochs,
                    "{} state={state_idx}",
                    case.label
                );
                assert_eq!(cmp.legacy_decisions[0].side_effect, None);
                assert_eq!(
                    cmp.legacy_decisions[1].side_effect.as_deref(),
                    if exp_bus {
                        case.expected_cmd_effect
                    } else {
                        None
                    }
                );
                assert_eq!(
                    cmp.legacy_decisions[2].side_effect.as_deref(),
                    if exp_bridge {
                        case.expected_cmd_effect
                    } else {
                        None
                    }
                );
                if case.label == "export_post_http_downgrade" && state_idx >= 1 {
                    assert_eq!(
                        cmp.legacy_decisions[0].class,
                        OperationLicenseClass::StandardCommercialMutation
                    );
                    assert_eq!(
                        cmp.legacy_decisions[0].reason_code.as_deref(),
                        Some("axioma.license.read_only_grace_expired")
                    );
                }
                if !case.handler_ok {
                    assert!(cmp.legacy_decisions.iter().all(|d| {
                        d.reason_code.as_deref() == Some("axioma.command.handler_missing")
                    }));
                    assert!(!cmp.legacy_decisions[1].matched_explicit_rule);
                }
            }
        }

        // Verify payroll.run.post with conf:payroll_zup sets ZUP_FULL on CommandBus & Bridge only.
        let payroll_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-shadow",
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
        let zup_cmp = EntitlementStateMachine::compare_three_entry_admission(
            &active_zup,
            &payroll_req,
            |ep, method, path, cmd| aifina_pinned_candidate(&active_zup, ep, method, path, cmd),
        );
        assert!(zup_cmp.safe_to_promote);
        assert_eq!(
            zup_cmp.legacy_decisions[1].class,
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:payroll_zup"
            }
        );
        assert_eq!(
            zup_cmp.legacy_decisions[1].side_effect.as_deref(),
            Some("payroll.engine_mode=ZUP_FULL")
        );
        assert_eq!(
            zup_cmp.legacy_decisions[2].side_effect.as_deref(),
            Some("payroll.engine_mode=ZUP_FULL")
        );
        assert_eq!(zup_cmp.legacy_decisions[0].side_effect, None);
    }

    #[test]
    fn h14_mismatch_in_scope_reason_effect_or_epoch_blocks_promotion_and_retains_v1() {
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

        let payroll_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-bad",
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

        // 1. G10-01: Identical class, explicit rule, role, allowance, reason, epoch, and side effect,
        //    differing ONLY in license scope_key -> MUST report scope_key mismatch and retain v1.
        let bad_scope_key = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&active, ep, method, path, cmd);
                c.scope.scope_key = Some("org:other".to_owned());
                c
            },
        );
        assert!(!bad_scope_key.safe_to_promote);
        assert_eq!(
            bad_scope_key.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert_eq!(bad_scope_key.mismatches.len(), 3);
        assert!(
            bad_scope_key
                .mismatches
                .iter()
                .all(|m| m.field == "scope_key")
        );

        // 1b. G10-01: Same scope_key, differing ONLY in scope_attrs -> MUST report scope_attrs mismatch.
        let bad_scope_attrs = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&active, ep, method, path, cmd);
                c.scope
                    .scope_attrs
                    .insert("region".to_owned(), "KZ".to_owned());
                c
            },
        );
        assert!(!bad_scope_attrs.safe_to_promote);
        assert_eq!(
            bad_scope_attrs.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert_eq!(bad_scope_attrs.mismatches.len(), 3);
        assert!(
            bad_scope_attrs
                .mismatches
                .iter()
                .all(|m| m.field == "scope_attrs")
        );

        // 2. G10-02: Widening POST /api/v1/reports/export/xlsx on expired license (candidate allows
        //    ReadOrExport while pinned aifina-store-pg denies StandardCommercialMutation) -> MUST block!
        let post_export_req = AdmissionComparisonRequest {
            candidate_profile_version: "axioma.admission.v2-widened-post-export",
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
        let widened_post = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &post_export_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&expired, ep, method, path, cmd);
                if ep == AdmissionEntryPoint::Http {
                    // Erroneous widening: forgets aifina-store-pg non-GET downgrade.
                    c.class = OperationLicenseClass::ReadOrExport;
                }
                c
            },
        );
        assert!(!widened_post.safe_to_promote);
        assert_eq!(
            widened_post.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            !widened_post.legacy_decisions[0].allowed
                && widened_post.candidate_decisions[0].allowed
        );
        assert!(
            widened_post
                .mismatches
                .iter()
                .any(|m| m.entry_point == AdmissionEntryPoint::Http && m.field == "allowed")
        );
        assert!(
            widened_post
                .mismatches
                .iter()
                .any(|m| m.entry_point == AdmissionEntryPoint::Http && m.field == "reason_code")
        );

        // 3. G10-02: Bridge export returning Some(7) instead of legacy Ok((tx, None)) -> MUST block!
        let bridge_epoch_drift = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &post_export_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&expired, ep, method, path, cmd);
                if ep == AdmissionEntryPoint::Bridge {
                    c.admission_epoch = Some(7);
                }
                c
            },
        );
        assert!(!bridge_epoch_drift.safe_to_promote);
        assert_eq!(
            bridge_epoch_drift.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert_eq!(bridge_epoch_drift.legacy_decisions[2].admission_epoch, None);
        assert_eq!(
            bridge_epoch_drift.candidate_decisions[2].admission_epoch,
            Some(7)
        );
        assert!(
            bridge_epoch_drift
                .mismatches
                .iter()
                .any(|m| m.entry_point == AdmissionEntryPoint::Bridge
                    && m.field == "admission_epoch")
        );

        // 4. Widening payroll.run.post on Bridge to ReadOrExport blocks promotion on reason_code.
        let bad_reason = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&expired, ep, method, path, cmd);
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

        // 5. Effect mismatch on CommandBus (M1_LITE vs ZUP_FULL) blocks promotion.
        let bad_effect = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&active, ep, method, path, cmd);
                if ep == AdmissionEntryPoint::CommandBus {
                    c.side_effect = Some("payroll.engine_mode=ZUP_FULL".to_owned());
                }
                c
            },
        );
        assert!(!bad_effect.safe_to_promote);
        assert_eq!(
            bad_effect.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(bad_effect.mismatches.iter().any(|m| {
            m.entry_point == AdmissionEntryPoint::CommandBus && m.field == "side_effect"
        }));

        // 6. Epoch mismatch (7 -> 8) blocks promotion even when allowance matches.
        let bad_epoch = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &payroll_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&active, ep, method, path, cmd);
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

        // 7. Reclassifying unknown key as explicit rule blocks promotion while preserving role denial.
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
        let bad_rule_flag = EntitlementStateMachine::compare_three_entry_admission(
            &active,
            &unknown_req,
            |ep, method, path, cmd| {
                let mut c = aifina_pinned_candidate(&active, ep, method, path, cmd);
                if ep == AdmissionEntryPoint::CommandBus {
                    c.matched_explicit_rule = true;
                }
                c
            },
        );
        assert!(!bad_rule_flag.safe_to_promote);
        assert_eq!(
            bad_rule_flag.selected_profile_version,
            ADMISSION_PROFILE_VERSION_V1
        );
        assert!(
            bad_rule_flag
                .legacy_decisions
                .iter()
                .all(|d| !d.allowed && d.reason_code.as_deref() == Some("axioma.authz.forbidden"))
        );

        // 8. Retry after rollback with compatible profile succeeds cleanly.
        let retry_ok = EntitlementStateMachine::compare_three_entry_admission(
            &expired,
            &payroll_req,
            |ep, method, path, cmd| aifina_pinned_candidate(&expired, ep, method, path, cmd),
        );
        assert!(retry_ok.safe_to_promote);
        assert_eq!(retry_ok.selected_profile_version, "axioma.admission.v2-bad");
    }
}
