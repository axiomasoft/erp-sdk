"""Verify final semantic receipts, projections and the protected tree after closure."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import subprocess
import sys
from task import (plan_closure, plan_decisions, plan_delivery, plan_evidence, plan_gates,
    plan_item_state, plan_layout, plan_lint, plan_readiness, plan_status, plan_weight, task_contract)

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
PLAN = ROOT / 'plans/ERP-IMPL'
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
load = lambda n: json.loads((OUT / n).read_text())
write = lambda n, v: (OUT / n).write_text(json.dumps(v, ensure_ascii=False, indent=2) + '\n')


def main():
    validation = load('validation.json')
    for name, original in validation['proof_sha256'].items():
        assert sha(ROOT / name) == original, name
    for name, original in load('reuse.json')['current_product_inputs_sha256'].items():
        assert sha(ROOT / name) == original, name
    assert validation['write_site']['pre_mutation'] == validation['write_site']['pre_final'] == 'allow'
    assert load('terminal-event.json')['result'] == load('phase-terminal-event.json')['result'] == 'closed-green'
    assert load('phase-validation.json')['phase_terminal_sha256'] == sha(OUT / 'phase-terminal-event.json')
    assert load('phase-validation.json')['phase_closure_sha256'] == sha(PLAN / 'phases/P9/P9.closed.md')
    for name in ('delivery.json', 'phase-delivery.json'):
        assert plan_delivery.verify_receipt(PLAN, load(name))
        assert load(name)['next_exact'] == 'план закрыт (принятый SDK scope ERP-IMPL)'
    plan_item_state.build_states(PLAN, item_id='P9.3', check=True)
    plan_decisions.build_views(PLAN, check=True)
    plan_status.build_status(PLAN, check=True)
    plan_closure.build_closure(PLAN, 'P9', check=True)
    assert plan_layout.phase_statuses(PLAN)['P9'] == '🟢 Done'
    gate = plan_readiness.design_gate(PLAN)
    assert gate['allowed'] and gate['fingerprint'] == 'f9e8c6bc49497e1862691310c450e7f49396d71f076d293ac9b62cc4f0dfa0a6'
    diagnostics = plan_lint.Diagnostics()
    plan_lint.lint_plan(PLAN, diagnostics)
    assert len(diagnostics.errors) == 5 and {s.split('item ', 1)[1].split(':', 1)[0]
        for s in diagnostics.errors} == {'P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'}, diagnostics.errors
    current_candidate = plan_gates.phase_candidate_fingerprint(PLAN, 'P9')
    assert current_candidate == load('phase-close-gate.json')['candidate']
    current_gate = plan_gates.phase_close_gate(PLAN, 'P9',
        candidate_fingerprint=current_candidate['fingerprint'], candidate_snapshot=current_candidate['snapshot'])
    assert current_gate['allow']
    proc = subprocess.run([sys.executable, str(OUT / 'preserve.py'), '--final'], cwd=ROOT, capture_output=True)
    (OUT / 'preservation-final.stdout.log').write_bytes(proc.stdout)
    (OUT / 'preservation-final.stderr.log').write_bytes(proc.stderr)
    assert proc.returncode == 0, proc.stderr.decode(errors='replace')
    # Reconstruct the pre-close material tree with only the declared handoff output
    # restored in memory. Nothing is written to the working tree.
    members = []
    repo_root = plan_weight.repo_root_for(PLAN)
    for relative in plan_evidence.material_product_paths(PLAN, 'P9.3'):
        path = repo_root / relative
        if path.is_symlink():
            member = {'path': relative, 'state': 'symlink', 'target': str(path.readlink())}
        elif path.is_file():
            original = OUT / 'before-navigation/handoff.md' if relative == 'plans/ERP-IMPL/handoff.md' else path
            member = {'path': relative, 'state': 'file', 'sha256': sha(original)}
        else:
            member = {'path': relative, 'state': 'missing'}
        members.append(member)
    reconstructed = hashlib.sha256(json.dumps(members, ensure_ascii=False, sort_keys=True,
        separators=(',', ':')).encode()).hexdigest()
    before = validation['validation_context']
    after = task_contract.current_validation_context(PLAN, 'P9.3')
    assert reconstructed == before['tree'], (reconstructed, before['tree'])
    assert before['spec_sha256'] == after['spec_sha256']
    assert before['environment_sha256'] == after['environment_sha256']
    result = {'schema_version': 'p93-post-close-proof/v1', 'checked_at': datetime.now(timezone.utc).isoformat(),
        'item_terminal': 'closed-green', 'phase_terminal': 'closed-green', 'delivery_verified': True,
        'phase_delivery_verified': True, 'phase_closure_fresh': True, 'native_views_fresh': True,
        'design_gate': gate, 'new_lint_errors': [], 'historical_D72_errors': diagnostics.errors,
        'foreign_mutations': [], 'historical_journal_prefix_unchanged': True, 'product_inputs_unchanged': True,
        'next_exact': load('delivery.json')['next_exact'],
        'validation_context_transition': {'before': before, 'after': after,
            'changed_material_member': 'plans/ERP-IMPL/handoff.md',
            'pre_close_tree_reconstructed': reconstructed,
            'reason': 'Declared handoff closure output; native terminal receipts bind its final bytes. HEAD may advance only by scoped bookkeeping commit.'},
        'proof_sha256': {str((OUT / n).relative_to(ROOT)): sha(OUT / n) for n in (
            'validation.json', 'phase-validation.json', 'terminal-event.json', 'phase-terminal-event.json',
            'delivery.json', 'phase-delivery.json', 'preservation-final.json', 'navigation-final-delta.patch')}}
    write('post-close.json', result)
    print(json.dumps({'item': 'GREEN', 'phase': 'GREEN', 'delivery': 'verified', 'new_lint_errors': 0,
        'foreign_mutations': [], 'next_exact': result['next_exact']}, ensure_ascii=False))


if __name__ == '__main__':
    main()
