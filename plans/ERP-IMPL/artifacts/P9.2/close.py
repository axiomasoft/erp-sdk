"""Close the admitted P9.2 run with native Task contracts and terminal delivery."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
from task import (journal, plan_bundle, plan_continuity, plan_delivery, plan_evidence,
                  plan_item_state, plan_work, task_contract, terminal_policy)

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda name: json.loads((OUT / name).read_text())
write = lambda name, value: (OUT / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')

assert not (OUT / 'terminal-event.json').exists(), 'Already closed; no duplicate terminal'
verification = load('verification.json')
assert verification['exit_code'] == 0 and set(verification['predicates'].values()) == {'PASS'}
for name, original in verification['proof_sha256'].items():
    assert sha(ROOT / name) == original, name
route = load('route.json')
start = load('start-event.json')
contract = task_contract.build(PLAN, 'P9.2', actual_route=route, carrier='task:plan-run ERP-IMPL P9.2')
graph = plan_evidence.compile_graph(PLAN, 'P9.2', bundle=plan_bundle.model(PLAN, 'P9.2'),
                                    readiness=plan_bundle.producer_readiness(PLAN, 'P9.2'))
context = task_contract.current_validation_context(PLAN, 'P9.2')
when = datetime.fromisoformat(verification['checked_at']).strftime('%Y-%m-%dT%H:%M:%SZ')
receipts = [task_contract.build_validation_receipt(contract, e['evidence_ref'], exit_code=0,
              context=context, executed_at=when) for e in contract['done']['public_acceptance']]
evaluation = task_contract.evaluate(contract, evidence_graph=graph,
              validation_receipts=receipts, validation_context=context)
assert evaluation['pre_mutation'] == evaluation['pre_final'] == 'allow', evaluation
validation = {'schema_version': 'p92-primary-validation/v1', 'verification': verification,
              'validation_context': context, 'validation_receipts': receipts, 'write_site': evaluation,
              'execution_binding': {e['evidence_ref']: {'declared_clause': e['check'],
                  'mechanism': 'Executed verify.py predicates backed by native reviewer evidence, actual process results, hashes, final inputs and preservation; prose is not a shell command.',
                  'predicates': verification['predicates'], 'execution_log': 'plans/ERP-IMPL/artifacts/P9.2/verification.stdout.log',
                  'exit_code': 0} for e in contract['done']['public_acceptance']},
              'proof_sha256': {str(p.relative_to(ROOT)): sha(p) for p in
                  (OUT / 'verify.py', OUT / 'verification.json', OUT / 'coverage.json', OUT / 'fixes.json',
                   OUT / 'baseline.json', OUT / 'preservation.json', OUT / 'grok-recheck.json',
                   PLAN / 'findings/P9.2-grok-audit.md')}}
write('contract.json', contract)
write('evidence-graph.json', graph)
write('validation.json', validation)
assert task_contract.current_validation_context(PLAN, 'P9.2') == context
decision = terminal_policy.build_decision(PLAN, 'P9.2', result='closed-green', validation=[{
    'carrier': e['check'], 'status': 'green', 'evidence_ids': [
        'plans/ERP-IMPL/artifacts/P9.2/validation.json', 'plans/ERP-IMPL/artifacts/P9.2/verification.stdout.log']}
    for e in contract['done']['public_acceptance']])
event = journal.new_entry(plan_id='ERP-IMPL', item_id='P9.2', command='plan-run', actor='gpt-6-sol/high',
    result='closed-green', session_id=start['session_id'], run_id=start['run_id'], attempt=start['attempt'], decision=decision,
    note='Independent native Grok/high covered 64 IDs; G-2 fixed and Grok rechecked; G-5 comments fixed. Binding runbook PASS. External gates pending.\nwrite-site: pre_mutation: allow · pre_final: allow')
journal.append(PLAN, event)
write('terminal-event.json', event)
plan_item_state.build_states(PLAN, item_id='P9.2', materialize_successor=False)
successor = plan_bundle.model(PLAN, 'P9.3')
checkpoint_path = 'plans/ERP-IMPL/artifacts/P9.2/checkpoint.json'
checkpoint = {'schema_version': 'p92-post-close-checkpoint/v1', 'closed_at': event['ts'], 'item': 'P9.2',
    'run_id': start['run_id'], 'terminal_sha256': sha(OUT / 'terminal-event.json'),
    'validation_sha256': sha(OUT / 'validation.json'), 'next_exact': 'run-items: task:plan-run ERP-IMPL P9.3',
    'remaining_batch_digest': successor['manifest_sha256'], 'owner_boundary': 'D77/P9-RUNBOOK: P9.3 in a separate owner session.',
    'toolchain': '/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin; bundled Dart 3.13.3',
    'baseline_sha256': sha(OUT / 'baseline.json'), 'preservation_sha256': sha(OUT / 'preservation.json'),
    'reviewer_session': '0fca62e0-50c1-4178-a43f-37e7ad8b725e', 'reviewer_model': 'grok-4.7-high'}
write('checkpoint.json', checkpoint)
estimate = plan_continuity.WorkEstimate(route_attested=True, capabilities_attested=True,
    capabilities_sufficient=True, context_attested=True, context_health='sufficient',
    batch_receipt_valid=True, remaining_batch_digest=successor['manifest_sha256'],
    loaded_inputs_reusable=False, cold_start_cost=8, lifecycle='owner-requested-new-session', checkpoint=checkpoint_path)
continuity = plan_continuity.reduce(estimate)
write('continuity.json', {'work_estimate': estimate.as_dict(), 'decision': continuity.as_dict(), 'owner_source': 'D77 and P9-RUNBOOK'})
handoff = '''# HANDOFF — 2026-09-28 — after P9.2

**Sources of truth:** findings/P9.2-grok-audit.md, artifacts/P9.2/{coverage,fixes,validation,grok-recheck,checkpoint}.json; immutable raw Grok responses/proof. Producer P9.1 validation/checkpoint and D77/D78 remain primary.

**Next:** run-items: task:plan-run ERP-IMPL P9.3

| Параметр | Значение |
|:--|:--|
| Batch | solo |
| Model | gpt-6-sol |
| Thinking | high |
| Context | cold-start-root: owner-requested-new-session |
| Суть | Проверить итоговую дельту двух аудитов и SDK acceptance; закрыть P9. |

**Native Codex command:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.3'
```

```session-continuity-decision/v1
CONTINUITY
```

**Done:** P9.2 closed-green. Independent native Grok/high reviewed 64 P1–P8 IDs; initial incomplete/shifted coverage and false G-1 remain in raw history, corrected registry is coverage.json. G-2 malformed TUF surrogate/signing-byte collision fixed with red/green regression; G-5 CLI/MCP comments updated. Grok delta: material unresolved defects empty. Money untouched; explicit FX balancing contract retained. Fresh complete runbook, affected checks, API and native Task checks PASS. write-site pre_mutation/pre_final allow. No P9.3 execution here.

**Environment:** prepend /home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin to PATH; Flutter 3.47.3 / bundled Dart 3.13.3, analyzer CLI 13.3.0, native lint 14.4.0. Local PG 17 fixture localhost:55452 passed afresh; verify availability on resume. Generate has zero builders by D78. No overrides/vendor patches/major upgrade.

**Workspace:** 3529-file baseline protected; only four own source/test/comment paths and P9.2 evidence belong to this run. Original dirty Layout/canon/Task views and root axioma_utils owner delta stay unstaged. Historical reports/journal prefix preserved. Use post-close.json, validation.json, hashes and the checkpoint before P9.3 admission.

**Remaining:** P9.3 delta/acceptance reconciliation, not a third full audit. D64/D67/D68/D70/D71 external product/hardware/publisher/production/platform gates and OQ-3 pending. Original P8.2–P8.6 owner command unverified. Synthetic fixtures do not accept vendor hardware; two fiscal vendor skips stay external. H10 critical coverage reused on unchanged inputs/profiles, not measured anew. Current full analyze passed with parallelism 4; prior SIGBUS incident has no proven permanent upstream fix. Remote GitHub and production not exercised.
'''
(PLAN / 'handoff.md').write_text(handoff.replace('CONTINUITY', json.dumps(continuity.as_dict(), ensure_ascii=False, separators=(',', ':'))))
result = plan_work.finalize(PLAN, 'P9.2')
assert plan_delivery.verify_receipt(PLAN, result['receipt'])
write('finalize.json', result)
write('delivery.json', result['receipt'])
print(json.dumps({'terminal': 'closed-green', 'next_exact': result['receipt']['next_exact'], 'write_site': evaluation,
                  'delivery_verified': True}, ensure_ascii=False))
