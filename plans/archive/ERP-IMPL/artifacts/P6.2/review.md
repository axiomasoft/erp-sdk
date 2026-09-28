# P6.2 — focused full self-review

Scope: D54/ADR-104; pure arithmetic, facts/replay, parameter/activity context,
append/read storage and tenant boundary. No delegated review was requested.

- Checked marginal/switch/split-base cumulative F and operation delta, including
  exact boundaries, negative operations, caps, zero emissions and perLine cursor.
- Checked that only rounding steps contribute totals; diagnostic steps preserve
  normative order, ten hash fields/nulls, legal source and version identities.
- Preserved fractional raw-ytd values and cumulative retro catch-up. Corrected
  same-tax multi-rule local accumulation; no mutation of input facts.
- Fixed the existing resolver loss of parameter denomination and selected
  activity-set versions. Ruleset rejects ambiguous scalar/schedule/formula shapes.
- Added complete versioned fact serialization and strict roundtrip; fixed the
  demonstrated income-share hash collision. Trace fixture hash cross-checked
  independently using Python hashlib + canonical JSON, not blessed from engine.
- Checked append transaction rollback, immutable rows, seq order, org filtering,
  foreign-document FK and denial of trusted storage on an authorized user facet.
  Save validates facts hash, org, currency and authoritative totals.
- Checked current product paths against initial dirty state: only tax, the narrow
  data integration and new ADR-104 enter the product commit. Foreign edits stay.

Validation logs are adjacent. Full tax tests cover SQLite/PostgreSQL historical
replay after supersede. Data's pre-existing temporal property suite is also run
because the data facade changed; its result is recorded in validation.json.

Remaining boundaries: production tax content and the full property/golden lane
remain P6.4/content delivery. P6.3 must implement exact raw accumulator storage
and projection/rebuild; the present int-only tax_payer_state is not claimed to
store fractional raw values. Compound-on-previous and empty-document semantics
are explicit in ADR-104. No push/release or consumer deployment.
