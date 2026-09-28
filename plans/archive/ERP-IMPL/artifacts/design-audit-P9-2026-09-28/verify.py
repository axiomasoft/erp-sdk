"""Read-only design checks; writes only this audit's evidence directory."""
import argparse
from dataclasses import asdict
from datetime import datetime, timezone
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
from task import (journal, plan_bundle, plan_decisions, plan_downstream, plan_item_state,
                  plan_layout, plan_lifecycle, plan_lint, plan_readiness,
                  plan_recovery, plan_status, plan_work, route_evidence_codex,
                  task_contract, terminal_policy)

out = Path(__file__).resolve().parent
root = out.parents[1]
repo = root.parent.parent
previous = root / 'artifacts/design-audit-P81-repeat-2026-09-28'
finish_dir = root / 'artifacts/finish-P9-2026-09-28'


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


route = route_evidence_codex.capture_current(
    expected_invocation='$ task:plan-audit ERP-IMPL design', expected_cwd=repo)
assert (route['model_class'], route['effort']) == ('frontier', 'xhigh')
save('route.json', route)
snapshot = plan_readiness.design_snapshot(root)
gate = plan_readiness.design_gate(root)
assert gate['code'] == 'PLAN_DESIGN_AUDIT_MISSING'
save('design-gate-before.json', gate)
rows = journal.read_authoritative_entries(root)
finishes = [r for r in rows if r['command'] == 'plan-design'
            and r['item_id'] == 'finish' and r.get('fingerprint') == snapshot['fingerprint']]
assert len(finishes) == 1
finalized = read(finish_dir / 'finalize-result.json')
assert finalized['design_fingerprint'] == snapshot['fingerprint']
assert finalized['baseline_errors'] == []
assert finishes[0]['session_id'] != route['thread_id']

names = subprocess.check_output(
    ['git', 'ls-files', '-c', '-o', '--exclude-standard', '-z'], cwd=repo).decode().split('\0')
workspace = {n: sha(repo / n) for n in sorted(set(names)) if n and (repo / n).is_file()
             and not n.startswith(str(out.relative_to(repo)) + '/')}
baseline = {'snapshot': snapshot, 'workspace': workspace,
            'head': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip(),
            'index_sha256': sha(repo / '.git/index'),
            'journal_sha256': sha(root / 'journal.jsonl'),
            'journal_bytes': (root / 'journal.jsonl').stat().st_size}
if (out / 'baseline.json').exists():
    original = read(out / 'baseline.json')
    for field in ('snapshot', 'head', 'index_sha256', 'journal_sha256'):
        assert original[field] == baseline[field], field
    assert all(sha(repo / n) == h for n, h in original['workspace'].items()
               if not n.startswith('.codex/state/')), 'existing workspace changed'
else:
    save('baseline.json', baseline)
    (out / 'handoff-before.md').write_bytes((root / 'handoff.md').read_bytes())
    (out / 'journal-before.jsonl').write_bytes((root / 'journal.jsonl').read_bytes())

prior = read(previous / 'checks.json')
prior_integrity = read(previous / 'integrity.json')
for name, digest in prior_integrity['evidence_sha256'].items():
    verify(previous / name, digest)
assert (root / 'journal.jsonl').read_bytes().startswith(
    (previous / 'journal-before.jsonl').read_bytes())

phases = plan_layout.phase_paths(root)
specs = [p for phase in phases for p in plan_layout.item_spec_paths(root, phase)]
routing = task_contract.compile_batch_routing(root)
assert set(routing['items']) == {p.stem for p in specs}
sheet = plan_work._execution_sheet(root, routing, strict=True)
support = plan_work._supporting_artifacts(root, list(phases), strict=True)
assert support['complete'] and len(phases) == 9 and len(specs) == 67 and len(sheet['rows']) == 52
for item, old_route in prior['routing']['items'].items():
    assert {k: v for k, v in routing['items'][item].items() if k != 'line'} == {
        k: v for k, v in old_route.items() if k != 'line'}, item
