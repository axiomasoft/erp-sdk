"""Execute an exact P7.1 check and retain its real exit/status provenance."""
import datetime
import hashlib
import json
import pathlib
import shlex
import subprocess
import sys

checks = {
    'finance-tests': 'dart run melos exec -c 1 --scope=axioma_finance -- dart test',
    'regcontent-tests': 'dart run melos exec -c 1 --scope=axioma_regcontent -- dart test',
    'data-finance-tests': 'dart run melos exec -c 1 --scope=axioma_data -- dart test test/finance',
    'tax-tests': 'dart run melos exec -c 1 --scope=axioma_tax -- dart test',
    'analyze': 'dart run melos run analyze --no-select',
    'deps-check': 'dart run melos run deps:check --no-select',
    'format': 'dart format --output=none --set-exit-if-changed packages/axioma_finance packages/axioma_regcontent packages/axioma_data packages/axioma_tax',
    'data-full-tests': 'dart run melos exec -c 1 --scope=axioma_data -- dart test',
}
name = sys.argv[1]
command = checks[name]
out = pathlib.Path(__file__).resolve().parent
started = datetime.datetime.now(datetime.timezone.utc).isoformat()
head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
with (out / f'{name}.log').open('w') as log:
    result = subprocess.run(shlex.split(command), stdout=log, stderr=subprocess.STDOUT)
receipt = {
    'command': command, 'exit_code': result.returncode, 'head': head,
    'started_at': started,
    'finished_at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
    'artifact': f'plans/ERP-IMPL/artifacts/P7.1/{name}.log',
    'sha256': hashlib.sha256((out / f'{name}.log').read_bytes()).hexdigest(),
}
(out / f'{name}.receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
print(json.dumps(receipt))
sys.exit(result.returncode)
