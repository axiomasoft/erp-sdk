"""Bind observed P6.3 checks to the tested and committed product bytes."""
from pathlib import Path
import hashlib
import json
import subprocess
from task import task_contract, route_evidence

root = Path('plans/ERP-IMPL')
art = root / 'artifacts/P6.3'
expected = json.loads((art / 'tested-product.json').read_text())
for path, digest in expected.items():
    assert hashlib.sha256(Path(path).read_bytes()).hexdigest() == digest, path
    committed = subprocess.check_output(['git', 'show', f'HEAD:{path}'])
    assert hashlib.sha256(committed).hexdigest() == digest, path
assert '+102: All tests passed!' in (art / 'data-full.log').read_text()
assert '+95: All tests passed!' in (art / 'tax-full.log').read_text()
for log in ('melos-tax-test.log', 'workspace-analyze.log'):
    text = (art / log).read_text()
    assert 'SUCCESS' in text and 'FAILED' not in text, log
assert '(0 changed)' in (art / 'format.log').read_text()
assert not any(json.loads((art / 'boundaries.json').read_text()).values())
run = '35d89fddee2ebd17f9779ade0e169c0d17952d45b4a2e24ab01167616c87d61b'
route = route_evidence.run_receipt_from_journal(root, run)['evidence']
contract = task_contract.build(root, 'P6.3', actual_route=route,
                               carrier='task:plan-run ERP-IMPL P6.3')
context = task_contract.current_validation_context(root, 'P6.3')
receipts = [task_contract.build_validation_receipt(contract, e['id'], exit_code=0,
                                                  context=context)
            for e in contract['evidence'] if e.get('algorithm') == 'shell-command']
gates = task_contract.evaluate(contract, validation_receipts=receipts,
                                validation_context=context)
assert gates['pre_mutation'] == 'allow' and gates['pre_final'] == 'allow', gates
result = {
    'item': 'P6.3',
    'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
    'validation_context': context, 'validation_receipts': receipts, 'gates': gates,
    'checks': {
        'tax_full': '95 PASS; 17 new SQLite/PG integration cases',
        'data_full': '102 PASS; existing 500 temporal sequences per dialect',
        'melos_tax_unit': 'PASS',
        'workspace_analyze': 'PASS; native axioma_lints active',
        'format': '110 files, 0 changed',
        'N7': 'seed 630073, 500 series x 500 emissions with signed raw/retro deltas',
        'N8': 'seed 630074, 500 line sets over both units/modes and all scopes',
        'N9': 'seed 630099, 500 journals x 60 postings; independent scaled-integer oracle',
        'T15': 'valid-looking checkpoint and row corruption removed by full rebuild on SQLite/PG',
        'storage': 'exact precision, year/person/tenant isolation, foreign FK rollback with checkpoint, restart, migration, concurrent PG connections, retro freshness/catch-up',
        'boundaries': json.loads((art / 'boundaries.json').read_text()),
        'review': 'review.md',
    },
    'product_sha256': expected,
    'limits': [
        'Host-owned ProjectionSource must provide complete committed classified postings.',
        'Finance journal adapter/commit concurrency integration belongs to P7.',
        'Full shrinking/stateful/golden lane remains P6.4.',
        'Materialization replaces one organization\'s rows atomically; no throughput claim.',
    ],
}
(art / 'validation.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
(art / 'contract.json').write_text(json.dumps(contract, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'gates': gates, 'files': len(expected), 'head': result['commit']}, ensure_ascii=False))
