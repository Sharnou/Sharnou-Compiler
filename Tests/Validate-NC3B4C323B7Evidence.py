#!/usr/bin/env python3
"""Independent B.7 live Windows callback/helper evidence validator.

This validator is deliberately separate from the PowerShell debugger harness.
It validates the closed report schema, exact-head and PE provenance, the
accepted B.6/B.4 static proofs, live dispatcher argument observations, stack
alignment, borrowed-record immutability, and the strict no-transfer boundary.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B7"
PREDECESSOR_BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
DLL = PREDECESSOR_BUILD / "SharnouSehRtlUnwindExStaging.dll"
REPORT = BUILD / "b7-live-windows-observation-evidence.json"
VALIDATION = BUILD / "b7-independent-evidence-validation.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C323B7-LiveWindowsNonleafObservation-v1.schema.json"
B6_REPORT = PREDECESSOR_BUILD / "b6-independent-raw-pe-evidence.json"
B6_VALIDATION = PREDECESSOR_BUILD / "b6-independent-evidence-validation.json"
B4_SIDECAR = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
LEDGER = Path(str(DLL) + ".nc3b3a.json")
LINKMAP = Path(str(DLL) + ".unwind-linkmap.json")
ACCEPTED_B6_SHA = "b63e320572f010856dd3a1c865fbaaad8dfaedb6"
B4_QUARANTINE_PROOF = "UNCONDITIONAL_BRANCH_AROUND_NO_INBOUND_FUNCTION_EDGES_AND_NO_FALLTHROUGH"
SENTINEL = "0x534841524E4F5531"
NULL64 = "0x0000000000000000"
SAFETY_FALSE = (
    "production_dispatch_enabled",
    "rtl_unwind_ex_invocation_enabled",
    "rtl_unwind_ex_executed",
    "borrowed_exception_record_modified",
    "borrowed_context_record_modified",
    "borrowed_dispatcher_context_modified",
    "catch_transfer_enabled",
    "catch_landing_executed",
    "cleanup_executed",
    "exception_object_lifecycle_enabled",
    "cpuid_executed",
    "xgetbv_executed",
    "quarantine_callsite_hit",
    "on_disk_pe_modified",
)


class EvidenceError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise EvidenceError(message)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise EvidenceError(f"cannot read JSON {path}: {exc}") from exc
    require(isinstance(value, dict), f"{path.name} root must be an object")
    return value


def u16(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 2, f"u16 offset outside PE: {off}")
    return int.from_bytes(data[off:off + 2], "little")


def u32(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 4, f"u32 offset outside PE: {off}")
    return int.from_bytes(data[off:off + 4], "little")


def parse_sections(data: bytes) -> tuple[int, int, dict[str, dict[str, int]]]:
    require(len(data) >= 512 and data[:2] == b"MZ", "final DLL is not a bounded MZ image")
    pe = u32(data, 0x3C)
    require(0x40 <= pe <= len(data) - 24, "e_lfanew escapes the final DLL")
    require(data[pe:pe + 4] == b"PE\0\0", "final DLL lacks PE signature")
    require(u16(data, pe + 4) == 0x8664, "final DLL machine is not AMD64")
    section_count = u16(data, pe + 6)
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    require(section_count in range(5, 97), "invalid PE section count")
    require(optional_size >= 0xF0 and optional + optional_size <= len(data), "truncated PE32+ optional header")
    require(u16(data, optional) == 0x20B, "final DLL is not PE32+")
    table = optional + optional_size
    require(table + section_count * 40 <= len(data), "truncated PE section table")
    sections: dict[str, dict[str, int]] = {}
    for i in range(section_count):
        off = table + 40 * i
        name = data[off:off + 8].split(b"\0", 1)[0].decode("ascii", errors="strict")
        require(name not in sections, f"duplicate PE section: {name}")
        sections[name] = {
            "virtual_size": u32(data, off + 8),
            "rva": u32(data, off + 12),
            "raw_size": u32(data, off + 16),
            "raw_pointer": u32(data, off + 20),
            "characteristics": u32(data, off + 36),
        }
    for name in (".text", ".idata", ".pdata", ".xdata"):
        require(name in sections, f"required PE section missing: {name}")
    return optional, section_count, sections


def rva_to_offset(rva: int, size: int, sections: dict[str, dict[str, int]], file_size: int) -> int:
    require(size > 0 and rva >= 0, "invalid RVA/size")
    matches = []
    for section in sections.values():
        start = section["rva"]
        raw_size = section["raw_size"]
        if start <= rva and rva + size <= start + raw_size:
            matches.append(section["raw_pointer"] + (rva - start))
    require(len(matches) == 1, f"RVA {rva:#x} does not map to exactly one raw section")
    off = matches[0]
    require(off + size <= file_size, "RVA maps outside raw file bytes")
    return off


def hex_u64(value: str, label: str) -> int:
    require(isinstance(value, str) and value.startswith("0x") and len(value) == 18, f"invalid {label}")
    try:
        return int(value[2:], 16)
    except ValueError as exc:
        raise EvidenceError(f"invalid {label}") from exc


def same_borrowed_records(reference: dict[str, Any], candidate: dict[str, Any], label: str) -> None:
    for field in (
        "exception_record_pointer", "context_record_pointer", "dispatcher_context_pointer",
        "exception_record_sha256", "context_record_sha256", "dispatcher_context_sha256",
        "exception_code", "exception_flags", "exception_record_chain", "exception_address",
        "exception_parameter_count", "exception_information",
        "dispatcher_control_pc", "dispatcher_image_base", "dispatcher_function_entry",
        "dispatcher_establisher_frame", "dispatcher_target_ip", "dispatcher_context_record",
        "dispatcher_context_context_record_bytes", "dispatcher_context_context_record_sha256",
        "dispatcher_context_context_record_rip", "dispatcher_context_context_record_rsp",
        "dispatcher_language_handler", "dispatcher_handler_data", "dispatcher_history_table",
        "dispatcher_scope_index",
    ):
        require(reference.get(field) == candidate.get(field), f"{label}: borrowed field changed: {field}")


def main() -> int:
    for path in (DLL, REPORT, SCHEMA, B6_REPORT, B6_VALIDATION, B4_SIDECAR, LEDGER, LINKMAP):
        require(path.is_file(), f"required B.7/B.6/B.4 input missing: {path}")

    report = read_json(REPORT)
    schema = read_json(SCHEMA)
    Draft202012Validator.check_schema(schema)
    errors = sorted(
        Draft202012Validator(schema).iter_errors(report),
        key=lambda err: (list(map(str, err.absolute_path)), err.message),
    )
    require(not errors, "B.7 evidence schema failed: " + "; ".join(
        f"/{'/'.join(map(str, err.absolute_path))}: {err.message}" for err in errors[:12]
    ))

    head = subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip().lower()
    expected_head = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "").lower()
    require(report["source_commit"] == head, "B.7 report source SHA differs from checked-out HEAD")
    require(not expected_head or head == expected_head, "checkout differs from SHARNOU_EXACT_HEAD_SHA")
    require(report["workflow_event"] in ("push", "pull_request"), "unexpected B.7 qualification event")
    ancestry = subprocess.run(
        ["git", "-C", str(ROOT), "merge-base", "--is-ancestor", ACCEPTED_B6_SHA, head],
        check=False,
    )
    require(ancestry.returncode == 0, "accepted B.6 source SHA is not an ancestor of B.7 head")
    expected_ancestor = os.environ.get("SHARNOU_ACCEPTED_B6_SHA", ACCEPTED_B6_SHA).lower()
    require(expected_ancestor == ACCEPTED_B6_SHA, "B.7 workflow predecessor pin differs from accepted B.6")

    raw = DLL.read_bytes()
    pe_hash = sha256_bytes(raw)
    require(report["final_pe_sha256"] == pe_hash and report["final_pe_bytes"] == len(raw),
            "B.7 final PE hash/size does not match raw DLL bytes")
    require(report["final_pe_sha256_after"] == pe_hash, "on-disk PE changed during B.7 observation")
    require(report["b6_evidence_sha256"] == sha256_file(B6_REPORT), "B.6 evidence hash mismatch")
    require(report["b4_sidecar_sha256"] == sha256_file(B4_SIDECAR), "B.4 staging sidecar hash mismatch")

    b6 = read_json(B6_REPORT)
    b6v = read_json(B6_VALIDATION)
    b4 = read_json(B4_SIDECAR)
    ledger = read_json(LEDGER)
    link = read_json(LINKMAP)
    require(b6.get("source_commit") == head and b6.get("final_pe_sha256") == pe_hash,
            "B.6 report does not bind exact B.7 source head and PE")
    require(b6.get("result") == "PASS_B6_INDEPENDENT_RAW_PE_VERIFIER_CANDIDATE",
            "B.6 raw-PE verifier was not a pass")
    require(b6v.get("source_commit") == head and
            b6v.get("result") == "PASS_B6_INDEPENDENT_EVIDENCE_SECOND_VALIDATOR",
            "B.6 independent second validator was not a pass")
    require(b4.get("source_commit") == head and b4.get("workflow_commit") == head and
            b4.get("final_pe_sha256") == pe_hash, "B.4 sidecar provenance/PE identity is stale")
    require(b4.get("quarantine_proof") == B4_QUARANTINE_PROOF and
            b4.get("callsite_rva") == b6["positive"]["quarantine"]["callsite_rva"] and
            b6["positive"]["quarantine"]["callsite_reachable"] is False,
            "B.4/B.6 helper callsite quarantine is not bound and unreachable")
    expected_sidecar_args = [
        ("RCX", "ORIGINAL_HELPER_PARAMETER_2_ESTABLISHERFRAME", "ORIGINAL_CALLBACK_ARGUMENT_2"),
        ("RDX", "RIP_RELATIVE_OWNER_LOCAL_LANDING_LABEL", None),
        ("R8", "ORIGINAL_HELPER_PARAMETER_1_EXCEPTIONRECORD", "ORIGINAL_CALLBACK_ARGUMENT_1"),
        ("R9", "FIXED_64_BIT_TEST_RETURNVALUE", "0x534841524E4F5531"),
        ("[RSP+0x20]", "ORIGINAL_HELPER_PARAMETER_3_CONTEXTRECORD", "ORIGINAL_CALLBACK_ARGUMENT_3"),
        ("[RSP+0x28]", "NULL_HISTORYTABLE", "0x0000000000000000"),
    ]
    require(len(b4["argument_sources"]) == 6, "B.4 sidecar does not contain exactly six argument sources")
    for item, (location, source, value) in zip(b4["argument_sources"], expected_sidecar_args):
        require(item["location"] == location and item["source"] == source,
                "B.4 argument source order/location differs from approved six-argument contract")
        if value is not None:
            require(item["value"] == value, "B.4 argument value binding differs from approved contract")
    require(b4["argument_sources"][1]["target_rva"] == b6["positive"]["b4_arguments"]["rdx_target_rva"],
            "B.4 TargetIp RVA differs between raw sidecar and B.6 raw-PE proof")
    require(b6["positive"]["quarantine"]["owner"] == "SharnouSehCallbackHelper" and
            b6["positive"]["quarantine"]["no_direct_or_rip_inbound_edges"] is True and
            b6["positive"]["quarantine"]["no_entry_export_or_relocation_alias"] is True,
            "B.6 raw-PE quarantine proof did not close all alias paths")
    require(ledger.get("source_commit") == link.get("source_commit") == head,
            "B.7 inherited ledger/link-map provenance is not bound to the exact source head")

    # The B.4-adjacent .nc3b3a ledger and unwind link map are inherited
    # fixture metadata; they are not the authoritative callback/helper
    # ownership map. B.6's independent raw-PE report is authoritative here.
    sections_optional, _, sections = parse_sections(raw)
    pdata = sections[".pdata"]
    pdata_rva = u32(raw, sections_optional + 112 + 3 * 8)
    pdata_size = u32(raw, sections_optional + 112 + 3 * 8 + 4)
    expected_pdata_size = b6["positive"]["runtime_function_count"] * 12
    require(pdata_rva == pdata["rva"] and pdata_size == expected_pdata_size and pdata_size % 12 == 0,
            "B.7 .pdata directory does not match the independently verified B.6 runtime-function count")
    pdata_off = rva_to_offset(pdata_rva, pdata_size, sections, len(raw))

    unwind_records = b6["positive"]["unwind_records"]
    owner_records = [x for x in unwind_records if x.get("symbol") == "PersonalityHandlerOwner"]
    callback_records = [x for x in unwind_records if x.get("symbol") == "SharnouSehPersonalityNonleaf"]
    helper_records = [x for x in unwind_records if x.get("symbol") == "SharnouSehCallbackHelper"]
    require(len(owner_records) == len(callback_records) == len(helper_records) == 1,
            "B.6 raw-PE report lacks unique owner/callback/helper unwind records")
    owner = owner_records[0]
    callback = callback_records[0]
    helper = helper_records[0]
    callback_rva = callback["begin"]
    callback_end_rva = callback["end"]
    helper_rva = helper["begin"]
    helper_end_rva = helper["end"]

    def raw_pdata_rows(record: dict[str, Any]) -> list[int]:
        rows = []
        for index in range(pdata_size // 12):
            off = pdata_off + index * 12
            if (u32(raw, off) == record["begin"] and
                u32(raw, off + 4) == record["end"] and
                u32(raw, off + 8) == record["unwind"]):
                rows.append(index)
        return rows

    owner_rows = raw_pdata_rows(owner)
    callback_rows = raw_pdata_rows(callback)
    helper_rows = raw_pdata_rows(helper)
    require(len(owner_rows) == len(callback_rows) == len(helper_rows) == 1,
            "raw .pdata does not contain exactly one owner, callback and helper record")
    owner_row_index = owner_rows[0]
    owner_row_off = pdata_off + owner_row_index * 12
    require(u32(raw, owner_row_off) == owner["begin"] and
            u32(raw, owner_row_off + 4) == owner["end"] and
            u32(raw, owner_row_off + 8) == owner["unwind"],
            "raw owner .pdata row differs from B.6 independent raw-PE record")
    require(owner.get("flags") == 1 and owner.get("handler_rva") == callback_rva,
            "B.6 owner unwind record does not declare the callback as EHANDLER")
    unwind_off = rva_to_offset(owner["unwind"], 4, sections, len(raw))
    unwind_flags = raw[unwind_off] >> 3
    code_count = raw[unwind_off + 2]
    handler_offset = 4 + 2 * (code_count + (code_count % 2))
    require(unwind_flags == 1, "raw owner UNWIND_INFO is not EHANDLER")
    require(u32(raw, unwind_off + handler_offset) == callback_rva,
            "raw owner UNWIND_INFO HandlerRVA differs from callback entry")
    handler_data_rva = owner["unwind"] + handler_offset + 4
    require(owner.get("handler_data_bytes", 0) >= 32,
            "B.6 owner raw HandlerData extent is unexpectedly short")

    callback_function = b6["positive"]["functions"]["SharnouSehPersonalityNonleaf"]
    helper_function = b6["positive"]["functions"]["SharnouSehCallbackHelper"]
    require(callback_function["begin_rva"] == callback_rva and
            callback_function["end_rva"] == callback_end_rva and
            helper_function["begin_rva"] == helper_rva and
            helper_function["end_rva"] == helper_end_rva,
            "B.6 independently reconstructed callback/helper function ranges disagree with .pdata")
    require(owner_row_index == 0, "B.6 owner .pdata row index differs from the expected owner registration")

    obs = report["callback_and_helper_observations"]
    cb = obs["callback_entry"]
    cb_args = (
        cb["callback_exception_record"],
        cb["callback_establisher_frame"],
        cb["callback_context_record"],
        cb["callback_dispatcher_context"],
    )
    helper_args = tuple(obs["helper_entry"]["arguments"])
    require(helper_args == cb_args, "helper RCX/RDX/R8/R9 do not exactly preserve the four original callback pointers")
    require(tuple(obs["callback_body"]["qword_homes"]) == cb_args,
            "callback qword homes do not match original four dispatcher pointers")
    require(tuple(obs["helper_body"]["qword_homes"]) == cb_args,
            "helper qword homes do not match original four dispatcher pointers")

    module_base = hex_u64(cb["dispatcher_image_base"], "dispatcher image base")
    require(module_base == hex_u64(report["callback_and_helper_observations"]["callback_entry"]["dispatcher_image_base"],
                                    "dispatcher image base"), "dispatcher image base changed")
    require(hex_u64(cb["dispatcher_establisher_frame"], "dispatcher establisher frame") ==
            hex_u64(cb["callback_establisher_frame"], "callback EstablisherFrame"),
            "DISPATCHER_CONTEXT EstablisherFrame differs from callback RDX")
    dispatcher_context_record = hex_u64(cb["dispatcher_context_record"], "dispatcher ContextRecord")
    require(dispatcher_context_record != 0,
            "DISPATCHER_CONTEXT.ContextRecord is null")
    require(cb["dispatcher_context_context_record_bytes"] == 1232 and
            re.fullmatch(r"[a-f0-9]{64}", cb["dispatcher_context_context_record_sha256"]) is not None and
            hex_u64(cb["dispatcher_context_context_record_rip"], "dispatcher-owned ContextRecord RIP") != 0 and
            hex_u64(cb["dispatcher_context_context_record_rsp"], "dispatcher-owned ContextRecord RSP") != 0,
            "DISPATCHER_CONTEXT.ContextRecord lacks a complete readable x64 CONTEXT snapshot")
    # The callback's third argument and DISPATCHER_CONTEXT.ContextRecord are
    # separate borrowed pointers in the Windows ABI; pointer aliasing is not required.
    require(hex_u64(cb["dispatcher_language_handler"], "dispatcher LanguageHandler") ==
            module_base + callback_rva, "DISPATCHER_CONTEXT LanguageHandler does not point to callback")
    require(hex_u64(cb["dispatcher_handler_data"], "dispatcher HandlerData") ==
            module_base + handler_data_rva, "DISPATCHER_CONTEXT HandlerData differs from raw owner .xdata")
    require(hex_u64(cb["dispatcher_function_entry"], "dispatcher FunctionEntry") ==
            module_base + pdata_rva + owner_row_index * 12,
            "DISPATCHER_CONTEXT FunctionEntry differs from raw owner .pdata row")
    control_pc = hex_u64(cb["dispatcher_control_pc"], "dispatcher ControlPc")
    require(module_base + owner["begin"] <= control_pc < module_base + owner["end"],
            "DISPATCHER_CONTEXT ControlPc is outside the owning function")

    six = obs["six_argument_binding"]
    b4_args = b6["positive"]["b4_arguments"]
    require(six["rcx"] == cb["callback_establisher_frame"] and
            six["rdx_rva"] == b4_args["rdx_target_rva"] and
            hex_u64(six["rdx"], "staged TargetIp") == module_base + b4_args["rdx_target_rva"] and
            six["r8"] == cb["callback_exception_record"] and six["r9"] == SENTINEL and
            six["rsp_20"] == cb["callback_context_record"] and six["rsp_28"] == NULL64 and
            six["call_area_bytes"] == 48 and six["pre_call_rsp_mod16"] == 0,
            "six staged B.4 arguments are not correctly bound to live dispatcher arguments")
    require(six["runtime_staged_arguments_materialized"] is False and
            six["callsite_execution_allowed"] is False and
            report["runtime_staged_arguments_materialized"] is False,
            "B.7 evidence incorrectly claims runtime execution/materialization of quarantined call arguments")

    stack_points = (
        cb["entry_rsp_mod16"], obs["callback_body"]["rsp_mod16"],
        obs["helper_entry"]["entry_rsp_mod16"], obs["helper_body"]["rsp_mod16"],
        obs["helper_return"]["rsp_mod16"], obs["callback_return"]["rsp_mod16"],
    )
    require(stack_points == (8, 0, 8, 0, 8, 8), "live Win64 RSP alignment observations are invalid")
    require(obs["helper_entry"]["return_address"] == f"0x{module_base + b6['positive']['callback_helper_call_rva'] + 5:016X}",
            "helper entry return address is not the exact callback CALL continuation")
    helper_ret_rvas = {
        f"0x{int(row['rva']):08X}" for row in b6["positive"]["instruction_map"]
        if row.get("owner") == "SharnouSehCallbackHelper" and row.get("mnemonic") == "ret" and row.get("bytes") == "c3"
    }
    require(obs["helper_return"]["site_rva"] in helper_ret_rvas,
            "observed helper RET site is not one of the B.6 raw-PE verified helper RET instructions")

    states = (
        obs["helper_entry"]["borrowed"],
        obs["helper_body"]["borrowed"],
        obs["helper_return"]["borrowed"],
        obs["callback_return"]["borrowed"],
    )
    for state in states:
        same_borrowed_records(cb, state, "callback-entry versus downstream borrowed-record snapshot")

    first = report["first_chance"]
    last = report["last_chance"]
    require(first["thread_id"] == report["native_worker_thread_id"] and
            last["thread_id"] == report["native_worker_thread_id"] and
            first["process_id"] == report["test_child_process_id"] and
            last["process_id"] == report["test_child_process_id"],
            "first-/last-chance exception events are not from the observed disposable worker")
    require(first["envelope_pointer_hex"] == cb["exception_information"][1] and
            first["generation_cookie_hex"] == "0xC2B1000000000001",
            "callback EXCEPTION_RECORD does not carry the observed original RaiseException envelope")
    require(cb["exception_code"] == "0xE0530001" and cb["exception_flags"] == "0x00000081" and
            cb["exception_information"][0] == SENTINEL and
            cb["exception_information"][2] == "0xC2B1000000000001",
            "live callback EXCEPTION_RECORD code/flags/parameters differ from the original RaiseException event")
    require(report["exit_code"] == "0xE0530001" and report["raise_exception_count"] == 2,
            "unexpected child exception exit status or first-/last-chance count")
    require(all(event["continue_succeeded"] for event in report["debug_events"]),
            "one or more debugger events were not continued successfully")
    clr_events = [event for event in report["debug_events"]
                  if event.get("exception_code") == "0x04242420"]
    require(len(clr_events) == report["clr_debug_notification_count"] >= 1,
            "CLR debugger notification count does not match the captured event stream")
    for event in clr_events:
        require(event.get("first_chance") is True and event.get("clr_notification_handled") is True and
                event.get("clr_notification_protocol") == "CLRDBG_NOTIFICATION_EXCEPTION_CODE" and
                event.get("clr_notification_checksum") == "0x31415927" and
                event.get("clr_notification_arguments", [None])[0] == "0x0000000031415927" and
                event.get("continue_status") == "0x00010002",
                "a CLR debugger notification was not checksum-validated and consumed as a debugger protocol event")

    managed_clr_events = [event for event in report["debug_events"]
                          if event.get("exception_code") == "0xE0434352"]
    require(len(managed_clr_events) == report["clr_managed_exception_count"] <= 64,
            "first-chance CLR managed-exception count does not match the bounded event stream")
    for event in managed_clr_events:
        args = event.get("clr_managed_exception_arguments", [])
        require(event.get("first_chance") is True and
                event.get("clr_managed_exception_forwarded") is True and
                event.get("clr_managed_exception_disposition") == "FIRST_CHANCE_FORWARDED_TO_CLR" and
                0 <= event.get("clr_managed_exception_parameter_count", -1) <= 15 and
                len(args) == event.get("clr_managed_exception_parameter_count") and
                event.get("continue_status") == "0x80010001",
                "a first-chance CLR exception was not bounded and forwarded to CLR exception processing")
        if args:
            hresult = hex_u64(args[0], "CLR exception HRESULT parameter") & 0xFFFFFFFF
            require(event.get("clr_managed_exception_hresult") == f"0x{hresult:08X}",
                    "captured CLR exception HRESULT does not match EXCEPTION_RECORD parameter zero")
        else:
            require(event.get("clr_managed_exception_hresult") is None,
                    "zero-parameter CLR exception must not invent an HRESULT")
    require(not any(event.get("quarantine_callsite_hit", False) for event in report["debug_events"]),
            "debugger event log records a hit on the quarantined RtlUnwindEx callsite")

    for flag in SAFETY_FALSE:
        require(report[flag] is False, f"prohibited B.7 action/flag is enabled: {flag}")
    require(report["windows_exception_dispatcher_observed"] is True and
            report["production_dispatch_enabled"] is False,
            "B.7 did not prove a test-only live dispatcher entry without enabling production transfer")
    require(report["runtime_live_arguments_cross_bound_to_static_staging"] is True and
            report["runtime_staged_arguments_materialized"] is False,
            "B.7 runtime/static six-argument distinction is not accurately recorded")
    require(report["helper_disposition_override_test_only"] is True and
            report["debugger_override_return_value"] == "0x0000000000000001" and
            report["helper_disposition_before_override"] == obs["helper_return"]["rax_before_override"] and
            obs["helper_return"]["debugger_override_rax"] == report["debugger_override_return_value"] and
            obs["helper_return"]["debugger_rax_after_override"] == report["debugger_override_return_value"] and
            obs["callback_return"]["rax"] == report["debugger_override_return_value"],
            "test-only debugger-owned return-disposition override/readback is missing or not accurately recorded")
    require(report["child_memory_breakpoints_only"] is True and
            report["debugger_owned_thread_context_rewound_for_int3"] is True,
            "B.7 debugger instrumentation boundary is not explicit")
    require(report["total"] == report["passed"] and report["failed"] == 0 and
            len(report["assertions"]) == report["passed"] and
            all(x["result"] == "PASS" for x in report["assertions"]),
            "B.7 assertion summary is not a complete pass")
    require(report["result"] == "PASS_B7_LIVE_WINDOWS_NONLEAF_CALLBACK_HELPER" and
            report["failure_detail"] == "", "B.7 report does not carry a clean PASS disposition")

    validation = {
        "schema_id": "SHARNOU.NC3B.NC3B4C323B7.INDEPENDENT_EVIDENCE_VALIDATION",
        "schema_version": "1.0.0",
        "milestone": "NC.3B.4C.3.2.2-B.7",
        "source_commit": head,
        "accepted_b6_commit": ACCEPTED_B6_SHA,
        "b7_report_sha256": sha256_file(REPORT),
        "b7_schema_sha256": sha256_file(SCHEMA),
        "final_pe_sha256": pe_hash,
        "b6_report_sha256": sha256_file(B6_REPORT),
        "b4_sidecar_sha256": sha256_file(B4_SIDECAR),
        "callback_entry_count": report["callback_entry_count"],
        "helper_entry_count": report["helper_entry_count"],
        "callback_helper_argument_identity": True,
        "six_argument_sources_cross_bound": True,
        "borrowed_record_snapshots_identical": True,
        "stack_alignment_mod16": list(stack_points),
        "quarantine_callsite_unreached": True,
        "runtime_staged_arguments_materialized": False,
        "all_prohibited_flags_false": True,
        "result": "PASS_B7_INDEPENDENT_EVIDENCE_VALIDATION",
    }
    VALIDATION.write_text(json.dumps(validation, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(validation, indent=2))
    print("B.7 independent evidence validation: PASS")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (EvidenceError, OSError, KeyError, TypeError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"B.7 independent evidence validation: FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
