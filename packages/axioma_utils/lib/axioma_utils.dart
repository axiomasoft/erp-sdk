/// Foundational arithmetic, identifiers, clocks, canonical JSON and telemetry.
library;

export 'package:axioma_contracts/axioma_contracts.dart'
    show
        BusinessDate,
        CurrencyMismatchError,
        DateRange,
        Money,
        MoneyOverflowError,
        ObservabilitySink,
        Quantity,
        RoundingMode,
        TelemetryContext,
        TelemetryEvent,
        TelemetryLevel,
        TelemetrySignal,
        Ulid,
        UnitMismatchError,
        checkedToInt;

export 'src/crypto/hashing.dart'
    show constantTimeEquals, sha256Bytes, sha256Hex;
export 'src/expr/axf.dart';
export 'src/expr/ui_expression.dart' show AxfUiExpression;
export 'src/ids/testing.dart' show FixedUlidGenerator;
export 'src/ids/ulid_generator.dart' show UlidGenerator, UuidV7UlidGenerator;
export 'src/json/canonical_json.dart'
    show
        CanonicalJson,
        CanonicalJsonError,
        CanonicalJsonUtf8V1,
        JcsLoneSurrogateException,
        JcsUnsafeIntegerException;
export 'src/json/rfc8785_jcs.dart' show Rfc8785Jcs;
export 'src/logging/axioma_logger.dart' show AxiomaLogger;
export 'src/money/allocation.dart'
    show MoneyAllocation, allocateByRates, allocateKeyed;
export 'src/money/money_decimal.dart'
    show MoneyDecimal, divRounded, divRoundedBigInt, roundHalfAwayFromZero;
export 'src/money/rate_nano.dart'
    show applyRateNano, nanoScale, rateFromNano, rateNanoFromDecimal;
export 'src/obs/observability.dart'
    show NoopObservabilitySink, Observability, ObservabilitySpan;
export 'src/time/clock.dart' show Clock, SystemClock;
export 'src/time/testing.dart' show FixedClock;
