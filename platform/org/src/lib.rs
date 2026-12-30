//! Layer 2A Platform SDK Organization, L0..L3 Tenancy Hierarchy, Subdivision Paths,
//! Data Residency Pod metadata, and Temporal External Identity Registry
//! (`#![forbid(unsafe_code)]`, 0% DB/HTTP deps).

#![forbid(unsafe_code)]

pub mod adapters;
pub mod application;
pub mod domain;
pub mod onboarding;
pub mod pii_vault;
pub mod ports;
pub mod tenancy_hierarchy;

pub use domain::residency::{
    EntityTimezone, OrgResidencyMetadata, PodReplicationPolicy, RegionPod,
};
pub use onboarding::{
    DemoSandboxState, OnboardingBranch, OnboardingChecklistStep, OnboardingProgress,
    OnboardingScopeGuard,
};
pub use tenancy_hierarchy::{
    CoreOrganization, ExtIdentityAlias, ExtIdentityLink, ExternalSystemCode, OrgDomainError,
    OrgKind, RefDirection, WriteFenceState, compute_hierarchy_path, rebase_subtree_path,
    reject_binary_uuid_as_prefixed_ulid, resolve_temporal_identity_across_merges,
    validate_non_overlapping_links,
};

/// PostgreSQL Dual-DB parity DDL for `core_organization`, `ref_direction`,
/// `ext_identity_link`, and `ext_identity_alias` with paired `FORCE RLS`.
pub const PG19_HIERARCHY_DDL: &str =
    include_str!("../sql/0001_core_org_direction_and_identity_link.sql");

/// SQLite `STRICT` Dual-DB parity DDL for `core_organization`, `ref_direction`,
/// `ext_identity_link`, and `ext_identity_alias`.
pub const SQLITE_STRICT_HIERARCHY_DDL: &str =
    include_str!("../sql/0001_core_org_direction_and_identity_link_sqlite.sql");

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-org";
