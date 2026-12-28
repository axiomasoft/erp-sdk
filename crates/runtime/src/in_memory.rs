//! Thread-safe in-memory adapters for every Layer 0 port (tests, examples, local harnesses).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::Mutex;
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};

use erp_sdk_core::{
    CurrencyCode, EventEnvelope, EventId, FencingToken, IdempotencyDecision, LeaseId, LeaseRecord,
    LeaseState, Money, OrgId, OutcomeState, PageInfo, PageRequest, PageResponse, ProblemDetails,
    TenantCtx,
};
use erp_sdk_ports::{
    BillingAccountRef, BillingChargeReceipt, BillingChargeRequest, BillingPort,
    BillingSettlementFact, BillingSubscriptionSnapshot, BillingUsageRecord, BoxFuture,
    CustodyBlobRef, CustodyHoldMode, CustodyHoldReceipt, CustodyIntegrityVerdict,
    CustodyPutReceipt, EpochGuardPort, FederationBridgePort, FederationReadRequest,
    FederationReadResponse, FileCustodyPort, IdempotencyClaim, IdempotencyStorePort,
    InboundWebhookEnvelope, InboxClaimVerdict, InboxPort, LeasePort, NotificationDeliveryReceipt,
    NotificationPort, NotificationRequest, OutboxEvent, OutboxPort, QuotaBalanceSnapshot,
    QuotaMeteringPort, QuotaReservationReceipt, QuotaReservationRequest, QuotaSettlementRequest,
    VerifiedWebhookEvent, WebhookIngressPort,
};
use serde_json::Value;
use sha2::{Digest, Sha256};

const LOCK_ERR: &str = "in-memory adapter mutex poisoned";

fn lock_err() -> ProblemDetails {
    ProblemDetails::from_code("axioma.infra.upstream_unavailable", LOCK_ERR).with_status(500)
}

/// In-memory transactional outbox sink.
#[derive(Default)]
pub struct InMemoryOutboxPort {
    events: Mutex<Vec<OutboxEvent>>,
}

impl InMemoryOutboxPort {
    /// Returns a snapshot of all enqueued outbox events.
    #[must_use]
    pub fn events(&self) -> Vec<OutboxEvent> {
        self.events.lock().map(|g| g.clone()).unwrap_or_default()
    }
}

impl OutboxPort for InMemoryOutboxPort {
    fn enqueue_event<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        event: OutboxEvent,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async move {
            self.events.lock().map_err(|_| lock_err())?.push(event);
            Ok(())
        })
    }
}

#[derive(Clone)]
struct InboxEntry {
    payload_sha256: String,
    processed: bool,
    last_error: Option<String>,
}

/// In-memory consumer inbox enforcing exactly-once processing and payload digest checks.
#[derive(Default)]
pub struct InMemoryInboxPort {
    records: Mutex<BTreeMap<(String, String, String), InboxEntry>>,
}

impl InboxPort for InMemoryInboxPort {
    fn claim_once<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
        _event_id: &'a EventId,
        payload_sha256: &'a str,
    ) -> BoxFuture<'a, Result<InboxClaimVerdict, ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            consumer_id.to_owned(),
            dedup_key.to_owned(),
        );
        let sha = payload_sha256.to_owned();
        Box::pin(async move {
            let mut map = self.records.lock().map_err(|_| lock_err())?;
            if let Some(existing) = map.get(&key) {
                if existing.payload_sha256 != sha {
                    return Ok(InboxClaimVerdict::PayloadConflict);
                }
                return Ok(if existing.processed {
                    InboxClaimVerdict::DuplicateCompleted
                } else {
                    InboxClaimVerdict::DuplicateInProgress
                });
            }
            map.insert(
                key,
                InboxEntry {
                    payload_sha256: sha,
                    processed: false,
                    last_error: None,
                },
            );
            Ok(InboxClaimVerdict::Admitted)
        })
    }

    fn mark_processed<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            consumer_id.to_owned(),
            dedup_key.to_owned(),
        );
        Box::pin(async move {
            if let Some(entry) = self.records.lock().map_err(|_| lock_err())?.get_mut(&key) {
                entry.processed = true;
                entry.last_error = None;
            }
            Ok(())
        })
    }

    fn mark_failed<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        consumer_id: &'a str,
        dedup_key: &'a str,
        reason: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            consumer_id.to_owned(),
            dedup_key.to_owned(),
        );
        let msg = reason.to_owned();
        Box::pin(async move {
            if let Some(entry) = self.records.lock().map_err(|_| lock_err())?.get_mut(&key) {
                entry.last_error = Some(msg);
            }
            Ok(())
        })
    }
}

