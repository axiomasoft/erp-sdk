//! Pure Layer 2A domain model for L0..L3 tenancy hierarchy (`core_organization`,
//! `ref_direction` materialized paths, `ext_identity_link`, and `ext_identity_alias`).
//!
//! Strictly 0 DB/HTTP runtime dependencies (`0 sqlx`, `0 rusqlite`, `0 axum`).

mod external_identity;
pub use external_identity::ExtIdentityAlias;
pub use external_identity::ExtIdentityLink;
pub use external_identity::ExternalSystemCode;
pub use external_identity::reject_binary_uuid_as_prefixed_ulid;
pub use external_identity::resolve_temporal_identity_across_merges;
pub use external_identity::validate_non_overlapping_links;

use axioma_core::{OrgId, PartyId, PrefixedUlid, TenantId};
use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Errors returned by L0..L3 organization & identity hierarchy invariant checks.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum OrgDomainError {
    /// Virtual elimination entity must not have `self_party_id` or `tax_registration_id`.
    #[error(
        "VIRTUAL_ELIMINATION organization must have self_party_id = None and tax_registration_id = None"
    )]
    VirtualEliminationHasPartyOrTaxId,

    /// Invalid subdivision tax code (must be exactly 9 ASCII digits).
    #[error("invalid 9-digit branch tax code `{0}`")]
    InvalidBranchTaxCode(String),

    /// Invalid territory/municipality code (must be 8 or 11 ASCII digits).
    #[error("invalid 8/11-digit territory code `{0}`")]
    InvalidTerritoryCode(String),

    /// Invalid materialized hierarchy path.
    #[error("invalid hierarchy_path `{0}`")]
    InvalidHierarchyPath(String),

    /// Parent direction belongs to a different organization or invalid parent hierarchy.
    #[error("cross-org or cyclic direction parentage for `{0}`")]
    InvalidDirectionParentage(String),

    /// Temporal window is invalid (`valid_to <= valid_from` or superseded link without `valid_to`).
    #[error("invalid temporal window: valid_to ({valid_to}) <= valid_from ({valid_from})")]
    InvalidTemporalWindow {
        /// Window start timestamp.
        valid_from: i64,
        /// Window end timestamp.
        valid_to: i64,
    },

    /// Overlapping validity windows `[valid_from, valid_to)` detected for the same external identity.
    #[error(
        "overlapping temporal identity links for external_id `{external_id}` at timestamp {at_utc_ms}"
    )]
    OverlappingTemporalIdentity {
        /// External identifier with conflicting active links.
        external_id: String,
        /// Query or overlap start timestamp (Unix ms).
        at_utc_ms: i64,
    },

    /// Binary UUIDv7 / raw UUID casting into `PrefixedUlid` is strictly forbidden.
    #[error("binary UUID casting into PrefixedUlid is forbidden; use ext_identity_link: `{0}`")]
    BinaryUuidCastForbidden(String),

    /// Non-monotonic placement epoch rollback attempted.
    #[error("placement_epoch rollback forbidden ({current} -> {proposed})")]
    PlacementEpochRollback {
        /// Current epoch.
        current: i64,
        /// Proposed lower epoch.
        proposed: i64,
    },

    /// Invalid prefixed ULID or empty name.
    #[error("invalid identifier or field: {0}")]
    InvalidField(String),
}

/// Organization kind at Layer L2 (`ADR-011`, `DDL 02 §1.1`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum OrgKind {
    /// Standard legal entity.
    LegalEntity,
    /// Sole proprietor.
    SoleProprietor,
    /// Virtual elimination entity for holding consolidation (must have `self_party_id = None`).
    VirtualElimination,
}

impl OrgKind {
    /// Canonical SQL enum string representation.
    #[must_use]
    pub const fn as_sql_str(self) -> &'static str {
        match self {
            Self::LegalEntity => "LEGAL_ENTITY",
            Self::SoleProprietor => "SOLE_PROPRIETOR",
            Self::VirtualElimination => "VIRTUAL_ELIMINATION",
        }
    }
}

