//! Domain-neutral capability primitives: [`WriteTier`], [`SensitivityLevel`], [`AbilitySpec`],
//! and O(1) 128-bit [`AbilityBitMask`].

use serde::{Deserialize, Serialize};

use crate::spi::AbilityCatalog;

/// Mutation risk tier (`write_tier 0..=3`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WriteTier {
    /// `0` (`tier_0_read`): read-only, calculations without mutations, `explain`.
    Tier0Read = 0,
    /// `1` (`tier_1_draft`): reversible drafts and staging without ledger posting.
    Tier1Draft = 1,
    /// `2` (`tier_2_commit`): operational/subledger posting, master-data mutations.
    Tier2Commit = 2,
    /// `3` (`tier_3_critical`): irreversible external effects, signatures, seals, shredding.
    Tier3Critical = 3,
}

impl WriteTier {
    /// Canonical storage `risk_class` string.
    #[must_use]
    pub const fn as_risk_class(self) -> &'static str {
        match self {
            Self::Tier0Read => "tier_0_read",
            Self::Tier1Draft => "tier_1_draft",
            Self::Tier2Commit => "tier_2_commit",
            Self::Tier3Critical => "tier_3_critical",
        }
    }
}

/// Sensitivity classification of an ability.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SensitivityLevel {
    /// Non-sensitive public metadata.
    Public,
    /// Internal tenant operational metadata.
    Internal,
    /// Commercial operational data.
    Commercial,
    /// Sensitive article / category requiring row-level masking.
    SensitiveArticle,
    /// Personal data (`pii_vault_*`, requires synchronous `authz_read_audit`).
    PiiSubject,
    /// Individual / executive compensation data (requires synchronous `authz_read_audit`).
    ExecutivePayroll,
}

impl SensitivityLevel {
    /// Whether reads under this sensitivity unconditionally trigger `AuditReadObligation`.
    #[must_use]
    pub const fn requires_audit_read(self) -> bool {
        matches!(self, Self::PiiSubject | Self::ExecutivePayroll)
    }

    /// Canonical storage string.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Public => "public",
            Self::Internal => "internal",
            Self::Commercial => "commercial",
            Self::SensitiveArticle => "sensitive_article",
            Self::PiiSubject => "pii_subject",
            Self::ExecutivePayroll => "executive_payroll",
        }
    }
}

/// Static specification of a registered `authz_ability` entry.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AbilitySpec {
    /// Dense bit index (`0..128`) used for O(1) bitmask PDP checks.
    pub bit_index: u8,
    /// Hierarchical ability key (`domain.resource[.sub].verb`).
    pub key: &'static str,
    /// Target resource type (`core_organization`, `doc_header`, ...).
    pub resource_type: &'static str,
    /// Mutation tier (`0..=3`).
    pub write_tier: WriteTier,
    /// Data sensitivity level.
    pub sensitivity: SensitivityLevel,
    /// Hard AI execution prohibition for critical external/legal actions.
    pub ai_forbidden: bool,
    /// Whether step-up MFA (`HumanActorProof`) is required.
    pub requires_mfa: bool,
    /// Whether an ABAC amount limit (`amount_minor <= limit` or `'unlimited'`) is mandatory.
    pub amount_limit_required: bool,
}

/// Compact 128-bit bitset of abilities for sub-microsecond PDP evaluation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Hash)]
pub struct AbilityBitMask(pub u128);

impl AbilityBitMask {
    /// Empty mask.
    pub const EMPTY: Self = Self(0);

    /// Inserts `bit_index` into the mask.
    #[must_use]
    pub const fn with_bit(self, bit_index: u8) -> Self {
        if bit_index >= 128 {
            return self;
        }
        Self(self.0 | (1u128 << bit_index))
    }

    /// Returns `true` iff `bit_index` is set.
    #[must_use]
    pub const fn contains_bit(self, bit_index: u8) -> bool {
        if bit_index >= 128 {
            return false;
        }
        (self.0 & (1u128 << bit_index)) != 0
    }

    /// Bitwise intersection (`user_abilities ∩ persona_mask`).
    #[must_use]
    pub const fn intersect(self, other: Self) -> Self {
        Self(self.0 & other.0)
    }

    /// Bitwise union (`∪ abilities(roles)`).
    #[must_use]
    pub const fn union(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }

    /// Clears all bits set in `excluded`.
    #[must_use]
    pub const fn without_mask(self, excluded: Self) -> Self {
        Self(self.0 & !excluded.0)
    }

    /// Builds a mask from ability keys using `catalog`, ignoring unknown keys.
    #[must_use]
    pub fn from_keys_in(catalog: &dyn AbilityCatalog, keys: &[&str]) -> Self {
        let mut mask = Self::EMPTY;
        for key in keys {
            if let Some(spec) = catalog.lookup(key) {
                mask = mask.with_bit(spec.bit_index);
            }
        }
        mask
    }

    /// Returns canonical sorted ability keys set in this mask according to `catalog`.
    #[must_use]
    pub fn to_sorted_keys_in(self, catalog: &dyn AbilityCatalog) -> Vec<&'static str> {
        let mut keys: Vec<&'static str> = catalog
            .abilities()
            .iter()
            .filter(|a| self.contains_bit(a.bit_index))
            .map(|a| a.key)
            .collect();
        keys.sort_unstable();
        keys
    }
}
