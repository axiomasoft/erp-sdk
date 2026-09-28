"""Capture native read-only reviewer requests and unmodified provider responses."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inventory():
    names = subprocess.check_output(
        ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], cwd=ROOT,
    ).decode().split('\0')
    return {name: sha(ROOT / name) for name in sorted(set(names))
            if name and (ROOT / name).is_file() and not name.startswith('.codex/state/')
            and not name.startswith('plans/ERP-IMPL/artifacts/P9.2/')}


def write(name, data):
    (OUT / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')


def main():
    stage = sys.argv[1] if len(sys.argv) > 1 else 'first'
    before = inventory()
    if stage == 'baseline':
        write('baseline.json', {
            'schema_version': 'p92-baseline/v1',
            'captured_at': datetime.now(timezone.utc).isoformat(),
            'head': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT).decode().strip(),
            'status': subprocess.check_output(['git', 'status', '--porcelain=v1', '-z'], cwd=ROOT).decode().split('\0'),
            'file_sha256': before,
            'staged_patch_sha256': hashlib.sha256(subprocess.check_output(['git', 'diff', '--cached', '--binary'], cwd=ROOT)).hexdigest(),
        })
        print(json.dumps({'baseline_files': len(before)}), flush=True)
        return
    if stage == 'first':
        prompt = 'Выполни независимый read-only аудит принятого SDK scope ERP-IMPL P1–P8. Прочитай AGENTS.md, CLAUDE.md, plans/ERP-IMPL/phases/P9/P9.md и раздел «Первый prompt Grok» в plans/ERP-IMPL/P9-RUNBOOK.md. Следуй этому prompt; не меняй файлы и не исполняй Task lifecycle. Верни самостоятельный полный отчёт с coverage и evidence.'
        prefix = 'grok'
    else:
        prompt = (OUT / (stage + '-prompt.txt')).read_text()
        prefix = 'grok-' + stage
    argv = ['agent', '--workspace', str(ROOT), '--model', 'grok-4.7-high',
            '--mode', 'ask', '--print', '--output-format', 'json', prompt]
    if len(sys.argv) > 2:
        argv[1:1] = ['--resume', sys.argv[2]]
    env = os.environ.copy()
    env['PATH'] = '/home/vostrikov/.cache/erp-sdk/flutter-3.47.3/bin:' + env['PATH']
    (OUT / (prefix + '-prompt.txt')).write_text(prompt + '\n')
    request = {'schema_version': 'p92-native-reviewer-request/v1',
               'requested_at': datetime.now(timezone.utc).isoformat(),
               'argv': argv, 'version': subprocess.check_output(['agent', '--version']).decode().strip(),
               'mode': 'ask', 'requested_model': 'grok-4.7-high',
               'input_sha256': before, 'prompt_sha256': sha(OUT / (prefix + '-prompt.txt'))}
    write(prefix + '-request.json', request)
    print(json.dumps({'stage': stage, 'started_at': request['requested_at'], 'inputs': len(before)}), flush=True)
    with (OUT / (prefix + '.stdout.log')).open('wb') as stdout, (OUT / (prefix + '.stderr.log')).open('wb') as stderr:
        result = subprocess.run(argv, cwd=ROOT, env=env, stdout=stdout, stderr=stderr)
    after = inventory()
    changed = [name for name in sorted(before.keys() | after.keys()) if before.get(name) != after.get(name)]
    metadata = {'schema_version': 'p92-native-reviewer-capture/v1',
                'finished_at': datetime.now(timezone.utc).isoformat(), 'exit_code': result.returncode,
                'request_sha256': sha(OUT / (prefix + '-request.json')),
                'stdout_sha256': sha(OUT / (prefix + '.stdout.log')),
                'stderr_sha256': sha(OUT / (prefix + '.stderr.log')),
                'product_changes': changed, 'after_input_sha256': after}
    write(prefix + '-capture.json', metadata)
    raw = (OUT / (prefix + '.stdout.log')).read_bytes()
    try:
        response = json.loads(raw)
    except (ValueError, UnicodeDecodeError):
        print(json.dumps({'exit_code': result.returncode, 'raw_bytes': len(raw), 'json': False, 'changes': changed}), flush=True)
        return
    (OUT / (prefix + '-response.json')).write_bytes(raw)
    print(json.dumps({'exit_code': result.returncode, 'raw_bytes': len(raw), 'response_keys': list(response), 'changes': changed}), flush=True)


if __name__ == '__main__':
    main()
