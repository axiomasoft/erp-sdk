//! Server-side operation classification registry (`OperationLicenseClass`) and
//! `YYYY-MM` period parsing helpers.
//!
//! Server NEVER trusts slot/period/actor claims from client request payloads;
//! HTTP routes and `CommandBus` keys are classified strictly server-side.

use erp_sdk_core::ProblemDetails;
use jiff::Timestamp;

/// Server-side classification of commands and HTTP routes (NEVER trusted from client payload).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OperationLicenseClass {
    /// Diagnostics (`GET /api/v1/org/entitlements`).
    EntitlementDiagnostics,
    /// Offline `.axlic` activation (`POST /api/v1/org/entitlements/activate-axlic`, `lic.envelope.override`).
    LicenseActivation,
    /// Any read-only query, report, PDF/A, XLSX, Art. 93 or archive export (`INV-BILL-2`).
    ReadOrExport,
    /// Control-plane non-commercial session/DR action (`org.switch`, `personas.activate`, `authority.claim_dr_writer`).
    ControlPlaneNonCommercial,
    /// Tax calculation over already-installed `.atcp` packs (`INV-REGC-9`).
    InstalledPackTaxCalculation,
    /// Downloading new `.atcp` packs or submitting returns over paid TKS gateway (`Plane B`).
    PlaneBCloudDownloadOrTks,
    /// Statutory completion (`MonthCloseDAG`, red storno, corrective UKD/ISF, BFO/declarations, Art. 93).
    StatutoryCompletion {
        /// Optional configuration slot associated with the statutory action.
        slot_hint: Option<&'static str>,
    },
    /// Commercial write gated by a specific `Tariffler` slot (`exempts_super_admin = false`).
    SlotScopedMutation {
        /// Required slot in `planeCTariffler.activeSlots`.
        required_slot: &'static str,
    },
    /// Standard commercial accounting/operational mutation (`app:accounting`).
    StandardCommercialMutation,
}

/// Version identifier of the baseline server-side admission rule registry.
pub const ADMISSION_PROFILE_VERSION_V1: &str = "axioma.admission.v1";

/// Entry point where an admission decision is enforced.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AdmissionEntryPoint {
    /// HTTP middleware / API barrier.
    Http,
    /// Transactional `CommandBus` execution gate.
    CommandBus,
    /// Local SQLite/desktop bridge command gate.
    Bridge,
}

impl AdmissionEntryPoint {
    /// Stable lowercase identifier for audit logs and comparison reports.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Http => "http",
            Self::CommandBus => "command_bus",
            Self::Bridge => "bridge",
        }
    }
}

/// Versioned binding between an operation and its legacy classification rule.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OperationProfileRule {
    /// Rule profile version (`ADMISSION_PROFILE_VERSION_V1` for the baseline registry).
    pub profile_version: &'static str,
    /// Entry point evaluated for this rule.
    pub entry_point: AdmissionEntryPoint,
    /// Canonical operation key (or `"METHOD path"` for HTTP).
    pub operation_key: String,
    /// Effective class selected by this profile version.
    pub class: OperationLicenseClass,
    /// Baseline class produced by the legacy classifier.
    pub legacy_class: OperationLicenseClass,
    /// `true` when matched by an explicit rule; `false` when produced by wildcard fallback.
    pub matched_explicit_rule: bool,
    /// Whether this class requires the `app:accounting` commercial slot in `Active`/`GraceFull`.
    pub requires_app_accounting_slot: bool,
}

/// Authoritative server-side classification of HTTP route `(method, path)`.
#[must_use]
pub fn classify_http_operation(method: &str, path: &str) -> OperationLicenseClass {
    classify_http_with_flag(method, path).0
}

