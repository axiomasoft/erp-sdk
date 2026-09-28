"""Independent read-only N1/D73 audit checks. Writes only this evidence directory."""
import argparse
from dataclasses import asdict
import difflib
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', required=True, type=Path)
args = parser.parse_args()
pkg = args.task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import (journal, plan_bundle, plan_layout, plan_lifecycle, plan_lint,
                  plan_readiness, plan_recovery, plan_work, route_evidence_codex,
                  task_contract, terminal_policy)

out = Path(__file__).resolve().parent
root = out.parents[1]
repo = root.parent.parent
old = root / 'artifacts/design-audit-D72'
prep = root / 'artifacts/P8.1-repeat-2026-09-28'
finish_dir = root / 'artifacts/finish-P81-repeat-2026-09-28'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    return json.loads(path.read_text())


def save(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2,
                                     default=str) + '\n')


def verify(path, expected):
    actual = sha(path)
    assert actual == expected, f'digest mismatch: {path}'
    return {'path': str(path.relative_to(repo)), 'sha256': actual}


baseline_exists = (out / 'baseline.json').exists()
route = route_evidence_codex.capture_current(
    expected_invocation='$ task:plan-audit ERP-IMPL design', expected_cwd=repo)
assert (route['model_class'], route['effort']) == ('frontier', 'xhigh')
save('route.json', route)
snapshot = plan_readiness.design_snapshot(root)
gate = plan_readiness.design_gate(root)
assert gate['code'] == 'PLAN_DESIGN_AUDIT_MISSING'
save('design-gate-before.json', gate)
rows = journal.read_authoritative_entries(root)
finish = [r for r in rows if r['command'] == 'plan-design'
          and r['item_id'] == 'finish' and r.get('fingerprint') == snapshot['fingerprint']]
assert len(finish) == 1
finalized = read(finish_dir / 'finalize-result.json')
assert finalized['design_fingerprint'] == snapshot['fingerprint']
assert finalized['baseline_errors'] == []

# Anchor all pre-existing workspace paths, and separately product/spec/history paths.
names = subprocess.check_output(['git', 'ls-files', '-c', '-o', '--exclude-standard', '-z'],
                                cwd=repo).decode().split('\0')
workspace = {n: sha(repo / n) for n in sorted(set(names))
             if n and (repo / n).is_file() and not n.startswith(str(out.relative_to(repo)) + '/')}
prior = read(old / 'checks.json')
old_baseline = read(old / 'baseline.json')
protected = set(old_baseline['product'])
protected.update(n for n in workspace if n.startswith('plans/ERP-IMPL/') and (
    '/findings/' in n or '/research/' in n or '/root/' in n
    or ('/decisions/' in n and not Path(n).name.startswith('_'))
    or ('/phases/' in n and not n.endswith('.state.md'))
    or '/artifacts/finish-' in n or '/artifacts/design-audit-' in n))
protected.update('plans/ERP-IMPL/' + n for n in ('plan.md', 'roadmap.md', 'execution-sheet.md'))
baseline = {'snapshot': snapshot, 'protected': {n: sha(repo / n) for n in sorted(protected)},
            'workspace': workspace,
            'head': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip(),
            'index_sha256': sha(repo / '.git/index'),
            'journal_sha256': sha(root / 'journal.jsonl'),
            'journal_bytes': (root / 'journal.jsonl').stat().st_size,
            'handoff_sha256': sha(root / 'handoff.md')}
if baseline_exists:
    saved_baseline = read(out / 'baseline.json')
    for field in ('snapshot', 'protected', 'head', 'index_sha256', 'journal_sha256', 'handoff_sha256'):
        assert baseline[field] == saved_baseline[field], f'baseline changed: {field}'
else:
    save('baseline.json', baseline)
    (out / 'handoff-before.md').write_bytes((root / 'handoff.md').read_bytes())
    (out / 'journal-before.jsonl').write_bytes((root / 'journal.jsonl').read_bytes())

reuse = {}
for label, hashes in (
    ('D72_product', old_baseline['product']),
    ('preparation_protected', read(prep / 'baseline.json')['protected']),
    ('D72_supplemental', prior['supplemental_digests']),
    ('D72_audit_evidence', {str((old / n).relative_to(repo)): h
                           for n, h in read(old / 'integrity.json')['evidence_sha256'].items()})):
    for name, expected in hashes.items():
        verify(repo / name, expected)
    reuse[label] = {'checked': len(hashes), 'mismatches': []}
