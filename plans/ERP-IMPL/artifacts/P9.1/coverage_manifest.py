"""Bind the 64 historical specs to reviewed, currently adopted SDK surfaces."""
from pathlib import Path
import hashlib,json,re
root=Path(__file__).resolve().parents[4];out=Path(__file__).resolve().parent
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
# The current scope and assertions are explicit; terminal history is not a test.
mapping={
'P1.0':('Repo home; preserved imported Task history','plans/ACTIVE.md plans/ERP-IMPL/plan.md','task-verify','Repo paths verified; historical vault sync and original owner commands not re-attested.'),
'P1.1':('Private mono-repo skeleton','README.md .gitignore','workspace-green','Historical creation/commit not repeated.'),
'P1.2':('One compatible workspace, lint graph, version lanes','pubspec.yaml pubspec.lock versions.yaml analysis_options.yaml','workspace-green lint-tests','D78 owner-authorized generator/toolchain amendment; generation selects zero unused builders.'),
'P1.3':('16 core + 5 contracts; dependency/import boundaries','tools/dep_graph_check/bin/dep_graph_check.dart','workspace-green','Skeleton smoke tests do not prove later functionality; later items cover it.'),
'P1.4':('Agent entry and I1–I12 canon links','AGENTS.md CLAUDE.md plans/erp/01_Data_Model_and_Tax_Engine.md','task-verify','Reviewed entry instructions preserved, not rewritten.'),
'P1.5':('Blocking dialect jobs, native canary, honest external placeholders','.github/workflows/ci.yaml .github/workflows/golden_tax.yaml .github/workflows/compat.yaml .github/workflows/api_diff.yaml','actionlint workspace-green canary-negative-final','Local commands and workflow lint; no GitHub Actions remote run claimed. Publish/product jobs remain explicit TODO.'),
'P1.6':('Real native diagnostic and dependency graph','tools/axioma_lints/lib tools/axioma_lints/test tools/axioma_lints_fixtures/test/canary.dart','lint-tests canary-negative-final workspace-green','Autonomous analyzer 14.4 graph; no overrides; disabled-plugin copy fails unchanged canary guard.'),
'P1.7':('SemVer, precommit and version lanes','tools/hooks/pre-commit versions.yaml docs/dev/versioning.md','workspace-green task-verify','No release or external product compatibility acceptance.'),
'P1.8':('PR and branching review contracts','.github/PULL_REQUEST_TEMPLATE.md docs/dev/branching.md','task-verify','Repository artifacts reviewed; no server-side branch-protection mutation.'),
'P1.9':('ADR statuses and canonical schema/layer boundaries','docs/adr/ADR-019.md docs/adr/ADR-020.md docs/adr/ADR-022.md docs/adr/ADR-023.md','workspace-green task-verify','Historical ADR approvals retained; current graph independently checked.'),
'P1.10':('Evaluator placement, kill-switch/signing amendments, package count','docs/adr/ADR-025.md docs/adr/ADR-036.md docs/adr/ADR-034.md docs/adr/ADR-097.md packages/axioma_utils/lib/src/expr','workspace-green','Owner-authored canon/ADR edits preserved; external signing is not locally accepted.'),
'P1.11':('Example module and Flutter playground in real workspace','examples/example_plugin examples/playground_app','workspace-green api-diff','Module lifecycle and Flutter tests executed; example is not a deployed product.'),
'P3.1':('Frozen sync envelope, strict version/tenant/idempotency consumers','docs/contracts/sync-protocol.md packages/axioma_sync/lib/src/engine.dart packages/axioma_sync/test/unit','workspace-green','Local/durable SDK execution; real donor sync acceptance deferred.'),
'P3.2':('H10 thresholds, real dialects, volume/perf boundaries','docs/contracts/test-perf-strategy.md tools/perf/bin/run.dart','coverage-final reporting-perf-fixed','Per-package measured coverage is listed explicitly; synthetic benchmark is not production SLO.'),
'P3.3':('Application update/signing ports separated from content TUF','docs/contracts/app-autoupdate-signing.md','task-verify','Document contract only; installer/build signing remains host work.'),
'P4.1':('Checked int64/Decimal, six rounding modes, allocation, UTF-8 canonical JSON','packages/axioma_utils/lib/src/money packages/axioma_utils/lib/src/json/canonical_json.dart contracts/axioma_contracts/lib/src/values','workspace-green coverage-final backends','Native/Wasm exact parity; dart2js explicitly rejects monetary runtime.'),
'P4.2':('Priority EventBus, subscriber isolation, unload and correlation','packages/axioma_events/lib packages/axioma_events/test','workspace-green coverage-final','In-process event delivery; no cross-process delivery claim.'),
'P4.3':('Kernel FSM, real DI dispatch, PEP/retry/audit, scheduler/lease','packages/axioma_core/lib packages/axioma_core/test/unit','workspace-green coverage-final core-composition-green','Fixed concurrent idempotency and real DI cycle. Shared-store in-process serialization; durable cross-process atomicity is a host transaction boundary.'),
'P5.1':('Authoritative manifests, per-org activation, owned contributions/unload','packages/axioma_plugins/lib packages/axioma_plugins/test','workspace-green','Compiled v1 modules; Dart isolation is not an OS sandbox.'),
'P5.2':('SQL confinement, scoped repositories, WAL/instance lock and PG','packages/axioma_data/lib/src/db packages/axioma_data/lib/src/schema packages/axioma_data/lib/src/tenancy packages/axioma_data/test/unit','workspace-green','Local real SQLite/PG; product deployment adapters not accepted.'),
'P5.3':('Atomic supersede, half-open asOf, monotonic knowledge and overlap/lock guards','packages/axioma_data/lib/src/temporal packages/axioma_data/test/temporal','workspace-green','Both real dialects and seeded 500 trajectories; no historical PoC latency reused as a fresh result.'),
'P5.4':('Typed ext/settings, generated index and disposable projections','packages/axioma_data/lib/src/ext packages/axioma_data/lib/src/projections packages/axioma_data/test/ext packages/axioma_data/test/settings','workspace-green','Core runtime DDL remains forbidden; plugin-owned forward migrations are distinct.'),
'P5.5':('PDP totality, selective invalidation, query leases, tenant RLS and obligations','packages/axioma_authz/lib packages/axioma_authz/test packages/axioma_authz/policies','workspace-green core-coverage-final authz-control-plane critical-coverage-passing pdp-final-aot','RLS is conservative widening plus mandatory residual PDP per D51; 120000 real-PG comparisons, mutations and exact compiler gates are exercised.'),
'P5.6':('Human/MCP single SemanticQuery, mandatory authorization and safe rollups','packages/axioma_data/lib/src/reporting packages/axioma_data/test/reporting packages/axioma_mcp/lib/src/semantic_tools.dart','workspace-green reporting-perf-fixed','Synthetic SQLite 100k/1000 query baseline; production capacity not asserted. Benchmark now writes outside historical evidence.'),
'P6.1':('Validated formula/schedule/jurisdiction/activity rules; deterministic resolver','packages/axioma_tax/lib/src/domain/model packages/axioma_tax/lib/src/application/tax_rule_resolver.dart','workspace-green resolver-bench','Warm synthetic 5000-rule resolver; no production fiscal throughput claim.'),
'P6.2':('Pure calculation, incremental schedule fold, full facts/trace hashing','packages/axioma_tax/lib/src/domain/calculate.dart packages/axioma_tax/lib/src/domain/schedule_eval.dart packages/axioma_tax/test/unit','workspace-green golden-byte-parity','D54 snapshot/raw-ytd amendments take precedence over old blueprint sketches.'),
'P6.3':('Explicit rounding and payer-period replay/rebuild neutrality','packages/axioma_tax/lib/src/domain/rounding.dart packages/axioma_tax/lib/src/application/payer_state.dart packages/axioma_tax/test/property/payer_state_rebuild_test.dart','workspace-green','Fresh real storage and seeded stateful checks; old arbitrary code snippets are not public contract.'),
'P6.4':('All 17 canon properties, value/command shrinking and corrupt-golden rejection','packages/axioma_tax/test/property packages/axioma_tax/test/golden .github/workflows/golden_tax.yaml','workspace-green tax-lane-contract shrinking golden-byte-parity golden-negative','Illustrative dev seeds are isolated; no external verified SP-21 vectors claimed.'),
'P7.1':('Ledger posting/reversal/close/FX, PT14/PT15 and strict content parser','packages/axioma_finance/lib packages/axioma_finance/test packages/axioma_regcontent/lib/src/format','workspace-green late-tests-final critical-coverage-passing','Real Ledger properties; content fixtures synthetic, not production legal expertise.'),
'P7.2':('AXF/evaluator, persona composition, UI/MCP command bus and grounded assistant','packages/axioma_ui/lib packages/axioma_router/lib packages/axioma_mcp/lib packages/axioma_assistant/lib','workspace-green tokens','Flutter headless tests; live cloud LLM, accessibility/device UX and external product outcomes not claimed.'),
'P7.3':('Deployment/recovery/lifecycle contracts and actual SDK consumers','docs/contracts packages/axioma_core/lib/src/lifecycle packages/axioma_sync/lib','workspace-green pending-gates-final','Host install/upgrade, encryption key policy and operating measurements remain external.'),
'P7.4':('Durable sync, fiscal uncertain state, print isolation and bounded assistant','packages/axioma_sync/lib packages/axioma_fiscal/lib packages/axioma_receipt/lib packages/axioma_assistant/lib tool/it8_integration.dart','workspace-green it8-emulator fiscal-native-boundary-green critical-coverage-passing','Two stations on SQLite/PG use emulator: external AiResto and hardware acceptance remains pending by D64.'),
'P7.5':('Strict offline publisher acceptance and negative corpus','tool/regcloud_acceptance.dart packages/axioma_regcontent/test/publisher_acceptance','workspace-green pending-gates-final','D67 SDK-only. Pending receipt rejected for missing external milestones; does not verify receipt authenticity.'),
'P7.6':('Signed synthetic TUF apply/floors/rollback and atomic mode ETL','packages/axioma_regcontent/lib packages/axioma_data/lib/src/etl packages/axioma_data/test/etl tool/regcontent_acceptance.dart','workspace-green pending-gates-final','D68 SDK-only; external X5/expert/clean publisher/AiFina receipts pending. Production flag rejects retained SDK receipt.'),
'P7.7':('Consent/redaction/quota, support bundles, collectors and strict verifier','packages/axioma_data/lib/src/telemetry packages/axioma_utils/lib/src/obs tool/productionization','workspace-green pending-gates-final','D70: real local fault tests; no completed production 16h soak, restore, calibration or field acceptance claimed.'),
'P7.8':('CLI scaffold/build/tests, API gate, package determinism and developer lifecycle','contracts/axioma_cli contracts/axioma_dev_runtime contracts/axioma_dev_sdk contracts/axioma_module_api examples/example_plugin tool/platform_acceptance.dart','workspace-green api-diff pending-gates-final','D71 SDK-only; no network submit, marketplace moderation, billing or third vertical accepted.'),
'P8.1':('Toolchain freshness reconciled in the real current workspace','plans/ERP-IMPL/findings/RAG-P8-stack-recheck-2026-09-28.md plans/ERP-IMPL/decisions/D76-p81-current-compatibility-findings.md plans/ERP-IMPL/decisions/D78-p91-compatible-stable-toolchain.md','workspace-green api-extraction lint-tests','Primary registry captures and actual solver; old external research is not reissued. D78 explicitly addresses D39/D60 generator constraints.'),
'P8.2':('Money research deltas match checked arithmetic/canonical JSON','plans/ERP-IMPL/research/10-P4-money-deep.md packages/axioma_utils/lib/src/money','workspace-green backends','Original owner command unverified; no reconstructed provenance promoted.'),
'P8.3':('Temporal traps/SQL placeholders and concurrency match implemented repositories','plans/ERP-IMPL/research/22-P5-temporal-deep.md packages/axioma_data/lib/src/temporal','workspace-green','Original owner command unverified; D45–D55 amendments govern later implementation.'),
'P8.4':('PDP/RLS research deltas and fail-closed query enforcement','plans/ERP-IMPL/research/24-P5-authz-deep.md packages/axioma_authz/lib','workspace-green pdp-final-aot','Original owner command unverified; directed inclusions plus residual per D51, not exact RLS-only equivalence.'),
'P8.5':('Tax research, D54 full snapshot and exact rebuild/trace','plans/ERP-IMPL/research/31-P6-tax-deep.md packages/axioma_tax/lib/src/domain','workspace-green tax-lane-contract golden-byte-parity','Original owner command unverified; source research unchanged by this audit.'),
'P8.6':('Current Layout v2 reconcile, dependency/order/gate and OQ owners','plans/ERP-IMPL/roadmap.md plans/ERP-IMPL/open-questions.md plans/ERP-IMPL/plan.md','task-verify','Original owner command unverified. Five frozen D72 lint exceptions remain; historical terminal status is not owner input.'),
}
# SP results are assessed by their adopted current consumers, never re-labelled production.
sp=[
('mcp_dart Tier/schema transport','sp1_mcp_dart','packages/axioma_mcp','workspace-green'),
('Namespace/tenant confinement','sp2_namespace','packages/axioma_data','workspace-green'),
('Typed query compilation on both dialects','sp3_querybuilder','packages/axioma_data/lib/src/reporting','workspace-green'),
('VAT rounding/idempotent increment','sp4_rounding','packages/axioma_tax','workspace-green golden-byte-parity'),
('Version-granule reversal neutrality','sp5_reversal','packages/axioma_finance','workspace-green'),
('Event delivery/error isolation/unload','sp6_eventbus','packages/axioma_events','workspace-green coverage-final'),
('Long-lived org metadata scopes and actual root dispatch','sp7_riverpod_scope','packages/axioma_core','workspace-green core-composition-green'),
('Normalized LLM provider adapters and consent/transport limits','sp8_llm_provider','packages/axioma_assistant','workspace-green'),
('All native lint diagnostics and dependency matrix',None,'tools/axioma_lints','lint-tests canary-negative-final workspace-green'),
('Temporal atomicity/non-overlap/parity','sp10_temporal','packages/axioma_data/lib/src/temporal','workspace-green'),
('Warm tax resolver percentile','sp11_resolver_latency','packages/axioma_tax','resolver-bench workspace-green'),
('Generated tenant RLS and mutation/diff enforcement','sp12_rls','packages/axioma_authz','workspace-green'),
('PDP warm/AOT percentile and selective invalidation','sp13_pdp_latency','packages/axioma_authz','pdp-final-aot workspace-green'),
('Grid/density/dark/text-scale and volume model','sp14_grid','packages/axioma_ui','workspace-green'),
('Token codegen, mode/density and contrast invariants','sp15_tokens','packages/axioma_ui/theme/tokens','tokens workspace-green'),
('Locale-map fallback/search and generated indexes','sp16_i18n','packages/axioma_data','workspace-green'),
('Reusable reporting perf runner and guarded SQL','sp17_semantic_perf','tools/perf','reporting-perf-fixed workspace-green'),
('Human/MCP authorization predicate parity','sp18_pdp_inject','packages/axioma_data/lib/src/reporting','workspace-green'),
('Bounded orchestration, no duplicate write, degradation','sp19_orchestration','packages/axioma_assistant','workspace-green'),
('Trace-grounded numeric explanation and injection confinement','sp20_explanation','packages/axioma_assistant','workspace-green'),
('AXF whitelist/shared evaluator and fallback rendering','sp_ui_1_axf','packages/axioma_ui/lib/axf','workspace-green'),
('Bounded observability and command correlation','sp27_obs_sink','packages/axioma_utils/lib/src/obs','workspace-green coverage-final'),
]
for i,(claim,spike,consumer,checks) in enumerate(sp,1):
 limit='Adopted SDK code reviewed/tested independently. PoC reports/measurements retained as historical evidence, not re-executed or promoted to production.'
 if i==14: limit+=' Historical SP14 55.96fps caveat retained; no fresh device/frame benchmark.'
 if i==8: limit+=' No live cloud API/model availability claim.'
 mapping[f'P2.{i}']=(claim,consumer+((' spikes/'+spike+('/REPORT.md' if i in (12,13) else '/README.md')) if spike else ''),checks,limit)
