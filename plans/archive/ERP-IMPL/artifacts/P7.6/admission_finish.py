"""D66/D69: finish with explicit local compatibility; installed Task stays unchanged."""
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
out = root / 'artifacts/P7.6'
rows = [json.loads(line) for line in (root / 'journal.jsonl').read_text().splitlines()]
verified = {}
for item in ('P7.1', 'P7.4', 'P7.5'):
    entry = next(row for row in reversed(rows)
                 if row['item_id'] == item and row['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    path = root / f'artifacts/{item}/validation.json'
    receipt = json.loads(path.read_text())
    checked = []
    for check in receipt['checks']:
        log = Path(check['artifact']) if 'artifact' in check else path.parent / check['carrier']
        if not log.exists():
            log = path.parent / check['artifact']
        digest = hashlib.sha256(log.read_bytes()).hexdigest()
        if digest != check['sha256']:
            raise ValueError(f'{item}: log digest mismatch: {log}')
        checked.append({'path': str(log), 'sha256': digest})
    if item == 'P7.5':
        from task import plan_layout
        spec = plan_layout.carrier_path(root, 'item-spec', item_id=item)
        declared = entry['decision']['terminal_evidence']['spec_sha256']
        if hashlib.sha256(spec.read_bytes()).hexdigest() != declared:
            raise ValueError('P7.5 spec digest mismatch')
        for filename, digest in receipt['implementation'].items():
            if hashlib.sha256(Path(filename).read_bytes()).hexdigest() != digest:
                raise ValueError(f'P7.5 implementation digest mismatch: {filename}')
        d67 = json.loads((path.parent / 'd67-validation.json').read_text())
        for check in d67['checks']:
            if hashlib.sha256((path.parent / check['artifact']).read_bytes()).hexdigest() != check['sha256']:
                raise ValueError('D67 raw log hash mismatch')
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
                  'basis': 'D66 owner budget override' if numeric_budget else 'D66/D69 verified historical terminal evidence'}
        exceptions.append(record)
        self.warning(path, line, 'D66/D69 explicit compatibility: ' + message)
    else:
        original_error(self, path, line, message)

plan_lint.Diagnostics.error = scoped_error
try:
    result = plan_work.finalize_design(root, finish=True, actor='codex',
                                      session_id=__import__('os').environ.get('CODEX_THREAD_ID'))
finally:
    plan_lint.Diagnostics.error = original_error
    (out / 'finish-compatibility.json').write_text(json.dumps(
        {'decisions': ['D66', 'D69'], 'verified_terminal_evidence': verified, 'exceptions': exceptions},
        ensure_ascii=False, indent=2) + '\n')
(out / 'finish-result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'fingerprint': result['design_fingerprint'],
                  'remaining_errors': result['baseline_errors'],
                  'accepted_exceptions': len(exceptions),
                  'next': result['receipt']['next_exact']}, ensure_ascii=False))
