#!/usr/bin/env python3
"""Closed-schema and cross-artifact validator for B.5 final qualification evidence."""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
DLL = BUILD / "SharnouSehRtlUnwindExStaging.dll"
STATIC_REPORT = BUILD / "b5-unwind-ownership-static-evidence.json"
REPORT = BUILD / "b5-unwind-ownership-evidence.json"
LEDGER = Path(str(DLL) + ".nc3b3a.json")
LINK = Path(str(DLL) + ".unwind-linkmap.json")
MANIFEST = Path(str(DLL) + ".unwindinfo.json")
B4_SIDECAR = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
B4_REPORT = BUILD / "b4-rtlunwindex-staging-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C322B5-UnwindOwnership-Qualification-v1.schema.json"

SAFETY_FLAGS = [
    "borrowed_context_modified", "b4_rtlunwindex_invocation_enabled", "b4_rtlunwindex_executed",
    "windows_handler_callback_invoked", "windows_native_dispatch_enabled",
    "dispatcher_invocation_enabled", "context_modified", "control_transfer_performed",
    "catch_landing_executed", "cleanup_executed", "exception_object_lifecycle_enabled",
    "cpuid_executed", "xgetbv_executed",
]


class ValidationError(Exception):
    pass


def require(value: bool, message: str) -> None:
    if not value:
        raise ValidationError(message)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise ValidationError(f"{path.name} is missing or invalid JSON: {exc}") from exc
    require(isinstance(value, dict), f"{path.name} root is not an object")
    return value


def main() -> int:
    for path in (DLL, STATIC_REPORT, REPORT, LEDGER, LINK, MANIFEST, B4_SIDECAR, B4_REPORT, SCHEMA):
        require(path.is_file(), f"required B.5 evidence artifact missing: {path.relative_to(ROOT)}")

    schema = read_json(SCHEMA)
    Draft202012Validator.check_schema(schema)
    report = read_json(REPORT)
    static = read_json(STATIC_REPORT)
    ledger = read_json(LEDGER)
    link = read_json(LINK)
    manifest = read_json(MANIFEST)
    b4_sidecar = read_json(B4_SIDECAR)
    b4_report = read_json(B4_REPORT)

    errors = sorted(Draft202012Validator(schema).iter_errors(report),
                    key=lambda error: (list(map(str, error.absolute_path)), error.message))
    if errors:
        rendered = "; ".join(
            f"{'.'.join(map(str, error.absolute_path))}: {error.message}" for error in errors[:15]
        )
        raise ValidationError(f"B.5 qualification schema failure: {rendered}")

    head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"],
                          check=True, capture_output=True, text=True).stdout.strip().lower()
    pe_hash = sha256_file(DLL)
    static_hash = sha256_file(STATIC_REPORT)
    ledger_hash = sha256_file(LEDGER)
    link_hash = sha256_file(LINK)
    manifest_hash = sha256_file(MANIFEST)
    sidecar_hash = sha256_file(B4_SIDECAR)

    require(report["source_commit"] == head, "qualification report is not bound to git HEAD")
    require(len(report["workflow_event_sha"]) == 40
            and all(ch in "0123456789abcdef" for ch in report["workflow_event_sha"]),
            "workflow event SHA is not a lowercase 40-hex Git SHA")
    require(static["source_commit"] == head, "static verifier report is not exact-head bound")
    require(static["final_pe_sha256"] == pe_hash == report["generated_pe_sha256"],
            "final DLL SHA-256 differs from static or Windows evidence")
    require(report["static_report_sha256"] == static_hash, "static report hash mismatch")
    require(report["ledger_sha256"] == ledger_hash and report["link_map_sha256"] == link_hash,
            "ownership ledger or link map hash mismatch")
    require(report["encoder_manifest_sha256"] == manifest_hash,
            "encoder manifest hash mismatch")
    require(report["b4_staging_sidecar_sha256"] == sidecar_hash,
            "B.4 staging sidecar hash mismatch")
    require(report["verifier_sha256"] == static["verifier_sha256"],
            "static verifier code hash mismatch")
    require(report["generated_pe_bytes"] == DLL.stat().st_size,
            "final PE byte count differs from evidence")

    require(ledger["source_commit"] == link["source_commit"] == manifest["source_commit"] == head,
            "B.5 compiler metadata source commits disagree")
    require(link["pe_sha256"] == pe_hash and b4_sidecar["final_pe_sha256"] == pe_hash,
            "post-link or B.4 metadata does not bind the final PE")
    require(b4_report["source_head_sha"] == head
            and b4_report["generated_pe_sha256"] == pe_hash
            and b4_report["failed"] == 0
            and b4_report["passed"] == b4_report["test_count"],
            "B.4 predecessor evidence is not a complete exact-head pass")

    require(static["runtime_function_count"] == report["runtime_function_count"],
            "static verifier runtime-function count differs from final evidence")
    require(static["mutation_test_count"] == report["mutation_test_count"] >= 15,
            "B.5 adversarial mutation corpus count is incomplete")
    require(all(item["result"] == "REJECTED" for item in static["mutation_tests"]),
            "one or more B.5 mutation fixtures were not rejected")
    require(static["failed"] == 0 and static["passed"] >= 10,
            "B.5 raw-PE positive assertions are incomplete")
    require(report["passed"] == len(report["assertions"]) and report["failed"] == 0,
            "B.5 Windows assertions count is inconsistent")
    require(all(item["result"] == "PASS" for item in report["assertions"]),
            "B.5 Windows evidence contains a failed assertion")
    require(static["prelink_encoder_manifest"] is True
            and static["prelink_manifest_pe_emitted_flags_false_by_design"] is True
            and static["final_pe_pdata_xdata_verified_from_raw_image"] is True
            and manifest["pe_pdata_emitted"] is False
            and manifest["pe_xdata_emitted"] is False
            and manifest["pe_exception_directory_emitted"] is False,
            "pre-link encoder manifest was confused with the final PE-integrated exception data")

    for flag in SAFETY_FLAGS:
        require(report[flag] is False, f"forbidden B.5 safety boundary enabled: {flag}")
    require(static["native_dispatch_enabled"] is False
            and static["rtlunwindex_executed"] is False
            and b4_sidecar["rtl_unwind_ex_invocation_enabled"] is False
            and b4_sidecar["rtl_unwind_ex_executed"] is False,
            "B.5/B.4 static execution quarantine was not preserved")
    require(report["windows_rtl_virtual_unwind_executed"] is True
            and report["synthetic_context_copy_used"] is True,
            "read-only synthetic RtlVirtualUnwind proof is missing")
    require(report["borrowed_context_modified"] is False,
            "B.5 modified borrowed CONTEXT")

    target_symbols = set(static["targets"].keys())
    require(target_symbols == {"SharnouSehCallbackHelper", "SharnouSehPersonalityNonleaf"},
            "B.5 does not prove exactly the callback and helper functions")
    print("B.5 closed evidence validation: PASS")
    print(f"source={head}")
    print(f"PE_SHA256={pe_hash}")
    print(f"runtime_functions={report['runtime_function_count']}; mutations_rejected={report['mutation_test_count']}")
    print(f"Windows assertions={report['passed']}/{report['passed']}; all prohibited safety flags=false")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ValidationError as exc:
        print(f"B.5 evidence validation: FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
