"""Read-only D72 design checks; writes evidence only in this audit directory."""
import argparse
from dataclasses import asdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', type=Path, required=True)
args = parser.parse_args()
pkg = args.task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import (journal, plan_bundle, plan_layout, plan_lifecycle, plan_lint,
                  plan_readiness, plan_status, plan_work, route_evidence_codex,
                  task_contract, terminal_policy)

out = Path(__file__).resolve().parent
root = out.parents[1]
repo = root.parent.parent


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2,
                                     default=str) + '\n')


def verify(path, expected):
    actual = sha(path)
    assert actual == expected, f'digest mismatch: {path}'
    return {'path': str(path.relative_to(repo)), 'sha256': actual}


route = route_evidence_codex.capture_current(
    expected_invocation='$ task:plan-audit ERP-IMPL design', expected_cwd=repo)
assert (route['model_class'], route['effort']) == ('frontier', 'xhigh')
save('route.json', route)
snapshot = plan_readiness.design_snapshot(root)
rows = journal.read_authoritative_entries(root)
finish = [r for r in rows if r['command'] == 'plan-design'
          and r['item_id'] == 'finish' and r.get('fingerprint') == snapshot['fingerprint']]
assert finish, 'current finish absent'
finalized = json.loads((root / 'artifacts/finish-D72/finalize-result.json').read_text())
assert finalized['design_fingerprint'] == snapshot['fingerprint']
assert finalized['baseline_errors'] == []

# Capture pre-audit bytes; no product mutation or successor execution is admitted.
paths = subprocess.check_output(['git', 'ls-files', '-c', '-o', '--exclude-standard', '-z'],
                                cwd=repo).decode().split('\0')
product = {}
for name in sorted(set(paths)):
    if name and not name.startswith(('plans/ERP-IMPL/', '.codex/', '.claude/',
                                     '.agents/', '.cursor/', '.swissknifeman/', '.serena/')):
        path = repo / name
        if path.is_file():
            product[name] = sha(path)
baseline = {'snapshot': snapshot, 'product': product,
            'head': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip(),
            'journal_sha256': sha(root / 'journal.jsonl'),
            'journal_bytes': (root / 'journal.jsonl').stat().st_size,
            'handoff_sha256': sha(root / 'handoff.md')}
assert not (out / 'baseline.json').exists(), 'baseline already captured'
save('baseline.json', baseline)
(out / 'handoff-before.md').write_bytes((root / 'handoff.md').read_bytes())

phases = plan_layout.phase_paths(root)
specs = [p for phase in phases for p in plan_layout.item_spec_paths(root, phase)]
routing = task_contract.compile_batch_routing(root)
assert set(routing['items']) == {p.stem for p in specs}
sheet = plan_work._execution_sheet(root, routing, strict=True)
support = plan_work._supporting_artifacts(root, list(phases), strict=True)
assert support['complete'] and len(sheet['rows']) == 49 and len(specs) == 64
contracts, dependencies = {}, {}
for spec in specs:
    item = spec.stem
    contract = task_contract.build(root, item)
    contracts[item] = {'spec_sha256': sha(spec),
                       'contract_hash': contract['version']['content_hash'],
                       'routing': routing['items'][item]}
    dependencies[item] = sorted({e['producer'] for e in
                                contract['portability']['execution_inputs'] if e['producer']})
visiting, visited = set(), set()


def visit(item):
    assert item in dependencies, f'unknown producer: {item}'
    assert item not in visiting, f'dependency cycle: {item}'
    if item in visited:
        return
    visiting.add(item)
    for dep in dependencies[item]:
        visit(dep)
    visiting.remove(item)
    visited.add(item)


for item in dependencies:
    visit(item)
inventory = {phase: {'items': len(plan_layout.item_spec_paths(root, phase)),
                     'sha256': sha(path)} for phase, path in phases.items()}
raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
expected = {'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}
matched = set()
for error in raw.errors:
    match = re.search(r'phases/P7/P7\.md:\d+: item (P7\.\d+): закрыт «', error)
    assert match and match[1] in expected, f'unexpected lint: {error}'
    assert 'без напечатанных кодов границ pre_mutation/pre_final в Completion Notes' in error
    matched.add(match[1])
assert matched == expected and len(raw.errors) == len(expected)

verified = {}
for item in sorted(expected):
    entry = next(r for r in reversed(rows) if r['item_id'] == item
                 and r['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    spec = plan_layout.carrier_path(root, 'item-spec', item_id=item)
    proof = verify(spec, entry['decision']['terminal_evidence']['spec_sha256'])
    path = root / f'artifacts/{item}/validation.json'
    receipt = json.loads(path.read_text())
    receipts = [(path, receipt)]
    if item == 'P7.5':
        extra = path.parent / 'd67-validation.json'
        receipts.append((extra, json.loads(extra.read_text())))
    checked = []
    for receipt_path, content in receipts:
        checks = content['checks']
        for check in checks.values() if isinstance(checks, dict) else checks:
            name = check.get('artifact', check.get('carrier', check.get('path')))
            log = repo / name
            if not log.is_file():
                log = receipt_path.parent / name
            checked.append(verify(log, check['sha256']))
    implementation = [verify(repo / name, value)
                      for name, value in receipt.get('implementation', {}).items()]
    sdk = None
    if item in {'P7.7', 'P7.8'}:
        sdk_path = path.parent / 'sdk-readiness-receipt.json'
        sdk = json.loads(sdk_path.read_text())
        verify(path.parent / sdk['validation']['path'], sdk['validation']['sha256'])
        contract_name = ('productionization' if item == 'P7.7' else 'platform-expansion')
        verify(repo / f'docs/contracts/{contract_name}-acceptance.md', sdk['contract_sha256'])
        assert sdk['external'] and all(x in {'pending', 'DEFERRED'} for x in sdk['external'].values())
    verified[item] = {'result': entry['result'], 'spec': proof,
                      'journal_schema': 'PASS', 'terminal_policy': 'PASS',
                      'checks': checked, 'implementation': implementation,
                      'validation_sha256': sha(path), 'sdk_receipt': sdk,
                      'historical_write_site_codes': 'not asserted'}

dry = {item: {'manifest_sha256': plan_bundle.model(root, item)['manifest_sha256'],
              'materialized': False} for item in ('P7.7', 'P7.8')}
pins = [*root.glob('decisions/D6[4-9]-*.md'), *root.glob('decisions/D7[0-2]-*.md'),
        *root.glob('artifacts/finish-D72/*.json'), root / 'artifacts/finish-D72/finalize.py',
        repo / 'docs/contracts/productionization-acceptance.md',
        repo / 'docs/contracts/platform-expansion-acceptance.md',
        repo / 'docs/backlog/regcloud-external-acceptance.md',
        repo / 'docs/backlog/p76-external-acceptance.md']
checks = {'snapshot': snapshot, 'finish': finish, 'route': route,
          'lifecycle': asdict(plan_lifecycle.select(plan_lifecycle.LifecycleInput(audit=True))),
          'phase_inventory': inventory, 'contracts': contracts, 'routing': routing,
          'execution_sheet': sheet, 'supporting_artifacts': support,
          'dependency_graph': dependencies, 'dry_bundles': dry,
          'raw_lint': {'errors': raw.errors, 'warnings': raw.warnings,
                       'accepted_by_D72': len(expected), 'unexpected_errors': []},
          'legacy_evidence': verified,
          'supplemental_digests': {str(p.relative_to(repo)): sha(p) for p in pins}}
save('checks.json', checks)
print(json.dumps({'fingerprint': snapshot['fingerprint'], 'phases': len(phases),
                  'items': len(specs), 'admissions': len(sheet['rows']),
                  'verified_log_hashes': sum(len(v['checks']) for v in verified.values()),
                  'raw_lint_errors': len(raw.errors), 'unexpected_errors': [],
                  'product_files_anchored': len(product)}, ensure_ascii=False))
