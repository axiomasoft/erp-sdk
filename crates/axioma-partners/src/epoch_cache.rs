//! Bounded-staleness (`<= 500ms`) in-memory cache of exact `(firm, staff, org)` partner
//! bindings with lossless `tokio::sync::watch` revocation/handover notifications.

use std::collections::HashMap;
use std::sync::RwLock;
use std::sync::atomic::{AtomicI64, Ordering};

use tokio::sync::watch;

use crate::PartnerError;
use crate::conveyor::ConveyorRole;
use crate::staff_epoch_revoker::{LivePartnerEpochs, StaffRevocationRecord, TrustedStaffRevision};

/// Maximum permitted cache staleness (`500 ms`) before forcing an authoritative CP re-read.
pub const MAX_CACHE_STALENESS_MS: i64 = 500;

/// Each authority has its own monotonically increasing revision. At equal
/// revisions a denial wins regardless of delivery order (including warmup).
#[derive(Debug, Clone, Copy)]
struct Watermark {
    epoch: i64,
    active: bool,
}

impl Watermark {
    fn observe<K: std::hash::Hash + Eq>(
        map: &mut HashMap<K, Self>,
        key: K,
        epoch: i64,
        active: bool,
    ) {
        let mark = map.entry(key).or_insert(Self { epoch, active });
        if epoch > mark.epoch {
            *mark = Self { epoch, active };
        } else if epoch == mark.epoch {
            mark.active &= active;
        }
    }

    fn denies(&self, expected: i64) -> bool {
        expected < self.epoch || (expected == self.epoch && !self.active)
    }
}

#[derive(Debug, Clone)]
struct CachedBindingEntry {
    live: LivePartnerEpochs,
    observed_at_ms: i64,
    needs_refresh: bool,
}

impl CachedBindingEntry {
    fn accepts(&self, live: &LivePartnerEpochs, now_ms: i64) -> bool {
        let prev = &self.live;
        if live.staff_epoch < prev.staff_epoch
            || live.assignment_epoch < prev.assignment_epoch
            || live.engagement_epoch < prev.engagement_epoch
        {
            return false;
        }
        let same_pool = live.assignment_epoch == prev.assignment_epoch
            && live.engagement_epoch == prev.engagement_epoch;
        if same_pool && !prev.pool_assignment_active && live.pool_assignment_active {
            return false;
        }
        !same_pool || live.staff_epoch > prev.staff_epoch || now_ms >= self.observed_at_ms
    }
}

type BindingKey = (String, String, String);

#[derive(Debug, Default)]
struct CacheState {
    firms: HashMap<String, Watermark>,
    staff: HashMap<(String, String), Watermark>,
    grants: HashMap<(String, String), Watermark>,
    bindings: HashMap<BindingKey, CachedBindingEntry>,
}

impl CacheState {
    fn known_revocation(
        &self,
        key: &BindingKey,
        staff: i64,
        assignment: i64,
        engagement: i64,
        lane: Option<ConveyorRole>,
    ) -> Option<PartnerError> {
        let (firm, identity, org) = key;
        if self.firms.get(firm).is_some_and(|m| m.denies(staff))
            || self
                .staff
                .get(&(firm.clone(), identity.clone()))
                .is_some_and(|m| m.denies(assignment))
            || self
                .grants
                .get(&(firm.clone(), org.clone()))
                .is_some_and(|m| m.denies(engagement))
        {
            return Some(PartnerError::Revoked(
                "partner revision revoked or stale".into(),
            ));
        }
        let binding = &self.bindings.get(key)?.live;
        if (staff, assignment, engagement)
            != (
                binding.staff_epoch,
                binding.assignment_epoch,
                binding.engagement_epoch,
            )
        {
            // A newer assertion requires a live read. Never promote an old pool
            // assignment to a new epoch on the strength of a notification.
            return None;
        }
        binding
            .validate_against(staff, assignment, engagement, lane)
            .err()
    }
}

/// Bounded-staleness (`<= 500ms`) in-memory cache of exact `(firm, staff, org)` partner
/// bindings with lossless `watch` revocation notification for workers and active WS sessions.
///
/// Starts fail-closed (`subscription_healthy = false`) until a live invalidation stream
/// (e.g. PG `LISTEN axioma_partner_invalidation`) attaches and confirms connectivity.
pub struct PartnerStaffEpochCache {
    max_staleness_ms: i64,
    state: RwLock<CacheState>,
    revocation_tx: watch::Sender<u64>,
    subscription_healthy: RwLock<bool>,
    disconnected_since_ms: AtomicI64,
}