/// Local write fence state on `core_organization` (`ADR-009`, `DDL 02 §1.1`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum WriteFenceState {
    /// Normal read-write state.
    Active,
    /// Cutover drain freeze; mutations rejected with `55000 AXIOMA_PLACEMENT_FENCED`.
    DrainingFreeze,
    /// Evacuated to another pod; source copy is strictly read-only.
    MovedReadOnly,
    /// Archived read-only organization.
    ArchivedReadOnly,
}

impl WriteFenceState {
    /// Canonical SQL enum string representation.
    #[must_use]
    pub const fn as_sql_str(self) -> &'static str {
        match self {
            Self::Active => "ACTIVE",
            Self::DrainingFreeze => "DRAINING_FREEZE",
            Self::MovedReadOnly => "MOVED_READ_ONLY",
            Self::ArchivedReadOnly => "ARCHIVED_READ_ONLY",
        }
    }
}

/// L2 Organization entity (`core_organization`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CoreOrganization {
    /// Primary key (`org_...`).
    pub id: OrgId,
    /// Owning L1 tenant/holding account (`ten_...`).
    pub tenant_account_id: Option<TenantId>,
    /// Organization kind.
    pub org_kind: OrgKind,
    /// Display name.
    pub name: String,
    /// Country/jurisdiction reference identifier.
    pub country_jurisdiction_id: String,
    /// Functional currency ISO 4217 code (e.g. `"RUB"`).
    pub functional_currency: String,
    /// Optional self-party (`None` required for `VirtualElimination`).
    pub self_party_id: Option<PartyId>,
    /// Optional non-unique statutory tax registration identifier (`None` for `VirtualElimination`).
    /// Multi-country identifiers and shared VAT group TRNs live in `party_identifiers` and `tax_group_memberships`.
    pub tax_registration_id: Option<String>,
    /// Monotonic placement epoch (`>= 1`).
    pub placement_epoch: i64,
    /// Local write fence state.
    pub write_fence_state: WriteFenceState,
    /// Canonical JSON settings string.
    pub settings_jcs: String,
    /// Monotonic period lock watermark (Unix ms).
    pub period_locked_until: Option<i64>,
    /// Creation timestamp (Unix ms).
    pub created_at_utc_ms: i64,
    /// Soft delete timestamp (Unix ms).
    pub deleted_at_utc_ms: Option<i64>,
}

impl CoreOrganization {
    /// Validates domain invariants for `core_organization`.
    pub fn validate(&self) -> Result<(), OrgDomainError> {
        if self.name.trim().is_empty() {
            return Err(OrgDomainError::InvalidField(
                "organization name must not be empty".to_owned(),
            ));
        }
        if self.placement_epoch < 1 {
            return Err(OrgDomainError::InvalidField(
                "placement_epoch must be >= 1".to_owned(),
            ));
        }
        if self.org_kind == OrgKind::VirtualElimination
            && (self.self_party_id.is_some() || self.tax_registration_id.is_some())
        {
            return Err(OrgDomainError::VirtualEliminationHasPartyOrTaxId);
        }
        Ok(())
    }

    /// Advances `placement_epoch` monotonically, rejecting any rollback.
    pub fn advance_placement_epoch(&mut self, next_epoch: i64) -> Result<(), OrgDomainError> {
        if next_epoch < self.placement_epoch {
            return Err(OrgDomainError::PlacementEpochRollback {
                current: self.placement_epoch,
                proposed: next_epoch,
            });
        }
        self.placement_epoch = next_epoch;
        Ok(())
    }
}

