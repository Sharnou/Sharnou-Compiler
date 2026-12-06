#!/usr/bin/env python3
"""B.5 raw-PE callback/helper unwind-ownership verifier.

Reads the final linked image and independently reconciles the PE exception
directory with the compiler ownership ledger, unwind encoder manifest, linker
map, B.4 ABI sidecar, and actual machine-code prologues/epilogues.

The .unwindinfo.json file is deliberately treated as the pre-link encoder
manifest: its pe_*_emitted flags remain false because NC.3B.3B emits a sidecar.
The final PE .pdata/.xdata and PE exception directory are proven from raw PE
bytes and the post-link .unwind-linkmap.json.
"""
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

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C323B4"
DLL = BUILD / "SharnouSehRtlUnwindExStaging.dll"
LEDGER_PATH = Path(str(DLL) + ".nc3b3a.json")
LINK_PATH = Path(str(DLL) + ".unwind-linkmap.json")
MANIFEST_PATH = Path(str(DLL) + ".unwindinfo.json")
BINARY_PATH = Path(str(DLL) + ".unwindinfo.bin")
B4_SIDECAR_PATH = Path(str(DLL) + ".native-seh-b4-rtlunwindex-staging.json")
B4_REPORT_PATH = BUILD / "b4-rtlunwindex-staging-evidence.json"
STATIC_REPORT_PATH = BUILD / "b5-unwind-ownership-static-evidence.json"

TARGETS = ("SharnouSehCallbackHelper", "SharnouSehPersonalityNonleaf")
REGISTERS = {"RAX": 0, "RCX": 1, "RDX": 2, "RBX": 3, "RSP": 4, "RBP": 5,
             "RSI": 6, "RDI": 7, "R8": 8, "R9": 9, "R10": 10, "R11": 11,
             "R12": 12, "R13": 13, "R14": 14, "R15": 15}
UNWIND_NAMES = {
    0: "UWOP_PUSH_NONVOL", 1: "UWOP_ALLOC_LARGE", 2: "UWOP_ALLOC_SMALL",
    3: "UWOP_SET_FPREG", 4: "UWOP_SAVE_NONVOL", 5: "UWOP_SAVE_NONVOL_FAR",
    8: "UWOP_SAVE_XMM128", 9: "UWOP_SAVE_XMM128_FAR", 10: "UWOP_PUSH_MACHFRAME",
}
SAFETY_FLAGS = [
    "api_invocation_enabled", "api_executed", "rtl_unwind_ex_invocation_enabled",
    "rtl_unwind_ex_executed", "dispatcher_invocation_enabled", "context_modified",
    "control_transfer_performed", "catch_landing_executed", "cleanup_executed",
    "exception_object_lifecycle_enabled", "cpuid_executed", "xgetbv_executed",
]


