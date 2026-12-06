#!/usr/bin/env python3
"""Independent second-stage validation of the B.6 verifier evidence.

This validator intentionally does not import the B.6 raw-PE parser/decoder.
It validates the closed evidence schema, verifies all provenance/hash links,
and independently checks the high-level invariants claimed by that report.
"""
from __future__ import annotations
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
REPORT = BUILD / "b6-independent-raw-pe-evidence.json"
VALIDATION = BUILD / "b6-independent-evidence-validation.json"
DLL = BUILD / "SharnouSehRtlUnwindExStaging.dll"
LEDGER = Path(str(DLL) + ".nc3b3a.json")
LINKMAP = Path(str(DLL) + ".unwind-linkmap.json")
MANIFEST = Path(str(DLL) + ".unwindinfo.json")
B4_SIDECAR = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
B5_REPORT = BUILD / "b5-unwind-ownership-evidence.json"
B5_STATIC = BUILD / "b5-unwind-ownership-static-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C322B6-RawPE-Verification-v1.schema.json"
SCHEMA_FILES = {
    "b4_staging": ROOT / "Schemas" / "NC3B" / "NC3B4C322B4-RtlUnwindEx-Staging-Evidence-v1.schema.json",
    "b4_qualification": ROOT / "Schemas" / "NC3B" / "NC3B4C322B4-RtlUnwindEx-Qualification-v1.schema.json",
    "b5_qualification": ROOT / "Schemas" / "NC3B" / "NC3B4C322B5-UnwindOwnership-Qualification-v1.schema.json",
    "b6_verification": SCHEMA,
}
ACCEPTED_B5_SHA = "0883ac18dc27f0c337446ed82a791ad813b4ace6"
SAFETY_FLAGS = (
    "windows_handler_callback_invoked", "windows_native_dispatch_enabled",
    "borrowed_context_modified", "b4_rtlunwindex_invocation_enabled",
    "b4_rtlunwindex_executed", "api_invocation_enabled", "api_executed",
    "rtl_unwind_ex_invocation_enabled", "rtl_unwind_ex_executed",
    "dispatcher_invocation_enabled", "context_modified", "control_transfer_performed",
    "catch_landing_executed", "cleanup_executed", "exception_object_lifecycle_enabled",
    "cpuid_executed", "xgetbv_executed",
)


def fail(message: str) -> None:
    raise ValueError(message)


def require(condition: bool, message: str) -> None:
    if not condition:
        fail(message)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot read {path.name}: {exc}") from exc
    require(isinstance(value, dict), f"{path.name} root must be an object")
    return value


