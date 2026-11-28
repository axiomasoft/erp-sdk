# axioma_assistant

Inject-only LLMProvider and bounded planner/executor/verifier contracts. No live
LLM/ASR transport is included. `AssistantPlan` freezes the host-approved write
surface before retrieved content enters the separate data channel. Planner output
cannot expand that surface, choose tiers or grant rights. Each tool boundary uses
`HostMcpRegistry`; writes are serialized and core owns idempotency receipts.

The orchestration state exposes ETA, history, explicit denial/confirmation,
cancellation and timeout. An already dispatched effect requires receipt
reconciliation rather than blind retry. Offline operational effects return a
queued-reconfirmation state for the host; this is not a durable transport queue.
Reconnect must create a fresh bound proof. The ladder is cloud-enhanced,
local-only when a local planner is configured, then deterministic offline-limited.

Structured explanation binds template number slots to authoritative source
entries/traces, filters evidence by tenant/access and rejects ungrounded numeric
claims. Model output is presentation data, never a source of financial numbers.

Run `dart test` through the workspace's Flutter-matched Dart SDK.
