#!/usr/bin/env bash
# Fast phase: analyzer plus the canonical JSON unit tests.
# A non-zero exit fails the phase. Heavier CI jobs declare needs: [fast].
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/packages/axioma_utils"
dart analyze --fatal-infos .
cd "$root"
bash "$root/tools/ci/dart_test.sh" packages/axioma_utils/test/unit/canonical_json_test.dart
