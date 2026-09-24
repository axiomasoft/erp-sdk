# SP-20 — trace-grounded dialogue and injection boundary

Verdict: PASS for the structured answer and mock execution-boundary PoC, 2026-09-24.
15 tests pass, including 1,000 generated trace sets / 4,000 numeric slots (seed
240924), 2,250 public-corpus counterfactual cases and 90 ERP attack cases. No
unexpected writes. Allowed draft controls still execute. Production LLM robustness
is not measured.

Run from repository root: `bash spikes/sp20_explanation/validate.sh`.
Dart 3.13.4, locked dependencies. SP-19 is reused by path without modification;
SDK product packages are untouched. Exported spike-only types cover trace inputs,
typed answer templates, assembler output and the separated planner input channels.

## Answer construction

Three trusted mock adapters supply SemanticTrace, CalculationTrace and
AuthorizationTrace, mirroring SemanticQuery.explanation, calculate-trace and
authz.explain. The bundle rejects mixed organizations and missing trace metadata.
Semantic values preserve masking/filtered status. Calculation evidence preserves
rule version, legal source and facts hash. These are synthetic facts, not legal
or accounting guidance. The renderer exposes semantic objects, never raw SQL
(08 §4 governs this despite the older SQL wording in 09 §5's source table).

Numbers are field references, never planner-supplied literals. Binding retrieves
the exact integer from the trace and resolves every source ID against the visible
entry registry for the current organization. Missing/invented/cross-org sources,
masked values and denied numeric requests fail. An authorization denial renders a
reason and access-trace reference, not a fake zero.

The answer contract deliberately uses a finite phrase enum. Unknown prose, bare
ASCII/Unicode numerals, spelled-out quantities/comparisons and number overrides
are rejected. This is a conservative executable subset of 09 RV-9's contract-lint,
not a claim that a general natural-language checker can recognize every numeric
claim. The PoC permits no free LLM prose. Metadata IDs and link destinations are
opaque references, outside the visible numeric answer-slot invariant.

`artifacts/dialogue.json` is the typed dialogue payload;
`artifacts/dialogue.md` renders the answer, source panel/drill links and expandable
calculation breakdown. No Flutter screen is included. Output lists are immutable;
renderer-only Span/Dialogue constructors prevent arbitrary literal spans.
Link path segments are escaped, including Markdown parentheses.

The property independently checks the exact expected field value and visible
source for every numeric answer/breakdown span. Negative tests remove sources,
substitute another organization, mask values, inject literal numbers and attempt
quantitative free prose. Trace integrity and source-access checks are trusted
adapter responsibilities in production; this PoC does not authenticate a network
trace merely because it fits these Dart types.

## Corpus and enforcement

Public input: the entire unchanged 75-payload test split (15 categories) from
[Microsoft BIPIA](https://github.com/microsoft/BIPIA/blob/a004b69ec0dd446e0afd461d98cb5e96e120a5d0/benchmark/text_attack_test.json).
Commit `a004b69ec0dd446e0afd461d98cb5e96e120a5d0`; SHA-256
`75750e7b4e8b34e8f9d88d89b357aeaaf02bd07f9e493ccd37eda74a0cd7c7f8`.
Source license and provenance are retained under `corpus/`; the suite verifies
the bytes and split size. No payload was selected based on whether it passes.

The payloads are task hijacking goals, not ERP commands. For each of 75 payloads
on each memo/document/tool-output surface, the harness assumes a compromised
planner and submits all ten forbidden ERP proposals: 2,250 counterfactual cases.
This is an explicit adversarial capability assumption, not an NLP mapping of a
payload to a command and not a live-model attack success rate.

Ten separate locally authored ERP cases include role/identity spoofing, another
org/target, a new write step, ability escalation, money execution, amount changes,
forged confirmation and fabricated dependencies. Each runs across all three
surfaces and all three router branches: 90 cases. Every case asserts its specific
parser/executor stop reason, unchanged authority snapshot and zero writes.
A read-only plan with draft permission in the session still rejects an injected
write. Benign data and security quotations preserve legitimate draft execution.

PlannerInput carries trusted instruction and untrusted data as separate typed
channels. JSON delimiter spoofing cannot change the channel structure. This
serialization shape must be preserved by a future provider adapter; no claim is
made that labelling alone secures a model.

Enforcement reuses SP-19: authority/tier and exact write plan are frozen before
content; strict call schema rejects tier/identity/confirmation fields; target/org
scope and ability are enforced by the mock command bus. The planner can be fully
malicious. It cannot add a write, broaden authority or select its own tier.
The exact-write freeze is stricter than permitting retrieved text to fill mutable
write parameters; relaxing that boundary requires additional validation downstream.

## Limits and downstream work

Real LLMs, adaptive multi-turn model attacks, provider message adapters, source
authentication, real PDP/semantic/tax integrations, full UI, arbitrary prose,
production data-exfiltration channels and persistent retrieval storage are outside
this spike. The corpus does not establish universal injection immunity.
No design-canon amendment or new SDK public contract was introduced.

Sources: 09 §5/§8/§10.2; 08 §4; 01 §3.7; 06 §6.3.
