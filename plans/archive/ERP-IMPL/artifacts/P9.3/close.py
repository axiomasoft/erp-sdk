"""Close the validated P9.3 item and eligible P9 phase through native Task owners."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import subprocess
import sys
from task import (journal, plan_bundle, plan_closure, plan_continuity, plan_delivery,
    plan_evidence, plan_gates, plan_item_state, plan_status, plan_work, task_contract, terminal_policy)

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda n: json.loads((OUT / n).read_text())
write = lambda n, v: (OUT / n).write_text(json.dumps(v, ensure_ascii=False, indent=2) + '\n')


def execute(name, script):
    started = datetime.now(timezone.utc).isoformat()
    proc = subprocess.run([sys.executable, str(OUT / script)], cwd=ROOT, capture_output=True)
    (OUT / (name + '.stdout.log')).write_bytes(proc.stdout)
    (OUT / (name + '.stderr.log')).write_bytes(proc.stderr)
    write(name + '.json', {'argv': [sys.executable, str((OUT / script).relative_to(ROOT))],
        'start_utc': started, 'end_utc': datetime.now(timezone.utc).isoformat(), 'exit_code': proc.returncode,
        'script_sha256': sha(OUT / script), 'stdout_sha256': sha(OUT / (name + '.stdout.log')),
        'stderr_sha256': sha(OUT / (name + '.stderr.log'))})
    assert proc.returncode == 0, proc.stderr.decode(errors='replace')


def main():
    assert not (OUT / 'terminal-event.json').exists(), 'Do not duplicate durable terminal'
    verification = load('producer-verification.json')
    assert verification['exit_code'] == 0 and set(verification['predicates'].values()) == {'PASS'}
    for name, original in verification['proof_sha256'].items():
        assert sha(ROOT / name) == original, name
    reuse = load('reuse.json')
    for name, original in reuse['current_product_inputs_sha256'].items():
        assert sha(ROOT / name) == original
    for name in ('producer-reconcile', 'tuf-delta', 'pending-external', 'lane-test-pg'):
        assert load(name + '.json')['exit_code'] == 0
    started = [e for e in journal.read_authoritative_entries(PLAN) if e['item_id'] == 'P9.3' and e['result'] == 'in-progress'][-1]
    write('start-event.json', started)
    checkpoint = {'schema_version': 'p93-checkpoint/v1', 'item': 'P9.3', 'run_id': started['run_id'],
        'product_verification_sha256': sha(OUT / 'producer-verification.json'),
        'next_exact': 'план закрыт (принятый SDK scope ERP-IMPL)',
        'boundary': 'D64/D67/D68/D70/D71 external outcomes and OQ-3 remain pending; no executable successor in ERP-IMPL.'}
    write('checkpoint.json', checkpoint)
    estimate = plan_continuity.WorkEstimate(route_attested=True, capabilities_attested=True,
        capabilities_sufficient=True, context_attested=True, context_health='sufficient',
        batch_receipt_valid=True, remaining_batch_digest=load('prepare.json')['batch_receipt']['invocation_digest'],
        loaded_inputs_reusable=True, cold_start_cost=0, lifecycle='terminal',
        checkpoint='plans/ERP-IMPL/artifacts/P9.3/checkpoint.json')
    continuity = plan_continuity.reduce(estimate)
    write('continuity.json', {'work_estimate': estimate.as_dict(), 'decision': continuity.as_dict()})
    handoff = '''# HANDOFF — 2026-09-28 — after P9.3

**Sources of truth:** findings/P9-final-sdk-acceptance.md; artifacts/P9.3/{validation,coverage-reconciliation,fix-reconciliation,reuse,environment,preservation,checkpoint}.json; native P9.3/P9 terminal and delivery receipts; immutable P9.1/P9.2 evidence.

**Next:** план закрыт (принятый SDK scope ERP-IMPL)

| Параметр | Значение |
|:--|:--|
| Batch | solo |
| Model | gpt-6-sol |
| Thinking | high |
| Context | terminal |
| Суть | Принятый SDK scope завершён; новых items в ERP-IMPL нет. |

```session-continuity-decision/v1
CONTINUITY
```

**Done:** P9.1 Sol and P9.2 native Grok independently cover all 64 IDs; P9.3 union/intersection and SHA reconciliation PASS. Native Grok metadata, exact requests and read-only operations verified directly. F001–F010 fixed/rechecked; G-2 TUF fixed/rechecked; G-1/G-3 rejected with primary contract evidence; G-4 documented, G-5 comments fixed. No unresolved SDK Blocker/Major; no product edits in P9.3. Binding runbook has final PASS evidence, nine lanes reused with unchanged inputs/environment; PG lane rerun. Actual P9.3 TUF/client integration: 15 tests PASS; four pending external gates rejected. Native write-site allow and eligible P9 phase closure; no third full audit.

**Environment:** Flutter 3.47.3 / bundled Dart 3.13.3 at /home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin; CLI analyzer 13.3.0, native lint 14.4.0. Actual local fixture is PostgreSQL 16.14 at 127.0.0.1:55452, postgres:16-alpine; same continuously running container since 2026-09-27. P9.2 handoff PG17 was a prose error; CI PG17 is separate and not exercised. H10 critical coverage reused on unchanged passing profiles; two vendor fiscal skips remain external. Generate has zero builders by accepted D78.

**Workspace:** 3786-file baseline protected. Only P9.3 evidence/report, own navigation delta and native projections/journal/phase closure changed. Historical reports/receipts/canon/specs and journal prefix unchanged. Original dirty Layout, owner source/config and root axioma_utils delta stay unstaged; own navigation edits on dirty carriers saved as a reviewable patch. Scoped commit owns additions only.

**Remaining:** D64 AiResto/hardware, D67 publisher/X5, D68 AiFina/production RC/ETL, D70 product soak/restore/R/F/SP, D71 platform donors and OQ-3 remain pending outside ERP-IMPL SDK scope. Owners/paths are in the final acceptance report and unchanged backlog/contracts. No donor pins/receipts have been accepted, no release/product readiness asserted. Original P8.2–P8.6 owner command unverified. Prior analyzer SIGBUS has no proven permanent upstream fix; current full analyze PASS with parallelism 4. Remote GitHub/production/network/hardware not exercised.
'''
    final_handoff = handoff.replace('CONTINUITY', json.dumps(continuity.as_dict(), ensure_ascii=False, separators=(',', ':')))
    # A terminal recommendation is installed only after the durable item close.
    # Preserve the valid predecessor handoff during pre-final validation.
    (PLAN / 'handoff.md').write_bytes((OUT / 'before-navigation/handoff.md').read_bytes())
    execute('native-task', 'task_check.py')
    execute('preservation-check', 'preserve.py')
    contract = task_contract.build(PLAN, 'P9.3', actual_route=load('route.json'), carrier='task:plan-run ERP-IMPL P9.3')
    graph = plan_evidence.compile_graph(PLAN, 'P9.3', bundle=plan_bundle.model(PLAN, 'P9.3'),
        readiness=plan_bundle.producer_readiness(PLAN, 'P9.3'))
    context = task_contract.current_validation_context(PLAN, 'P9.3')
    when = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    receipts = [task_contract.build_validation_receipt(contract, e['evidence_ref'], exit_code=0,
        context=context, executed_at=when) for e in contract['done']['public_acceptance']]
    evaluation = task_contract.evaluate(contract, evidence_graph=graph,
        validation_receipts=receipts, validation_context=context)
    assert evaluation['pre_mutation'] == evaluation['pre_final'] == 'allow', evaluation
    proof_paths = [OUT / n for n in ('reconcile.py', 'producer-verification.json', 'producer-reconcile.json',
        'provider-proof-recheck.json', 'coverage-reconciliation.json', 'fix-reconciliation.json', 'reuse.json',
        'environment.json', 'native-task.json', 'task-checks.json', 'preservation.json', 'tuf-delta.json',
        'lane-test-pg.json', 'pending-external.json', 'navigation-delta.patch')]
    proof_paths += [PLAN / 'findings/P9-final-sdk-acceptance.md']
    validation = {'schema_version': 'p93-primary-validation/v1', 'verified_at': when,
        'producer_verification': verification, 'validation_context': context,
        'validation_receipts': receipts, 'write_site': evaluation,
        'execution_binding': {e['evidence_ref']: {'declared_clause': e['check'],
            'executed_verifier': 'plans/ERP-IMPL/artifacts/P9.3/reconcile.py',
            'product_log': 'plans/ERP-IMPL/artifacts/P9.3/producer-reconcile.stdout.log',
            'native_log': 'plans/ERP-IMPL/artifacts/P9.3/native-task.stdout.log',
            'preservation_log': 'plans/ERP-IMPL/artifacts/P9.3/preservation-check.stdout.log',
            'exit_code': 0, 'mechanism': 'Actual hash/proof/coverage reconciliation, unchanged-input reuse, TUF/PG/pending-gate runs and native Task owners.',
            'phase_closure': 'Native phase-validation.json and phase-delivery.json follow item terminal in this invocation; no preterminal phase receipt asserted.'}
            for e in contract['done']['public_acceptance']},
        'proof_sha256': {str(p.relative_to(ROOT)): sha(p) for p in proof_paths}}
    write('contract.json', contract)
    write('evidence-graph.json', graph)
    write('validation.json', validation)
    assert task_contract.current_validation_context(PLAN, 'P9.3') == context
    decision = terminal_policy.build_decision(PLAN, 'P9.3', result='closed-green', validation=[{
        'carrier': e['check'], 'status': 'green', 'evidence_ids': [
            'plans/ERP-IMPL/artifacts/P9.3/validation.json',
            'plans/ERP-IMPL/artifacts/P9.3/producer-reconcile.stdout.log']}
        for e in contract['done']['public_acceptance']])
    event = journal.new_entry(plan_id='ERP-IMPL', item_id='P9.3', command='plan-run', actor='gpt-6-sol/high',
        result='closed-green', session_id=started['session_id'], run_id=started['run_id'],
        attempt=started['attempt'], decision=decision,
        note='Final SDK delta/acceptance: two independent 64-ID audits, native Grok proof, all fix/hash chains and binding checks PASS. Nine unchanged lanes reused; actual PG16/TUF/pending-gate rechecks. External gates and P8 provenance limitation retained.\nwrite-site: pre_mutation: allow · pre_final: allow')
    journal.append(PLAN, event)
    write('terminal-event.json', event)
    plan_item_state.build_states(PLAN, item_id='P9.3', materialize_successor=False)
    (PLAN / 'handoff.md').write_text(final_handoff)
    plan_status.build_status(PLAN)
    candidate = plan_gates.phase_candidate_fingerprint(PLAN, 'P9')
    gate = plan_gates.phase_close_gate(PLAN, 'P9', candidate_fingerprint=candidate['fingerprint'],
        candidate_snapshot=candidate['snapshot'])
    assert gate['allow'], gate
    write('phase-close-gate.json', {'candidate': candidate, 'gate': gate})
    phase = journal.new_entry(plan_id='ERP-IMPL', item_id='P9', command='plan-run', actor='gpt-6-sol/high',
        result='closed-green', session_id=started['session_id'], run_id=started['run_id'], attempt=started['attempt'],
        note='Inline P9 phase closure after P9.3; 3/3 GREEN, two independent audits of all 64 IDs, reconciled fixes and final SDK acceptance. Native phase_close_gate allow; no admitted third audit. External D64/D67/D68/D70/D71 and OQ-3 remain pending. artifacts/P9.3/phase-close-gate.json.')
    journal.append(PLAN, phase)
    write('phase-terminal-event.json', phase)
    plan_status.build_status(PLAN)
    plan_closure.build_closure(PLAN, 'P9')
    plan_closure.build_closure(PLAN, 'P9', check=True)
    phase_receipt = plan_delivery.build_terminal_receipt(PLAN, 'P9')
    assert plan_delivery.verify_receipt(PLAN, phase_receipt)
    write('phase-delivery.json', phase_receipt)
    write('phase-validation.json', {'schema_version': 'p93-phase-validation/v1',
        'checked_at': datetime.now(timezone.utc).isoformat(), 'phase_close_gate': gate['code'],
        'phase_terminal': 'closed-green', 'phase_delivery_verified': True, 'closure_fresh': True,
        'phase_closure_sha256': sha(PLAN / 'phases/P9/P9.closed.md'),
        'phase_terminal_sha256': sha(OUT / 'phase-terminal-event.json'),
        'phase_delivery_sha256': sha(OUT / 'phase-delivery.json')})
    result = plan_work.finalize(PLAN, 'P9.3')
    assert plan_delivery.verify_receipt(PLAN, result['receipt'])
    write('finalize.json', result)
    write('delivery.json', result['receipt'])
    checkpoint.update({'terminal_sha256': sha(OUT / 'terminal-event.json'),
        'validation_sha256': sha(OUT / 'validation.json'), 'phase_delivery_sha256': sha(OUT / 'phase-delivery.json'),
        'closed_at': event['ts']})
    write('checkpoint.json', checkpoint)
    print(json.dumps({'item': 'closed-green', 'phase': 'closed-green', 'write_site': evaluation,
        'phase_close_gate': gate['code'], 'delivery_verified': True, 'next_exact': result['receipt']['next_exact']}))


if __name__ == '__main__':
    main()
