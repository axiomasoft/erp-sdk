//! Pure Layer 0 domain & infrastructure ports for Axioma Platform ERP SDK (`#![forbid(unsafe_code)]`).
//!
//! Strictly ZERO runtime/storage/HTTP dependencies (`0 axum`, `0 sqlx`, `0 rusqlite`, `0 tokio`,
//! `0 futures`, `0 async-trait`). Uses a local std-only [`BoxFuture`] alias.

#![forbid(unsafe_code)]

use core::future::Future;
use core::pin::Pin;

pub mod assistant_metering;
pub mod bank;
pub mod cqrs;
pub mod cqrs_typed;
pub mod custody;
pub mod db_error;
pub mod egress;
pub mod entitlement;
pub mod events;
pub mod fencing;
pub mod hitl;
pub mod human_proof;
pub mod integrations;
pub mod module;
pub mod ocr;
pub mod os_secret_store;
pub mod pack_catalog;
pub mod render;
pub mod retention_keyring;
pub mod scenario;
pub mod seat_lease;
pub mod signing;
pub mod sql;
pub mod sql_batch;
pub mod sync_contract;
pub mod tabular;
pub mod temporal;
pub mod wire;
pub mod xsd;

/// Std-only boxed Send future (eliminates `futures` and `async-trait` from Layer 0).
pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

pub use bank::{BankConnectionId, BankStatementEntryStatus};
pub use cqrs::{
    CommandBus, CommandEnvelope, CommandReceipt, OutboxEvent, OutboxPort, QueryPage, QueryRequest,
    SemanticQuery, UiSchemaDocument, UiSchemaProvider,
};
pub use cqrs_typed::{
    Command, CommandHandler, CommandMiddleware, ErasedCommandHandler, ErasedQueryHandler,
    NextCommand, NextQuery, PagedQueryEnvelope, Query, QueryHandler, QueryMiddleware,
    TypedCommandAdapter, TypedCommandBusExt, TypedQueryAdapter, TypedSemanticQueryExt,
};
pub use custody::{
    CustodyBlobRef, CustodyHoldMode, CustodyHoldReceipt, CustodyIntegrityVerdict,
    CustodyPutReceipt, FileCustodyPort,
};
pub use db_error::{SanitizedDbError, fingerprint_sql, strip_driver_detail_and_hint};
pub use egress::{EgressHttpMethod, EgressPort, EgressRequest, EgressResponse};
pub use entitlement::{
    EntitlementEnvelope, EntitlementMode, EntitlementPort, EpochRevocationNotice, LicenseHwmState,
    QuotaCheckVerdict, REVOKED_WIPE_SIGNAL, RevocationSignal,
};
pub use events::{
    DomainEvent, EventBus, EventMiddleware, EventPublisher, EventSubscriber, InboxClaimVerdict,
    InboxPort, InboxRecord, IntegrationEvent, NextEvent, topic_matches,
};
pub use fencing::{EpochGuardPort, IdempotencyClaim, IdempotencyStorePort, LeasePort};
pub use hitl::{ConfirmationPort, HitlDecision, Proposal, StructuredDiffPreview};
pub use human_proof::HumanActorProof;
pub use integrations::{
    BillingAccountRef, BillingChargeReceipt, BillingChargeRequest, BillingPort,
    BillingSettlementFact, BillingSubscriptionSnapshot, BillingUsageRecord, FederationBridgePort,
    FederationReadRequest, FederationReadResponse, InboundWebhookEnvelope, NotificationChannel,
    NotificationDeliveryReceipt, NotificationPort, NotificationPriority, NotificationRecipient,
    NotificationRequest, OutboundWebhookDelivery, QuotaBalanceSnapshot, QuotaMeteringPort,
    QuotaReservationReceipt, QuotaReservationRequest, QuotaSettlementRequest, SearchHit,
    SearchQuery, SearchSourcePort, VerifiedWebhookEvent, WebhookEgressPort, WebhookIngressPort,
};
pub use module::{
    AbilityDeclaration, AbilitySensitivity, AbilityWriteTier, ErpModule, ModuleLifecycleCtx,
    ModuleRegistrar,
};
pub use ocr::{
    OcrCellBox, OcrExtractedCell, OcrExtractionRequest, OcrExtractionResult, OcrPort,
    OcrSecurityFlag,
};
pub use os_secret_store::{OsSecretError, OsSecretStorePort};
pub use pack_catalog::{
    ATCP_V2_SCHEMA_VERSION, AtcpV2Manifest, CasBlobEntry, ChunkedDictIndexEntry, EffectivePeriod,
    PackCatalogEntry, PackCatalogPort, PackCatalogQuery,
};
pub use render::{DocumentRenderPort, PdfArtifact, PdfRenderRequest, TabularExportSpec};
pub use retention_keyring::{
    ExternalRetentionKeyringPort, RetentionKeyringError, SubjectKeySlotRef,
};
pub use scenario::{ScenarioSpec, ScenarioStep, StepSemantics};
pub use seat_lease::{
    AcquireSeatRequest, ClientKind, HwProbePort, SeatLeaseError, SeatLeaseGrant, SeatLeasePort,
    SeatResult, SeatSummary,
};
pub use signing::{
    CadesLevel, CmsSignature, DetachedSignatureArtifact, DocumentSigningPort,
    MandateVerificationRequest, MandateVerificationVerdict, MandateVerifierPort,
    SIGNING_INTENT_MAX_TTL_SECONDS, SignatureRestampPort, SignatureRestampRequest,
    SignatureUpgradePort, SignatureUpgradeRequest, SignatureUpgradeResult, SigningBridgeTransport,
    SigningCertificateDescriptor, SigningDisplayMetadata, SigningIntentEnvelope, is_valid_sas_code,
};
pub use sql::{DualDbSqlTx, SqlCell, SqlParam, SqlRow, VERIFY_ORG_SQL};
pub use sql_batch::value_batches;
pub use sync_contract::{
    OfflineSyncOperation, SyncClass, SyncCursor, SyncDeltaEnvelope, SyncEnvelopePort,
    SyncPokeEvent, SyncPullBatch, SyncPushAck, SyncPushBatch,
};
pub use tabular::{
    ParsedTabularSheet, SandboxQuota, TabularInputFormat, TabularParseLimits, TabularParserPort,
};
pub use xsd::{XsdValidationReport, XsdValidator, XsdViolation};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-ports";
