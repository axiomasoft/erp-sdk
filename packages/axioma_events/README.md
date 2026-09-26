# axioma_events

Process-local events, depending only on contracts and utils. Import the single
`axioma_events.dart` barrel for EnvelopeFactory, EventBusImpl, EventTypeRegistry,
EventTypeSpec, EventJournal/NoopEventJournal and RecordingEventBus.

Register concrete EventTypes once, then publish events built by EnvelopeFactory.
Seed initiation roots with `Observability.runWithContext(TelemetryContext(...))`;
factory calls and subscriber-created events inherit that Zone correlation.
Initiator comes from the authenticated entry point; time and IDs are injected.

Subscribers use exact names or a final-segment wildcard (`invoice.*`). Each
wildcard matches one nonempty dot segment. Sync handlers run inline, descending
priority, registration order on ties. Publish awaits sync completion; async
handlers run independently in microtasks. Every handler has an error boundary.
Subscriber failures log a stable code with the envelope's correlation, never
exception messages, stack traces or arbitrary owner data.

Cancel and unsubscribeAll disable future and queued delivery, including during
an active dispatch. Work already executing may finish. Registrations during a
publish apply to subsequent publications. Unknown event types fail closed.

The registry supplies webhook visibility, subscription validation and an
AsyncAPI 3 YAML channels fragment using the same JSON Schema. RecordingEventBus
records without delivery. The journal port has a no-op implementation; durable
persistence, command dispatch and generated documentation belong to later items.

Run `dart test` in this package; from the workspace run
`bash packages/axioma_events/tool/check_coverage.sh` (H10, ≥80% per package).
Canon: 02 §2.4.2, 12 §3.1–3.2, SP-6; accepted implementation deltas: D46.
