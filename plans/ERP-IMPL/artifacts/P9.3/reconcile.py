"""Verify immutable producer evidence and reconcile the final P9 SDK inputs.

This is an acceptance verifier, not a third product audit or a Task writer.
"""
from pathlib import Path
from datetime import datetime, timezone
import gzip
import hashlib
import json
import os
import platform
import re
import sqlite3
import subprocess

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'
PREVIOUS = {i: OUT.parent / i for i in ('P9.1', 'P9.2')}
SDK = Path('/home/vostrikov/.cache/erp-sdk/flutter-3.47.3')
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda p: json.loads(p.read_text())
write = lambda n, v: (OUT / n).write_text(json.dumps(v, ensure_ascii=False, indent=2) + '\n')


def generated(name):
    return name.startswith('plans/ERP-IMPL/') and (
        name.endswith('.state.md') or '/bundles/' in name or '/decisions/_' in name
        or name in {'plans/ERP-IMPL/status.md', 'plans/ERP-IMPL/index.md',
                    'plans/ERP-IMPL/open-questions.md', 'plans/ERP-IMPL/findings/INDEX.md'})


def record(path):
    r = load(path)
    assert r['exit_code'] == 0, path
    assert r['toolchain']['version_stamp_sha256'] == sha(SDK / 'bin/cache/flutter.version.json')
    for key, value in r.get('environment', {}).items():
        assert os.environ.get(key) == value, (path, key)
    for stream in ('stdout', 'stderr'):
        carrier = r[stream]
        raw = (ROOT / carrier['path']).read_bytes()
        if carrier.get('encoding') == 'gzip':
            raw = gzip.decompress(raw)
        assert hashlib.sha256(raw).hexdigest() == carrier['sha256'], (path, stream)
    return r


