//! Universal module/plugin manifest, dependency specification, and lifecycle state machine (`Layer 0`).

use std::collections::BTreeSet;
use std::fmt;

use semver::{Version, VersionReq};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::problem::ProblemDetails;

/// Validated canonical module slug (`2..=64` chars, starts with `[a-z]`, body `[a-z0-9._-]`).
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct ModuleId(String);

impl ModuleId {
    /// Parses and validates a module identifier slug.
    pub fn parse(raw: &str) -> Result<Self, ProblemDetails> {
        let bytes = raw.as_bytes();
        let valid_len = (2..=64).contains(&bytes.len());
        let valid_start = bytes.first().is_some_and(u8::is_ascii_lowercase);
        let valid_body = bytes.iter().all(|b| {
            b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-')
        });
        if !valid_len || !valid_start || !valid_body || raw.contains("..") {
            return Err(ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!(
                    "invalid module id `{raw}`: expected 2..=64 chars matching ^[a-z][a-z0-9._-]*$"
                ),
            )
            .with_status(400));
        }
        Ok(Self(raw.to_owned()))
    }

    /// Returns the raw module slug string.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for ModuleId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl TryFrom<String> for ModuleId {
    type Error = ProblemDetails;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        Self::parse(&value)
    }
}

impl From<ModuleId> for String {
    fn from(value: ModuleId) -> Self {
        value.0
    }
}

/// Trust tier governing extension slot permissions and deterministic sort priority.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TrustTier {
    /// Built-in or vendor first-party module bundled with the host product.
    FirstParty = 0,
    /// Reviewed and verified partner extension.
    Verified = 1,
    /// Third-party community extension subject to strict slot bans.
    Community = 2,
}

/// Deterministic lifecycle states for a host-managed module.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ModuleLifecycleState {
    /// Manifest validated and handlers/contributions registered.
    Registered,
    /// Currently running `boot` hook.
    Booting,
    /// `boot` hook completed successfully.
    Booted,
    /// `ready` hook completed; module is serving live traffic.
    Ready,
    /// Currently draining and executing `shutdown` hook.
    ShuttingDown,
    /// Cleanly stopped.
    Stopped,
    /// Uninstalled and unregistered from host registries.
    Uninstalled,
    /// Failed during a lifecycle transition.
    Failed,
}

impl ModuleLifecycleState {
    /// Returns `true` if transitioning from `self` to `next` obeys the lifecycle graph.
    #[must_use]
    pub const fn can_transition_to(self, next: Self) -> bool {
        matches!(
            (self, next),
            (
                Self::Registered,
                Self::Booting | Self::Uninstalled | Self::Failed
            ) | (Self::Booting, Self::Booted | Self::Failed)
                | (
                    Self::Booted,
                    Self::Ready | Self::ShuttingDown | Self::Failed
                )
                | (Self::Ready, Self::ShuttingDown | Self::Failed)
                | (Self::ShuttingDown, Self::Stopped | Self::Failed)
                | (Self::Stopped, Self::Booting | Self::Uninstalled)
                | (
                    Self::Failed,
                    Self::ShuttingDown | Self::Stopped | Self::Uninstalled
                )
        )
    }

    /// Attempts a validated lifecycle state transition.
    pub fn transition_to(self, next: Self) -> Result<Self, ProblemDetails> {
        if !self.can_transition_to(next) {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                format!("illegal module lifecycle transition: {self:?} -> {next:?}"),
            )
            .with_status(409));
        }
        Ok(next)
    }
}

/// Declared dependency on another module with SemVer compatibility requirement.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleDependency {
    /// Required module identifier.
    pub module_id: ModuleId,
    /// SemVer requirement string (e.g. `"^1.0.0"`).
    pub version_req: String,
    /// Whether the module can boot if this dependency is absent.
    #[serde(default)]
    pub optional: bool,
}

/// Declarative feature flag exposed by a module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FeatureFlagSpec {
    /// Unique feature flag key.
    pub key: String,
    /// Default enabled state when not overridden by runtime config.
    pub default_enabled: bool,
    /// Short operator-facing description.
    pub description: String,
}

/// Typed value kind for declarative module settings.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ModuleSettingKind {
    /// UTF-8 string value.
    String,
    /// Signed 64-bit integer value.
    Int64,
    /// Boolean flag value.
    Bool,
    /// Exact ISO 4217 money wire object (`{"currency":"...","minor":"..."}`).
    MoneyMinor,
    /// Structured JSON value (zero floats).
    Json,
}

/// Declarative configuration setting owned by a module.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleSettingSpec {
    /// Unique setting key within the module.
    pub key: String,
    /// Expected typed value kind.
    pub kind: ModuleSettingKind,
    /// Whether an explicit value is required before boot.
    #[serde(default)]
    pub required: bool,
    /// Optional default value when not supplied by host config.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub default_value: Option<Value>,
    /// Short operator-facing description.
    pub description: String,
}

/// Universal declarative module/plugin manifest (`Layer 0`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleManifest {
    /// Unique canonical module identifier.
    pub id: ModuleId,
    /// Human-readable display name.
    pub name: String,
    /// SemVer module version (e.g. `"1.0.0"`).
    pub version: String,
    /// Compatible SDK SemVer requirement (e.g. `">=0.1.0, <1.0.0"`).
    pub sdk_version_req: String,
    /// Brief module summary.
    pub description: String,
    /// Extension trust tier.
    pub trust_tier: TrustTier,
    /// Ordered module dependencies.
    #[serde(default)]
    pub dependencies: Vec<ModuleDependency>,
    /// Capabilities provided by this module.
    #[serde(default)]
    pub capabilities: BTreeSet<String>,
    /// Feature flags declared by this module.
    #[serde(default)]
    pub feature_flags: Vec<FeatureFlagSpec>,
    /// Configuration settings declared by this module.
    #[serde(default)]
    pub settings: Vec<ModuleSettingSpec>,
    /// Authorization ability keys declared by this module.
    #[serde(default)]
    pub declared_abilities: Vec<String>,
    /// Commercial entitlement slots required to activate this module.
    #[serde(default)]
    pub required_entitlement_slots: Vec<String>,
}

