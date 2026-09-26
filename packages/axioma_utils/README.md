# axioma_utils

Foundational SDK utilities: exact Money arithmetic, identifiers, clocks, canonical
JSON, SHA-256, structured operational logging and an OTel-free observability facade.
Business rounding policy belongs to `axioma_tax`; persistence belongs to `axioma_data`.

## Public API

Import `package:axioma_utils/axioma_utils.dart`.

- Values re-exported from contracts: Money and its errors, RoundingMode, Ulid,
  BusinessDate, DateRange, Quantity and UnitMismatchError.
- MoneyDecimal/multiplyDecimal, MoneyAllocation/allocate/allocateEvenly,
  divRounded, checkedToInt, nanoScale, applyRateNano, rateNanoFromDecimal,
  rateFromNano. Every rounding operation requires an explicit mode.
- UlidGenerator, UuidV7UlidGenerator, FixedUlidGenerator; Clock, SystemClock,
  FixedClock. SystemClock is the only system-time boundary; inject Clock everywhere.
- CanonicalJson/CanonicalJsonError; sha256Hex, sha256Bytes, constantTimeEquals.
- AxiomaLogger, Observability, ObservabilitySpan, NoopObservabilitySink and
  contracts ObservabilitySink, TelemetryContext/Event/Signal/Level.

## Backend and precision contract

Supported: native Dart and dart2wasm, both with signed int64 minor units and rates.
**dart2js is forbidden for this layer**: its integer representation loses financial
precision above 2^53. `tool/check_backends.sh` runs the same 1000-case fixture on
native and wasm, compares exact output bytes, and confirms that its int64 program
is rejected by dart2js. CI runs this lane with Node 24.

Money is signed, currency equality is exact, and input boundaries must normalize
ISO 4217 codes. Mixed-currency arithmetic/order throws CurrencyMismatchError;
mathematical int64 overflow throws MoneyOverflowError with the exact BigInt value.
CanonicalJson accepts JSON primitives with integer numbers only, rejects unpaired
surrogates and typed arrays, and sorts keys by UTF-8 bytes (intentionally unlike JCS).

The ULID generator uses the prescribed D29 fallback: `uuid ^4.5.3` v7 bytes plus the
contracts Crockford codec. It orders IDs across milliseconds; strict ordering inside
one millisecond is not promised. FixedUlidGenerator supplies deterministic IDs in tests.

## Observability

SP-27 is closed; the facade follows its code/field allow-lists and Zone propagation.
Seed each request with `Observability.runWithContext(TelemetryContext(...), action)`.
Approved operational codes and fixed scalar fields are filtered before the sink;
free-form messages, exception stacks, documents, PII and financial amounts are not
telemetry inputs. Collection without a seeded context drops events. Sink failures
are contained; durable audit is a separate contract. This package supplies no store
or exporter. Span durations use injected Clock and retain their original context.

## Checks (from workspace root)

```sh
dart run melos exec --scope=axioma_utils --scope=axioma_contracts -- dart test
bash packages/axioma_utils/tool/check_backends.sh
bash packages/axioma_utils/tool/check_coverage.sh
```

Property tests use `package:test` with fixed Random seeds (the explicitly permitted
research/10 fallback), with 2000 cases per A/M group and 1000 chronological ULIDs.
Native property tests are included in the CI backend lane and existing property lane.
