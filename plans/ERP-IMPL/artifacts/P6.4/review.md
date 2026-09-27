# P6.4 focused full self-review

Public calculation/storage APIs are reused unchanged. New library code is an
internal illustrative loader with no production export. The only dependency
addition is the planned kiri_check dev dependency; the resolved lock stays
unchanged (1.3.1 was already in the workspace).

- The coverage guard extracts the canonical §9.2 table and checks exactly one
  property registration per PT-1..PT-17. Domain generators use kiri integer,
  list, map/flatMap/combine composition and retain shrinking. CI pins seed
  640017 and 500 samples/cycles. Intentional probes demonstrate actual value
  shrink (88066 → 10, 87 attempts) and command removal (6 → 3).
- PT-1 mixes scalar, marginal and formula rules, multiple lines and parameters.
  PT-4 generates 1–6 brackets with independent nonnegative rates and tests exact
  Decimal continuity around every interior boundary. PT-5 separates the change
  of rate regime from the ordinary linear movement of tax with base.
- PT-8 checks per-line/document output, the declared one-minor-unit tolerance,
  calculate's cumulative scope, both rounding units/modes and idempotence.
  Existing P6.3 signed/cumulative property lanes are retained.
- Date tests cover calendar-year valid_to exclusivity and accrual/cash dates in
  one calculation. Resolver tests check insertion permutations, all three zone
  levels, semantic tie rejection including two independent pack candidates,
  and stale-before/fresh-after accumulator facts.
- PT-11 performs two overlapping real supersede transactions per command on
  SQLite/PG. Exactly one succeeds, the other must be a typed temporal error;
  fresh keys isolate cycles and arbitrary validity dates include retro starts.
- PT-12 is a real kiri Behavior with signed/raw contributions, retro years,
  reversals, duplicate positions and detached snapshots. Independent integer
  sums and raw scaled-integer sums check the incremental/rebuild result.
- PT-13 was strengthened during review: Behavior commands persist documents
  before writing retro content. A later supersede is followed by byte-for-byte
  stored-header/steps comparison, exact affected-ID diff and historical replay.
  Both dialects execute 500 sequences; the model controls command preconditions.
- PT-14/PT-15 use real axioma_data persisted projection/rebuild APIs on both
  dialects and an explicit minimal host journal. They do not claim to test a
  finance Ledger that does not yet exist; repeat against its adapter in IT-5.
- Thirteen golden totals were calculated independently (golden/README.md).
  Bless cannot alter totals. Both real databases hydrate temporal seed content;
  expected per-tax amounts and the ten-field trace hash must match. Canonical
  result artifacts are compared explicitly. Amount and hash corruption must
  fail the real golden assertion on BOTH dialects.
- Required check name golden:tax and unfiltered PR trigger are preserved; the
  former no-op is removed, no continue-on-error or permissive skip is added.
  The PG service matches the existing shared data fixture connection contract.
- Dev seed contains only synthetic content, explicit illustrative provenance,
  three schedules, parameter materialization, formula/holiday/regional rules,
  calendar and working week. Temporal writes use supersede(); non-temporal
  test fixture DML remains in the data package. All production lib imports and
  exports are scanned for a path to dev_seed.

Routine carrier adaptations: fill existing golden_tax.yaml rather than create
another workflow with the same required-check name; declare kiri_check in the
tax package; use DIALECT environment variables because dart test rejects the
item's --dart-define option. These preserve the requested behavior. No production
schema, engine implementation, external publishing or consumer change occurs.
