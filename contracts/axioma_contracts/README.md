# axioma_contracts

Value types and adapter contracts shared by SDK modules and external plugins.
No dependency on core packages, Flutter or Drift. Runtime values need only `meta`;
pre-existing Decimal/Freezed dependencies remain available for future DTO work.

Import `package:axioma_contracts/axioma_contracts.dart`:
Money, CurrencyMismatchError, MoneyOverflowError, checkedToInt, RoundingMode,
Ulid, BusinessDate, DateRange, Quantity, UnitMismatchError, ObservabilitySink,
TelemetryContext, TelemetryEvent, TelemetrySignal and TelemetryLevel.

Money uses signed int64 minor units. Currency input normalization belongs to the
input boundary; cross-currency equality is false, arithmetic/order throws.
Ulid is strict ASCII Crockford, 26 uppercase symbols, with copied 16-byte values.
BusinessDate parsing validates YYYY-MM-DD; direct const construction is for valid
calendar components. DateRange is [from,to), with null representing infinity.
ObservabilitySink adapters extend the base; audit persistence is outside this port.

Supported backends: native and dart2wasm. dart2js financial arithmetic is forbidden.
The utils native/wasm conformance lane also checks the shared values.

Event contracts: CorrelationId (immutable ULID-backed 32-hex OTLP wire), EventType,
EventEnvelope, OrgId, ActorKind/Initiator and the EventBus facet with DeliveryMode,
EventHandler and Subscription. Production events are built by EnvelopeFactory.
Result has sealed Ok/Err branches and composition helpers; Result.err and
Result.failure are equivalent. Failure keeps all eight canonical categories.
ValidationFailure defaults to validation_failed and accepts explicit stable
codes for individual business refusals (D46), such as EVT_UNKNOWN_SUBSCRIPTION.
