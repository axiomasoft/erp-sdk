"""P1.10: source fidelity, completeness, approval patch and acceptance evidence.

Run from the repository root. --require-accepted fails until owner acceptance.
Historical excerpts are compared to their recorded git source, not silently
rewritten when the separately reviewed canon patch is applied.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


ROOT = Path.cwd()
ARTIFACTS = ROOT / "plans/ERP-IMPL/artifacts/P1.10"
parser = argparse.ArgumentParser()
parser.add_argument("--require-accepted", action="store_true")
args = parser.parse_args()
errors = []
pending = []


def check(condition, message):
    if not condition:
        errors.append(message)


def sha(value):
    return hashlib.sha256(value.encode()).hexdigest()


manifest = json.loads((ARTIFACTS / "transcription.json").read_text())
check(sorted(row["adr"] for row in manifest) == list(range(24, 97)),
      "transcription index must cover exactly 024–096")
source_cache = {}
statuses = {}
excerpt_count = 0
for row in manifest:
    path = ROOT / row["file"]
    check(path.exists(), f"missing {path}")
    if not path.exists():
        continue
    text = path.read_text()
    states = re.findall(r"^Status: (\w+)$", text, re.M)
    check(len(states) == 1, f"{path}: expected exactly one Status")
    statuses[str(row["adr"])] = states[0] if states else "missing"
    if states not in (["accepted"], ["amended"]):
        pending.append(f"ADR-{row['adr']:03}: owner acceptance pending")
    for heading in ("Context", "Decision", "Consequences", "Нормативное раскрытие"):
        check(f"## {heading}\n" in text, f"{path}: missing {heading}")
    check(row["decision"] in text, f"{path}: original ADR row changed")
    key = (row["source_commit"], row["row_source"])
    if key not in source_cache:
        source_cache[key] = subprocess.check_output(
            ["git", "show", ":".join(key)], text=True)
    check(row["row"] in source_cache[key], f"{path}: source row not found")
    for index, excerpt in enumerate(row["excerpts"]):
        match = re.search(
            rf"<!-- source-excerpt:{index} -->\n(.*?)\n<!-- /source-excerpt:{index} -->",
            text, re.S)
        check(match is not None, f"{path}: missing excerpt {index}")
        if match is None:
            continue
        quoted = match[1].splitlines()
        check(all(line == ">" or line.startswith("> ") for line in quoted),
              f"{path}: malformed quote {index}")
        body = "\n".join(line[2:] if line.startswith("> ") else "" for line in quoted)
        check(sha(body) == excerpt["sha256"], f"{path}: altered excerpt {index}")
        key = (row["source_commit"], excerpt["source"])
        if key not in source_cache:
            source_cache[key] = subprocess.check_output(
                ["git", "show", ":".join(key)], text=True)
        check(body in source_cache[key], f"{path}: excerpt absent in recorded source")
        fences = [line for line in body.splitlines() if re.match(r"^(```|~~~)", line)]
        check(len(fences) % 2 == 0, f"{path}: truncated fenced source {index}")
        excerpt_count += 1
    # Only wrapper/amendment links belong to this document. Quoted source links
    # retain their explicitly documented original context.
    wrapper = "\n".join(line for line in text.splitlines() if not line.startswith(">"))
    for target in re.findall(r"\]\(([^)]+)\)", wrapper):
        if "://" in target or target.startswith("#"):
            continue
        check((path.parent / target.split("#")[0]).exists(),
              f"{path}: broken link {target}")

for number in (25, 30, 34, 36):
    text = (ROOT / f"docs/adr/ADR-{number:03}.md").read_text()
    check("## Amendment RV-4" in text and "Дословный держатель из 00 §8 (0.10)" in text,
          f"ADR-{number:03}: mandatory amendment/source marker absent")

evaluator = (ROOT / "docs/adr/ADR-097.md").read_text()
check("axioma_utils/src/expr/" in evaluator and "16 core + 5 contracts" in evaluator,
      "evaluator location/count absent")
if "Status: accepted" not in evaluator:
    pending.append("ADR-097 / OQ-2: placement awaiting owner acceptance")
decision = (ROOT / "plans/ERP-IMPL/decisions/D41-adr-round-two-reconciliation.md").read_text()
if "status: accepted\n" not in decision:
    pending.append("D41: explicit owner acceptance required")

counts = {
    "core": len(list((ROOT / "packages").glob("axioma_*/pubspec.yaml"))),
    "contracts": len(list((ROOT / "contracts").glob("*/pubspec.yaml"))),
}
check(counts == {"core": 16, "contracts": 5}, "physical package count differs")
for path, marker in (
    ("CLAUDE.md", "Ровно 16 core пакетов"),
    ("plans/erp/00_MASTER_PLAN_V3.md", "Архитектура: 16 модулей SDK"),
    ("plans/erp/02_Codebase_Architecture.md", "ПРИВАТНОЕ ядро: ровно 16 пакетов"),
):
    check(marker in (ROOT / path).read_text(), f"inconsistent counter: {path}")

patch = ARTIFACTS / "canon-amendments.patch"
if "status: accepted\n" not in decision:
    run = subprocess.run(["git", "apply", "--check", str(patch)],
                         capture_output=True, text=True)
    check(run.returncode == 0, "approval patch no longer applies: " + run.stderr)
    pending.append("canon-amendments.patch: prepared, not applied before approval")
    for path, digest in json.loads((ARTIFACTS / "patch-bases.json").read_text()).items():
        check(sha((ROOT / path).read_text()) == digest, f"patch base changed: {path}")
else:
    run = subprocess.run(["git", "apply", "--reverse", "--check", str(patch)],
                         capture_output=True, text=True)
    check(run.returncode == 0, "accepted canon patch is not applied: " + run.stderr)
    amended = {25, 28, 29, 30, 34, 35, 36, 37, 43, 44, 45, 46, 47, 52,
               53, 58, 59, 60, 61, 78}
    for number in range(24, 97):
        check(statuses.get(str(number)) == ("amended" if number in amended else "accepted"),
              f"ADR-{number:03}: status differs from accepted D41")
    check("OQ-2: Resolved → D41" in decision, "D41 must carry the OQ-2 resolution")
    current = (ROOT / "plans/ERP-IMPL/decisions/_current.md").read_text()
    questions = (ROOT / "plans/ERP-IMPL/open-questions.md").read_text()
    check("| D41 |" in current and "| D41 |" not in questions,
          "generated decision views do not reflect acceptance")

checks_file = ARTIFACTS / "checks.json"
if checks_file.exists():
    checks = json.loads(checks_file.read_text())
    for name in ("analyze", "test-unit"):
        check(checks.get(name, {}).get("exit_code") == 0, f"{name}: not green")
else:
    errors.append("analyze/test-unit evidence missing")

report = {
    "item": "P1.10", "structural_validation": "PASS" if not errors else "FAIL",
    "acceptance": "PENDING_OWNER" if pending else "PASS",
    "adr_count": len(manifest), "normative_excerpts": excerpt_count,
    "package_counts": counts, "statuses": statuses,
    "errors": errors, "pending": pending,
}
(ARTIFACTS / "validation.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({key: value for key, value in report.items()
                  if key not in ("statuses", "pending")}, ensure_ascii=False, indent=2))
print(f"Pending acceptance entries: {len(pending)}")
raise SystemExit(1 if errors or (args.require_accepted and pending) else 0)
