//! Universal fencing tokens, epoch pairs, lease records, retry & unknown-outcome semantics (`Layer 0`).

use serde::{Deserialize, Serialize};

use crate::ulid::LeaseId;

/// Monotonic two-part fencing token `(generation, sequence)` preventing stale-writer corruption.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FencingToken {
    /// Leader or ownership term generation.
    pub generation: u64,
    /// Monotonic write sequence within `generation`.
    pub sequence: u64,
}

impl FencingToken {
    /// Creates an initial fencing token `(1, 1)`.
    #[must_use]
    pub const fn initial() -> Self {
        Self {
            generation: 1,
            sequence: 1,
        }
    }

    /// Returns `true` if `self` is strictly older than `active`.
    #[must_use]
    pub const fn is_stale_against(self, active: Self) -> bool {
        if self.generation != active.generation {
            self.generation < active.generation
        } else {
            self.sequence < active.sequence
        }
    }

    /// Checked sequence increment within the same generation.
    #[must_use]
    pub fn next_sequence(self) -> Option<Self> {
        self.sequence.checked_add(1).map(|sequence| Self {
            generation: self.generation,
            sequence,
        })
    }

    /// Checked generation rollover resetting sequence to `1`.
    #[must_use]
    pub fn next_generation(self) -> Option<Self> {
        self.generation.checked_add(1).map(|generation| Self {
            generation,
            sequence: 1,
        })
    }
}

/// Distributed monotonic epoch pair `(generation, counter)` for authz/policy invalidation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EpochPair {
    /// Coarse epoch generation (bumped on authority rollover).
    pub generation: u64,
    /// Fine monotonic counter within `generation`.
    pub counter: u64,
}

impl EpochPair {
    /// Returns `true` if `self` is strictly newer than `other`.
    #[must_use]
    pub const fn supersedes(self, other: Self) -> bool {
        if self.generation != other.generation {
            self.generation > other.generation
        } else {
            self.counter > other.counter
        }
    }

    /// Checked counter increment within the current generation.
    #[must_use]
    pub fn checked_bump_counter(self) -> Option<Self> {
        self.counter.checked_add(1).map(|counter| Self {
            generation: self.generation,
            counter,
        })
    }

    /// Checked generation rollover resetting counter to `0`.
    #[must_use]
    pub fn checked_bump_generation(self) -> Option<Self> {
        self.generation.checked_add(1).map(|generation| Self {
            generation,
            counter: 0,
        })
    }
}

/// Lifecycle state of a distributed [`LeaseRecord`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LeaseState {
    /// Lease is currently held by `owner_id`.
    Active,
    /// Lease expired past `expires_at_utc_ms`.
    Expired,
    /// Lease was voluntarily released by its owner.
    Released,
    /// Lease was superseded by a higher fencing token.
    FencedOut,
}

/// Durable or in-memory representation of a fenced exclusive resource lease.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LeaseRecord {
    /// Unique lease identifier (`lse_...`).
    pub lease_id: LeaseId,
    /// Resource key protected by this lease.
    pub resource_key: String,
    /// Verified owner identifier.
    pub owner_id: String,
    /// Active monotonic fencing token.
    pub fencing: FencingToken,
    /// Acquisition time in Unix epoch milliseconds.
    pub acquired_at_utc_ms: i64,
    /// Exclusive expiration time in Unix epoch milliseconds.
    pub expires_at_utc_ms: i64,
    /// Current lease state.
    pub state: LeaseState,
}

impl LeaseRecord {
    /// Returns `true` iff the lease is active, unexpired at `now_utc_ms`, and not stale.
    #[must_use]
    pub const fn is_active_at(&self, now_utc_ms: i64, min_fencing: FencingToken) -> bool {
        matches!(self.state, LeaseState::Active)
            && now_utc_ms < self.expires_at_utc_ms
            && !self.fencing.is_stale_against(min_fencing)
    }
}

/// Side-effect outcome state modeling crashes and ambiguous external responses explicitly.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OutcomeState {
    /// Recorded locally, not yet dispatched.
    Pending,
    /// Dispatch currently in flight under a lease.
    InProgress,
    /// Externally confirmed and finalized.
    Confirmed,
    /// Deterministically rejected; will not apply.
    Rejected,
    /// External outcome is unknown (timeout/connection reset after send); DO NOT blind-retry!
    UnknownOutcome,
    /// Active reconciliation lookup is in progress.
    Reconciling,
}

impl OutcomeState {
    /// Returns `true` if no further state transitions are permitted.
    #[must_use]
    pub const fn is_terminal(self) -> bool {
        matches!(self, Self::Confirmed | Self::Rejected)
    }

    /// Returns `true` when blind re-send is forbidden and lookup/reconciliation is mandatory.
    #[must_use]
    pub const fn requires_reconciliation(self) -> bool {
        matches!(self, Self::UnknownOutcome | Self::Reconciling)
    }
}

/// Retry safety classification for failed or timed-out operations.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RetryClass {
    /// Permanent failure; never retry automatically.
    NonRetryable,
    /// Transient failure where the operation was not committed; safe to retry with same key.
    SafeIdempotentRetry,
    /// Outcome may have committed externally; reconcile via receipt lookup before any retry.
    ReconcileBeforeRetry,
}

