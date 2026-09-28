# P5.2 independent security/schema review

Reviewer: /root/p52_review, read-only. Initial three findings repaired and
rechecked: plugin composite tenant references, overlapping plugin namespaces,
canonical SQLite symlink instance locks. Follow-up reviewed the PG application
profile (no core DDL), forced RLS, audit protection and transactional bootstrap.

Follow-up found a projected-schema regression: AddColumn was not replayed before
validating a later FK. The same regression failed on both engines (test11), then
passed after replaying AddColumn/CreateIndex and validating the resulting tables
(test12). Reviewer confirmed the final switch and 20 passing tests; no remaining
findings in the reviewed area. A subsequent separate-process SQLite lock test
adds focused connection evidence. Full repository review is not claimed.
