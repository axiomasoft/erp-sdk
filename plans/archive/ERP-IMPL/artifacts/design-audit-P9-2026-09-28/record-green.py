"""Persist this design review and its delivery using the installed Task writers."""
import argparse
from datetime import datetime, timezone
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
from task import (journal, plan_continuity, plan_decisions, plan_delivery,
                  plan_item_state, plan_lint, plan_readiness,
                  plan_status, route_evidence_codex)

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
report = root / 'findings/2026-09-28-design-audit-P9.md'
assert '**Вердикт: GREEN.**' in report.read_text()
assert candidate == checks['snapshot'] == baseline['snapshot']
assert checks['historical_contracts_unchanged'] == 64
assert checks['raw_lint']['unexpected_errors'] == []
assert checks['P9_recovery']['P9.1']['allowed']
assert not (out / 'audit-event.json').exists(), 'verdict already recorded'
assert plan_readiness.design_gate(root)['code'] == 'PLAN_DESIGN_AUDIT_MISSING'
before_journal = (out / 'journal-before.jsonl').read_bytes()
assert (root / 'journal.jsonl').read_bytes() == before_journal
finish_receipt = read(root / 'artifacts/finish-P9-2026-09-28/finalize-result.json')['receipt']
assert plan_delivery.verify_receipt(root, finish_receipt)

before_candidate = plan_readiness.design_snapshot(root)
targets = [*plan_item_state.build_states(root, materialize_successor=False),
           *plan_decisions.build_views(root), plan_status.build_status(root)]
after_candidate = plan_readiness.design_snapshot(root)
assert before_candidate == after_candidate == candidate
owned = {'plans/ERP-IMPL/journal.jsonl', 'plans/ERP-IMPL/handoff.md', 'plans/ERP-IMPL/status.md'}
owned.update(str(p.relative_to(repo)) for p in targets)


def unchanged():
    changes = [n for n, h in baseline['workspace'].items()
               if not (repo / n).is_file() or sha(repo / n) != h]
    foreign = [n for n in changes if n not in owned and not n.startswith('.codex/state/')]
    assert foreign == [], foreign
    assert plan_readiness.design_snapshot(root) == candidate
    assert subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo).decode().strip() == baseline['head']
    assert sha(repo / '.git/index') == baseline['index_sha256']
    for name, digest in checks['supplemental_digests'].items():
        assert sha(repo / name) == digest, name
    return changes


unchanged()
save('regeneration.json', {
    'before_candidate': before_candidate, 'after_candidate': after_candidate,
    'lifecycle': checks['lifecycle'],
    'writer_targets': [str(p.relative_to(repo)) for p in targets],
    'changed_targets': [str(p.relative_to(repo)) for p in targets
                       if sha(p) != baseline['workspace'].get(str(p.relative_to(repo)))],
    'successor_materialized': False,
    'phase_close_gate': {'applicable': False, 'reason': 'design target; no Pn phase closure'},
    'audit_finalization': {'applicable': False, 'reason': 'no phase close admission; design_gate applies'},
})

route = route_evidence_codex.capture_current(
    expected_invocation='$ task:plan-audit ERP-IMPL design', expected_cwd=repo)
assert (route['model_class'], route['effort']) == ('frontier', 'xhigh')
save('route-at-write.json', route)
event = journal.new_entry(
    plan_id=root.name, item_id='design', command='plan-audit', actor='gpt-6-astra/xhigh',
    result='audit-green', session_id=route['thread_id'], fingerprint=candidate['fingerprint'],
    note='GREEN D77: 9 phases/67 contracts/52 admissions; D72 five exceptions and 47 logs verified; runbook bound; P9 dry bundles/order PASS. findings/2026-09-28-design-audit-P9.md. Product unchanged; next P9.1 Sol/high in owner-requested new session.')
journal.validate_append_policy(event, plan_dir=root)
journal.append(root, event)
save('audit-event.json', event)
gate = plan_readiness.design_gate(root)
assert gate['allowed'] and gate['code'] == 'PLAN_DESIGN_AUDIT_GREEN'
save('design-gate.json', gate)

checkpoint_name = str((out / 'checkpoint.json').relative_to(repo))
next_exact = 'run-items: task:plan-run ERP-IMPL P9.1'
dry = read(out / 'P9.1-dry-bundle.json')
estimate = plan_continuity.WorkEstimate(
    route_attested=True, capabilities_attested=True, capabilities_sufficient=True,
    context_attested=False, context_health='unavailable', batch_receipt_valid=True,
    remaining_batch_digest=dry['manifest_sha256'], loaded_inputs_reusable=False,
    cold_start_cost=sum({e['path']: e['estimated_tokens'] for e in dry['entries']}.values()),
    lifecycle='owner-requested-new-session', checkpoint=checkpoint_name)
continuity = plan_continuity.reduce(estimate)
assert continuity.context == 'cold-start-root: owner-requested-new-session'
save('continuity.json', {'estimate': estimate.as_dict(), 'decision': continuity.as_dict(),
                         'basis': 'D77 owner new-session request; compiled P9.1 route and dry bundle; '
                                  'capability attestation covers audit delivery, not future SDK/Grok execution'})
