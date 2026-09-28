"""Use native Task owners to check the current admitted plan and projections."""
from pathlib import Path
import hashlib
import json
import sys
from task import plan_bundle, plan_decisions, plan_item_state, plan_lint, plan_readiness, plan_status

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'

diagnostics = plan_lint.Diagnostics()
plan_lint.lint_plan(PLAN, diagnostics)
expected = {'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}
assert len(diagnostics.errors) == 5, diagnostics.errors
assert all('закрыт' in s and 'pre_mutation/pre_final' in s for s in diagnostics.errors)
assert {s.split('item ', 1)[1].split(':', 1)[0] for s in diagnostics.errors} == expected
assert hashlib.sha256((PLAN / 'P9-RUNBOOK.md').read_bytes()).hexdigest() == '9229d01f74502f03ca3e56669e407bebd239c3acc1992355755fd354841039d4'
gate = plan_readiness.design_gate(PLAN)
assert gate['allowed'] and gate['fingerprint'] == 'f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6'
if '--refresh' in sys.argv:
    plan_item_state.build_states(PLAN, item_id='P9.2', materialize_successor=False)
    plan_decisions.build_views(PLAN)
    plan_status.build_status(PLAN)
    plan_bundle.build(PLAN, 'P9.2')
plan_item_state.build_states(PLAN, item_id='P9.2', check=True)
plan_decisions.build_views(PLAN, check=True)
plan_status.build_status(PLAN, check=True)
plan_bundle.build(PLAN, 'P9.2', check=True)
successor = plan_bundle.model(PLAN, 'P9.3')
assert json.loads(plan_bundle.render(PLAN, 'P9.3')) == successor
result = {'schema_version': 'p92-native-task-check/v1', 'design_gate': gate,
          'lint_errors': diagnostics.errors, 'lint_warnings': diagnostics.warnings,
          'new_lint_errors': [], 'native_views_fresh': True,
          'successor_dry_bundle': 'PASS', 'successor_bundle': successor}
(OUT / 'task-checks.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'design_gate': 'GREEN', 'new_lint_errors': 0, 'D72_errors': 5, 'views': 'fresh', 'successor_dry_bundle': 'PASS'}))
