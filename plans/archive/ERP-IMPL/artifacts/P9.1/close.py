"""Bind executed predicates to native Task receipts and close the admitted run."""
from pathlib import Path
from datetime import datetime, timezone
import json, hashlib
from task import (task_contract, plan_evidence, plan_bundle, terminal_policy,
                  journal, plan_work, plan_delivery, plan_continuity, plan_item_state)

root = Path(__file__).resolve().parents[4]
out = Path(__file__).resolve().parent
plan = root/'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
write = lambda name, value: (out/name).write_text(json.dumps(value, ensure_ascii=False, indent=2)+'\n')
verification = json.loads((out/'verification.json').read_text())
check = json.loads((out/'verify-acceptance-green.json').read_text())
assert check['exit_code'] == verification['exit_code'] == 0
assert set(verification['predicates'].values()) == {'PASS'}
assert not (out/'terminal-event.json').exists(), 'Already closed; do not append a duplicate event'
route = json.loads((out/'route.json').read_text())
start = json.loads((out/'start-event.json').read_text())
contract = task_contract.build(plan, 'P9.1', actual_route=route, carrier='task:plan-run ERP-IMPL P9.1')
graph = plan_evidence.compile_graph(plan, 'P9.1', bundle=plan_bundle.model(plan,'P9.1'),
                                    readiness=plan_bundle.producer_readiness(plan,'P9.1'))
context = task_contract.current_validation_context(plan,'P9.1')
when = datetime.fromisoformat(verification['checked_at']).strftime('%Y-%m-%dT%H:%M:%SZ')
receipts = [task_contract.build_validation_receipt(contract, e['evidence_ref'], exit_code=0,
              context=context, executed_at=when) for e in contract['done']['public_acceptance']]
evaluation = task_contract.evaluate(contract, evidence_graph=graph,
              validation_receipts=receipts, validation_context=context)
assert evaluation['pre_mutation'] == evaluation['pre_final'] == 'allow', evaluation
validation = {'schema_version': 'p91-primary-validation/v1', 'verification': verification,
              'verification_run': check, 'validation_context': context,
              'validation_receipts': receipts, 'write_site': evaluation,
              'execution_binding': {e['evidence_ref']: {
                  'declared_clause': e['check'], 'mechanism': 'Executed Python predicates in verify.py, backed by actual process exit codes, hashed logs, source/environment freshness and native Task checks; compiled prose is not a shell command.',
                  'predicates': verification['predicates'],
                  'execution_log': 'plans/ERP-IMPL/artifacts/P9.1/verify-acceptance-green.stdout.log',
                  'exit_code': 0} for e in contract['done']['public_acceptance']},
              'proof_sha256': {str(p.relative_to(root)):sha(p) for p in
                  (out/'verify.py',out/'verification.json',out/'verify-acceptance-green.json',
                   out/'fixes.json',out/'baseline.json',out/'preservation.json',out/'coverage.json',
                   plan/'findings/P9.1-sol-audit.md')}}
write('contract.json', contract)
write('evidence-graph.json', graph)
write('validation.json', validation)
assert task_contract.current_validation_context(plan,'P9.1') == context
decision = terminal_policy.build_decision(plan,'P9.1',result='closed-green',validation=[{
    'carrier':e['check'], 'status':'green',
    'evidence_ids':['plans/ERP-IMPL/artifacts/P9.1/validation.json',
                    'plans/ERP-IMPL/artifacts/P9.1/verify-acceptance-green.stdout.log']}
    for e in contract['done']['public_acceptance']])
event = journal.new_entry(plan_id='ERP-IMPL', item_id='P9.1', command='plan-run',
    actor='gpt-6-sol/high', result='closed-green', session_id=start['session_id'],
    run_id=start['run_id'], attempt=start['attempt'], decision=decision,
    note='64 IDs проверены; F001–F010 fixed; binding runbook, affected rechecks и H10 PASS. D78 принят владельцем. Внешние gates pending.\nwrite-site: pre_mutation: allow · pre_final: allow')
