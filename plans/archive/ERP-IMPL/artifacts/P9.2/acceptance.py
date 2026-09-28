"""Execute the complete binding P9 runbook on the final SDK tree."""
from pathlib import Path
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent


def main():
    checks = [('workspace-resolve', ['flutter', 'pub', 'get', '--enforce-lockfile'])]
    for lane in ('generate', 'format', 'analyze', 'deps:check', 'test:unit',
                 'test:sqlite', 'test:pg', 'test:property', 'golden:tax'):
        checks.append(('lane-' + lane.replace(':', '-'), ['dart', 'run', 'melos', 'run', lane, '--no-select']))
    for name, argv in checks:
        print('Running ' + name, flush=True)
        code = subprocess.run([sys.executable, str(OUT / 'run_check.py'), name, '--', *argv], cwd=ROOT).returncode
        if code:
            print(json.dumps({'failed': name}), flush=True)
            return code
    print(json.dumps({'binding_runbook': 'PASS', 'checks': [name for name, _ in checks]}), flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
