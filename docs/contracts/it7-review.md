# IT7 review — 2026-09-27

Author self-review of `it7/1`. PASS означает однозначный документационный
контракт, не выполненный runtime тест. Независимость reviewer не утверждается.
Checked against required P7.3 reads and actual repository boundaries in
[it7-index](it7-index.md#existing-implementation-boundary). Accepted ADR не менялись,
новый sync wire format не вводился, противоречий requiring decision не найдено.

## H and P coverage

Each row checked for exactly one owner + normative section, version,
producer/consumer, state transitions, denial/recovery and acceptance scenario.

| ID | Result | Section evidence and reviewed behavior |
|:--|:--|:--|
| H1 | PASS | [H1](Axioma_Failure_Mode_Matrix.md#matrix): Healthy/degraded/recovering; 11 outage domains, permitted/denied/recovery/executor; combined outage acceptance |
| H2 | PASS | [H2](platform-internals.md#h2-versions): 8 independent lanes linked to versions.yaml; incompatible→deny→upgrade; no sdk inference |
| H3 | PASS | [H3](auth-user-lifecycle.md#device-trust): Device unknown→trusted→revoked distinct from human lifecycle/session/PDP; expiry/revocation/PIN lockout denial |
| H4 | PASS | [H4](AiResto_Installer_and_Upgrade_Runbook.md#upgrade-recovery): Linux/Windows preflight, signed update link, frozen writes, backup/rollback/checkpoint and restore-smoke |
| H5 | PASS | [H5](AiResto_Kitchen_Routing_and_KOT_Model.md#print-recovery): Item/order/course states, pinned routing revision, durable print jobs; timeout/manual recovery and marked reprint |
| H6 | PASS | [H6](AiResto_Fiscal_Recovery_Contract.md#reconciliation-before-retry): Single writer, durable intent, unknown→reconcile→confirmed/no-effect/manual; payment distinct |
| H7 | PASS | [H7](Axioma_Observability_and_Support_Bundle_Spec.md#signals): Audit/telemetry/health separate, correlation/read path, bounded export, configured sustained alerts/runbooks |
| H8 | PASS | [H8](Axioma_Observability_and_Support_Bundle_Spec.md#bundle): User initiated allow-list, manifest and two sanitizer passes, audit excluded; cancel/failure no upload |
| H9 | PASS | [H9](sync-protocol.md#6-it7-lifecycle): Owner/version/producer-consumer states added to original canonical wire contract; lost ack original key |
| H10 | PASS | [H10](test-perf-strategy.md#7-it7-lifecycle): Owner/version/evidence lifecycle; failed/stale unaccepted, real DB/HIL/soak distinction, retry owning checks |
| P1 | PASS | [P1](platform-internals.md#p1-command): Factory→trusted context→PDP obligations→idempotency→transaction; actual middleware referenced |
| P2 | PASS | [P2](platform-internals.md#p2-journal): Append committed vs external prepared; journal/Noop actual scope, EventBus not durable truth |
| P3 | PASS | [P3](platform-internals.md#p3-projection): Source prefix completeness, atomic state/watermark, version rebuild and no advance on failure |
| P4 | PASS | [P4](platform-internals.md#p4-station): Scoped revision/profile/driver/trust gate, no executing fiscal reroute; foreign profile deny |
| P5 | PASS | [P5](platform-internals.md#p5-discovery): Discovery→verified cache→stale; identity recheck on IP churn, no automatic trust |
| P6 | PASS | [P6](platform-internals.md#p6-degraded): Dynamic health separate from static capabilities; dismiss cannot unblock write; recovery owner H1 |
| P7 | PASS | [P7](retroactive-change.md#approval-and-correction): Impact/replay/draft/approve/open-period correction; closed period immutable, restart keys/revision checks |

## Required scenario walkthroughs

| Scenario | Owner | Permitted | Denied | Recovery / section evidence | Result |
|:--|:--|:--|:--|:--|:--|
| Expired POS session | product auth host | inspect pending intent, re-auth | handler before new auth/PDP; reuse expired confirmation | [POS PIN](auth-user-lifecycle.md#pos-pin-and-authorization): PIN/login → fresh rights/revision/key checks | PASS |
| Revoked device | product auth host | preserve queue in quarantine, admin inspect | write/sync apply/refresh from revoked binding | [Device trust](auth-user-lifecycle.md#device-trust): admin re-enroll/new credential, re-auth, reconcile queued intents | PASS |
| Network lost after fiscal commit | AiResto fiscal coordinator | read status/journal for saved receipt identity | blind fiscal resend/payment retry; print→payment | [H6](AiResto_Fiscal_Recovery_Contract.md#reconciliation-before-retry): found receipt→confirmed; no proof→manual recovery | PASS |
| Duplicate notification delivery | shell notification host | repeated ack for same ID, single inbox row | duplicate action execution or mutated same revision overwrite | [Delivery](notifications.md#delivery): stable dedup tuple, conflict payload, action fresh PDP; source intent catch-up | PASS |
| Failed restore | product installation operator | diagnostics and alternative verified backup | write unfreeze/cutover after failed integrity/smoke | [RB-RESTORE](AiResto_Installer_and_Upgrade_Runbook.md#rb-restore): preserve evidence, restore separate location, verify, otherwise frozen escalation | PASS |
| Changed tax knowledge in closed period | finance correction workflow host | pinned historical replay, current-knowledge comparison, corrective draft | rewrite original ledger/snapshot or reopen from content | [P7](retroactive-change.md#approval-and-correction): human approve then correction in open period, immutable original | PASS |
| Interrupted mode migration | product migration operator | resume same checkpoint/snapshot; inspect staged copy | dual writes/unverified cutover/stale rollback after target commits | [Cutover](mode-migration.md#cutover-lock-and-rollback): persistent fences, hashes, one writer; post-cutover delta reconcile | PASS |

## Supporting and security boundaries

PASS: notifications specifies all three contours, delivery/dedup/priority/mute,
offline queue and expired approval; H3 specifies all auth contours/user block/reset,
station trust vs human principal, no default admin/shared PIN, current authorization.
PASS: bootstrap requires country content before org; license A/B/C separate and
expiry differs from proven tamper. Plugin shell preserves AOT primitive policy,
manifest D47 owner boundary and no executable remote text.
PASS: temporal write only supersede, historical knowledge vs business valid date;
mode migration preserves frozen snapshots and excludes disposable telemetry.
PASS: regcontent TUF lane/root chaining/hash/floor/golden atomicity and publisher
key ceremony/production limits; AI tool injection cannot change principal.

| Abuse boundary | Denial/control evidence | Result |
|:--|:--|:--|
| Station credential used as human authority | [H3](auth-user-lifecycle.md#pos-pin-and-authorization), verified user + current PDP | PASS |
| Rogue discovered endpoint/IP reuse | [P5](platform-internals.md#p5-discovery), verification and H3 enrollment independent | PASS |
| Secret/PII in exception/path/third-party log | [H8](Axioma_Observability_and_Support_Bundle_Spec.md#bundle), allow-list-first on write/export, unknown event drop | PASS |
| Imported history or lost ack repeated as new write | [Migration](mode-migration.md#export-and-verification), [H9](sync-protocol.md#6-it7-lifecycle), frozen keys/no Ledger.post for history | PASS |
| Revocation not yet received offline | [H3](auth-user-lifecycle.md#device-trust), explicit local-authority knowledge limit, no fresh cloud claim | PASS |

No unresolved normative placeholders. Required host configuration is an
explicit denial gate, not an assumed default. SP-28/SP-23 thresholds and donor
runtime/HIL/key ceremony receipts stay with their stated owners; this review does
not grant production acceptance or claim legal compliance. H9/H10 have no competing
copies. Structural validation includes Markdown targets/anchors and 17 unique IDs.
