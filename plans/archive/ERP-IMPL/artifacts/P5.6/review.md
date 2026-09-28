# P5.6 self-review — D52 accepted

Reviewed boundaries: existing PDP source/delegation compiler → immutable exact AXF
residual → typed SQL WHERE; tenant binding on every relation; unique-key joins;
SQL value masking and protected-dimension authorization; obligations and version
leases across asynchronous work; immutable version pins and run replay; disposable
rollup authority/watermark checks and rebuild; currency and exact arithmetic.

Evidence: real PDP-vs-row corpus (720 cases), SQLite/PG independent fact oracle,
two restricted nonowner PG roles with forced RLS, same-contract drill/MCP bytes,
obligation exceptions/revocation, multi-hop relation ability union, version replay,
cache invalidation and compensating append/rebuild. Two intentional mutations:
removing PDP WHERE and removing SELECT masking. The latter exposed an output-only
test gap; the strengthened test inspects the executed SELECT's protected-column
access. Both mutations are now killed; all mutated source bytes restored.

Corrections found during review include preserving missing-attribute obligation
warnings (even when a different branch is false), masked-only aggregate cardinality,
SQL parameter removal for type-invalid comparisons, pin replay inputs, bypassing
cache during full rebuild, and applying default currency grouping before validation.

Host responsibilities are explicit: authenticate ActorContext; contribute reviewed
schema/model mappings and content; fulfill mandatory PEP obligations; give rollup a
transaction-consistent committed journal covering all contributing relations.
No raw SQL or identity/grant override is accepted from report request JSON.

Limits: many-to-one indexed joins (no cross-grain model arithmetic), cumulative
windows over observed buckets within the requested interval, host-defined fiscal
calendar, exact ratios with no implicit rounding/FX, SQLite SUM overflow rejects.
The benchmark reports the actual powersave governor, not reference-hardware SLA.
Raw SELECT scan is empty for SDK core outside data. The broad historical grep also
sees existing agentools_bridge, a separate integration outside workspace (D35).
