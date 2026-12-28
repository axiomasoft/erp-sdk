//! Domain-neutral Rust authorization engine (`crates/authz`, `#![forbid(unsafe_code)]`, Layer 0):
//! - Five vertical-product SPI traits ([`AbilityCatalog`], [`PersonaCatalog`], [`SodRuleCatalog`],
//!   [`PiiPatternDetector`], [`KAnonymityGuard`])
//! - Compact 128-bit [`AbilityBitMask`], [`WriteTier`], [`SensitivityLevel`], and [`AbilitySpec`]
//! - Generic synchronous [`GenericPdp`] evaluating against any [`AbilityCatalog`]
//! - Recursive [`BoundaryFreePayloadValidator`] and typed [`AbacCondition`] / [`AbacContext`]
//! - [`HumanActorProofVerifier`] and 3-layer XPIA barrier ([`SpotlightingEncoder`],
//!   [`FrozenPlanBounds`], [`TwoSessionTaintAirlock`])
//! - Chunk-boundary-safe streaming [`PiiScrubber`] backed by Aho-Corasick + [`PiiPatternDetector`]
//! - `k`-anonymity and single-contributor dominance guard ([`DefaultKAnonymityGuard`],
//!   [`StickyCohortRouter`]).

#![forbid(unsafe_code)]

pub mod ability;
pub mod bank_memo;
pub mod boundary_abac;
pub mod capability;
pub mod human_actor_proof;
pub mod k_anonymity;
pub mod pdp;
pub mod pii_scrubber;
pub mod scope_guard;
pub mod snapshot_cache;
pub mod spi;
pub mod xpia;

pub use ability::{AbilityBitMask, AbilitySpec, SensitivityLevel, WriteTier};
pub use boundary_abac::{
    AbacCondition, AbacContext, BoundaryFreePayloadValidator, FORBIDDEN_BOUNDARY_KEYS,
    decode_query_component,
};
pub use capability::{CapabilitySet, DynamicAbilitySpec, ModularAbilityRegistry};
pub use human_actor_proof::{
    ExecutionPhase, HumanActorProofVerifier, OperationProofBinding, TrustedMfaEvidence,
};
pub use k_anonymity::{
    CohortBucketSummary, CohortContribution, DefaultKAnonymityGuard, MIN_K_ANONYMITY,
    StickyCohortPlan, StickyCohortRouter, evaluate_sticky_cohort, validate_min_k_anonymity,
};
pub use pdp::{
    DecisionEffect, GenericPdp, GenericPdpDecision, GenericSubjectSnapshot, PdpObligations,
    compute_catalog_merkle_root,
};
pub use pii_scrubber::{
    PiiScrubber, ScrubbedOutput, SessionDictionary, StreamingPiiScrubber, floor_char_boundary,
};
pub use scope_guard::{PolicySnapshotProvider, ScopeGuard, ScopePolicySnapshot};
pub use snapshot_cache::{VersionedSnapshot, ZeroTtlVersionedCache};
pub use spi::{
    AbilityCatalog, DetectedPiiSpan, KAnonymityGuard, KAnonymityVerdict, NoopPiiPatternDetector,
    PersonaCatalog, PersonaDescriptorSpec, PiiPatternDetector, SodGovernanceMode, SodRuleCatalog,
    SodRuleSpec, SodScope, UiDensity,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-authz";
