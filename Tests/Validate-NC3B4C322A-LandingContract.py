#!/usr/bin/env python3
"""Independent raw-PE, unwind, continuation, live-frame and adversarial C3.2.2-A verifier."""
from __future__ import annotations

import copy
import hashlib
import json
import os
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

import jsonschema

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C31"
DLL = BUILD / "CatchScopeOwner-C322A.dll"
LEDGER_PATH = Path(str(DLL) + ".nc3b3a.json")
LINKMAP_PATH = Path(str(DLL) + ".unwind-linkmap.json")
CONTRACT_PATH = Path(str(DLL) + ".native-seh-landing-contract.json")
LIVE_PATH = BUILD / "c3-2-2-a-live-frame-evidence.json"
C31_PATH = BUILD / "c3-1-catch-scope-selection-c322a-evidence.json"
SCHEMA_PATH = ROOT / "Schemas" / "NC3B" / "NC3B4C322A-LandingContract-Evidence-v1.schema.json"

class Reject(ValueError):
    pass

def require(condition: bool, message: str) -> None:
    if not condition:
        raise Reject(message)

def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def read_json(path: Path) -> tuple[dict[str, Any], bytes]:
    try:
        raw = path.read_bytes()
        value = json.loads(raw.decode("utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise Reject(f"cannot read {path.name}: {exc}") from exc
    require(isinstance(value, dict), f"{path.name} must contain a JSON object")
    return value, raw

def u16(data: bytes, off: int) -> int:
    require(off >= 0 and off + 2 <= len(data), f"U16 out of bounds at 0x{off:X}")
    return struct.unpack_from("<H", data, off)[0]

def u32(data: bytes, off: int) -> int:
    require(off >= 0 and off + 4 <= len(data), f"U32 out of bounds at 0x{off:X}")
    return struct.unpack_from("<I", data, off)[0]

def i32(data: bytes, off: int) -> int:
    require(off >= 0 and off + 4 <= len(data), f"I32 out of bounds at 0x{off:X}")
    return struct.unpack_from("<i", data, off)[0]

def hexint(value: Any, label: str) -> int:
    require(isinstance(value, str) and value.startswith("0x"), f"{label} is not a 0x-prefixed string")
    try:
        return int(value[2:], 16)
    except ValueError as exc:
        raise Reject(f"{label} is not hexadecimal") from exc

def parse_pe(data: bytes) -> dict[str, Any]:
    require(len(data) >= 0x100 and data[:2] == b"MZ", "invalid DOS header")
    peoff = u32(data, 0x3C)
    require(peoff + 24 <= len(data) and data[peoff:peoff+4] == b"PE\0\0", "invalid PE signature")
    coff = peoff + 4
    machine = u16(data, coff)
    count = u16(data, coff + 2)
    opt_size = u16(data, coff + 16)
    opt = coff + 20
    require(machine == 0x8664 and u16(data, opt) == 0x20B, "image is not AMD64 PE32+")
    require(opt_size >= 112 + 16 * 8, "PE32+ optional header does not contain all 16 data directories")
    require(count > 0 and opt + opt_size <= len(data), "invalid optional header or section count")
    sections = []
    table = opt + opt_size
    for i in range(count):
        off = table + i * 40
        require(off + 40 <= len(data), "truncated section table")
        name = data[off:off+8].split(b"\0", 1)[0].decode("ascii", "strict")
        sections.append({
            "name": name, "virtual_size": u32(data, off+8), "rva": u32(data, off+12),
            "raw_size": u32(data, off+16), "raw": u32(data, off+20),
            "characteristics": u32(data, off+36), "header_offset": off,
        })
    require(u32(data, opt + 108) >= 16, "PE optional header has fewer than 16 data directories")
    exception_rva = u32(data, opt + 112 + 3*8)
    exception_size = u32(data, opt + 112 + 3*8 + 4)
    require(exception_rva != 0 and exception_size >= 12 and exception_size % 12 == 0, "exception directory is absent or malformed")
    return {"machine": machine, "opt": opt, "sections": sections,
            "exception_rva": exception_rva, "exception_size": exception_size}

def section(pe: dict[str, Any], name: str) -> dict[str, Any]:
    rows = [s for s in pe["sections"] if s["name"] == name]
    require(len(rows) == 1, f"expected exactly one {name} section; found {len(rows)}")
    return rows[0]

def rva_offset(pe: dict[str, Any], data: bytes, rva: int, size: int) -> int:
    require(0 <= rva <= 0xFFFFFFFF and size > 0 and rva + size <= 0x100000000, "RVA span is empty or overflows")
    hits = []
    for s in pe["sections"]:
        if rva >= s["rva"] and rva + size <= s["rva"] + s["raw_size"]:
            off = s["raw"] + rva - s["rva"]
            require(off + size <= len(data), "RVA maps beyond raw image")
            hits.append(off)
    require(len(hits) == 1, f"RVA 0x{rva:08X} does not map to exactly one raw section")
    return hits[0]

def parse_runtime_functions(pe: dict[str, Any], data: bytes) -> list[dict[str, int]]:
    pdata = section(pe, ".pdata")
    rva, size = pe["exception_rva"], pe["exception_size"]
    require(rva >= pdata["rva"] and rva + size <= pdata["rva"] + pdata["raw_size"], "exception directory escapes .pdata")
    start = rva_offset(pe, data, rva, size)
    rows = []
    for i in range(size // 12):
        off = start + i * 12
        begin, end, unwind = struct.unpack_from("<III", data, off)
        require(begin < end and unwind != 0, f"malformed RUNTIME_FUNCTION row {i}")
        if rows:
            require(rows[-1]["begin"] < begin, "RUNTIME_FUNCTION rows are not strictly ordered")
            require(rows[-1]["end"] <= begin, "RUNTIME_FUNCTION ranges overlap")
        rows.append({"index": i, "begin": begin, "end": end, "unwind": unwind, "raw": off,
                     "row_rva": rva + i * 12})
    return rows

def parse_unwind_and_handler(pe: dict[str, Any], data: bytes, unwind_rva: int) -> dict[str, Any]:
    off = rva_offset(pe, data, unwind_rva, 4)
    b0, prolog_size, count_codes, frame = data[off:off+4]
    version, flags = b0 & 7, b0 >> 3
    require(version == 1, f"unsupported UNWIND_INFO version {version}")
    require(flags == 1, f"UNWIND_INFO flags must be EHANDLER-only (1), got {flags}")
    frame_reg, frame_offset_scaled = frame & 0x0F, frame >> 4
    slot_count = (count_codes + 1) & ~1
    total_info_size = 4 + slot_count * 2 + 4
    raw = rva_offset(pe, data, unwind_rva, total_info_size)
    i = 0
    stack_delta = 0
    pushed = []
    allocs = []
    set_frame = 0
    while i < count_codes:
        opoff = raw + 4 + i * 2
        code_offset = data[opoff]
        opbyte = data[opoff+1]
        op, info = opbyte & 0x0F, opbyte >> 4
        require(code_offset <= prolog_size, "UNWIND_CODE offset exceeds prologue")
        if op == 0:  # UWOP_PUSH_NONVOL
            stack_delta += 8
            pushed.append(info)
            i += 1
        elif op == 1:  # UWOP_ALLOC_LARGE
            if info == 0:
                require(i + 1 < count_codes, "truncated UWOP_ALLOC_LARGE form 0")
                size_bytes = u16(data, opoff + 2) * 8
                i += 2
            elif info == 1:
                require(i + 2 < count_codes, "truncated UWOP_ALLOC_LARGE form 1")
                size_bytes = u32(data, opoff + 2)
                i += 3
            else:
                raise Reject("invalid UWOP_ALLOC_LARGE OpInfo")
            require(size_bytes > 0 and size_bytes % 8 == 0, "invalid large stack allocation")
            stack_delta += size_bytes
            allocs.append(size_bytes)
        elif op == 2:  # UWOP_ALLOC_SMALL
            size_bytes = info * 8 + 8
            stack_delta += size_bytes
            allocs.append(size_bytes)
            i += 1
        elif op == 3:  # UWOP_SET_FPREG
            require(info == 0, "UWOP_SET_FPREG reserved OpInfo is nonzero")
            set_frame += 1
            i += 1
        elif op == 4:  # UWOP_SAVE_NONVOL
            require(i + 1 < count_codes, "truncated UWOP_SAVE_NONVOL")
            i += 2
        elif op == 5:  # UWOP_SAVE_NONVOL_FAR
            require(i + 2 < count_codes, "truncated UWOP_SAVE_NONVOL_FAR")
            i += 3
        elif op == 8:  # UWOP_SAVE_XMM128
            require(i + 1 < count_codes, "truncated UWOP_SAVE_XMM128")
            i += 2
        elif op == 9:  # UWOP_SAVE_XMM128_FAR
            require(i + 2 < count_codes, "truncated UWOP_SAVE_XMM128_FAR")
            i += 3
        else:
            raise Reject(f"unapproved/unsupported unwind opcode {op}")
    require(set_frame == 1 and frame_reg == 5 and frame_offset_scaled == 15,
            "UNWIND_INFO must establish RBP with scaled frame offset 15")
    require(5 in pushed, "UNWIND_INFO does not restore the RBP push")
    handler_rva = u32(data, raw + 4 + slot_count * 2)
    handler_data_rva = unwind_rva + 4 + slot_count * 2 + 4
    require(handler_rva != 0, "EHANDLER RVA is null")
    return {
        "version": version, "flags": flags, "prolog_size": prolog_size, "count_codes": count_codes,
        "frame_reg": frame_reg, "frame_offset_scaled": frame_offset_scaled,
        "frame_offset_bytes": frame_offset_scaled * 16, "stack_delta": stack_delta,
        "pushed_registers": pushed, "allocations": allocs,
        "handler_rva": handler_rva, "handler_data_rva": handler_data_rva,
    }

def parse_handler_data(pe: dict[str, Any], data: bytes, handler_data_rva: int,
                       owner_begin: int, owner_end: int) -> list[dict[str, int]]:
    off = rva_offset(pe, data, handler_data_rva, 32)
    magic, version, header_size, total_size, count, entry_size, flags, begin, end, reserved = struct.unpack_from("<IHHIIHHIII", data, off)
    require(magic == 0x48454853 and version == 1 and header_size == 32 and entry_size == 32,
            "SHAR_EH_DATA_V1 magic/version/header/entry size is invalid")
    require(flags == 0 and reserved == 0 and count <= 4096, "SHAR_EH_DATA_V1 flags/reserved/count invalid")
    require(total_size == 32 + count * 32, "SHAR_EH_DATA_V1 extent is not exact")
    require(begin == owner_begin and end == owner_end and begin < end, "SHAR_EH_DATA_V1 owner range differs from .pdata")
    rva_offset(pe, data, handler_data_rva, total_size)
    rows = []
    sibling_orders: set[tuple[int, int]] = set()
    for index in range(count):
        p = off + 32 + index * 32
        pb, pe_, hb, he, filter_rva, parent, kind, scope_flags, depth, order = struct.unpack_from("<IIIIIIHHHH", data, p)
        require(owner_begin <= pb < pe_ <= owner_end, f"scope {index} protected interval escapes owner")
        require(hb < he and filter_rva == 0 and scope_flags == 0 and kind in (1, 2),
                f"scope {index} handler/filter/kind/flags invalid")
        if parent == 0xFFFFFFFF:
            require(depth == 0, f"root scope {index} has nonzero depth")
        else:
            require(parent < index, f"scope {index} parent is not an earlier row")
            par = rows[parent]
            require(par["begin"] <= pb and pe_ <= par["end"] and
                    (par["begin"], par["end"]) != (pb, pe_),
                    f"scope {index} is not strictly nested in its parent")
            require(depth == par["depth"] + 1, f"scope {index} lexical depth mismatch")
        key = (parent, order)
        require(key not in sibling_orders, f"duplicate sibling order in scope {index}")
        sibling_orders.add(key)
        rows.append({"index": index, "begin": pb, "end": pe_, "handler_begin": hb,
                     "handler_end": he, "parent": parent, "kind": kind,
                     "depth": depth, "order": order})
    return rows

def verify_bundle(pe_bytes: bytes, ledger: dict[str, Any], linkmap: dict[str, Any],
                  contract: dict[str, Any], live: dict[str, Any],
                  contract_raw: bytes, schema: dict[str, Any], c31: dict[str, Any],
                  live_schema: dict[str, Any]) -> None:
    try:
        jsonschema.validate(contract, schema)
    except jsonschema.ValidationError as exc:
        raise Reject(f"closed evidence schema rejected contract: {exc.message}") from exc
    try:
        jsonschema.validate(live, live_schema)
    except jsonschema.ValidationError as exc:
        raise Reject(f"closed live-frame schema rejected evidence: {exc.message}") from exc
    require(contract_raw and sha(contract_raw) == live.get("landing_contract_sha256"),
            "live-frame evidence is not bound to exact landing-contract bytes")
    require(c31.get("result") == "PASS_C31_CATCH_SCOPE_SELECTION" and c31.get("failed") == 0,
            "C3.1 live callback/selector regression is not a complete pass")
    require(c31.get("source_commit") == contract.get("source_commit") and
            c31.get("final_pe_sha256") == contract.get("final_pe_sha256"),
            "C3.1 callback evidence is not bound to the exact C3.2.2-A image and source head")
    require(c31.get("selected_scope_index") == 2 and c31.get("selected_function_symbol") == "CatchSiblingLow" and
            c31.get("callback_return_disposition") == "ExceptionContinueSearch" and
            c31.get("callback_entry_trap_consumed") is True and c31.get("continue_search_last_chance_observed") is True,
            "C3.1 live callback did not select CatchSiblingLow and continue search as expected")
    require(c31.get("callback_context_record_unchanged") is True and
            c31.get("dispatcher_context_record_unchanged") is True,
            "C3.1 read-only callback modified a borrowed CONTEXT record")
    require(sha(pe_bytes) == contract.get("final_pe_sha256"), "final PE SHA-256 mismatch")
    require(contract.get("source_commit") == live.get("source_commit"), "source commit differs across A evidence")
    require(contract.get("final_pe_sha256") == live.get("final_pe_sha256"), "live evidence PE hash mismatch")
    require(contract.get("milestone") == "NC.3B.4C.3.2.2-A", "wrong milestone in landing contract")
    require(contract.get("result") == "PASS_C322A_STATIC_LANDING_CONTRACT", "static landing contract did not pass")
    for key in ("api_invocation_enabled", "api_executed", "context_modified", "transfer_performed",
                "catch_code_executed", "cleanup_executed", "exception_object_lifecycle_enabled",
                "cpuid_executed", "xgetbv_executed"):
        require(contract.get(key) is False, f"forbidden state enabled in contract: {key}")
    for key in ("api_invocation_enabled", "api_executed", "transfer_performed", "cleanup_executed",
                "exception_object_lifecycle_enabled", "cpuid_executed", "xgetbv_executed"):
        require(live.get(key) is False, f"forbidden state enabled in live evidence: {key}")

    pe = parse_pe(pe_bytes)
    text = section(pe, ".text")
    pdata = section(pe, ".pdata")
    xdata = section(pe, ".xdata")
    EXEC = 0x20000000
    WRITE = 0x80000000
    READ = 0x40000000
    require(text["characteristics"] & EXEC and text["characteristics"] & READ and not text["characteristics"] & WRITE,
            ".text must be readable/executable and non-writable")
    require(not xdata["characteristics"] & WRITE, ".xdata must not be writable")
    require(int(contract["text_rva"], 16) == text["rva"] and text["raw"] == int(contract["text_raw_pointer"]),
            "evidence .text mapping differs from actual PE section table")
    rows = parse_runtime_functions(pe, pe_bytes)
    owner_begin = hexint(contract["runtime_function_begin_rva"], "runtime begin RVA")
    owner_end = hexint(contract["runtime_function_end_rva"], "runtime end RVA")
    owner_unwind = hexint(contract["unwind_info_rva"], "unwind info RVA")
    matching = [r for r in rows if r["begin"] == owner_begin and r["end"] == owner_end]
    require(len(matching) == 1, "owner does not identify exactly one final .pdata RUNTIME_FUNCTION row")
    owner = matching[0]
    require(pdata["rva"] + owner["index"] * 12 == owner["row_rva"], ".pdata row RVA arithmetic mismatch")
    require(xdata["rva"] <= owner_unwind < xdata["rva"] + xdata["raw_size"], "owner UNWIND_INFO is not in the final .xdata section")
    require(owner["index"] == contract["runtime_function_index"] and owner["unwind"] == owner_unwind,
            "runtime function index/unwind RVA does not match raw .pdata")
    require(owner_begin == hexint(contract["owner_begin_rva"], "owner begin RVA") and
            owner_end == hexint(contract["owner_end_rva"], "owner end RVA"),
            "owner RVA does not match compiler ownership evidence")
    require(owner_begin == text["rva"] + contract["owner_code_start_offset"] and
            owner_end == text["rva"] + contract["owner_code_end_offset"],
            "owner .pdata range does not match exact ownership-ledger code offsets")

    functions = ledger.get("functions")
    require(isinstance(functions, list), "ownership ledger functions array is missing")
    owners = [x for x in functions if x.get("symbol") == contract["owner_symbol"] and
              x.get("function_id") == contract["owner_function_id"]]
    catches = [x for x in functions if x.get("symbol") == contract["selected_catch_symbol"] and
               x.get("function_id") == contract["selected_catch_function_id"]]
    require(len(owners) == 1 and len(catches) == 1, "owner or selected catch is not uniquely compiler-owned")
    owner_fn, catch_fn = owners[0], catches[0]
    for field in ("code_start_offset", "code_end_offset", "prologue_end_offset", "normal_epilogue_start_offset",
                  "total_stack_delta_bytes"):
        if field in owner_fn:
            require(int(owner_fn[field]) == int({
                "code_start_offset": contract["owner_code_start_offset"],
                "code_end_offset": contract["owner_code_end_offset"],
                "prologue_end_offset": contract["owner_prologue_end_offset"],
                "normal_epilogue_start_offset": contract["owner_normal_epilogue_start_offset"],
                "total_stack_delta_bytes": contract["owner_total_stack_delta_bytes"],
            }[field]), f"ownership ledger {field} differs from contract")
    catch_begin = text["rva"] + int(catch_fn["code_start_offset"])
    catch_end = text["rva"] + int(catch_fn["code_end_offset"])
    require(catch_begin == hexint(contract["selected_catch_begin_rva"], "selected catch begin") and
            catch_end == hexint(contract["selected_catch_end_rva"], "selected catch end"),
            "selected catch range differs from compiler ownership ledger")
    catch_runtime = [r for r in rows if r["begin"] == catch_begin and r["end"] == catch_end]
    require(len(catch_runtime) == 1, "selected catch is not exactly one final .pdata runtime function")
    require(contract["selected_catch_symbol"] == "CatchSiblingLow" and contract["selected_scope_index"] == 2,
            "controlled C3.1 fixture did not select the accepted maximum-depth/minimum-order catch")

    linked = [x for x in linkmap.get("functions", []) if x.get("function_id") == contract["owner_function_id"]]
    require(len(linked) == 1, "owner has no unique unwind link-map record")
    link = linked[0]
    require(int(link.get("begin_rva", -1)) == owner_begin and int(link.get("end_rva", -1)) == owner_end and
            int(link.get("unwind_rva", -1)) == owner_unwind, "unwind link-map range differs from final .pdata")
    require(int(link.get("handler_flags", -1)) == 1 and link.get("handler_symbol") == "SharnouSehPersonality" and
            int(link.get("handler_rva", -1)) == hexint(contract["language_handler_rva"], "language handler RVA"),
            "link-map EHANDLER identity/flags mismatch")
    unwind = parse_unwind_and_handler(pe, pe_bytes, owner_unwind)
    handler_rva = hexint(contract["language_handler_rva"], "handler RVA")
    require(text["rva"] <= handler_rva < text["rva"] + text["raw_size"], "language handler RVA is not in the final executable .text section")
    handler_raw = rva_offset(pe, pe_bytes, handler_rva, 7)
    require(pe_bytes[handler_raw:handler_raw+7] == bytes.fromhex("b801000000ccc3"),
            "C3.1 observer personality bytes differ from the frozen MOV EAX,1 / INT3 / RET sequence")
    require(unwind["flags"] == 1 and unwind["handler_rva"] == handler_rva,
            "raw UNWIND_INFO EHANDLER does not match the approved personality")
    require(unwind["frame_reg"] == contract["frame_register"] and
            unwind["frame_offset_bytes"] == contract["frame_register_offset_bytes"],
            "raw UNWIND_INFO frame register contract differs from report")
    prologue_ops = owner_fn.get("prologue_operations")
    require(isinstance(prologue_ops, list), "ownership ledger prologue operation list is missing")
    pushes = [x for x in prologue_ops if x.get("kind") == "push_nonvol" and x.get("register") == "RBP"]
    allocations = [x for x in prologue_ops if x.get("kind") == "alloc_stack"]
    frame_sets = [x for x in prologue_ops if x.get("kind") == "set_frame_pointer" and x.get("register") == "RBP"]
    require(len(pushes) == len(allocations) == len(frame_sets) == 1, "owner must have one RBP push, one fixed allocation and one RBP frame assignment")
    push = pushes[0]; allocation = allocations[0]; frame_set = frame_sets[0]
    require(int(push.get("instruction_start", -1)) == 0 and int(push.get("instruction_end", -1)) == 1 and
            int(allocation.get("immediate", -1)) == 4448 and
            int(allocation.get("instruction_start", -1)) == int(contract["owner_stack_allocation_offset"]) and
            int(frame_set.get("immediate", -1)) == 240 and
            int(frame_set.get("instruction_start", -1)) == int(contract["owner_frame_register_assignment_offset"]),
            "owner prologue operations do not match the frozen 4448-byte/RBP+240 frame layout")
    owner_text = text["raw"] + int(owner_fn["code_start_offset"])
    require(pe_bytes[owner_text] == 0x55, "raw owner prologue does not push RBP at function entry")
    alloc_off = rva_offset(pe, pe_bytes, owner_begin + int(contract["owner_stack_allocation_offset"]), 7)
    alloc_bytes = pe_bytes[alloc_off:alloc_off+7]
    require(alloc_bytes.hex() == contract["owner_stack_allocation_bytes_hex"] == "4881ec60110000" and
            alloc_bytes[:3] == bytes.fromhex("4881ec") and struct.unpack_from("<I", alloc_bytes, 3)[0] == 4448,
            "raw prologue stack allocation is not SUB RSP, 4448")
    frame_off = rva_offset(pe, pe_bytes, owner_begin + int(contract["owner_frame_register_assignment_offset"]), 8)
    frame_bytes = pe_bytes[frame_off:frame_off+8]
    require(frame_bytes.hex() == contract["owner_frame_register_assignment_bytes_hex"] == "488dac24f0000000",
            "raw prologue does not establish RBP = RSP + 240")
    require(contract["owner_establisher_frame_relation"] == "RBP" and
            contract["owner_fixed_allocation_base_relation"] == "RBP_MINUS_240" and
            int(contract["owner_fixed_allocation_base_delta_from_establisher_frame"]) == -240 and
            contract["owner_frame_register_assignment_offset"] < contract["owner_prologue_end_offset"] and
            contract["owner_stack_allocation_offset"] < contract["owner_prologue_end_offset"],
            "owner EstablisherFrame must be the RBP frame-register value; RBP-240 is only the low fixed-allocation address")
    require(unwind["prolog_size"] == contract["owner_prologue_end_offset"] - contract["owner_code_start_offset"],
            "UNWIND_INFO prologue length differs from final code ownership record")
    require(unwind["stack_delta"] == contract["owner_total_stack_delta_bytes"] and unwind["stack_delta"] % 16 == 8,
            "raw UNWIND_INFO stack delta does not reproduce the owner alignment invariant")
    body_rsp_mod16 = (8 - unwind["stack_delta"]) % 16
    require(body_rsp_mod16 == 0 and contract["expected_body_rsp_mod16"] == 0,
            "owner fixed-allocation base is not proven 16-byte aligned")

    handler_data = parse_handler_data(pe, pe_bytes, unwind["handler_data_rva"], owner_begin, owner_end)
    idx = int(contract["selected_scope_index"])
    require(idx < len(handler_data), "selected scope index is outside the final SHAR_EH_DATA_V1 table")
    selected = handler_data[idx]
    control_pc_rva = hexint(c31.get("dispatcher_control_pc_rva"), "C3.1 live dispatcher ControlPc RVA")
    require(selected["begin"] <= control_pc_rva < selected["end"],
            "live C3.1 RaiseException ControlPc is outside the selected catch scope interval")
    require(selected["kind"] == 1 and selected["handler_begin"] == catch_begin and selected["handler_end"] == catch_end,
            "selected scope is not the exact compiler-owned CatchSiblingLow catch")
    landing_rva = hexint(contract["landing_rva"], "landing RVA")
    target_ip_rva = hexint(contract["target_ip_rva"], "TargetIp RVA")
    require(landing_rva == target_ip_rva, "TargetIp does not equal the emitted owner-local landing RVA")
    landing_offset = int(contract["landing_offset"])
    landing_end_offset = landing_offset + 24
    require(landing_offset >= int(contract["owner_prologue_end_offset"]) and
            landing_end_offset == int(contract["owner_normal_epilogue_start_offset"]) and
            landing_end_offset <= int(contract["owner_code_end_offset"]),
            "landing is not strictly after prologue and immediately before owner normal epilogue")
    require(landing_rva == text["rva"] + landing_offset, "landing RVA does not map from final .text code offset")
    require(owner_begin < landing_rva and landing_rva + 24 <= owner_end, "landing block is outside target frame .pdata range")
    require(landing_rva != catch_begin, "TargetIp incorrectly points at the separately owned catch function entry")
    for scope in handler_data:
        require(not (landing_rva < scope["end"] and landing_rva + 24 > scope["begin"]),
                f"landing block overlaps protected scope {scope['index']} (CATCH/CLEANUP)")
    landing_file = rva_offset(pe, pe_bytes, landing_rva, 24)
    actual_block = pe_bytes[landing_file:landing_file+24]
    require(actual_block.hex() == contract["landing_block_bytes_hex"], "landing block hex differs from raw final PE bytes")
    require(actual_block[0] == 0xCC, "landing entry is not the exact INT3 continuation sentinel")
    require(actual_block[1:5] == bytes.fromhex("4883ec20"), "landing does not reserve exactly 32 bytes of shadow space")
    require(actual_block[5] == 0xB9 and struct.unpack_from("<I", actual_block, 6)[0] == 0x322A0001,
            "landing catch argument immediate is not the frozen C3.2.2-A value")
    require(actual_block[10] == 0xE8, "landing catch transfer is not a direct rel32 CALL")
    catch_disp = i32(actual_block, 11)
    catch_call_offset = landing_offset + 10
    call_target_offset = catch_call_offset + 5 + catch_disp
    require(call_target_offset == int(catch_fn["code_start_offset"]), "landing direct call does not target exact selected catch entry")
    require(actual_block[15:19] == bytes.fromhex("4883c420") and actual_block[19] == 0xE9,
            "landing does not restore its 32-byte call area and branch to common epilogue")
    exit_disp = i32(actual_block, 20)
    landing_exit_target = landing_offset + 24 + exit_disp
    require(landing_exit_target == int(contract["normal_epilogue_offset"]) == int(contract["owner_normal_epilogue_start_offset"]),
            "landing path does not rejoin the ordinary owner epilogue")
    branch_offset = int(contract["branch_around_offset"])
    require(branch_offset + 5 == landing_offset, "ordinary control-flow branch is not immediately before landing block")
    branch_file = rva_offset(pe, pe_bytes, text["rva"] + branch_offset, 5)
    branch_bytes = pe_bytes[branch_file:branch_file+5]
    require(branch_bytes.hex() == contract["branch_around_bytes_hex"] and branch_bytes[0] == 0xE9,
            "ordinary-flow branch-around bytes differ from final PE")
    branch_target = branch_offset + 5 + i32(branch_bytes, 1)
    require(branch_target == int(contract["normal_epilogue_offset"]),
            "ordinary execution can fall through into the landing block")
    require(int(contract["landing_call_offset"]) == catch_call_offset and
            hexint(contract["landing_call_rva"], "landing call RVA") == text["rva"] + catch_call_offset,
            "landing callsite offset/RVA metadata mismatch")
    require(int(contract["call_stack_allocation_bytes"]) == 32 and
            int(contract["callsite_pre_call_rsp_mod16"]) == 0 and
            int(contract["expected_body_rsp_mod16"]) == 0,
            "landing Windows x64 call-site stack/shadow-space contract is invalid")

    require(live.get("milestone") == "NC.3B.4C.3.2.2-A-LIVE-FRAME", "wrong live-frame evidence milestone")
    require(live.get("result") == "PASS_C322A_LIVE_FRAME_BINDING", "live callback frame binding did not pass")
    require(live.get("callback_observation_count") == 1, "live callback must be observed exactly once")
    require(int(live.get("process_id", 0)) > 0 and int(live.get("thread_id", 0)) > 0, "live callback process/thread identity is missing")
    require(live.get("target_frame_source") == "LIVE_DISPATCHER_CONTEXT_ESTABLISHER_FRAME",
            "TargetFrame is not bound to live DispatcherContext.EstablisherFrame")
    require(live.get("context_record_source") == "CALLBACK_ARGUMENT_R8",
            "ContextRecord is not bound to the actual callback third argument in R8")
    live_base = hexint(live.get("image_base_hex"), "live image base")
    live_frame = hexint(live.get("establisher_frame_hex"), "live EstablisherFrame")
    active_entry = hexint(live.get("dispatcher_function_entry_hex"), "live DispatcherContext.FunctionEntry")
    active_entry_rva = hexint(live.get("dispatcher_function_entry_rva"), "live DispatcherContext.FunctionEntry row RVA")
    target_absolute = hexint(live.get("target_ip_absolute_hex"), "live TargetIp")
    require(live_base <= 0xFFFFFFFFFFFFFFFF and live_base + landing_rva <= 0xFFFFFFFFFFFFFFFF,
            "live image-base plus TargetIp RVA overflows the AMD64 address width")
    require(active_entry_rva == owner["row_rva"] and active_entry == live_base + owner["row_rva"],
            "live DispatcherContext.FunctionEntry is not the exact target owner .pdata RUNTIME_FUNCTION row")
    require(hexint(live.get("target_frame_establisher_frame_hex"), "recorded target-frame EstablisherFrame") == live_frame,
            "TargetFrame evidence does not preserve the exact live DispatcherContext.EstablisherFrame")
    fixed_low = hexint(live.get("target_frame_fixed_allocation_low_hex"), "fixed allocation low address")
    shadow_begin = hexint(live.get("landing_shadow_space_begin_hex"), "landing shadow-space begin")
    shadow_end = hexint(live.get("landing_shadow_space_end_hex"), "landing shadow-space end")
    expected_landing_rsp = hexint(live.get("expected_landing_rsp_hex"), "expected landing RSP")
    require(live.get("landing_stack_base_source") == "TARGET_FRAME_ESTABLISHER_FRAME_MINUS_32" and
            live.get("expected_landing_rsp_equals_establisher_frame") is False and
            int(live.get("expected_landing_rsp_from_establisher_frame_bytes", 0)) == -32 and
            expected_landing_rsp == live_frame - 32 and
            int(live.get("expected_landing_rsp_mod16", -1)) == 0,
            "landing post-unwind RSP is not bound to the measured EstablisherFrame-32 continuation convention")
    require(live_frame >= unwind["frame_offset_bytes"] and
            fixed_low == live_frame - unwind["frame_offset_bytes"] and
            shadow_begin == live_frame - 64 and shadow_end == live_frame - 32 and
            fixed_low <= shadow_begin < shadow_end <= live_frame and
            shadow_begin % 16 == 0 and shadow_end % 16 == 0,
            "landing call shadow-space interval is not aligned and wholly inside the target frame's fixed allocation")
    require(contract.get("owner_establisher_frame_relation") == "RBP" and
            contract.get("owner_fixed_allocation_base_relation") == "RBP_MINUS_240" and
            int(contract.get("owner_fixed_allocation_base_delta_from_establisher_frame", 0)) == -240,
            "static owner prologue does not distinguish the RBP EstablisherFrame from the lower fixed-allocation base")
    require(contract.get("landing_rsp_equals_establisher_frame") is False and
            contract.get("landing_stack_base_source") == "TARGET_FRAME_ESTABLISHER_FRAME_MINUS_32" and
            int(contract.get("landing_rsp_from_establisher_frame_bytes", 0)) == -32 and
            int(contract.get("landing_shadow_space_bytes", 0)) == 32 and
            int(contract.get("landing_shadow_space_begin_delta_from_establisher_frame", 0)) == -64 and
            int(contract.get("landing_shadow_space_end_delta_from_establisher_frame", 0)) == -32 and
            contract.get("landing_shadow_space_within_fixed_allocation") is True and
            64 <= unwind["frame_offset_bytes"],
            "landing RSP/shadow-space reservation is not contained within the fixed allocation below the target-frame EstablisherFrame")
    require(live_frame % 16 == 0 and int(live.get("establisher_frame_mod16", -1)) == 0,
            "live target frame allocation base is not 16-byte aligned")
    require(hexint(live.get("target_ip_rva"), "live TargetIp RVA") == landing_rva and
            target_absolute == live_base + landing_rva and
            owner_begin < landing_rva < owner_end,
            "live TargetIp is not the owner-local continuation address")
    require(live.get("target_ip_is_owner_local") is True and live.get("target_ip_is_selected_handler_entry") is False,
            "live TargetIp ownership classification is invalid")
    require(live.get("callback_context_unmodified") is True and live.get("dispatcher_context_unmodified") is True,
            "C3.1 observation modified a borrowed CONTEXT record")

def load_bundle():
    pe_bytes = DLL.read_bytes()
    ledger, _ = read_json(LEDGER_PATH)
    linkmap, _ = read_json(LINKMAP_PATH)
    contract, contract_raw = read_json(CONTRACT_PATH)
    live, _ = read_json(LIVE_PATH)
    schema, _ = read_json(SCHEMA_PATH)
    live_schema, _ = read_json(ROOT / "Schemas" / "NC3B" / "NC3B4C322A-LiveFrame-Evidence-v1.schema.json")
    c31, _ = read_json(C31_PATH)
    return pe_bytes, ledger, linkmap, contract, live, contract_raw, schema, c31, live_schema

def run_negative_tests(bundle: tuple[Any, ...]) -> int:
    pe0, ledger0, link0, con0, live0, raw0, schema, c31, live_schema = bundle
    cases: list[tuple[str, Any]] = []

    def contract_case(name: str, mutate: Any) -> None:
        p, l, m, c, v = copy.deepcopy((pe0, ledger0, link0, con0, live0))
        mutate(c, p, l, m, v)
        cases.append((name, (p, l, m, c, v)))

    def pe_case(name: str, mutate: Any) -> None:
        def apply(c: dict[str, Any], p: bytes, l: Any, m: Any, v: Any) -> None:
            buf = bytearray(p)
            mutate(buf, c, l, m, v)
            cases.append((name, (bytes(buf), l, m, c, v)))
        contract_case(name, apply)

    contract_case("TargetIp differs from landing RVA", lambda c,p,l,m,v: c.__setitem__("target_ip_rva", "0x00001000"))
    contract_case("TargetIp points to selected catch function entry", lambda c,p,l,m,v: (c.__setitem__("landing_rva", c["selected_catch_begin_rva"]), c.__setitem__("target_ip_rva", c["selected_catch_begin_rva"])))
    contract_case("landing is inside owner prologue", lambda c,p,l,m,v: c.__setitem__("landing_offset", c["owner_prologue_end_offset"] - 1))
    contract_case("landing begins in owner epilogue", lambda c,p,l,m,v: (c.__setitem__("landing_offset", c["owner_normal_epilogue_start_offset"]), c.__setitem__("landing_rva", "0x00001000"), c.__setitem__("target_ip_rva", "0x00001000")))
    contract_case("selected catch symbol substitution", lambda c,p,l,m,v: c.__setitem__("selected_catch_symbol", "CatchSiblingHigh"))
    contract_case("owner function identity substitution", lambda c,p,l,m,v: c.__setitem__("owner_function_id", "forged-owner"))
    contract_case("stale PE SHA-256", lambda c,p,l,m,v: c.__setitem__("final_pe_sha256", "0" * 64))
    contract_case("forbidden API invocation flag", lambda c,p,l,m,v: c.__setitem__("api_executed", True))
    contract_case("cleanup enabled", lambda c,p,l,m,v: c.__setitem__("cleanup_executed", True))
    contract_case("live TargetFrame pointer substitution", lambda c,p,l,m,v: v.__setitem__("target_frame_source", "RECONSTRUCTED_FROM_RSP"))
    contract_case("ContextRecord pointer provenance substitution", lambda c,p,l,m,v: v.__setitem__("context_record_source", "DISPATCHER_CONTEXT_FIELD"))
    contract_case("target-frame EstablisherFrame evidence substitution", lambda c,p,l,m,v: v.__setitem__("target_frame_establisher_frame_hex", "0x0000000000000000"))
    contract_case("wrong EstablisherFrame register relation", lambda c,p,l,m,v: c.__setitem__("owner_establisher_frame_relation", "RBP_MINUS_240"))
    contract_case("wrong fixed-allocation low relation", lambda c,p,l,m,v: c.__setitem__("owner_fixed_allocation_base_relation", "RBP"))
    contract_case("fixed allocation lower bound substitution", lambda c,p,l,m,v: v.__setitem__("target_frame_fixed_allocation_low_hex", "0x0000000000000000"))
    contract_case("landing shadow-space begin substitution", lambda c,p,l,m,v: v.__setitem__("landing_shadow_space_begin_hex", "0x0000000000000000"))
    contract_case("landing RSP incorrectly equals EstablisherFrame", lambda c,p,l,m,v: v.__setitem__("expected_landing_rsp_equals_establisher_frame", True))
    contract_case("landing RSP target-frame bias changed", lambda c,p,l,m,v: v.__setitem__("expected_landing_rsp_from_establisher_frame_bytes", -16))
    contract_case("landing shadow-space end changed", lambda c,p,l,m,v: c.__setitem__("landing_shadow_space_end_delta_from_establisher_frame", 0))
    contract_case("live frame misalignment", lambda c,p,l,m,v: v.__setitem__("establisher_frame_mod16", 8))
    contract_case("live .pdata FunctionEntry row substitution", lambda c,p,l,m,v: v.__setitem__("dispatcher_function_entry_rva", "0x00001000"))
    contract_case("live absolute FunctionEntry pointer substitution", lambda c,p,l,m,v: v.__setitem__("dispatcher_function_entry_hex", "0x0000000140001000"))
    contract_case("live absolute TargetIp mismatch", lambda c,p,l,m,v: v.__setitem__("target_ip_absolute_hex", "0x0000000140001000"))
    contract_case("duplicate callback observation", lambda c,p,l,m,v: v.__setitem__("callback_observation_count", 2))

    def patch_and_refresh(mutator: Any) -> Any:
        p, l, m, c, v, c31_case = copy.deepcopy((pe0, ledger0, link0, con0, live0, c31))
        buf = bytearray(p)
        mutator(buf, c, l, m, v)
        digest = sha(bytes(buf))
        c["final_pe_sha256"] = digest
        v["final_pe_sha256"] = digest
        c31_case["final_pe_sha256"] = digest
        import json as _json
        raw = (_json.dumps(c, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
        v["landing_contract_sha256"] = sha(raw)
        return (bytes(buf), l, m, c, v, raw, c31_case)

    pe, led, link, con, live, raw, c31_case = patch_and_refresh(
        lambda b,c,l,m,v: b.__setitem__(rva_offset(parse_pe(pe0), pe0, hexint(c["landing_rva"], "landing RVA"), 1), 0x90))
    cases.append(("landing sentinel byte replaced", (pe, led, link, con, live, raw, c31_case)))
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(
        lambda b,c,l,m,v: b.__setitem__(rva_offset(parse_pe(pe0), pe0, hexint(c["landing_rva"], "landing RVA") + 4, 1), 0x18))
    cases.append(("landing shadow-space size changed", (pe, led, link, con, live, raw, c31_case)))
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(
        lambda b,c,l,m,v: b.__setitem__(rva_offset(parse_pe(pe0), pe0, hexint(c["landing_rva"], "landing RVA") + 10, 1), 0x90))
    cases.append(("landing call opcode replaced", (pe, led, link, con, live, raw, c31_case)))
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(
        lambda b,c,l,m,v: b.__setitem__(rva_offset(parse_pe(pe0), pe0, hexint(c["landing_rva"], "landing RVA") + 19, 1), 0x90))
    cases.append(("landing epilogue join opcode replaced", (pe, led, link, con, live, raw, c31_case)))
    def branch_disp_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        text_section = section(pinfo, ".text")
        at = rva_offset(pinfo, pe0, text_section["rva"] + int(c["branch_around_offset"]), 5)
        buf[at+1] ^= 0x01
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(branch_disp_mutator)
    cases.append(("branch-around displacement corrupted", (pe, led, link, con, live, raw, c31_case)))

    def flags_mutator(flag_value: int):
        def inner(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
            pinfo = parse_pe(pe0)
            off = rva_offset(pinfo, pe0, hexint(c["unwind_info_rva"], "unwind RVA"), 1)
            buf[off] = (buf[off] & 7) | (flag_value << 3)
        return inner
    for flag_value, label in ((3, "UNW_FLAG_UHANDLER admitted"), (5, "UNW_FLAG_CHAININFO admitted")):
        pe, led, link, con, live, raw, c31_case = patch_and_refresh(flags_mutator(flag_value))
        cases.append((label, (pe, led, link, con, live, raw, c31_case)))

    def frame_offset_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        off = rva_offset(parse_pe(pe0), pe0, hexint(c["unwind_info_rva"], "unwind RVA"), 4)
        buf[off+3] = (buf[off+3] & 0x0F) | (14 << 4)
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(frame_offset_mutator)
    cases.append(("UNWIND_INFO frame offset changed", (pe, led, link, con, live, raw, c31_case)))

    def raw_frame_assignment_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        owner_begin_rva = hexint(c["runtime_function_begin_rva"], "owner begin RVA")
        off = rva_offset(pinfo, pe0, owner_begin_rva + int(c["owner_frame_register_assignment_offset"]), 8)
        buf[off+4] ^= 0x01
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(raw_frame_assignment_mutator)
    cases.append(("raw LEA RBP frame offset changed", (pe, led, link, con, live, raw, c31_case)))

    def raw_stack_allocation_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        owner_begin_rva = hexint(c["runtime_function_begin_rva"], "owner begin RVA")
        off = rva_offset(pinfo, pe0, owner_begin_rva + int(c["owner_stack_allocation_offset"]), 7)
        buf[off+3] ^= 0x08
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(raw_stack_allocation_mutator)
    cases.append(("raw SUB RSP allocation changed", (pe, led, link, con, live, raw, c31_case)))

    def write_text_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        t = section(pinfo, ".text")
        struct.pack_into("<I", buf, t["header_offset"]+36, t["characteristics"] | 0x80000000)
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(write_text_mutator)
    cases.append(("writable executable landing section", (pe, led, link, con, live, raw, c31_case)))

    def cleanup_overlap_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        row = next(x for x in parse_runtime_functions(pinfo, pe0)
                   if x["begin"] == hexint(c["runtime_function_begin_rva"], "begin"))
        ui = parse_unwind_and_handler(pinfo, pe0, row["unwind"])
        hd = rva_offset(pinfo, pe0, ui["handler_data_rva"], 32)
        _,_,_,_,count,_,_,_,_,_ = struct.unpack_from("<IHHIIHHIII", pe0, hd)
        cleanup = None
        for i in range(count):
            at = hd+32+i*32
            kind = u16(pe0, at+24)
            if kind == 2:
                cleanup=at
                break
        require(cleanup is not None, "negative cleanup-overlap fixture could not find metadata row")
        struct.pack_into("<I", buf, cleanup+4, hexint(c["landing_rva"], "landing RVA") + 1)
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(cleanup_overlap_mutator)
    cases.append(("landing overlaps cleanup metadata", (pe, led, link, con, live, raw, c31_case)))

    def duplicate_owner_row_mutator(buf: bytearray, c: dict[str, Any], l: Any, m: Any, v: Any) -> None:
        pinfo = parse_pe(pe0)
        ddir = pinfo["opt"] + 112 + 3*8
        old_size = u32(pe0, ddir+4)
        pdata = section(pinfo, ".pdata")
        require(old_size + 12 <= pdata["raw_size"], "negative duplicate-row fixture lacks .pdata padding")
        start = rva_offset(pinfo, pe0, pinfo["exception_rva"], old_size)
        owner = next(x for x in parse_runtime_functions(pinfo, pe0) if x["begin"] == hexint(c["runtime_function_begin_rva"], "begin"))
        buf[start+old_size:start+old_size+12] = pe0[owner["raw"]:owner["raw"]+12]
        struct.pack_into("<I", buf, ddir+4, old_size+12)
    pe, led, link, con, live, raw, c31_case = patch_and_refresh(duplicate_owner_row_mutator)
    cases.append(("duplicate .pdata owner row", (pe, led, link, con, live, raw, c31_case)))

    rejected = 0
    for name, case in cases:
        if len(case) == 5:
            p, l, m, c, v = case
            raw = raw0
            c31_case = c31
        elif len(case) == 6:
            p, l, m, c, v, raw = case
            c31_case = c31
        else:
            p, l, m, c, v, raw, c31_case = case
        try:
            verify_bundle(p, l, m, c, v, raw, schema, c31_case, live_schema)
        except (Reject, jsonschema.ValidationError, KeyError, TypeError, ValueError):
            rejected += 1
        else:
            raise Reject(f"negative corpus unexpectedly accepted: {name}")
    require(rejected == len(cases), f"negative corpus rejected {rejected}/{len(cases)} cases")
    return rejected

def main() -> int:
    try:
        bundle = load_bundle()
        verify_bundle(*bundle)
        expected = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "")
        if expected:
            require(bundle[3].get("source_commit") == expected.lower(), "contract source commit differs from exact workflow head")
        git_head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"],
                                  check=True, capture_output=True, text=True).stdout.strip().lower()
        require(bundle[3].get("source_commit") == git_head, "contract is not bound to checked-out exact HEAD")
        negatives = run_negative_tests(bundle)
        print(f"C3.2.2-A independent verification: PASS; raw PE contract PASS; live frame binding PASS; negative profiles rejected={negatives}; RtlUnwindEx invocation=DISABLED")
        return 0
    except (Reject, OSError, subprocess.CalledProcessError, KeyError, TypeError, ValueError, jsonschema.ValidationError) as exc:
        print(f"C3.2.2-A independent verification: FAIL: {exc}", file=sys.stderr)
        return 1

if __name__ == "__main__":
    raise SystemExit(main())
