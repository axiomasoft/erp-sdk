//! RFC 9457 Problem Details (`application/problem+json; charset=utf-8`) with universal
//! platform catalog (`urn:axioma:problem:*`), AI/UI `hint`, and product catalog registration.

use std::sync::{OnceLock, RwLock};

use serde::{Deserialize, Serialize};

mod platform_catalog;

pub use platform_catalog::PLATFORM_PROBLEM_CODES;

/// Canonical high-level category for RFC 9457 errors.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProblemKind {
    /// Input payload, schema, or domain validation error.
    ValidationFailure,
    /// Authentication, RBAC, SoD, licensing, or human-proof error.
    PermissionFailure,
    /// Optimistic locking, epoch, idempotency, or legal hold conflict.
    ConflictFailure,
    /// Resource missing or hidden by RLS.
    NotFoundFailure,
    /// Business/reporting period is closed or sealed.
    PeriodClosedFailure,
    /// Regulatory content pack rejected or requires SDK upgrade.
    ContentPackRejected,
    /// Plugin parked by Kill-Switch or incompatible.
    PluginIncompatible,
    /// Upstream, storage, rate-limit, or runtime infrastructure error.
    InfraFailure,
}

impl ProblemKind {
    /// Canonical snake_case category label emitted in `ProblemDetails::category`.
    #[must_use]
    pub const fn as_category(self) -> &'static str {
        match self {
            Self::ValidationFailure => "validation_failure",
            Self::PermissionFailure => "permission_failure",
            Self::ConflictFailure => "conflict_failure",
            Self::NotFoundFailure => "not_found",
            Self::PeriodClosedFailure => "period_closed",
            Self::ContentPackRejected => "content_pack_rejected",
            Self::PluginIncompatible => "plugin_incompatible",
            Self::InfraFailure => "infra_failure",
        }
    }
}

/// Field-level validation or business rule violation inside [`ProblemDetails`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProblemViolation {
    /// JSON field path or semantic location.
    pub field: String,
    /// Stable machine reason code.
    pub code: String,
    /// Human-readable diagnostic message.
    pub message: String,
}

/// Canonical RFC 9457 Problem Details envelope with actionable `hint` for AI agents and UI.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProblemDetails {
    /// URI reference (`urn:axioma:problem:<domain>:<reason>` or product-scoped URN).
    #[serde(rename = "type")]
    pub problem_type: String,
    /// Short human-readable summary.
    pub title: String,
    /// HTTP status code (`400..=599`).
    pub status: u16,
    /// Specific diagnostic explanation.
    pub detail: String,
    /// Request URI path or command instance.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub instance: Option<String>,
    /// Machine code `<namespace>.<domain>.<reason>`.
    pub code: String,
    /// High-level category string.
    pub category: String,
    /// Whether retrying with the same `Idempotency-Key` is safe/meaningful.
    pub retryable: bool,
    /// Whether explicit owner/human intervention is required.
    pub owner_action_required: bool,
    /// Actionable remediation hint for AI IDE agents and UI renderers.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hint: Option<String>,
    /// Whether client should keep the same `Idempotency-Key` on retry.
    pub same_key: bool,
    /// Request correlation ULID (`cmd_...`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub correlation_id: Option<String>,
    /// Optional PDP decision reference ULID (`dec_...`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub decision_ref: Option<String>,
    /// Detailed field/rule violations.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub violations: Vec<ProblemViolation>,
}

impl ProblemDetails {
    /// Builds a canonical [`ProblemDetails`] directly from a [`ProblemCodeSpec`].
    #[must_use]
    pub fn from_spec(spec: &ProblemCodeSpec, detail: impl Into<String>) -> Self {
        Self {
            problem_type: spec.problem_type.to_owned(),
            title: spec.title.to_owned(),
            status: spec.status,
            detail: detail.into(),
            instance: None,
            code: spec.code.to_owned(),
            category: spec.kind.as_category().to_owned(),
            retryable: spec.retryable,
            owner_action_required: false,
            hint: Some(spec.default_hint.to_owned()),
            same_key: spec.retryable,
            correlation_id: None,
            decision_ref: None,
            violations: Vec::new(),
        }
    }

