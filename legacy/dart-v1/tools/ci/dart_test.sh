#!/usr/bin/env bash
# Run package:test without a fresh workspace solve when Flutter is absent.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
if command -v flutter >/dev/null 2>&1; then
  dart test "$@"
  exit 0
fi
config="$root/.dart_tool/package_config.json"
if [[ ! -f "$config" ]]; then
  echo "dart_test.sh: missing $config and flutter is not on PATH" >&2
  exit 1
fi
test_bin="$(python3 - "$config" <<'PY'
import json, sys
from pathlib import Path
data = json.loads(Path(sys.argv[1]).read_text())
for package in data["packages"]:
    if package["name"] != "test":
        continue
    uri = package["rootUri"]
    if uri.startswith("file://"):
        uri = uri[7:]
    print(Path(uri) / "bin" / "test.dart")
    break
else:
    raise SystemExit("package:test is not in package_config.json")
PY
)"
dart --packages="$config" "$test_bin" "$@"
