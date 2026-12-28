//! Universal product-agnostic integration ports: billing, quota metering, notifications,
//! webhooks, federation seams, and global search sources (`Layer 0`).

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::BoxFuture;
use erp_sdk_core::{
    EventEnvelope, Money, OutcomeState, PageRequest, PageResponse, ProblemDetails, TenantCtx,
};

// -----------------------------------------------------------------------------
// 1. Billing Port (provider-agnostic; exact Money, unknown-outcome safe)
// -----------------------------------------------------------------------------

/// Account reference inside an external billing system.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingAccountRef {
    /// External billing account identifier.
    pub account_id: String,
    /// Optional external customer/contract reference.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub external_ref: Option<String>,
}

/// Request to post a metered charge or invoice line to a billing provider.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingChargeRequest {
    /// Target billing account.
    pub account: BillingAccountRef,
    /// Idempotency key preventing double-charging on retries (`16..=128` printable ASCII).
    pub idempotency_key: String,
    /// Exact charge amount (zero float, ISO 4217 minor units).
    pub amount: Money,
    /// Charge line item code or SKU.
    pub line_code: String,
    /// Human-readable description.
    pub description: String,
    /// Non-PII metadata attributes.
    #[serde(default)]
    pub metadata: BTreeMap<String, String>,
}

/// Receipt returned by [`BillingPort::record_charge`] and lookup reconciliation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingChargeReceipt {
    /// Provider-assigned charge/invoice identifier, if confirmed.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub provider_charge_id: Option<String>,
    /// Echoed idempotency key.
    pub idempotency_key: String,
    /// Explicit outcome state (supports [`OutcomeState::UnknownOutcome`]).
    pub outcome: OutcomeState,
    /// Confirmed charged amount, if known.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub amount: Option<Money>,
    /// Timestamp in Unix epoch milliseconds.
    pub recorded_at_utc_ms: i64,
}

/// Snapshot of a tenant/org commercial subscription.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingSubscriptionSnapshot {
    /// Subscription identifier.
    pub subscription_id: String,
    /// Plan/tier code.
    pub plan_code: String,
    /// Active lifecycle status (e.g. `"active"`, `"past_due"`, `"suspended"`).
    pub status: String,
    /// Enabled commercial feature/module slots.
    pub enabled_slots: Vec<String>,
    /// Current billing period end timestamp in Unix epoch milliseconds.
    pub period_end_utc_ms: i64,
}

/// Metered usage event reported to a billing provider.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingUsageRecord {
    /// Target billing account.
    pub account: BillingAccountRef,
    /// Idempotency key for deduplication.
    pub idempotency_key: String,
    /// Metric key (e.g. `"api.calls"`, `"ai.tokens"`).
    pub metric_key: String,
    /// Exact integer usage units (`>= 0`).
    pub quantity: u64,
    /// Occurrence timestamp in Unix epoch milliseconds.
    pub occurred_at_utc_ms: i64,
}

/// Provider-agnostic billing settlement fact for accounting reconciliation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BillingSettlementFact {
    /// Unique external fact identifier.
    pub fact_id: String,
    /// Fact type (e.g. `"charge.settled"`, `"refund.issued"`).
    pub fact_type: String,
    /// Exact settlement amount.
    pub amount: Money,
    /// Occurrence timestamp in Unix epoch milliseconds.
    pub occurred_at_utc_ms: i64,
    /// Canonical JSON payload details.
    pub payload: Value,
}

/// Provider-agnostic billing integration port.
pub trait BillingPort: Send + Sync {
    /// Records an idempotent charge; timeouts return [`OutcomeState::UnknownOutcome`].
    fn record_charge<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        request: BillingChargeRequest,
    ) -> BoxFuture<'a, Result<BillingChargeReceipt, ProblemDetails>>;

    /// Reconciles a previous charge attempt by its `idempotency_key` (never blind-retries).
    fn lookup_charge_outcome<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        idempotency_key: &'a str,
    ) -> BoxFuture<'a, Result<Option<BillingChargeReceipt>, ProblemDetails>>;

    /// Reports a metered usage event idempotently.
    fn record_usage<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        record: BillingUsageRecord,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>>;

    /// Reads the active subscription snapshot for `account`.
    fn get_subscription<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        account: &'a BillingAccountRef,
    ) -> BoxFuture<'a, Result<BillingSubscriptionSnapshot, ProblemDetails>>;

    /// Pulls a paginated stream of settlement facts for reconciliation.
    fn list_settlement_facts<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        page: PageRequest,
    ) -> BoxFuture<'a, Result<PageResponse<BillingSettlementFact>, ProblemDetails>>;
}

