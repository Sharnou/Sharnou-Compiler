#!/usr/bin/env python3
"""Run NC.3A schema, cross-field invariant and adversarial tests."""
from __future__ import annotations

import argparse
import json
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "Tools" / "NC_3A"))

from contract_validator import validate_project_contract  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, default=ROOT / "Build/NC_3A/qualification-report.json")
    args = parser.parse_args()

    contract_errors = validate_project_contract(ROOT)
    suite = unittest.defaultTestLoader.discover(
        str(ROOT / "Tests" / "NC_3A"), pattern="test_*.py"
    )
    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2).run(suite)
    passed = result.testsRun - len(result.failures) - len(result.errors) - len(result.skipped)
    status = "PASS" if result.wasSuccessful() and not contract_errors else "FAIL"
    summary = {
        "milestone": "NC.3A",
        "status": status,
        "qualification": (
            "WINDOWS_CI_PASS_STATIC_CONTRACT_VALIDATION_ONLY"
            if status == "PASS" and os.name == "nt"
            else "STATIC_VALIDATION_PASS_NOT_WINDOWS"
            if status == "PASS"
            else "FAILED"
        ),
        "tests_run": result.testsRun,
        "passed": passed,
        "failures": len(result.failures),
        "errors": len(result.errors),
        "skipped": len(result.skipped),
        "contract_errors": contract_errors,
        "native_cpuid_executed": False,
        "xgetbv_executed": False,
        "processor_affinity_changed": False,
        "external_program_downloads_on_user_pc": 0,
        "sole_user_pc_download_install_program": "Sharnou Engine.exe",
        "user_pc_external_tool_installation": "PROHIBITED"
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print("\nNC.3A qualification summary:\n" + json.dumps(summary, indent=2, sort_keys=True))
    return 0 if status == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
