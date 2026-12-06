#!/usr/bin/env python3
"""Independent closed-schema and raw-PE validator for C3.2.2-C live evidence."""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator


def fail(message: str) -> None:
    raise ValueError(message)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def read_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8-sig"))
    if not isinstance(value, dict):
        fail(f"{path}: top-level JSON value must be an object")
    return value


def u16(data: bytes, off: int) -> int:
    if off < 0 or off + 2 > len(data):
        fail(f"truncated PE uint16 at 0x{off:x}")
    return struct.unpack_from("<H", data, off)[0]


def u32(data: bytes, off: int) -> int:
    if off < 0 or off + 4 > len(data):
        fail(f"truncated PE uint32 at 0x{off:x}")
    return struct.unpack_from("<I", data, off)[0]


def u64(data: bytes, off: int) -> int:
    if off < 0 or off + 8 > len(data):
        fail(f"truncated PE uint64 at 0x{off:x}")
    return struct.unpack_from("<Q", data, off)[0]


def parse_pe(data: bytes) -> dict[str, Any]:
    if len(data) < 0x200 or data[:2] != b"MZ":
        fail("final output is not a valid MZ PE image")
    pe = u32(data, 0x3C)
    if pe + 24 > len(data) or data[pe:pe + 4] != b"PE\0\0":
        fail("PE signature or COFF header is truncated")
    machine = u16(data, pe + 4)
    section_count = u16(data, pe + 6)
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    if machine != 0x8664 or u16(data, optional) != 0x20B:
        fail("final output must be AMD64 PE32+")
    if optional_size < 112 + 16 * 8:
        fail("PE32+ optional header is too small for data directories")
    number_of_dirs = u32(data, optional + 108)
    if number_of_dirs < 4:
        fail("PE lacks the import or exception data directories")
    section_table = optional + optional_size
    sections: list[dict[str, Any]] = []
    for i in range(section_count):
        off = section_table + i * 40
        if off + 40 > len(data):
            fail("section table is truncated")
        name = data[off:off + 8].split(b"\0", 1)[0].decode("ascii", "strict")
        sections.append({
            "name": name,
            "virtual_size": u32(data, off + 8),
            "rva": u32(data, off + 12),
            "raw_size": u32(data, off + 16),
            "raw_pointer": u32(data, off + 20),
            "characteristics": u32(data, off + 36),
        })
    for required in (".text", ".rdata", ".idata", ".pdata", ".xdata"):
        if sum(s["name"] == required for s in sections) != 1:
            fail(f"PE must contain exactly one {required} section")
    return {
        "bytes": data,
        "pe_offset": pe,
        "optional": optional,
        "sections": sections,
        "directories": [
            (u32(data, optional + 112 + i * 8), u32(data, optional + 116 + i * 8))
            for i in range(min(number_of_dirs, 16))
        ],
    }


def rva_offset(pe: dict[str, Any], rva: int, size: int = 1) -> int:
    if rva < 0 or size < 1:
        fail("invalid RVA range")
    matches = []
    for section in pe["sections"]:
        start = section["rva"]
        end = start + section["raw_size"]
        if rva >= start and rva + size <= end:
            matches.append(section["raw_pointer"] + rva - start)
    if len(matches) != 1:
        fail(f"RVA 0x{rva:08x}+0x{size:x} is not uniquely raw-backed")
    off = matches[0]
    if off < 0 or off + size > len(pe["bytes"]):
        fail("RVA conversion escaped the raw PE image")
    return off


def ascii_z(data: bytes, off: int, maximum: int = 512) -> str:
    if off < 0 or off >= len(data):
        fail("PE string RVA is outside file")
    end = data.find(b"\0", off, min(len(data), off + maximum))
    if end < 0:
        fail("PE import string is not NUL-terminated within bound")
    return data[off:end].decode("ascii", "strict")


