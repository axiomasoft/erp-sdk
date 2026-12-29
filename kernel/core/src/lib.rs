//! Layer 0 pure core primitives for Axioma Platform ERP SDK (`#![forbid(unsafe_code)]`, 0 I/O, 0 runtime deps).
//!
//! Contains:
//! - [`PrefixedUlid`], [`define_typed_id!`], universal platform IDs (`OrgId`, `PartyId`, `DeviceId`,
//!   etc.), and CSPRNG [`SecretToken`]
//! - 3-tier [`Money`], [`CurrencyCode`], [`CurrencyScale`], [`FxRate`], [`RationalRate`],
//!   [`RoundingMode`], [`RoundingPolicy`] (no `Default`), checked `i128` helpers
//!   ([`mul_ratio_i128`], [`convert_fx_i128`]), [`QtyScaled11`], [`QtyMicro`], [`BusinessDate`],
//!   and [`DateRange`]
//! - Exact Hamilton largest-remainder [`MoneyAllocation`] and cumulative target planner
//! - Deterministic Unicode NFC + case-fold [`search_norm`] for Dual-DB search parity
//! - 4-echelon Zero-PII [`Redacted<T>`] wrapper and PII schema metadata hooks
//! - RFC 8785 JCS canonicalization (`serde_json_canonicalizer =0.4.1`) + lexical JSON scanner
//! - RFC 9457 [`ProblemDetails`] with [`PLATFORM_PROBLEM_CODES`] (`urn:axioma:problem:*`) and
//!   extensible product catalog registration
//! - [`TenantCtx`], [`ActorKind`], [`UnitOfWork`], [`RingBuffer`]

#![forbid(unsafe_code)]
#![deny(clippy::float_arithmetic)]

pub mod action_contract;
pub mod context;
pub mod domain;
pub mod drilldown_codec;
pub mod event;
pub mod fencing;
pub mod jcs;
pub mod module;
pub mod money;
pub mod pagination;
pub mod problem;
pub mod redacted;
pub mod search;
pub mod ui_ext;
pub mod ulid;
pub mod wire_contract;

pub use action_contract::{
    ActionAttemptBinding, ActionCompatibilityDecision, ActionCompatibilityMode, ActionOutcomeKind,
    evaluate_client_core_compatibility,
};
pub use context::{ActorKind, RingBuffer, RingBufferResume, TenantCtx, UnitOfWork};
pub use drilldown_codec::{ct_eq, encode_signed_uri, hmac_sha256, verify_signed_uri};
pub use domain::money_allocation::{
    AllocationError, MoneyAllocation, PlannedTargetDelta, TargetBucket,
};
pub use event::{EventEnvelope, EventKind, EventMetadata, TypedEventEnvelope};
pub use fencing::{
    EpochPair, FencingToken, IdempotencyDecision, LeaseRecord, LeaseState, OutcomeState,
    RetryClass, RetryPolicy,
};
pub use jcs::{
    IJSON_MAX_SAFE_INT, IJSON_MIN_SAFE_INT, JcsError, LexicalJsonError, canonicalize_jcs_bytes,
    canonicalize_jcs_string, canonicalize_jcs_value, jcs_sha256_hex, scan_json_strict,
};
pub use module::{
    FeatureFlagSpec, ModuleDependency, ModuleId, ModuleLifecycleState, ModuleManifest,
    ModuleSettingKind, ModuleSettingSpec, TrustTier,
};
pub use money::{
    BusinessDate, CurrencyCode, CurrencyScale, DateRange, FX_RATE_MAX_SCALED, FX_RATE_SCALE,
    FxRate, MAX_GL_MINOR, MAX_SAFE_MONEY_MINOR, Money, MoneyError, OrgTimeZone, QtyMicro,
    QtyScaled11, RationalRate, RoundingMode, RoundingPolicy, WireMoney, apply_rational_rate,
    apply_rational_rate_with_policy, convert_fx_i128, div_rounded, div_rounded_with_policy,
    mul_ratio_i128,
};
pub use pagination::{
    CursorToken, DEFAULT_PAGE_LIMIT, Envelope, EnvelopeMeta, MAX_CURSOR_LEN, MAX_PAGE_LIMIT,
    PageInfo, PageRequest, PageResponse, ScopedCursorPayload, SortDirection, SortField,
};
pub use problem::{
    PLATFORM_PROBLEM_CODES, ProblemCodeSpec, ProblemDetails, ProblemKind, ProblemViolation,
    lookup_platform_problem_spec, lookup_problem_spec, register_problem_catalog,
};
pub use redacted::{
    PiiFieldMeta, PiiMarked, PiiSensitivity, REDACTED_PLACEHOLDER, Redacted, serialize_redacted,
};
pub use search::search_norm;
pub use ui_ext::{
    AccessRequirement, MenuGroupDescriptor, ModuleEpochRecord, ModuleEpochStatus,
    NavigationItemDescriptor, NotificationTemplateDescriptor, PlacementScope, RouteDescriptor,
    SearchSourceDescriptor, UI_FORBIDDEN_BOUNDARY_KEYS, UiSlotContribution, UiSlotDeclaration,
    validate_slot_id, validate_ui_contribution_schema,
};
pub use ulid::{
    ActorId, CommandReceiptId, CustomRecordId, DecisionRefId, DeviceId, DocumentId, EventId,
    ExtensionId, LeaseId, OrgId, PartyId, PaymentId, PrefixedUlid, SECRET_TOKEN_BYTES, SecretToken,
    SecretTokenError, SessionId, StockId, TenantId, UlidError,
};
pub use wire_contract::{
    CONTEXT_WIRE_ALIASES, DecodeError, DecodedProblemEnvelope, ExtensionPolicy, FieldAlias,
    PROBLEM_WIRE_ALIASES, REGISTERED_PLATFORM_ALIAS_OWNERS, REGISTERED_PROBLEM_RESPONSE_EXTENSIONS,
    RESPONSE_META_WIRE_ALIASES, WIRE_CANONICAL_CASING, WIRE_CONTRACT_VERSION, WireContractVersion,
    decode_problem_envelope, decode_problem_response, decode_problem_response_with_policy,
    decode_versioned_object, decode_versioned_object_with_policy, resolve_problem_for_owner,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-core";
