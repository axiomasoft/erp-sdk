# SP-27 — ObservabilitySink + correlation ID PoC

Verdict: an OTel-free `ObservabilitySink` can collect structured events into a per-signal bounded ring. Debug entries drop when full; higher-priority entries evict debug first, then the oldest entry. A code allow-list and field allow-list sanitize on record and export. This store is disposable and never holds durable audit records. Sink failure does not change command execution.

`EnvelopeFactory` mints a 128-bit ULID-backed root at initiation. A child inherits the root and names its parent command as cause. The bus rejects invalid correlation IDs before dispatch and seeds the Zone; the same ID reaches telemetry. `traceHex` produces the 32-hex OTLP trace ID.

Local Dart 3.13.4 benchmark, one JIT run of 100,000 log appends with a 1,024-event quota: 332,897 µs total, 3.33 µs mean, 1,024 retained, 98,976 evicted. This measures the in-memory adapter only; no disk, network, concurrency or mobile hardware. Run `dart run bin/bench.dart` for a new local sample.

## UV-8 recheck — 2026-09-24

- OpenTelemetry's [language list](https://opentelemetry.io/docs/languages/) does not list Dart. The [Dartastic donation proposal](https://github.com/open-telemetry/community/issues/2718) remains open. Inference: there is still no officially governed Dart SDK.
- [Dartastic 0.11.0](https://pub.dev/packages/dartastic_opentelemetry) now documents a Logs API and OTLP exporters; the old R9 claim that Dartastic has only upcoming logs is stale. This improves its candidacy for an optional exporter, but does not require a core dependency.
- [Workiva's repository](https://github.com/Workiva/opentelemetry-dart) still labels traces Beta, metrics Alpha, logs Unimplemented.

Decision for this PoC: keep the own adapter as the MVP default behind `ObservabilitySink`; an OTLP adapter can be added without changing the producer. No vendor was integrated or benchmarked. Production work still needs persistent crash-safe storage, background export, consent, encryption and fuller event schema; these are outside this item.

Validation: `dart pub get --directory=spikes/sp27_obs_sink --enforce-lockfile`, then in this directory `dart format --output=none --set-exit-if-changed lib test bin`, `dart analyze --fatal-infos .`, `dart test`, `dart run bin/bench.dart`.
