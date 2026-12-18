#!/usr/bin/env python3
"""Independent aggregate acceptance gate for TRI-0.2C C.4/C.5/C.6 evidence."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

from VerifyTri02cComRuntimeProbe import VerificationError  # type: ignore


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerificationError(message)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError(f"Invalid JSON evidence: {path}") from exc
    require(isinstance(value, dict), f"JSON evidence root must be an object: {path}")
    return value


def check_c3(report: dict[str, Any], label: str) -> None:
    require(int(report.get("callsite_count", -1)) == 43,
            f"{label}: C.3 did not independently verify all 43 callsites")
    require(int(report.get("unique_contract_count", -1)) == 26,
            f"{label}: C.3 did not independently verify all 26 method contracts")
    require(int(report.get("adversarial_mutation_count", -1)) == 23 and
            int(report.get("adversarial_mutations_rejected", -1)) == 23 and
            int(report.get("pe_only_mutations_rejected", -1)) == 16 and
            int(report.get("sidecar_only_mutations_rejected", -1)) == 7,
            f"{label}: C.3 adversarial corpus is not 23/23")
    require(report.get("mutation_test_result") == "PASS",
            f"{label}: C.3 mutation result was not PASS")


def check_c4(report: dict[str, Any], expected_commit: str, label: str) -> None:
    require(report.get("result") == "PASS_TRI_0_2C_C4_C5_INDEPENDENT_RUNTIME_AUDIT",
            f"{label}: C.4/C.5 report is not PASS")
    require(report.get("candidate_commit") == expected_commit,
            f"{label}: report candidate SHA mismatch")
    require(report.get("c4_pe_verified") is True and
            report.get("c5_runtime_trace_verified") is True and
            report.get("runtime_probe_executed") is True,
            f"{label}: runtime execution or independent verification is missing")
    build = report.get("c4_build_audit", {})
    runtime = report.get("c5_runtime_trace_audit", {})
    require(int(build.get("runtime_object_count", -1)) == 9 and
            int(build.get("runtime_vtable_count", -1)) == 9 and
            int(build.get("runtime_target_leaf_count", -1)) == 50,
            f"{label}: deterministic COM runtime topology is incomplete")
    require(int(build.get("runtime_vtable_rip_relative_materializers", -1)) == 50,
            f"{label}: runtime vtables do not have 50 verified RIP-relative target materializers")
    require(int(runtime.get("captured_call_count", 0)) >= 43,
            f"{label}: runtime call trace does not include all C.2 callsites")
    require(runtime.get("comout_failure_cells", 0) >= 4,
            f"{label}: ComOut failure-path null-cell audit incomplete")
    require(runtime.get("map_unmap_pairs") == 1 and
            runtime.get("pipeline_retention_contracts_verified") == 7,
            f"{label}: Map/Unmap or pipeline retention audit incomplete")
    require(report.get("handwritten_native_helpers") == 0 and
            report.get("external_linkers") == 0 and
            report.get("unrelocated_static_code_pointers") == 0,
            f"{label}: build violated compiler-only / relocation-safe design")


def verify_sums(root: Path, path: Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line_no, line in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        match = re.fullmatch(r"([0-9a-f]{64})  ([A-Za-z0-9._-]+)", line)
        require(match is not None, f"SHA256SUMS line {line_no} is malformed")
        sha, name = match.groups()
        require(name not in entries, f"SHA256SUMS contains duplicate member: {name}")
        file = root / name
        require(file.is_file(), f"Package member is missing: {name}")
        require(digest(file) == sha, f"Package member hash mismatch: {name}")
        entries[name] = sha
    require(entries, "SHA256SUMS is empty")
    return entries


def verify(args: argparse.Namespace) -> dict[str, Any]:
    package_path = Path(args.package_info)
    package_root = package_path.parent
    package = read_json(package_path)
    c2 = read_json(Path(args.c2_report))
    c3 = read_json(Path(args.c3_report))
    c3_replay = read_json(Path(args.c3_replay_report))
    c4_exact = read_json(Path(args.c4_exact_report))
    c4_replay = read_json(Path(args.c4_replay_report))

    expected = args.expected_commit.lower()
    require(re.fullmatch(r"[0-9a-f]{40}", expected) is not None,
            "C.6 expected commit must be a full lowercase SHA")
    require(package.get("schema") == "sharnou.tri-0-2c-c4-evidence-package.v1",
            "C.6 package schema mismatch")
    require(package.get("candidate_commit") == expected,
            "C.6 package is not bound to exact candidate head")
    require(package.get("c2_accepted_commit") == "0f46c9be677c8f3c6d4e5326d685e0f818b92871",
            "C.6 package lost the accepted C.2 source identity")
    require(package.get("c3_accepted_commit") == "7c57951b827b780a86eb07691c33cd97acd4eb36",
            "C.6 package lost the accepted C.3 source identity")
    sums = verify_sums(package_root, Path(args.sha256sums))

    require(c2.get("result") == "PASS_TRI_0_2C_C2_BOUNDED_WIN64_COM_VTABLE_LOWERING",
            "C.6 C.2 regression report is not PASS")
    require(int(c2.get("emitted_call_count", -1)) == 43 and
            int(c2.get("unique_contract_count", -1)) == 26 and
            c2.get("native_runtime_executed") is False,
            "C.6 C.2 regression did not preserve the 43/26 source/PE contract")
    check_c3(c3, "C.6 exact-head C.3 replay")
    check_c3(c3_replay, "C.6 clean-download C.3 replay")
    check_c4(c4_exact, expected, "C.6 exact-head runtime audit")
    check_c4(c4_replay, expected, "C.6 clean-download runtime audit")

    files = {
        "c4-com-runtime-probe.exe": "pe_sha256",
        "c4-com-runtime-probe.exe.tri02c-com-callsites.json": "c2_sidecar_sha256",
        "c4-com-runtime-probe.exe.tri02c-com-runtime-probe.json": "c4_sidecar_sha256",
        "c4-runtime-trace.bin": "exact_trace_sha256",
        "exact-source.zip": "source_archive_sha256",
    }
    for name, key in files.items():
        require(name in sums, f"C.6 SHA256SUMS omits {name}")
        require(package.get("artifacts", {}).get(key) == sums[name],
                f"C.6 package info does not bind {name}")
    require(package.get("c2_report_sha256") == digest(Path(args.c2_report)),
            "C.6 C.2 report digest mismatch")
    require(package.get("c3_report_sha256") == digest(Path(args.c3_report)),
            "C.6 exact-head C.3 report digest mismatch")
    require(package.get("c4_report_sha256") == digest(Path(args.c4_exact_report)),
            "C.6 exact-head C.4/C.5 report digest mismatch")

    require(c4_exact.get("pe_sha256") == c4_replay.get("pe_sha256"),
            "C.6 exact-head and clean-download replay did not use byte-identical PE images")
    require(c4_exact.get("c2_sidecar_sha256") == c4_replay.get("c2_sidecar_sha256") and
            c4_exact.get("c4_sidecar_sha256") == c4_replay.get("c4_sidecar_sha256"),
            "C.6 clean-download sidecars do not match exact-head package")
    require(c4_exact.get("trace_sha256") == package["artifacts"]["exact_trace_sha256"],
            "C.6 exact-head trace is not the package-bound trace")

    return {
        "schema": "sharnou.compiler.tri-0-2c-c6-runtime-closure.v1",
        "result": "PASS_TRI_0_2C_C6_FULL_COM_RUNTIME_CLOSURE",
        "candidate_commit": expected,
        "accepted_c2_commit": package["c2_accepted_commit"],
        "accepted_c3_commit": package["c3_accepted_commit"],
        "c2_accepted_contract_count": 26,
        "c2_emitted_callsite_count": 43,
        "c3_adversarial_mutations_rejected": 23,
        "c3_pe_only_mutations_rejected": 16,
        "c3_sidecar_only_mutations_rejected": 7,
        "c4_runtime_object_count": 9,
        "c4_runtime_vtable_count": 9,
        "c4_generated_target_leaf_count": 50,
        "c4_exact_head_runtime_verified": True,
        "c5_exact_head_runtime_trace_verified": True,
        "c5_clean_download_runtime_verified": True,
        "exact_head_captured_call_count": c4_exact["c5_runtime_trace_audit"]["captured_call_count"],
        "clean_download_captured_call_count": c4_replay["c5_runtime_trace_audit"]["captured_call_count"],
        "exact_head_trace_sha256": c4_exact["trace_sha256"],
        "clean_download_trace_sha256": c4_replay["trace_sha256"],
        "same_pe_sha256_across_jobs": c4_exact["pe_sha256"],
        "sha256sums_member_count": len(sums),
        "handwritten_native_helpers": 0,
        "external_linkers": 0,
        "unrelocated_static_code_pointers": 0,
        "disposition": "READY_FOR_INDEPENDENT_REVIEW_NOT_SELF_ACCEPTED",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package-info", required=True)
    parser.add_argument("--sha256sums", required=True)
    parser.add_argument("--c2-report", required=True)
    parser.add_argument("--c3-report", required=True)
    parser.add_argument("--c3-replay-report", required=True)
    parser.add_argument("--c4-exact-report", required=True)
    parser.add_argument("--c4-replay-report", required=True)
    parser.add_argument("--expected-commit", required=True)
    parser.add_argument("--report", required=True)
    args = parser.parse_args()
    try:
        report = verify(args)
        output = json.dumps(report, indent=2, sort_keys=True) + "\n"
        target = Path(args.report)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(output, encoding="utf-8")
        sys.stdout.write(output)
        return 0
    except (OSError, VerificationError, KeyError, TypeError, ValueError) as exc:
        sys.stderr.write("C6_CLOSURE_REJECT: " + str(exc) + "\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