fn classify_http_with_flag(method: &str, path: &str) -> (OperationLicenseClass, bool) {
    if path == "/api/v1/org/entitlements" && method.eq_ignore_ascii_case("GET") {
        return (OperationLicenseClass::EntitlementDiagnostics, true);
    }
    if path == "/api/v1/org/entitlements/activate-axlic" && method.eq_ignore_ascii_case("POST") {
        return (OperationLicenseClass::LicenseActivation, true);
    }
    if method.eq_ignore_ascii_case("GET") || method.eq_ignore_ascii_case("HEAD") {
        return (OperationLicenseClass::ReadOrExport, true);
    }
    if path.starts_with("/api/v1/reports/export/")
        || path == "/api/v1/reports/semantic/query"
        || path == "/api/v1/reports/semantic/describe"
        || path == "/api/v1/assistant/report"
        || path == "/api/v1/reports/fls-ledger"
        || path == "/api/v1/migration/mode/export-snapshot"
        || (path.starts_with("/api/v1/docs/primary/") && path.ends_with("/render-pdf"))
    {
        return (OperationLicenseClass::ReadOrExport, true);
    }
    if path == "/api/v1/org/switch"
        || path == "/api/v1/personas/activate"
        || path == "/api/v1/personas/ws-ticket"
        || path == "/api/v1/personas/approvals/decide"
        || (path.starts_with("/api/v1/personas/approvals/") && path.ends_with("/decide"))
        || path == "/api/v1/authority/claim-dr-writer"
        || path == "/api/v1/authz/roles/clone"
        || path == "/api/v1/authz/roles/grant"
    {
        return (OperationLicenseClass::ControlPlaneNonCommercial, true);
    }
    if path.ends_with("/red-storno")
        || path == "/api/v1/ledger/holding/eliminate"
        || path.starts_with("/api/v1/ledger/periods/")
        || path == "/api/v1/tax/bfo/generate"
        || path == "/api/v1/tax/bfo/seal-year"
        || (path.starts_with("/api/v1/tax/demands/") && path.ends_with("/build-package"))
    {
        let slot_hint = if path == "/api/v1/ledger/holding/eliminate" {
            Some("conf:holding_vgo")
        } else {
            None
        };
        return (
            OperationLicenseClass::StatutoryCompletion { slot_hint },
            true,
        );
    }
    if path == "/api/v1/tax/calculations/run" {
        return (OperationLicenseClass::InstalledPackTaxCalculation, true);
    }
    if path == "/api/v1/tax/regcontent/apply-bundle"
        || path == "/api/v1/statutory/reports/submit"
        || (path.starts_with("/api/v1/tax/returns/") && path.ends_with("/submit"))
    {
        return (OperationLicenseClass::PlaneBCloudDownloadOrTks, true);
    }
    if path.starts_with("/api/v1/seams/construction/") {
        return (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:construction",
            },
            true,
        );
    }
    (OperationLicenseClass::StandardCommercialMutation, false)
}

/// Authoritative server-side classification of `CommandBus` `command_key`.
#[must_use]
pub fn classify_command_operation(command_key: &str) -> OperationLicenseClass {
    classify_command_with_flag(command_key).0
}

fn classify_command_with_flag(command_key: &str) -> (OperationLicenseClass, bool) {
    match command_key {
        "lic.envelope.override" => (OperationLicenseClass::LicenseActivation, true),
        "org.switch"
        | "personas.activate"
        | "personas.approvals.decide"
        | "authz.roles.clone"
        | "authz.roles.grant"
        | "agent.meter_window"
        | "authority.claim_dr_writer" => (OperationLicenseClass::ControlPlaneNonCommercial, true),
        "reports.export_xlsx"
        | "agent.record_tool_result"
        | "reports.render_pdf"
        | "migration.mode.export_snapshot"
        | "doc.archive.export_93nk" => (OperationLicenseClass::ReadOrExport, true),
        "ledger.red_storno"
        | "ledger.entry.reverse"
        | "ledger.month_close.run"
        | "ledger.period.soft_close"
        | "ledger.period.hard_seal"
        | "tax.compile_return"
        | "tax.bfo.generate"
        | "tax.bfo.seal_year"
        | "doc.primary.ukd_correction" => (
            OperationLicenseClass::StatutoryCompletion { slot_hint: None },
            true,
        ),
        "ledger.holding.consolidate" => (
            OperationLicenseClass::StatutoryCompletion {
                slot_hint: Some("conf:holding_vgo"),
            },
            true,
        ),
        "tax.calculation.run" => (OperationLicenseClass::InstalledPackTaxCalculation, true),
        "tax.regcontent.apply_bundle"
        | "tax.regcontent.download"
        | "statutory.submit_report"
        | "tax.declaration.sign_submit" => (OperationLicenseClass::PlaneBCloudDownloadOrTks, true),
        k if k.starts_with("catering.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:resto",
            },
            true,
        ),
        k if k.starts_with("construction.") || k.starts_with("seams.construction.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:construction",
            },
            true,
        ),
        k if k.starts_with("stock.") || k.starts_with("inventory.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:trade_warehouse",
            },
            true,
        ),
        k if k.starts_with("sellers.") || k.starts_with("marketplaces.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:marketplace_sellers",
            },
            true,
        ),
        "hr.staffing_slot.create"
        | "hr.order.hire"
        | "hr.order.terminate"
        | "payroll.run.calculate"
        | "payroll.run.post"
        | "payroll.npd.confirm_receipt"
        | "payroll.zup.import_reflection" => {
            (OperationLicenseClass::StandardCommercialMutation, true)
        }
        k if k.starts_with("payroll.") || k.starts_with("hr.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "conf:payroll_zup",
            },
            true,
        ),
        k if k.starts_with("ai.") || k.starts_with("controllm.") => (
            OperationLicenseClass::SlotScopedMutation {
                required_slot: "addon:ai_autopilot",
            },
            true,
        ),
        _ => (OperationLicenseClass::StandardCommercialMutation, false),
    }
}