// -----------------------------------------------------------------------------
// 2. Quota Metering Port (reserve -> commit | release, checked arithmetic)
// -----------------------------------------------------------------------------

/// Quota balance snapshot for a given `(quota_key, subject)`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaBalanceSnapshot {
    /// Quota identifier (e.g. `"ai.credits_minor"`, `"seats.active"`).
    pub quota_key: String,
    /// Hard configured ceiling (`>= 0`).
    pub limit: i64,
    /// Currently reserved units awaiting commit/release (`>= 0`).
    pub reserved: i64,
    /// Permanently consumed units in current window (`>= 0`).
    pub consumed: i64,
    /// Checked remaining units (`limit - reserved - consumed`).
    pub available: i64,
}

/// Request to reserve quota atomically before executing a metered operation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaReservationRequest {
    /// Quota metric key.
    pub quota_key: String,
    /// Idempotency key binding reservation to a single command attempt.
    pub idempotency_key: String,
    /// Strictly positive integer units to reserve.
    pub amount: i64,
    /// Reservation TTL in seconds before automatic expiry.
    pub ttl_secs: u64,
}

/// Active quota reservation receipt.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaReservationReceipt {
    /// Reservation identifier.
    pub reservation_id: String,
    /// Quota metric key.
    pub quota_key: String,
    /// Reserved units.
    pub reserved_amount: i64,
    /// Expiry timestamp in Unix epoch milliseconds.
    pub expires_at_utc_ms: i64,
}

/// Request to settle a reservation with actual consumed units (returning surplus).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaSettlementRequest {
    /// Previously issued reservation identifier.
    pub reservation_id: String,
    /// Actual units consumed (`0..=reserved_amount`).
    pub actual_consumed: i64,
}

/// Provider-agnostic quota metering port (reserve -> commit | release).
pub trait QuotaMeteringPort: Send + Sync {
    /// Returns the checked balance snapshot for `quota_key`.
    fn get_balance<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        quota_key: &'a str,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>>;

    /// Atomically reserves units (fails closed with HTTP 402 if exhausted).
    fn reserve<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        request: QuotaReservationRequest,
    ) -> BoxFuture<'a, Result<QuotaReservationReceipt, ProblemDetails>>;

    /// Commits a reservation with exact `actual_consumed` units.
    fn commit<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        request: QuotaSettlementRequest,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>>;

    /// Releases an unused reservation cleanly.
    fn release<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        reservation_id: &'a str,
    ) -> BoxFuture<'a, Result<QuotaBalanceSnapshot, ProblemDetails>>;
}

// -----------------------------------------------------------------------------
// 3. Notification Port
// -----------------------------------------------------------------------------

/// Supported notification delivery channel.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NotificationChannel {
    /// Real-time in-app inbox / toast notification.
    InApp,
    /// Email message.
    Email,
    /// Mobile or browser push notification.
    Push,
    /// SMS message.
    Sms,
    /// Outbound signed webhook callback.
    Webhook,
}

/// Notification urgency level.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NotificationPriority {
    /// Informational message.
    Low,
    /// Standard operational alert.
    Normal,
    /// Action-required or security alert.
    High,
    /// Critical incident requiring immediate acknowledgement.
    Critical,
}

/// Target notification recipient.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NotificationRecipient {
    /// Optional internal actor ID for in-app targeting.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub actor_id: Option<String>,
    /// Optional external address (email, phone, webhook URL).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
}

/// Transactional notification dispatch request.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NotificationRequest {
    /// Idempotency key preventing duplicate sends.
    pub idempotency_key: String,
    /// Registered template key.
    pub template_key: String,
    /// Target channel.
    pub channel: NotificationChannel,
    /// Urgency level.
    pub priority: NotificationPriority,
    /// Target recipient.
    pub recipient: NotificationRecipient,
    /// Short rendered title.
    pub title: String,
    /// Rendered message body.
    pub body: String,
    /// Non-PII template variables.
    #[serde(default)]
    pub vars: BTreeMap<String, String>,
}

/// Receipt returned after submitting a notification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NotificationDeliveryReceipt {
    /// Provider or hub delivery identifier.
    pub delivery_id: String,
    /// Delivery channel used.
    pub channel: NotificationChannel,
    /// Current delivery outcome state.
    pub outcome: OutcomeState,
}

/// Multi-channel notification port.
pub trait NotificationPort: Send + Sync {
    /// Dispatches a notification idempotently.
    fn send<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        request: NotificationRequest,
    ) -> BoxFuture<'a, Result<NotificationDeliveryReceipt, ProblemDetails>>;
}

// -----------------------------------------------------------------------------
// 4. Webhook & Federation Ports
// -----------------------------------------------------------------------------

