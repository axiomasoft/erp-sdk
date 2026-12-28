//! Domain-neutral SPI traits decoupling `axioma-authz` engine evaluation from product catalogs.
//!
//! Vertical products supply their own implementations of these traits at the composition root
//! without modifying Layer 0 `axioma-authz`.

use serde::{Deserialize, Serialize};

use crate::ability::{AbilityBitMask, AbilitySpec};

/// Default minimum distinct individuals required for `k`-anonymity (`k >= 3`).
pub const MIN_K_ANONYMITY: usize = 3;

/// UI row/control density mapped from the active persona.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UiDensity {
    /// `44px` comfortable / touch density.
    Comfortable,
    /// `28px` high-density keyboard-first table mode.
    Compact,
}

impl UiDensity {
    /// Target row/control height in logical pixels (`44` or `28`).
    #[must_use]
    pub const fn row_height_px(self) -> u16 {
        match self {
            Self::Comfortable => 44,
            Self::Compact => 28,
        }
    }
}

/// Product-neutral persona specification supplied through [`PersonaCatalog`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PersonaDescriptorSpec {
    /// Canonical persona key propagated into `axioma.active_persona`.
    pub key: &'static str,
    /// Built-in role key in `authz_role`.
    pub builtin_role_key: &'static str,
    /// Preferred UI density.
    pub ui_density: UiDensity,
    /// Ceiling bitmask of abilities available under this persona (`|active_persona| == 1`).
    pub ability_mask: AbilityBitMask,
    /// `true` when this persona is read-only / audit-only.
    pub read_only: bool,
    /// `true` when this persona is restricted to access administration (SoD separation).
    pub is_access_admin: bool,
}

/// Organization SoD governance mode (`org_setting['authz.governance_mode']`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum SodGovernanceMode {
    /// Advisory mode for single-operator organizations (logged audit bypass).
    SoloFasttrack,
    /// Strict matrix (`>= 2` roles / SMB / holding / enterprise).
    ControlledMatrix,
}

/// Scope of an `authz_sod_rule`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SodScope {
    /// Checked both at static role grant (`409`) and transaction time.
    RoleAssignmentAndTransaction,
    /// Checked over resource lifecycle steps.
    ResourceLifecycle,
    /// Batch signing execution.
    BatchExecution,
}

/// Normative specification of one Segregation-of-Duties rule.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SodRuleSpec {
    /// Stable rule code (e.g. `"SOD-01"`).
    pub code: &'static str,
    /// Initiating / side-A ability keys.
    pub ability_a: &'static [&'static str],
    /// Conflicting / side-B ability keys.
    pub ability_b: &'static [&'static str],
    /// Enforcement scope.
    pub scope: SodScope,
    /// `true` for rules that cannot be disabled even in `SOLO_FASTTRACK`.
    pub non_disableable: bool,
    /// Concise rationale for diagnostics and audit trails.
    pub rationale: &'static str,
}

/// SPI trait supplying the domain-specific `authz_ability` catalog and `ai_forbidden` lock keys.
pub trait AbilityCatalog: Send + Sync {
    /// Returns all registered ability specifications for this vertical.
    fn abilities(&self) -> &[AbilitySpec];

    /// Looks up a single ability by its canonical hierarchical key (`domain.resource.verb`).
    fn lookup(&self, key: &str) -> Option<&AbilitySpec> {
        self.abilities().iter().find(|spec| spec.key == key)
    }

    /// Returns the non-overridable `ai_forbidden = true` capability keys for this product.
    fn ai_forbidden_keys(&self) -> &[&'static str];

    /// Computes the bitmask of all `ai_forbidden` abilities in this catalog.
    fn ai_forbidden_bitmask(&self) -> AbilityBitMask {
        let mut mask = AbilityBitMask::EMPTY;
        for spec in self.abilities() {
            if spec.ai_forbidden || self.ai_forbidden_keys().contains(&spec.key) {
                mask = mask.with_bit(spec.bit_index);
            }
        }
        mask
    }

    /// Returns `true` when `key` is barred from AI / AI-delegated execution.
    fn is_ai_forbidden(&self, key: &str) -> bool {
        self.ai_forbidden_keys().contains(&key)
            || self.lookup(key).is_some_and(|spec| spec.ai_forbidden)
    }
}

/// SPI trait supplying product business personas and built-in role masks (`|active_persona| == 1`).
pub trait PersonaCatalog: Send + Sync {
    /// Returns every built-in persona specification registered by this product.
    fn personas(&self) -> Vec<PersonaDescriptorSpec>;