#[derive(Clone)]
struct IdemEntry {
    payload_sha256: String,
    state: OutcomeState,
    result_json: Option<Value>,
}

/// In-memory idempotency store supporting replay, conflict detection, and unknown outcomes.
#[derive(Default)]
pub struct InMemoryIdempotencyStore {
    entries: Mutex<BTreeMap<(String, String, String), IdemEntry>>,
}

impl IdempotencyStorePort for InMemoryIdempotencyStore {
    fn probe_or_claim<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        payload_sha256: &'a str,
    ) -> BoxFuture<'a, Result<IdempotencyClaim, ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            command_key.to_owned(),
            idempotency_key.to_owned(),
        );
        let sha = payload_sha256.to_owned();
        Box::pin(async move {
            let mut map = self.entries.lock().map_err(|_| lock_err())?;
            if let Some(existing) = map.get(&key) {
                if existing.payload_sha256 != sha {
                    return Ok(IdempotencyClaim {
                        decision: IdempotencyDecision::PayloadMismatchConflict,
                        state: existing.state,
                        stored_result: None,
                    });
                }
                return Ok(match existing.state {
                    OutcomeState::Confirmed => IdempotencyClaim {
                        decision: IdempotencyDecision::ReplayConfirmed,
                        state: OutcomeState::Confirmed,
                        stored_result: existing.result_json.clone(),
                    },
                    OutcomeState::UnknownOutcome | OutcomeState::Reconciling => IdempotencyClaim {
                        decision: IdempotencyDecision::ReconciliationRequired,
                        state: existing.state,
                        stored_result: None,
                    },
                    _ => IdempotencyClaim {
                        decision: IdempotencyDecision::InFlightConflict {
                            retry_after_secs: 1,
                        },
                        state: existing.state,
                        stored_result: None,
                    },
                });
            }
            map.insert(
                key,
                IdemEntry {
                    payload_sha256: sha,
                    state: OutcomeState::InProgress,
                    result_json: None,
                },
            );
            Ok(IdempotencyClaim {
                decision: IdempotencyDecision::ExecuteFresh,
                state: OutcomeState::InProgress,
                stored_result: None,
            })
        })
    }

    fn complete<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        payload_sha256: &'a str,
        result_json: Value,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            command_key.to_owned(),
            idempotency_key.to_owned(),
        );
        let sha = payload_sha256.to_owned();
        Box::pin(async move {
            self.entries.lock().map_err(|_| lock_err())?.insert(
                key,
                IdemEntry {
                    payload_sha256: sha,
                    state: OutcomeState::Confirmed,
                    result_json: Some(result_json),
                },
            );
            Ok(())
        })
    }

    fn mark_unknown_outcome<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
        _reason: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            command_key.to_owned(),
            idempotency_key.to_owned(),
        );
        Box::pin(async move {
            if let Some(entry) = self.entries.lock().map_err(|_| lock_err())?.get_mut(&key) {
                entry.state = OutcomeState::UnknownOutcome;
            }
            Ok(())
        })
    }

    fn release<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        command_key: &'a str,
        idempotency_key: &'a str,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (
            ctx.org_id.as_str().to_owned(),
            command_key.to_owned(),
            idempotency_key.to_owned(),
        );
        Box::pin(async move {
            self.entries.lock().map_err(|_| lock_err())?.remove(&key);
            Ok(())
        })
    }
}

/// In-memory fenced lease manager with controllable deterministic clock.
pub struct InMemoryLeasePort {
    now_ms: AtomicI64,
    leases: Mutex<BTreeMap<String, LeaseRecord>>,
}

impl Default for InMemoryLeasePort {
    fn default() -> Self {
        Self::new(1_700_000_000_000)
    }
}