assert hashlib.sha256((root / 'journal.jsonl').read_bytes()[:old_baseline['journal_bytes']]).hexdigest() == old_baseline['journal_sha256']
assert (root / 'journal.jsonl').read_bytes().startswith((prep / 'before/journal.jsonl').read_bytes())
verify(finish_dir / 'finalize.py', prior['supplemental_digests']['plans/ERP-IMPL/artifacts/finish-D72/finalize.py'])

phases = plan_layout.phase_paths(root)
specs = [p for phase in phases for p in plan_layout.item_spec_paths(root, phase)]
routing = task_contract.compile_batch_routing(root)
assert set(routing['items']) == {p.stem for p in specs}
assert routing['items'] == prior['routing']['items']
assert routing['routing_digest'] == prior['routing']['routing_digest']
assert set(routing['batches']) == set(prior['routing']['batches'])
for batch_id, batch in routing['batches'].items():
    current = json.loads(json.dumps(batch))
    previous = prior['routing']['batches'][batch_id]
    assert current['handoff_digest'] == sha(root / 'handoff.md')
    ignored = {'handoff_digest'}
    if batch_id == 'solo:P8.1':
        assert current['spec_digest'] == sha(root / 'phases/P8/P8.1.md')
        ignored.add('spec_digest')
    assert {k: v for k, v in current.items() if k not in ignored} == {
        k: v for k, v in previous.items() if k not in ignored}, batch_id
sheet = plan_work._execution_sheet(root, routing, strict=True)
support = plan_work._supporting_artifacts(root, list(phases), strict=True)
assert support['complete'] and len(sheet['rows']) == 49 and len(specs) == 64
assert sheet == prior['execution_sheet'] and support == prior['supporting_artifacts']
contracts, dependencies = {}, {}
for spec in specs:
    item = spec.stem
    contract = task_contract.build(root, item)
    contracts[item] = {'spec_sha256': sha(spec),
                       'contract_hash': contract['version']['content_hash'],
                       'routing': routing['items'][item]}
    dependencies[item] = sorted({e['producer'] for e in
                                contract['portability']['execution_inputs'] if e['producer']})
assert dependencies == prior['dependency_graph']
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
assert inventory == prior['phase_inventory']
changed_specs = [i for i in contracts if contracts[i]['spec_sha256'] != prior['contracts'][i]['spec_sha256']]
assert changed_specs == ['P8.1']
before_spec = prep / 'before/phases/P8/P8.1.md'
verify(before_spec, prior['contracts']['P8.1']['spec_sha256'])
spec = root / 'phases/P8/P8.1.md'
(out / 'n1-delta.patch').write_text(''.join(difflib.unified_diff(
    before_spec.read_text().splitlines(True), spec.read_text().splitlines(True),
    fromfile='D72/phases/P8/P8.1.md', tofile='N1-D73/phases/P8/P8.1.md')))

# Recompute the actual fingerprint and reconstruct D72 using only the old P8.1 bytes.
design_paths = [root / 'plan.md', root / 'roadmap.md', *phases.values(), *specs]
for phase in phases:
    for name in (f'research/{phase}-design.md', f'research/{phase}-design-rag.md',
                 f'artifacts/{phase}-design/examples.md', f'artifacts/{phase}-design-rag/capture.md',
                 f'artifacts/{phase}-design-rag/README.md'):
        if (root / name).is_file():
            design_paths.append(root / name)
current_digest, previous_digest = hashlib.sha256(), hashlib.sha256()
for path in sorted(design_paths, key=lambda p: p.relative_to(root).as_posix()):
    name = path.relative_to(root).as_posix().encode() + b'\0'
    payload = path.read_bytes()
    current_digest.update(name + payload + b'\0')
    previous_digest.update(name + (before_spec.read_bytes() if path == spec else payload) + b'\0')
assert current_digest.hexdigest() == snapshot['fingerprint']
assert previous_digest.hexdigest() == prior['snapshot']['fingerprint']

raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
assert raw.errors == prior['raw_lint']['errors'], 'D72 diagnostics changed'
assert raw.errors == read(finish_dir / 'validation.json')['raw_lint_errors']
expected = {'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}
assert len(raw.errors) == 5
verified = {}
for item in sorted(expected):
    entry = next(r for r in reversed(rows) if r['item_id'] == item and r['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    proof = verify(plan_layout.carrier_path(root, 'item-spec', item_id=item),
                   entry['decision']['terminal_evidence']['spec_sha256'])
    receipt_path = root / f'artifacts/{item}/validation.json'
    receipt = read(receipt_path)
    receipts = [(receipt_path, receipt)]
    if item == 'P7.5':
        extra = receipt_path.parent / 'd67-validation.json'
        receipts.append((extra, read(extra)))
    checked = []
    for path, content in receipts:
        checks = content['checks']
        for check in checks.values() if isinstance(checks, dict) else checks:
            name = check.get('artifact', check.get('carrier', check.get('path')))
            log = repo / name
            if not log.is_file():
                log = path.parent / name
            checked.append(verify(log, check['sha256']))
    implementation = [verify(repo / name, value) for name, value in receipt.get('implementation', {}).items()]
    sdk = None
    if item in {'P7.7', 'P7.8'}:
        sdk = read(receipt_path.parent / 'sdk-readiness-receipt.json')
        verify(receipt_path.parent / sdk['validation']['path'], sdk['validation']['sha256'])
        contract_name = 'productionization' if item == 'P7.7' else 'platform-expansion'
        verify(repo / f'docs/contracts/{contract_name}-acceptance.md', sdk['contract_sha256'])
        assert sdk['external'] and all(x in {'pending', 'DEFERRED'} for x in sdk['external'].values())
    verified[item] = {'result': entry['result'], 'spec': proof, 'journal_schema': 'PASS',
                      'terminal_policy': 'PASS', 'checks': checked, 'implementation': implementation,
                      'validation_sha256': sha(receipt_path), 'sdk_receipt': sdk,
                      'historical_write_site_codes': 'not asserted'}
assert verified == prior['legacy_evidence']
assert sum(len(v['checks']) for v in verified.values()) == 47

inputs_text = re.search(r'^\*\*Inputs:\*\* (.*)$', spec.read_text(), re.M)[1]
input_paths = re.findall(r'`([^`]+)`', inputs_text)
assert len(input_paths) == 10 and len(inputs_text.split(';')) == 10
assert all(p.startswith('plans/') and (repo / p).is_file() for p in input_paths)
dry = plan_bundle.model(root, 'P8.1')
save('p81-dry-bundle.json', dry)
plan_readiness.validate_execution_target(root, ['P8.1'])
request = plan_recovery.validate_request(root, 'P8.1')
p81_rows = [r for r in rows if r['item_id'] == 'P8.1']
assert len(p81_rows) == 1 and p81_rows[0]['attempt'] == 1 and p81_rows[0]['result'] == 'closed-green'
assert read(prep / 'n1-validation.json')['design'] == snapshot
readiness = {'dry_render': 'PASS', 'materialized': False, 'manifest_sha256': dry['manifest_sha256'],
             'input_paths': input_paths, 'routing': routing['items']['P8.1'],
             'request_readiness': request, 'historical_terminal': p81_rows[0],
             'expected_next_attempt': 2, 'durable_start_performed': False,
             'phase_reentry_created': False}
save('p81-readiness.json', readiness)
pins = [*old.glob('*'), *finish_dir.glob('*'), prep / 'preparation.md', prep / 'n1-validation.json',
        root / 'decisions/D73-p81-repeat-admission.md', root / 'findings/2026-09-28-design-audit-D72.md']
checks = {'snapshot': snapshot, 'route': route, 'finish': finish,
          'lifecycle': asdict(plan_lifecycle.select(plan_lifecycle.LifecycleInput(audit=True))),
          'phase_inventory': inventory, 'contracts': contracts, 'routing': routing,
          'execution_sheet': sheet, 'supporting_artifacts': support, 'dependency_graph': dependencies,
          'changed_specs': changed_specs, 'reconstructed_D72_fingerprint': previous_digest.hexdigest(),
          'changed_contract_hashes': [i for i in contracts if contracts[i]['contract_hash'] != prior['contracts'][i]['contract_hash']],
          'D72_reuse': reuse, 'legacy_evidence': verified, 'p81_readiness': readiness,
          'raw_lint': {'errors': raw.errors, 'warnings': raw.warnings, 'accepted_by_D72': 5, 'unexpected_errors': []},
          'supplemental_digests': {str(p.relative_to(repo)): sha(p) for p in pins if p.is_file()},
          'authored_inputs': {str(p.relative_to(root)): sha(p) for p in design_paths}}
save('candidate.json', snapshot)
save('checks.json', checks)
print(json.dumps({'fingerprint': snapshot['fingerprint'], 'phases': len(phases), 'items': len(specs),
                  'admissions': len(sheet['rows']), 'changed_specs': changed_specs,
                  'verified_log_hashes': 47, 'raw_lint_errors': 5, 'unexpected_errors': [],
                  'P81_dry_bundle': 'PASS', 'request_readiness': request,
                  'protected_files_anchored': len(protected), 'reuse': reuse}, ensure_ascii=False))
