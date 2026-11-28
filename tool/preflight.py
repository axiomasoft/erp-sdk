#!/usr/bin/env python3
"""Read-only environment checks against this repository's declared pins."""
import argparse
import json
import pathlib
import re
import subprocess
import sys
from urllib.parse import unquote, urljoin, urlparse

ROOT = pathlib.Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--resolved", action="store_true", help="also verify package_config paths")
    args = parser.parse_args()
    pins = set()
    for workflow in (ROOT / ".github/workflows").glob("*.yaml"):
        pins.update(re.findall(r"flutter-version:\s*([\d.]+)", workflow.read_text()))
    errors = []
    if len(pins) != 1:
        errors.append(f"Inconsistent Flutter workflow pins: {sorted(pins)}")
    source = (ROOT / "pubspec.yaml").read_text()
    required_dart = re.search(r"sdk:\s*\^([\d.]+)", source)[1]
    minimum = tuple(map(int, required_dart.split('.')))
    for command in (["dart", "--version"], ["flutter", "--version", "--machine"]):
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=30)
            if result.returncode:
                raise ValueError(result.stderr.strip() or result.stdout.strip())
            if command[0] == "dart":
                actual = re.search(r"Dart SDK version:\s*([\d.]+)", result.stdout + result.stderr)[1]
                version = tuple(map(int, actual.split('.')))
                print(f"Dart {actual}; required ^{required_dart}")
                if not minimum <= version < (minimum[0] + 1, 0, 0):
                    errors.append("Dart outside workspace SDK constraint")
            else:
                data = json.loads(result.stdout)
                actual = data["frameworkVersion"]
                print(f"Flutter {actual}; workflow pin {','.join(sorted(pins))}")
                if actual not in pins:
                    errors.append("Flutter differs from CI pin")
                bundled = tuple(map(int, re.match(r"[\d.]+", data["dartSdkVersion"])[0].split('.')))
                if not minimum <= bundled < (minimum[0] + 1, 0, 0):
                    errors.append("Flutter bundled Dart outside workspace constraint")
        except (OSError, ValueError, subprocess.TimeoutExpired, TypeError, KeyError) as error:
            errors.append(f"{command[0]} unavailable: {error}")
    if args.resolved:
        config = ROOT / ".dart_tool/package_config.json"
        if not config.exists():
            errors.append("Run pinned flutter pub get --enforce-lockfile")
        else:
            for package in json.loads(config.read_text())["packages"]:
                path = pathlib.Path(unquote(urlparse(urljoin(config.as_uri(), package["rootUri"])).path))
                if not path.exists():
                    errors.append(f"Resolved package missing: {package['name']} ({path})")
    for error in errors:
        print(f"FAIL: {error}")
    if not errors:
        print("PASS: toolchain checks" + (" and resolved paths" if args.resolved else ""))
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
