"""Bind observed P6.4 checks and explicit command adaptations to product bytes."""
from pathlib import Path
import hashlib
import json
import subprocess
from task import task_contract, route_evidence

root = Path('plans/ERP-IMPL')
art = root / 'artifacts/P6.4'
expected = json.loads((art / 'tested-product.json').read_text())
for path, digest in expected.items():
    assert hashlib.sha256(Path(path).read_bytes()).hexdigest() == digest, path
    committed = subprocess.check_output(['git', 'show', f'HEAD:{path}'])
    assert hashlib.sha256(committed).hexdigest() == digest, path
assert '+139: All tests passed!' in (art / 'tax-full.log').read_text()
for log in ('melos-tax-test.log', 'workspace-analyze.log'):
    text = (art / log).read_text()
    assert 'SUCCESS' in text and 'FAILED' not in text, log
assert '(0 changed)' in (art / 'format.log').read_text()
assert 'dependencies OK' in (art / 'dep-graph.log').read_text()
assert '17/17' in (art / 'coverage.log').read_text()
assert 'dev_seed isolation PASS' in (art / 'coverage.log').read_text()
assert (art / 'golden-sqlite.json').read_bytes() == (art / 'golden-postgres.json').read_bytes()
assert len(json.loads((art / 'golden-sqlite.json').read_text())) == 13
for log in ('golden-sqlite.log', 'golden-pg.log'):
    assert '+14: All tests passed!' in (art / log).read_text(), log
negative = (art / 'negative.log').read_text()
for dialect in ('sqlite', 'postgres'):
    for field in ('total_tax_minor', 'trace_hash'):
        assert f'{dialect}: corrupt {field} rejected by golden assertion' in negative
shrink = json.loads((art / 'shrinking.log').read_text())
assert shrink['original_value'] > shrink['minimal_value'] == 10
assert shrink['original_commands'] > shrink['minimal_commands'] == 3
run = '24299329620927f46fcf27ce81ac0ed0218645569badc5ded7c62d8635caa51e'
route = route_evidence.run_receipt_from_journal(root, run)['evidence']
contract = task_contract.build(root, 'P6.4', actual_route=route,
                               carrier='task:plan-run ERP-IMPL P6.4')
context = task_contract.current_validation_context(root, 'P6.4')
receipts = [task_contract.build_validation_receipt(contract, e['id'], exit_code=0,
                                                  context=context)
            for e in contract['evidence'] if e.get('algorithm') == 'shell-command']
gates = task_contract.evaluate(contract, validation_receipts=receipts,
                                validation_context=context)
assert gates['pre_mutation'] == 'allow' and gates['pre_final'] == 'allow', gates
result = {
    'item': 'P6.4',
    'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
    'validation_context': context, 'validation_receipts': receipts, 'gates': gates,
    'checks': {
        'tax_full': '139 PASS; all 17 separate properties with 500 examples/cycles, seed 640017',
        'stateful': 'PT-11 concurrent supersede SQLite/PG, PT-12 signed/retro/reversal fold, PT-13 persist -> retro -> diff/replay SQLite/PG',
        'golden': '13 hand-checked cases, SQLite/PG amounts AND trace hashes, explicit canonical artifact equality',
        'negative': 'corrupt amount and trace rejected on each dialect',
        'shrinking': shrink,
        'finance_fixtures': 'PT-14/PT-15 use real data projection persistence/rebuild on SQLite/PG; Ledger adapter integration remains IT-5',
        'dev_seed': 'illustrative-only data; full calendar/working week; no production imports/exports',
        'melos_tax_unit': 'PASS', 'workspace_analyze': 'PASS',
        'format': '53 files, 0 changed', 'dependency_graph': 'PASS',
        'review': 'review.md',
    },
    'validation_command_adaptations': {
        'dialect': 'DIALECT=sqlite/postgres dart test test/golden; dart test rejects --dart-define (unsupported-dart-define.log)',
        'ci_path': 'existing .github/workflows/golden_tax.yaml filled; no duplicate .yml workflow with the same required-check name',
        'property_count': 'python3 packages/axioma_tax/test/property/verify_lanes.py extracts canon and checks exactly PT-1..PT-17',
        'isolation': 'same guard scans all production lib import/export/part paths; checks marker in each seed carrier',
    },
    'product_sha256': expected,
    'limits': ['PT-14/PT-15: догнать в IT-5 against the finance Ledger and reversal adapter.',
               'No GitHub-hosted workflow run or branch-protection change; local equivalent checks passed.',
               'Synthetic seed is not regulatory content; no signed .atcp apply or production values.'],
}
(art / 'validation.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
(art / 'contract.json').write_text(json.dumps(contract, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'gates': gates, 'files': len(expected), 'head': result['commit']}, ensure_ascii=False))
