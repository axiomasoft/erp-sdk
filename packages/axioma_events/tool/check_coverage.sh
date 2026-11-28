#!/usr/bin/env bash
set -euo pipefail
# Run from the workspace root. H10 requires >=80% per affected package.
mkdir -p build/axioma_events_coverage
TASK_EVENTS_COVERAGE_DIR=$(mktemp -d "$PWD/build/axioma_events_coverage/run.XXXXXX")
bash tools/coverage/collect_consumers.sh "$TASK_EVENTS_COVERAGE_DIR" packages/axioma_events packages/axioma_utils contracts/axioma_contracts
for TASK_EVENTS_PACKAGE_DIR in packages/axioma_events packages/axioma_utils contracts/axioma_contracts; do
  TASK_EVENTS_PACKAGE_NAME=${TASK_EVENTS_PACKAGE_DIR##*/}
  dart run coverage:format_coverage --lcov --in "$TASK_EVENTS_COVERAGE_DIR" --out "build/$TASK_EVENTS_PACKAGE_NAME.events.lcov" --report-on "$PWD/$TASK_EVENTS_PACKAGE_DIR/lib" --ignore-files='**/*.g.dart'
done
# Apply the threshold to filtered LCOV; --fail-under includes SDK/dependency code.
python3 - <<'PY'
from pathlib import Path
for name in ('axioma_events', 'axioma_utils', 'axioma_contracts'):
    lines = Path(f'build/{name}.events.lcov').read_text().splitlines()
    found = sum(int(line[3:]) for line in lines if line.startswith('LF:'))
    hit = sum(int(line[3:]) for line in lines if line.startswith('LH:'))
    if found == 0 or hit * 100 < found * 80:
        raise SystemExit(f'{name}: coverage below 80% ({hit}/{found})')
    print(f'{name}: {hit}/{found} lines, {hit * 100 / found:.2f}% >= 80% PASS')
PY
rm -r -- "$TASK_EVENTS_COVERAGE_DIR"
