"""Prove that only finding-bound source edits and native closure views changed."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import subprocess

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()


def main():
    baseline = json.loads((OUT / 'baseline.json').read_text())
    findings = json.loads((OUT / 'reconciliation.json').read_text())
    source = {}
    for finding in findings:
        for name in finding.get('fixed_files', []):
            record = source.setdefault(name, {'path': name, 'finding_ids': [], 'checks': []})
            record['finding_ids'].append(finding['id'])
            record['checks'].extend(c for c in finding['checks'] if c not in record['checks'])
    for name, record in source.items():
        record['before_sha256'] = baseline['file_sha256'].get(name)
        record['after_sha256'] = sha(ROOT / name)
        assert record['before_sha256'] != record['after_sha256'], name
        assert all(json.loads((OUT / (c + '.json')).read_text())['exit_code'] == 0 for c in record['checks'])
    generated = {'plans/ERP-IMPL/handoff.md', 'plans/ERP-IMPL/status.md', 'plans/ERP-IMPL/index.md',
                 'plans/ERP-IMPL/open-questions.md', 'plans/ERP-IMPL/findings/INDEX.md'}
    native = {}
    preserved = {}
    for name, original in baseline['file_sha256'].items():
        if name in source:
            continue
        current = ROOT / name
        if name == 'plans/ERP-IMPL/journal.jsonl':
            prefix = current.read_bytes()[:(OUT / 'journal-start-prefix.jsonl').stat().st_size]
            assert hashlib.sha256(prefix).hexdigest() == original, 'Historical journal changed'
            preserved[name] = original
        elif name in generated or (name.startswith('plans/ERP-IMPL/') and
                (name.endswith('.state.md') or '/bundles/' in name or '/decisions/_' in name)):
            native[name] = {'before_sha256': original, 'after_sha256': sha(current)}
        else:
            assert current.is_file() and sha(current) == original, 'Foreign change: ' + name
            preserved[name] = original
    names = subprocess.check_output(['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], cwd=ROOT).decode().split('\0')
    allowed_new = set(source) | {'plans/ERP-IMPL/findings/P9.2-grok-audit.md'}
    unexpected = [n for n in names if n and (ROOT / n).is_file()
                  and n not in baseline['file_sha256'] and n not in allowed_new
                  and not n.startswith(('plans/ERP-IMPL/artifacts/P9.2/', '.codex/state/'))]
    assert not unexpected, unexpected
    result = {'schema_version': 'p92-preservation/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
              'baseline_files': len(baseline['file_sha256']), 'preserved_files': len(preserved),
              'preserved_sha256': preserved, 'native_owned_views': native, 'foreign_mutations': [],
              'historical_journal_prefix_unchanged': True,
              'owner_root_axioma_utils_delta_preserved': sha(ROOT / 'pubspec.yaml') == baseline['file_sha256']['pubspec.yaml']}
    (OUT / 'preservation.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    evidence = {str(p.relative_to(ROOT)): sha(p) for p in OUT.rglob('*')
                if p.is_file() and '__pycache__' not in p.parts and p.name not in {
                    'fixes.json', 'validation.json', 'preservation.json', 'verification.json',
                    'verification.stdout.log', 'verification.stderr.log'}}
    fixes = {'schema_version': 'p92-fixes/v1', 'source_fixes': list(source.values()),
             'audit_evidence_sha256': evidence,
             'native_owned_projections': sorted(native),
             'review_report': 'plans/ERP-IMPL/findings/P9.2-grok-audit.md',
             'historical_changes': []}
    (OUT / 'fixes.json').write_text(json.dumps(fixes, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'baseline_files': result['baseline_files'], 'source_fixes': len(source), 'foreign_mutations': []}))


if __name__ == '__main__':
    main()
