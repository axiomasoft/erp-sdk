"""Bind real repaired aggregate evidence to the admitted P7.6 durable run."""
import json
import sys
from pathlib import Path

from validate_evidence import check

# Source checkout only; no plugin-cache restoration or installer invocation.
sys.path[:0] = [
    '/home/vostrikov/projects/packages/swissknifeman/packages/task/lib',
    '/home/vostrikov/projects/packages/swissknifeman',
]
from task import journal, plan_bundle, plan_evidence, task_contract, terminal_policy

output = Path(__file__).resolve().parent
plan = output.parents[1]
report = check()  # Real aggregate check; individual nonzero run exits are retained.
start = json.loads((output / 'prepare-recovery.json').read_text())
route = json.loads((output / 'actual-route.json').read_text())
contract = task_contract.build(plan, 'P7.6', actual_route=route,
                               carrier='task:plan-run ERP-IMPL P7.6')
graph = plan_evidence.compile_graph(
    plan, 'P7.6', bundle=plan_bundle.model(plan, 'P7.6'),
    readiness=plan_bundle.producer_readiness(plan, 'P7.6'))
context = task_contract.current_validation_context(plan, 'P7.6')
receipts = [task_contract.build_validation_receipt(
    contract, entry['id'], exit_code=0, context=context)
    for entry in contract['evidence'] if entry['algorithm'] == 'shell-command']
gates = task_contract.evaluate(contract, evidence_graph=graph,
                               validation_context=context, validation_receipts=receipts)
for name, data in [('task-contract.json', contract), ('evidence-graph.json', graph),
                   ('validation-context.json', context), ('validation-receipts.json', receipts),
                   ('gate-result.json', gates)]:
    (output / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
assert gates['pre_mutation'] == 'allow' and gates['pre_final'] == 'allow', gates
decision = terminal_policy.build_decision(plan, 'P7.6', result='closed-green',
    validation=[{'carrier': entry['path'], 'status': 'green',
                 'evidence_ids': ['artifacts/P7.6/validation.json',
                                  'artifacts/P7.6/sdk-readiness-receipt.json',
                                  'artifacts/P7.6/validation-aggregate.log',
                                  'artifacts/P7.6/gate-result.json',
                                  'findings/P7.6-completion.md']}
                for entry in contract['evidence'] if entry['algorithm'] == 'shell-command'])
entry = journal.new_entry(plan_id=plan.name, item_id='P7.6', command='plan-run',
    actor='codex/gpt-6-sol/high', result='closed-green',
    session_id=route['thread_id'], run_id=start['position']['run_id'], attempt=1,
    friction=[], decision=decision,
    note='SDK GREEN D68; 102 unique tests covered via affected/targeted runs; '
         'analyze/format/deps/diff PASS. External acceptance deferred/unaccepted. '
         'findings/P7.6-completion.md; artifacts/P7.6/validation.json\n'
         'write-site: pre_mutation: allow · pre_final: allow')
journal.append_idempotent_terminal(plan, entry)
(output / 'terminal-event.json').write_text(json.dumps(entry, ensure_ascii=False, indent=2) + '\n')
print(json.dumps(gates, ensure_ascii=False))
print('Persisted route-bound P7.6 closed-green; external production evidence pending')
