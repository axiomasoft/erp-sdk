"""Check current design, native projections and the exact five D72 exceptions."""
from pathlib import Path
from datetime import datetime, timezone
import json
from task import plan_bundle, plan_decisions, plan_item_state, plan_lint, plan_readiness, plan_status

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'


def main():
    # Its declared execution-sheet Input changed only in the current navigation.
    # Regenerate this owned bundle once after that named documentation delta.
    plan_bundle.build(PLAN, 'P9.3')
    plan_status.build_status(PLAN)
    diagnostics = plan_lint.Diagnostics()
    plan_lint.lint_plan(PLAN, diagnostics)
    assert len(diagnostics.errors) == 5, diagnostics.errors
    assert all('закрыт' in s and 'pre_mutation/pre_final' in s for s in diagnostics.errors)
    assert {s.split('item ', 1)[1].split(':', 1)[0] for s in diagnostics.errors} == {
        'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}
    gate = plan_readiness.design_gate(PLAN)
    assert gate['allowed'] and gate['fingerprint'] == 'f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6'
    plan_item_state.build_states(PLAN, item_id='P9.3', check=True)
    plan_decisions.build_views(PLAN, check=True)
    plan_status.build_status(PLAN, check=True)
    plan_bundle.model(PLAN, 'P9.3')
    result = {'schema_version': 'p93-native-task-check/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
        'design_gate': gate, 'lint_errors': diagnostics.errors, 'lint_warnings': diagnostics.warnings,
        'new_lint_errors': [], 'native_views_fresh': True, 'current_item_bundle': 'PASS'}
    (OUT / 'task-checks.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'design_gate': 'GREEN', 'new_lint_errors': 0, 'D72_errors': 5, 'views': 'fresh'}))


if __name__ == '__main__':
    main()
