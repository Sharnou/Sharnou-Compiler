#!/usr/bin/env python3
"""Validate NC.3B.4C.3.0 exact-head Windows SDK/import admission evidence."""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
from pathlib import Path
from typing import Any

import jsonschema

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C3"
EVIDENCE = BUILD / "c3-api-import-admission-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C3ApiImportAdmission-Evidence-v1.schema.json"
DLL = BUILD / "CatchTransferImportOwner.dll"
RAISE_REPORT = Path(str(DLL) + ".native-seh-raiseexception-callsite.json")
UNWIND_REPORT = Path(str(DLL) + ".native-seh-rtlunwindex-callsite.json")
EXPECTED_PARENT = "2035d416bc5997175ad9a6f126fd1832d0db5dd9"
EXPECTED_IMPORTS = ["RaiseException", "RtlUnwindEx"]


def fail(message: str) -> None:
    raise SystemExit(f"C3.0 evidence validation failed: {message}")


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def hex_value(value: Any, label: str) -> int:
    if not isinstance(value, str) or len(value) != 18 or not value.startswith("0x"):
        fail(f"{label} is not a fixed-width 64-bit hexadecimal value")
    try:
        result = int(value, 16)
    except ValueError:
        fail(f"{label} is not valid hexadecimal")
    if result <= 0 or result > 0xFFFFFFFFFFFFFFFF:
        fail(f"{label} is outside the 64-bit address range")
    return result


def load_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        fail(f"required evidence file is missing: {path.relative_to(ROOT)}")
    try:
        result = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot read JSON {path.name}: {exc}")
    if not isinstance(result, dict):
        fail(f"{path.name} root must be a JSON object")
    return result


def main() -> int:
    report = load_json(EVIDENCE)
    schema = load_json(SCHEMA)
    try:
        jsonschema.Draft202012Validator.check_schema(schema)
        jsonschema.Draft202012Validator(schema).validate(report)
    except jsonschema.ValidationError as exc:
        fail(f"closed schema violation at {list(exc.absolute_path)}: {exc.message}")
    except jsonschema.SchemaError as exc:
        fail(f"invalid evidence schema: {exc.message}")

    expected_head = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "")
    try:
        actual_head = subprocess.run(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"],
            check=True, capture_output=True, text=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        fail(f"cannot establish checked-out source SHA: {exc}")
    if not expected_head or expected_head != actual_head:
        fail("workflow candidate SHA does not match the checked-out exact head")
    if report["source_commit"] != actual_head or report["workflow_commit"] != actual_head:
        fail("evidence source/workflow SHA is not bound to the exact head")
    if report["qualified_parent_c2c"] != EXPECTED_PARENT:
        fail("C3.0 is not based on the exact C2C-qualified parent")
    if report["total"] != report["passed"] + report["failed"] or report["passed"] != report["total"]:
        fail("assertion accounting is inconsistent")

    for path, expected_hash, label in (
        (DLL, report["final_pe_sha256"], "final DLL"),
        (RAISE_REPORT, report["raise_callsite_report_sha256"], "RaiseException callsite report"),
        (UNWIND_REPORT, report["rtlunwindex_callsite_report_sha256"], "RtlUnwindEx callsite report"),
    ):
        if sha256(path) != expected_hash:
            fail(f"{label} SHA-256 does not match the C3.0 evidence record")

    raise_callsite = load_json(RAISE_REPORT)
    unwind_callsite = load_json(UNWIND_REPORT)
    for name, sidecar in (("RaiseException", raise_callsite), ("RtlUnwindEx", unwind_callsite)):
        if sidecar.get("source_commit") != actual_head or sidecar.get("workflow_commit") != actual_head:
            fail(f"{name} sidecar is not bound to the exact source/workflow SHA")
        if sidecar.get("final_pe_sha256") != report["final_pe_sha256"]:
            fail(f"{name} sidecar is not bound to the final PE SHA")
        if sidecar.get("api_invocation_enabled", False) or sidecar.get("api_executed", False):
            fail(f"{name} sidecar unexpectedly permits or claims API execution")

    if raise_callsite.get("imported_symbol") != "RaiseException":
        fail("C2 transport import is not the expected RaiseException symbol")
    if raise_callsite.get("iat_rva") != int(report["raiseexception_iat_rva"], 16):
        fail("RaiseException compiler sidecar IAT RVA differs from raw PE evidence")
    if unwind_callsite.get("imported_dll") != "KERNEL32.dll" or unwind_callsite.get("imported_symbol") != "RtlUnwindEx":
        fail("C3 compiler sidecar does not identify KERNEL32.dll!RtlUnwindEx")
    if unwind_callsite.get("iat_rva") != int(report["rtlunwindex_iat_rva"], 16):
        fail("RtlUnwindEx compiler sidecar IAT RVA differs from raw PE evidence")
    if unwind_callsite.get("argument_count") != 6 or unwind_callsite.get("calling_convention") != "Windows-x64":
        fail("RtlUnwindEx callsite ABI metadata is incomplete")
    if unwind_callsite.get("call_instruction") != "FF 15 disp32 ; call qword ptr [rip+disp32]":
        fail("RtlUnwindEx callsite is not the expected indirect IAT call instruction")
    if unwind_callsite.get("imported_symbols") != EXPECTED_IMPORTS:
        fail("RtlUnwindEx sidecar import list is not the exact two-symbol profile")

    module_base = hex_value(report["loaded_module_base_hex"], "loaded module base")
    raise_iat_rva = int(report["raiseexception_iat_rva"], 16)
    unwind_iat_rva = int(report["rtlunwindex_iat_rva"], 16)
    raise_slot = module_base + raise_iat_rva
    unwind_slot = module_base + unwind_iat_rva
    raise_target = hex_value(report["raiseexception_iat_target_hex"], "loaded RaiseException IAT target")
    unwind_target = hex_value(report["rtlunwindex_iat_target_hex"], "loaded RtlUnwindEx IAT target")
    raise_export = hex_value(report["kernel32_raiseexception_export_hex"], "Kernel32 RaiseException export")
    unwind_export = hex_value(report["kernel32_rtlunwindex_export_hex"], "Kernel32 RtlUnwindEx export")
    if raise_slot > 0xFFFFFFFFFFFFFFFF or unwind_slot > 0xFFFFFFFFFFFFFFFF:
        fail("loaded IAT slot address overflows 64 bits")
    if raise_target != raise_export or unwind_target != unwind_export:
        fail("live loader-resolved IAT entries do not match their Kernel32 exports")
    if not report["live_iat_resolution_verified"] or not report["raw_import_layout_verified"]:
        fail("raw PE or live IAT verification was not recorded")

    print(
        "PASS: C3.0 SDK declaration, exact two-symbol raw PE import layout, "
        "compiler-owned FF 15 callsite, C2B.1/default-profile preservation, "
        "and live Kernel32 IAT resolution"
    )
    print(
        f"C3.0 assertions: {report['passed']} PASS / {report['failed']} FAIL; "
        f"head={actual_head}; PE SHA-256={report['final_pe_sha256']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
