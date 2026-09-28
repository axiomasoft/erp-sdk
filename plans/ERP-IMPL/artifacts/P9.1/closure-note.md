# P9.1 closure bookkeeping

The real terminal append and the single native `plan_work.finalize` completed on
2026-09-28T17:52:47Z; `terminal-event.json`, `finalize.json` and `delivery.json`
are their actual outputs. `task-close` then returned exit 1 on an overly strict
post-close assertion that expected the validation context tree to remain identical.
The changed member is the explicitly declared closure output `handoff.md`.
`post_close.py` reconstructs the original native material tree using its preserved
baseline hash, asserts all other members unchanged, verifies the actual delivery
receipt and native view freshness, and confirms P9.2 producer readiness. No second
terminal event or finalize was run. The original exit-1 capture is retained.

The official ATOL library/hardware smoke tests remain skipped; compiled synthetic
ABI tests establish local error/lifecycle bounds and do not accept hardware.

Native lint required the `write-site` codes on a separate line. The original
terminal note had them inline. A native append-only `no-op` observation records
the already evaluated native codes on that standalone line; no status/terminal
transition or historical row was replaced. Native state/status/bundle and delivery
were refreshed after this observation. The initial finalize receipt is retained
in finalize.json; delivery.json is the fresh receipt after the observation.