impl InMemoryLeasePort {
    /// Creates a lease store anchored at `initial_now_ms`.
    #[must_use]
    pub const fn new(initial_now_ms: i64) -> Self {
        Self {
            now_ms: AtomicI64::new(initial_now_ms),
            leases: Mutex::new(BTreeMap::new()),
        }
    }

    /// Advances the fake clock to `now_ms`.
    pub fn set_now_ms(&self, now_ms: i64) {
        self.now_ms.store(now_ms, Ordering::Release);
    }
}

impl LeasePort for InMemoryLeasePort {
    fn acquire_lease<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        resource_key: &'a str,
        owner_id: &'a str,
        ttl_ms: i64,
    ) -> BoxFuture<'a, Result<LeaseRecord, ProblemDetails>> {
        let key = format!("{}:{resource_key}", ctx.org_id.as_str());
        let owner = owner_id.to_owned();
        Box::pin(async move {
            let now = self.now_ms.load(Ordering::Acquire);
            let mut map = self.leases.lock().map_err(|_| lock_err())?;
            let next_fencing = match map.get(&key) {
                Some(prev) if prev.is_active_at(now, prev.fencing) => {
                    return Err(ProblemDetails::from_code(
                        "axioma.conflict.revision_mismatch",
                        format!("resource `{resource_key}` is actively leased"),
                    )
                    .with_status(409));
                }
                Some(prev) => prev
                    .fencing
                    .next_generation()
                    .unwrap_or(FencingToken::initial()),
                None => FencingToken::initial(),
            };
            let record = LeaseRecord {
                lease_id: LeaseId::generate(),
                resource_key: resource_key.to_owned(),
                owner_id: owner,
                fencing: next_fencing,
                acquired_at_utc_ms: now,
                expires_at_utc_ms: now.checked_add(ttl_ms).ok_or_else(lock_err)?,
                state: LeaseState::Active,
            };
            map.insert(key, record.clone());
            Ok(record)
        })
    }

    fn renew_lease<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        lease_id: &'a LeaseId,
        fencing: FencingToken,
        ttl_ms: i64,
    ) -> BoxFuture<'a, Result<LeaseRecord, ProblemDetails>> {
        let target = lease_id.clone();
        Box::pin(async move {
            let now = self.now_ms.load(Ordering::Acquire);
            let mut map = self.leases.lock().map_err(|_| lock_err())?;
            let entry = map
                .values_mut()
                .find(|l| l.lease_id == target)
                .ok_or_else(|| {
                    ProblemDetails::from_code("axioma.resource.not_found", "lease not found")
                        .with_status(404)
                })?;
            if entry.fencing != fencing || !matches!(entry.state, LeaseState::Active) {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    "stale fencing token",
                )
                .with_status(409));
            }
            entry.expires_at_utc_ms = now.checked_add(ttl_ms).ok_or_else(lock_err)?;
            Ok(entry.clone())
        })
    }

    fn release_lease<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        lease_id: &'a LeaseId,
        fencing: FencingToken,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let target = lease_id.clone();
        Box::pin(async move {
            let mut map = self.leases.lock().map_err(|_| lock_err())?;
            if let Some(entry) = map.values_mut().find(|l| l.lease_id == target) {
                if entry.fencing != fencing {
                    return Err(ProblemDetails::from_code(
                        "axioma.conflict.revision_mismatch",
                        "stale fencing token on release",
                    )
                    .with_status(409));
                }
                entry.state = LeaseState::Released;
            }
            Ok(())
        })
    }

    fn verify_fencing<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        resource_key: &'a str,
        fencing: FencingToken,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = format!("{}:{resource_key}", ctx.org_id.as_str());
        Box::pin(async move {
            let now = self.now_ms.load(Ordering::Acquire);
            let map = self.leases.lock().map_err(|_| lock_err())?;
            let Some(active) = map.get(&key) else {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    "no active lease for resource",
                )
                .with_status(409));
            };
            if !active.is_active_at(now, fencing) || active.fencing != fencing {
                return Err(ProblemDetails::from_code(
                    "axioma.conflict.revision_mismatch",
                    "fencing token expired or superseded",
                )
                .with_status(409));
            }
            Ok(())
        })
    }
}

/// In-memory policy/staff epoch guard.
pub struct InMemoryEpochGuard {
    policy_epoch: AtomicU64,
    staff_epoch: AtomicU64,
}