impl PartnerStaffEpochCache {
    /// Creates a new epoch cache with `max_staleness_ms` clamped to `1..=500`.
    #[must_use]
    pub fn new(max_staleness_ms: i64) -> Self {
        let clamped = max_staleness_ms.clamp(1, MAX_CACHE_STALENESS_MS);
        let (revocation_tx, _) = watch::channel(0u64);
        Self {
            max_staleness_ms: clamped,
            state: RwLock::new(CacheState::default()),
            revocation_tx,
            subscription_healthy: RwLock::new(false),
            disconnected_since_ms: AtomicI64::new(0),
        }
    }

    /// Returns the configured maximum staleness in milliseconds (`<= 500`).
    #[must_use]
    pub const fn max_staleness_ms(&self) -> i64 {
        self.max_staleness_ms
    }

    /// Subscribes to lossless revocation notifications BEFORE checking live epochs.
    #[must_use]
    pub fn subscribe_revocations(&self) -> watch::Receiver<u64> {
        self.revocation_tx.subscribe()
    }

    /// Marks the cross-replica invalidation subscription as healthy or disconnected.
    pub fn set_subscription_healthy(&self, healthy: bool) {
        let Ok(mut connected) = self.subscription_healthy.write() else {
            return;
        };
        if healthy {
            if !*connected {
                // A notification may have been lost during the gap. Retain all
                // known denials but require a new CP read before allowing access.
                let Ok(mut state) = self.state.write() else {
                    return;
                };
                for entry in state.bindings.values_mut() {
                    entry.needs_refresh = true;
                }
            }
            self.disconnected_since_ms.store(0, Ordering::Release);
        } else {
            let now_ms = jiff::Timestamp::now().as_millisecond().max(1);
            let _ = self.disconnected_since_ms.compare_exchange(
                0,
                now_ms,
                Ordering::AcqRel,
                Ordering::Acquire,
            );
        }
        *connected = healthy;
        drop(connected);
        if !healthy {
            self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
        }
    }

    /// Returns whether the invalidation subscription is currently healthy.
    #[must_use]
    pub fn is_subscription_healthy(&self) -> bool {
        self.subscription_healthy.read().is_ok_and(|g| *g)
    }

    /// Returns Unix ms timestamp when invalidation subscription entered disconnected state, if any.
    #[must_use]
    pub fn disconnected_since_ms(&self) -> Option<i64> {
        let ts = self.disconnected_since_ms.load(Ordering::Acquire);
        (ts > 0).then_some(ts)
    }

