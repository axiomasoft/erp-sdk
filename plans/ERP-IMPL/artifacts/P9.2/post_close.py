"""Verify native closure without mutating the captured pre-close evidence."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
from task import (plan_delivery, plan_bundle, plan_item_state, plan_decisions,
                  plan_status, plan_lint, plan_readiness, task_contract, plan_evidence)

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda name: json.loads((OUT / name).read_text())
baseline = load('baseline.json')
receipt = load('delivery.json')
assert plan_delivery.verify_receipt(PLAN, receipt)
assert receipt['status'] == '🟢 Done' and receipt['journal']['result'] == 'closed-green'
event = load('terminal-event.json')
lines = (PLAN / 'journal.jsonl').read_bytes().splitlines(keepends=True)
assert sum(json.loads(line) == event for line in lines) == 1
prefix = (OUT / 'journal-start-prefix.jsonl').read_bytes()
assert (PLAN / 'journal.jsonl').read_bytes().startswith(prefix)
assert hashlib.sha256(prefix).hexdigest() == baseline['file_sha256']['plans/ERP-IMPL/journal.jsonl']
for entry in load('fixes.json')['source_fixes']:
    assert sha(ROOT / entry['path']) == entry['after_sha256'], entry['path']
for name, original in load('preservation.json')['preserved_sha256'].items():
    if name != 'plans/ERP-IMPL/journal.jsonl':
        assert sha(ROOT / name) == original, name
validation = load('validation.json')
for name, original in validation['proof_sha256'].items():
    assert sha(ROOT / name) == original, name
for name, original in validation['verification']['proof_sha256'].items():
    assert sha(ROOT / name) == original, name
plan_item_state.build_states(PLAN, item_id='P9.2', check=True)
plan_decisions.build_views(PLAN, check=True)
plan_status.build_status(PLAN, check=True)
plan_bundle.build(PLAN, 'P9.3', check=True)
assert plan_bundle.producer_readiness(PLAN, 'P9.3') == ()
diagnostics = plan_lint.Diagnostics()
plan_lint.lint_plan(PLAN, diagnostics)
assert len(diagnostics.errors) == 5, diagnostics.errors
assert {s.split('item ', 1)[1].split(':', 1)[0] for s in diagnostics.errors} == {'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}
assert all('закрыт' in s and 'pre_mutation/pre_final' in s for s in diagnostics.errors)
gate = plan_readiness.design_gate(PLAN)
assert gate['allowed'] and gate['fingerprint'] == 'f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6'
assert sha(PLAN / 'P9-RUNBOOK.md') == '9229d01f74502f03ca3e56669e407bebd239c3acc1992355755fd354841039d4'
before = validation['validation_context']
now = task_contract.current_validation_context(PLAN, 'P9.2')
assert all(now[k] == before[k] for k in before if k not in {'tree', 'head'})
members = []
for name in plan_evidence.material_product_paths(PLAN, 'P9.2'):
    p = ROOT / name
    if p.is_symlink():
        member = {'path': name, 'state': 'symlink', 'target': str(p.readlink())}
    elif p.is_file():
        member = {'path': name, 'state': 'file', 'sha256': sha(p)}
    else:
        member = {'path': name, 'state': 'missing'}
    if name == 'plans/ERP-IMPL/handoff.md':
        member['sha256'] = baseline['file_sha256'][name]
    members.append(member)
reconstructed = hashlib.sha256(json.dumps(members, ensure_ascii=False, sort_keys=True,
                                         separators=(',', ':')).encode()).hexdigest()
assert reconstructed == before['tree'], 'Unexpected product change after validation'
result = {'schema_version': 'p92-post-close-proof/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
          'terminal': 'closed-green', 'delivery_verified': True, 'successor': 'P9.3', 'successor_ready': True,
          'native_views_fresh': True, 'new_lint_errors': [], 'foreign_mutations': [],
          'historical_journal_prefix_unchanged': True, 'source_fixes_unchanged': True,
          'validation_context_transition': {'before': before, 'after': now,
              'changed_material_member': 'plans/ERP-IMPL/handoff.md', 'pre_close_tree_reconstructed': reconstructed,
              'reason': 'Declared closure output; native delivery binds final handoff bytes.'},
          'closure_sha256': {str(p.relative_to(ROOT)): sha(p) for p in (
              OUT / 'close.py', OUT / 'post_close.py', OUT / 'terminal-event.json', OUT / 'delivery.json',
              OUT / 'finalize.json', OUT / 'checkpoint.json', OUT / 'continuity.json', PLAN / 'handoff.md',
              PLAN / 'phases/P9/P9.2.state.md', PLAN / 'bundles/P9.3.json')}}
(OUT / 'post-close.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
(OUT / 'handoff-final.md').write_bytes((PLAN / 'handoff.md').read_bytes())
print(json.dumps({'terminal': 'closed-green', 'delivery_verified': True, 'ready': 'P9.3',
                  'new_lint_errors': 0, 'foreign_mutations': [], 'context_change': 'declared handoff output only'}))
