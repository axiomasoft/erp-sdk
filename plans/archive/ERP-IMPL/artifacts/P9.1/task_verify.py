"""Native Task readers validate the adopted plan, without rewriting history."""
from pathlib import Path
import json,hashlib
from task import plan_lint,plan_bundle,plan_readiness,plan_item_state,plan_status
root=Path(__file__).resolve().parents[4];plan=root/'plans/ERP-IMPL';out=Path(__file__).resolve().parent
expected={'P7.1','P7.4','P7.5','P7.7','P7.8'}
diag=plan_lint.Diagnostics();plan_lint.lint_plan(plan,diag)
assert len(diag.errors)==5,diag.errors
assert all('закрыт' in s and 'pre_mutation/pre_final' in s for s in diag.errors),diag.errors
assert {s.split('item ',1)[1].split(':',1)[0] for s in diag.errors}==expected,diag.errors
assert hashlib.sha256((plan/'P9-RUNBOOK.md').read_bytes()).hexdigest()=='9229d01f74502f03ca3e56669e407bebd239c3acc1992355755fd354841039d4'
gate=plan_readiness.design_gate(plan);assert gate['allowed'];assert gate['fingerprint']=='f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6'
bundle=plan_bundle.model(plan,'P9.2');assert json.loads(plan_bundle.render(plan,'P9.2'))==bundle
result={'schema_version':'p91-task-check/v1','lint_errors':diag.errors,'lint_warnings':diag.warnings,'new_lint_errors':[],'design_gate':gate,'successor_dry_bundle':'PASS','successor_bundle':bundle}
(out/'task-checks.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'D72_errors':len(diag.errors),'new_errors':0,'dry_bundle':'PASS','design_gate':'GREEN'},ensure_ascii=False))
