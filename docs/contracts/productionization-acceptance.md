# IT-11 — SDK tooling and deferred productionization acceptance

Version: `productionization-evidence/v1`. Owner: product test-host operator;
consumer: SDK offline checker and independent donor reviewer. D70 limits the
current P7.7 result to SDK development/tests. External acceptance is unaccepted.
Normative requirements remain [12 §5–9](../../plans/erp/12_Observability_SLO.md),
[v2 §13](../../plans/erp/legacy/axioma-plan-v2.md),
[H7/H8](Axioma_Observability_and_Support_Bundle_Spec.md).

## SDK support boundary

`TelemetryRingBuffer.supportBundle(from, until, appVersion, selectedCodes?)`
keeps the existing JSON/gzip envelope. The additive manifest binds the canonical
`events` array to `obs_event.json` length/SHA-256/count; it includes reviewed code
selection, redaction policy, omitted rows and cumulative drops. `supportArchive`
returns standard tar.gz containing exactly `manifest.json` and `obs_event.json`.
The manifest is a descriptor, not a self-authenticating signature. Both exports
require active consent and UTC window; unknown/empty selections are rejected.
Store failure rejects export instead of marking an empty bundle successful.
`export()` remains best effort for existing sink consumers. Disabling collection
suspends it immediately and purges the disposable queue/database.

The host owns current user initiation, PDP/tenant capability, OS DO_NOT_TRACK,
consent settings and protected file creation. The SDK never uploads or accepts a
caller-selected table/path/config payload. Only dedicated tenant-scoped obs rows
are read. Schema/finite scalar types are checked at write and again at export;
unknown library/free-text events are dropped. No audit/backup/business documents,
amounts, exception messages, secrets, raw paths or arbitrary metadata enter the
bundle. Event-code/field vocabulary is a reviewed trusted-host schema. Standalone
persistent storage requires actual SQLCipher; no plaintext fallback is added.

SDK tests inject an exclusive database lock, tampered library rows, corpus
canaries and a throwing sink. Logical encoded payload/count quotas remain the
existing limits; SQLite page/filesystem overhead is additional, so product hosts
must enforce their disk reserve/quota policy. Tests of logical quota/recovery
are not physical device/storage SLO evidence. Correlation remains the link to
durable audit; lost telemetry never proves absence of fiscal/security events.

## Evidence manifest and references

`dart run tool/productionization/check.dart --manifest evidence.json` is offline.
Exit 0 means structural consistency; exit 1 means pending/invalid/failed evidence;
exit 64 means CLI usage error. It never executes donor commands or updates donor
status. CLI errors suppress untrusted paths/messages/logs. Manifest fields are
exactly `schema_version`, `status`, `builds`, `milestones`. Status must be `PASS`.
`builds` must have both `airesto` and `aifina`; each has `commit` (40 lowercase hex),
`artifact`, `environment`, `donor_acceptance`. Artifact refs everywhere are exactly
`{path, sha256}` relative to the manifest directory, canonical local paths without
traversal/absolute paths, symlink-fenced to that directory. SHA-256 binds exact
bytes; manifest ≤1 MiB, each evidence file ≤32 MiB. Large product artifacts use a
reviewed build descriptor in this evidence directory, not an unbounded binary.

Donor receipt has `schema_version=productionization-donor/v1`, `product`,
`status=PASS`, `synthetic=false`, `build_commit`, `build_sha256`,
`environment_sha256`, `review` (hash-bound artifact). Reviewer records originating
repo/plan/item, build artifact source, test command/environment, producer/consumer,
authority and limitations. AiResto donor includes P7.4 M2.5/hardware; AiFina donor
includes P7.6 product gates. Authenticity, actual hardware use and completeness
of subject matter require review of donor provenance. Hashes and booleans alone
cannot prove that a receipt describes a real run; conformance tests deliberately
construct fixtures and establish parser behavior only.

`milestones` has exactly R1–R5/F1–F5/SP-28/SP-29. Each row has `status=PASS`,
`product`, `evidence_class`, `synthetic=false`, `receipt`. R cases require airesto,
F cases aifina. R2/R4/R5 require `hardware`, others `field`; emulator/local/synthetic
classes cannot be promoted. SP receipts name their tested product/environment;
reviewer must establish applicable cross-product coverage before final acceptance.
A measurement receipt has `schema_version=productionization-measurement/v1`,
`milestone`, `build_commit`, `build_sha256`, `environment_sha256`, `assertions`,
`measurements`, `raw_logs` (nonempty hash-bound references). Assertions must be
exactly the case vocabulary in `check.dart`, all true; unknown/missing fields fail.

