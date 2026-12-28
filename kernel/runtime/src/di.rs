//! Type-erased dependency injection container with `Config > Module > Default` precedence.

use std::any::{Any, TypeId};
use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_core::{ModuleId, ProblemDetails};
use serde::{Deserialize, Serialize};

/// Priority source of a registered service implementation.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OverrideSource {
    /// Built-in default implementation supplied by the host or SDK.
    Default,
    /// Implementation registered by an extension module.
    Module(ModuleId),
    /// Explicit override selected by host/deployment configuration.
    Config(String),
}

impl OverrideSource {
    fn rank(&self) -> u8 {
        match self {
            Self::Default => 0,
            Self::Module(_) => 1,
            Self::Config(_) => 2,
        }
    }
}

/// Diagnostic metadata describing a resolved binding inside [`ServiceContainer`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ServiceBindingInfo {
    /// Stable logical service key (e.g. `"billing.port"`).
    pub service_key: String,
    /// Active implementation name.
    pub active_impl: String,
    /// Source tier that won selection.
    pub source: OverrideSource,
    /// All registered candidate implementation names.
    pub candidates: Vec<String>,
}

struct TypeEntry {
    service_key: String,
    candidates: BTreeMap<String, (OverrideSource, Arc<dyn Any + Send + Sync>)>,
    override_selection: Option<String>,
}

impl TypeEntry {
    fn select_active(&self) -> Option<(&str, &OverrideSource, &Arc<dyn Any + Send + Sync>)> {
        if let Some(selected) = &self.override_selection
            && let Some((src, instance)) = self.candidates.get(selected)
        {
            return Some((selected.as_str(), src, instance));
        }
        self.candidates
            .iter()
            .max_by(|(name_a, (src_a, _)), (name_b, (src_b, _))| {
                src_a
                    .rank()
                    .cmp(&src_b.rank())
                    .then_with(|| name_a.cmp(name_b))
            })
            .map(|(name, (src, inst))| (name.as_str(), src, inst))
    }
}

/// Thread-safe DI container supporting named candidates and config-driven overrides.
#[derive(Default)]
pub struct ServiceContainer {
    entries: RwLock<BTreeMap<TypeId, TypeEntry>>,
    keys: RwLock<BTreeMap<String, TypeId>>,
    pending_overrides: RwLock<BTreeMap<String, String>>,
}

impl ServiceContainer {
    /// Creates an empty container.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Registers a named implementation of `T` (wrapping `Arc<T>`).
    ///
    /// Example: `container.register_named::<dyn BillingPort>("billing.port", "in_memory", OverrideSource::Default, Arc::new(imp))`.
    pub fn register_named<T: Any + Send + Sync + ?Sized>(
        &self,
        service_key: impl Into<String>,
        impl_name: impl Into<String>,
        source: OverrideSource,
        instance: Arc<T>,
    ) -> Result<(), ProblemDetails> {
        let key = service_key.into();
        let name = impl_name.into();
        let type_id = TypeId::of::<Arc<T>>();
        let boxed: Arc<dyn Any + Send + Sync> = Arc::new(instance);

        let mut entries = self.entries.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "di lock poisoned")
                .with_status(500)
        })?;
        let mut keys = self.keys.write().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "di lock poisoned")
                .with_status(500)
        })?;
        let pending = self.pending_overrides.read().map_err(|_| {
            ProblemDetails::from_code("axioma.infra.upstream_unavailable", "di lock poisoned")
                .with_status(500)
        })?;

        let entry = entries.entry(type_id).or_insert_with(|| TypeEntry {
            service_key: key.clone(),
            candidates: BTreeMap::new(),
            override_selection: pending.get(&key).cloned(),
        });
        entry.candidates.insert(name, (source, boxed));
        keys.insert(key, type_id);
        Ok(())
    }

    /// Registers a default implementation named `"default"`.
    pub fn register_default<T: Any + Send + Sync + ?Sized>(
        &self,
        service_key: impl Into<String>,
        instance: Arc<T>,
    ) -> Result<(), ProblemDetails> {
        self.register_named(service_key, "default", OverrideSource::Default, instance)
    }

    /// Selects a named implementation override for `service_key` (applied immediately or when registered).
    pub fn select_override(
        &self,
        service_key: impl Into<String>,
        impl_name: impl Into<String>,
    ) -> Result<(), ProblemDetails> {
        let key = service_key.into();
        let name = impl_name.into();
        self.pending_overrides
            .write()
            .map_err(|_| {
                ProblemDetails::from_code("axioma.infra.upstream_unavailable", "di lock poisoned")
                    .with_status(500)
            })?
            .insert(key.clone(), name.clone());

        let type_id = self
            .keys
            .read()
            .map_err(|_| {
                ProblemDetails::from_code("axioma.infra.upstream_unavailable", "di lock poisoned")
                    .with_status(500)
            })?
            .get(&key)
            .copied();
        if let Some(tid) = type_id
            && let Some(entry) = self
                .entries
                .write()
                .map_err(|_| {
                    ProblemDetails::from_code(
                        "axioma.infra.upstream_unavailable",
                        "di lock poisoned",
                    )
                    .with_status(500)
                })?
                .get_mut(&tid)
        {
            entry.override_selection = Some(name);
        }
        Ok(())
    }

    /// Resolves the active `Arc<T>` implementation, or `None` if unregistered.
    #[must_use]
    pub fn resolve<T: Any + Send + Sync + ?Sized>(&self) -> Option<Arc<T>> {
        let type_id = TypeId::of::<Arc<T>>();
        let entries = self.entries.read().ok()?;
        let (_, _, boxed) = entries.get(&type_id)?.select_active()?;
        boxed.downcast_ref::<Arc<T>>().cloned()
    }

    /// Resolves the active `Arc<T>` implementation or returns an RFC 9457 error.
    pub fn resolve_required<T: Any + Send + Sync + ?Sized>(
        &self,
        label: &str,
    ) -> Result<Arc<T>, ProblemDetails> {
        self.resolve::<T>().ok_or_else(|| {
            ProblemDetails::from_code(
                "axioma.resource.not_found",
                format!("service `{label}` is not registered in DI container"),
            )
            .with_status(500)
        })
    }

    /// Returns diagnostic information for all registered services.
    #[must_use]
    pub fn diagnostics(&self) -> Vec<ServiceBindingInfo> {
        let Ok(entries) = self.entries.read() else {
            return Vec::new();
        };
        entries
            .values()
            .filter_map(|entry| {
                let (active_impl, source, _) = entry.select_active()?;
                Some(ServiceBindingInfo {
                    service_key: entry.service_key.clone(),
                    active_impl: active_impl.to_owned(),
                    source: source.clone(),
                    candidates: entry.candidates.keys().cloned().collect(),
                })
            })
            .collect()
    }
}