/// L3 Subdivision / Responsibility Center / Branch Unit (`ref_direction`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RefDirection {
    /// Primary key (`dir_...`).
    pub id: PrefixedUlid,
    /// Owning L2 organization (`org_...`).
    pub org_id: OrgId,
    /// Optional parent direction within the same organization.
    pub parent_id: Option<PrefixedUlid>,
    /// Materialized path `/org_.../dir_.../` avoiding recursive CTEs.
    pub hierarchy_path: String,
    /// Subdivision display name.
    pub name: String,
    /// Bytewise sort key (`COLLATE "C"`).
    pub name_sort_key: String,
    /// Optional 9-digit branch tax sub-code (optional branch tax sub-code).
    pub tax_sub_code: Option<String>,
    /// Optional 8- or 11-digit municipality/territory code (`territory_code` SQL column).
    pub territory_code: Option<String>,
    /// Active status flag.
    pub is_active: bool,
    /// Creation timestamp (Unix ms).
    pub created_at_utc_ms: i64,
}

impl RefDirection {
    /// Validates `RefDirection` field formats and materialized path invariants.
    pub fn validate(&self) -> Result<(), OrgDomainError> {
        if self.name.trim().is_empty() {
            return Err(OrgDomainError::InvalidField(
                "direction name must not be empty".to_owned(),
            ));
        }
        if let Some(code) = &self.tax_sub_code
            && !(code.len() == 9 && code.bytes().all(|b| b.is_ascii_digit()))
        {
            return Err(OrgDomainError::InvalidBranchTaxCode(code.clone()));
        }
        if let Some(code) = &self.territory_code
            && !((code.len() == 8 || code.len() == 11) && code.bytes().all(|b| b.is_ascii_digit()))
        {
            return Err(OrgDomainError::InvalidTerritoryCode(code.clone()));
        }
        let segments = direction_path(&self.hierarchy_path)?;
        if segments[0] != self.org_id.as_str() || segments.last() != Some(&self.id.as_str()) {
            return Err(OrgDomainError::InvalidHierarchyPath(
                self.hierarchy_path.clone(),
            ));
        }
        let parent = (segments.len() > 2).then(|| segments[segments.len() - 2]);
        if self.parent_id.as_ref().map(PrefixedUlid::as_str) != parent {
            return Err(OrgDomainError::InvalidDirectionParentage(
                self.id.to_string(),
            ));
        }
        Ok(())
    }
}

/// Computes the deterministic materialized `hierarchy_path` for a node in `ref_direction`.
///
/// Rejects a parent from another organization and a parent path that already contains `node_id`.
pub fn compute_hierarchy_path(
    org_id: &OrgId,
    parent: Option<&RefDirection>,
    node_id: &PrefixedUlid,
) -> Result<String, OrgDomainError> {
    if node_id.prefix() != "dir" {
        return Err(OrgDomainError::InvalidDirectionParentage(
            node_id.to_string(),
        ));
    }
    match parent {
        None => Ok(format!("/{}/{}/", org_id.as_str(), node_id.as_str())),
        Some(p) => {
            if &p.org_id != org_id {
                return Err(OrgDomainError::InvalidDirectionParentage(p.id.to_string()));
            }
            p.validate()?;
            if p.hierarchy_path.split('/').any(|id| id == node_id.as_str()) {
                return Err(OrgDomainError::InvalidDirectionParentage(
                    node_id.to_string(),
                ));
            }
            Ok(format!("{}{}/", p.hierarchy_path, node_id.as_str()))
        }
    }
}

/// Rebases a descendant `hierarchy_path` when an ancestor subtree moves from `old_prefix` to `new_prefix`.
///
/// `new_prefix` must be outside `old_prefix`. A move under the node's own subtree is a cycle.
pub fn rebase_subtree_path(
    current_path: &str,
    old_prefix: &str,
    new_prefix: &str,
) -> Result<String, OrgDomainError> {
    let old = direction_path(old_prefix)?;
    let new = direction_path(new_prefix)?;
    if old[0] != new[0] || old.last() != new.last() {
        return Err(OrgDomainError::InvalidDirectionParentage(
            new_prefix.to_owned(),
        ));
    }
    let suffix = current_path
        .strip_prefix(old_prefix)
        .ok_or_else(|| OrgDomainError::InvalidHierarchyPath(current_path.to_owned()))?;
    direction_path(current_path)?;
    let rebased = format!("{new_prefix}{suffix}");
    direction_path(&rebased)?;
    Ok(rebased)
}

