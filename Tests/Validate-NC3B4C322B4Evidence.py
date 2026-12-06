#!/usr/bin/env python3
"""Independent B.4 schema and cross-artifact evidence validator.

This script validates generated evidence against closed schemas and binds every
claim to the final DLL and sidecar. Raw PE/code validation is performed by the
separate Windows PowerShell qualification harness before this script runs.
"""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
DLL = BUILD / "SharnouSehRtlUnwindExStaging.dll"
SIDECAR = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
REPORT = BUILD / "b4-rtlunwindex-staging-evidence.json"
SIDECAR_SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C322B4-RtlUnwindEx-Staging-Evidence-v1.schema.json"
REPORT_SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C322B4-RtlUnwindEx-Qualification-v1.schema.json"

EXPECTED_LOCATIONS = ["RCX", "RDX", "R8", "R9", "[RSP+0x20]", "[RSP+0x28]"]
EXPECTED_REPORT_SOURCES = [
    "ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME",
    "RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL",
    "ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD",
    "FIXED_64_BIT_TEST_RETURNVALUE",
    "ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD",
    "NULL_HISTORYTABLE",
]
EXPECTED_SIDECAR_SOURCES = [
    "ORIGINAL_HELPER_PARAMETER_2_ESTABLISHERFRAME",
    "RIP_RELATIVE_OWNER_LOCAL_LANDING_LABEL",
    "ORIGINAL_HELPER_PARAMETER_1_EXCEPTIONRECORD",
    "FIXED_64_BIT_TEST_RETURNVALUE",
    "ORIGINAL_HELPER_PARAMETER_3_CONTEXTRECORD",
    "NULL_HISTORYTABLE",
]
SAFETY_FLAGS = [
    "api_invocation_enabled",
    "api_executed",
    "rtl_unwind_ex_invocation_enabled",
    "rtl_unwind_ex_executed",
    "dispatcher_invocation_enabled",
    "context_modified",
    "control_transfer_performed",
    "catch_landing_executed",
    "cleanup_executed",
    "exception_object_lifecycle_enabled",
    "cpuid_executed",
    "xgetbv_executed",
]


class EvidenceError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise EvidenceError(message)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise EvidenceError(f"cannot read valid JSON {path.relative_to(ROOT)}: {exc}") from exc
    require(isinstance(value, dict), f"{path.name} root must be a JSON object")
    return value


def validate_schema(document: dict[str, Any], schema_path: Path, label: str) -> None:
    schema = load_json(schema_path)
    Draft202012Validator.check_schema(schema)
    errors = sorted(
        Draft202012Validator(schema).iter_errors(document),
        key=lambda error: (list(map(str, error.absolute_path)), error.message),
    )
    if errors:
        rendered = "; ".join(
            f"{label}{''.join(f'[{part}]' for part in error.absolute_path)}: {error.message}"
            for error in errors[:12]
        )
        raise EvidenceError(f"{label} schema validation failed: {rendered}")


