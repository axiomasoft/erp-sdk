#!/usr/bin/env bash
set -euo pipefail
# Run from the workspace root. H10 requires >=80% per affected package.
TASK_EVENTS_COVERAGE_DIR=build/axioma_events_coverage
# Include real core/PDP/sync/developer consumers of the expanded contracts.
mkdir -p "$TASK_EVENTS_COVERAGE_DIR"
dart test packages/axioma_events/test packages/axioma_utils/test contracts/axioma_contracts/test packages/axioma_core/test/unit packages/axioma_authz/test/pdp_test.dart packages/axioma_authz/test/query_authorization_test.dart packages/axioma_authz/test/security_edges_test.dart packages/axioma_sync/test/unit contracts/axioma_dev_runtime/test --coverage="$TASK_EVENTS_COVERAGE_DIR" --reporter=expanded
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
