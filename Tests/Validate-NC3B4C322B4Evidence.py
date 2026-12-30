#!/usr/bin/env python3
"""Closed-schema and cross-artifact validation for NC.3B.4C.3.2.2-B.4."""
from __future__ import annotations

import json
import sys
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
SCHEMAS = ROOT / "Schemas" / "NC3B"
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
SIDECAR_SCHEMA = SCHEMAS / "NC3B4C322B4-RtlUnwindEx-Staging-Evidence-v1.schema.json"
QUAL_SCHEMA = SCHEMAS / "NC3B4C322B4-RtlUnwindEx-Qualification-v1.schema.json"
DLL = BUILD / "SharnouSehRtlUnwindExStaging.dll"
SIDECAR = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
REPORT = BUILD / "b4-rtlunwindex-staging-evidence.json"


def read_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def validate_instance(schema_path: Path, instance_path: Path) -> dict:
    schema = read_json(schema_path)
    Draft202012Validator.check_schema(schema)
    instance = read_json(instance_path)
    errors = sorted(
        Draft202012Validator(schema).iter_errors(instance),
        key=lambda error: (list(error.absolute_path), error.message),
    )
    if errors:
        detail = "; ".join(
            f"{list(error.absolute_path)}: {error.message}" for error in errors[:12]
        )
        raise ValueError(f"{instance_path.name} failed {schema_path.name}: {detail}")
    print(f"PASS: {schema_path.name} validates {instance_path.name}")
    return instance


def main() -> int:
    for required in (DLL, SIDECAR, REPORT):
        if not required.is_file():
            raise FileNotFoundError(required)

    sidecar = validate_instance(SIDECAR_SCHEMA, SIDECAR)
    report = validate_instance(QUAL_SCHEMA, REPORT)

    if report["test_count"] != report["passed"] or report["failed"] != 0:
        raise ValueError("B.4 report contains failed or incomplete assertions.")
    if any(item["result"] != "PASS" for item in report["assertions"]):
        raise ValueError("B.4 assertion vector contains a non-PASS entry.")

    pe_sha = report["generated_pe_sha256"]
    if pe_sha != sidecar["final_pe_sha256"]:
        raise ValueError("B.4 sidecar and qualification report final-PE hashes differ.")
    if pe_sha != __import__("hashlib").sha256(DLL.read_bytes()).hexdigest():
        raise ValueError("B.4 generated DLL bytes do not match the evidence SHA-256.")
    if report["staging_sidecar_sha256"] != __import__("hashlib").sha256(SIDECAR.read_bytes()).hexdigest():
        raise ValueError("B.4 staging sidecar bytes do not match the qualification report hash.")
    if report["source_head_sha"] != sidecar["source_commit"] or report["predecessor_b3_source_sha"] != report["source_head_sha"]:
        raise ValueError("B.4/B.3 source provenance is not bound to one exact source SHA.")
    if report["staging_callsite_rva"] != sidecar["callsite_rva"]:
        raise ValueError("B.4 callsite RVA differs between sidecar and qualification report.")
    if report["staging_callsite_bytes_hex"] != sidecar["callsite_bytes_hex"]:
        raise ValueError("B.4 raw callsite bytes differ between sidecar and qualification report.")
    if report["staging_iat_rva"] != sidecar["iat_rva"]:
        raise ValueError("B.4 RtlUnwindEx IAT RVA differs between sidecar and qualification report.")
    if report["staging_target_ip_rva"] != sidecar["argument_sources"][1]["target_rva"]:
        raise ValueError("B.4 TargetIp differs between sidecar and qualification report.")
    if report["staging_quarantine_start_offset"] != sidecar["quarantine_start_offset"] or report["staging_quarantine_end_offset"] != sidecar["quarantine_end_offset"] or report["staging_quarantine_resume_offset"] != sidecar["quarantine_resume_offset"]:
        raise ValueError("B.4 quarantine boundaries differ between sidecar and qualification report.")

    expected_locations = ["RCX", "RDX", "R8", "R9", "[RSP+0x20]", "[RSP+0x28]"]
    sidecar_locations = [item["location"] for item in sidecar["argument_sources"]]
    report_locations = [item["location"] for item in report["argument_sources"]]
    if sidecar_locations != expected_locations or report_locations != expected_locations:
        raise ValueError("B.4 six argument locations are not in the required Win64 order.")
    if sidecar["argument_count"] != 6 or report["argument_count"] != 6:
        raise ValueError("B.4 argument count is not exactly six.")
    if sidecar["callsite_stack_allocation_bytes"] != 48 or sidecar["caller_shadow_space_bytes"] != 32 or sidecar["stack_argument_bytes"] != 16:
        raise ValueError("B.4 call-area layout is not exactly 48 = 32 + 16 bytes.")
    if sidecar["pre_call_rsp_mod16"] != 0 or sidecar["helper_body_rsp_mod16"] != 0:
        raise ValueError("B.4 helper body/pre-CALL stack alignment is not 16-byte aligned.")
    if sidecar["api_invocation_enabled"] or sidecar["api_executed"] or report["api_invocation_enabled"] or report["api_executed"] or report["rtl_unwind_ex_invocation_enabled"] or report["rtl_unwind_ex_executed"]:
        raise ValueError("B.4 improperly enables or records RtlUnwindEx invocation/execution.")
    if not report["quarantine_proven"] or not report["runtime_probe_did_not_invoke_rtlunwindex"]:
        raise ValueError("B.4 static quarantine or normal-path runtime proof is missing.")
    if report["runtime_correct_order_return"] != 1 or report["runtime_swapped_pointer_return"] != 0:
        raise ValueError("B.4 normal-path runtime probe regressed the B.3 callback/helper pointer ABI.")

    print("NC.3B.4C.3.2.2-B.4 schema, provenance, PE hashes, six-argument ABI, 48-byte stack, and disabled-call quarantine: PASS")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
