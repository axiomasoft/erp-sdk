//! Generic `0 TTL` version-fenced snapshot cache (`Layer 0`).
//!
//! Stores compiled authorization snapshots keyed by caller identity `K` and immediately
//! recompiles whenever `live_version` changes or `now_secs` crosses `next_transition_at_secs`.

use std::collections::HashMap;
use std::collections::hash_map::Entry;
use std::hash::Hash;

use erp_sdk_core::ProblemDetails;

/// Cached entry paired with the monotonic rules version and validity window.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VersionedSnapshot<T> {
    /// Rules/policy version under which `value` was compiled.
    pub rules_version: u64,
    /// Timestamp (Unix epoch seconds) when `value` was compiled.
    pub compiled_at_secs: i64,
    /// Optional earliest future transition/expiry timestamp (exclusive).
    pub next_transition_at_secs: Option<i64>,
    /// Compiled snapshot payload.
    pub value: T,
}

impl<T> VersionedSnapshot<T> {
    /// Returns `true` iff `self` matches `live_version` and is valid at `now_secs`.
    #[must_use]
    pub const fn is_fresh(&self, live_version: u64, now_secs: i64) -> bool {
        self.rules_version == live_version
            && now_secs >= self.compiled_at_secs
            && match self.next_transition_at_secs {
                Some(t) => now_secs < t,
                None => true,
            }
    }
}

/// Generic `0 TTL` cache that evicts stale entries on failure and never serves expired snapshots.
#[derive(Debug)]
pub struct ZeroTtlVersionedCache<K, T> {
    entries: HashMap<K, VersionedSnapshot<T>>,
}

impl<K, T> Default for ZeroTtlVersionedCache<K, T> {
    fn default() -> Self {
        Self {
            entries: HashMap::new(),
        }
    }
}

impl<K: Eq + Hash, T> ZeroTtlVersionedCache<K, T> {
    /// Creates an empty cache.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns a warm entry when fresh and matching `extra_match`, otherwise calls `compile`.
    pub fn get_or_refresh<F, M>(
        &mut self,
        key: K,
        live_version: u64,
        now_secs: i64,
        extra_match: M,
        compile: F,
    ) -> Result<&T, ProblemDetails>
    where
        M: FnOnce(&T) -> bool,
        F: FnOnce() -> Result<VersionedSnapshot<T>, ProblemDetails>,
    {
        let entry = self.entries.entry(key);
        let entry = match entry {
            Entry::Occupied(hit)
                if hit.get().is_fresh(live_version, now_secs) && extra_match(&hit.get().value) =>
            {
                return Ok(&hit.into_mut().value);
            }
            stale_or_missing => stale_or_missing,
        };
        match compile() {
            Ok(compiled) => Ok(&entry.insert_entry(compiled).into_mut().value),
            Err(error) => {
                if let Entry::Occupied(stale) = entry {
                    stale.remove();
                }
                Err(error)
            }
        }
    }

    /// Removes all cached entries.
    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// Number of currently cached entries.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Returns `true` when the cache is empty.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zero_ttl_cache_invalidates_on_version_or_expiry_and_evicts_on_error()
    -> Result<(), ProblemDetails> {
        let mut cache: ZeroTtlVersionedCache<&'static str, i32> = ZeroTtlVersionedCache::new();
        let v1 = cache.get_or_refresh(
            "k",
            1,
            100,
            |_| true,
            || {
                Ok(VersionedSnapshot {
                    rules_version: 1,
                    compiled_at_secs: 100,
                    next_transition_at_secs: Some(150),
                    value: 42,
                })
            },
        )?;
        assert_eq!(*v1, 42);

        // Version bump triggers immediate recompile.
        let v2 = cache.get_or_refresh(
            "k",
            2,
            110,
            |_| true,
            || {
                Ok(VersionedSnapshot {
                    rules_version: 2,
                    compiled_at_secs: 110,
                    next_transition_at_secs: Some(150),
                    value: 99,
                })
            },
        )?;
        assert_eq!(*v2, 99);

        // Compile failure evicts stale entry.
        let err = cache.get_or_refresh(
            "k",
            2,
            160,
            |_| true,
            || {
                Err(ProblemDetails::from_code(
                    "axioma.auth.permission_denied",
                    "revoked",
                ))
            },
        );
        assert!(err.is_err());
        assert!(cache.is_empty());
        Ok(())
    }

    #[test]
    fn default_works_for_non_default_key_and_value() -> Result<(), ProblemDetails> {
        #[derive(Debug, PartialEq, Eq, Hash)]
        struct NonDefaultKey(u64);
        #[derive(Debug, PartialEq, Eq)]
        struct NonDefaultValue(String);

        let mut cache: ZeroTtlVersionedCache<NonDefaultKey, NonDefaultValue> =
            ZeroTtlVersionedCache::default();
        let entry = cache.get_or_refresh(
            NonDefaultKey(7),
            u64::MAX,
            100,
            |_| true,
            || {
                Ok(VersionedSnapshot {
                    rules_version: u64::MAX,
                    compiled_at_secs: 100,
                    next_transition_at_secs: None,
                    value: NonDefaultValue("ok".to_owned()),
                })
            },
        )?;
        assert_eq!(entry.0, "ok");
        Ok(())
    }
}