assert {p: support['phases'][p] for p in prior['supporting_artifacts']['phases']} == prior['supporting_artifacts']['phases']
contracts, dependencies = {}, {}
for spec in specs:
    item = spec.stem
    contract = task_contract.build(root, item)
    contracts[item] = {'spec_sha256': sha(spec),
                       'contract_hash': contract['version']['content_hash'],
                       'routing': routing['items'][item]}
    dependencies[item] = sorted({e['producer'] for e in
                                contract['portability']['execution_inputs'] if e['producer']})
    if item in prior['contracts']:
        for field in ('spec_sha256', 'contract_hash'):
            assert contracts[item][field] == prior['contracts'][item][field], (item, field)
        assert dependencies[item] == prior['dependency_graph'][item], item
for phase, data in prior['phase_inventory'].items():
    assert sha(phases[phase]) == data['sha256'], phase
portability_dependencies = dependencies
# Contract v1 portability entries currently retain producer=None. The recovery
# owner, not that legacy field, enforces producer annotations and path ownership.
all_items = plan_downstream._all_items(root)
dependencies = {i: sorted(plan_recovery._dependencies(root, i, all_items)) for i in all_items}
assert 'P9.1' in dependencies['P9.2']
assert {'P9.1', 'P9.2'} <= set(dependencies['P9.3'])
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
recovery = {i: plan_recovery.inspect(root, i) for i in ('P9.1', 'P9.2', 'P9.3')}
assert recovery['P9.1']['allowed'] and recovery['P9.1']['code'] == 'START_ITEM'
assert not recovery['P9.2']['allowed'] and recovery['P9.2']['active_item'] == 'P9.1'
assert not recovery['P9.3']['allowed'] and recovery['P9.3']['active_item'] == 'P9.1'

design_paths = [root / 'plan.md', root / 'roadmap.md', *phases.values(), *specs]
for phase in phases:
    for name in (f'research/{phase}-design.md', f'research/{phase}-design-rag.md',
                 f'artifacts/{phase}-design/examples.md', f'artifacts/{phase}-design-rag/capture.md',
                 f'artifacts/{phase}-design-rag/README.md'):
        if (root / name).is_file():
            design_paths.append(root / name)
digest = hashlib.sha256()
for path in sorted(design_paths, key=lambda p: p.relative_to(root).as_posix()):
    digest.update(path.relative_to(root).as_posix().encode() + b'\0' + path.read_bytes() + b'\0')
assert digest.hexdigest() == snapshot['fingerprint']
authored = {str(p.relative_to(root)): sha(p) for p in design_paths}
changed_authored = [n for n, h in prior['authored_inputs'].items() if authored.get(n) != h]
assert changed_authored == ['plan.md', 'roadmap.md'], changed_authored
added_authored = sorted(set(authored) - set(prior['authored_inputs']))
assert added_authored == ['phases/P9/P9.1.md', 'phases/P9/P9.2.md',
                          'phases/P9/P9.3.md', 'phases/P9/P9.md']
runbook = root / 'P9-RUNBOOK.md'
bound_hash = re.search(r'Его SHA-256: `([a-f0-9]{64})`', phases['P9'].read_text())[1]
verify(runbook, bound_hash)

raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
expected_items = ('P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8')
assert raw.errors == prior['raw_lint']['errors']
assert raw.errors == read(finish_dir / 'validation.json')['raw_lint_errors']
assert len(raw.errors) == 5
expected_warning = (str(phases['P9']) + ': item P9.3: execution input '
                    '«/coverage/fix/proof/validation» — внешний путь '
                    '(host/chat/mAInd/tmp/foreign, PORTABILITY_EXTERNAL_INPUT, plan-portability-v1.md)')
