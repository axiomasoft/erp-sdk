"""Verify actual P9.1 inputs/logs and record only hash-bound reusable checks."""
from pathlib import Path
from datetime import datetime, timezone
import gzip
import hashlib
import json
import os
import platform
import subprocess

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PREVIOUS = OUT.parent / 'P9.1'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()


def main():
    validation = json.loads((PREVIOUS / 'validation.json').read_text())
    checkpoint = json.loads((PREVIOUS / 'checkpoint.json').read_text())
    assert checkpoint['validation_sha256'] == sha(PREVIOUS / 'validation.json')
    assert checkpoint['terminal_sha256'] == sha(PREVIOUS / 'terminal-event.json')
    for name, original in validation['verification']['proof_sha256'].items():
        assert sha(ROOT / name) == original, name
    prior_environment = json.loads((PREVIOUS / 'environment.json').read_text())
    sdk = Path('/home/vostrikov/.cache/erp-sdk/flutter-3.47.3')
    env = os.environ.copy()
    env['PATH'] = str(sdk / 'bin') + ':' + env['PATH']
    assert prior_environment['os'] == platform.platform()
    assert prior_environment['machine'] == platform.machine()
    current_flutter = json.loads(subprocess.check_output(['flutter', '--version', '--machine'], env=env))
    assert current_flutter.get('flutterRoot') == str(sdk)
    assert all(current_flutter.get(k) == v for k, v in prior_environment['flutter'].items())
    late = validation['verification']['late_input_recheck_binding']
    checks = {}
    for check_id in validation['verification']['checks']:
        record_path = PREVIOUS / (check_id + '.json')
        record = json.loads(record_path.read_text())
        assert record['exit_code'] == 0
        assert record['toolchain']['version_stamp_sha256'] == sha(sdk / 'bin/cache/flutter.version.json')
        for key, val in record.get('environment', {}).items():
            assert env.get(key) == val, (check_id, key)
        for stream in ('stdout', 'stderr'):
            carrier = record[stream]
            raw = (ROOT / carrier['path']).read_bytes()
            if carrier.get('encoding') == 'gzip':
                raw = gzip.decompress(raw)
            assert hashlib.sha256(raw).hexdigest() == carrier['sha256']
        changed = []
        replacements = {}
        for name, original in record['inputs_sha256'].items():
            current = sha(ROOT / name)
            if current == original:
                continue
            if name in late:
                replacement = json.loads((PREVIOUS / (late[name] + '.json')).read_text())
                if replacement['exit_code'] == 0 and replacement['inputs_sha256'][name] == current:
                    replacements[name] = late[name]
                    continue
            changed.append(name)
        checks[check_id] = {'record': str(record_path.relative_to(ROOT)),
                            'record_sha256': sha(record_path),
                            'exit_code': record['exit_code'],
                            'disposition': 'reuse' if not changed else 'stale',
                            'changed_inputs': changed, 'affected_replacements': replacements,
                            'stdout': record['stdout'], 'stderr': record['stderr']}
    result = {'schema_version': 'p92-hash-bound-reuse/v1',
              'checked_at': datetime.now(timezone.utc).isoformat(),
              'predecessor_checkpoint_sha256': sha(PREVIOUS / 'checkpoint.json'),
              'predecessor_validation_sha256': sha(PREVIOUS / 'validation.json'),
              'environment': {'os': platform.platform(), 'machine': platform.machine(), 'flutter': current_flutter},
              'checks': checks}
    (OUT / 'reuse.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'checks': len(checks), 'stale': {k:v['changed_inputs'] for k,v in checks.items() if v['disposition'] == 'stale'}}))


if __name__ == '__main__':
    main()