/// Pure integer exponential backoff retry policy (zero float arithmetic).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RetryPolicy {
    /// Maximum total attempts including the initial try (`>= 1`).
    pub max_attempts: u32,
    /// Initial retry delay in milliseconds.
    pub initial_backoff_ms: u64,
    /// Upper bound on computed delay in milliseconds.
    pub max_backoff_ms: u64,
    /// Rational growth multiplier numerator (`>= multiplier_den`).
    pub multiplier_num: u32,
    /// Rational growth multiplier denominator (`>= 1`).
    pub multiplier_den: u32,
}

impl Default for RetryPolicy {
    fn default() -> Self {
        Self {
            max_attempts: 5,
            initial_backoff_ms: 200,
            max_backoff_ms: 30_000,
            multiplier_num: 2,
            multiplier_den: 1,
        }
    }
}

impl RetryPolicy {
    /// Computes checked integer backoff delay for 1-based retry index `attempt`.
    ///
    /// Returns `None` if `attempt == 0`, `attempt >= max_attempts`, `multiplier_den == 0`,
    /// or `multiplier_num < multiplier_den`.
    #[must_use]
    pub fn backoff_ms_for_attempt(&self, attempt: u32) -> Option<u64> {
        if attempt == 0
            || attempt >= self.max_attempts
            || self.multiplier_den == 0
            || self.multiplier_num < self.multiplier_den
        {
            return None;
        }
        let mut delay = u128::from(self.initial_backoff_ms);
        let cap = u128::from(self.max_backoff_ms);
        let num = u128::from(self.multiplier_num);
        let den = u128::from(self.multiplier_den);
        for _ in 1..attempt {
            delay = delay.checked_mul(num)?.checked_div(den)?;
            if delay >= cap {
                return Some(self.max_backoff_ms);
            }
        }
        u64::try_from(delay.min(cap)).ok()
    }
}

/// Decision returned by an idempotency gate before executing a mutation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IdempotencyDecision {
    /// No prior receipt exists; caller owns the fresh lease and may execute.
    ExecuteFresh,
    /// Prior receipt completed with matching payload fingerprint; replay stored outcome.
    ReplayConfirmed,
    /// Another worker currently holds an active lease for this key.
    InFlightConflict {
        /// Suggested seconds to wait before polling/retrying.
        retry_after_secs: u64,
    },
    /// Key was previously used with a different command/payload fingerprint.
    PayloadMismatchConflict,
    /// Prior attempt ended in [`OutcomeState::UnknownOutcome`]; reconcile before re-sending.
    ReconciliationRequired,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fencing_token_and_epoch_pair_order_strictly() {
        let t1 = FencingToken::initial();
        let t2 = t1.next_sequence().unwrap_or(t1);
        let t3 = t2.next_generation().unwrap_or(t2);
        assert!(t1.is_stale_against(t2));
        assert!(t2.is_stale_against(t3));
        assert!(!t3.is_stale_against(t2));

        let e1 = EpochPair {
            generation: 1,
            counter: 4,
        };
        let e2 = e1.checked_bump_counter().unwrap_or(e1);
        let e3 = e2.checked_bump_generation().unwrap_or(e2);
        assert!(e2.supersedes(e1));
        assert!(e3.supersedes(e2));
    }

    #[test]
    fn retry_policy_uses_checked_integer_backoff_and_respects_cap() {
        let policy = RetryPolicy {
            max_attempts: 5,
            initial_backoff_ms: 100,
            max_backoff_ms: 500,
            multiplier_num: 2,
            multiplier_den: 1,
        };
        assert_eq!(policy.backoff_ms_for_attempt(0), None);
        assert_eq!(policy.backoff_ms_for_attempt(1), Some(100));
        assert_eq!(policy.backoff_ms_for_attempt(2), Some(200));
        assert_eq!(policy.backoff_ms_for_attempt(3), Some(400));
        assert_eq!(policy.backoff_ms_for_attempt(4), Some(500));
        assert_eq!(policy.backoff_ms_for_attempt(5), None);
    }

    #[test]
    fn lease_active_check_and_unknown_outcome_semantics() {
        let lease = LeaseRecord {
            lease_id: LeaseId::from_parts(1_700_000_000_000, 0, 1),
            resource_key: "acct:1".to_owned(),
            owner_id: "worker-1".to_owned(),
            fencing: FencingToken {
                generation: 2,
                sequence: 3,
            },
            acquired_at_utc_ms: 1_000,
            expires_at_utc_ms: 5_000,
            state: LeaseState::Active,
        };
        assert!(lease.is_active_at(
            4_999,
            FencingToken {
                generation: 2,
                sequence: 3
            }
        ));
        assert!(!lease.is_active_at(
            5_000,
            FencingToken {
                generation: 2,
                sequence: 3
            }
        ));
        assert!(!lease.is_active_at(
            2_000,
            FencingToken {
                generation: 2,
                sequence: 4
            }
        ));

        assert!(OutcomeState::UnknownOutcome.requires_reconciliation());
        assert!(!OutcomeState::UnknownOutcome.is_terminal());
        assert!(OutcomeState::Confirmed.is_terminal());
    }
}
