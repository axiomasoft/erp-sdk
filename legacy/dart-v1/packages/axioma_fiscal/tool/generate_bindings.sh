#!/usr/bin/env bash
set -euo pipefail
TASK_GENERATOR_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$TASK_GENERATOR_DIR/generate_bindings.py"