/// Valid paths have an organization, one or more distinct directions and both slashes.
fn direction_path(path: &str) -> Result<Vec<&str>, OrgDomainError> {
    let invalid = || OrgDomainError::InvalidHierarchyPath(path.to_owned());
    let inner = path
        .strip_prefix('/')
        .and_then(|p| p.strip_suffix('/'))
        .ok_or_else(invalid)?;
    let segments: Vec<_> = inner.split('/').collect();
    if segments.len() < 2 || OrgId::parse(segments[0]).is_err() {
        return Err(invalid());
    }
    let mut seen = std::collections::BTreeSet::new();
    for &segment in &segments[1..] {
        PrefixedUlid::parse_with_prefix("dir", segment).map_err(|_| invalid())?;
        if !seen.insert(segment) {
            return Err(OrgDomainError::InvalidDirectionParentage(path.to_owned()));
        }
    }
    Ok(segments)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn direction(
        org: &OrgId,
        id: PrefixedUlid,
        parent_id: Option<PrefixedUlid>,
        path: String,
    ) -> RefDirection {
        RefDirection {
            id,
            org_id: org.clone(),
            parent_id,
            hierarchy_path: path,
            name: "Branch".to_owned(),
            name_sort_key: "branch".to_owned(),
            tax_sub_code: None,
            territory_code: None,
            is_active: true,
            created_at_utc_ms: 0,
        }
    }

    #[test]
    fn hierarchy_rejects_move_under_own_descendant() -> Result<(), Box<dyn std::error::Error>> {
        let org = OrgId::from_parts(1, 0, 1);
        let node_a = PrefixedUlid::from_parts("dir", 1, 0, 1)?;
        let node_b = PrefixedUlid::from_parts("dir", 1, 0, 2)?;
        let node_c = PrefixedUlid::from_parts("dir", 1, 0, 3)?;
        let org_s = org.as_str();
        let old = format!("/{org_s}/{}/", node_a.as_str());
        let child = format!("/{org_s}/{}/{}/", node_a.as_str(), node_b.as_str());
        let outside = format!("/{org_s}/{}/{}/", node_c.as_str(), node_a.as_str());
        assert_eq!(
            rebase_subtree_path(&child, &old, &outside)?,
            format!(
                "/{org_s}/{}/{}/{}/",
                node_c.as_str(),
                node_a.as_str(),
                node_b.as_str()
            )
        );
        let foreign = old.replace(org_s, OrgId::from_parts(1, 0, 2).as_str());
        assert!(rebase_subtree_path(&child, &old, &foreign).is_err());
        assert!(rebase_subtree_path(&child, &old, &format!("/{org_s}/{node_c}/")).is_err());
        let inconsistent = direction(&org, node_b.clone(), Some(node_c.clone()), child.clone());
        assert!(inconsistent.validate().is_err());
        assert!(compute_hierarchy_path(&org, Some(&inconsistent), &node_c).is_err());
        let cyclic_prefix = format!(
            "/{org_s}/{}/{}/{}/",
            node_a.as_str(),
            node_b.as_str(),
            node_a.as_str()
        );
        assert!(
            rebase_subtree_path(&child, &old, &cyclic_prefix).is_err(),
            "rebase under own descendant must fail"
        );
        let parent = direction(&org, node_b.clone(), Some(node_a.clone()), child.clone());
        assert!(parent.validate().is_ok());
        assert!(
            compute_hierarchy_path(&org, Some(&parent), &node_a).is_err(),
            "node must not be parented by its own descendant"
        );
        let cyclic = direction(
            &org,
            node_a.clone(),
            Some(node_b),
            format!("{child}{}/", node_a.as_str()),
        );
        assert!(
            cyclic.validate().is_err(),
            "materialized path must not repeat the node"
        );
        Ok(())
    }
}
