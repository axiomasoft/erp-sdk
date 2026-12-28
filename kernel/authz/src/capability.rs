//! Scalable, unbounded capability sets and dynamic modular ability registries (`Layer 0`).
//!
//! Complements the fixed 128-bit [`crate::AbilityBitMask`] so host products and external
//! modules can register arbitrarily many namespaced abilities without overflowing a `u128`.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{ModuleId, ProblemDetails};
use erp_sdk_ports::{AbilityDeclaration, AbilitySensitivity, AbilityWriteTier};
use serde::{Deserialize, Serialize};

use crate::ability::{SensitivityLevel, WriteTier};
use crate::spi::AbilityCatalog;

/// Unbounded namespaced capability set (`BTreeSet<String>`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct CapabilitySet(BTreeSet<String>);

impl CapabilitySet {
    /// Creates an empty capability set.
    #[must_use]
    pub fn empty() -> Self {
        Self(BTreeSet::new())
    }

    /// Creates a capability set from any iterator of string keys.
    #[must_use]
    pub fn from_keys<I, S>(keys: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        Self(keys.into_iter().map(Into::into).collect())
    }

    /// Inserts a capability key.
    pub fn insert(&mut self, key: impl Into<String>) {
        self.0.insert(key.into());
    }

    /// Returns `true` when `key` is granted.
    #[must_use]
    pub fn has(&self, key: &str) -> bool {
        self.0.contains(key)
    }

    /// Returns `true` when every required key is granted.
    #[must_use]
    pub fn has_all<S: AsRef<str>>(&self, keys: &[S]) -> bool {
        keys.iter().all(|k| self.0.contains(k.as_ref()))
    }

    /// Returns `true` when at least one key is granted (or `keys` is empty).
    #[must_use]
    pub fn has_any<S: AsRef<str>>(&self, keys: &[S]) -> bool {
        keys.is_empty() || keys.iter().any(|k| self.0.contains(k.as_ref()))
    }

    /// Returns the intersection of two capability sets.
    #[must_use]
    pub fn intersect(&self, other: &Self) -> Self {
        Self(self.0.intersection(&other.0).cloned().collect())
    }

    /// Returns the union of two capability sets.
    #[must_use]
    pub fn union(&self, other: &Self) -> Self {
        Self(self.0.union(&other.0).cloned().collect())
    }

    /// Returns a copy with all keys from `denied` removed.
    #[must_use]
    pub fn without(&self, denied: &Self) -> Self {
        Self(self.0.difference(&denied.0).cloned().collect())
    }

    /// Returns the number of granted capability keys.
    #[must_use]
    pub fn len(&self) -> usize {
        self.0.len()
    }

    /// Returns `true` if no capabilities are granted.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// Iterates granted capability keys in sorted order.
    pub fn iter(&self) -> impl Iterator<Item = &str> {
        self.0.iter().map(String::as_str)
    }
}

/// Normalized ability specification stored in [`ModularAbilityRegistry`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DynamicAbilitySpec {
    /// Canonical ability key (e.g. `"credit_limit.policy.write"`).
    pub key: String,
    /// Owning module identifier (`None` for host static catalog abilities).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub module_id: Option<ModuleId>,
    /// Write risk tier.
    pub write_tier: AbilityWriteTier,
    /// Sensitivity classification.
    pub sensitivity: AbilitySensitivity,
    /// Whether `ActorKind::Ai` is strictly forbidden.
    pub ai_forbidden: bool,
    /// Whether a verified `HumanActorProof` is required.
    pub requires_human_proof: bool,
    /// Operator-facing description.
    pub description: String,
}

impl From<AbilityDeclaration> for DynamicAbilitySpec {
    fn from(d: AbilityDeclaration) -> Self {
        Self {
            key: d.key,
            module_id: Some(d.module_id),
            write_tier: d.write_tier,
            sensitivity: d.sensitivity,
            ai_forbidden: d.ai_forbidden,
            requires_human_proof: d.requires_human_proof,
            description: d.description,
        }
    }
}

const fn map_write_tier(tier: WriteTier) -> AbilityWriteTier {
    match tier {
        WriteTier::Tier0Read => AbilityWriteTier::Read,
        WriteTier::Tier1Draft => AbilityWriteTier::DraftWrite,
        WriteTier::Tier2Commit => AbilityWriteTier::CommitWrite,
        WriteTier::Tier3Critical => AbilityWriteTier::Critical,
    }
}

const fn map_sensitivity(level: SensitivityLevel) -> AbilitySensitivity {
    match level {
        SensitivityLevel::Public => AbilitySensitivity::Public,
        SensitivityLevel::Internal => AbilitySensitivity::Internal,
        SensitivityLevel::Commercial | SensitivityLevel::SensitiveArticle => {
            AbilitySensitivity::Confidential
        }
        SensitivityLevel::PiiSubject | SensitivityLevel::ExecutivePayroll => {
            AbilitySensitivity::Restricted
        }
    }
}

