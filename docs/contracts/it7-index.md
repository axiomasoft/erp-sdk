# IT7 contract coverage index

Contract set version: `it7/1` (2026-09-27). Каждый H/P имеет ровно одного
accountable owner и один normative source/section. Owner — роль исполнения,
не назначение человека или утверждение готового сервиса. Recovery executor в
H1 не создаёт второго владельца H1. Общие design sources остаются frozen canon;
контракты уточняют исполнение, не меняют accepted ADR или wire format.
Контрактная готовность IT-6/IT-8 не означает production/runtime acceptance.

## Coverage

| ID | Accountable owner | Normative source / section | Version | Producer → consumer |
|:--|:--|:--|:--|:--|
| H1 | product runtime coordinator | [Axioma_Failure_Mode_Matrix.md §Matrix](Axioma_Failure_Mode_Matrix.md#matrix) | `it7-failure/1` | health probes → shell/operator |
| H2 | SDK compatibility registry maintainer | [platform-internals.md §H2 versions](platform-internals.md#h2-versions) | `it7-platform/1` | versions registry → compatibility gates |
| H3 | product auth host | [auth-user-lifecycle.md §Device trust](auth-user-lifecycle.md#device-trust) | `it7-auth/1` | identity/trust authority → shell/PEP/POS |
| H4 | product installation operator | [AiResto_Installer_and_Upgrade_Runbook.md §Upgrade recovery](AiResto_Installer_and_Upgrade_Runbook.md#upgrade-recovery) | `it7-installer/1` | signed bundle → local runtime |
| H5 | AiResto kitchen dispatcher | [AiResto_Kitchen_Routing_and_KOT_Model.md §Routing and state](AiResto_Kitchen_Routing_and_KOT_Model.md#routing-and-state) | `it7-kitchen/1` | order journal → KDS/print |
| H6 | AiResto fiscal coordinator | [AiResto_Fiscal_Recovery_Contract.md §Reconciliation before retry](AiResto_Fiscal_Recovery_Contract.md#reconciliation-before-retry) | `it7-fiscal/1` | intent/driver → cashier/reconciliation |
| H7 | product observability coordinator | [Axioma_Observability_and_Support_Bundle_Spec.md §Signals](Axioma_Observability_and_Support_Bundle_Spec.md#signals) | `it7-observability/1` | instrumentation → health/sinks |
| H8 | product support exporter | [Axioma_Observability_and_Support_Bundle_Spec.md §Bundle](Axioma_Observability_and_Support_Bundle_Spec.md#bundle) | `it7-observability/1` | sanitized obs store → user/support |
| H9 | axioma_sync protocol maintainer | [sync-protocol.md §6. IT7 lifecycle](sync-protocol.md#6-it7-lifecycle) | `syncProtocolVersion=1; it7-sync/1` | local outbox → receiver/inbox |
| H10 | SDK validation maintainer | [test-perf-strategy.md §7. IT7 lifecycle](test-perf-strategy.md#7-it7-lifecycle) | `it7-test-strategy/1` | package/product implementer → CI/release reviewer |
| P1 | axioma_core command host | [platform-internals.md §P1 command](platform-internals.md#p1-command) | `it7-platform/1` | UI/API/AI → handlers |
| P2 | owning-domain journal adapter | [platform-internals.md §P2 journal](platform-internals.md#p2-journal) | `it7-platform/1` | critical mutation → replay/reconciliation |
| P3 | axioma_data projection host | [platform-internals.md §P3 projection](platform-internals.md#p3-projection) | `it7-platform/1` | ProjectionSource → reducers/read layer |
| P4 | AiResto station profile host | [platform-internals.md §P4 station](platform-internals.md#p4-station) | `it7-platform/1` | station configuration → hardware/routing |
| P5 | venue discovery coordinator | [platform-internals.md §P5 discovery](platform-internals.md#p5-discovery) | `it7-platform/1` | LAN probe → profile/operator |
| P6 | product shell runtime coordinator | [platform-internals.md §P6 degraded](platform-internals.md#p6-degraded) | `it7-platform/1` | health → banner/actions |
| P7 | finance correction workflow host | [retroactive-change.md §Approval and correction](retroactive-change.md#approval-and-correction) | `it7-retroactive/1` | superseding rules → accountant/Ledger |

Все строки содержат state transitions, denial/recovery и acceptance scenario в
owning source; ручная проверка — [it7-review.md](it7-review.md).
H9 остаётся только sync-protocol.md, H10 только test-perf-strategy.md;
legacy «Axioma_Sync_Protocol_and_Versioning» означает [H9](sync-protocol.md),
новой конкурирующей копии нет. H4 channel/signature sub-contract —
[app-autoupdate-signing.md](app-autoupdate-signing.md), ownership H4 не меняется.

## Supporting contracts

| Contract | Sole owner | Normative source |
|:--|:--|:--|
| Notifications | shell notification host | [Delivery/priority/recovery](notifications.md#delivery) |
| Human/POS lifecycle (H3) | product auth host | [Human lifecycle](auth-user-lifecycle.md#human-lifecycle) |
| Temporal write/read | axioma_data temporal repository maintainer | [Supersede and read](temporal-repository.md#supersede-and-read) |
| Mode migration | product migration operator | [Cutover lock and rollback](mode-migration.md#cutover-lock-and-rollback) |
| RegContent operations | product regcontent coordinator | [Operations and recovery](regcontent-ops.md#operations-and-recovery) |
| Local network | venue network operator | [Topology and boundaries](AiResto_Local_Network_Contract.md#topology-and-boundaries) |
| On-prem bootstrap/license | AiFina installation host | [Bootstrap](AiFina_OnPrem_Bootstrap_and_License_Model.md#bootstrap) |
| Plugin shell/SDUI | AiFina plugin host | [Activation and denial](AiFina_Plugin_Shell_and_Server_Driven_UI_Policy.md#activation-and-denial) |
| AI tools | trusted AI tool host | [Execution boundary](Axioma_AI_Tool_Guardrails.md#execution-boundary) |

## Existing implementation boundary

Observed repository paths (read 2026-09-27):

- [CommandBusImpl](../../packages/axioma_core/lib/src/commands/command_bus_impl.dart)
  invokes registered handlers through the configured middleware chain;
  [AuthzMiddleware](../../packages/axioma_core/lib/src/commands/middleware/authz_middleware.dart)
  rejects missing resolver/recorder and unmet obligations.
- [SessionImpl](../../packages/axioma_core/lib/src/security/session_impl.dart)
  is an immutable authenticated flag/initiator/org/locale value; it does not
  implement JWT verification, PIN issuance, revocation or device enrollment.
- [EventJournal](../../packages/axioma_events/lib/src/journal/event_journal.dart)
  is an append port with a Noop implementation; it is not all durable journals.
- [TemporalRepository](../../packages/axioma_data/lib/src/temporal/temporal_repository.dart)
  exposes supersede/asOf; [ProjectionBuilder](../../packages/axioma_data/lib/src/projections/projection_builder.dart)
  exposes ensureReady/rebuild/invalidate. Complete-prefix proof belongs to source.
- [Finance implementation contract](finance-ledger.md) records P7.1 Ledger and
  RC1–RC3 scope. Full content ZIP/TUF/apply is P7.6.

Notifications dispatcher, product auth provider, hardware/discovery/installer,
mode migration and human correction UX are specified targets. This document
makes no implementation claim for them. External receipts follow P7 dossier:
repo/plan/item, build/commit, contract hash, command/environment, result/raw
artifacts, authority/review evidence and limitations. Real HIL, restores, publisher
keys/content and donor acceptance cannot be replaced by this documentation review.
