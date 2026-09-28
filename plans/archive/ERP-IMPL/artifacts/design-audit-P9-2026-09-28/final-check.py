"""Recheck delivery after the single audit-owned handoff formatting repair."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', required=True, type=Path)
pkg = parser.parse_args().task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import (journal, plan_decisions, plan_delivery, plan_item_state,
                  plan_lint, plan_readiness, plan_status)

out = Path(__file__).resolve().parent
root, repo = out.parents[1], out.parents[3]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(name):
    return json.loads((out / name).read_text())


def save(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')


baseline, checks, event = read('baseline.json'), read('checks.json'), read('audit-event.json')
candidate = read('candidate.json')
report = root / 'findings/2026-09-28-design-audit-P9.md'
checkpoint = read('checkpoint.json')
checkpoint.update(post_close_at=datetime.now(timezone.utc).isoformat(), report_sha256=sha(report))
save('checkpoint.json', checkpoint)
assert plan_readiness.design_snapshot(root) == candidate
gate = plan_readiness.design_gate(root)
assert gate['allowed'] and gate['code'] == 'PLAN_DESIGN_AUDIT_GREEN'
receipt = plan_delivery.build_handoff_receipt(root, 'design')
assert receipt['next_exact'] == 'run-items: task:plan-run ERP-IMPL P9.1'
assert receipt['continuity'] == read('continuity.json')['decision']
plan_delivery.write_receipt(out / 'delivery.json', receipt)
assert plan_delivery.verify_receipt(root, read('delivery.json'))
plan_item_state.build_states(root, check=True, materialize_successor=False)
plan_decisions.build_views(root, check=True)
plan_status.build_status(root, check=True)
raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
save('final-raw-lint.json', {'errors': raw.errors, 'warnings': raw.warnings})
assert raw.errors == checks['raw_lint']['errors'], raw.errors
assert raw.warnings == checks['raw_lint']['warnings'], raw.warnings
changes = [n for n, h in baseline['workspace'].items()
           if not (repo / n).is_file() or sha(repo / n) != h]
owned = {'plans/ERP-IMPL/journal.jsonl', 'plans/ERP-IMPL/handoff.md', 'plans/ERP-IMPL/status.md'}
owned.update(read('regeneration.json')['writer_targets'])
foreign = [n for n in changes if n not in owned and not n.startswith('.codex/state/')]
assert foreign == [], foreign
assert subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip() == baseline['head']
assert sha(repo / '.git/index') == baseline['index_sha256']
for name, digest in checks['supplemental_digests'].items():
    assert sha(repo / name) == digest, name
before_journal = (out / 'journal-before.jsonl').read_bytes()
after_journal = (root / 'journal.jsonl').read_bytes()
assert after_journal.startswith(before_journal)
assert [json.loads(line) for line in after_journal[len(before_journal):].splitlines() if line] == [event]
assert not any(r['item_id'].startswith('P9.') for r in journal.read_authoritative_entries(root))
assert (out / 'handoff-after.md').read_bytes() == (root / 'handoff.md').read_bytes()
subprocess.run(['git', 'diff', '--check'], cwd=repo, check=True)
save('integrity.json', {
    'before_candidate': candidate, 'after_candidate': plan_readiness.design_snapshot(root),
    'workspace_files_anchored': len(baseline['workspace']), 'changed_existing_paths': changes,
    'product_spec_canon_prior_evidence_unchanged': True, 'head_unchanged': True, 'index_unchanged': True,
    'historical_journal_prefix_unchanged': True, 'audit_events_added': 1,
    'audit_owned_repair': 'handoff title normalized to after P9; delivery receipt rebuilt',
    'P9_started': False, 'receipt_verified': True, 'next_exact': receipt['next_exact'],
    'raw_lint_errors': raw.errors, 'raw_lint_warnings': raw.warnings, 'unexpected_lint_errors': [],
    'product_tests_rerun': False, 'grok_invoked': False, 'external_fact_recheck_performed': False,
    'git_diff_check': 'PASS', 'report_sha256': sha(report),
    'evidence_sha256': {p.name: sha(p) for p in out.iterdir() if p.is_file() and p.name != 'integrity.json'}})
print(json.dumps({'gate': gate['code'], 'fingerprint': candidate['fingerprint'],
                  'journal_events_added': 1, 'receipt_verified': True,
                  'next': receipt['next_exact'], 'changed_paths': changes}, ensure_ascii=False))