impl InMemoryEpochGuard {
    /// Creates an epoch guard initialized with `(policy_epoch, staff_epoch)`.
    #[must_use]
    pub const fn new(policy_epoch: u64, staff_epoch: u64) -> Self {
        Self {
            policy_epoch: AtomicU64::new(policy_epoch),
            staff_epoch: AtomicU64::new(staff_epoch),
        }
    }

    /// Bumps the authoritative `policy_epoch`.
    pub fn bump_policy_epoch(&self) -> u64 {
        self.policy_epoch.fetch_add(1, Ordering::SeqCst) + 1
    }

    /// Bumps the authoritative `staff_epoch`.
    pub fn bump_staff_epoch(&self) -> u64 {
        self.staff_epoch.fetch_add(1, Ordering::SeqCst) + 1
    }
}

impl EpochGuardPort for InMemoryEpochGuard {
    fn current_policy_epoch<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<u64, ProblemDetails>> {
        Box::pin(async move { Ok(self.policy_epoch.load(Ordering::Acquire)) })
    }

    fn current_staff_epoch<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<u64, ProblemDetails>> {
        Box::pin(async move { Ok(self.staff_epoch.load(Ordering::Acquire)) })
    }

    fn verify_context_epochs<'a>(
        &'a self,
        ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async move {
            if ctx.policy_epoch != self.policy_epoch.load(Ordering::Acquire) {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.policy_epoch_stale",
                    "stale policy_epoch",
                )
                .with_status(409));
            }
            if ctx.staff_epoch != self.staff_epoch.load(Ordering::Acquire) {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.partner_staff_revoked",
                    "stale staff_epoch",
                )
                .with_status(403));
            }
            Ok(())
        })
    }
}

/// In-memory billing stub supporting simulated `UnknownOutcome` responses for reconciliation tests.
#[derive(Default)]
pub struct InMemoryBillingPort {
    charges: Mutex<BTreeMap<String, BillingChargeReceipt>>,
    usage: Mutex<Vec<BillingUsageRecord>>,
    facts: Mutex<Vec<BillingSettlementFact>>,
    simulate_unknown_keys: Mutex<BTreeSet<String>>,
}

impl InMemoryBillingPort {
    /// Forces `record_charge` to return [`OutcomeState::UnknownOutcome`] for `idempotency_key`.
    pub fn inject_unknown_outcome_for(&self, idempotency_key: impl Into<String>) {
        if let Ok(mut set) = self.simulate_unknown_keys.lock() {
            set.insert(idempotency_key.into());
        }
    }

    /// Resolves a previously simulated unknown charge into [`OutcomeState::Confirmed`].
    pub fn confirm_charge(&self, idempotency_key: &str, provider_charge_id: impl Into<String>) {
        if let Ok(mut map) = self.charges.lock()
            && let Some(rec) = map.get_mut(idempotency_key)
        {
            rec.outcome = OutcomeState::Confirmed;
            rec.provider_charge_id = Some(provider_charge_id.into());
        }
    }

    /// Returns all recorded usage events.
    #[must_use]
    pub fn usage_records(&self) -> Vec<BillingUsageRecord> {
        self.usage.lock().map(|g| g.clone()).unwrap_or_default()
    }

    /// Returns all recorded charges.
    #[must_use]
    pub fn charges(&self) -> Vec<BillingChargeReceipt> {
        self.charges
            .lock()
            .map(|g| g.values().cloned().collect())
            .unwrap_or_default()
    }
}