save('checkpoint.json', {
    'post_close_at': datetime.now(timezone.utc).isoformat(), 'scope': 'design audit after D77',
    'fingerprint': candidate['fingerprint'], 'event': event, 'next_exact': next_exact,
    'report_sha256': sha(report), 'checks_sha256': sha(out / 'checks.json'),
    'P9_started': False, 'owner_request': 'decisions/D77-final-sdk-audits.md',
    'files': {n: sha(repo / n) for n in ('plans/ERP-IMPL/plan.md', 'plans/ERP-IMPL/roadmap.md',
                                       'plans/ERP-IMPL/phases/P9/P9.md', 'plans/ERP-IMPL/P9-RUNBOOK.md')}})
next_route = checks['routing']['items']['P9.1']
assert next_route['route'] == {'model_class': 'implementation', 'effort': 'high'}
assert next_route['batch'] == 'solo' and next_route['review'] == 'full'
recommendation = f'''**Next:** {next_exact}

| Параметр | Значение |
|:--|:--|
| Batch | solo |
| Model | gpt-6-sol |
| Thinking | high |
| Context | {continuity.context} |
| Суть | P9.1: аудит всего SDK P1–P8 и автофиксы по D77. |

**Native Codex command:**

```bash
codex -C /home/vostrikov/projects/packages/erp-sdk -m gpt-6-sol -c 'model_reasoning_effort="high"' -a never -s danger-full-access '$ task:plan-run ERP-IMPL P9.1'
```

```session-continuity-decision/v1
{json.dumps(continuity.as_dict(), ensure_ascii=False)}
```'''
handoff = f'''# HANDOFF — 2026-09-28 — after P9

**Sources of truth:** plans/ERP-IMPL/plan.md, plans/ERP-IMPL/phases/P9/P9.md, plans/ERP-IMPL/phases/P9/P9.1.md, plans/ERP-IMPL/decisions/D77-final-sdk-audits.md, plans/ERP-IMPL/P9-RUNBOOK.md, plans/ERP-IMPL/findings/2026-09-28-design-audit-P9.md.

{recommendation}

**Done:** Независимый design GREEN текущего fingerprint `{candidate['fingerprint']}`. Проверены 9 фаз / 67 contracts / 52 admissions, все зависимости и порядок P9; 64 исторических specs и восемь phase carriers неизменны. Подтверждены пять D72 exceptions, 47 validation log hashes и привязка runbook. Evidence — artifacts/design-audit-P9-2026-09-28/.

**Remaining:** P9.1 → P9.2 → P9.3 отдельными owner командами в новых сессиях по D77. P9 Not started. P9.1 проверяет весь принятый SDK и исправляет доказанные defects; затем независимый Grok review внутри P9.2 и итоговая дельта P9.3.

**Open risks:** D76 generator/Freezed/Flutter baseline требует реального workspace resolve/codegen/test в P9.1. Grok authentication/model/effort proof проверяется в P9.2. Историческая owner команда P8.2–P8.6 не подтверждена первичным вводом. OQ-3 и внешние D64/D67/D68/D70/D71 outcomes deferred/unaccepted. Raw lint: пять D72 errors и одно prose-path warning P9.3, оценённое в отчёте; исключения не расширены. Design GREEN не означает SDK runtime/product/release acceptance.

**Workspace:** Продукт, канон, specs, прежние evidence, HEAD/index и journal prefix сохранены. Новые writes — audit report/evidence и штатные audit-owned handoff/status/journal projections. Общий dirty diff не коммитить. Runtime SDK tests/Grok/внешние факты этим аудитом не проверялись.
'''
(root / 'handoff.md').write_text(handoff)
(out / 'handoff-after.md').write_text(handoff)
plan_status.build_status(root)
receipt = plan_delivery.build_handoff_receipt(root, 'design')
assert receipt['next_exact'] == next_exact
assert receipt['continuity'] == continuity.as_dict()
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
changes = unchanged()
after_journal = (root / 'journal.jsonl').read_bytes()
assert after_journal.startswith(before_journal)
new_rows = [json.loads(line) for line in after_journal[len(before_journal):].splitlines() if line]
assert new_rows == [event]
assert not any(r['item_id'].startswith('P9.') for r in journal.read_authoritative_entries(root))
subprocess.run(['git', 'diff', '--check'], cwd=repo, check=True)
save('integrity.json', {
    'before_candidate': candidate, 'after_candidate': plan_readiness.design_snapshot(root),
    'workspace_files_anchored': len(baseline['workspace']), 'changed_existing_paths': changes,
    'product_spec_canon_prior_evidence_unchanged': True, 'head_unchanged': True, 'index_unchanged': True,
    'historical_journal_prefix_unchanged': True, 'audit_events_added': 1,
    'P9_started': False, 'receipt_verified': True, 'next_exact': receipt['next_exact'],
    'raw_lint_errors': raw.errors, 'raw_lint_warnings': raw.warnings, 'unexpected_lint_errors': [],
    'product_tests_rerun': False, 'grok_invoked': False, 'external_fact_recheck_performed': False,
    'git_diff_check': 'PASS', 'report_sha256': sha(report),
    'evidence_sha256': {p.name: sha(p) for p in out.iterdir() if p.is_file() and p.name != 'integrity.json'}})
print(json.dumps({'gate': gate['code'], 'fingerprint': candidate['fingerprint'],
                  'journal_events_added': 1, 'receipt_verified': True,
                  'next': receipt['next_exact'], 'changed_paths': changes}, ensure_ascii=False))