impl ModuleManifest {
    /// Validates all SemVer strings, uniqueness invariants, and dependency hygiene.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        let invalid = |msg: String| {
            ProblemDetails::from_code("axioma.validation.invalid_payload", msg).with_status(400)
        };
        if self.name.trim().is_empty() {
            return Err(invalid(format!(
                "module `{}` name must not be empty",
                self.id
            )));
        }
        Version::parse(&self.version).map_err(|e| {
            invalid(format!(
                "module `{}` has invalid semver version `{}`: {e}",
                self.id, self.version
            ))
        })?;
        VersionReq::parse(&self.sdk_version_req).map_err(|e| {
            invalid(format!(
                "module `{}` has invalid sdkVersionReq `{}`: {e}",
                self.id, self.sdk_version_req
            ))
        })?;

        let mut seen_deps = BTreeSet::new();
        for dep in &self.dependencies {
            if dep.module_id == self.id {
                return Err(invalid(format!(
                    "module `{}` must not depend on itself",
                    self.id
                )));
            }
            if !seen_deps.insert(dep.module_id.clone()) {
                return Err(invalid(format!(
                    "module `{}` declares duplicate dependency `{}`",
                    self.id, dep.module_id
                )));
            }
            VersionReq::parse(&dep.version_req).map_err(|e| {
                invalid(format!(
                    "module `{}` dependency `{}` has invalid versionReq `{}`: {e}",
                    self.id, dep.module_id, dep.version_req
                ))
            })?;
        }

        let mut seen_flags = BTreeSet::new();
        for flag in &self.feature_flags {
            if flag.key.trim().is_empty() || !seen_flags.insert(&flag.key) {
                return Err(invalid(format!(
                    "module `{}` has empty or duplicate feature flag `{}`",
                    self.id, flag.key
                )));
            }
        }

        let mut seen_settings = BTreeSet::new();
        for setting in &self.settings {
            if setting.key.trim().is_empty() || !seen_settings.insert(&setting.key) {
                return Err(invalid(format!(
                    "module `{}` has empty or duplicate setting `{}`",
                    self.id, setting.key
                )));
            }
        }
        Ok(())
    }

    /// Parses [`Self::version`] as a [`semver::Version`].
    pub fn parsed_version(&self) -> Result<Version, ProblemDetails> {
        Version::parse(&self.version).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("invalid module version `{}`: {e}", self.version),
            )
            .with_status(400)
        })
    }

    /// Checks whether `host_sdk_version` satisfies [`Self::sdk_version_req`].
    pub fn is_compatible_with_sdk(
        &self,
        host_sdk_version: &Version,
    ) -> Result<bool, ProblemDetails> {
        let req = VersionReq::parse(&self.sdk_version_req).map_err(|e| {
            ProblemDetails::from_code(
                "axioma.validation.invalid_payload",
                format!("invalid sdkVersionReq `{}`: {e}", self.sdk_version_req),
            )
            .with_status(400)
        })?;
        Ok(req.matches(host_sdk_version))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn module_manifest_validates_semver_and_rejects_self_dependency() -> Result<(), ProblemDetails>
    {
        let id = ModuleId::parse("vendor.sample_mod")?;
        let manifest = ModuleManifest {
            id: id.clone(),
            name: "Sample Module".to_owned(),
            version: "1.2.3".to_owned(),
            sdk_version_req: "^0.2.0".to_owned(),
            description: "Test module".to_owned(),
            trust_tier: TrustTier::Verified,
            dependencies: vec![ModuleDependency {
                module_id: ModuleId::parse("core.shell")?,
                version_req: ">=0.1.0".to_owned(),
                optional: false,
            }],
            capabilities: BTreeSet::from(["sample.read".to_owned()]),
            feature_flags: vec![],
            settings: vec![],
            declared_abilities: vec!["sample.item.read".to_owned()],
            required_entitlement_slots: vec![],
        };
        manifest.validate()?;
        assert!(manifest.is_compatible_with_sdk(&Version::new(0, 2, 1))?);
        assert!(!manifest.is_compatible_with_sdk(&Version::new(1, 0, 0))?);

        let mut bad = manifest;
        bad.dependencies.push(ModuleDependency {
            module_id: id,
            version_req: "^1.0.0".to_owned(),
            optional: false,
        });
        assert!(bad.validate().is_err());
        Ok(())
    }

    #[test]
    fn lifecycle_state_machine_blocks_illegal_transitions() -> Result<(), ProblemDetails> {
        let s = ModuleLifecycleState::Registered
            .transition_to(ModuleLifecycleState::Booting)?
            .transition_to(ModuleLifecycleState::Booted)?
            .transition_to(ModuleLifecycleState::Ready)?;
        assert_eq!(s, ModuleLifecycleState::Ready);
        assert!(s.transition_to(ModuleLifecycleState::Uninstalled).is_err());
        let stopped = s
            .transition_to(ModuleLifecycleState::ShuttingDown)?
            .transition_to(ModuleLifecycleState::Stopped)?;
        assert_eq!(
            stopped.transition_to(ModuleLifecycleState::Uninstalled)?,
            ModuleLifecycleState::Uninstalled
        );
        Ok(())
    }
}
