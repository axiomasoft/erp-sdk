"""Rerun stale predecessors through the original checks with P9.2 outputs."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PREVIOUS = OUT.parent / 'P9.1'


def main():
    reuse = json.loads((OUT / 'reuse.json').read_text())
    provenance = []
    for name in ('canary_negative.py', 'golden_pair.py', 'token_generation.py', 'pending_gates.py'):
        source = PREVIOUS / name
        text = source.read_text().replace('artifacts/P9.1', 'artifacts/P9.2')
        (OUT / name).write_text(text)
        provenance.append({'path': str((OUT / name).relative_to(ROOT)),
                           'copied_from': str(source.relative_to(ROOT)),
                           'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
                           'change': 'Only the golden output directory is relocated to P9.2.' if name == 'golden_pair.py' else 'Byte-identical helper.'})
    (OUT / 'helper-provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
    failed = []
    for name, disposition in reuse['checks'].items():
        if disposition['disposition'] != 'stale':
            continue
        argv = json.loads((PREVIOUS / (name + '.json')).read_text())['argv']
        argv = [arg.replace('artifacts/P9.1', 'artifacts/P9.2') for arg in argv]
        print('Checking ' + name, flush=True)
        code = subprocess.run([sys.executable, str(OUT / 'run_check.py'), name, '--', *argv], cwd=ROOT).returncode
        if code:
            failed.append(name)
    print(json.dumps({'failed': failed}), flush=True)
    return bool(failed)


if __name__ == '__main__':
    sys.exit(main())
