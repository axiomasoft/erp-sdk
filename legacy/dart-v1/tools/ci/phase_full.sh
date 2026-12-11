#!/usr/bin/env bash
# Full phase: the fast phase, then the rest of the axioma_utils suite.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
bash "$root/tools/ci/phase_fast.sh"
bash "$root/tools/ci/dart_test.sh" packages/axioma_utils/test
