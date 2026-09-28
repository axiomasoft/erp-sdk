"""Prove preservation of the admitted dirty tree; retain our navigation delta."""
from pathlib import Path
from datetime import datetime, timezone
import difflib
import hashlib
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
NAV = {'plans/ERP-IMPL/handoff.md': 'handoff.md',
    'plans/ERP-IMPL/execution-sheet.md': 'execution-sheet.md',
    'plans/ERP-IMPL/index.md': 'index.md',
    'plans/ERP-IMPL/findings/INDEX.md': 'findings-INDEX.md'}


def main():
    baseline = json.loads((OUT / 'baseline.json').read_text())
    prefix = (OUT / 'journal-start-prefix.jsonl').read_bytes()
    assert (ROOT / 'plans/ERP-IMPL/journal.jsonl').read_bytes().startswith(prefix)
    preserved, projections, authored = {}, {}, {}
    for name, original in baseline['file_sha256'].items():
        path = ROOT / name
        if name.startswith('.codex/state/') or name == 'plans/ERP-IMPL/journal.jsonl':
            continue
        assert path.is_file(), name
        current = sha(path)
        if name in NAV:
            assert sha(OUT / 'before-navigation' / NAV[name]) == original
            authored[name] = {'before_sha256': original, 'after_sha256': current}
        elif name.startswith('plans/ERP-IMPL/') and (name.endswith('.state.md') or '/bundles/' in name
                or '/decisions/_' in name or name == 'plans/ERP-IMPL/status.md'):
            projections[name] = {'before_sha256': original, 'after_sha256': current}
        else:
            assert current == original, 'Foreign mutation: ' + name
            preserved[name] = current
    names = subprocess.check_output(['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], cwd=ROOT).decode().split('\0')
    unexpected = [n for n in names if n and (ROOT / n).is_file() and n not in baseline['file_sha256']
        and not n.startswith(('plans/ERP-IMPL/artifacts/P9.3/', '.codex/state/'))
        and n not in {'plans/ERP-IMPL/findings/P9-final-sdk-acceptance.md', 'plans/ERP-IMPL/phases/P9/P9.closed.md'}]
    assert not unexpected, unexpected
    # Baseline index is empty; our final scoped commit also leaves it empty.
    assert hashlib.sha256(subprocess.check_output(['git', 'diff', '--cached', '--binary'], cwd=ROOT)).hexdigest() == baseline['staged_patch_sha256']
    patch = ''
    for name, before in NAV.items():
        patch += ''.join(difflib.unified_diff((OUT / 'before-navigation' / before).read_text().splitlines(True),
            (ROOT / name).read_text().splitlines(True), fromfile='a/' + name, tofile='b/' + name))
    suffix = '-final' if '--final' in sys.argv else ''
    patch_path = OUT / ('navigation' + suffix + '-delta.patch')
    patch_path.write_text(patch)
    result = {'schema_version': 'p93-preservation/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
        'baseline_files': len(baseline['file_sha256']), 'preserved_files': len(preserved),
        'preserved_sha256': preserved, 'native_owned_views': projections, 'own_navigation_delta': authored,
        'foreign_mutations': [], 'historical_journal_prefix_unchanged': True,
        'root_owner_delta_preserved': sha(ROOT / 'pubspec.yaml') == baseline['file_sha256']['pubspec.yaml'],
        'product_changes': [], 'navigation_patch_sha256': sha(patch_path)}
    (OUT / ('preservation' + suffix + '.json')).write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'preserved_files': len(preserved), 'foreign_mutations': [], 'product_changes': []}))


if __name__ == '__main__':
    main()
