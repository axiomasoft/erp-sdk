#!/usr/bin/env python3
"""H10: aggregate real suites, load unused libraries, enforce per-package lines.

No Python dependencies. Run from any directory. Only generated *.g.dart is
excluded. --native-only produces incomplete evidence and never accepts H10.
"""
import argparse
import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import sys
from urllib.parse import unquote, urljoin, urlparse

ROOT = pathlib.Path(__file__).resolve().parents[2]
CRITICAL = {"data", "authz", "tax", "finance", "fiscal", "receipt"}


def packages(root=ROOT):
    result = {}
    for base in ("packages", "contracts"):
        for path in sorted((root / base).glob("axioma_*/pubspec.yaml")):
            source = path.read_text()
            name = re.search(r"^name:\s*(\w+)\s*$", source, re.M)[1]
            result[name] = dict(path=path.parent, flutter=bool(re.search(
                r"^\s+sdk:\s*flutter\s*$", source, re.M)),
                threshold=90 if name.removeprefix("axioma_") in CRITICAL else 80)
    return result


def read_lcov(path, base, hits=None):
    """Union line identities, sum hits; never sum LF/LH across duplicate runs."""
    if hits is None:
        hits = {}
    source = None
    for line in path.read_text().splitlines():
        if line.startswith("SF:"):
            source = pathlib.Path(line[3:])
            if not source.is_absolute():
                source = base / source
            source = source.resolve()
            hits.setdefault(source, {})
        elif line.startswith("DA:"):
            number, count, *_ = line[3:].split(",")
            if source is None:
                raise ValueError("DA without SF")
            number, count = int(number), int(count)
            hits[source][number] = hits[source].get(number, 0) + count
    return hits


def summarize(catalog, hits):
    report = {}
    for name, package in catalog.items():
        lib = package["path"] / "lib"
        found = hit = 0
        for source, lines in hits.items():
            if source.is_relative_to(lib) and not source.name.endswith(".g.dart"):
                found += len(lines)
                hit += sum(value > 0 for value in lines.values())
        # An export-only SDK (axioma_dev_sdk) owns no executable lines. Prove
        # that from its source; empty coverage for a functional package fails.
        export_only = all(only_directives(p.read_text()) for p in lib.rglob("*.dart"))
        report[name] = dict(found=found, hit=hit, minimum=package["threshold"],
                            percent=round(100 * hit / found, 2) if found else None,
                            export_only=export_only,
                            passed=(found > 0 and hit * 100 >= found * package["threshold"])
                            or (found == 0 and export_only))
    return report


def only_directives(source):
    source = re.sub(r"/\*.*?\*/|//[^\n]*", "", source, flags=re.S)
    source = re.sub(r"\b(?:library|import|export|part)\b[^;]*;", "", source)
    return not source.strip()


def read_vm(paths, catalog, hits):
    represented = set()
    for path in paths:
        for item in json.loads(path.read_text()).get("coverage", []):
            uri = item.get("source", "")
            if not uri.startswith("package:"):
                continue
            name, relative = uri[8:].split("/", 1)
            if name not in catalog:
                continue
            source = catalog[name]["path"] / "lib" / relative
            represented.add(str(source.relative_to(ROOT)))
            lines = hits.setdefault(source, {})
            pairs = item["hits"]
            if len(pairs) % 2:
                raise ValueError(f"Malformed VM hit pairs: {path}")
            for number, count in zip(pairs[::2], pairs[1::2]):
                lines[number] = lines.get(number, 0) + count
    return represented


def executable(package_config, name, entry):
    data = json.loads(package_config.read_text())
    package = next(p for p in data["packages"] if p["name"] == name)
    uri = urljoin(package_config.as_uri(), package["rootUri"])
    path = pathlib.Path(unquote(urlparse(uri).path)) / entry
    return ["dart", f"--packages={package_config}", str(path)]


def source_snapshot(catalog):
    paths = {ROOT / "pubspec.yaml", ROOT / "pubspec.lock", pathlib.Path(__file__).resolve()}
    for package in catalog.values():
        paths.add(package['path'] / 'pubspec.yaml')
        for directory in ('lib', 'test'):
            paths.update((package['path'] / directory).rglob('*.dart'))
    return {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(paths)}


def loader(package, name, output):
    # The VM coverage collector requests forceCompile=true. Import every library,
    # including those never referenced by the behavioral suites. Parts are loaded
    # through their owning libraries. Aliases prevent name collisions.
    files = sorted((package["path"] / "lib").rglob("*.dart"))
    libraries = [p for p in files if not re.search(
        r"^\s*part\s+of\b", p.read_text(), re.M)]
    test_package = "flutter_test/flutter_test.dart" if package["flutter"] else "test/test.dart"
    lines = ["// Generated only for complete coverage denominator.",
             "// ignore_for_file: unused_import, implementation_imports",
             f"import 'package:{test_package}';"]
    lines += [f"import 'package:{name}/{p.relative_to(package['path'] / 'lib')}' as lib{i};"
              for i, p in enumerate(libraries)]
    lines += ["void main() { test('coverage library loading', () {}); }"]
    output.write_text("\n".join(lines) + "\n")
    return [str(p.relative_to(ROOT)) for p in files if not p.name.endswith(".g.dart")]