impl BillingPort for InMemoryBillingPort {
    fn record_charge<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        request: BillingChargeRequest,
    ) -> BoxFuture<'a, Result<BillingChargeReceipt, ProblemDetails>> {
        Box::pin(async move {
            let mut map = self.charges.lock().map_err(|_| lock_err())?;
            if let Some(existing) = map.get(&request.idempotency_key) {
                return Ok(existing.clone());
            }
            let unknown = self
                .simulate_unknown_keys
                .lock()
                .map_err(|_| lock_err())?
                .remove(&request.idempotency_key);
            let receipt = BillingChargeReceipt {
                provider_charge_id: (!unknown).then(|| format!("chg_{}", map.len() + 1)),
                idempotency_key: request.idempotency_key.clone(),
                outcome: if unknown {
                    OutcomeState::UnknownOutcome
                } else {
                    OutcomeState::Confirmed
                },
                amount: Some(request.amount),
                recorded_at_utc_ms: 1_700_000_000_000,
            };
            map.insert(request.idempotency_key, receipt.clone());
            Ok(receipt)
        })
    }

    fn lookup_charge_outcome<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        idempotency_key: &'a str,
    ) -> BoxFuture<'a, Result<Option<BillingChargeReceipt>, ProblemDetails>> {
        let key = idempotency_key.to_owned();
        Box::pin(async move {
            Ok(self
                .charges
                .lock()
                .map_err(|_| lock_err())?
                .get(&key)
                .cloned())
        })
    }

    fn record_usage<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        record: BillingUsageRecord,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async move {
            self.usage.lock().map_err(|_| lock_err())?.push(record);
            Ok(())
        })
    }

    fn get_subscription<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        account: &'a BillingAccountRef,
    ) -> BoxFuture<'a, Result<BillingSubscriptionSnapshot, ProblemDetails>> {
        let sub_id = format!("sub_{}", account.account_id);
        Box::pin(async move {
            Ok(BillingSubscriptionSnapshot {
                subscription_id: sub_id,
                plan_code: "enterprise".to_owned(),
                status: "active".to_owned(),
                enabled_slots: vec!["conf:enterprise".to_owned()],
                period_end_utc_ms: 1_800_000_000_000,
            })
        })
    }

    fn list_settlement_facts<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        page: PageRequest,
    ) -> BoxFuture<'a, Result<PageResponse<BillingSettlementFact>, ProblemDetails>> {
        Box::pin(async move {
            let items = self.facts.lock().map_err(|_| lock_err())?;
            let limit = usize::try_from(page.limit.clamp(1, 500)).unwrap_or(50);
            let slice: Vec<_> = items.iter().take(limit).cloned().collect();
            let has_more = items.len() > slice.len();
            Ok(PageResponse {
                items: slice,
                page: PageInfo {
                    next_cursor: None,
                    prev_cursor: None,
                    has_more,
                    total_estimate: Some(items.len() as u64),
                },
            })
        })
    }
}

#[derive(Default)]
struct QuotaBucket {
    limit: i64,
    reserved: i64,
    consumed: i64,
}

/// In-memory quota metering stub enforcing strictly checked arithmetic (`0 saturating_*`).
#[derive(Default)]
pub struct InMemoryQuotaMeteringPort {
    buckets: Mutex<BTreeMap<String, QuotaBucket>>,
    reservations: Mutex<BTreeMap<String, (String, i64)>>,
}

impl InMemoryQuotaMeteringPort {
    /// Seeds a quota limit for `quota_key`.
    pub fn set_limit(&self, quota_key: impl Into<String>, limit: i64) {
        if let Ok(mut map) = self.buckets.lock() {
            map.entry(quota_key.into()).or_default().limit = limit;
        }
    }

    fn snapshot(
        quota_key: &str,
        bucket: &QuotaBucket,
    ) -> Result<QuotaBalanceSnapshot, ProblemDetails> {
        let used = bucket
            .reserved
            .checked_add(bucket.consumed)
            .ok_or_else(lock_err)?;
        let available = bucket.limit.checked_sub(used).ok_or_else(lock_err)?;
        Ok(QuotaBalanceSnapshot {
            quota_key: quota_key.to_owned(),
            limit: bucket.limit,
            reserved: bucket.reserved,
            consumed: bucket.consumed,
            available,
        })
    }
}