| Case | Required assertions / measurement |
|:--|:--|
| R1 | IP policy, VLAN, partition recovery, single authority |
| R2 | durable queue, retries without duplicates, diagnostics, POS nonblocking |
| R3 | bump, serve, fire, hold, expeditor |
| R4 | printer heat/load, offline recovery, no data loss; completed 16h soak |
| R5 | ping, self-test, queue inspect, printer remap |
| F1 | first admin/org/storage/backup, actual restore parity |
| F2 | allowed and denied activation, offline policy |
| F3 | OCR → review → post → archive; no duplicate post |
| F4 | close/lock/reversal and denied write to a closed period |
| F5 | cloud→box, tenant isolation, history parity, tax replay |
| SP-28 | fault/recovery, durable audit source, warm baseline, SLI/restore |
| SP-29 | write/export passes, library corpus, consent, audit exclusion |

R4 measurements: `started_at`, `finished_at` (UTC Z), `elapsed_ms` (monotonic),
`samples`, `max_gap_ms`. Both durations ≥57,600,000 ms; wall/monotonic difference
≤60,000 ms, gaps ≤60,000 ms and enough samples to cover elapsed duration. Missing
finish or a two-minute smoke fails. These are collection integrity limits, not
new operational SLO targets. Interrupted runs remain incomplete; do not concatenate
separate short runs into a completed continuous soak.

F1 restore measurements: `backup_at`, `last_committed_at`, `fault_at`,
`restore_started_at`, `restore_finished_at` (UTC Z), `source_rows`, `restored_rows`,
`source_sha256`, `restored_sha256`, `rpo_ms`, `rto_ms`. Times are ordered;
RPO = last-committed minus backup timestamp; RTO = verified finish minus restore
start. Nonempty canonical source/restored rows and hashes must match. This is a
quiescent full-parity drill; product streaming/incremental backup acceptance must
add actual committed/restored frontier review, and cannot infer its RPO from a
quiescent fixture.

SP-28 measurements: `restore` and `paths` for fiscal/sync/pdp/tax/content/print_kds/
command/app_db/license/ai. Each path has value/unit, threshold, calibration_owner,
decision, window_ms, headroom, runbook. Unknown thresholds have null threshold/
decision/window/headroom/runbook and calibration_owner SP-28. Numeric limits need
hash-bound owner decision/runbook, positive sustained window/headroom and measured
value ≤ limit. Units: ms/count/ratio/days/bytes; values finite/nonnegative. SDK
installs no alert or number. Availability/error-budget/burn-rate calibration and
actual runbook response remain product SP-28 work; spike p99 is not an alert target.

SP-29 measurements: nonzero `corpus_cases` and zero `write_leaks`, `export_leaks`,
`unknown_events_kept`, `audit_entries`, `consent_denied_exports`. Reviewer checks
real/library corpus coverage, persisted store and final exported archive. Local
synthetic corpus tests exercise both passes; they do not close field SP-29.

## Repeatable collectors

`dart run tool/productionization/harness.dart --config local-config.json` runs
explicit host-supplied test probes as argv, without a shell. This command itself
is not authorization to act on production/hardware/external environments. The
caller must already own authorization for the configured commands. SDK tests use
local functions and temporary files only. Test-host adapters own workload, fault
injection, printer monitoring, device state, canonical snapshot reads and fences.

Soak config: mode `soak`, command argv, log path, duration_seconds, interval_ms
(1–60,000). Default production duration is selected by the host as 57,600 seconds;
short durations intentionally remain smoke. Probe returns exactly boolean
healthy/printer_heat_load/offline_recovered/no_data_loss. Any malformed/unhealthy
sample fails. Structured UTC/Stopwatch records are flushed to `.partial`; success
renames the log, existing files are preserved. Neither short nor 16h collection
sets field acceptance automatically; reviewed product/hardware pins are required.
Do not put raw output/secrets in probes: stderr is drained/discarded, stdout ≤64KiB,
probe timeout 30s, schema controls the persisted observations.

Restore config: mode `restore`, commands map with backup/fault/restore/verify
argv. Backup/verify return exactly rows>0, canonical sha256 and writers_fenced=true;
fault/restore return completed=true. The host must keep the same actual writer
fence over the entire drill and release it safely even if a step fails. Collector
checks snapshot parity and records real invocation/verification times. RPO 0 is
valid only for this fenced quiescent snapshot. The collector has no product backup
implementation and never silently exports telemetry into a migration bundle.

## Deferred external gates

All R/F/SP-28/SP-29 product/field/hardware gates are unaccepted in
[the pending manifest](../../plans/archive/ERP-IMPL/artifacts/P7.7/evidence.json).
Completed pinned AiResto/AiFina builds, real 16h heat/load/offline soak, real restore,
measured SLO/RPO/RTO owner decisions and reviewed redaction evidence are absent.
D16/D64/D68/OQ-3 persist. SDK GREEN does not satisfy external prerequisites for P7.8,
product readiness, release, promotion, rollout or upload. Before later execution,
refresh ordinary plan admission for the changed D70 fingerprint; do not reuse the
historical whole-plan GREEN. Re-run field evidence for relevant build/environment
changes; synthetic fixtures never replace it.