/// Returns `true` when `command_key` matches an explicit rule rather than the wildcard fallback.
#[must_use]
pub fn is_known_command_key(command_key: &str) -> bool {
    classify_command_with_flag(command_key).1
}

/// Returns `true` when `(method, path)` matches an explicit HTTP rule rather than the wildcard fallback.
#[must_use]
pub fn is_known_http_operation(method: &str, path: &str) -> bool {
    classify_http_with_flag(method, path).1
}

/// Resolves the versioned admission profile rule for a `CommandBus` or `Bridge` command key.
#[must_use]
pub fn resolve_command_profile_rule(
    entry_point: AdmissionEntryPoint,
    command_key: &str,
) -> OperationProfileRule {
    let (legacy_class, matched_explicit_rule) = classify_command_with_flag(command_key);
    OperationProfileRule {
        profile_version: ADMISSION_PROFILE_VERSION_V1,
        entry_point,
        operation_key: command_key.to_owned(),
        class: legacy_class,
        legacy_class,
        matched_explicit_rule,
        requires_app_accounting_slot: class_requires_app_accounting(legacy_class),
    }
}

/// Resolves the versioned admission profile rule for an HTTP `(method, path)`.
#[must_use]
pub fn resolve_http_profile_rule(method: &str, path: &str) -> OperationProfileRule {
    let (legacy_class, matched_explicit_rule) = classify_http_with_flag(method, path);
    OperationProfileRule {
        profile_version: ADMISSION_PROFILE_VERSION_V1,
        entry_point: AdmissionEntryPoint::Http,
        operation_key: format!("{} {path}", method.to_ascii_uppercase()),
        class: legacy_class,
        legacy_class,
        matched_explicit_rule,
        requires_app_accounting_slot: class_requires_app_accounting(legacy_class),
    }
}

const fn class_requires_app_accounting(class: OperationLicenseClass) -> bool {
    matches!(
        class,
        OperationLicenseClass::StandardCommercialMutation
            | OperationLicenseClass::InstalledPackTaxCalculation
            | OperationLicenseClass::StatutoryCompletion { slot_hint: None }
    )
}

/// Select the payroll write class and derived setting from the same verified slot set.
/// The caller must admit the returned class before persisting the setting.
pub fn payroll_write_class(
    command: &str,
    eval: &crate::EntitlementEvaluationResult,
) -> Option<(OperationLicenseClass, &'static str)> {
    if !command.starts_with("hr.") && !command.starts_with("payroll.") {
        return None;
    }
    const SLOT: &str = "conf:payroll_zup";
    if eval.verdict.plane_c.active_slots.contains(SLOT) {
        Some((
            OperationLicenseClass::SlotScopedMutation {
                required_slot: SLOT,
            },
            "ZUP_FULL",
        ))
    } else {
        Some((classify_command_operation(command), "M1_LITE"))
    }
}

/// Parses `YYYY-MM` into `(year, month)` validating `1..=12`.
pub fn parse_period_ym(period: &str) -> Result<(i32, u8), ProblemDetails> {
    let trimmed = period.trim();
    let Some((y_s, m_s)) = trimmed.split_once('-') else {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("invalid YYYY-MM period `{period}`"),
        ));
    };
    if y_s.len() != 4 || m_s.len() != 2 {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("invalid YYYY-MM period `{period}`"),
        ));
    }
    let y = y_s.parse::<i32>().map_err(|_| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("invalid year in period `{period}`"),
        )
    })?;
    let m = m_s.parse::<u8>().map_err(|_| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("invalid month in period `{period}`"),
        )
    })?;
    if !(1..=12).contains(&m) {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("month out of range 1..=12 in `{period}`"),
        ));
    }
    Ok((y, m))
}

/// Extracts `YYYY-MM` from Unix epoch seconds (UTC).
#[must_use]
pub fn extract_period_ym_from_epoch_secs(epoch_secs: i64) -> String {
    let ts = Timestamp::from_second(epoch_secs).unwrap_or(Timestamp::UNIX_EPOCH);
    let dt = ts.to_zoned(jiff::tz::TimeZone::UTC).date();
    format!("{:04}-{:02}", dt.year(), dt.month())
}