journal.append(plan,event)
write('terminal-event.json',event)
plan_item_state.build_states(plan,item_id='P9.1',materialize_successor=False)
successor = plan_bundle.model(plan,'P9.2')
checkpoint_path = 'plans/ERP-IMPL/artifacts/P9.1/checkpoint.json'
checkpoint = {'schema_version':'p91-post-close-checkpoint/v1',
    'closed_at':event['ts'], 'item':'P9.1', 'run_id':start['run_id'],
    'terminal_sha256':sha(out/'terminal-event.json'), 'validation_sha256':sha(out/'validation.json'),
    'next_exact':'run-items: task:plan-run ERP-IMPL P9.2',
    'remaining_batch_digest':successor['manifest_sha256'],
    'owner_boundary':'D77 / P9-RUNBOOK: P9.2 is a separate new owner session; Grok review not executed.',
    'toolchain':'/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin; use its bundled Dart 3.13.3',
    'protected_baseline_sha256':sha(out/'baseline.json'), 'preservation_sha256':sha(out/'preservation.json')}
write('checkpoint.json',checkpoint)
estimate = plan_continuity.WorkEstimate(route_attested=True, capabilities_attested=True,
    capabilities_sufficient=True, context_attested=True, context_health='sufficient',
    batch_receipt_valid=True, remaining_batch_digest=successor['manifest_sha256'],
    loaded_inputs_reusable=False, cold_start_cost=8,
    lifecycle='owner-requested-new-session', checkpoint=checkpoint_path)
continuity = plan_continuity.reduce(estimate)
write('continuity.json',{'work_estimate':estimate.as_dict(),'decision':continuity.as_dict(),
                         'owner_source':'D77 and P9-RUNBOOK explicitly request separate new sessions'})
handoff = '''# HANDOFF — 2026-09-28 — after P9.1

**Sources of truth:** decisions/D77-final-sdk-audits.md, decisions/D78-p91-compatible-stable-toolchain.md, findings/P9.1-sol-audit.md, artifacts/P9.1/{coverage,fixes,validation,terminal-event,checkpoint}.json.

**Next:** run-items: task:plan-run ERP-IMPL P9.2

| Параметр | Значение |
|:--|:--|
| Batch | solo |
| Model | gpt-6-sol |
| Thinking | high |
| Context | cold-start-root: owner-requested-new-session |
| Суть | Независимый Grok-аудит всего SDK; Sol исправляет подтверждённые находки. |

**Native Codex command:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.2'
```

```session-continuity-decision/v1
CONTINUITY
```

**Done:** P9.1 closed-green: all 64 historical IDs reviewed on the current SDK; F001–F010 fixed/rechecked. Real binding runbook PASS, critical H10 packages 90.29–95.56%, core 90.99%, contracts 82.99%, utils 92.97%, events 100%. Native write-site: pre_mutation: allow · pre_final: allow. D78 records explicit owner toolchain delegation. No original historical owner command reconstructed.

**Remaining:** P9.2 independent Grok review, Sol fixes and Grok delta recheck; then P9.3 closure. Do not execute either successor in this root session.

**Environment:** prepend /home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin to PATH (Flutter 3.47.3, bundled Dart 3.13.3); native lint graph stays analyzer 14.4.0, workspace CLI uses 13.3.0. No dependency overrides/vendor patches. Local PG fixture 17 is listening at localhost:55452; test credentials match tool/docker-compose.pg.yaml. Check availability afresh; do not claim tests if the fixture is missing.

**Workspace:** 3205-file pre-edit baseline preserved; only own source/evidence patches scoped for commit. Owner dev_dependencies.axioma_utils root delta stays unstaged. Native Task-generated views and original dirty Layout/canon changes stay in the working tree. Preserve them. Use artifacts/P9.1/validation.json and checkpoint before admitting P9.2; this audit did not change historical outcomes.

**Open risks:** D64/D67/D68/D70/D71 external product/hardware/publisher/production gates and OQ-3 remain pending; original P8.2–P8.6 owner command remains unverified. Synthetic native ABI tests do not accept vendor SDK/hardware. Initial analyzer SIGBUS incident has no proven permanent upstream remedy; final same-parallelism cold/warm and full native analyze passed. Remote GitHub execution not claimed.
'''
handoff = handoff.replace('CONTINUITY', json.dumps(continuity.as_dict(),ensure_ascii=False,separators=(',',':')))
(plan/'handoff.md').write_text(handoff)
result = plan_work.finalize(plan,'P9.1')
assert plan_delivery.verify_receipt(plan,result['receipt'])
write('finalize.json',result)
write('delivery.json',result['receipt'])
# handoff.md is an explicitly declared closure output, so its post-close tree
# hash changes. post_close.py proves that exact change and the delivery receipt.
print(json.dumps({'terminal':'closed-green','next_exact':result['receipt']['next_exact'],
                  'delivery_verified':True,'write_site':evaluation},ensure_ascii=False))