    /// Builds a [`ProblemDetails`] from `catalog` first, falling back to [`Self::from_code`].
    #[must_use]
    pub fn from_code_in(
        catalog: &[ProblemCodeSpec],
        code: &str,
        detail: impl Into<String>,
    ) -> Self {
        if let Some(spec) = catalog.iter().find(|s| s.code == code) {
            return Self::from_spec(spec, detail);
        }
        Self::from_code(code, detail)
    }

    /// Builds a canonical [`ProblemDetails`] from a registered catalog code
    /// (`axioma.<domain>.<reason>` or product-namespaced alias).
    #[must_use]
    pub fn from_code(code: &str, detail: impl Into<String>) -> Self {
        if let Some(spec) = lookup_problem_spec(code) {
            let mut pd = Self::from_spec(spec, detail);
            // Preserve caller's wire namespace prefix when resolved via platform suffix alias.
            if pd.code != code {
                pd.code = code.to_owned();
            }
            pd
        } else {
            Self {
                problem_type: format!("urn:axioma:problem:unknown:{}", code.replace('.', ":")),
                title: "Application Error".to_owned(),
                status: 500,
                detail: detail.into(),
                instance: None,
                code: code.to_owned(),
                category: ProblemKind::InfraFailure.as_category().to_owned(),
                retryable: false,
                owner_action_required: false,
                hint: Some("Check diagnostic detail and correlationId.".to_owned()),
                same_key: false,
                correlation_id: None,
                decision_ref: None,
                violations: Vec::new(),
            }
        }
    }

    /// Attaches a custom actionable remediation hint.
    #[must_use]
    pub fn with_hint(mut self, hint: impl Into<String>) -> Self {
        self.hint = Some(hint.into());
        self
    }

    /// Attaches the HTTP instance path.
    #[must_use]
    pub fn with_instance(mut self, instance: impl Into<String>) -> Self {
        self.instance = Some(instance.into());
        self
    }

    /// Attaches a request correlation ID.
    #[must_use]
    pub fn with_correlation_id(mut self, correlation_id: impl Into<String>) -> Self {
        self.correlation_id = Some(correlation_id.into());
        self
    }

    /// Attaches field-level violations.
    #[must_use]
    pub fn with_violations(mut self, violations: Vec<ProblemViolation>) -> Self {
        self.violations = violations;
        self
    }

    /// Overrides the HTTP status code when a transport wrapper requires an exact status.
    #[must_use]
    pub const fn with_status(mut self, status: u16) -> Self {
        self.status = status;
        self
    }

    /// Overrides `retryable` and `same_key` flags.
    #[must_use]
    pub const fn with_retryable(mut self, retryable: bool) -> Self {
        self.retryable = retryable;
        self.same_key = retryable;
        self
    }
}

impl std::fmt::Display for ProblemDetails {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "[{} {}] {}", self.status, self.code, self.detail)
    }
}

impl std::error::Error for ProblemDetails {}

/// Static metadata entry in an RFC 9457 error catalog.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ProblemCodeSpec {
    /// Machine code `<namespace>.<domain>.<reason>`.
    pub code: &'static str,
    /// RFC 9457 `type` URN (`urn:axioma:problem:<domain>:<reason>` or product-scoped URN).
    pub problem_type: &'static str,
    /// Default HTTP status code.
    pub status: u16,
    /// Canonical category.
    pub kind: ProblemKind,
    /// Default retryability flag.
    pub retryable: bool,
    /// Default short title.
    pub title: &'static str,
    /// Default AI/UI actionable hint.
    pub default_hint: &'static str,
}

static EXTRA_CATALOGS: OnceLock<RwLock<Vec<&'static [ProblemCodeSpec]>>> = OnceLock::new();

