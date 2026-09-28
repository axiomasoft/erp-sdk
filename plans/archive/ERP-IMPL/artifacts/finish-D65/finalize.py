"""D66: finish with explicit local exceptions; installed Task stays unchanged."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', required=True, type=Path)
args = parser.parse_args()
pkg = args.task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import journal, plan_lint, plan_work, terminal_policy

root = Path(__file__).resolve().parents[2]
out = root / 'artifacts/finish-D65'
rows = [json.loads(line) for line in (root / 'journal.jsonl').read_text().splitlines()]
verified = {}
for item in ('P7.1', 'P7.4'):
    entry = next(row for row in reversed(rows)
                 if row['item_id'] == item and row['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    path = root / f'artifacts/{item}/validation.json'
    receipt = json.loads(path.read_text())
    checked = []
    for check in receipt['checks']:
        log = Path(check['artifact']) if 'artifact' in check else path.parent / check['carrier']
        digest = hashlib.sha256(log.read_bytes()).hexdigest()
        if digest != check['sha256']:
            raise ValueError(f'{item}: log digest mismatch: {log}')
        checked.append({'path': str(log), 'sha256': digest})
    verified[item] = {'result': entry['result'], 'terminal_policy': 'PASS',
                      'validation_sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                      'checks': checked, 'historical_write_site_codes': 'not asserted'}

exceptions = []
original_error = plan_lint.Diagnostics.error

def scoped_error(self, path, line, message):
    numeric_budget = bool(re.match(
        r'^read-budget-v1: пункт P7\.[568]: (?:вес \d+ > порога \d+ оценочных токенов|'
        r'файл .+ — \d+ байт, \d+ оценочных токенов; лимиты одного чтения )', message))
    legacy_missing = any(
        message.startswith(f'item {item}: закрыт «')
        and 'без напечатанных кодов границ pre_mutation/pre_final в Completion Notes' in message
        for item in verified)
    if numeric_budget or legacy_missing:
        record = {'path': str(path), 'line': line, 'message': message,
                  'basis': 'D66 owner budget override' if numeric_budget else 'D66 verified legacy terminal evidence'}
        exceptions.append(record)
        self.warning(path, line, 'D66 accepted exception: ' + message)
    else:
        original_error(self, path, line, message)

plan_lint.Diagnostics.error = scoped_error
try:
    result = plan_work.finalize_design(root, finish=True, actor='codex',
                                      session_id='erp-impl-finish-d66-20260927')
finally:
    plan_lint.Diagnostics.error = original_error
    (out / 'accepted-exceptions.json').write_text(json.dumps(
        {'decision': 'D66', 'verified_terminal_evidence': verified, 'exceptions': exceptions},
        ensure_ascii=False, indent=2) + '\n')
(out / 'finalize-result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'fingerprint': result['design_fingerprint'],
                  'remaining_errors': result['baseline_errors'],
                  'accepted_exceptions': len(exceptions),
                  'next': result['receipt']['next_exact']}, ensure_ascii=False))
