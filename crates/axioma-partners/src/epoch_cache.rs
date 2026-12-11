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

#[derive(Debug, Clone)]
struct StaffWatermark {
    staff_epoch: i64,
    assignment_epoch: i64,
    status: String,
}

#[derive(Debug, Clone)]
struct EngagementWatermark {
    engagement_epoch: i64,
    grant_status: String,
}

#[derive(Debug, Clone)]
struct CachedBindingEntry {
    live: LivePartnerEpochs,
    observed_at_ms: i64,
}

fn staff_snapshot_is_fresh(prev: &StaffWatermark, live: &LivePartnerEpochs) -> bool {
    if live.staff_epoch < prev.staff_epoch {
        return false;
    }
    if live.staff_epoch == prev.staff_epoch && live.assignment_epoch < prev.assignment_epoch {
        return false;
    }
    prev.status == "ACTIVE"
        || live.staff_status != "ACTIVE"
        || live.assignment_epoch > prev.assignment_epoch
}

fn engagement_snapshot_is_fresh(prev: &EngagementWatermark, live: &LivePartnerEpochs) -> bool {
    if live.engagement_epoch < prev.engagement_epoch {
        return false;
    }
    prev.grant_status == "ACTIVE"
        || live.grant_status != "ACTIVE"
        || live.engagement_epoch > prev.engagement_epoch
}

fn binding_snapshot_is_fresh(prev: &LivePartnerEpochs, live: &LivePartnerEpochs) -> bool {
    if live.staff_epoch < prev.staff_epoch {
        return false;
    }
    if live.staff_epoch == prev.staff_epoch && live.assignment_epoch < prev.assignment_epoch {
        return false;
    }
    if live.engagement_epoch < prev.engagement_epoch {
        return false;
    }
    if prev.staff_status != "ACTIVE"
        && live.staff_status == "ACTIVE"
        && live.assignment_epoch <= prev.assignment_epoch
    {
        return false;
    }
    if prev.grant_status != "ACTIVE"
        && live.grant_status == "ACTIVE"
        && live.engagement_epoch <= prev.engagement_epoch
    {
        return false;
    }
    if !prev.pool_assignment_active
        && live.pool_assignment_active
        && live.assignment_epoch <= prev.assignment_epoch
        && live.engagement_epoch <= prev.engagement_epoch
    {
        return false;
    }
    true
}