impl QuotaMeteringPort for InMemoryQuotaMeteringPort {
    fn get_balance<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        quota_key: &'a str,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>> {
        let key = quota_key.to_owned();
        Box::pin(async move {
            let map = self.buckets.lock().map_err(|_| lock_err())?;
            let bucket = map.get(&key).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.license.slot_not_entitled",
                    format!("quota `{key}` not configured"),
                )
                .with_status(402)
            })?;
            Self::snapshot(&key, bucket)
        })
    }

    fn reserve<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        request: QuotaReservationRequest,
    ) -> BoxFuture<'a, Result<QuotaReservationReceipt, ProblemDetails>> {
        Box::pin(async move {
            if request.amount <= 0 {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "reservation amount must be > 0",
                )
                .with_status(400));
            }
            let mut buckets = self.buckets.lock().map_err(|_| lock_err())?;
            let bucket = buckets.get_mut(&request.quota_key).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.license.slot_not_entitled",
                    format!("quota `{}` not configured", request.quota_key),
                )
                .with_status(402)
            })?;
            let used = bucket
                .reserved
                .checked_add(bucket.consumed)
                .ok_or_else(lock_err)?;
            let available = bucket.limit.checked_sub(used).ok_or_else(lock_err)?;
            if request.amount > available {
                return Err(ProblemDetails::from_code(
                    "axioma.license.slot_not_entitled",
                    format!("quota `{}` exhausted", request.quota_key),
                )
                .with_status(402));
            }
            bucket.reserved = bucket
                .reserved
                .checked_add(request.amount)
                .ok_or_else(lock_err)?;
            let mut res = self.reservations.lock().map_err(|_| lock_err())?;
            let res_id = format!("qrs_{}", res.len() + 1);
            res.insert(res_id.clone(), (request.quota_key.clone(), request.amount));
            Ok(QuotaReservationReceipt {
                reservation_id: res_id,
                quota_key: request.quota_key,
                reserved_amount: request.amount,
                expires_at_utc_ms: 1_700_000_000_000_i64
                    .checked_add(i64::try_from(request.ttl_secs).unwrap_or(60) * 1000)
                    .ok_or_else(lock_err)?,
            })
        })
    }

    fn commit<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        request: QuotaSettlementRequest,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>> {
        Box::pin(async move {
            let (quota_key, reserved_amount) = self
                .reservations
                .lock()
                .map_err(|_| lock_err())?
                .remove(&request.reservation_id)
                .ok_or_else(|| {
                    ProblemDetails::from_code("axioma.resource.not_found", "reservation not found")
                        .with_status(404)
                })?;
            if request.actual_consumed < 0 || request.actual_consumed > reserved_amount {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "actualConsumed outside reservation bounds",
                )
                .with_status(400));
            }
            let mut buckets = self.buckets.lock().map_err(|_| lock_err())?;
            let bucket = buckets.get_mut(&quota_key).ok_or_else(lock_err)?;
            bucket.reserved = bucket
                .reserved
                .checked_sub(reserved_amount)
                .ok_or_else(lock_err)?;
            bucket.consumed = bucket
                .consumed
                .checked_add(request.actual_consumed)
                .ok_or_else(lock_err)?;
            Self::snapshot(&quota_key, bucket)
        })
    }

    fn release<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        reservation_id: &'a str,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>> {
        let id = reservation_id.to_owned();
        Box::pin(async move {
            let (quota_key, reserved_amount) = self
                .reservations
                .lock()
                .map_err(|_| lock_err())?
                .remove(&id)
                .ok_or_else(|| {
                    ProblemDetails::from_code("axioma.resource.not_found", "reservation not found")
                        .with_status(404)
                })?;
            let mut buckets = self.buckets.lock().map_err(|_| lock_err())?;
            let bucket = buckets.get_mut(&quota_key).ok_or_else(lock_err)?;
            bucket.reserved = bucket
                .reserved
                .checked_sub(reserved_amount)
                .ok_or_else(lock_err)?;
            Self::snapshot(&quota_key, bucket)
        })
    }
}

/// In-memory notification sink recording sent notifications.
#[derive(Default)]
pub struct InMemoryNotificationPort {
    sent: Mutex<Vec<NotificationRequest>>,
}

impl InMemoryNotificationPort {
    /// Returns all dispatched notification requests.
    #[must_use]
    pub fn sent(&self) -> Vec<NotificationRequest> {
        self.sent.lock().map(|g| g.clone()).unwrap_or_default()
    }
}

impl NotificationPort for InMemoryNotificationPort {
    fn send<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        request: NotificationRequest,
    ) -> BoxFuture<'a, Result<NotificationDeliveryReceipt, ProblemDetails>> {
        Box::pin(async move {
            let mut list = self.sent.lock().map_err(|_| lock_err())?;
            let delivery_id = format!("ntf_{}", list.len() + 1);
            let channel = request.channel;
            list.push(request);
            Ok(NotificationDeliveryReceipt {
                delivery_id,
                channel,
                outcome: OutcomeState::Confirmed,
            })
        })
    }
}