def main() -> None:
    for path in (REPORT, DLL, LEDGER, LINKMAP, MANIFEST, B4_SIDECAR, B5_REPORT, B5_STATIC, SCHEMA):
        require(path.is_file(), f"required evidence input missing: {path}")
    for path in SCHEMA_FILES.values():
        require(path.is_file(), f"input schema missing: {path}")

    report = read_json(REPORT)
    schema = read_json(SCHEMA)
    try:
        from jsonschema import Draft202012Validator
    except ImportError as exc:
        raise ValueError("pinned jsonschema package is required for the independent evidence validator") from exc
    Draft202012Validator.check_schema(schema)
    errors = sorted(Draft202012Validator(schema).iter_errors(report), key=lambda e: list(e.absolute_path))
    require(not errors, "B.6 evidence JSON Schema rejected report: " + "; ".join(
        f"/{'/'.join(map(str, e.absolute_path))}: {e.message}" for e in errors[:8]))

    head = subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip().lower()
    expected = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "").lower()
    require(report["source_commit"] == head, "B.6 report source SHA differs from checked-out HEAD")
    require(not expected or head == expected, "checkout differs from SHARNOU_EXACT_HEAD_SHA")
    require(report["accepted_b5_commit"] == ACCEPTED_B5_SHA, "B.6 accepted B.5 pin mismatch")
    if os.environ.get("SHARNOU_ENFORCE_B5_ANCESTRY") == "1":
        ancestry = subprocess.run(["git", "-C", str(ROOT), "merge-base", "--is-ancestor", ACCEPTED_B5_SHA, head], check=False)
        require(ancestry.returncode == 0, "accepted B.5 exact head is not an ancestor of B.6 source")

    raw = DLL.read_bytes()
    b5 = read_json(B5_REPORT)
    static = read_json(B5_STATIC)
    b4 = read_json(B4_SIDECAR)
    link = read_json(LINKMAP)
    ledger = read_json(LEDGER)
    manifest = read_json(MANIFEST)

    require(report["final_pe_sha256"] == sha(raw) and report["final_pe_bytes"] == len(raw),
            "raw PE hash/size differs from B.6 report")
    require(report["verifier_source_sha256"] == sha((ROOT / "Tests" / "NC3B4C322B6IndependentRawPEVerifier.py").read_bytes()),
            "verifier source SHA mismatch")
    expected_hashes = {
        "ledger_sha256": sha(LEDGER.read_bytes()),
        "link_map_sha256": sha(LINKMAP.read_bytes()),
        "unwind_manifest_sha256": sha(MANIFEST.read_bytes()),
        "b4_staging_sidecar_sha256": sha(B4_SIDECAR.read_bytes()),
        "b5_qualification_evidence_sha256": sha(B5_REPORT.read_bytes()),
        "b5_static_evidence_sha256": sha(B5_STATIC.read_bytes()),
    }
    for key, value in expected_hashes.items():
        require(report[key] == value, f"B.6 evidence input hash mismatch: {key}")

    schema_hashes = {key: sha(path.read_bytes()) for key, path in SCHEMA_FILES.items()}
    require(report["input_schema_hashes"] == schema_hashes, "one or more input schema hashes are stale")
    require(b5.get("source_commit") == ACCEPTED_B5_SHA, "B.5 predecessor report is not from the accepted B.5 source SHA")
    require(b5.get("disposition") == "PASS_B5_CALLBACK_HELPER_UNWIND_OWNERSHIP" and b5.get("failed") == 0,
            "B.5 predecessor evidence is not accepted")
    require(static.get("source_commit") == ACCEPTED_B5_SHA and static.get("failed") == 0,
            "B.5 independent static evidence is stale or failed")
    require(b5.get("generated_pe_sha256") == report["final_pe_sha256"] == static.get("final_pe_sha256"),
            "B.5 and B.6 PE identity cross-binding failed")
    require(b5.get("ledger_sha256") == expected_hashes["ledger_sha256"] and
            b5.get("link_map_sha256") == expected_hashes["link_map_sha256"] and
            b5.get("encoder_manifest_sha256") == expected_hashes["unwind_manifest_sha256"] and
            b5.get("b4_staging_sidecar_sha256") == expected_hashes["b4_staging_sidecar_sha256"],
            "B.5 sidecar cross-hash binding failed")
    require(link.get("source_commit") == ledger.get("source_commit") == manifest.get("source_commit") == b4.get("source_commit") == ACCEPTED_B5_SHA,
            "source provenance differs across PE metadata sidecars")
    require(b4.get("final_pe_sha256") == report["final_pe_sha256"], "B.4 sidecar final PE binding mismatch")

    for flag in SAFETY_FLAGS:
        require(report.get(flag) is False, f"unsafe or missing safety flag: {flag}")
    require(report["runner_os"] == "Windows" and report["runner_arch"] == "AMD64",
            "qualification runner must be Windows AMD64")
    require(report["workflow_event"] in ("push", "pull_request"), "unexpected qualification event")

    positive = report["positive"]
    require(positive["pe_identity"]["machine"] == "AMD64" and
            positive["pe_identity"]["optional_header_magic"] == "PE32+", "raw PE identity is not AMD64 PE32+")
    require(positive["runtime_function_count"] == len(positive["runtime_functions"]) == 7,
            "runtime-function count disagrees with raw table")
    symbols = {record["symbol"] for record in positive["unwind_records"]}
    require("SharnouSehCallbackHelper" in symbols and "SharnouSehPersonalityNonleaf" in symbols,
            "callback/helper unwind records are missing")
    require("SharnouSehPersonality" not in symbols, "C1 personality leaf unexpectedly gained .pdata")
    q = positive["quarantine"]
    require(q["owner"] == "SharnouSehCallbackHelper" and q["callsite_reachable"] is False,
            "B.4 helper callsite quarantine is not proven")
    require(q["no_direct_or_rip_inbound_edges"] is True and q["no_entry_export_or_relocation_alias"] is True,
            "B.4 quarantine alias analysis did not close")
    calls = positive["indirect_import_calls"]
    observed = {(x["owner"], x["import"], x["site_rva"]) for x in calls}
    require(("PersonalityHandlerOwner", "RaiseException", 0x10D7) in observed and
            ("PersonalityHandlerOwner", "RtlUnwindEx", 0x1103) in observed and
            ("SharnouSehCallbackHelper", "RtlUnwindEx", q["callsite_rva"]) in observed,
            "indirect import callsite inventory is incomplete; quarantine is scoped only to helper B.4 callsite")
    require(positive["stack_contracts"]["helper"]["outgoing_area_bytes"] == 48 and
            positive["b4_arguments"]["call_area_bytes"] == 48 and
            positive["b4_arguments"]["rsp_20_source"] == "original ContextRecord" and
            positive["b4_arguments"]["rsp_28_value"] == 0,
            "B.4 six-argument stack contract mismatch")

    mutations = report["mutations"]
    names = [item["name"] for item in mutations]
    require(report["mutation_count"] == len(mutations) >= 50, "adversarial mutation corpus is incomplete")
    require(len(names) == len(set(names)), "duplicate mutation test names")
    for item in mutations:
        require(item["result"] == "REJECTED" and item["reason_code"].startswith("B6_"),
                f"mutation is not a stable expected rejection: {item.get('name')}")
        require(len(item["input_sha256"]) == 64 and all(c in "0123456789abcdef" for c in item["input_sha256"]),
                f"mutation has invalid input digest: {item['name']}")

    result = {
        "schema_id": "SHARNOU.NC3B.NC3B4C322B6.INDEPENDENT_EVIDENCE_VALIDATION",
        "schema_version": "1.0.0",
        "milestone": "NC.3B.4C.3.2.2-B.6",
        "source_commit": head,
        "accepted_b5_commit": ACCEPTED_B5_SHA,
        "b6_report_sha256": sha(REPORT.read_bytes()),
        "b6_schema_sha256": sha(SCHEMA.read_bytes()),
        "final_pe_sha256": sha(raw),
        "verified_input_hashes": expected_hashes,
        "input_schema_hashes": schema_hashes,
        "mutation_count": len(mutations),
        "runtime_function_count": len(positive["runtime_functions"]),
        "helper_quarantined_callsite_rva": q["callsite_rva"],
        "all_safety_flags_false": True,
        "result": "PASS_B6_INDEPENDENT_EVIDENCE_SECOND_VALIDATOR",
    }
    VALIDATION.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, indent=2))
    print("B.6 independent evidence second validator: PASS")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        print(f"B.6 independent evidence second validator: FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
