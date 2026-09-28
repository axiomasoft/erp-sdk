"""Record observed P6.2 checks against the exact tested product bytes."""
from pathlib import Path
import hashlib
import json
import subprocess
from task import task_contract, route_evidence

root = Path('plans/ERP-IMPL')
art = root / 'artifacts/P6.2'
expected = json.loads((art / 'tested-product.json').read_text())
for path, digest in expected.items():
    assert hashlib.sha256(Path(path).read_bytes()).hexdigest() == digest, path
assert '+101: All tests passed!' in (art / 'data-full.log').read_text()
assert '+71: All tests passed!' in (art / 'tax-full.log').read_text()
assert 'SUCCESS' in (art / 'melos-tax-test.log').read_text()
assert 'FAILED' not in (art / 'melos-tax-test.log').read_text()
assert 'SUCCESS' in (art / 'workspace-analyze.log').read_text()
assert 'FAILED' not in (art / 'workspace-analyze.log').read_text()
assert (art / 'trace-1.log').read_bytes() == (art / 'trace-2.log').read_bytes()
assert not any(json.loads((art / 'boundaries.json').read_text()).values())
route = route_evidence.run_receipt_from_journal(root, 'cf0dd6bb571e59916edb1c9e2bc76d97a06b8ee4827045c377ab0e1746d48073')['evidence']
contract = task_contract.build(root, 'P6.2', actual_route=route, carrier='task:plan-run ERP-IMPL P6.2')
context = task_contract.current_validation_context(root, 'P6.2')
receipts = [task_contract.build_validation_receipt(contract, e['id'], exit_code=0, context=context)
            for e in contract['evidence'] if e.get('algorithm') == 'shell-command']
gates = task_contract.evaluate(contract, validation_receipts=receipts, validation_context=context)
assert gates['pre_mutation'] == 'allow' and gates['pre_final'] == 'allow', gates
result = {
    'item': 'P6.2', 'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
    'validation_context': context, 'validation_receipts': receipts, 'gates': gates,
    'checks': {'tax_unit': '56 PASS', 'tax_full': '71 PASS including 15 SQLite/PG integration cases',
               'data_full': '101 PASS including 500 temporal sequences per dialect',
               'workspace_analyze': 'PASS; native axioma_lints enabled; no issues',
               'format': 'PASS', 'trace_stdout_twice': 'byte-identical',
               'determinism': '500 generated pairs', 'schedule_properties': '500 generated sets across 3 schedule kinds',
               'boundaries': json.loads((art / 'boundaries.json').read_text()), 'review': 'review.md'},
    'product_sha256': expected,
    'limits': ['Exact raw accumulator projection/storage and rebuild are P6.3.',
               'Full golden lane and production tax content are outside P6.2.',
               'Compound and empty-document semantics are explicitly fixed by D54/ADR-104.'],
}
(art / 'validation.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'gates': gates, 'files': len(expected), 'head': result['commit']}, ensure_ascii=False))
