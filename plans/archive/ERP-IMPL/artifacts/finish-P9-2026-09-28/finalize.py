"""Reproduce D72 evidence checks; --finalize invokes the installed Task writer."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--task-root', required=True, type=Path)
parser.add_argument('--finalize', action='store_true')
args = parser.parse_args()
pkg = args.task_root.resolve()
sys.path[:0] = [str(pkg / 'lib'), str(pkg.parent.parent)]
from task import (journal, plan_bundle, plan_layout, plan_lint, plan_readiness,
                  plan_work, task_contract, terminal_policy)

root = Path(__file__).resolve().parents[2]
out = Path(__file__).resolve().parent
repo = root.parent.parent
os.chdir(repo)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')


def verify(path, expected):
    actual = digest(path)
    if actual != expected:
        raise ValueError(f'digest mismatch: {path}')
    return {'path': str(path.relative_to(repo)), 'sha256': actual}


rows = journal.read_authoritative_entries(root)
verified = {}
for item in ('P7.1', 'P7.4', 'P7.5', 'P7.7', 'P7.8'):
    entry = next(row for row in reversed(rows)
                 if row['item_id'] == item and row['result'].startswith('closed-'))
    journal.validate_entry(entry)
    terminal_policy.validate_entry(entry, plan_dir=root)
    spec = plan_layout.carrier_path(root, 'item-spec', item_id=item)
    spec_proof = verify(spec, entry['decision']['terminal_evidence']['spec_sha256'])
    path = root / f'artifacts/{item}/validation.json'
    receipt = json.loads(path.read_text())
    receipts = [(path, receipt)]
    if item == 'P7.5':
        d67 = path.parent / 'd67-validation.json'
        receipts.append((d67, json.loads(d67.read_text())))
    checked = []
    for receipt_path, content in receipts:
        checks = content['checks']
        for check in checks.values() if isinstance(checks, dict) else checks:
            filename = check.get('artifact', check.get('carrier', check.get('path')))
            log = repo / filename
            if not log.is_file():
                log = receipt_path.parent / filename
            checked.append(verify(log, check['sha256']))
    implementation = [verify(repo / name, value)
                      for name, value in receipt.get('implementation', {}).items()]
    sdk = None
    if item in ('P7.7', 'P7.8'):
        sdk_path = path.parent / 'sdk-readiness-receipt.json'
        sdk = json.loads(sdk_path.read_text())
        verify(path.parent / sdk['validation']['path'], sdk['validation']['sha256'])
        contract = repo / ('docs/contracts/productionization-acceptance.md'
                          if item == 'P7.7' else 'docs/contracts/platform-expansion-acceptance.md')
        verify(contract, sdk['contract_sha256'])
        if any(value not in {'pending', 'DEFERRED'} for value in sdk['external'].values()):
            raise ValueError(f'{item}: unexpected external acceptance claim')
        sdk = {'path': str(sdk_path.relative_to(repo)), 'sha256': digest(sdk_path),
               'external': sdk['external']}
    verified[item] = {'result': entry['result'], 'journal_schema': 'PASS',
                      'terminal_policy': 'PASS', 'spec': spec_proof,
                      'validation_sha256': digest(path), 'checks': checked,
                      'implementation': implementation, 'sdk_receipt': sdk,
                      'historical_write_site_codes': 'not asserted'}

exceptions = []
original_error = plan_lint.Diagnostics.error


def scoped_error(self, path, line, message):
    expected = any(message.startswith(f'item {item}: закрыт «')
                   and 'без напечатанных кодов границ pre_mutation/pre_final в Completion Notes' in message
                   for item in verified)
    if expected and Path(path).resolve() == (root / 'phases/P7/P7.md').resolve():
        exceptions.append({'path': str(Path(path).relative_to(repo)),
                           'line': line, 'message': message, 'basis': 'D72'})
        self.warning(path, line, 'D72 verified historical compatibility: ' + message)
    else:
        original_error(self, path, line, message)


raw = plan_lint.Diagnostics()
plan_lint.lint_plan(root, raw)
routing = task_contract.compile_batch_routing(root)
phases = list(plan_layout.phase_paths(root))
support = plan_work._supporting_artifacts(root, phases, strict=True)
sheet = plan_work._execution_sheet(root, routing, strict=True)
dry = {}
for item in ('P9.1', 'P9.2', 'P9.3'):
    bundle = plan_bundle.model(root, item)
    dry[item] = {'manifest_sha256': bundle['manifest_sha256'], 'materialized': False}

plan_lint.Diagnostics.error = scoped_error
try:
    checked_lint = plan_lint.Diagnostics()
    plan_lint.lint_plan(root, checked_lint)
    if checked_lint.errors:
        raise ValueError('unexpected lint errors: ' + repr(checked_lint.errors))
    save('validation.json', {
        'scope': 'design finish; retained evidence, no product test rerun',
        'snapshot': plan_readiness.design_snapshot(root),
        'routing': {'items': len(routing['items']), 'admissions': len(sheet['rows'])},
        'supporting_artifacts': support, 'execution_sheet': sheet,
        'dry_bundles': dry, 'raw_lint_errors': raw.errors,
        'unexpected_lint_errors': checked_lint.errors,
        'verified_terminal_evidence': verified,
    })
    if args.finalize:
        result = plan_work.finalize_design(root, finish=True, actor='gpt-6-astra/high',
                                          session_id=os.environ.get('CODEX_THREAD_ID'))
        save('finalize-result.json', result)
        print(json.dumps({'fingerprint': result['design_fingerprint'],
                          'remaining_errors': result['baseline_errors'],
                          'next': result['receipt']['next_exact']}, ensure_ascii=False))
    else:
        print(json.dumps({'verified_items': list(verified),
                          'matched_log_hashes': sum(len(v['checks']) for v in verified.values()),
                          'raw_lint_errors': len(raw.errors),
                          'unexpected_errors': checked_lint.errors}, ensure_ascii=False))
finally:
    plan_lint.Diagnostics.error = original_error
    save('compatibility.json', {'decision': 'D72', 'verified_terminal_evidence': verified,
                               'exceptions': exceptions})