entries=[]
for item in sorted(mapping,key=lambda s:tuple(map(int,s[1:].split('.')))):
 claim,paths,checks,limit=mapping[item]
 spec=root/f'plans/ERP-IMPL/phases/{item.split(".")[0]}/{item}.md'
 sources={}
 missing=[]
 for name in paths.split():
  p=root/name
  if p.is_file(): sources[name]=sha(p)
  elif p.is_dir():
   for f in p.rglob('*'):
    if f.is_file() and f.suffix in {'.dart','.md','.yaml','.json','.sql','.sh','.py'} and not any(v in {'.dart_tool','build','__pycache__'} for v in f.parts):sources[f.relative_to(root).as_posix()]=sha(f)
  else:missing.append(name)
 entries.append({'item_id':item,'spec':str(spec.relative_to(root)),'spec_sha256':sha(spec),'title':spec.read_text().splitlines()[0].strip('# '),'accepted_claim_reviewed':claim,'primary_paths':paths.split(),'primary_sha256':sources,'path_corrections_needed':missing,'current_checks':checks.split(),'assessment':'current-adopted-surface-reviewed','confidence':'medium' if item.startswith(('P2.','P8.')) or item in {'P1.0','P3.3'} else 'high','limitations':limit,'historical_execution':'not-reopened/not-reexecuted'})
assert len(entries)==64
(out/'coverage.json').write_text(json.dumps({'schema_version':'p91-coverage/v1','scope':'all 64 historical P1–P8 adopted claims on the current SDK; independent Sol audit','entries':entries},ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'count':len(entries),'missing_paths':{e['item_id']:e['path_corrections_needed'] for e in entries if e['path_corrections_needed']}}))