def main() -> int:
    for path in (DLL, SIDECAR, REPORT, SIDECAR_SCHEMA, REPORT_SCHEMA):
        require(path.is_file(), f"required B.4 artifact missing: {path.relative_to(ROOT)}")

    sidecar = load_json(SIDECAR)
    report = load_json(REPORT)
    validate_schema(sidecar, SIDECAR_SCHEMA, "sidecar")
    validate_schema(report, REPORT_SCHEMA, "qualification")

    pe_hash = sha256(DLL)
    sidecar_hash = sha256(SIDECAR)
    require(re.fullmatch(r"[a-f0-9]{40}", report["source_head_sha"]) is not None,
            "qualification source_head_sha is not a lowercase 40-hex commit")
    require(sidecar["source_commit"] == report["source_head_sha"],
            "sidecar source_commit differs from qualification source_head_sha")
    require(sidecar["workflow_commit"] == report["source_head_sha"],
            "sidecar workflow_commit differs from qualification source_head_sha")
    require(report["predecessor_b3_source_sha"] == report["source_head_sha"],
            "B.3 predecessor evidence is not bound to this exact source head")
    require(sidecar["final_pe_sha256"] == pe_hash == report["generated_pe_sha256"],
            "final DLL SHA-256 differs from sidecar or qualification report")
    require(report["staging_sidecar_sha256"] == sidecar_hash,
            "qualification report does not bind the exact staging sidecar SHA-256")
    require(report["generated_pe_bytes"] == DLL.stat().st_size,
            "qualification PE byte count differs from final DLL size")

    # The PE must still be the exact AMD64 PE32+ image expected by this profile.
    raw = DLL.read_bytes()
    require(len(raw) >= 0x100 and raw[:2] == b"MZ", "final DLL is not a bounded MZ image")
    pe_offset = int.from_bytes(raw[0x3C:0x40], "little")
    require(0 <= pe_offset <= len(raw) - 24, "e_lfanew escapes final DLL bounds")
    require(raw[pe_offset:pe_offset + 4] == b"PE\0\0", "final DLL lacks PE signature")
    require(int.from_bytes(raw[pe_offset + 4:pe_offset + 6], "little") == 0x8664,
            "final DLL machine is not AMD64")
    optional_size = int.from_bytes(raw[pe_offset + 20:pe_offset + 22], "little")
    require(optional_size >= 2 and raw[pe_offset + 24:pe_offset + 26] == b"\x0b\x02",
            "final DLL optional header is not PE32+")

    require(sidecar["callsite_rva"] == report["staging_callsite_rva"],
            "callsite RVA differs between sidecar and qualification")
    require(sidecar["callsite_bytes_hex"] == report["staging_callsite_bytes_hex"],
            "raw FF 15 call bytes differ between sidecar and qualification")
    require(sidecar["iat_rva"] == report["staging_iat_rva"],
            "RtlUnwindEx IAT RVA differs between sidecar and qualification")
    require(sidecar["owner_symbol"] == report["staging_owner_symbol"] == "SharnouSehCallbackHelper",
            "callsite owner identity differs between evidence documents")
    require(sidecar["quarantine_start_offset"] == report["staging_quarantine_start_offset"],
            "quarantine start differs between evidence documents")
    require(sidecar["quarantine_end_offset"] == report["staging_quarantine_end_offset"],
            "quarantine end differs between evidence documents")
    require(sidecar["quarantine_resume_offset"] == report["staging_quarantine_resume_offset"],
            "quarantine resume differs between evidence documents")
    require(sidecar["argument_sources"][1]["target_rva"] == report["staging_target_ip_rva"],
            "RDX TargetIp differs between sidecar and qualification")

    s_args = sidecar["argument_sources"]
    r_args = report["argument_sources"]
    require([item["position"] for item in s_args] == list(range(1, 7)),
            "sidecar argument positions are not exactly 1..6")
    require([item["location"] for item in s_args] == EXPECTED_LOCATIONS,
            "sidecar argument locations are not exact Win64 ABI locations")
    require([item["source"] for item in s_args] == EXPECTED_SIDECAR_SOURCES,
            "sidecar argument provenance/order is invalid")
    require([item["position"] for item in r_args] == list(range(1, 7)),
            "qualification argument positions are not exactly 1..6")
    require([item["location"] for item in r_args] == EXPECTED_LOCATIONS,
            "qualification argument locations are not exact Win64 ABI locations")
    require([item["source"] for item in r_args] == EXPECTED_REPORT_SOURCES,
            "qualification argument provenance/order is invalid")

    require(sidecar["callsite_stack_allocation_bytes"] == 48
            and sidecar["caller_shadow_space_bytes"] == 32
            and sidecar["stack_argument_bytes"] == 16
            and sidecar["stack_argument_offsets"] == [32, 40]
            and sidecar["call_area_restored"] is True,
            "sidecar does not prove exact 48-byte call area and stack argument placement")
    require(sidecar["helper_body_rsp_mod16"] == 0
            and sidecar["pre_call_rsp_mod16"] == 0
            and report["helper_body_rsp_mod16"] == 0
            and report["pre_call_rsp_mod16"] == 0,
            "body or pre-CALL RSP is not 16-byte aligned")
    require(sidecar["landing_owner_symbol"] == "PersonalityHandlerOwner"
            and isinstance(sidecar["landing_owner_function_id"], str)
            and sidecar["landing_offset"] >= 0,
            "TargetIp landing owner identity/offset is incomplete")
    require(sidecar["exception_record_frame_slot"] == 0x80
            and sidecar["establisher_frame_frame_slot"] == 0x90
            and sidecar["context_record_frame_slot"] == 0xA0,
            "helper frame-slot identities differ from the B.4 fixed frame contract")
    for key in ("exception_record_frame_disp", "establisher_frame_frame_disp", "context_record_frame_disp"):
        require(isinstance(sidecar[key], int), f"sidecar {key} is not an integer displacement")

    require(report["test_count"] == report["passed"] == len(report["assertions"]),
            "qualification assertion count, passed count and assertion array length disagree")
    require(report["failed"] == 0 and all(item["result"] == "PASS" for item in report["assertions"]),
            "qualification report contains failed or non-PASS assertions")
    for flag in SAFETY_FLAGS:
        require(sidecar[flag] is False, f"staging sidecar crossed safety boundary: {flag}")
        require(report[flag] is False, f"qualification report crossed safety boundary: {flag}")

    print("B.4 evidence validation: PASS")
    print(f"source={report['source_head_sha']}")
    print(f"pe_sha256={pe_hash}")
    print(f"sidecar_sha256={sidecar_hash}")
    print(f"assertions={report['passed']}/{report['test_count']}; safety_flags=all_false")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except EvidenceError as exc:
        print(f"B.4 evidence validation: FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