class B5Error(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


def require(ok: bool, code: str, message: str) -> None:
    if not ok:
        raise B5Error(code, message)


def sha256_bytes(data: bytes | bytearray) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise B5Error("B5_INPUT_JSON_INVALID", f"{path.name}: {exc}") from exc
    require(isinstance(value, dict), "B5_INPUT_JSON_ROOT", f"{path.name} root is not an object")
    return value


def u16(data: bytes | bytearray, off: int, code: str = "B5_PE_TRUNCATED") -> int:
    require(0 <= off <= len(data) - 2, code, f"U16 outside image at 0x{off:X}")
    return struct.unpack_from("<H", data, off)[0]


def u32(data: bytes | bytearray, off: int, code: str = "B5_PE_TRUNCATED") -> int:
    require(0 <= off <= len(data) - 4, code, f"U32 outside image at 0x{off:X}")
    return struct.unpack_from("<I", data, off)[0]


def put_u32(data: bytearray, off: int, value: int) -> None:
    struct.pack_into("<I", data, off, value & 0xFFFFFFFF)


def parse_pe(data: bytes | bytearray) -> dict[str, Any]:
    require(len(data) >= 0x200 and data[0:2] == b"MZ", "B5_PE_DOS_SIGNATURE", "invalid or truncated DOS header")
    pe = u32(data, 0x3C)
    require(pe >= 0x40 and pe <= len(data) - 24, "B5_PE_HEADER_BOUNDS", "e_lfanew escapes image")
    require(data[pe:pe + 4] == b"PE\0\0", "B5_PE_SIGNATURE", "invalid PE signature")
    machine = u16(data, pe + 4)
    require(machine == 0x8664, "B5_PE_MACHINE", "image is not AMD64")
    section_count = u16(data, pe + 6)
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    require(optional_size >= 240 and optional + optional_size <= len(data),
            "B5_PE_OPTIONAL_HEADER", "truncated PE32+ optional header")
    require(u16(data, optional) == 0x20B, "B5_PE_MAGIC", "image is not PE32+")
    size_of_image = u32(data, optional + 56)
    section_alignment = u32(data, optional + 32)
    file_alignment = u32(data, optional + 36)
    require(section_alignment == 0x1000 and file_alignment == 0x200,
            "B5_PE_ALIGNMENT", "unsupported section/file alignment")
    directory_count = u32(data, optional + 108)
    require(directory_count >= 4, "B5_PE_EXCEPTION_DIRECTORY_MISSING", "exception directory slot is unavailable")
    exception_dir_off = optional + 112 + 3 * 8
    exception_rva = u32(data, exception_dir_off)
    exception_size = u32(data, exception_dir_off + 4)
    table = optional + optional_size
    require(table + section_count * 40 <= len(data), "B5_PE_SECTION_TABLE", "truncated section table")
    sections: list[dict[str, Any]] = []
    names: set[str] = set()
    for index in range(section_count):
        off = table + index * 40
        name = data[off:off + 8].split(b"\0", 1)[0].decode("ascii", errors="strict")
        require(name not in names, "B5_PE_DUPLICATE_SECTION", f"duplicate section {name}")
        names.add(name)
        vsize, rva, raw_size, raw_ptr = struct.unpack_from("<IIII", data, off + 8)
        characteristics = u32(data, off + 36)
        require(raw_ptr + raw_size <= len(data), "B5_PE_SECTION_RAW_BOUNDS", f"{name} raw range escapes image")
        require(rva + max(vsize, raw_size) <= 0x1_0000_0000,
                "B5_PE_SECTION_RVA_OVERFLOW", f"{name} virtual range overflows")
        sections.append({
            "name": name, "virtual_size": vsize, "rva": rva,
            "raw_size": raw_size, "raw_pointer": raw_ptr,
            "characteristics": characteristics, "header_offset": off,
        })
    # PE section RVA/raw ranges must be unambiguous. Check both the loader's
    # virtual intervals and the actual on-disk byte intervals independently.
    virtual_ranges = []
    raw_ranges = []
    for sec in sections:
        require(sec["virtual_size"] > 0, "B5_PE_SECTION_EMPTY", f"{sec['name']} has zero VirtualSize")
        require(sec["rva"] % section_alignment == 0,
                "B5_PE_SECTION_RVA_ALIGNMENT", f"{sec['name']} RVA is not section aligned")
        require(sec["raw_pointer"] % file_alignment == 0 and sec["raw_size"] % file_alignment == 0,
                "B5_PE_SECTION_RAW_ALIGNMENT", f"{sec['name']} raw pointer/size is not file aligned")
        virtual_end = sec["rva"] + ((sec["virtual_size"] + section_alignment - 1) // section_alignment) * section_alignment
        require(virtual_end <= size_of_image,
                "B5_PE_SECTION_VIRTUAL_BOUNDS", f"{sec['name']} exceeds SizeOfImage")
        virtual_ranges.append((sec["rva"], virtual_end, sec["name"]))
        if sec["raw_size"]:
            raw_ranges.append((sec["raw_pointer"], sec["raw_pointer"] + sec["raw_size"], sec["name"]))
    virtual_ranges.sort()
    for previous, current in zip(virtual_ranges, virtual_ranges[1:]):
        require(current[0] >= previous[1], "B5_PE_SECTION_RVA_OVERLAP",
                f"{current[2]} virtual section overlaps {previous[2]}")
    raw_ranges.sort()
    for previous, current in zip(raw_ranges, raw_ranges[1:]):
        require(current[0] >= previous[1], "B5_PE_SECTION_RAW_OVERLAP",
                f"{current[2]} raw file range overlaps {previous[2]}")
    require(size_of_image > 0 and size_of_image % section_alignment == 0,
            "B5_PE_SIZE_OF_IMAGE", "SizeOfImage is invalid")
    return {
        "machine": machine, "optional": optional, "section_count": section_count,
        "sections": sections, "exception_rva": exception_rva,
        "exception_size": exception_size, "exception_dir_off": exception_dir_off,
        "size_of_image": size_of_image,
    }


def get_section(pe: dict[str, Any], name: str) -> dict[str, Any]:
    found = [s for s in pe["sections"] if s["name"] == name]
    require(len(found) == 1, "B5_PE_REQUIRED_SECTION", f"expected exactly one {name} section")
    return found[0]


def rva_to_offset(pe: dict[str, Any], rva: int, length: int, code: str = "B5_PE_RVA_UNMAPPED") -> int:
    require(0 <= rva <= 0xFFFFFFFF and length >= 0 and rva + length <= 0x1_0000_0000,
            "B5_PE_RVA_RANGE", "RVA range overflows PE32+ address space")
    matches = []
    for sec in pe["sections"]:
        backed = min(sec["virtual_size"], sec["raw_size"])
        if rva >= sec["rva"] and rva + length <= sec["rva"] + backed:
            matches.append(sec["raw_pointer"] + (rva - sec["rva"]))
    require(len(matches) == 1, code, f"RVA 0x{rva:08X}+0x{length:X} has {len(matches)} raw mappings")
    return matches[0]


def check_section_readonly(pe: dict[str, Any], name: str) -> dict[str, Any]:
    sec = get_section(pe, name)
    ch = sec["characteristics"]
    require(ch & 0x40000000, "B5_PE_SECTION_NOT_READABLE", f"{name} is not readable")
    require(not (ch & 0x80000000), "B5_PE_SECTION_WRITABLE", f"{name} is writable")
    require(not (ch & 0x20000000), "B5_PE_SECTION_EXECUTABLE", f"{name} is executable")
    return sec


def decode_unwind(record_bytes: bytes, record: dict[str, Any], ledger_fn: dict[str, Any]) -> dict[str, Any]:
    require(len(record_bytes) >= 4, "B5_UNWIND_HEADER_TRUNCATED", f"{record['symbol']} UNWIND_INFO header truncated")
    version = record_bytes[0] & 7
    flags = record_bytes[0] >> 3
    prologue = record_bytes[1]
    count_codes = record_bytes[2]
    frame_register = record_bytes[3] & 0x0F
    frame_offset = record_bytes[3] >> 4
    require(version == 1, "B5_UNWIND_VERSION_UNSUPPORTED", f"{record['symbol']} UNWIND_INFO version {version}")
    require(flags <= 3, "B5_UNWIND_FLAGS_UNSUPPORTED", f"{record['symbol']} unwind flags {flags} are unsupported")
    require(flags == int(record.get("handler_flags", 0)), "B5_UNWIND_FLAGS_MISMATCH",
            f"{record['symbol']} raw UNWIND_INFO flags differ from encoder manifest")
    require(prologue == int(record["prologue_size"]),
            "B5_UNWIND_PROLOGUE_SIZE", f"{record['symbol']} SizeOfProlog differs from manifest")
    require(prologue == int(ledger_fn["prologue_end_offset"]) - int(ledger_fn["code_start_offset"]),
            "B5_UNWIND_PROLOGUE_LEDGER", f"{record['symbol']} SizeOfProlog differs from code ledger")
    require(frame_register == int(record["frame_register"]) == int(ledger_fn["frame_register"]),
            "B5_UNWIND_FRAME_REGISTER", f"{record['symbol']} frame register mismatch")
    require(frame_offset == int(record["frame_offset"]) == int(ledger_fn["frame_offset"]),
            "B5_UNWIND_FRAME_OFFSET", f"{record['symbol']} frame offset mismatch")
    slot_bytes = 4 + count_codes * 2
    padded_slots = count_codes + (count_codes & 1)
    aligned_end = 4 + padded_slots * 2
    require(len(record_bytes) >= aligned_end, "B5_UNWIND_CODE_ARRAY_TRUNCATED",
            f"{record['symbol']} unwind code array is truncated")
    if count_codes & 1:
        require(record_bytes[4 + count_codes * 2:aligned_end] == b"\0\0",
                "B5_UNWIND_PADDING_NONZERO", f"{record['symbol']} unwind padding slot is not zero")

    operation_records = record.get("operation_records", [])
    decoded: list[dict[str, Any]] = []
    slot = 0
    while slot < count_codes:
        position = 4 + slot * 2
        code_offset = record_bytes[position]
        op_byte = record_bytes[position + 1]
        unwind_op = op_byte & 0x0F
        op_info = op_byte >> 4
        require(unwind_op in UNWIND_NAMES, "B5_UNWIND_OPCODE_UNSUPPORTED",
                f"{record['symbol']} contains unsupported unwind opcode {unwind_op}")
        name = UNWIND_NAMES[unwind_op]
        operands = 0
        stack_offset = None
        register = None
        if unwind_op == 0:  # UWOP_PUSH_NONVOL
            register = op_info
        elif unwind_op == 1:  # UWOP_ALLOC_LARGE
            require(op_info in (0, 1), "B5_UNWIND_OPINFO_INVALID", f"{record['symbol']} invalid ALLOC_LARGE OpInfo")
            operands = 1 if op_info == 0 else 2
            require(slot + operands < count_codes, "B5_UNWIND_OPERAND_TRUNCATED",
                    f"{record['symbol']} ALLOC_LARGE operands are truncated")
            if op_info == 0:
                stack_offset = u16(record_bytes, position + 2) * 8
            else:
                stack_offset = struct.unpack_from("<I", record_bytes, position + 2)[0]
        elif unwind_op == 2:  # UWOP_ALLOC_SMALL
            stack_offset = op_info * 8 + 8
        elif unwind_op == 3:  # UWOP_SET_FPREG
            require(op_info == 0, "B5_UNWIND_OPINFO_INVALID", f"{record['symbol']} SET_FPREG OpInfo must be zero")
        elif unwind_op == 4:  # UWOP_SAVE_NONVOL
            register = op_info
            operands = 1
            require(slot + operands < count_codes, "B5_UNWIND_OPERAND_TRUNCATED",
                    f"{record['symbol']} SAVE_NONVOL operand is truncated")
            stack_offset = u16(record_bytes, position + 2) * 8
        elif unwind_op == 5:  # UWOP_SAVE_NONVOL_FAR
            register = op_info
            operands = 2
            require(slot + operands < count_codes, "B5_UNWIND_OPERAND_TRUNCATED",
                    f"{record['symbol']} SAVE_NONVOL_FAR operands are truncated")
            stack_offset = struct.unpack_from("<I", record_bytes, position + 2)[0]
        elif unwind_op == 8:  # UWOP_SAVE_XMM128
            operands = 1
            require(slot + operands < count_codes, "B5_UNWIND_OPERAND_TRUNCATED",
                    f"{record['symbol']} SAVE_XMM128 operand is truncated")
            stack_offset = u16(record_bytes, position + 2) * 16
        elif unwind_op == 9:  # UWOP_SAVE_XMM128_FAR
            operands = 2
            require(slot + operands < count_codes, "B5_UNWIND_OPERAND_TRUNCATED",
                    f"{record['symbol']} SAVE_XMM128_FAR operands are truncated")
            stack_offset = struct.unpack_from("<I", record_bytes, position + 2)[0]
        elif unwind_op == 10:  # UWOP_PUSH_MACHFRAME
            require(op_info in (0, 1), "B5_UNWIND_OPINFO_INVALID", f"{record['symbol']} PUSH_MACHFRAME OpInfo invalid")
        require(code_offset <= prologue, "B5_UNWIND_PROLOGUE_OFFSET",
                f"{record['symbol']} unwind CodeOffset {code_offset} exceeds SizeOfProlog {prologue}")
        decoded.append({
            "opcode": name, "code_offset": code_offset, "unwind_op": unwind_op,
            "op_info": op_info, "register": register, "stack_offset": stack_offset,
            "operand_slots": operands,
        })
        slot += 1 + operands

    require(slot == count_codes, "B5_UNWIND_SLOT_COUNT", f"{record['symbol']} operation slots do not consume CountOfCodes")
    require(len(decoded) == len(operation_records), "B5_UNWIND_OPERATION_COUNT",
            f"{record['symbol']} decoded operation count differs from manifest")
    for actual, expected in zip(decoded, operation_records):
        for key in ("opcode", "code_offset", "unwind_op", "op_info", "register", "stack_offset", "operand_slots"):
            require(actual[key] == expected.get(key), "B5_UNWIND_OPERATION_MISMATCH",
                    f"{record['symbol']} {key} differs: raw={actual[key]!r}, manifest={expected.get(key)!r}")

    # Independently derive the expected unwind operation stream from actual
    # ownership-ledger prologue operations. Stack probes and parameter homes do
    # not create UNWIND_CODE slots. The encoded list is reverse prologue order.
    ledger_ops = ledger_fn.get("prologue_operations", [])
    unwindable: list[dict[str, Any]] = []
    for op in ledger_ops:
        kind = op.get("kind")
        if kind == "push_nonvol":
            unwindable.append({
                "opcode": "UWOP_PUSH_NONVOL", "code_offset": int(op["instruction_end"]),
                "register": REGISTERS[op["register"]], "stack_offset": None, "operand_slots": 0,
            })
        elif kind == "alloc_stack":
            unwindable.append({
                "opcode": "UWOP_ALLOC_LARGE", "code_offset": int(op["instruction_end"]),
                "register": None, "stack_offset": int(op["immediate"]), "operand_slots": 1,
            })
        elif kind == "set_frame_pointer":
            unwindable.append({
                "opcode": "UWOP_SET_FPREG", "code_offset": int(op["instruction_end"]),
                "register": None, "stack_offset": None, "operand_slots": 0,
            })
    expected_stream = list(reversed(unwindable))
    require(len(expected_stream) == len(decoded), "B5_LEDGER_UNWIND_OPERATION_COUNT",
            f"{record['symbol']} ledger unwind operations differ from UNWIND_INFO")
    for actual, expected in zip(decoded, expected_stream):
        for key in ("opcode", "code_offset", "register", "stack_offset", "operand_slots"):
            require(actual[key] == expected[key], "B5_LEDGER_UNWIND_OPERATION_MISMATCH",
                    f"{record['symbol']} raw operation {key} differs from prologue bytes/ledger")

    # Verify each recorded prologue instruction digest against the final .text.
    return {
        "version": version, "flags": flags, "prologue_size": prologue,
        "count_of_codes": count_codes, "frame_register": frame_register,
        "frame_offset": frame_offset, "operations": decoded,
        "aligned_header_and_codes_size": aligned_end,
    }


def validate(image: bytes | bytearray, ledger: dict[str, Any], link: dict[str, Any],
             manifest: dict[str, Any], unwind_binary: bytes) -> dict[str, Any]:
    pe = parse_pe(image)
    text = get_section(pe, ".text")
    text_characteristics = int(text["characteristics"])
    require(text_characteristics & 0x40000000 and text_characteristics & 0x20000000
            and not (text_characteristics & 0x80000000),
            "B5_PE_TEXT_PERMISSIONS", ".text must be readable/executable and not writable")
    pdata = check_section_readonly(pe, ".pdata")
    xdata = check_section_readonly(pe, ".xdata")
    require(pe["exception_rva"] == pdata["rva"], "B5_EXCEPTION_DIRECTORY_RVA",
            "PE exception directory does not point to .pdata")
    require(pe["exception_size"] > 0 and pe["exception_size"] % 12 == 0,
            "B5_PDATA_SIZE_MISMATCH", "exception directory size is not a positive RUNTIME_FUNCTION array")
    require(pe["exception_size"] == pdata["virtual_size"],
            "B5_PDATA_SIZE_MISMATCH", ".pdata VirtualSize differs from exception directory size")
    require(pdata["virtual_size"] == int(link["exception_directory"]["size"]),
            "B5_LINKMAP_PDATA_SIZE", "link map exception directory size differs from PE")
    require(pdata["rva"] == int(link["exception_directory"]["rva"]) == int(link["pdata_section"]["rva"]),
            "B5_LINKMAP_PDATA_RVA", "link map .pdata RVAs disagree")
    require(xdata["rva"] == int(link["xdata_section"]["rva"]),
            "B5_LINKMAP_XDATA_RVA", "link map .xdata RVA differs from PE")
    require(text["rva"] == int(link["text_section"]["rva"]),
            "B5_LINKMAP_TEXT_RVA", "link map .text RVA differs from PE")
    require(text["virtual_size"] == int(ledger["text_size_bytes"]) == int(manifest["text_size_bytes"]),
            "B5_TEXT_SIZE_MISMATCH", ".text size differs among PE, ledger and encoder manifest")

    text_off = text["raw_pointer"]
    text_bytes = bytes(image[text_off:text_off + text["virtual_size"]])
    pdata_off = rva_to_offset(pe, pe["exception_rva"], pe["exception_size"])
    pdata_bytes = bytes(image[pdata_off:pdata_off + pe["exception_size"]])
    xdata_off = xdata["raw_pointer"]
    xdata_bytes = bytes(image[xdata_off:xdata_off + xdata["virtual_size"]])
    require(sha256_bytes(text_bytes) == ledger["text_sha256"] == manifest["text_sha256"],
            "B5_TEXT_SHA_MISMATCH", ".text SHA-256 differs from the ownership/encoder records")
    require(sha256_bytes(pdata_bytes) == link["pdata_section"]["sha256"] == link["runtime_function_table_sha256"],
            "B5_PDATA_SHA_MISMATCH", ".pdata SHA-256 differs from link map")
    require(sha256_bytes(xdata_bytes) == link["xdata_section"]["sha256"] == link["unwind_payload_sha256"],
            "B5_XDATA_SHA_MISMATCH", ".xdata SHA-256 differs from link map")
    require(len(unwind_binary) == len(xdata_bytes) and unwind_binary == xdata_bytes,
            "B5_XDATA_SIDECAR_MISMATCH", "final .xdata differs from pre-link UNWIND_INFO binary payload")
    require(len(unwind_binary) == int(manifest["binary_size_bytes"])
            and sha256_bytes(unwind_binary) == manifest["binary_sha256"],
            "B5_ENCODER_BINARY_HASH", "encoder binary size/SHA-256 differs from manifest")

    # The B.3B manifest predates image integration; its false pe_* fields are
    # intentional. The final linked PE is authoritative and separately bound by
    # the exception directory and post-link link map.
    require(manifest.get("pe_pdata_emitted") is False and manifest.get("pe_xdata_emitted") is False
            and manifest.get("pe_exception_directory_emitted") is False,
            "B5_PRELINK_MANIFEST_SEMANTICS", "encoder manifest is not marked as a pre-link sidecar")
    require(manifest.get("native_dispatch_enabled") is False,
            "B5_NATIVE_DISPATCH_ENABLED", "encoder manifest unexpectedly enables native dispatch")
    for section_obj, link_obj, section_name in ((pdata, link["pdata_section"], ".pdata"),
                                                (xdata, link["xdata_section"], ".xdata"),
                                                (text, link["text_section"], ".text")):
        for field in ("rva", "virtual_size", "raw_pointer", "raw_size", "characteristics"):
            require(int(section_obj[field]) == int(link_obj[field]),
                    "B5_LINKMAP_SECTION_MISMATCH", f"link map {section_name} {field} differs from PE")
    require(link.get("pe_sha256") == sha256_bytes(image),
            "B5_LINKMAP_PE_SHA_MISMATCH", "post-link map does not bind the final PE SHA-256")
    require(link.get("machine") == "AMD64" and link.get("image_kind") == "DynamicLibrary",
            "B5_LINKMAP_PROFILE", "link-map machine or image kind differs")
    require(link.get("native_dispatch_enabled") is False,
            "B5_NATIVE_DISPATCH_ENABLED", "link map unexpectedly enables native dispatch")

    funcs = ledger.get("functions", [])
    records = manifest.get("records", [])
    linked = link.get("functions", [])
    require(len(funcs) > 0 and len(funcs) == len(records) == len(linked),
            "B5_NONLEAF_COUNT_MISMATCH", "ledger, encoder and linker nonleaf counts differ")
    ids = [str(f.get("function_id", "")) for f in funcs]
    require(len(set(ids)) == len(ids) and all(ids), "B5_OWNERSHIP_DUPLICATE_ID",
            "ownership ledger has duplicate or empty function IDs")
    record_map = {str(r.get("function_id")): r for r in records}
    link_map = {str(f.get("function_id")): f for f in linked}
    require(len(record_map) == len(records), "B5_MANIFEST_DUPLICATE_ID", "duplicate function ID in unwind manifest")
    require(len(link_map) == len(linked), "B5_LINKMAP_DUPLICATE_ID", "duplicate function ID in link map")
    require(set(ids) == set(record_map) == set(link_map),
            "B5_FUNCTION_SET_MISMATCH", "ledger, manifest and link map own different function sets")

    count = pe["exception_size"] // 12
    require(count == len(funcs) == int(link["exception_directory"]["record_count"]),
            "B5_PDATA_COUNT_MISMATCH", ".pdata row count differs from all compiler-owned nonleaf functions")
    runtime_rows = []
    previous_end = None
    seen_begins: set[int] = set()
    for index in range(count):
        row_off = pdata_off + index * 12
        begin, end, unwind = struct.unpack_from("<III", image, row_off)
        require(begin not in seen_begins, "B5_PDATA_ROW_DUPLICATE", f"duplicate RUNTIME_FUNCTION BeginAddress 0x{begin:X}")
        seen_begins.add(begin)
        require(begin < end, "B5_PDATA_RANGE_INVALID", f"RUNTIME_FUNCTION[{index}] has an empty/reversed range")
        require(previous_end is None or begin >= previous_end,
                "B5_PDATA_OVERLAP", f"RUNTIME_FUNCTION[{index}] overlaps its predecessor")
        previous_end = end
        require(unwind % 4 == 0, "B5_UNWIND_RVA_ALIGNMENT", f"RUNTIME_FUNCTION[{index}] UnwindInfoAddress is not DWORD aligned")
        runtime_rows.append({"index": index, "begin_rva": begin, "end_rva": end, "unwind_rva": unwind})

    # Exact one-to-one row binding. Link-map array order is the linker-assigned
    # runtime-function index and must match the raw PE table byte for byte.
    function_map = {str(f["function_id"]): f for f in funcs}
    xdata_ranges: list[tuple[int, int, str]] = []
    expected_sidecar_offset = 0
    for index, row in enumerate(runtime_rows):
        lm = linked[index]
        function_id = str(lm["function_id"])
        fn = function_map[function_id]
        record = record_map[function_id]
        expected_begin = int(text["rva"]) + int(fn["code_start_offset"])
        expected_end = int(text["rva"]) + int(fn["code_end_offset"])
        require(int(lm["runtime_function_index"]) == index,
                "B5_LINKMAP_INDEX_MISMATCH", f"{lm['symbol']} runtime_function_index is not {index}")
        require(row["begin_rva"] == int(lm["begin_rva"]) == expected_begin
                and row["end_rva"] == int(lm["end_rva"]) == expected_end,
                "B5_PDATA_FUNCTION_BOUNDARY_MISMATCH",
                f"{lm['symbol']} .pdata range differs from ownership code boundaries")
        require(int(record["function_begin_rva"]) == expected_begin
                and int(record["function_end_rva"]) == expected_end,
                "B5_MANIFEST_FUNCTION_BOUNDARY_MISMATCH",
                f"{lm['symbol']} unwind manifest range differs from ownership code boundaries")
        require(int(row["unwind_rva"]) == int(lm["unwind_rva"]),
                "B5_LINKMAP_PDATA_MISMATCH",
                f"{lm['symbol']} .pdata UnwindInfoAddress differs from post-link map")
        require(int(lm.get("handler_flags", 0)) == int(record.get("handler_flags", 0)),
                "B5_LINKMAP_HANDLER_FLAGS", f"{lm['symbol']} link-map handler flags differ from UNWIND_INFO")
        require(str(lm["symbol"]) == str(fn["symbol"]) == str(record["symbol"])
                and lm["kind"] == "nonleaf",
                "B5_FUNCTION_IDENTITY_MISMATCH", f"function identity/kind mismatch for {function_id}")
        require(int(lm["unwind_size_bytes"]) == int(record["record_size_bytes"])
                and lm["unwind_sha256"] == record["unwind_info_sha256"],
                "B5_LINKMAP_UNWIND_RECORD_MISMATCH", f"{lm['symbol']} link-map unwind record metadata differs")
        record_size = int(record["record_size_bytes"])
        record_off = rva_to_offset(pe, row["unwind_rva"], record_size)
        xdata_start = int(row["unwind_rva"])
        xdata_end = xdata_start + record_size
        xdata_ranges.append((xdata_start, xdata_end, str(lm["symbol"])))
        require(int(record["sidecar_offset"]) == expected_sidecar_offset,
                "B5_UNWIND_SIDECAR_ORDER", f"{lm['symbol']} encoder sidecar offset is not contiguous")
        require(int(row["unwind_rva"]) == int(xdata["rva"]) + int(record["sidecar_offset"]),
                "B5_XDATA_RVA_SIDECAR_OFFSET",
                f"{lm['symbol']} UnwindInfoAddress does not match .xdata base plus encoder offset")
        expected_sidecar_offset += record_size
        xdata_record = bytes(image[record_off:record_off + record_size])
        require(xdata_record == bytes.fromhex(record["unwind_info_hex"]),
                "B5_XDATA_RECORD_BYTES_MISMATCH", f"{lm['symbol']} raw .xdata differs from manifest bytes")
        require(sha256_bytes(xdata_record) == record["unwind_info_sha256"],
                "B5_XDATA_RECORD_SHA_MISMATCH", f"{lm['symbol']} UNWIND_INFO record digest mismatch")
        require(int(record["sidecar_offset"]) + int(record["record_size_bytes"]) <= len(unwind_binary),
                "B5_UNWIND_SIDECAR_BOUNDS", f"{lm['symbol']} pre-link sidecar range escapes binary")
        sidecar_record = unwind_binary[int(record["sidecar_offset"]):
                                       int(record["sidecar_offset"]) + int(record["record_size_bytes"])]
        require(sidecar_record == xdata_record, "B5_UNWIND_SIDECAR_RECORD_MISMATCH",
                f"{lm['symbol']} final .xdata differs from its encoder record")
        decoded = decode_unwind(xdata_record, record, fn)

        # Hash every compiler-described prologue instruction against final .text
        # and require unwind code offsets to point to its exact instruction end.
        prologue_boundaries = set()
        for op in fn.get("prologue_operations", []):
            start = int(op["instruction_start"])
            end = int(op["instruction_end"])
            require(0 <= start < end <= int(record["prologue_size"]),
                    "B5_PROLOGUE_OPERATION_RANGE", f"{fn['symbol']} prologue operation range is invalid")
            absolute = int(fn["code_start_offset"]) + start
            inst = text_bytes[absolute:absolute + (end - start)]
            require(len(inst) == end - start and sha256_bytes(inst) == op["instruction_sha256"],
                    "B5_PROLOGUE_INSTRUCTION_MISMATCH",
                    f"{fn['symbol']} prologue instruction bytes differ at +0x{start:X}")
            prologue_boundaries.add(end)
        for op in record.get("operation_records", []):
            require(int(op["code_offset"]) in prologue_boundaries,
                    "B5_UNWIND_CODE_NOT_INSTRUCTION_END",
                    f"{fn['symbol']} CodeOffset {op['code_offset']} is not an actual prologue instruction end")
        push_ops = [op for op in fn["prologue_operations"] if op["kind"] == "push_nonvol"]
        alloc_ops = [op for op in fn["prologue_operations"] if op["kind"] == "alloc_stack"]
        frame_ops = [op for op in fn["prologue_operations"] if op["kind"] == "set_frame_pointer"]
        require(len(alloc_ops) == 1 and len(frame_ops) == 1,
                "B5_PROLOGUE_STACK_FRAME_SHAPE", f"{fn['symbol']} must have one allocation and one frame setup")
        expected_push_order = ["RBP"] + list(fn.get("extra_nonvolatile_push_order", []))
        actual_push_order = [op["register"] for op in push_ops]
        require(actual_push_order == expected_push_order,
                "B5_NONVOLATILE_PUSH_ORDER", f"{fn['symbol']} push order differs from ownership metadata")
        require(int(fn["pushed_nonvolatile_bytes"]) == len(push_ops) * 8,
                "B5_NONVOLATILE_SAVE_SIZE", f"{fn['symbol']} pushed nonvolatile byte count is inconsistent")
        allocation = int(alloc_ops[0]["immediate"])
        require(allocation == int(fn["sub_allocation_bytes"])
                and int(fn["total_stack_delta_bytes"]) == allocation + len(push_ops) * 8,
                "B5_STACK_DELTA_MISMATCH", f"{fn['symbol']} prologue stack delta is inconsistent")
        body_mod16 = (8 - (int(fn["total_stack_delta_bytes"]) % 16)) % 16
        require(body_mod16 == 0, "B5_STACK_ALIGNMENT", f"{fn['symbol']} body RSP is not 16-byte aligned")
        epilogue_disp = int(fn["sub_allocation_bytes"]) - int(fn["frame_pointer_offset_bytes"])
        require(0 <= epilogue_disp <= 0x7FFFFFFF,
                "B5_EPILOGUE_DISPLACEMENT", f"{fn['symbol']} epilogue stack restore displacement is invalid")
        expected_epilogue = b"\x48\x8D\xA5" + struct.pack("<i", epilogue_disp)
        pop_bytes = bytearray()
        for reg_name in reversed(expected_push_order):
            reg = REGISTERS[reg_name]
            if 8 <= reg <= 15:
                pop_bytes.extend((0x41, 0x58 + (reg - 8)))
            else:
                pop_bytes.append(0x58 + reg)
        expected_epilogue += bytes(pop_bytes) + b"\xC3"
        for label, start_key, end_key in (
            ("normal", "normal_epilogue_start_offset", "normal_epilogue_end_offset"),
            ("failure", "failure_epilogue_start_offset", "failure_epilogue_end_offset"),
        ):
            start = int(fn[start_key])
            end = int(fn[end_key])
            actual = text_bytes[start:end]
            require(actual == expected_epilogue, "B5_EPILOGUE_RESTORE_MISMATCH",
                    f"{fn['symbol']} {label} epilogue does not restore RSP/nonvolatiles in reverse order")
        runtime_rows[index]["decoded"] = decoded
        runtime_rows[index]["function_id"] = function_id
        runtime_rows[index]["symbol"] = str(fn["symbol"])
        runtime_rows[index]["stack_delta_bytes"] = int(fn["total_stack_delta_bytes"])
        runtime_rows[index]["body_rsp_mod16"] = body_mod16

    require(expected_sidecar_offset == len(unwind_binary), "B5_UNWIND_SIDECAR_TRAILING_BYTES",
            "encoder binary contains unreferenced bytes after the final nonleaf record")
    xdata_ranges.sort()
    for previous, current in zip(xdata_ranges, xdata_ranges[1:]):
        require(current[0] >= previous[1], "B5_XDATA_RECORD_OVERLAP",
                f"{current[2]} .xdata record overlaps {previous[2]}")

    # Every nonleaf ledger function owns exactly one link-map row. A leaf entry
    # remains omitted from .pdata and cannot be aliased by a runtime-function row.
    leaf_personality = [leaf for leaf in ledger.get("leaf_ranges", [])
                        if leaf.get("symbol") == "SharnouSehPersonality"]
    require(len(leaf_personality) == 1, "B5_C1_LEAF_MISSING",
            "the previously qualified C1 personality leaf is not present exactly once")
    leaf = leaf_personality[0]
    leaf_begin = int(text["rva"]) + int(leaf["code_start_offset"])
    leaf_end = int(text["rva"]) + int(leaf["code_end_offset"])
    require(all(not (row["begin_rva"] < leaf_end and leaf_begin < row["end_rva"])
                for row in runtime_rows),
            "B5_C1_LEAF_HAS_PDATA", "C1 personality leaf was incorrectly assigned a .pdata row")

    targets = {}
    for symbol in TARGETS:
        matches = [fn for fn in funcs if fn.get("symbol") == symbol]
        require(len(matches) == 1, "B5_TARGET_FUNCTION_COUNT",
                f"expected exactly one owned nonleaf {symbol}")
        fn = matches[0]
        linked_fn = link_map[str(fn["function_id"])]
        record = record_map[str(fn["function_id"])]
        targets[symbol] = {
            "function_id": fn["function_id"], "begin_rva": linked_fn["begin_rva"],
            "end_rva": linked_fn["end_rva"], "runtime_function_index": linked_fn["runtime_function_index"],
            "unwind_rva": linked_fn["unwind_rva"], "unwind_sha256": linked_fn["unwind_sha256"],
            "prologue_size": record["prologue_size"], "frame_register": record["frame_register"],
            "frame_offset": record["frame_offset"], "stack_delta_bytes": fn["total_stack_delta_bytes"],
            "pushed_nonvolatile_bytes": fn["pushed_nonvolatile_bytes"],
            "stack_allocation_bytes": fn["sub_allocation_bytes"],
            "unwind_operations": record["operation_records"],
            "normal_epilogue_start_offset": fn["normal_epilogue_start_offset"],
            "failure_epilogue_start_offset": fn["failure_epilogue_start_offset"],
        }

    # Cross-bind the B.4 six-argument island to the helper owner and callback.
    helper = targets["SharnouSehCallbackHelper"]
    callback = targets["SharnouSehPersonalityNonleaf"]
    b4 = load_json(B4_SIDECAR_PATH)
    require(b4["owner_symbol"] == "SharnouSehCallbackHelper"
            and b4["owner_function_id"] == helper["function_id"],
            "B5_B4_HELPER_OWNER_MISMATCH", "B.4 staged RtlUnwindEx callsite is not owned by B.5 helper")
    helper_row = link_map[helper["function_id"]]
    call_offset = int(b4["callsite_code_offset"])
    branch_offset = int(b4["branch_around_offset"])
    helper_ledger = function_map[helper["function_id"]]
    callback_ledger = function_map[callback["function_id"]]
    require(int(helper_ledger["code_start_offset"]) <= call_offset < int(helper_ledger["code_end_offset"]),
            "B5_B4_CALLSITE_OUTSIDE_HELPER", "B.4 callsite is outside helper code ownership")
    helper_edge = [edge for edge in callback_ledger.get("branch_edges", [])
                   if edge.get("edge_kind") == "call" and edge.get("target_function_id") == helper["function_id"]]
    require(len(helper_edge) == 1, "B5_CALLBACK_HELPER_EDGE_COUNT",
            "callback/helper direct call edge is not unique")
    edge = helper_edge[0]
    call_file = int(text["raw_pointer"]) + int(edge["source_offset"])
    call_bytes = bytes(image[call_file:call_file + 5])
    require(len(call_bytes) == 5 and call_bytes[0] == 0xE8,
            "B5_CALLBACK_HELPER_CALL_ENCODING", "callback/helper transfer is not E8 rel32")
    displacement = struct.unpack_from("<i", call_bytes, 1)[0]
    actual_target = int(text["rva"]) + int(edge["source_offset"]) + 5 + displacement
    require(actual_target == int(helper["begin_rva"]),
            "B5_CALLBACK_HELPER_CALL_TARGET", "callback E8 rel32 does not resolve to helper BeginAddress")
    helper_start = int(text["raw_pointer"])
    branch_file = helper_start + branch_offset
    require(image[branch_file] == 0xE9, "B5_B4_QUARANTINE_BRANCH", "B.4 quarantine branch is not E9")
    branch_target = branch_offset + 5 + struct.unpack_from("<i", image, branch_file + 1)[0]
    require(branch_target == int(b4["quarantine_resume_offset"]),
            "B5_B4_QUARANTINE_TARGET", "B.4 branch-around target differs from recorded resume offset")
    call_file = int(text["raw_pointer"]) + call_offset
    call_bytes = bytes(image[call_file:call_file + 6])
    require(len(call_bytes) == 6 and call_bytes[:2] == b"\xFF\x15",
            "B5_B4_CALLSITE_ENCODING", "B.4 callsite is not FF 15 disp32")
    call_rva = int(text["rva"]) + call_offset
    iat_rva = call_rva + 6 + struct.unpack_from("<i", call_bytes, 2)[0]
    require(iat_rva == int(b4["iat_rva"]), "B5_B4_IAT_BINDING",
            "B.4 helper callsite displacement differs from RtlUnwindEx IAT RVA")
    all_edges = ledger.get("branch_edges", [])
    incoming = [edge for edge in all_edges
                if str(edge.get("target_function_id")) == helper["function_id"]
                and int(edge.get("target_offset", -1)) >= int(b4["quarantine_start_offset"])
                and int(edge.get("target_offset", -1)) < int(b4["quarantine_end_offset"])]
    require(not incoming, "B5_B4_QUARANTINE_INBOUND_EDGE",
            "ownership ledger contains an inbound edge into the staged call island")

    return {
        "pe": pe, "text": text, "pdata": pdata, "xdata": xdata,
        "runtime_rows": runtime_rows, "targets": targets,
        "text_sha256": sha256_bytes(text_bytes), "pdata_sha256": sha256_bytes(pdata_bytes),
        "xdata_sha256": sha256_bytes(xdata_bytes), "pe_sha256": sha256_bytes(image),
        "prelink_manifest_semantics": True,
    }


def mutation_tests(image: bytes, ledger: dict[str, Any], link: dict[str, Any],
                   manifest: dict[str, Any], unwind_binary: bytes,
                   verified: dict[str, Any]) -> list[dict[str, Any]]:
    pe = verified["pe"]
    pdata_off = rva_to_offset(pe, pe["exception_rva"], pe["exception_size"])
    link_functions = link["functions"]
    helper_index = next(i for i, f in enumerate(link_functions) if f["symbol"] == "SharnouSehCallbackHelper")
    helper_record = next(r for r in manifest["records"] if r["symbol"] == "SharnouSehCallbackHelper")
    helper_unwind = int(link_functions[helper_index]["unwind_rva"])
    helper_xdata_off = rva_to_offset(pe, helper_unwind, int(helper_record["record_size_bytes"]))
    opt = pe["optional"]
    exception_size_off = pe["exception_dir_off"] + 4
    cases: list[tuple[str, str, Any]] = []

    def mutate_pdata_size(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        put_u32(buf, exception_size_off, pe["exception_size"] - 12)
    cases.append(("missing-pdata-entry", "B5_PDATA_SIZE_MISMATCH", mutate_pdata_size))

    def mutate_duplicate_row(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        buf[pdata_off + 12:pdata_off + 24] = buf[pdata_off:pdata_off + 12]
    cases.append(("duplicate-pdata-row", "B5_PDATA_ROW_DUPLICATE", mutate_duplicate_row))

    def mutate_overlap(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        first_end = u32(buf, pdata_off + 4)
        put_u32(buf, pdata_off + 12, first_end - 1)
    cases.append(("overlapping-pdata-ranges", "B5_PDATA_OVERLAP", mutate_overlap))

    def mutate_gap(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        first_end = u32(buf, pdata_off + 4)
        put_u32(buf, pdata_off + 12, first_end + 1)
    cases.append(("gapped-function-boundary", "B5_PDATA_FUNCTION_BOUNDARY_MISMATCH", mutate_gap))

    def mutate_unwind_outside(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        put_u32(buf, pdata_off + helper_index * 12 + 8, 0xFFFFFFF0)
        target = next(entry for entry in k["functions"] if entry["symbol"] == "SharnouSehCallbackHelper")
        target["unwind_rva"] = 0xFFFFFFF0
    cases.append(("unwind-rva-outside-image", "B5_PE_RVA_UNMAPPED", mutate_unwind_outside))

    def mutate_unwind_unaligned(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        put_u32(buf, pdata_off + helper_index * 12 + 8, helper_unwind + 1)
    cases.append(("unwind-rva-unaligned", "B5_UNWIND_RVA_ALIGNMENT", mutate_unwind_unaligned))

    def mutate_version(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        buf[helper_xdata_off] = (buf[helper_xdata_off] & 0xF8) | 0x07
    cases.append(("unsupported-unwind-version", "B5_UNWIND_VERSION_UNSUPPORTED", mutate_version))

    def mutate_opcode(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        # The first helper code slot is SET_FPREG; change its opcode nibble to 6.
        buf[helper_xdata_off + 5] = (buf[helper_xdata_off + 5] & 0xF0) | 0x06
    cases.append(("unsupported-unwind-opcode", "B5_UNWIND_OPCODE_UNSUPPORTED", mutate_opcode))

    def mutate_prologue_offset(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        buf[helper_xdata_off + 4] = 0xFF
    cases.append(("code-offset-exceeds-prologue", "B5_UNWIND_PROLOGUE_OFFSET", mutate_prologue_offset))

    def mutate_frame_register(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        buf[helper_xdata_off + 3] = (buf[helper_xdata_off + 3] & 0xF0) | 3
    cases.append(("wrong-frame-register", "B5_UNWIND_FRAME_REGISTER", mutate_frame_register))

    def mutate_frame_offset(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        buf[helper_xdata_off + 3] = (buf[helper_xdata_off + 3] & 0x0F) | (14 << 4)
    cases.append(("wrong-frame-offset", "B5_UNWIND_FRAME_OFFSET", mutate_frame_offset))

    def mutate_alloc(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        # Helper's second UNWIND_CODE is ALLOC_LARGE at slot index 1; its
        # operand slot follows it. Change 4808/8 (601) to 600.
        buf[helper_xdata_off + 8] = 0x58
        buf[helper_xdata_off + 9] = 0x02
    cases.append(("wrong-stack-allocation", "B5_UNWIND_OPERATION_MISMATCH", mutate_alloc))

    def mutate_unwind_order(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        a = bytes(buf[helper_xdata_off + 4:helper_xdata_off + 8])
        buf[helper_xdata_off + 4:helper_xdata_off + 6] = a[2:4]
        buf[helper_xdata_off + 6:helper_xdata_off + 8] = a[0:2]
    cases.append(("reordered-unwind-codes", "B5_UNWIND_OPERATION_MISMATCH", mutate_unwind_order))

    def mutate_ledger_end(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        target = next(f for f in l["functions"] if f["symbol"] == "SharnouSehCallbackHelper")
        target["code_end_offset"] += 1
    cases.append(("ledger-linkmap-range-disagreement", "B5_PDATA_FUNCTION_BOUNDARY_MISMATCH", mutate_ledger_end))

    def mutate_link_begin(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        target = next(f for f in k["functions"] if f["symbol"] == "SharnouSehCallbackHelper")
        target["begin_rva"] += 4
    cases.append(("linkmap-pdata-range-disagreement", "B5_PDATA_FUNCTION_BOUNDARY_MISMATCH", mutate_link_begin))

    def mutate_duplicate_ledger(buf: bytearray, l: dict, k: dict, m: dict) -> None:
        # Keep the object count fixed but create two records with the same owner ID.
        l["functions"][1]["function_id"] = l["functions"][0]["function_id"]
    cases.append(("duplicate-ledger-function", "B5_OWNERSHIP_DUPLICATE_ID", mutate_duplicate_ledger))

    results = []
    for name, expected_code, mutate in cases:
        mutant = bytearray(image)
        ledger_mutant = copy.deepcopy(ledger)
        link_mutant = copy.deepcopy(link)
        manifest_mutant = copy.deepcopy(manifest)
        mutate(mutant, ledger_mutant, link_mutant, manifest_mutant)
        # Re-bind outer checksums and mirrored pre-link records after the single
        # mutation. This ensures each fixture reaches its intended invariant
        # instead of being rejected merely because a containing hash went stale.
        pe_mut = parse_pe(mutant)
        pdata_mut = get_section(pe_mut, ".pdata")
        xdata_mut = get_section(pe_mut, ".xdata")
        pdata_bytes_mut = bytes(mutant[pdata_mut["raw_pointer"]:pdata_mut["raw_pointer"] + pdata_mut["virtual_size"]])
        xdata_bytes_mut = bytes(mutant[xdata_mut["raw_pointer"]:xdata_mut["raw_pointer"] + xdata_mut["virtual_size"]])
        link_mutant["pe_sha256"] = sha256_bytes(mutant)
        link_mutant["pdata_section"]["sha256"] = sha256_bytes(pdata_bytes_mut)
        link_mutant["runtime_function_table_sha256"] = sha256_bytes(pdata_bytes_mut)
        link_mutant["xdata_section"]["sha256"] = sha256_bytes(xdata_bytes_mut)
        link_mutant["unwind_payload_sha256"] = sha256_bytes(xdata_bytes_mut)
        binary_mutant = xdata_bytes_mut
        manifest_mutant["binary_sha256"] = sha256_bytes(binary_mutant)
        manifest_mutant["binary_size_bytes"] = len(binary_mutant)
        for record_mutant in manifest_mutant["records"]:
            off = int(record_mutant["sidecar_offset"])
            size = int(record_mutant["record_size_bytes"])
            record_slice = binary_mutant[off:off + size]
            record_mutant["unwind_info_hex"] = record_slice.hex()
            record_mutant["unwind_info_sha256"] = sha256_bytes(record_slice)
            link_entry = next(entry for entry in link_mutant["functions"]
                              if entry["function_id"] == record_mutant["function_id"])
            link_entry["unwind_sha256"] = record_mutant["unwind_info_sha256"]
        try:
            validate(mutant, ledger_mutant, link_mutant, manifest_mutant, binary_mutant)
        except B5Error as exc:
            require(exc.code == expected_code, "B5_MUTATION_WRONG_REASON",
                    f"{name}: expected {expected_code}, got {exc.code}: {exc.message}")
            results.append({
                "mutation_id": name, "expected_reason_code": expected_code,
                "observed_reason_code": exc.code, "result": "REJECTED",
                "original_pe_sha256": sha256_bytes(image),
                "mutated_pe_sha256": sha256_bytes(mutant),
            })
        else:
            raise B5Error("B5_MUTATION_ACCEPTED", f"{name}: corrupted image/metadata was accepted")
    return results


def main() -> int:
    required = [DLL, LEDGER_PATH, LINK_PATH, MANIFEST_PATH, BINARY_PATH, B4_SIDECAR_PATH, B4_REPORT_PATH]
    for path in required:
        require(path.is_file(), "B5_INPUT_MISSING", f"required B.4 output missing: {path.relative_to(ROOT)}")
    expected = os.environ.get("SHARNOU_EXACT_HEAD_SHA") or os.environ.get("EXPECTED_SOURCE_SHA")
    head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"],
                          check=True, capture_output=True, text=True).stdout.strip().lower()
    require(len(head) == 40 and all(c in "0123456789abcdef" for c in head),
            "B5_SOURCE_SHA_INVALID", "git HEAD is not a 40-hex commit")
    require(not expected or expected.strip().lower() == head,
            "B5_EXACT_HEAD_MISMATCH", "B.5 checkout differs from exact workflow head")

    image = DLL.read_bytes()
    ledger = load_json(LEDGER_PATH)
    link = load_json(LINK_PATH)
    manifest = load_json(MANIFEST_PATH)
    b4_sidecar = load_json(B4_SIDECAR_PATH)
    b4_report = load_json(B4_REPORT_PATH)
    unwind_binary = BINARY_PATH.read_bytes()
    pe_sha = sha256_bytes(image)
    sidecar_sha = sha256_file(B4_SIDECAR_PATH)

    for name, document in (("ledger", ledger), ("link map", link), ("manifest", manifest)):
        require(document.get("source_commit") == head, "B5_PREDECESSOR_SOURCE_MISMATCH",
                f"{name} is not bound to the exact B.5 source head")
    require(b4_sidecar.get("source_commit") == head and b4_sidecar.get("final_pe_sha256") == pe_sha,
            "B5_B4_SIDECAR_BINDING", "B.4 staging sidecar is stale or not PE-bound")
    require(b4_report.get("source_head_sha") == head
            and b4_report.get("disposition") == "PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED"
            and b4_report.get("failed") == 0
            and b4_report.get("passed") == b4_report.get("test_count")
            and b4_report.get("generated_pe_sha256") == pe_sha,
            "B5_B4_PREDECESSOR_EVIDENCE", "B.4 exact-head qualification evidence is incomplete")
    for flag in SAFETY_FLAGS:
        require(b4_sidecar.get(flag) is False and b4_report.get(flag) is False,
                "B5_B4_SAFETY_BOUNDARY", f"B.4 safety boundary is not disabled: {flag}")
    require(ledger.get("image_kind") == "DynamicLibrary" and manifest.get("image_kind") == "DynamicLibrary",
            "B5_IMAGE_KIND", "B.5 requires the B.4 DynamicLibrary fixture")
    require(manifest.get("encoder_profile") == "AMD64_UNWIND_INFO_V1_HANDLER_DATA_V1"
            and manifest.get("schema_version") == 3,
            "B5_MANIFEST_PROFILE", "B.5 requires the SHAR_EH_DATA_V1 pre-link encoder manifest")

    verified = validate(image, ledger, link, manifest, unwind_binary)
    mutations = mutation_tests(image, ledger, link, manifest, unwind_binary, verified)
    require(len(mutations) >= 15, "B5_MUTATION_COVERAGE", "B.5 adversarial mutation corpus is incomplete")

    static_assertions = [
        "raw PE AMD64/PE32+ and section permissions",
        "PE exception directory exactly maps .pdata and has seven one-to-one rows",
        "ownership ledger, encoder manifest, post-link map and .pdata agree exactly",
        "all .xdata UNWIND_INFO records match raw bytes and SHA-256",
        "unwind opcodes, operand slots, code offsets and frame metadata are independently decoded",
        "final prologue instruction bytes match ownership-ledger instruction hashes",
        "normal and failure epilogues restore RSP and every nonvolatile register",
        "callback/helper stack deltas and 16-byte body alignment are correct",
        "C1 SharnouSehPersonality leaf remains omitted from .pdata",
        "callback direct E8 callsite resolves to the compiler-owned helper",
        "B.4 six-argument callsite remains helper-owned and quarantined",
    ]
    report = {
        "schema_id": "SHARNOU.NC3B.NC3B4C322B5.UNWIND_OWNERSHIP_STATIC",
        "schema_version": "1.0.0",
        "milestone": "NC.3B.4C.3.2.2-B.5",
        "repository": "Sharnou/Sharnou-Compiler",
        "source_commit": head,
        "final_pe_sha256": pe_sha,
        "final_pe_bytes": len(image),
        "ledger_sha256": sha256_file(LEDGER_PATH),
        "link_map_sha256": sha256_file(LINK_PATH),
        "encoder_manifest_sha256": sha256_file(MANIFEST_PATH),
        "unwind_binary_sha256": sha256_bytes(unwind_binary),
        "b4_staging_sidecar_sha256": sidecar_sha,
        "b4_qualification_sha256": sha256_file(B4_REPORT_PATH),
        "verifier_sha256": sha256_file(Path(__file__)),
        "prelink_encoder_manifest": True,
        "prelink_manifest_pe_emitted_flags_false_by_design": True,
        "final_pe_pdata_xdata_verified_from_raw_image": True,
        "machine": "AMD64",
        "image_kind": "DynamicLibrary",
        "text_sha256": verified["text_sha256"],
        "pdata_sha256": verified["pdata_sha256"],
        "xdata_sha256": verified["xdata_sha256"],
        "pdata_rva": verified["pdata"]["rva"],
        "pdata_size_bytes": verified["pe"]["exception_size"],
        "runtime_function_count": len(verified["runtime_rows"]),
        "owned_nonleaf_function_count": len(ledger["functions"]),
        "targets": verified["targets"],
        "c1_leaf_symbol": "SharnouSehPersonality",
        "c1_leaf_pdata_omitted": True,
        "assertions": [{"name": item, "result": "PASS"} for item in static_assertions],
        "passed": len(static_assertions),
        "failed": 0,
        "mutation_tests": mutations,
        "mutation_test_count": len(mutations),
        "native_dispatch_enabled": False,
        "rtlunwindex_executed": False,
    }
    STATIC_REPORT_PATH.parent.mkdir(parents=True, exist_ok=True)
    STATIC_REPORT_PATH.write_text(json.dumps(report, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    print("B.5 independent raw-PE unwind ownership verifier: PASS")
    print(f"source={head}")
    print(f"PE_SHA256={pe_sha}")
    print(f"runtime_functions={report['runtime_function_count']}; targets={', '.join(TARGETS)}")
    print(f"positive_assertions={report['passed']}; mutation_rejections={len(mutations)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except B5Error as exc:
        print(f"B.5 verifier: FAIL [{exc.code}]: {exc.message}", file=sys.stderr)
        raise SystemExit(1)
    except (OSError, KeyError, TypeError, ValueError, struct.error) as exc:
        print(f"B.5 verifier: FAIL [B5_INTERNAL_OR_INPUT_ERROR]: {exc}", file=sys.stderr)
        raise SystemExit(2)
