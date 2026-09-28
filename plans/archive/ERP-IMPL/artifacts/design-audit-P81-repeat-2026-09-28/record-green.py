"""Record the reviewed design verdict and audit-owned delivery; never starts P8.1."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', required=True, type=Path)
args = parser.parse_args()
pkg = args.task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import (journal, plan_decisions, plan_delivery, plan_item_state,
                  plan_lint, plan_readiness, plan_status, route_evidence_codex)

out = Path(__file__).resolve().parent
root = out.parents[1]
repo = root.parent.parent


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    return json.loads(path.read_text())


def save(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2,
                                     default=str) + '\n')


baseline = read(out / 'baseline.json')
checks = read(out / 'checks.json')
candidate = read(out / 'candidate.json')
report = root / 'findings/2026-09-28-design-audit-P81-repeat.md'
assert '**Вердикт: GREEN.**' in report.read_text()
assert candidate == checks['snapshot'] == baseline['snapshot']
assert checks['changed_specs'] == ['P8.1']
assert checks['raw_lint']['unexpected_errors'] == []
assert checks['p81_readiness']['dry_render'] == 'PASS'
assert not (out / 'audit-event.json').exists(), 'verdict already recorded'
assert plan_readiness.design_gate(root)['code'] == 'PLAN_DESIGN_AUDIT_MISSING'


def unchanged():
    differences = [name for name, digest in baseline['protected'].items()
                   if not (repo / name).is_file() or sha(repo / name) != digest]
    assert differences == [], differences
    assert plan_readiness.design_snapshot(root) == candidate
    assert subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip() == baseline['head']
    assert sha(repo / '.git/index') == baseline['index_sha256']


unchanged()
before_journal = (out / 'journal-before.jsonl').read_bytes()
assert (root / 'journal.jsonl').read_bytes() == before_journal
finish_receipt = read(root / 'artifacts/finish-P81-repeat-2026-09-28/delivery.json')
assert plan_delivery.verify_receipt(root, finish_receipt)

# One pre-GREEN deterministic projection refresh, no bundles/successors materialized.
before_candidate = plan_readiness.design_snapshot(root)
already_regenerated = (out / 'regeneration.json').exists()
targets = [*plan_item_state.build_states(root, check=already_regenerated, materialize_successor=False),
           *plan_decisions.build_views(root, check=already_regenerated),
           plan_status.build_status(root, check=already_regenerated)]
after_candidate = plan_readiness.design_snapshot(root)
unchanged()
assert (root / 'journal.jsonl').read_bytes() == before_journal
regeneration = {
    'before_candidate': before_candidate, 'after_candidate': after_candidate,
    'writer_targets': [str(p.relative_to(repo)) for p in targets],
    'changed_targets': [str(p.relative_to(repo)) for p in targets
                        if sha(p) != baseline['workspace'].get(str(p.relative_to(repo)))],
    'successor_materialized': False,
    'phase_close_gate': {'applicable': False, 'reason': 'design target; API requires Pn; no phase closure'},
    'audit_finalization': {'applicable': False, 'reason': 'no phase close admission; design_gate is authoritative'},
}
if already_regenerated:
    assert read(out / 'regeneration.json') == regeneration
else:
    save('regeneration.json', regeneration)

route = route_evidence_codex.capture_current(
    expected_invocation='$ task:plan-audit ERP-IMPL design', expected_cwd=repo)
assert (route['model_class'], route['effort']) == ('frontier', 'xhigh')
save('route-at-write.json', route)
event = journal.new_entry(
    plan_id=root.name, item_id='design', command='plan-audit',
    actor='gpt-6-astra/xhigh', result='audit-green', session_id=route['thread_id'],
    fingerprint=candidate['fingerprint'],
    note='GREEN N1/D73: 8 phases/64 contracts/49 slots; P8.1 dry PASS; verified D72 reuse, five legacy labels. findings/2026-09-28-design-audit-P81-repeat.md. Product/spec/history unchanged. Next: parent P8.1 implementation/high, attempt=2; not started by audit.')
journal.append(root, event)
save('audit-event.json', event)
(root / 'handoff.md').write_bytes((out / 'handoff-after.md').read_bytes())
# Refresh the journal-derived status after its single new event; no item start.
plan_status.build_status(root)
gate = plan_readiness.design_gate(root)
assert gate['allowed'] and gate['code'] == 'PLAN_DESIGN_AUDIT_GREEN'
save('design-gate.json', gate)
receipt = plan_delivery.build_handoff_receipt(root, 'design')
assert receipt['next_exact'] == 'run-items: task:plan-run ERP-IMPL P8.1'
assert receipt['route']['model'] == 'gpt-6-sol' and receipt['route']['thinking'] == 'high'
plan_delivery.write_receipt(out / 'delivery.json', receipt)
assert plan_delivery.verify_receipt(root, read(out / 'delivery.json'))

plan_item_state.build_states(root, check=True, materialize_successor=False)
plan_decisions.build_views(root, check=True)
plan_status.build_status(root, check=True)
raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
assert raw.errors == checks['raw_lint']['errors']
assert raw.warnings == checks['raw_lint']['warnings']
unchanged()
after_journal = (root / 'journal.jsonl').read_bytes()
assert after_journal.startswith(before_journal)
new_rows = [json.loads(line) for line in after_journal[len(before_journal):].splitlines() if line]
assert new_rows == [event]
changed = [n for n, digest in baseline['workspace'].items()
           if not (repo / n).is_file() or sha(repo / n) != digest]
owned = {'plans/ERP-IMPL/journal.jsonl', 'plans/ERP-IMPL/handoff.md', 'plans/ERP-IMPL/status.md'}
owned.update(str(p.relative_to(repo)) for p in targets)
other = [n for n in changed if n not in owned]
assert all(n.startswith('.codex/state/') or n.endswith('/audit-session.log') for n in other), other
save('integrity.json', {
    'before_candidate': baseline['snapshot'], 'after_candidate': plan_readiness.design_snapshot(root),
    'protected_files_checked': len(baseline['protected']), 'protected_changes': [],
    'head_unchanged': True, 'index_unchanged': True, 'historical_journal_prefix_unchanged': True,
    'audit_events_added': 1, 'P81_started': False, 'phase_reentry_created': False,
    'receipt_verified': True, 'raw_lint_errors': raw.errors, 'unexpected_lint_errors': [],
    'changed_existing_paths': changed, 'concurrent_telemetry_not_ours': other,
    'product_tests_rerun': False, 'external_fact_recheck_performed': False,
    'report_sha256': sha(report),
    'evidence_sha256': {p.name: sha(p) for p in out.iterdir()
                       if p.is_file() and p.name != 'integrity.json'},
})
print(json.dumps({'gate': gate['code'], 'fingerprint': candidate['fingerprint'],
                  'protected_files_unchanged': len(baseline['protected']),
                  'journal_events_added': len(new_rows), 'receipt_verified': True,
                  'next': receipt['next_exact'], 'changed_paths': changed}, ensure_ascii=False))
