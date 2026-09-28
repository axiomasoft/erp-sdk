"""Inventory this run's changes and prove preservation against the real baseline."""
from pathlib import Path
from datetime import datetime, timezone
import json, hashlib

root = Path(__file__).resolve().parents[4]
out = Path(__file__).resolve().parent
plan = root / 'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
baseline = json.loads((out / 'baseline.json').read_text())
findings = json.loads((out / 'findings-map.json').read_text())
source = {}
for finding in findings:
    for name in finding['files']:
        entry = source.setdefault(name, {'path': name, 'findings': [], 'checks': []})
        entry['findings'].append(finding['id'])
        entry['checks'].extend(c for c in finding['checks'] if c not in entry['checks'])
for name in ('plans/ERP-IMPL/brief/01-refinements.md',
             'plans/ERP-IMPL/decisions/D78-p91-compatible-stable-toolchain.md',
             'plans/ERP-IMPL/findings/P9.1-sol-audit.md'):
    source[name] = {'path': name, 'findings': ['F001'] if 'sol-audit' not in name else [f['id'] for f in findings],
                    'checks': ['workspace-green', 'critical-coverage-passing', 'task-views-green']}
for name, entry in source.items():
    assert (root / name).is_file(), name
    entry['baseline_sha256'] = baseline['file_sha256'].get(name)
    entry['after_sha256'] = sha(root / name)
    entry['checks'] = [{'id': c, 'exit_code': json.loads((out / (c+'.json')).read_text())['exit_code']}
                       for c in entry['checks']]
    assert any(c['exit_code'] == 0 for c in entry['checks']), name

generated = {'plans/ERP-IMPL/handoff.md', 'plans/ERP-IMPL/index.md',
             'plans/ERP-IMPL/status.md', 'plans/ERP-IMPL/open-questions.md',
             'plans/ERP-IMPL/findings/INDEX.md'}
def is_generated(name):
    return name in generated or (name.startswith('plans/ERP-IMPL/') and
        (name.endswith('.state.md') or '/decisions/_' in name or '/bundles/' in name))

preserved, native, runtime = {}, {}, {}
for name, original in baseline['file_sha256'].items():
    if name in source:
        continue
    p = root / name
    if name == '.codex/state/01a0e8dc-867c-7911-a9a6-f62b21374582.tools.jsonl':
        runtime[name] = 'Provider appends its own runtime log; no product mutation.'
    elif name == 'plans/ERP-IMPL/journal.jsonl':
        raw = p.read_bytes()
        terminal = out / 'terminal-event.json'
        if terminal.exists():
            event = json.loads(terminal.read_text())
            lines = raw.splitlines(keepends=True)
            assert json.loads(lines[-1]) == event
            raw = b''.join(lines[:-1])
        assert hashlib.sha256(raw).hexdigest() == original, 'Historical journal changed'
        preserved[name] = original
    elif is_generated(name):
        native[name] = {'baseline': original, 'current': sha(p)}
    else:
        assert p.is_file() and sha(p) == original, 'Foreign change: '+name
        preserved[name] = original

# The owner text preceding our append remains byte-identical to its baseline.
brief = root / 'plans/ERP-IMPL/brief/01-refinements.md'
prefix = brief.read_bytes().split(b'\n\n## P9.1 toolchain', 1)[0]
assert hashlib.sha256(prefix).hexdigest() == baseline['file_sha256'][str(brief.relative_to(root))]
proof = {'schema_version': 'p91-preservation/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
         'baseline_files': len(baseline['file_sha256']), 'preserved_files': len(preserved),
         'preserved_sha256': preserved, 'native_owned_views': native, 'runtime_owned': runtime,
         'foreign_mutations': [], 'brief_owner_prefix_unchanged': True,
         'root_owner_delta': 'dev_dependencies.axioma_utils: any retained in worktree; excluded from scoped commit'}
(out / 'preservation.json').write_text(json.dumps(proof, ensure_ascii=False, indent=2)+'\n')
evidence = []
for path in sorted(out.rglob('*')):
    if path.is_file() and '__pycache__' not in path.parts and path.name not in {'fixes.json', 'validation.json'}:
        evidence.append({'path': str(path.relative_to(root)), 'sha256': sha(path),
                         'finding': 'P9.1 audit/evidence', 'check': 'verify.py'})
manifest = {'schema_version': 'p91-fixes/v1', 'source_fixes': list(source.values()),
            'audit_evidence': evidence, 'native_owned_projections': sorted(native),
            'lifecycle_evidence_scope': ['artifacts/P9.1/{contract,evidence-graph,validation,terminal-event,checkpoint,continuity,finalize,delivery,post-close}.json',
                                       'journal.jsonl append only', 'handoff.md', 'native generated Task views'],
            'note': 'Every source edit is finding-bound. Raw audit records and native lifecycle projections have their owning verification; no historical sources staged.'}
(out / 'fixes.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
print(json.dumps({'source_files': len(source), 'baseline_files': proof['baseline_files'],
                  'foreign_mutations': [], 'preserved_files': len(preserved)}))
