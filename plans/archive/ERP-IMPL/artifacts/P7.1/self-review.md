# P7.1 self-review — 2026-09-27

Reviewed the final scoped product diff (3386587), API contracts and executable acceptance evidence. This is author self-review; no independent reviewer is claimed.

Atomicity: finance/tax/document/audit writes share the outer command transaction; rollback is exercised at seven write boundaries on SQLite and PostgreSQL. Notifications happen after commit. Fixed-org host storage rejects authorized user facets. Current PDP rights apply to retries and reversals; document state and amount attributes feed authorization.

Temporal correctness: org serialization precedes fresh facts and period checks. Append-only groups prove the complete committed prefix; corruption, gaps, stale facts and post-commit extension are rejected. Reversal preserves historical account/FX/classification versions and exact tax deltas. Account lifecycle and close/reopen concurrency have executable tests.

D58: immutable content selection is pinned before the write transaction; resolver and calculation run locally under the org lock with fresh facts. Acceptance tests update the rule and commit another entry between pin and lock, verifying old content plus current facts. Existing tax snapshot transaction contract is preserved.

RC parser boundary: malformed/duplicate paths, decoded duplicate JSON keys, code payloads, unknown fields, invalid versions/hashes/types/intervals/formulas and all declared budgets reject without writes. Trust verification, archive implementation and application remain P7.6 scope.

Actual Ledger PT-14/PT-15 run 500 generated cases per property on each dialect, full shrinking, seed 710017. Seven mandatory command receipts bind the final product HEAD; pre-final predicate allows closure. Supplemental full data regression used identical production bytes at the preceding commit and is explicitly distinguished in validation.json.

No unresolved material finding within P7.1 acceptance. Explicit limitations remain in the public contract and validation.json. Existing foreign workspace changes were preserved.