assert raw.warnings == [expected_warning], raw.warnings
verified = {}
for item in expected_items:
    entry = next(r for r in reversed(rows) if r['item_id'] == item and r['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    spec_proof = verify(plan_layout.carrier_path(root, 'item-spec', item_id=item),
                        entry['decision']['terminal_evidence']['spec_sha256'])
    path = root / f'artifacts/{item}/validation.json'
    receipt = read(path)
    receipts = [(path, receipt)]
    if item == 'P7.5':
        extra = path.parent / 'd67-validation.json'
        receipts.append((extra, read(extra)))
    checked = []
    for receipt_path, content in receipts:
        checks = content['checks']
        for check in checks.values() if isinstance(checks, dict) else checks:
            name = check.get('artifact', check.get('carrier', check.get('path')))
            log = repo / name
            if not log.is_file():
                log = receipt_path.parent / name
            checked.append(verify(log, check['sha256']))
    implementation = [verify(repo / name, value) for name, value in receipt.get('implementation', {}).items()]
    sdk = None
    if item in {'P7.7', 'P7.8'}:
        sdk = read(path.parent / 'sdk-readiness-receipt.json')
        verify(path.parent / sdk['validation']['path'], sdk['validation']['sha256'])
        contract_name = 'productionization' if item == 'P7.7' else 'platform-expansion'
        verify(repo / f'docs/contracts/{contract_name}-acceptance.md', sdk['contract_sha256'])
        assert sdk['external'] and all(x in {'pending', 'DEFERRED'} for x in sdk['external'].values())
    verified[item] = {'result': entry['result'], 'spec': spec_proof, 'journal_schema': 'PASS',
                      'terminal_policy': 'PASS', 'checks': checked, 'implementation': implementation,
                      'validation_sha256': sha(path), 'sdk_receipt': sdk,
                      'historical_write_site_codes': 'not asserted'}
assert verified == prior['legacy_evidence']
assert sum(len(v['checks']) for v in verified.values()) == 47

dry = {}
for item in ('P9.1', 'P9.2', 'P9.3'):
    bundle = plan_bundle.model(root, item)
    save(f'{item}-dry-bundle.json', bundle)
    dry[item] = {'manifest_sha256': bundle['manifest_sha256'], 'materialized': False,
                 'routing': routing['items'][item]}
    assert all('/coverage/fix/proof/validation' not in e['path'] for e in bundle['entries'])
    assert not any(r['item_id'] == item for r in rows), item
    assert '**Status:** ⬜ Not started' in (root / f'phases/P9/{item}.state.md').read_text()
producer_readiness = plan_bundle.producer_readiness(root, 'P9.1')
generated = [*plan_item_state.build_states(root, check=True, materialize_successor=False),
             *plan_decisions.build_views(root, check=True), plan_status.build_status(root, check=True)]
checks = {'utc': datetime.now(timezone.utc).isoformat(), 'snapshot': snapshot, 'route': route,
          'finish': finishes[0], 'finish_result_sha256': sha(finish_dir / 'finalize-result.json'),
          'lifecycle': asdict(plan_lifecycle.select(plan_lifecycle.LifecycleInput(audit=True))),
          'phase_inventory': {p: {'items': len(plan_layout.item_spec_paths(root, p)), 'sha256': sha(v)}
                              for p, v in phases.items()},
          'contracts': contracts, 'routing': routing, 'execution_sheet': sheet,
          'supporting_artifacts': support, 'dependency_graph': dependencies,
          'portability_producer_fields': portability_dependencies, 'P9_recovery': recovery,
          'authored_inputs': authored, 'changed_authored': changed_authored, 'added_authored': added_authored,
          'historical_contracts_unchanged': 64, 'legacy_evidence': verified,
          'runbook_binding': {'path': str(runbook.relative_to(repo)), 'sha256': bound_hash},
          'raw_lint': {'errors': raw.errors, 'warnings': raw.warnings, 'accepted_by_D72': 5,
                       'unexpected_errors': [], 'warning_assessment':
                       'P9.3 prose slash enumeration; not a declared compiler/bundle input. Retained, not waived.'},
          'dry_bundles': dry, 'P9.1_producer_readiness': producer_readiness,
          'generated_freshness': {'result': 'PASS', 'checked': len(generated)},
          'supplemental_digests': {str(p.relative_to(repo)): sha(p) for p in
                                  [root / 'execution-sheet.md', runbook,
                                   *root.glob('decisions/D7[2-7]-*.md'),
                                   *finish_dir.glob('*.json'), finish_dir / 'finalize.py']}}
save('candidate.json', snapshot)
save('checks.json', checks)
print(json.dumps({'fingerprint': snapshot['fingerprint'], 'phases': len(phases), 'items': len(specs),
                  'admissions': len(sheet['rows']), 'historical_contracts_unchanged': 64,
                  'changed_authored': changed_authored, 'added_authored': added_authored,
                  'verified_log_hashes': 47, 'raw_lint_errors': 5, 'raw_lint_warnings': len(raw.warnings),
                  'unexpected_errors': [],
                  'dry_bundles': list(dry), 'generated_freshness': 'PASS'}, ensure_ascii=False))