fn extra_catalogs() -> &'static RwLock<Vec<&'static [ProblemCodeSpec]>> {
    EXTRA_CATALOGS.get_or_init(|| RwLock::new(Vec::new()))
}

/// Registers an additional product-level RFC 9457 catalog so [`lookup_problem_spec`] and
/// [`ProblemDetails::from_code`] resolve vertical product codes without coupling `axioma-core`.
pub fn register_problem_catalog(specs: &'static [ProblemCodeSpec]) {
    if let Ok(mut guard) = extra_catalogs().write() {
        let already = guard
            .iter()
            .any(|existing| std::ptr::eq(existing.as_ptr(), specs.as_ptr()));
        if !already {
            guard.push(specs);
        }
    }
}

/// Looks up a [`ProblemCodeSpec`] in [`PLATFORM_PROBLEM_CODES`] by canonical `axioma.*` code
/// or by `<product_namespace>.<domain>.<reason>` suffix alias.
#[must_use]
pub fn lookup_platform_problem_spec(code: &str) -> Option<&'static ProblemCodeSpec> {
    if let Some(spec) = PLATFORM_PROBLEM_CODES.iter().find(|spec| spec.code == code) {
        return Some(spec);
    }
    if let Some((_, suffix)) = code.split_once('.') {
        return PLATFORM_PROBLEM_CODES
            .iter()
            .find(|spec| spec.code.strip_prefix("axioma.") == Some(suffix));
    }
    None
}

/// Looks up an exact code match across dynamically registered product catalogs only.
pub(crate) fn lookup_extra_catalog_exact(code: &str) -> Option<&'static ProblemCodeSpec> {
    if let Ok(guard) = extra_catalogs().read() {
        for catalog in guard.iter() {
            if let Some(spec) = catalog.iter().find(|spec| spec.code == code) {
                return Some(spec);
            }
        }
    }
    None
}

/// Looks up a registered [`ProblemCodeSpec`] across registered product catalogs and
/// [`PLATFORM_PROBLEM_CODES`].
#[must_use]
pub fn lookup_problem_spec(code: &str) -> Option<&'static ProblemCodeSpec> {
    lookup_extra_catalog_exact(code).or_else(|| lookup_platform_problem_spec(code))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn platform_catalog_uses_axioma_urns_and_supports_namespace_alias() {
        assert!(PLATFORM_PROBLEM_CODES.len() >= 40);
        for spec in PLATFORM_PROBLEM_CODES {
            assert!(spec.code.starts_with("axioma."));
            assert!(spec.problem_type.starts_with("urn:axioma:problem:"));
            assert_eq!(lookup_problem_spec(spec.code), Some(spec));
            let suffix = spec.code.strip_prefix("axioma.").expect("axioma prefix");
            let aliased = format!("vertical.{suffix}");
            assert_eq!(lookup_problem_spec(&aliased), Some(spec));
            let pd = ProblemDetails::from_code(&aliased, "detail");
            assert_eq!(pd.status, spec.status);
            assert_eq!(pd.code, aliased);
            assert_eq!(pd.problem_type, spec.problem_type);
        }
    }

    #[test]
    fn from_spec_and_custom_catalog_registration_work() {
        const CUSTOM: &[ProblemCodeSpec] = &[ProblemCodeSpec {
            code: "custom.example.teapot",
            problem_type: "urn:custom:problem:example:teapot",
            status: 418,
            kind: ProblemKind::ValidationFailure,
            retryable: true,
            title: "Custom Example",
            default_hint: "Retry with valid input.",
        }];
        let pd = ProblemDetails::from_code_in(CUSTOM, "custom.example.teapot", "custom detail");
        assert_eq!(pd.status, 418);
        assert_eq!(pd.problem_type, "urn:custom:problem:example:teapot");
        assert!(pd.retryable);
        assert!(pd.same_key);
        assert_eq!(pd.hint.as_deref(), Some("Retry with valid input."));
    }
}