struct StoredBlob {
    data: Vec<u8>,
    sha256_hex: String,
    hold: Option<CustodyHoldMode>,
}

/// In-memory immutable WORM blob storage stub enforcing org isolation and legal holds.
#[derive(Default)]
pub struct InMemoryFileCustodyPort {
    blobs: Mutex<BTreeMap<(String, String), StoredBlob>>,
}

impl FileCustodyPort for InMemoryFileCustodyPort {
    fn put_immutable_blob<'a>(
        &'a self,
        org_id: &'a OrgId,
        bytes: &'a [u8],
        _content_type: &'a str,
        _idempotency_key: &'a str,
    ) -> BoxFuture<'a, Result<CustodyPutReceipt, ProblemDetails>> {
        let org = org_id.as_str().to_owned();
        let data = bytes.to_vec();
        let sha256_hex = hex::encode(Sha256::digest(bytes));
        let blob_ref = CustodyBlobRef(format!("vault://sha256/{sha256_hex}"));
        let size_bytes = bytes.len() as u64;
        Box::pin(async move {
            let mut map = self.blobs.lock().map_err(|_| lock_err())?;
            let key = (org, blob_ref.0.clone());
            let deduplicated = map.contains_key(&key);
            if !deduplicated {
                map.insert(
                    key,
                    StoredBlob {
                        data,
                        sha256_hex: sha256_hex.clone(),
                        hold: None,
                    },
                );
            }
            Ok(CustodyPutReceipt {
                blob_ref,
                sha256_hex,
                size_bytes,
                deduplicated,
            })
        })
    }

    fn get_blob_stream<'a>(
        &'a self,
        org_id: &'a OrgId,
        blob_ref: &'a CustodyBlobRef,
        range_start: Option<u64>,
        range_end_inclusive: Option<u64>,
    ) -> BoxFuture<'a, Result<Vec<u8>, ProblemDetails>> {
        let key = (org_id.as_str().to_owned(), blob_ref.0.clone());
        Box::pin(async move {
            let map = self.blobs.lock().map_err(|_| lock_err())?;
            let blob = map.get(&key).ok_or_else(|| {
                ProblemDetails::from_code("axioma.resource.not_found", "blob not found")
                    .with_status(404)
            })?;
            let start = range_start
                .and_then(|v| usize::try_from(v).ok())
                .unwrap_or(0)
                .min(blob.data.len());
            let end = range_end_inclusive
                .and_then(|v| usize::try_from(v).ok())
                .map_or(blob.data.len(), |v| {
                    v.saturating_add(1).min(blob.data.len())
                });
            if start > end {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "invalid byte range",
                )
                .with_status(416));
            }
            Ok(blob.data[start..end].to_vec())
        })
    }

    fn apply_retention_hold<'a>(
        &'a self,
        org_id: &'a OrgId,
        blob_ref: &'a CustodyBlobRef,
        mode: CustodyHoldMode,
        retain_until_epoch_seconds: i64,
    ) -> BoxFuture<'a, Result<CustodyHoldReceipt, ProblemDetails>> {
        let key = (org_id.as_str().to_owned(), blob_ref.0.clone());
        let out_ref = blob_ref.clone();
        Box::pin(async move {
            let mut map = self.blobs.lock().map_err(|_| lock_err())?;
            let entry = map.get_mut(&key).ok_or_else(|| {
                ProblemDetails::from_code("axioma.resource.not_found", "blob not found")
                    .with_status(404)
            })?;
            entry.hold = Some(mode);
            Ok(CustodyHoldReceipt {
                blob_ref: out_ref,
                mode,
                retain_until_epoch_seconds,
                locked_http_423: true,
            })
        })
    }

    fn verify_custody_integrity<'a>(
        &'a self,
        org_id: &'a OrgId,
        blob_ref: &'a CustodyBlobRef,
    ) -> BoxFuture<'a, Result<CustodyIntegrityVerdict, ProblemDetails>> {
        let key = (org_id.as_str().to_owned(), blob_ref.0.clone());
        let out_ref = blob_ref.clone();
        Box::pin(async move {
            let map = self.blobs.lock().map_err(|_| lock_err())?;
            let blob = map.get(&key).ok_or_else(|| {
                ProblemDetails::from_code("axioma.resource.not_found", "blob not found")
                    .with_status(404)
            })?;
            let actual = hex::encode(Sha256::digest(&blob.data));
            Ok(CustodyIntegrityVerdict {
                blob_ref: out_ref,
                intact: actual == blob.sha256_hex,
                expected_sha256_hex: blob.sha256_hex.clone(),
                actual_sha256_hex: actual,
            })
        })
    }

    fn delete_blob<'a>(
        &'a self,
        org_id: &'a OrgId,
        blob_ref: &'a CustodyBlobRef,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let key = (org_id.as_str().to_owned(), blob_ref.0.clone());
        Box::pin(async move {
            let mut map = self.blobs.lock().map_err(|_| lock_err())?;
            if map.get(&key).is_some_and(|b| b.hold.is_some()) {
                return Err(ProblemDetails::from_code(
                    "axioma.sys.fenced_reconciliation",
                    "blob is protected by an active retention/legal hold",
                )
                .with_status(423));
            }
            map.remove(&key);
            Ok(())
        })
    }
}

