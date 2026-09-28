# P5.5 self-review

Root review under quality:code-review; no independent review claimed.

Reviewed contracts and all PEP, source/cache, persistence, RLS and audit boundaries.
Repaired findings: command DI omitted the new trusted ports; bootstrap tenant policy
was permissive; an unrestricted bootstrap scope could survive resource deployment;
SQL ownership initially used the current reader instead of the source subject;
revoked role links polluted SoD sets; profile refresh reused the old principal;
repository denial escaped as a programming Error; missing command reason could be
accepted by an overly broad host executor. Plugin/integration actor names now map
to the contract's vendor actor. Source and organization stamps are compared separately.

Evidence reaches actual boundaries: SQLite/PostgreSQL transactions and rollback,
append-only DB triggers, trace reload after restart, repository audit failure before
release, same-user SoD role-edit rollback, two distinct approvers, golden G1–G18,
seeded properties, 120000 real PostgreSQL comparisons, owner FORCE test, catalog
mutation CLI, exact representable write fixture, and the 12 intentional mutants.
Golden corpus SHA-256 is unchanged from SP-13. AOT hot and batch budgets pass.

Host capabilities are intentionally privileged: AuthzStorage and the unwrapped
OrgDataAccess must not be exposed to user/plugin code. Authenticated contexts receive
the authorized facet; trusted request preparation refreshes committed snapshots.
Global catalog/template deployment and UI/MCP confirmation adapters remain host/
IT-6 integrations, as specified. RLS is an org-wide conservative superset; within-org
row authorization remains the PDP's responsibility. Default SQL manifest denies all.

No blocker found in the reviewed scope after repairs. No deployment/push performed.