def run(command, cwd, log):
    with log.open("w") as stream:
        code = subprocess.run(command, cwd=cwd, stdout=stream,
                              stderr=subprocess.STDOUT).returncode
    print(f"{'PASS' if code == 0 else 'FAIL'} suite {cwd.name}: {log.relative_to(ROOT)}", flush=True)
    return code == 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-only", action="store_true")
    parser.add_argument("--resolved-graph", action="store_true",
                        help="invoke installed test binary without running pub")
    parser.add_argument("--evaluate-only", action="store_true",
                        help="reevaluate existing artifacts; do not rerun suites")
    args = parser.parse_args()
    catalog = packages()
    if len(catalog) != 21:
        raise SystemExit("SDK package count changed; review H10 ownership")
    out = ROOT / "build/h10"
    previous = json.loads((out / "summary.json").read_text()) if args.evaluate_only else None
    before = previous.get('source_snapshot', {}) if previous else source_snapshot(catalog)
    if out.exists() and not args.evaluate_only:
        shutil.rmtree(out)
    out.mkdir(parents=True, exist_ok=True)
    raw = out / "raw"
    raw.mkdir(exist_ok=True)
    config = ROOT / ".dart_tool/package_config.json"
    test_command = executable(config, "test", "bin/test.dart") if args.resolved_graph else ["dart", "test"]
    suites = previous["suites"] if previous else {}
    inputs = previous["loaded_inputs"] if previous else {}
    lcovs = []
    for name, package in catalog.items():
        if previous:
            if package["flutter"]:
                lcovs.append((out / f"{name}.lcov", package["path"]))
            continue
        if args.native_only and package["flutter"]:
            suites[name] = "UNAVAILABLE: Flutter lane not run"
            continue
        load = package["path"] / ".dart_tool/h10_load_test.dart"
        load.parent.mkdir(parents=True, exist_ok=True)
        inputs[name] = loader(package, name, load)
        load_argument = str(load.relative_to(package["path"]))
        tests = ["test", load_argument] if (package["path"] / "test").exists() else [load_argument]
        if package["flutter"]:
            lcov = out / f"{name}.lcov"
            command = ["flutter", "test", *tests, "--coverage", f"--coverage-path={lcov}",
                       "--concurrency=1", "--reporter=expanded"]
            lcovs.append((lcov, package["path"]))
        else:
            command = [*test_command, *tests, f"--coverage={raw / name}",
                       "--coverage-package=^axioma_", "--concurrency=1", "--reporter=expanded"]
        try:
            suites[name] = run(command, package["path"], out / f"{name}.log")
        finally:
            load.unlink(missing_ok=True)
    hits = {}
    for lcov, base in lcovs:
        if lcov.exists():
            read_lcov(lcov, base, hits)
    represented = {str(p.relative_to(ROOT)) for p in hits if p.is_relative_to(ROOT)}
    native = list(raw.rglob("*.json"))
    # Also accepts the absolute-loader paths in the first audit experiment.
    native += list(out.glob("*_load_test.dart.vm.json"))
    represented.update(read_vm(native, catalog, hits))
    report = summarize(catalog, hits)
    missing = sorted({p for paths in inputs.values() for p in paths} - represented)
    # Declaration-only files legitimately have no executable lines; use the
    # source-load manifest as evidence and list omissions for review, never hide
    # a zero denominator or absent package from the policy summary.
    unchanged = before == source_snapshot(catalog)
    result = dict(policy="H10", suites=suites, packages=report, loaded_inputs=inputs,
                  source_snapshot=before, unchanged_sources=unchanged,
                  sources_without_vm_lines=missing, native_artifacts=len(native),
                  complete=not args.native_only,
                  passed=not args.native_only and bool(native) and unchanged and
                  all(v is True for v in suites.values()) and
                  all(p["passed"] for p in report.values()))
    (out / "summary.json").write_text(json.dumps(result, indent=2) + "\n")
    gaps = {str(p.relative_to(ROOT)): sorted(n for n, v in lines.items() if not v)
            for p, lines in hits.items() if p.is_relative_to(ROOT)
            and not p.name.endswith(".g.dart") and any(not v for v in lines.values())}
    (out / "uncovered.json").write_text(json.dumps(gaps, indent=2) + "\n")
    for name, entry in report.items():
        print(f"{name}: {entry['hit']}/{entry['found']} = {entry['percent']}%; required {entry['minimum']}%")
    print(f"H10 {'PASS' if result['passed'] else 'NOT ACCEPTED'}: {out / 'summary.json'}")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