/// Raw inbound webhook HTTP envelope before signature/replay verification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InboundWebhookEnvelope {
    /// Provider or endpoint slug.
    pub provider: String,
    /// Raw request headers (lowercase keys).
    pub headers: BTreeMap<String, String>,
    /// Exact raw payload bytes for signature verification.
    pub raw_body: Vec<u8>,
    /// Receipt timestamp in Unix epoch seconds.
    pub received_at_utc_secs: i64,
}

/// Verified, replay-checked inbound webhook event.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VerifiedWebhookEvent {
    /// Provider slug.
    pub provider: String,
    /// Unique webhook delivery/message identifier.
    pub message_id: String,
    /// Event type extracted from payload/header.
    pub event_type: String,
    /// Validated canonical JSON payload.
    pub payload: Value,
}

/// Port for verifying and admitting inbound signed webhooks.
pub trait WebhookIngressPort: Send + Sync {
    /// Verifies cryptographic signature, timestamp skew, and replay uniqueness (fail-closed).
    fn verify_and_admit<'a>(
        &'a self,
        envelope: InboundWebhookEnvelope,
    ) -> BoxFuture<'a, Result<VerifiedWebhookEvent, ProblemDetails>>;
}

/// Outbound webhook delivery request.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OutboundWebhookDelivery {
    /// Target HTTPS endpoint identifier or URL.
    pub endpoint_id: String,
    /// Event envelope to sign and deliver.
    pub event: EventEnvelope,
    /// Delivery idempotency key.
    pub idempotency_key: String,
}

/// Port for signed outbound webhook delivery with unknown-outcome safety.
pub trait WebhookEgressPort: Send + Sync {
    /// Delivers a signed webhook event and reports its outcome state.
    fn deliver<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        delivery: OutboundWebhookDelivery,
    ) -> BoxFuture<'a, Result<OutcomeState, ProblemDetails>>;
}

/// Cross-product sibling/federation read request.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FederationReadRequest {
    /// Logical peer product identifier (e.g. `"crm"`, `"pos"`, `"billing"`).
    pub peer_id: String,
    /// Remote resource/view key.
    pub resource_key: String,
    /// Boundary-free JSON filter object.
    pub filters: Value,
    /// Short-lived signed federation token (`TTL <= 45s`).
    pub federation_token: String,
}

/// Response returned from a federated peer read.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FederationReadResponse {
    /// Peer identifier echoed for audit.
    pub peer_id: String,
    /// Validated canonical JSON payload.
    pub data: Value,
    /// Remote peer policy epoch observed.
    pub remote_policy_epoch: u64,
}

/// Provider-agnostic federation bridge port connecting sibling products safely.
pub trait FederationBridgePort: Send + Sync {
    /// Sends a validated integration event envelope to a sibling peer.
    fn dispatch_event<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        peer_id: &'a str,
        event: EventEnvelope,
    ) -> BoxFuture<'a, Result<OutcomeState, ProblemDetails>>;

    /// Performs a scoped, read-only federated query against a sibling peer.
    fn read_peer<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        request: FederationReadRequest,
    ) -> BoxFuture<'a, Result<FederationReadResponse, ProblemDetails>>;
}

// -----------------------------------------------------------------------------
// 5. Global Search Source Port
// -----------------------------------------------------------------------------

/// Query parameters passed to a registered [`SearchSourcePort`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchQuery {
    /// Raw user search text (normalized with `erp_sdk_core::search_norm`).
    pub text: String,
    /// Optional kind filter (e.g. `["document", "command"]`).
    #[serde(default)]
    pub kinds: Vec<String>,
    /// Maximum hits requested (`1..=50`).
    pub limit: u32,
}

/// Individual hit returned by a registered [`SearchSourcePort`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchHit {
    /// Item kind (e.g. `"document"`, `"command"`, `"entity"`).
    pub kind: String,
    /// Stable item key.
    pub key: String,
    /// Display title.
    pub label: String,
    /// Target route path or command key.
    pub target: String,
    /// Optional owning screen identifier.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub screen_id: Option<String>,
    /// Optional integer relevance rank (higher sorts first).
    pub rank: i32,
}

/// Search source contract plugged into the host command palette / global search.
pub trait SearchSourcePort: Send + Sync {
    /// Unique search source identifier matching its [`erp_sdk_core::SearchSourceDescriptor::id`].
    fn source_id(&self) -> &str;
    /// Executes an authorized search inside `ctx`.
    fn search<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: &'a SearchQuery,
    ) -> BoxFuture<'a, Result<Vec<SearchHit>, ProblemDetails>>;
}
