"""Execute actual P9.1 acceptance predicates; this does not close the item."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib, json, gzip, runpy, re
from task import plan_bundle, plan_item_state, plan_status, plan_decisions

root = Path(__file__).resolve().parents[4]
out = Path(__file__).resolve().parent
plan = root/'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
runpy.run_path(str(out/'task_verify.py'))
checks = ['workspace-green', 'core-boundaries-final', 'core-coverage-final', 'lint-tests',
          'api-final', 'actionlint', 'canary-negative-final', 'backends', 'golden-byte-parity',
          'golden-negative', 'tax-lane-contract', 'shrinking', 'it8-emulator', 'resolver-bench',
          'reporting-perf-fixed', 'tokens', 'pdp-final-aot', 'pending-gates-final',
          'authz-control-plane', 'fiscal-native-boundary-green', 'late-tests-final',
          'late-analysis-final', 'late-format-final', 'critical-coverage-passing', 'task-views-green']
records = {}
for name in checks:
    result = json.loads((out/(name+'.json')).read_text())
    assert result['exit_code'] == 0, name
    for stream in ('stdout', 'stderr'):
        carrier = result[stream]
        path = root/carrier['path']
        raw = gzip.decompress(path.read_bytes()) if carrier.get('encoding') == 'gzip' else path.read_bytes()
        assert hashlib.sha256(raw).hexdigest() == carrier['sha256'], (name, stream)
    records[name] = result

late = {'packages/axioma_core/test/unit/middleware_chain_test.dart': 'core-boundaries-final',
        'packages/axioma_authz/test/storage_test.dart': 'authz-control-plane',
        'packages/axioma_authz/test/builtin_bootstrap_test.dart': 'authz-control-plane',
        'packages/axioma_finance/test/fx_policy_test.dart': 'late-tests-final',
        'packages/axioma_fiscal/test/integration/atol_marking_test.dart': 'fiscal-native-boundary-green',
        'packages/axioma_fiscal/test/integration/atol_synthetic_abi_test.dart': 'late-tests-final',
        'packages/axioma_fiscal/test/fixtures/synthetic_atol.c': 'late-tests-final'}
base = records['workspace-green']['inputs_sha256']
for name, original in base.items():
    current = sha(root/name)
    if current != original:
        assert name in late, 'Stale binding product input: '+name
        assert records[late[name]]['inputs_sha256'][name] == current
for name, check in late.items():
    assert records[check]['inputs_sha256'][name] == sha(root/name), (name, check)
# Both SDK inputs and ABI fixture are bound; the extra shell tools are captured.
sdk = Path('/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin/cache/flutter.version.json')
assert all(r['toolchain']['version_stamp_sha256'] == sha(sdk) for r in records.values())
coverage = json.loads((out/'coverage.json').read_text())
ids = {e['item_id'] for e in coverage['entries']}
assert len(ids) == len(coverage['entries']) == 64
expected = {p.stem for i in range(1,9) for p in (plan/'phases'/f'P{i}').glob(f'P{i}.*.md') if re.fullmatch(r'P[1-8]\.\d+', p.stem)}
assert ids == expected, (ids-expected, expected-ids)
for entry in coverage['entries']:
    assert entry['spec_sha256'] == sha(root/entry['spec'])
    assert entry['primary_sha256'] and not entry['path_corrections_needed']
    for name, original in entry['primary_sha256'].items():
        assert sha(root/name) == original, name
    for check in entry['current_checks']:
        assert json.loads((out/(check+'.json')).read_text())['exit_code'] == 0, check
metrics = json.loads((out/'critical-coverage-merged.json').read_text())
assert len(metrics) == 6 and all(r['pass'] and r['threshold'] == 90 and r['hit']*100 >= r['found']*90 for r in metrics.values())
profiles = json.loads((out/'coverage-profiles.json').read_text())
assert 'fiscal-native-boundary' not in profiles['profiles']
for name, original in profiles['sha256'].items():
    assert sha(root/name) == original
fixes = json.loads((out/'fixes.json').read_text())
for fix in fixes['source_fixes']:
    assert sha(root/fix['path']) == fix['after_sha256'], fix['path']
    assert fix['findings'] and any(c['exit_code'] == 0 for c in fix['checks'])
preservation = json.loads((out/'preservation.json').read_text())
assert preservation['foreign_mutations'] == [] and preservation['baseline_files'] == 3205
for name, original in preservation['preserved_sha256'].items():
    assert sha(root/name) == original
assert preservation['brief_owner_prefix_unchanged']
report = (plan/'findings/P9.1-sol-audit.md').read_text()
assert all(f'| {i} |' in report for i in ids)
assert all(f'F{i:03}' in report for i in range(1,11))
assert all(term in report for term in ('unverified', 'pending', 'synthetic', 'SIGBUS', 'Grok ещё не вызывался'))
plan_decisions.build_views(plan, check=True)
plan_item_state.build_states(plan, item_id='P9.1', check=True)
plan_status.build_status(plan, check=True)
plan_bundle.build(plan, 'P9.1', check=True)
proofs = {str(p.relative_to(root)): sha(p) for p in out.rglob('*') if p.is_file()
          and '__pycache__' not in p.parts and p.name not in {'verification.json', 'validation.json'}
          and not p.name.startswith('verify-acceptance.')}
result = {'schema_version': 'p91-acceptance-predicates/v1',
          'checked_at': datetime.now(timezone.utc).isoformat(), 'exit_code': 0,
          'predicates': {'binding_runbook': 'PASS', 'affected_rechecks': 'PASS', '64_id_coverage': 'PASS',
                         'source_and_environment_freshness': 'PASS', 'H10': 'PASS', 'fix_manifest': 'PASS',
                         'preservation': 'PASS', 'report_limits': 'PASS', 'native_views_bundle_lint': 'PASS'},
          'checks': checks, 'critical_coverage': metrics, 'late_input_recheck_binding': late,
          'proof_sha256': proofs}
(out/'verification.json').write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
print(json.dumps({'acceptance': 'PASS', 'checked_at': result['checked_at'], 'IDs': 64,
                  'checks': len(checks), 'foreign_mutations': [], 'new_lint_errors': 0}))
