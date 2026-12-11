# ILLUSTRATIVE DEV SEED — не является налоговым контентом

Internal test/demo data; this directory is not exported by `axioma_tax.dart`.
Production imports are rejected by `test/property/verify_lanes.py` in the
blocking golden job. The loader requires an explicit test/demo profile and
rejects records without `legal_source.kind = illustrative` and fractional JSON
numbers. The caller supplies non-temporal reference insertion; temporal rows
always go through the existing `TemporalRepository.supersede()` implementation.

`illustrative.jsonl` contains country/region rules, VAT date versions and a retro
replacement, USN switch/profit/holiday examples, a five-bracket marginal PIT
schedule, split-base insurance, a patent formula, synthetic parameters and
activity selectors, a 365-day illustrative calendar and working week. Stable
symbol references bind to the actual generated version IDs on each database.
The `initial` and `retro` lanes let tests persist calculations before a content
change. No signature/TUF, production rates or regulatory package apply is
implemented here.