def parse_imports(pe: dict[str, Any]) -> list[dict[str, Any]]:
    import_rva, import_size = pe["directories"][1]
    if not import_rva or import_size < 40:
        fail("PE import directory is missing or too small")
    imports: list[dict[str, Any]] = []
    terminated = False
    for index in range(min(import_size // 20, 64)):
        descriptor = rva_offset(pe, import_rva + index * 20, 20)
        oft, timestamp, chain, name_rva, first = struct.unpack_from("<IIIII", pe["bytes"], descriptor)
        if not any((oft, timestamp, chain, name_rva, first)):
            terminated = True
            break
        if not name_rva or not first:
            fail("PE import descriptor has zero name or FirstThunk")
        dll = ascii_z(pe["bytes"], rva_offset(pe, name_rva))
        lookup = oft or first
        symbols = []
        thunk_terminated = False
        for slot in range(256):
            thunk_rva = lookup + slot * 8
            thunk = u64(pe["bytes"], rva_offset(pe, thunk_rva, 8))
            if thunk == 0:
                thunk_terminated = True
                break
            if thunk >> 63:
                fail("ordinal imports are outside the C3.2.2-C import contract")
            name_rva = thunk & 0x7FFFFFFF
            name_off = rva_offset(pe, name_rva, 3)
            hint = u16(pe["bytes"], name_off)
            symbol = ascii_z(pe["bytes"], name_off + 2)
            symbols.append({"name": symbol, "iat_rva": first + slot * 8, "hint": hint})
        if not thunk_terminated:
            fail("PE import thunk table exceeded 256 entries")
        imports.append({"dll": dll, "symbols": symbols})
    if not terminated:
        fail("PE import descriptor table lacks a bounded null terminator")
    kernel = [x for x in imports if x["dll"].casefold() == "kernel32.dll"]
    if len(kernel) != 1:
        fail("expected exactly one KERNEL32.dll import descriptor")
    names = [x["name"] for x in kernel[0]["symbols"]]
    if len(names) != 2 or names.count("RaiseException") != 1 or names.count("RtlUnwindEx") != 1:
        fail("KERNEL32 import profile must contain only RaiseException and RtlUnwindEx")
    return imports


def hexint(value: Any, label: str) -> int:
    if not isinstance(value, str) or not value.startswith("0x"):
        fail(f"{label} must be a 0x-prefixed hexadecimal string")
    try:
        return int(value, 16)
    except ValueError as exc:
        raise ValueError(f"{label} is not valid hexadecimal") from exc


def close(a: Any, b: Any, label: str) -> None:
    if a != b:
        fail(f"{label}: {a!r} != {b!r}")


def validate(args: argparse.Namespace) -> dict[str, Any]:
    report = read_json(args.report)
    side = read_json(args.sidecar)
    static = read_json(args.static_report)
    schema = read_json(args.schema)

    Draft202012Validator.check_schema(schema)
    errors = sorted(Draft202012Validator(schema).iter_errors(report), key=lambda e: list(e.path))
    if errors:
        first = errors[0]
        fail(f"closed evidence schema failure at {list(first.path)}: {first.message}")

    expected = args.expected_sha.lower()
    if len(expected) != 40 or any(c not in "0123456789abcdef" for c in expected):
        fail("--expected-sha must be a full 40-character commit SHA")
    close(report["source_commit"], expected, "report source SHA")
    close(side["source_commit"], expected, "sidecar source SHA")
    close(side["workflow_commit"], expected, "sidecar workflow SHA")
    close(static["source_head_sha"], expected, "static report source SHA")
    close(report["repository"], "Sharnou/Sharnou-Compiler", "report repository")
    close(report["runner_os"], "Windows", "runner OS")
    close(report["runner_arch"], "AMD64", "runner architecture")
    if report["workflow_event"] not in ("push", "pull_request"):
        fail("workflow_event must be push or pull_request")
    close(report["result"], "PASS_C322C_LIVE_RTLUNWIND_TRANSFER", "runtime result")
    close(static["result"], "PASS_C322C_STATIC_PROFILE", "static profile result")
    if report["failed"] != 0 or report["passed"] != report["total"] or report["total"] < 60:
        fail("live assertion totals are incomplete or include failures")
    if static["failed"] != 0 or static["passed"] != static["total"] or static["total"] != 15:
        fail("static transfer profile is not a complete 15/15 pass")
    if any(row["result"] != "PASS" for row in report["assertions"]):
        fail("one or more live assertions are not PASS")
    close(report["final_pe_sha256"], sha256(args.image), "final PE SHA-256")
    close(report["final_pe_sha256_after"], report["final_pe_sha256"], "on-disk final PE integrity")
    close(report["final_pe_bytes"], args.image.stat().st_size, "final PE byte count")
    close(side["final_pe_sha256"], report["final_pe_sha256"], "sidecar final PE hash")
    close(side["final_pe_bytes"], report["final_pe_bytes"], "sidecar PE byte count")
    close(static["pe_sha256"], report["final_pe_sha256"], "static report final PE hash")
    close(static["pe_bytes"], report["final_pe_bytes"], "static report PE byte count")
    close(static["sidecar_sha256"], sha256(args.sidecar), "static report sidecar hash")
    close(static["runtime_transfer_observed"], False, "static profile runtime transfer boundary")
    close(static["runtime_api_execution_observed"], False, "static profile runtime API boundary")

    pe = parse_pe(args.image.read_bytes())
    imports = parse_imports(pe)
    kernel = next(x for x in imports if x["dll"].casefold() == "kernel32.dll")
    rtl_slots = [x for x in kernel["symbols"] if x["name"] == "RtlUnwindEx"]
    raise_slots = [x for x in kernel["symbols"] if x["name"] == "RaiseException"]
    close(len(rtl_slots), 1, "RtlUnwindEx import count")
    close(len(raise_slots), 1, "RaiseException import count")
    call_rva = int(side["callsite_rva"])
    call = pe["bytes"][rva_offset(pe, call_rva, 6):rva_offset(pe, call_rva, 6) + 6]
    close(call[:2], b"\xff\x15", "raw callsite opcode")
    displacement = struct.unpack("<i", call[2:6])[0]
    decoded_iat_rva = call_rva + 6 + displacement
    close(decoded_iat_rva, int(side["iat_rva"]), "raw callsite displacement/IAT RVA")
    close(decoded_iat_rva, rtl_slots[0]["iat_rva"], "RtlUnwindEx IAT import slot")
    close(pe["bytes"][rva_offset(pe, int(side["post_call_trap_rva"]))], 0xCC, "post-call failure trap opcode")
    close(pe["bytes"][rva_offset(pe, int(side["target_ip_rva"]))], 0xCC, "owner-local landing trap opcode")
    close(pe["bytes"][rva_offset(pe, int(side["callback_entry_marker_rva"]))], 0x90, "callback body marker")
    close(pe["bytes"][rva_offset(pe, int(side["helper_entry_marker_rva"]))], 0x90, "helper body marker")
    close(pe["bytes"][rva_offset(pe, int(side["callsite_marker_rva"]))], 0x90, "callsite marker")
    owner_begin = int(side["target_frame_owner_begin_rva"])
    owner_end = int(side["target_frame_owner_end_rva"])
    owner_unwind = int(side["target_frame_owner_unwind_rva"])
    target_ip = int(side["target_ip_rva"])
    if not owner_begin < target_ip < owner_end:
        fail("target IP is not inside the exact target-frame function range")
    if int(side["selected_catch_begin_rva"]) == target_ip:
        fail("target IP aliases the sibling selected catch function entry")
    exception_rva, exception_size = pe["directories"][3]
    if not exception_rva or exception_size < 12 or exception_size % 12:
        fail("AMD64 exception directory is missing or malformed")
    runtime_functions = []
    for off in range(rva_offset(pe, exception_rva, exception_size), rva_offset(pe, exception_rva, exception_size) + exception_size, 12):
        begin, end, unwind = struct.unpack_from("<III", pe["bytes"], off)
        runtime_functions.append((begin, end, unwind))
    matches = [entry for entry in runtime_functions if entry == (owner_begin, owner_end, owner_unwind)]
    close(len(matches), 1, "target-frame .pdata runtime-function match")
    unwind_off = rva_offset(pe, owner_unwind, 4)
    header = pe["bytes"][unwind_off]
    version, flags = header & 7, header >> 3
    count_codes = pe["bytes"][unwind_off + 2]
    close(version, 1, "target-frame UNWIND_INFO version")
    if flags & 1 != 1 or flags & 2:
        fail(f"target-frame unwind flags do not encode EHANDLER-only: 0x{flags:02x}")
    handler_rva_off = unwind_off + 4 + (((count_codes + 1) & ~1) * 2)
    handler_rva = u32(pe["bytes"], handler_rva_off)
    close(handler_rva, int(side["callback_begin_rva"]), "target-frame language handler RVA")
    close(side["target_frame_owner_language_handler"], side["callback_symbol"], "handler symbol identity")
    close(side["target_frame_owner_handler_flags"], 1, "sidecar EHANDLER flag")
    # The report must represent an imported CALL, a real OS transfer, and no successful ordinary return.
    for key in ("runtime_api_invocation_enabled", "runtime_api_executed", "runtime_transfer_observed",
                "api_call_attempted", "child_supervised", "child_memory_breakpoints_only",
                "worker_thread_completed", "child_host_completed"):
        close(report[key], True, key)
    close(report["api_callsite_count"], 1, "callsite hit count")
    close(report["api_invocation_count"], 1, "invocation count")
    close(report["api_call_count"], 1, "API attempt count")
    close(report["api_entry_directly_observed"], False, "direct API-entry instrumentation boundary")
    close(report["api_call_returned_normally"], False, "normal API return state")
    close(report["landing_count"], 1, "landing hit count")
    close(report["post_call_normal_return_count"], 0, "post-call return trap count")
    close(report["api_target_address"], report["live_six_argument_binding"]["api_target_address"], "API target address binding")
    binding = report["live_six_argument_binding"]
    close(binding["imported_api"], "KERNEL32.dll!RtlUnwindEx", "live imported API")
    close(binding["iat_matches_export"], True, "loaded IAT/export address identity")
    close(binding["api_target_address"], binding["iat_target_address"], "loaded API IAT target")
    callback = report["callback"]
    helper = report["helper"]
    borrowed = callback["borrowed"]
    close(helper["arguments"], [callback["exception_record"], callback["establisher_frame"],
                                callback["context_record"], callback["dispatcher_context"]],
          "helper original dispatcher arguments")
    close(binding["rcx"], callback["establisher_frame"], "RtlUnwindEx arg1 target frame")
    module_base = hexint(report["landing"]["module_base"], "landing.module_base")
    expected_target = module_base + target_ip
    close(hexint(binding["rdx"], "binding.rdx"), expected_target, "RtlUnwindEx arg2 owner-local target IP")
    close(binding["r8"], callback["exception_record"], "RtlUnwindEx arg3 original ExceptionRecord")
    close(binding["r9"], "0x534841524E4F5531", "RtlUnwindEx arg4 return sentinel")
    close(binding["rsp_20"], callback["context_record"], "RtlUnwindEx arg5 original ContextRecord")
    close(binding["rsp_28"], "0x0000000000000000", "RtlUnwindEx arg6 null HistoryTable")
    close(binding["six_argument_count"], 6, "six-argument ABI count")
    close(binding["call_area_bytes"], 48, "six-argument call area")
    close(binding["shadow_space_bytes"], 32, "Win64 shadow space")
    close(binding["stack_argument_bytes"], 16, "Win64 stack arguments")
    close(binding["rsp_mod16"], 0, "pre-call RSP alignment")
    close(binding["borrowed_state_unchanged_before_call"], True, "borrowed records before API call")
    landing = report["landing"]
    frame = hexint(callback["establisher_frame"], "callback.establisher_frame")
    expected_rsp = frame - 0x20
    close(hexint(landing["target_frame_establisher_frame"], "landing.target frame"), frame, "landing target frame binding")
    close(hexint(landing["expected_rsp"], "landing expected RSP"), expected_rsp, "landing expected RSP")
    close(hexint(landing["rsp"], "landing actual RSP"), expected_rsp, "landing actual RSP")
    close(landing["rsp_delta_from_establisher_frame_bytes"], -32, "landing stack delta")
    close(landing["rsp_mod16"], 0, "landing RSP alignment")
    close(landing["rax"], "0x534841524E4F5531", "landing return sentinel")
    close(hexint(landing["breakpoint_address"], "landing breakpoint"), expected_target, "landing trap address")
    close(landing["callback_observation_count"], 1, "landing callback count")
    close(landing["callsite_observation_count"], 1, "landing callsite count")
    close(landing["landing_observation_count"], 1, "landing count")
    for field in ("exception_record_modified_by_test_code", "context_record_modified_by_test_code",
                  "dispatcher_context_modified_by_test_code"):
        if field in borrowed:
            close(borrowed[field], False, f"borrowed state {field}")
    for flag in ("borrowed_exception_record_modified_by_test_code", "borrowed_context_record_modified_by_test_code",
                 "borrowed_dispatcher_context_modified_by_test_code", "context_test_code_mutation",
                 "debugger_thread_context_modified_by_test_code", "set_thread_context_used_by_test_code",
                 "on_disk_pe_modified", "cleanup_executed", "exception_object_lifecycle_enabled",
                 "production_dispatch_enabled", "cpuid_executed", "xgetbv_executed"):
        close(report[flag], False, flag)
    close(report["debugger_failure_diagnostics"], None, "successful run diagnostics")
    close(report["child_exit_code"], "0x00000000", "parent-supervised child exit")
    close(report["child_host_exit_code"], "0x00000000", "child host exit")
    if not report["worker_thread_exit_code"] or report["worker_thread_exit_code"] == "0x00000103":
        fail("worker thread exit code is absent or indicates STILL_ACTIVE")
    close(report["negative_profile_total"], 60, "negative profile total")
    close(report["negative_profile_passed"], 60, "negative profile pass total")
    close(report["negative_profile_failed"], 0, "negative profile failure total")
    close(report["negative_profile_api_call_count_total"], 0, "negative profile aggregate API calls")
    profiles = report["negative_profiles"]
    close(len(profiles), 60, "negative profile records")
    for item in profiles:
        if item["rejected_before_child"] is not True or item["api_call_attempted"] is not False or item["api_call_count"] != 0 or item["child_launch_count"] != 0:
            fail(f"negative profile was not rejected before any child/API call: {item.get('name')}")
    return {
        "result": "PASS_C322C_INDEPENDENT_RAW_PE_AND_LIVE_EVIDENCE",
        "source_commit": expected,
        "final_pe_sha256": sha256(args.image),
        "sidecar_sha256": sha256(args.sidecar),
        "static_report_sha256": sha256(args.static_report),
        "live_report_sha256": sha256(args.report),
        "schema_sha256": sha256(args.schema),
        "imports": [{"dll": x["dll"], "symbols": [s["name"] for s in x["symbols"]]} for x in imports],
        "raw_pe_checks": 17,
        "live_semantic_checks": 55,
        "negative_profiles_rejected": len(profiles),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--sidecar", type=Path, required=True)
    parser.add_argument("--static-report", type=Path, required=True)
    parser.add_argument("--schema", type=Path, required=True)
    parser.add_argument("--expected-sha", required=True)
    args = parser.parse_args()
    result = validate(args)
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"C3.2.2-C independent validation failed: {type(exc).__name__}: {exc}", file=sys.stderr)
        raise SystemExit(1)
