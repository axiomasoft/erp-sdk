"""Execute P9.2 acceptance predicates against real provider/process evidence."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import re
import runpy

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PREVIOUS = OUT.parent / 'P9.1'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda name: json.loads((OUT / name).read_text())

for prefix in ('grok', 'grok-continue', 'grok-coverage', 'grok-recheck'):
    response = load(prefix + '-response.json')
    capture = load(prefix + '-capture.json')
    request = load(prefix + '-request.json')
    proof = load(prefix + '-proof.json')
    assert response['subtype'] == 'success' and not response['is_error']
    assert response['session_id'] == proof['session_id'] == '0fca62e0-50c1-4178-a43f-37e7ad8b725e'
    assert proof['response_model'] == 'grok-4.7-high' and proof['response_effort'] == 'high'
    assert proof['exact_request_message_blob_ids']
    assert all(r['model_names'] == ['grok-4.7-high'] for r in proof['assistant_provider_metadata'])
    assert not proof['native_session_metadata']['isRunEverything']
    assert set(proof['read_only_tool_names']) <= {'Read', 'Grep', 'Glob', 'LS'}
    assert '--force' not in request['argv'] and request['mode'] == 'ask'
    assert capture['exit_code'] == 0 and capture['product_changes'] == []
    assert capture['request_sha256'] == proof['request_sha256'] == sha(OUT / (prefix + '-request.json'))
    assert capture['stdout_sha256'] == sha(OUT / (prefix + '.stdout.log')) == sha(OUT / (prefix + '-response.json'))
    assert capture['stderr_sha256'] == sha(OUT / (prefix + '.stderr.log'))
    if prefix != 'grok-recheck':
        assert proof['prior_report_direct_reads'] == []

coverage = load('coverage.json')
expected = {p.stem for i in range(1, 9) for p in (ROOT / f'plans/ERP-IMPL/phases/P{i}').glob(f'P{i}.*.md')
            if re.fullmatch(r'P[1-8]\.\d+', p.stem)}
assert len(coverage['entries']) == 64 and {e['item_id'] for e in coverage['entries']} == expected
assert coverage['response_sha256'] == sha(OUT / 'grok-coverage-response.json')
for entry in coverage['entries']:
    assert sha(ROOT / entry['spec']) == entry['spec_sha256']
    assert entry['corroborating_native_tools'] and entry['static_check'] and entry['confidence_and_limits']
    for name, hashes in entry['primary_sha256'].items():
        # Generated plan views are checked by their native owner below.
        if name.startswith('plans/ERP-IMPL/') and (name.endswith('.state.md') or '/bundles/' in name or '/decisions/_' in name
                or name in {'plans/ERP-IMPL/status.md', 'plans/ERP-IMPL/index.md', 'plans/ERP-IMPL/open-questions.md',
                            'plans/ERP-IMPL/findings/INDEX.md'}):
            continue
        assert sha(ROOT / name) == hashes['final_sha256'], name
recheck = load('grok-recheck.json')
assert recheck['verdict'] == 'PASS' and recheck['material_unresolved_defects'] == []
assert recheck['verdict_quote'] in load('grok-recheck-response.json')['result']
assert recheck['raw_response_sha256'] == sha(OUT / 'grok-recheck-response.json')
for name, original in load('recheck-inputs.json')['source_sha256'].items():
    assert sha(ROOT / name) == original

binding = ['workspace-resolve', 'lane-generate', 'lane-format', 'lane-analyze', 'lane-deps-check',
           'lane-test-unit', 'lane-test-sqlite', 'lane-test-pg', 'lane-test-property', 'lane-golden-tax']
extra = ['lint-tests', 'actionlint', 'canary-negative-final', 'backends', 'golden-byte-parity',
         'golden-negative', 'tax-lane-contract', 'shrinking', 'it8-emulator', 'resolver-bench',
         'reporting-perf-fixed', 'tokens', 'pending-gates-final', 'api-final', 'native-task-final',
         'tuf-surrogate-green', 'tuf-canonical-existing', 'canonical-money-after', 'money-repro']
own_paths = {name for f in load('reconciliation.json') for name in f.get('fixed_files', [])}
sdk_stamp = Path('/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin/cache/flutter.version.json')
records = {}
for name in binding + extra:
    record = load(name + '.json')
    assert record['exit_code'] == 0, name
    assert record['toolchain']['version_stamp_sha256'] == sha(sdk_stamp)
    for stream in ('stdout', 'stderr'):
        carrier = record[stream]
        assert sha(ROOT / carrier['path']) == carrier['sha256']
    stale = [path for path, original in record['inputs_sha256'].items() if sha(ROOT / path) != original]
    if name in binding or name in {'api-final', 'native-task-final', 'tuf-surrogate-green',
                                  'tuf-canonical-existing', 'canonical-money-after'}:
        assert not stale, (name, stale)
    else:
        assert set(stale) <= own_paths, (name, stale)
    records[name] = {'record_sha256': sha(OUT / (name + '.json')), 'exit_code': 0,
                     'changed_early_inputs': stale,
                     'affected_revalidation': binding if stale else [],
                     'boundary': 'Fresh whole runbook plus affected TUF checks binds the final tree; early extra checks do not assert PASS on changed TUF source.'}
assert load('tuf-surrogate-red.json')['exit_code'] == 1
for name, counts in [('lane-analyze', [24]), ('lane-format', [24]), ('lane-test-unit', [21, 3]),
                     ('lane-test-sqlite', [5]), ('lane-test-pg', [5]), ('lane-test-property', [4]), ('lane-golden-tax', [1])]:
    log = (ROOT / load(name + '.json')['stdout']['path']).read_text()
    selected = [int(n) for n in re.findall(r'RUNNING \(in (\d+) packages\)', log)]
    assert selected == counts, (name, selected, counts)
    if 'test' in name or 'golden' in name:
        assert 'All tests passed!' in log and 'No tests ran' not in log

# Reuse only the unchanged critical coverage surface and raw passing profiles.
prior = json.loads((PREVIOUS / 'validation.json').read_text())
final_inputs = load('lane-test-property.json')['inputs_sha256']
prefixes = tuple('packages/' + name + '/' for name in ('axioma_data', 'axioma_authz', 'axioma_tax',
                                                      'axioma_finance', 'axioma_fiscal', 'axioma_receipt'))
prior_inputs = prior['verification_run']['inputs_sha256']
critical = {name: h for name, h in prior_inputs.items() if name.startswith(prefixes)}
assert critical == {name: h for name, h in final_inputs.items() if name.startswith(prefixes)}
profiles = json.loads((PREVIOUS / 'coverage-profiles.json').read_text())
for name, original in profiles['sha256'].items():
    assert sha(ROOT / name) == original
metrics = json.loads((PREVIOUS / 'critical-coverage-merged.json').read_text())
assert len(metrics) == 6 and all(r['pass'] and r['threshold'] == 90 and r['hit'] * 100 >= r['found'] * 90 for r in metrics.values())

runpy.run_path(str(OUT / 'task_check.py'))
runpy.run_path(str(OUT / 'preservation.py'), run_name='__main__')
report = (ROOT / 'plans/ERP-IMPL/findings/P9.2-grok-audit.md').read_text()
assert all('| ' + item + ' |' in report for item in expected)
assert all(term in report for term in ('unverified', 'pending', 'synthetic', 'не новые полные аудиты', 'Material unresolved defects: empty'))
proof_paths = [OUT / (name + '.json') for name in binding + extra]
proof_paths += [OUT / name for name in ('coverage.json', 'fixes.json', 'preservation.json', 'grok-recheck.json',
                                      'grok-proof.json', 'grok-coverage-proof.json', 'grok-recheck-proof.json', 'task-checks.json')]
result = {'schema_version': 'p92-acceptance-predicates/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
          'exit_code': 0, 'predicates': {k: 'PASS' for k in ('native_grok_proof_and_independence', '64_id_coverage',
           'finding_reconciliation_and_delta_recheck', 'binding_runbook', 'affected_rechecks', 'final_input_freshness',
           'critical_coverage_hash_reuse', 'preservation', 'native_views_bundle_lint')},
          'checks': records, 'critical_coverage_reused': metrics,
          'unchanged_critical_input_sha256': critical,
          'proof_sha256': {str(p.relative_to(ROOT)): sha(p) for p in proof_paths}}
(OUT / 'verification.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'acceptance': 'PASS', 'IDs': 64, 'checks': len(records), 'foreign_mutations': [], 'new_lint_errors': 0}))
