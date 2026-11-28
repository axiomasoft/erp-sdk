# SP-4 — Rounding Contract proof

Verdict (2026-09-24): **confirmed for the PoC scope**. Exact `Decimal` values in
minor units round to an integer `Money` using a rule's unit (`major`/`minor`),
tie mode (`halfUp`/`halfEven`) and aggregation scope (`perLine`/`perDocument`/
`perPayerPeriod`). The currency factor comes from the caller, not the rule.
No financial arithmetic uses `double`.

## Reproduce

From the repository root:

```bash
dart pub get --directory=spikes/sp4_rounding --enforce-lockfile
cd spikes/sp4_rounding
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed .
dart test --reporter expanded
```

The PoC is a standalone Dart package. Its lockfile pins `decimal 3.2.6`,
`kiri_check 1.3.1`, and the transitive dependencies used by the proof.

## Evidence

Eight tests pass on Dart 3.13.4. Fixed seeds `240924`–`240927` make the four
property tests repeatable. They cover signed inputs, both tie modes, both units,
currency factors `1`, `100`, `1000`, and illustrative nano rates. The shared
`[104, 104, 104]` minor-unit fixture at an illustrative 12% gives `36` when
rounded per line and `37` when rounded per document. For `unit=minor`, the
generated difference is at most the number of lines in minor units, as required
by `01 §9.2`. For `unit=major`, the same mathematical bound is in **major**
units: at most `n × minorPerMajor` minor units. A claim of `n` kopecks would
be false for major-unit rounding.

`apply(apply(raw).toDecimal()) == apply(raw)` holds across generated inputs.
The period path emits `apply(rawYtdPrev + raw) - emittedYtdPrev`: three values of
`10.4` emit `10, 11, 10`; after a retro insertion without emission, the next
output catches up. After every emission the emitted total equals the rounded
raw period total, even if the two prior accumulators disagree. Allocation uses
largest remainder and an index tie-break; generated allocations preserve the
exact minor-unit total. A temporary deliberately failing kiri_check property
shrunk to the minimum counterexample `11` for the false claim `value <= 10`
(seed `240924`); that probe was removed after the check.

This supplies the rounding mechanics and tests for T5. It does not implement a
tax-rule resolver, legal rates, persistence, or the full tax engine. The
per-payer accumulators remain explicit inputs; atomic persistence of their
updates belongs to T6. The PoC assumes each resulting Money fits signed 64-bit
minor-unit storage and rejects an overflowing rounded result.

References: `plans/erp/01_Data_Model_and_Tax_Engine.md` §3.3/§9.2,
`plans/ERP-IMPL/research/31-P6-tax-deep.md` §4, and the
[kiri_check 1.3.1 package](https://pub.dev/packages/kiri_check).
