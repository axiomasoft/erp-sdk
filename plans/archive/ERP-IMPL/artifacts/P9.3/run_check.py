"""Capture reproducible P9.3 delta checks; invoke with ID and an argv after --."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent


def sha(data):
    return hashlib.sha256(data).hexdigest()


def main():
    check_id, *argv = sys.argv[1:]
    if argv and argv[0] == "--":
        argv.pop(0)
    env = os.environ.copy()
    sdk = Path("/home/vostrikov/.cache/erp-sdk/flutter-3.47.3")
    env["PATH"] = str(sdk / "bin") + os.pathsep + env["PATH"]
    inputs = {}
    for directory in ("packages", "contracts", "examples", "tools", "tool", ".github"):
        for path in (ROOT / directory).rglob("*"):
            if path.is_file() and not any(part in {".dart_tool", "build", ".git", "__pycache__"} for part in path.parts):
                inputs[path.relative_to(ROOT).as_posix()] = sha(path.read_bytes())
    for name in ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", "versions.yaml"):
        path = ROOT / name
        inputs[name] = sha(path.read_bytes())
    stamp = sdk / "bin/cache/flutter.version.json"
    start = datetime.datetime.now(datetime.timezone.utc).isoformat()
    proc = subprocess.run(argv, cwd=ROOT, env=env, capture_output=True)
    stdout = OUT / f"{check_id}.stdout.log"
    stderr = OUT / f"{check_id}.stderr.log"
    stdout.write_bytes(proc.stdout)
    stderr.write_bytes(proc.stderr)
    result = {"id": check_id, "argv": argv, "cwd": ".", "start_utc": start,
              "end_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "exit_code": proc.returncode, "inputs_sha256": inputs,
              "environment": {k: env[k] for k in ("DIALECT", "AXIOMA_PROPERTY_SEED", "AXIOMA_PROPERTY_EXAMPLES", "AXIOMA_GOLDEN_OUTPUT") if k in env},
              "toolchain": {"flutter_root": str(sdk), "version_stamp_sha256": sha(stamp.read_bytes()),
                            "path_prefix": str(sdk / "bin")},
              "stdout": {"path": str(stdout.relative_to(ROOT)), "sha256": sha(proc.stdout)},
              "stderr": {"path": str(stderr.relative_to(ROOT)), "sha256": sha(proc.stderr)}}
    (OUT / f"{check_id}.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"id": check_id, "exit_code": proc.returncode, "stdout_tail": proc.stdout.decode(errors="replace")[-3500:], "stderr_tail": proc.stderr.decode(errors="replace")[-3500:]}, ensure_ascii=False))
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
