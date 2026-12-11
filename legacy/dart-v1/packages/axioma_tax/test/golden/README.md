# Illustrative tax goldens

All amounts and rates are synthetic. These cases are **not tax content** and do
not establish legal rates, thresholds or deadlines. `legal_ref.kind` is
`illustrative`. Real legal goldens belong to signed content packages.

The checked-in totals below were calculated independently before `--bless`.
The utility rejects a different total and only fills per-tax amounts and trace
hashes. A hash change requires review of the ten normative trace fields; it is
never an automatic CI update.

| Case | Independent minor-unit calculation | Total |
| --- | --- | ---: |
| vat-old | 10000 × .18 | 1800 |
| vat-new | 10000 × .23 | 2300 |
| usn-switch | F(11000) − F(0) = 11000 × .08 | 880 |
| pit-five-brackets | 10000 × (.09+.14+.19+.24) + 5000 × .29 | 8050 |
| insurance-split | 100 × .27 + 200 × .11 (base before 9900) | 49 |
| usn-profit-minimum | max(100 × .13, 55) | 55 |
| usn-region | 10000 × .03; regional rule overrides country | 300 |
| patent-formula | 700 × 3 × 1.25 | 2625 |
| holiday | eligible first registration/activity/share ⇒ zero | 0 |
| npd-freeze | 10000 × .035; freeze metadata does not branch calculation | 350 |
| date-basis | shipment December: 1800; cash January at switch edge: 800 | 2600 |
| zero | 0 × .23, retaining explanatory trace | 0 |
| half-even | 50 × .23 = 11.5, ties to even | 12 |

From the package directory:

```bash
DIALECT=sqlite AXIOMA_GOLDEN_OUTPUT=golden-sqlite.json dart test test/golden
DIALECT=postgres AXIOMA_GOLDEN_OUTPUT=golden-postgres.json dart test test/golden
cmp golden-sqlite.json golden-postgres.json
python3 test/golden/negative_check.py
python3 test/property/verify_shrinking.py
```

The shared data fixture expects an isolated PostgreSQL service on port 55452,
user `axioma_test`, database `axioma_data_test`. The CI workflow supplies it.
`DIALECT` is an environment selector: `dart test` has no `--dart-define` option.

Explicit maintenance command: `dart run test/golden/bless.dart --bless`.
PT-14/PT-15 exercise the real data projection API against a minimal host journal;
repeat them against the finance Ledger/reversal adapter in IT-5.