/// Dynamic ability registry ingesting both static [`AbilityCatalog`]s and module declarations.
#[derive(Debug, Clone, Default)]
pub struct ModularAbilityRegistry {
    abilities: BTreeMap<String, DynamicAbilitySpec>,
}

impl ModularAbilityRegistry {
    /// Creates an empty registry.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Registers every ability from a static Layer-0/product [`AbilityCatalog`].
    pub fn register_static_catalog(
        &mut self,
        catalog: &dyn AbilityCatalog,
    ) -> Result<(), ProblemDetails> {
        for spec in catalog.abilities() {
            let entry = DynamicAbilitySpec {
                key: spec.key.to_owned(),
                module_id: None,
                write_tier: map_write_tier(spec.write_tier),
                sensitivity: map_sensitivity(spec.sensitivity),
                ai_forbidden: spec.ai_forbidden,
                requires_human_proof: spec.write_tier == WriteTier::Tier3Critical,
                description: spec.key.to_owned(),
            };
            self.insert_checked(entry)?;
        }
        Ok(())
    }

    /// Registers a module-owned [`AbilityDeclaration`], rejecting ownership collisions (`409`).
    pub fn register_declaration(&mut self, decl: AbilityDeclaration) -> Result<(), ProblemDetails> {
        if decl.key.trim().is_empty() {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                "ability key must not be empty",
            )
            .with_status(400));
        }
        self.insert_checked(DynamicAbilitySpec::from(decl))
    }

    fn insert_checked(&mut self, spec: DynamicAbilitySpec) -> Result<(), ProblemDetails> {
        if let Some(existing) = self.abilities.get(&spec.key)
            && existing.module_id != spec.module_id
        {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!(
                    "ability `{}` is already owned by module `{:?}`",
                    spec.key, existing.module_id
                ),
            )
            .with_status(409));
        }
        self.abilities.insert(spec.key.clone(), spec);
        Ok(())
    }

    /// Looks up an ability specification by key.
    #[must_use]
    pub fn lookup(&self, key: &str) -> Option<&DynamicAbilitySpec> {
        self.abilities.get(key)
    }

    /// Returns `true` when `key` is known and marked `ai_forbidden`.
    #[must_use]
    pub fn is_ai_forbidden(&self, key: &str) -> bool {
        self.abilities.get(key).is_some_and(|a| a.ai_forbidden)
    }

    /// Lists all ability keys owned by `module_id`.
    #[must_use]
    pub fn list_by_module(&self, module_id: &ModuleId) -> Vec<DynamicAbilitySpec> {
        self.abilities
            .values()
            .filter(|a| a.module_id.as_ref() == Some(module_id))
            .cloned()
            .collect()
    }

    /// Removes all abilities registered by `module_id` (used during module uninstall).
    pub fn unregister_module(&mut self, module_id: &ModuleId) {
        self.abilities
            .retain(|_, spec| spec.module_id.as_ref() != Some(module_id));
    }

    /// Total number of registered abilities.
    #[must_use]
    pub fn len(&self) -> usize {
        self.abilities.len()
    }

    /// Returns `true` when no abilities are registered.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.abilities.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capability_set_and_registry_exceed_128_and_prevent_conflicts() -> Result<(), ProblemDetails>
    {
        let mut reg = ModularAbilityRegistry::new();
        let mod_a = ModuleId::parse("vendor.mod_a")?;
        let mod_b = ModuleId::parse("vendor.mod_b")?;
        for i in 0..160 {
            reg.register_declaration(AbilityDeclaration {
                key: format!("vendor.mod_a.op_{i}"),
                module_id: mod_a.clone(),
                write_tier: AbilityWriteTier::Read,
                sensitivity: AbilitySensitivity::Internal,
                ai_forbidden: i == 0,
                requires_human_proof: false,
                description: "op".to_owned(),
            })?;
        }
        assert_eq!(reg.len(), 160);
        assert!(reg.is_ai_forbidden("vendor.mod_a.op_0"));

        let collision = reg.register_declaration(AbilityDeclaration {
            key: "vendor.mod_a.op_0".to_owned(),
            module_id: mod_b,
            write_tier: AbilityWriteTier::Read,
            sensitivity: AbilitySensitivity::Public,
            ai_forbidden: false,
            requires_human_proof: false,
            description: "conflict".to_owned(),
        });
        assert_eq!(collision.err().map(|e| e.status), Some(409));

        reg.unregister_module(&mod_a);
        assert!(reg.is_empty());
        Ok(())
    }
}