def main():
    env = os.environ.copy()
    env['PATH'] = str(SDK / 'bin') + ':' + env['PATH']
    old_env = load(PREVIOUS['P9.1'] / 'environment.json')
    flutter = json.loads(subprocess.check_output(['flutter', '--version', '--machine'], env=env))
    assert platform.platform() == old_env['os'] and platform.machine() == old_env['machine']
    assert all(flutter.get(k) == v for k, v in old_env['flutter'].items())
    assert flutter['flutterRoot'] == str(SDK)
    dart = subprocess.run(['dart', '--version'], env=env, capture_output=True, text=True, check=True)
    assert '3.13.3' in dart.stdout + dart.stderr
    # Only the local synthetic fixture, with the already published test password.
    pg_env = env.copy()
    pg_env['PGPASSWORD'] = 'axioma_local_test'
    pg = subprocess.check_output(['psql', '-h', '127.0.0.1', '-p', '55452', '-U', 'axioma_test',
        '-d', 'axioma_data_test', '-At', '-c',
        'SELECT current_setting(\'server_version\'), current_database(), current_user'], env=pg_env).decode().strip()
    assert pg.startswith('16.') and pg.endswith('|axioma_data_test|axioma_test'), pg
    container = json.loads(subprocess.check_output(['docker', 'inspect', 'axioma_data_parity-postgres-1']))[0]
    started = datetime.fromisoformat(container['State']['StartedAt'][:26] + '+00:00')
    earliest = datetime.fromisoformat(load(PREVIOUS['P9.1'] / 'workspace-green.json')['start_utc'])
    assert container['State']['Running'] and started < earliest
    assert container['Config']['Image'] == 'postgres:16-alpine'
    assert container['NetworkSettings']['Ports']['5432/tcp'] == [{'HostIp': '127.0.0.1', 'HostPort': '55452'}]
    write('environment.json', {'os': platform.platform(), 'machine': platform.machine(),
        'flutter': flutter, 'dart_version': (dart.stdout + dart.stderr).strip(),
        'version_stamp_sha256': sha(SDK / 'bin/cache/flutter.version.json'),
        'local_pg_identity': pg, 'fixture': 'local synthetic test instance; production not contacted',
        'same_environment_as': 'plans/ERP-IMPL/artifacts/P9.1/environment.json',
        'pg_continuity': {'container_id': container['Id'], 'image_id': container['Image'],
            'image': container['Config']['Image'], 'started_at': container['State']['StartedAt'],
            'running_before_P9_1': True, 'port': '127.0.0.1:55452'},
        'correction': 'P9.2 handoff PG17 prose was inaccurate; actual unchanged fixture is PostgreSQL 16.14. P9.3 reruns PG lane.'})

    proofs = {}
    for item, directory in PREVIOUS.items():
        validation = load(directory / 'validation.json')
        checkpoint = load(directory / 'checkpoint.json')
        assert checkpoint['validation_sha256'] == sha(directory / 'validation.json')
        assert checkpoint['terminal_sha256'] == sha(directory / 'terminal-event.json')
        assert validation['write_site']['pre_mutation'] == validation['write_site']['pre_final'] == 'allow'
        assert load(directory / 'terminal-event.json')['result'] == 'closed-green'
        assert set(validation['verification']['predicates'].values()) == {'PASS'}
        for group in (validation['proof_sha256'], validation['verification']['proof_sha256']):
            for name, original in group.items():
                assert sha(ROOT / name) == original, name
                proofs[name] = original
        proofs[str((directory / 'validation.json').relative_to(ROOT))] = sha(directory / 'validation.json')

    # Bind the saved Grok metadata to the native database instead of attesting it ourselves.
    native = []
    for prefix in ('grok', 'grok-continue', 'grok-coverage', 'grok-recheck'):
        directory = PREVIOUS['P9.2']
        proof = load(directory / (prefix + '-proof.json'))
        request = load(directory / (prefix + '-request.json'))
        response = load(directory / (prefix + '-response.json'))
        capture = load(directory / (prefix + '-capture.json'))
        db = Path(proof['source_database'])
        conn = sqlite3.connect('file:' + str(db) + '?mode=ro', uri=True)
        meta = json.loads(bytes.fromhex(conn.execute('SELECT value FROM meta WHERE key=?', ('0',)).fetchone()[0]))
        assert meta['agentId'] == proof['session_id'] == response['session_id']
        assert not meta['isRunEverything']
        assert proof['response_model'] == 'grok-4.7-high' and proof['response_effort'] == 'high'
        assert response['subtype'] == 'success' and not response['is_error']
        assert capture['exit_code'] == 0 and not capture['product_changes']
        assert request['mode'] == 'ask' and '--force' not in request['argv']
        assert proof['request_sha256'] == capture['request_sha256'] == sha(directory / (prefix + '-request.json'))
        assert capture['stdout_sha256'] == sha(directory / (prefix + '.stdout.log')) == sha(directory / (prefix + '-response.json'))
        assert capture['stderr_sha256'] == sha(directory / (prefix + '.stderr.log'))
        for blob_id in proof['exact_request_message_blob_ids']:
            message = json.loads(conn.execute('SELECT data FROM blobs WHERE id=?', (blob_id,)).fetchone()[0])
            content = message['content']
            text = content if isinstance(content, str) else '\n'.join(b.get('text', '') for b in content if isinstance(b, dict))
            assert message['role'] == 'user' and request['argv'][-1] in text
        tools = {}
        for row in proof['assistant_provider_metadata']:
            raw = conn.execute('SELECT data FROM blobs WHERE id=?', (row['blob_id'],)).fetchone()[0]
            assert hashlib.sha256(raw).hexdigest() == row['blob_sha256']
            message = json.loads(raw)
            assert message['role'] == 'assistant'
            models = set()
            for block in message.get('content', []):
                if not isinstance(block, dict):
                    continue
                model = block.get('providerOptions', {}).get('cursor', {}).get('modelName')
                if model:
                    models.add(model)
                if block.get('type') == 'tool-call':
                    tools[block['toolCallId']] = {'tool_name': block['toolName'],
                        'tool_call_id': block['toolCallId'], 'args': block['args']}
            assert models == {'grok-4.7-high'}
        # Some tool-only messages carry no model metadata; verify their actual bytes too.
        for _, raw in conn.execute('SELECT id,data FROM blobs'):
            try:
                message = json.loads(raw)
            except (ValueError, UnicodeDecodeError):
                continue
            if not isinstance(message, dict) or message.get('role') != 'assistant':
                continue
            for block in message.get('content', []):
                if isinstance(block, dict) and block.get('type') == 'tool-call':
                    tools[block['toolCallId']] = {'tool_name': block['toolName'],
                        'tool_call_id': block['toolCallId'], 'args': block['args']}
        assert proof['provider_tool_calls']
        for call in proof['provider_tool_calls']:
            assert tools[call['tool_call_id']] == call
            assert call['tool_name'] in {'Read', 'Grep', 'Glob', 'LS'}
            if prefix != 'grok-recheck':
                assert not any(n in str(call['args']) for n in
                    ('P9.1-sol-audit.md', 'P9.1/coverage.json', 'P9.1/fixes.json', 'P9.1/validation.json'))
        conn.close()
        native.append({'request': prefix, 'source_database': str(db), 'session_id': proof['session_id'],
            'native_assistant_records_checked': len(proof['assistant_provider_metadata']),
            'read_only_operations_checked': len(proof['provider_tool_calls']),
            'proof_sha256': sha(directory / (prefix + '-proof.json')), 'verdict': 'PASS'})
    write('provider-proof-recheck.json', {'schema_version': 'p93-native-grok-proof-recheck/v1',
        'checks': native, 'method': 'read-only native Cursor metadata, exact prompts, blob hashes and tool arguments; no new model call'})

    fixes1 = load(PREVIOUS['P9.1'] / 'fixes.json')['source_fixes']
    fixes2 = load(PREVIOUS['P9.2'] / 'fixes.json')['source_fixes']
    later = {r['path']: r for r in fixes2}
    fix_union = []
    for row in fixes1:
        name = row['path']
        current = sha(ROOT / name)
        if current != row['after_sha256']:
            assert name in later and later[name]['before_sha256'] == row['after_sha256']
            assert later[name]['after_sha256'] == current
        assert row['findings'] and any(c['exit_code'] == 0 for c in row['checks'])
        fix_union.append({'producer': 'P9.1', **row, 'current_sha256': current,
            'disposition': 'superseded-by-P9.2-G-5-comment' if name in later else 'unchanged'})
    for row in fixes2:
        assert sha(ROOT / row['path']) == row['after_sha256']
        fix_union.append({'producer': 'P9.2', **row, 'current_sha256': row['after_sha256'], 'disposition': 'unchanged'})
    recheck = load(PREVIOUS['P9.2'] / 'grok-recheck.json')
    assert recheck['material_unresolved_defects'] == [] and recheck['verdict'] == 'PASS'
    assert recheck['verdict_quote'] in load(PREVIOUS['P9.2'] / 'grok-recheck-response.json')['result']
    assert recheck['raw_response_sha256'] == sha(PREVIOUS['P9.2'] / 'grok-recheck-response.json')
    write('fix-reconciliation.json', {'schema_version': 'p93-fix-reconciliation/v1', 'entries': fix_union,
        'sol_findings': load(PREVIOUS['P9.1'] / 'findings-map.json'),
        'grok_findings': load(PREVIOUS['P9.2'] / 'reconciliation.json'),
        'material_unresolved_defects': [], 'product_changes_in_P9_3': []})

    coverages = {i: load(p / 'coverage.json')['entries'] for i, p in PREVIOUS.items()}
    expected = {p.stem for i in range(1, 9) for p in (PLAN / f'phases/P{i}').glob(f'P{i}.*.md')
        if re.fullmatch(r'P[1-8]\.\d+', p.stem)}
    assert len(expected) == 64
    result = {}
    for item, entries in coverages.items():
        assert len(entries) == len({e['item_id'] for e in entries}) == 64
        assert {e['item_id'] for e in entries} == expected
        for entry in entries:
            assert sha(ROOT / entry['spec']) == entry['spec_sha256']
            superseded = {}
            for name, value in entry['primary_sha256'].items():
                original = value['final_sha256'] if isinstance(value, dict) else value
                if generated(name):
                    continue
                current = sha(ROOT / name)
                if current != original:
                    assert item == 'P9.1' and name in later
                    assert current == later[name]['after_sha256']
                    superseded[name] = {'reviewed_sha256': original, 'current_sha256': current,
                        'revalidation': 'P9.2 final runbook and Grok delta recheck'}
            if item == 'P9.2':
                assert entry['corroborating_native_tools'] and entry['static_check'] and entry['confidence_and_limits']
            result.setdefault(entry['item_id'], {})[item] = {'entry': entry,
                'reused_static_review': True, 'superseded_inputs': superseded}
    write('coverage-reconciliation.json', {'schema_version': 'p93-coverage-reconciliation/v1',
        'union': sorted(expected), 'intersection': sorted(expected), 'missing': [], 'entries': result,
        'limits': 'Grok static review; runtime PASS belongs to executed root commands. Historical P8.2-P8.6 owner invocation remains unknown; external outcomes remain pending.'})

    checks = {}
    directory = PREVIOUS['P9.2']
    binding = ['workspace-resolve'] + ['lane-' + s for s in ('generate', 'format', 'analyze',
        'deps-check', 'test-unit', 'test-sqlite', 'test-pg', 'test-property', 'golden-tax')]
    # Entire product/test/tool/config inventory must match for the ten binding commands.
    current_inputs = record(directory / 'lane-test-property.json')['inputs_sha256']
    for name, original in current_inputs.items():
        assert sha(ROOT / name) == original, name
    observed = {}
    for d in ('packages', 'contracts', 'examples', 'tools', 'tool', '.github'):
        for p in (ROOT / d).rglob('*'):
            if p.is_file() and not any(part in {'.dart_tool', 'build', '.git', '__pycache__'} for part in p.parts):
                observed[p.relative_to(ROOT).as_posix()] = sha(p)
    for n in ('pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml', 'versions.yaml'):
        observed[n] = sha(ROOT / n)
    assert observed == current_inputs, 'Added/deleted product inputs invalidate reuse'
    for check_id in load(directory / 'verification.json')['checks']:
        r = record(directory / (check_id + '.json'))
        changed = [n for n, h in r['inputs_sha256'].items() if sha(ROOT / n) != h]
        if check_id in binding or check_id in {'api-final', 'tuf-surrogate-green',
                'tuf-canonical-existing', 'canonical-money-after'}:
            assert not changed, (check_id, changed)
        else:
            assert set(changed) <= set(later), (check_id, changed)
        # Extra commands do not consume TUF/comment inputs. Their actual consumed inputs
        # are unchanged; whole-inventory changes are accounted for by binding reruns.
        checks[check_id] = {'record': str((directory / (check_id + '.json')).relative_to(ROOT)),
            'record_sha256': sha(directory / (check_id + '.json')), 'exit_code': 0,
            'disposition': 'reused-product-evidence' if check_id != 'native-task-final' else 'historical-only-native-rerun-required',
            'inventory_delta': changed, 'delta_owner': 'P9.2 TUF regression/whole-runbook' if changed else None}
    for name, counts in [('lane-analyze', [24]), ('lane-format', [24]), ('lane-test-unit', [21, 3]),
            ('lane-test-sqlite', [5]), ('lane-test-pg', [5]), ('lane-test-property', [4]), ('lane-golden-tax', [1])]:
        log = (ROOT / record(directory / (name + '.json'))['stdout']['path']).read_text()
        assert [int(n) for n in re.findall(r'RUNNING \(in (\d+) packages\)', log)] == counts
        if 'test' in name or 'golden' in name:
            assert 'All tests passed!' in log and 'No tests ran' not in log
    for name in ('tuf-delta', 'pending-external', 'lane-test-pg'):
        r = record(OUT / (name + '.json'))
        assert r['inputs_sha256'] == current_inputs
        checks[name] = {'record': str((OUT / (name + '.json')).relative_to(ROOT)),
            'record_sha256': sha(OUT / (name + '.json')), 'exit_code': 0, 'disposition': 'actual-P9.3'}
    # Six critical coverage profiles and their measured source/config inputs stay unchanged.
    metrics = load(PREVIOUS['P9.1'] / 'critical-coverage-merged.json')
    assert len(metrics) == 6 and all(r['pass'] and r['threshold'] == 90 and r['hit'] * 100 >= r['found'] * 90 for r in metrics.values())
    profiles = load(PREVIOUS['P9.1'] / 'coverage-profiles.json')
    for name, original in profiles['sha256'].items():
        assert sha(ROOT / name) == original
    prior_inputs = load(PREVIOUS['P9.1'] / 'validation.json')['verification_run']['inputs_sha256']
    prefixes = tuple('packages/' + n + '/' for n in metrics)
    assert {n: h for n, h in prior_inputs.items() if n.startswith(prefixes)} == {
        n: h for n, h in current_inputs.items() if n.startswith(prefixes)}
    write('reuse.json', {'schema_version': 'p93-hash-bound-reuse/v1', 'checks': checks,
        'binding_commands': binding, 'current_product_inputs_sha256': current_inputs,
        'critical_coverage_reused': metrics, 'coverage_profiles_sha256': profiles['sha256'],
        'environment': 'environment.json', 'unknown_binding_checks': [],
        'not_rerun': 'Whole runbook has unchanged source/test/tool/config and environment; native Task is rechecked separately.'})
    write('producer-verification.json', {'schema_version': 'p93-producer-verification/v1',
        'checked_at': datetime.now(timezone.utc).isoformat(), 'exit_code': 0,
        'predicates': {k: 'PASS' for k in ('producer_hashes', 'native_grok_proof', 'independence',
            '64_id_union_intersection', 'fix_chain_recheck', 'binding_runbook_reuse',
            'current_TUF_delta', 'pending_external_refusal', 'critical_coverage_reuse', 'source_environment')},
        'proof_sha256': proofs, 'product_inputs': len(current_inputs), 'binding_commands': len(binding)})
    print(json.dumps({'acceptance': 'PASS', 'IDs': 64, 'binding_commands_validated': 10,
        'binding_commands_reused': 9, 'binding_commands_rerun': 1,
        'fresh_checks': 3, 'native_grok_proof': 'PASS', 'product_inputs': len(current_inputs)}))


if __name__ == '__main__':
    main()