    /// Loads trusted staff revisions on startup before readiness (seeds watermarks only;
    /// exact `(firm, staff, org, lane)` bindings still require live CP verification).
    pub fn seed_trusted_revision(&self, revisions: Vec<TrustedStaffRevision>, _now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            for rev in revisions {
                Watermark::observe(
                    &mut st.firms,
                    rev.partner_firm_id.clone(),
                    rev.staff_epoch,
                    true,
                );
                Watermark::observe(
                    &mut st.staff,
                    (rev.partner_firm_id, rev.staff_identity_id),
                    rev.assignment_epoch,
                    rev.status == "ACTIVE",
                );
            }
        }
    }

    /// Records a full observation, preserving newer revocations in each independent scope.
    pub fn record_live_observation(&self, live: &LivePartnerEpochs, now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            let firm = &live.partner_firm_id;
            let staff = (firm.clone(), live.staff_identity_id.clone());
            let grant = (firm.clone(), live.org_id.clone());
            Watermark::observe(
                &mut st.firms,
                firm.clone(),
                live.staff_epoch,
                live.firm_status == "ACTIVE",
            );
            Watermark::observe(
                &mut st.staff,
                staff,
                live.assignment_epoch,
                live.staff_status == "ACTIVE",
            );
            Watermark::observe(
                &mut st.grants,
                grant,
                live.engagement_epoch,
                live.grant_status == "ACTIVE",
            );
            let key = (
                firm.clone(),
                live.staff_identity_id.clone(),
                live.org_id.clone(),
            );
            if st
                .bindings
                .get(&key)
                .is_none_or(|old| old.accepts(live, now_ms))
            {
                st.bindings.insert(
                    key,
                    CachedBindingEntry {
                        live: live.clone(),
                        observed_at_ms: now_ms,
                        needs_refresh: false,
                    },
                );
            }
        }
    }

    /// Applies a post-commit revocation without refreshing unrelated cached observations.
    pub fn apply_revocation(&self, rec: &StaffRevocationRecord, _now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            Watermark::observe(
                &mut st.firms,
                rec.partner_firm_id.clone(),
                rec.new_staff_epoch,
                true,
            );
            Watermark::observe(
                &mut st.staff,
                (rec.partner_firm_id.clone(), rec.staff_identity_id.clone()),
                rec.new_assignment_epoch,
                false,
            );
        }
        self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
    }

    /// Applies a firm-wide staff epoch bump. Only a live read may refresh a binding.
    pub fn apply_firm_epoch_bump(&self, partner_firm_id: &str, new_staff_epoch: i64, _now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            Watermark::observe(
                &mut st.firms,
                partner_firm_id.to_owned(),
                new_staff_epoch,
                true,
            );
        }
        self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
    }

    /// Invalidates all bindings of one firm and organization at the handover revision.
    pub fn apply_handover(
        &self,
        partner_firm_id: &str,
        org_id: &str,
        new_engagement_epoch: i64,
        _now_ms: i64,
    ) {
        if let Ok(mut st) = self.state.write() {
            Watermark::observe(
                &mut st.grants,
                (partner_firm_id.to_owned(), org_id.to_owned()),
                new_engagement_epoch,
                false,
            );
        }
        self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
    }

    /// Returns the last observation timestamp (ms) for an exact `(firm, staff, org)` tuple.
    #[must_use]
    pub fn last_observed_at_ms(
        &self,
        partner_firm_id: &str,
        staff_identity_id: &str,
        org_id: &str,
    ) -> Option<i64> {
        let st = self.state.read().ok()?;
        st.bindings
            .get(&(
                partner_firm_id.to_owned(),
                staff_identity_id.to_owned(),
                org_id.to_owned(),
            ))
            .map(|e| e.observed_at_ms)
    }

    /// Checks whether local watermarks/cache ALREADY prove this binding is revoked or forbidden
    /// (independent of subscription health).
    #[must_use]
    #[allow(clippy::too_many_arguments)]
    pub fn check_known_revoked(
        &self,
        partner_firm_id: &str,
        staff_identity_id: &str,
        org_id: &str,
        expected_staff_epoch: i64,
        expected_assignment_epoch: i64,
        expected_engagement_epoch: i64,
        expected_lane: Option<ConveyorRole>,
    ) -> Option<PartnerError> {
        let key = (
            partner_firm_id.to_owned(),
            staff_identity_id.to_owned(),
            org_id.to_owned(),
        );
        self.state.read().ok()?.known_revocation(
            &key,
            expected_staff_epoch,
            expected_assignment_epoch,
            expected_engagement_epoch,
            expected_lane,
        )
    }

    /// Checks cached freshness for an exact `(firm, staff, org, lane, 3 epochs)` tuple:
    /// - `Some(Ok(()))` ONLY if subscription is healthy, exact `(firm, staff, org)` entry is
    ///   cached within `<= max_staleness_ms`, all statuses are `ACTIVE`, pool/lane matches, and
    ///   all three epochs match.
    /// - `Some(Err(...))` if definitively revoked/denied (when subscription is healthy).
    /// - `None` if subscription is disconnected, entry is missing, or staleness `> 500ms`
    ///   so caller MUST re-read Control Plane (failing closed on CP error).
    #[must_use]
    #[allow(clippy::too_many_arguments)]
    pub fn check_cached_fresh(
        &self,
        partner_firm_id: &str,
        staff_identity_id: &str,
        org_id: &str,
        expected_staff_epoch: i64,
        expected_assignment_epoch: i64,
        expected_engagement_epoch: i64,
        expected_lane: Option<ConveyorRole>,
        now_ms: i64,
    ) -> Option<Result<(), PartnerError>> {
        let healthy = self.subscription_healthy.read().ok()?;
        if !*healthy {
            return None;
        }
        let st = self.state.read().ok()?;
        let key = (
            partner_firm_id.to_owned(),
            staff_identity_id.to_owned(),
            org_id.to_owned(),
        );
        if let Some(err) = st.known_revocation(
            &key,
            expected_staff_epoch,
            expected_assignment_epoch,
            expected_engagement_epoch,
            expected_lane,
        ) {
            return Some(Err(err));
        }
        let entry = st.bindings.get(&key)?;
        let age = now_ms.checked_sub(entry.observed_at_ms)?;
        if entry.needs_refresh
            || !(0..=self.max_staleness_ms).contains(&age)
            || entry.live.staff_epoch != expected_staff_epoch
            || entry.live.assignment_epoch != expected_assignment_epoch
            || entry.live.engagement_epoch != expected_engagement_epoch
        {
            return None;
        }
        Some(Ok(()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::PartnerError;
    use crate::conveyor::ConveyorRole;

    fn live(staff: i64, assignment: i64, engagement: i64) -> LivePartnerEpochs {
        LivePartnerEpochs {
            partner_firm_id: "prt_firm".to_owned(),
            staff_id: "pst_1".to_owned(),
            staff_identity_id: "usr_1".to_owned(),
            org_id: "org_client".to_owned(),
            staff_epoch: staff,
            firm_status: "ACTIVE".to_owned(),
            assignment_epoch: assignment,
            staff_status: "ACTIVE".to_owned(),
            engagement_epoch: engagement,
            grant_status: "ACTIVE".to_owned(),
            active_lane_role: Some(ConveyorRole::BankOperator),
            pool_assignment_active: true,
            pool_assignment_epoch: Some(assignment),
            pool_engagement_epoch: Some(engagement),
        }
    }

    #[test]
    fn reconnect_requires_complete_fresh_pool_observation() {
        let cache = PartnerStaffEpochCache::new(500);
        let check =
            || cache.check_cached_fresh("prt_firm", "usr_1", "org_client", 1, 1, 1, None, 101);
        cache.set_subscription_healthy(true);
        let mut active = live(1, 1, 1);
        cache.record_live_observation(&active, 100);
        cache.set_subscription_healthy(false);
        cache.set_subscription_healthy(true);
        assert!(check().is_none());
        cache.record_live_observation(&active, 101);
        assert!(matches!(check(), Some(Ok(()))));
        active.pool_assignment_epoch = None;
        assert!(active.validate_against(1, 1, 1, None).is_err());
        active.pool_assignment_epoch = Some(1);
        active.pool_engagement_epoch = None;
        cache.record_live_observation(&active, 101);
        assert!(matches!(check(), Some(Err(PartnerError::Revoked(_)))));
    }

    #[test]
    fn stale_live_observation_cannot_resurrect_handed_over_grant() {
        let cache = PartnerStaffEpochCache::new(MAX_CACHE_STALENESS_MS);
        cache.set_subscription_healthy(true);
        let active = live(1, 1, 1);
        cache.record_live_observation(&active, 1_000);
        cache.apply_handover("prt_firm", "org_client", 2, 1_100);
        // Consistent CP snapshot that started before the handover commit.
        cache.record_live_observation(&active, 1_200);
        let verdict = cache.check_cached_fresh(
            "prt_firm",
            "usr_1",
            "org_client",
            1,
            1,
            1,
            Some(ConveyorRole::BankOperator),
            1_300,
        );
        assert!(
            matches!(verdict, Some(Err(PartnerError::Revoked(_)))),
            "stale ACTIVE observation resurrected the handover: {verdict:?}"
        );
        let renewed = live(1, 1, 3);
        cache.record_live_observation(&renewed, 1_400);
        assert!(matches!(
            cache.check_cached_fresh(
                "prt_firm",
                "usr_1",
                "org_client",
                1,
                1,
                3,
                Some(ConveyorRole::BankOperator),
                1_450,
            ),
            Some(Ok(()))
        ));
    }

    #[test]
    fn notifications_cannot_roll_back_revocations_or_refresh_bindings() {
        let cache = PartnerStaffEpochCache::new(500);
        cache.set_subscription_healthy(true);
        let check = |staff, grant, now| {
            cache.check_cached_fresh(
                "prt_firm",
                "usr_1",
                "org_client",
                staff,
                1,
                grant,
                None,
                now,
            )
        };
        cache.record_live_observation(&live(1, 1, 1), 1000);
        assert!(check(1, 1, 999).is_none());
        cache.apply_firm_epoch_bump("prt_firm", 2, 2000);
        assert!(check(2, 1, 2001).is_none());
        assert_eq!(
            cache.last_observed_at_ms("prt_firm", "usr_1", "org_client"),
            Some(1000)
        );
        cache.apply_handover("prt_firm", "org_client", 4, 2010);
        cache.apply_handover("prt_firm", "org_client", 2, 2020);
        cache.record_live_observation(&live(2, 1, 3), 2030);
        assert!(matches!(
            check(2, 3, 2040),
            Some(Err(PartnerError::Revoked(_)))
        ));
        cache.record_live_observation(&live(2, 1, 5), 2050);
        assert!(matches!(check(2, 5, 2051), Some(Ok(()))));
    }

    #[test]
    fn a_new_firm_revision_cannot_roll_back_assignment_or_clear_firm_denial() {
        let cache = PartnerStaffEpochCache::new(500);
        cache.set_subscription_healthy(true);
        cache.record_live_observation(&live(1, 4, 1), 1000);
        cache.record_live_observation(&live(2, 1, 1), 1010);
        let check =
            |ep| cache.check_cached_fresh("prt_firm", "usr_1", "org_client", 2, ep, 1, None, 1050);
        assert!(matches!(check(1), Some(Err(PartnerError::Revoked(_)))));
        let mut inactive = live(2, 4, 1);
        inactive.firm_status = "SUSPENDED".into();
        cache.record_live_observation(&inactive, 1020);
        cache.record_live_observation(&live(2, 4, 1), 1030);
        assert!(matches!(check(4), Some(Err(PartnerError::Revoked(_)))));
    }
}
