"""Exercise the real offline tools; pending external outcomes must be rejected."""
import json
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[4]
cases = [
    ['dart', 'run', 'tool/regcloud_acceptance.dart', '--receipt',
     'plans/ERP-IMPL/artifacts/P7.5/publisher-receipt.json'],
    ['dart', 'run', 'tool/regcontent_acceptance.dart',
     'plans/ERP-IMPL/artifacts/P7.6/sdk-readiness-receipt.json', '--require-production'],
    ['dart', 'run', 'tool/productionization/check.dart', '--manifest',
     'plans/ERP-IMPL/artifacts/P7.7/evidence.json'],
    ['dart', 'run', 'tool/platform_acceptance.dart', '--manifest',
     'plans/ERP-IMPL/artifacts/P7.8/evidence.json'],
]
for argv in cases:
    result = subprocess.run(argv, cwd=root, capture_output=True, text=True)
    print(json.dumps({'argv': argv, 'actual_exit_code': result.returncode,
                      'stdout': result.stdout, 'stderr': result.stderr}))
    assert result.returncode == 1, argv
    assert any(word in (result.stdout + result.stderr).lower()
               for word in ('pending', 'rejected')), argv
print('PASS: all four pending external gates rejected; no production acceptance')