#[derive(Debug, Default)]
struct CacheState {
    firm_staff_epochs: HashMap<String, i64>,
    staff_watermarks: HashMap<(String, String), StaffWatermark>,
    engagement_watermarks: HashMap<(String, String), EngagementWatermark>,
    bindings: HashMap<(String, String, String), CachedBindingEntry>,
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
        if let Ok(mut g) = self.subscription_healthy.write() {
            *g = healthy;
        }
        if healthy {
            self.disconnected_since_ms.store(0, Ordering::Release);
        } else {
            let now_ms = jiff::Timestamp::now().as_millisecond().max(1);
            let _ = self.disconnected_since_ms.compare_exchange(
                0,
                now_ms,
                Ordering::AcqRel,
                Ordering::Acquire,
            );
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
                st.firm_staff_epochs
                    .entry(rev.partner_firm_id.clone())
                    .and_modify(|ep| {
                        if rev.staff_epoch > *ep {
                            *ep = rev.staff_epoch;
                        }
                    })
                    .or_insert(rev.staff_epoch);
                st.staff_watermarks.insert(
                    (rev.partner_firm_id, rev.staff_identity_id),
                    StaffWatermark {
                        staff_epoch: rev.staff_epoch,
                        assignment_epoch: rev.assignment_epoch,
                        status: rev.status,
                    },
                );
            }
        }
    }

    /// Records a fresh full `(firm, staff, org, lane, 3 epochs)` observation from Control Plane.
    ///
    /// A snapshot that lowers an epoch or restores `ACTIVE` at an epoch that is already revoked
    /// is ignored. Firm `staff_epoch` still moves only forward.
    pub fn record_live_observation(&self, live: &LivePartnerEpochs, now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            st.firm_staff_epochs
                .entry(live.partner_firm_id.clone())
                .and_modify(|ep| {
                    if live.staff_epoch > *ep {
                        *ep = live.staff_epoch;
                    }
                })
                .or_insert(live.staff_epoch);
            let staff_key = (live.partner_firm_id.clone(), live.staff_identity_id.clone());
            if st
                .staff_watermarks
                .get(&staff_key)
                .is_none_or(|prev| staff_snapshot_is_fresh(prev, live))
            {
                st.staff_watermarks.insert(
                    staff_key,
                    StaffWatermark {
                        staff_epoch: live.staff_epoch,
                        assignment_epoch: live.assignment_epoch,
                        status: live.staff_status.clone(),
                    },
                );
            }
            let eng_key = (live.partner_firm_id.clone(), live.org_id.clone());
            if st
                .engagement_watermarks
                .get(&eng_key)
                .is_none_or(|prev| engagement_snapshot_is_fresh(prev, live))
            {
                st.engagement_watermarks.insert(
                    eng_key,
                    EngagementWatermark {
                        engagement_epoch: live.engagement_epoch,
                        grant_status: live.grant_status.clone(),
                    },
                );
            }
            let bind_key = (
                live.partner_firm_id.clone(),
                live.staff_identity_id.clone(),
                live.org_id.clone(),
            );
            if st
                .bindings
                .get(&bind_key)
                .is_none_or(|prev| binding_snapshot_is_fresh(&prev.live, live))
            {
                st.bindings.insert(
                    bind_key,
                    CachedBindingEntry {
                        live: live.clone(),
                        observed_at_ms: now_ms,
                    },
                );
            }
        }
    }

    /// Applies an authoritative post-commit staff revocation signal and wakes all watchers.
    pub fn apply_revocation(&self, rec: &StaffRevocationRecord, now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            st.firm_staff_epochs
                .entry(rec.partner_firm_id.clone())
                .and_modify(|ep| {
                    if rec.new_staff_epoch > *ep {
                        *ep = rec.new_staff_epoch;
                    }
                })
                .or_insert(rec.new_staff_epoch);
            for ((firm_id, ident_id), wm) in st.staff_watermarks.iter_mut() {
                if firm_id == &rec.partner_firm_id {
                    if rec.new_staff_epoch > wm.staff_epoch {
                        wm.staff_epoch = rec.new_staff_epoch;
                    }
                    if ident_id == &rec.staff_identity_id {
                        wm.status = "TERMINATED".to_owned();
                        if rec.new_assignment_epoch > wm.assignment_epoch {
                            wm.assignment_epoch = rec.new_assignment_epoch;
                        }
                    }
                }
            }
            st.staff_watermarks.insert(
                (rec.partner_firm_id.clone(), rec.staff_identity_id.clone()),
                StaffWatermark {
                    staff_epoch: rec.new_staff_epoch,
                    assignment_epoch: rec.new_assignment_epoch,
                    status: "TERMINATED".to_owned(),
                },
            );
            for ((firm_id, ident_id, _org_id), entry) in st.bindings.iter_mut() {
                if firm_id == &rec.partner_firm_id {
                    if rec.new_staff_epoch > entry.live.staff_epoch {
                        entry.live.staff_epoch = rec.new_staff_epoch;
                    }
                    if ident_id == &rec.staff_identity_id {
                        entry.live.staff_status = "TERMINATED".to_owned();
                        entry.live.pool_assignment_active = false;
                        if rec.new_assignment_epoch > entry.live.assignment_epoch {
                            entry.live.assignment_epoch = rec.new_assignment_epoch;
                        }
                    }
                    entry.observed_at_ms = now_ms;
                }
            }
        }
        self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
    }

    /// Applies a firm-wide `staff_epoch` bump and wakes all watchers.
    pub fn apply_firm_epoch_bump(&self, partner_firm_id: &str, new_staff_epoch: i64, now_ms: i64) {
        if let Ok(mut st) = self.state.write() {
            st.firm_staff_epochs
                .entry(partner_firm_id.to_owned())
                .and_modify(|ep| {
                    if new_staff_epoch > *ep {
                        *ep = new_staff_epoch;
                    }
                })
                .or_insert(new_staff_epoch);
            for ((firm_id, _), wm) in st.staff_watermarks.iter_mut() {
                if firm_id == partner_firm_id && new_staff_epoch > wm.staff_epoch {
                    wm.staff_epoch = new_staff_epoch;
                }
            }
            for ((firm_id, _, _), entry) in st.bindings.iter_mut() {
                if firm_id == partner_firm_id && new_staff_epoch > entry.live.staff_epoch {
                    entry.live.staff_epoch = new_staff_epoch;
                    entry.observed_at_ms = now_ms;
                }
            }
        }
        self.revocation_tx.send_modify(|v| *v = v.wrapping_add(1));
    }

    /// Applies a post-commit `Client Handover` (`engagement_epoch` bump + grant revocation)
    /// to watermarks and bindings, waking all watchers immediately.
    pub fn apply_handover(
        &self,
        partner_firm_id: &str,
        org_id: &str,
        new_engagement_epoch: i64,
        now_ms: i64,
    ) {
        if let Ok(mut st) = self.state.write() {
            st.engagement_watermarks.insert(
                (partner_firm_id.to_owned(), org_id.to_owned()),
                EngagementWatermark {
                    engagement_epoch: new_engagement_epoch,
                    grant_status: "TERMINATED_BY_CLIENT_HANDOVER".to_owned(),
                },
            );
            for ((firm_id, _ident_id, oid), entry) in st.bindings.iter_mut() {
                if firm_id == partner_firm_id && oid == org_id {
                    entry.live.grant_status = "TERMINATED_BY_CLIENT_HANDOVER".to_owned();
                    entry.live.engagement_epoch = new_engagement_epoch;
                    entry.live.pool_assignment_active = false;
                    entry.observed_at_ms = now_ms;
                }
            }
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
        let st = self.state.read().ok()?;
        if let Some(&firm_ep) = st.firm_staff_epochs.get(partner_firm_id)
            && expected_staff_epoch != firm_ep
        {
            return Some(PartnerError::Revoked(format!(
                "firm `{partner_firm_id}` staff_epoch mismatch: {expected_staff_epoch} != {firm_ep}"
            )));
        }
        if let Some(wm) = st
            .staff_watermarks
            .get(&(partner_firm_id.to_owned(), staff_identity_id.to_owned()))
        {
            if wm.status != "ACTIVE" {
                return Some(PartnerError::Revoked(format!(
                    "staff `{staff_identity_id}` status `{}`",
                    wm.status
                )));
            }
            if expected_staff_epoch != wm.staff_epoch
                || expected_assignment_epoch != wm.assignment_epoch
            {
                return Some(PartnerError::Revoked(format!(
                    "cached staff/assignment epoch ({expected_staff_epoch}, {expected_assignment_epoch}) != ({}, {})",
                    wm.staff_epoch, wm.assignment_epoch
                )));
            }
        }
        if let Some(ewm) = st
            .engagement_watermarks
            .get(&(partner_firm_id.to_owned(), org_id.to_owned()))
            && (ewm.grant_status != "ACTIVE" || expected_engagement_epoch != ewm.engagement_epoch)
        {
            return Some(PartnerError::Revoked(format!(
                "engagement revoked or stale for org `{org_id}` (status={}, expected={}, live={})",
                ewm.grant_status, expected_engagement_epoch, ewm.engagement_epoch
            )));
        }
        if let Some(entry) = st.bindings.get(&(
            partner_firm_id.to_owned(),
            staff_identity_id.to_owned(),
            org_id.to_owned(),
        )) && let Err(e) = entry.live.validate_against(
            expected_staff_epoch,
            expected_assignment_epoch,
            expected_engagement_epoch,
            expected_lane,
        ) {
            return Some(e);
        }
        None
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
        if !self.is_subscription_healthy() {
            return None;
        }
        if let Some(err) = self.check_known_revoked(
            partner_firm_id,
            staff_identity_id,
            org_id,
            expected_staff_epoch,
            expected_assignment_epoch,
            expected_engagement_epoch,
            expected_lane,
        ) {
            return Some(Err(err));
        }
        let st = self.state.read().ok()?;
        let entry = st.bindings.get(&(
            partner_firm_id.to_owned(),
            staff_identity_id.to_owned(),
            org_id.to_owned(),
        ))?;
        if now_ms.saturating_sub(entry.observed_at_ms) > self.max_staleness_ms {
            return None;
        }
        Some(entry.live.validate_against(
            expected_staff_epoch,
            expected_assignment_epoch,
            expected_engagement_epoch,
            expected_lane,
        ))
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
}
