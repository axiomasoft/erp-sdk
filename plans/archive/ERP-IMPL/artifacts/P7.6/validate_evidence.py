"""Check the repaired risk-based Validation aggregate without rerunning suites.

Original command exits, including RED runs, remain in validation.json/raw logs.
The Task receipt represents the whole prose carrier's aggregate acceptance.
"""
import hashlib
import json
from pathlib import Path


def check():
    output = Path(__file__).resolve().parent
    root = output.parents[3]
    report = json.loads((output / "validation.json").read_text())
    assert report["status"] == "GREEN" and report["scope"] == "D68-SDK-only"
    for name, digest in report["raw_artifacts"].items():
        assert hashlib.sha256((output / name).read_bytes()).hexdigest() == digest, name
    for name, digest in report["implementation_files"].items():
        assert hashlib.sha256((root / name).read_bytes()).hexdigest() == digest, name
    for name, count in [("regcontent-repair-tests.log", 17),
                        ("data-repair-tests.log", 4),
                        ("schema-repair-tests.log", 2),
                        ("golden-final-tests.log", 4)]:
        assert f"+{count}: All tests passed!" in (output / name).read_text(), name
    assert "+81 -13: Some tests failed." in (output / "regcontent-tests.log").read_text()
    assert "+4 -2: Some tests failed." in (output / "data-final-tests.log").read_text()
    assert "No issues found!" in (output / "analyze.log").read_text()
    assert "(0 changed)" in (output / "format.log").read_text()
    assert "dependencies OK" in (output / "dependencies.log").read_text()
    assert not (output / "diff.log").read_text()
    assert "GREEN: D68 SDK" in (output / "receipt-sdk.log").read_text()
    assert "REJECTED:" in (output / "receipt-production.log").read_text()
    assert "Production acceptance pending" in (output / "receipt-production.log").read_text()
    receipt = json.loads((output / "sdk-readiness-receipt.json").read_text())
    assert receipt["production_status"] == "pending"
    assert all(value == "pending" for value in receipt["external"].values())
    assert receipt["contract_sha256"] == hashlib.sha256(
        (root / "docs/contracts/aifina-readiness.md").read_bytes()).hexdigest()
    assert all(row["sha256"] == hashlib.sha256(
        (output / row["artifact"]).read_bytes()).hexdigest()
        for row in receipt["checks"].values())
    return report


if __name__ == "__main__":
    check()
    print("PASS: repaired D68 SDK Validation aggregate; raw RED runs retained; production pending")
