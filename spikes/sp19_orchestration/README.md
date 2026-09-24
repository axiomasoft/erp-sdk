# SP-19 — bounded orchestration with durable idempotency

Verdict: PASS for the mock control-layer PoC (2026-09-24). Fourteen tests prove
retry after lost commit acknowledgement, restart/reopen, eight simultaneous
connections, atomic rollback, conflicting-key rejection, revocation, tenant/target
scope, confirmation binding, Tier 3 review, route parity, read DAG batching, L2 and
verifier termination. No product assistant API or existing package was changed.

Run from repository root: `bash spikes/sp19_orchestration/validate.sh`.
Dependencies are locked; Dart 3.13.4 / sqlite3 package 3.6.0 on Linux.
The standalone library exports Session, Call, FrozenPlan, CommandBus,
Router and Executor for these spikes only; it is not an SDK contract.

## Construction and trust boundary

Authenticated intent freezes exact write step IDs, ability, organization, target,
amount and dependencies before content. Session collections are immutable.
Executor derives autonomy tiers from trusted ability metadata/org settings;
a planner cannot supply identity, tier or confirmation. This mock PDP is an explicit
small policy table, not the production AXF evaluator. Money execution always denies.
A draft command inserts a draft effect; it cannot perform posting.

Reads run in concurrent ready waves; writes go solely through CommandBus.
SQLite BEGIN IMMEDIATE atomically stores effect, dedup receipt, audit and optional
Tier 3 review. The dedup key hashes org/user/correlation/step; payload fingerprint
prevents a changed command under the same key. Authorization is checked again
before replay. Correlation is separate from dedup and propagated into receipts/audit.
The lost-response test commits, throws, closes the bus and reopens the same file.
Eight isolates independently open the file and dispatch the same command: one
effect, seven replays. Fail-before-commit rolls back both effect and receipt.

Tier 2 requires trusted UI signoff bound to user/org/correlation/command/facts.
The mock caller supplies the current facts marker; production must load and hash
the domain facts transactionally. Tier 3 requires standing authorization and its
per-ability cap, with a review artifact stored in the transaction. No human
confirmation is inferred from planner text.

Verifier bounds rounds (8), calls (64), wall budget (2s), repeated steps and DAG
cycles/missing dependencies. Async timeout does not cancel a callback: read callbacks
have no mutation capability; writes are synchronous/transactional. Synchronous
SQLite work cannot be preempted by the Dart deadline. Uncertain write outcome stops
the turn; recovery uses the durable key rather than a new write identity.

L2 uses only the deterministic planner. Reads/drafts remain available; high-risk
commands produce a queued-reconfirm receipt and require fresh confirmation after
reconnect. The receipt is a mock queue intent, not a production persistent SyncQueue.
L1 is a mock route for control parity, not an implemented on-device model.

## Latency evidence

`artifacts/latency.json` includes raw sorted samples, environment, method and route
call counters. Each route/size uses 20 warmup turns and 200 measured turns, two
immediate mock planner calls, N concurrent read callbacks with a requested 1ms delay,
durable per-read audit, then one dependent SQLite draft transaction.
SQLite default rollback journal/synchronous settings are retained. Audit fsyncs
are part of latency; the benchmark does not pretend they are parallel SQL.

| Route | 1 read + write p95 | 4 reads + write p95 | 16 reads + write p95 |
|---|---:|---:|---:|
| cloud mock | 11.127 ms | 21.712 ms | 63.520 ms |
| local mock | 10.120 ms | 21.335 ms | 62.201 ms |
| deterministic | 9.856 ms | 21.123 ms | 61.710 ms |

No numeric turn-latency SLA is specified in P2.19. This is a measured baseline,
not acceptance of production responsiveness. Network/model inference, mobile
hardware, process kill/power loss, remote side effects, PostgreSQL, real MCP/PDP,
durable turn-level trace and full confirmation/review UX remain downstream.
The bus demonstrates transactionally coupled local effects only; it cannot make
an arbitrary remote non-idempotent tool exactly-once.

Sources: 09 §3–8/§10.2; 03 §7.1; 02 §2.4. No design-canon amendment required.
