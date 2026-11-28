# SP-5 — Reversal linkage

Verdict (2026-09-24): **confirmed within the PoC scope**. `Reversal.of()`
creates a separate entry, links it to the original, swaps debit and credit,
and copies the original account-version, tax-calculation and analytic IDs.
Grouping both entries by version and dimensions produces zero contribution
for every key, including after a newer account version exists.

From the repository root, reproduce with:

```bash
dart pub get --directory=spikes/sp5_reversal --enforce-lockfile
dart analyze --fatal-infos spikes/sp5_reversal
dart test spikes/sp5_reversal
```

The property test uses `kiri_check` with seed `240925`, 200 generated entries
of 2–60 legs and positive integer minor-unit amounts. This proves the pure
reversal mapping; posting, period locks and append-only database enforcement
remain in IT-5. Canon: `plans/erp/01_Data_Model_and_Tax_Engine.md` §2.4/§9.