    /// Looks up a persona specification by its canonical `active_persona` key.
    fn lookup_persona(&self, persona_key: &str) -> Option<PersonaDescriptorSpec> {
        self.personas()
            .into_iter()
            .find(|spec| spec.key == persona_key)
    }
}

/// SPI trait supplying Segregation-of-Duties (`SoD`) conflict rules for a product vertical.
pub trait SodRuleCatalog: Send + Sync {
    /// Returns all SoD rule specifications enforced by the engine.
    fn rules(&self) -> &[SodRuleSpec];

    /// Looks up a single SoD rule by its stable code (e.g. `"SOD-01"`).
    fn lookup_rule(&self, code: &str) -> Option<&SodRuleSpec> {
        self.rules().iter().find(|rule| rule.code == code)
    }
}

/// Single structured PII span discovered by a [`PiiPatternDetector`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DetectedPiiSpan {
    /// Inclusive UTF-8 byte start offset in the scanned text.
    pub start: usize,
    /// Exclusive UTF-8 byte end offset in the scanned text.
    pub end: usize,
    /// Stable PII category tag (e.g. `"TAX_ID"`, `"NATIONAL_ID"`, `"PASSPORT"`, `"CARD_PAN"`).
    pub tag_name: &'static str,
}

/// SPI trait for jurisdiction- and vertical-specific structured PII pattern detection.
pub trait PiiPatternDetector: Send + Sync {
    /// Scans `text` and returns non-overlapping structured PII spans sorted by byte offset.
    fn detect_spans(&self, text: &str) -> Vec<DetectedPiiSpan>;
}

/// Default no-op structured [`PiiPatternDetector`] (relies solely on session dictionary literals).
#[derive(Debug, Default, Clone, Copy)]
pub struct NoopPiiPatternDetector;

impl PiiPatternDetector for NoopPiiPatternDetector {
    fn detect_spans(&self, _text: &str) -> Vec<DetectedPiiSpan> {
        Vec::new()
    }
}

/// Verdict returned by [`KAnonymityGuard::evaluate_group`] for aggregate reporting / MCP contexts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KAnonymityVerdict {
    /// Aggregate satisfies both `distinct_subjects >= k` and the dominance ceiling.
    Allowed,
    /// Aggregate has fewer than `k` distinct individuals and must be rolled up / suppressed.
    InsufficientGroupSize {
        /// Observed distinct subject count.
        observed: usize,
        /// Minimum required group size `k`.
        required: usize,
    },
    /// A single subject dominates the aggregate (`2 * max_single > total`) and would be inferable.
    DominanceExceeded,
}

impl KAnonymityVerdict {
    /// Returns `true` when the aggregate may be disclosed directly without anonymization rollup.
    #[must_use]
    pub const fn is_allowed(self) -> bool {
        matches!(self, Self::Allowed)
    }
}

/// SPI trait enforcing `k`-anonymity and single-subject dominance checks on sensitive aggregates.
pub trait KAnonymityGuard: Send + Sync {
    /// Minimum distinct subject count `k` required before disclosing a subgroup aggregate.
    fn min_group_size(&self) -> usize;

    /// Evaluates whether a subgroup of `distinct_subjects` with largest contribution
    /// `max_single_minor` out of `total_minor` satisfies `k`-anonymity and anti-dominance.
    fn evaluate_group(
        &self,
        distinct_subjects: usize,
        max_single_minor: i128,
        total_minor: i128,
    ) -> KAnonymityVerdict;
}

/// Default [`KAnonymityGuard`] enforcing `distinct_subjects >= k` (default `k = 3`) and
/// `2 * max_single_minor <= total_minor` dominance protection.
#[derive(Debug, Clone, Copy)]
pub struct DefaultKAnonymityGuard {
    min_k: usize,
}

impl Default for DefaultKAnonymityGuard {
    fn default() -> Self {
        Self {
            min_k: MIN_K_ANONYMITY,
        }
    }
}

impl DefaultKAnonymityGuard {
    /// Creates a guard with an explicit minimum group size (clamped to `>= 2`).
    #[must_use]
    pub const fn with_min_k(min_k: usize) -> Self {
        Self {
            min_k: if min_k < 2 { 2 } else { min_k },
        }
    }
}

impl KAnonymityGuard for DefaultKAnonymityGuard {
    fn min_group_size(&self) -> usize {
        self.min_k
    }

    fn evaluate_group(
        &self,
        distinct_subjects: usize,
        max_single_minor: i128,
        total_minor: i128,
    ) -> KAnonymityVerdict {
        if distinct_subjects < self.min_k {
            return KAnonymityVerdict::InsufficientGroupSize {
                observed: distinct_subjects,
                required: self.min_k,
            };
        }
        let max_abs = max_single_minor.saturating_abs();
        let total_abs = total_minor.saturating_abs();
        if total_abs > 0 && max_abs.saturating_mul(2) > total_abs {
            return KAnonymityVerdict::DominanceExceeded;
        }
        KAnonymityVerdict::Allowed
    }
}
