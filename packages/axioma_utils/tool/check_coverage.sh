#!/usr/bin/env bash
set -euo pipefail
# Coverage policy H10: at least 80% per affected package, generated files excluded.
mkdir -p build/axioma_utils_coverage
TASK_UTILS_COVERAGE_DIR=$(mktemp -d "$PWD/build/axioma_utils_coverage/run.XXXXXX")
bash tools/coverage/collect_consumers.sh "$TASK_UTILS_COVERAGE_DIR" packages/axioma_utils contracts/axioma_contracts
for TASK_UTILS_PACKAGE_DIR in packages/axioma_utils contracts/axioma_contracts; do
  TASK_UTILS_PACKAGE_NAME=${TASK_UTILS_PACKAGE_DIR##*/}
  dart run coverage:format_coverage --lcov --in "$TASK_UTILS_COVERAGE_DIR" --out "build/$TASK_UTILS_PACKAGE_NAME.lcov" --report-on "$PWD/$TASK_UTILS_PACKAGE_DIR/lib" --ignore-files='**/*.g.dart'
done
# coverage 1.15.1's --fail-under evaluates its unfiltered hitmap, including SDK
# and dependencies. Apply the per-package policy to its filtered LCOV output.
python3 - <<'PY'
from pathlib import Path
for name in ('axioma_utils', 'axioma_contracts'):
    lines = Path(f'build/{name}.lcov').read_text().splitlines()
    found = sum(int(line[3:]) for line in lines if line.startswith('LF:'))
    hit = sum(int(line[3:]) for line in lines if line.startswith('LH:'))
    if found == 0 or hit * 100 < found * 80:
        raise SystemExit(f'{name}: coverage below 80% ({hit}/{found})')
    print(f'{name}: {hit}/{found} lines, {hit * 100 / found:.2f}% >= 80% PASS')
PY
rm -r -- "$TASK_UTILS_COVERAGE_DIR"