/// In-memory webhook ingress stub with replay detection.
#[derive(Default)]
pub struct InMemoryWebhookIngressPort {
    seen_ids: Mutex<BTreeSet<String>>,
}

impl WebhookIngressPort for InMemoryWebhookIngressPort {
    fn verify_and_admit<'a>(
        &'a self,
        envelope: InboundWebhookEnvelope,
    ) -> BoxFuture<'a, Result<VerifiedWebhookEvent, ProblemDetails>> {
        Box::pin(async move {
            let msg_id = envelope.headers.get("webhook-id").cloned().ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "missing webhook-id header",
                )
                .with_status(400)
            })?;
            let mut seen = self.seen_ids.lock().map_err(|_| lock_err())?;
            if !seen.insert(msg_id.clone()) {
                return Err(ProblemDetails::from_code(
                    "axioma.auth.sibling_token_replayed",
                    "duplicate webhook delivery rejected",
                )
                .with_status(409));
            }
            let payload: Value = serde_json::from_slice(&envelope.raw_body).map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    format!("invalid webhook JSON body: {e}"),
                )
                .with_status(400)
            })?;
            Ok(VerifiedWebhookEvent {
                provider: envelope.provider,
                message_id: msg_id,
                event_type: envelope
                    .headers
                    .get("webhook-event")
                    .cloned()
                    .unwrap_or_else(|| "webhook.received".to_owned()),
                payload,
            })
        })
    }
}

/// In-memory federation bridge sink capturing dispatched integration events.
#[derive(Default)]
pub struct InMemoryFederationBridgePort {
    dispatched: Mutex<Vec<(String, EventEnvelope)>>,
}

impl InMemoryFederationBridgePort {
    /// Returns all dispatched `(peer_id, event)` tuples.
    #[must_use]
    pub fn dispatched(&self) -> Vec<(String, EventEnvelope)> {
        self.dispatched
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }
}

impl FederationBridgePort for InMemoryFederationBridgePort {
    fn dispatch_event<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        peer_id: &'a str,
        event: EventEnvelope,
    ) -> BoxFuture<'a, Result<OutcomeState, ProblemDetails>> {
        let peer = peer_id.to_owned();
        Box::pin(async move {
            event.validate()?;
            self.dispatched
                .lock()
                .map_err(|_| lock_err())?
                .push((peer, event));
            Ok(OutcomeState::Confirmed)
        })
    }

    fn read_peer<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        request: FederationReadRequest,
    ) -> BoxFuture<'a, Result<FederationReadResponse, ProblemDetails>> {
        let _ = (CurrencyCode::RUB, Money::zero(CurrencyCode::RUB));
        Box::pin(async move {
            Ok(FederationReadResponse {
                peer_id: request.peer_id,
                data: Value::Object(serde_json::Map::new()),
                remote_policy_epoch: 1,
            })
        })
    }
}
