"""Deterministic R2.6.4 fixture probe and fail-closed exit-code contract.

This small isolated CLI is used by the Windows PowerShell 5.1 fixture tests.
It uses only the Python standard library and the in-repository R2.6 validator.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "Tests" / "R2_6"))

from Tools.R2_6.contract import compute_record_digest, load_schema
from Tools.R2_6.semantic import compute_lifecycle_history_digest, validate_record_bytes

SUPPORTED_CAPABILITIES = frozenset({
    "strict-json",
    "schema-subset",
    "sharnou-jcs-1",
    "r2-6-semantic-validation",
})

EXIT_ACCEPTED = 0
EXIT_RECORD_REJECTED = 1
EXIT_MALFORMED_INPUT = 2
EXIT_VALIDATOR_INTERNAL_ERROR = 3
EXIT_UNSUPPORTED_REQUIRED_CAPABILITY = 3
EXIT_FIXTURE_EXPECTATION_MISMATCH = 4
EXIT_HARNESS_FAILURE = 4

_ERROR_EXIT_CODES = {
    "UNSUPPORTED_REQUIRED_CAPABILITY": EXIT_UNSUPPORTED_REQUIRED_CAPABILITY,
    "FIXTURE_INTERNAL_ERROR": EXIT_VALIDATOR_INTERNAL_ERROR,
    "FIXTURE_EXPECTATION_MISMATCH": EXIT_FIXTURE_EXPECTATION_MISMATCH,
    "UNKNOWN_FIXTURE": EXIT_HARNESS_FAILURE,
}


def _error_exit_code(code: str) -> int:
    """Map each stable error class to the published process-exit contract.

    Unknown error identifiers fail closed as validator-internal errors. They
    must never be silently classified as fixture expectation mismatches.
    """
    return _ERROR_EXIT_CODES.get(code, EXIT_VALIDATOR_INTERNAL_ERROR)


def _write_error(code: str, details: dict[str, str]) -> int:
    payload = {"error": code, **details}
    sys.stderr.write(json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n")
    return _error_exit_code(code)


def _run_fixture(fixture_id: str) -> int:
    if fixture_id != "R26-049":
        return _write_error("UNKNOWN_FIXTURE", {"fixture_id": fixture_id})

    from test_r2_6_2 import minimal_valid_record

    schema_path = ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json"
    try:
        schema = load_schema(schema_path.read_bytes())
        envelope = minimal_valid_record()
        envelope["record_sha256"] = compute_record_digest(envelope["record"])
        envelope["lifecycle_history_sha256"] = compute_lifecycle_history_digest(
            envelope["lifecycle_history"]
        )
        input_bytes = json.dumps(
            envelope,
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8")
        report = validate_record_bytes(input_bytes, schema)
    except Exception as exc:
        return _write_error(
            "FIXTURE_INTERNAL_ERROR",
            {"fixture_id": fixture_id, "exception_type": type(exc).__name__},
        )

    if not report.passed:
        return _write_error(
            "FIXTURE_EXPECTATION_MISMATCH",
            {
                "fixture_id": fixture_id,
                "expected": "ACCEPT",
                "actual": "BLOCK_PASS",
                "deferred_checks": ";".join(report.deferred_checks),
            },
        )

    result = {
        "case_id": fixture_id,
        "outcome": "ACCEPT",
        "record_sha256": report.record_sha256,
        "canonical_record_sha256": hashlib.sha256(report.canonical_record).hexdigest(),
        "lifecycle_history_sha256": report.lifecycle_history_sha256,
        "deferred_checks": list(report.deferred_checks),
    }
    sys.stdout.write(json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n")
    return EXIT_ACCEPTED


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--fixture", metavar="R26-ID")
    group.add_argument("--probe-expectation-mismatch", action="store_true")
    group.add_argument("--require-capability", metavar="CAPABILITY")
    args = parser.parse_args(argv)

    if args.probe_expectation_mismatch:
        return _write_error(
            "FIXTURE_EXPECTATION_MISMATCH",
            {"fixture_id": "R26-052", "expected": "ACCEPT", "actual": "REJECT"},
        )

    if args.require_capability:
        if args.require_capability not in SUPPORTED_CAPABILITIES:
            return _write_error(
                "UNSUPPORTED_REQUIRED_CAPABILITY",
                {"capability": args.require_capability, "required": "FAIL_CLOSED"},
            )
        return EXIT_ACCEPTED

    return _run_fixture(args.fixture)


if __name__ == "__main__":
    raise SystemExit(main())
