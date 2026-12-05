#!/usr/bin/env python3
"""Independent NC.3B.4C.3.0 SDK, raw PE, IAT and exact-head evidence validation."""
from __future__ import annotations

import hashlib
import json
import os
import struct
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
PARENT_C2C = "2035d416bc5997175ad9a6f126fd1832d0db5dd9"
EXPECTED_IMPORTS = ["RaiseException", "RtlUnwindEx"]
EXPECTED_PREFIX = bytes.fromhex("31c031c931d24531c04531c94883ec3048894424204889442428")
EXPECTED_POST_CALL = bytes.fromhex("4883c43031c0")


def fail(message: str) -> None:
    raise SystemExit(f"C3.0 evidence validation failed: {message}")


def sha256(path: Path) -> str:
    if not path.is_file():
        fail(f"required file is missing: {path}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        fail(f"required evidence file is missing: {path}")
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot read {path.name}: {exc}")
    if not isinstance(value, dict):
        fail(f"{path.name} root must be an object")
    return value


def hex_value(value: Any, label: str, digits: int = 16) -> int:
    if not isinstance(value, str) or len(value) != digits + 2 or not value.startswith("0x"):
        fail(f"{label} is not a {digits * 4}-bit hexadecimal value")
    try:
        result = int(value, 16)
    except ValueError:
        fail(f"{label} is not valid hexadecimal")
    if result < 0 or result >= (1 << (digits * 4)):
        fail(f"{label} is outside its declared width")
    return result


def u16(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 2 > len(data):
        fail(f"PE U16 read is out of bounds at 0x{offset:X}")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 4 > len(data):
        fail(f"PE U32 read is out of bounds at 0x{offset:X}")
    return struct.unpack_from("<I", data, offset)[0]


def u64(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 8 > len(data):
        fail(f"PE U64 read is out of bounds at 0x{offset:X}")
    return struct.unpack_from("<Q", data, offset)[0]


def rva_to_offset(rva: int, size: int, sections: list[dict[str, int]], file_size: int) -> int:
    if rva < 0 or size < 0 or rva + size > 0x1_0000_0000:
        fail("RVA interval overflows the PE32 address domain")
    matches = []
    for section in sections:
        start = section["rva"]
        end = start + section["raw_size"]
        if rva >= start and rva + size <= end:
            offset = section["raw_pointer"] + (rva - start)
            if offset < 0 or offset + size > file_size:
                fail("RVA interval maps outside raw PE bytes")
            matches.append(offset)
    if len(matches) != 1:
        fail(f"RVA 0x{rva:08X} / size {size} must map to exactly one raw section")
    return matches[0]


def c_string(data: bytes, offset: int, limit: int, label: str) -> str:
    if offset < 0 or limit <= 0 or offset + limit > len(data):
        fail(f"{label} string range is outside the file")
    end = data.find(b"\x00", offset, offset + limit)
    if end < 0:
        fail(f"{label} string is not NUL terminated in its admitted range")
    try:
        return data[offset:end].decode("ascii", errors="strict")
    except UnicodeDecodeError:
        fail(f"{label} is not ASCII")


def parse_pe_and_imports(pe: bytes) -> dict[str, Any]:
    if len(pe) < 512 or pe[:2] != b"MZ":
        fail("final output is not a complete MZ image")
    peoff = u32(pe, 0x3C)
    if peoff < 0x40 or peoff + 24 > len(pe) or pe[peoff:peoff + 4] != b"PE\x00\x00":
        fail("PE signature or e_lfanew is invalid")
    machine = u16(pe, peoff + 4)
    section_count = u16(pe, peoff + 6)
    optional_size = u16(pe, peoff + 20)
    optional = peoff + 24
    if machine != 0x8664:
        fail(f"COFF Machine is 0x{machine:04X}, not AMD64")
    if optional_size < 0xF0 or optional + optional_size > len(pe) or u16(pe, optional) != 0x20B:
        fail("optional header is not a complete PE32+ header")
    image_size = u32(pe, optional + 56)
    number_of_directories = u32(pe, optional + 108)
    if image_size <= 0 or number_of_directories < 13:
        fail("SizeOfImage or PE32+ data-directory count is invalid")
    section_table = optional + optional_size
    if section_table + section_count * 40 > len(pe):
        fail("COFF section table exceeds raw file bounds")

    sections: list[dict[str, int]] = []
    section_names: list[str] = []
    for index in range(section_count):
        offset = section_table + index * 40
        try:
            name = pe[offset:offset + 8].split(b"\x00", 1)[0].decode("ascii")
        except UnicodeDecodeError:
            fail("section name contains non-ASCII bytes")
        section_names.append(name)
        sections.append({
            "index": index,
            "rva": u32(pe, offset + 12),
            "virtual_size": u32(pe, offset + 8),
            "raw_size": u32(pe, offset + 16),
            "raw_pointer": u32(pe, offset + 20),
            "characteristics": u32(pe, offset + 36),
        })
    idata_indices = [i for i, name in enumerate(section_names) if name == ".idata"]
    text_indices = [i for i, name in enumerate(section_names) if name == ".text"]
    if len(idata_indices) != 1 or len(text_indices) != 1:
        fail("final image must contain exactly one .text and one .idata section")
    idata = sections[idata_indices[0]]
    text = sections[text_indices[0]]
    if (idata["virtual_size"], idata["raw_size"], idata["characteristics"]) != (0x200, 0x200, 0xC0000040):
        fail(".idata size or read/write/non-executable characteristics differ from the C3.0 contract")

    import_rva, import_size = struct.unpack_from("<II", pe, optional + 120)
    iat_rva, iat_size = struct.unpack_from("<II", pe, optional + 208)
    if (import_rva, import_size) != (idata["rva"], 0x28):
        fail("Import Directory RVA/size does not match the single descriptor + null descriptor profile")
    if (iat_rva, iat_size) != (idata["rva"] + 0xA0, 0x18):
        fail("IAT data directory does not cover exactly the two entries and null terminator")

    descriptor_offset = rva_to_offset(import_rva, 40, sections, len(pe))
    oft, timestamp, forwarder, name_rva, first_thunk = struct.unpack_from("<IIIII", pe, descriptor_offset)
    if (oft, timestamp, forwarder, name_rva, first_thunk) != (
        idata["rva"] + 0xC0, 0, 0, idata["rva"] + 0x40, idata["rva"] + 0xA0
    ):
        fail("import descriptor does not match the exact KERNEL32/ILT/IAT tuple")
    if pe[descriptor_offset + 20:descriptor_offset + 40] != bytes(20):
        fail("null import descriptor is not completely zero")

    ilt_offset = rva_to_offset(idata["rva"] + 0xC0, 24, sections, len(pe))
    iat_offset = rva_to_offset(idata["rva"] + 0xA0, 24, sections, len(pe))
    hint_raise_offset = rva_to_offset(idata["rva"] + 0x60, 17, sections, len(pe))
    hint_unwind_offset = rva_to_offset(idata["rva"] + 0x78, 14, sections, len(pe))
    ilt = (u64(pe, ilt_offset), u64(pe, ilt_offset + 8), u64(pe, ilt_offset + 16))
    iat = (u64(pe, iat_offset), u64(pe, iat_offset + 8), u64(pe, iat_offset + 16))
    expected_thunks = (idata["rva"] + 0x60, idata["rva"] + 0x78, 0)
    if ilt != expected_thunks:
        fail("ILT does not contain exactly the two admitted named thunks and null terminator")
    if iat != expected_thunks:
        fail("IAT does not mirror exactly the two admitted named thunks and null terminator")
    if u16(pe, hint_raise_offset) != 0 or u16(pe, hint_unwind_offset) != 0:
        fail("import-by-name hints are not both zero")
    dll_name = c_string(pe, rva_to_offset(idata["rva"] + 0x40, 13, sections, len(pe)), 13, "DLL name")
    raise_name = c_string(pe, hint_raise_offset + 2, 15, "RaiseException import")
    unwind_name = c_string(pe, hint_unwind_offset + 2, 12, "RtlUnwindEx import")
    if (dll_name, raise_name, unwind_name) != ("KERNEL32.dll", "RaiseException", "RtlUnwindEx"):
        fail("raw PE import identity is not exactly KERNEL32.dll!RaiseException + RtlUnwindEx")

    occupied = (
        (0x00, 0x28), (0x40, 0x4D), (0x60, 0x71),
        (0x78, 0x86), (0xA0, 0xB8), (0xC0, 0xD8),
    )
    idata_bytes = pe[idata["raw_pointer"]:idata["raw_pointer"] + idata["raw_size"]]
    if len(idata_bytes) != 0x200:
        fail("raw .idata section bytes are truncated")
    for index, value in enumerate(idata_bytes):
        if value and not any(start <= index < end for start, end in occupied):
            fail(f".idata has an unexpected nonzero byte at +0x{index:X}")

    return {
        "machine": machine, "image_size": image_size, "sections": sections,
        "idata": idata, "text": text, "import_rva": import_rva,
        "import_size": import_size, "iat_rva": iat_rva, "iat_size": iat_size,
    }


def verify_callsite(pe: bytes, sections: list[dict[str, int]], text: dict[str, int],
                    sidecar: dict[str, Any], expected_iat_rva: int, symbol: str) -> None:
    code_offset = sidecar.get("callsite_code_offset")
    if not isinstance(code_offset, int) or code_offset < 26 or code_offset + 12 > text["virtual_size"]:
        fail(f"{symbol} callsite offset or ABI prefix is outside .text")
    if code_offset < sidecar.get("owner_code_start_offset", -1) or code_offset + 6 > sidecar.get("owner_code_end_offset", -1):
        fail(f"{symbol} callsite is outside its source-bound EHANDLER owner range")
    call_rva = text["rva"] + code_offset
    if sidecar.get("callsite_rva") != call_rva:
        fail(f"{symbol} sidecar callsite RVA does not match .text RVA plus code offset")
    call_file = rva_to_offset(call_rva, 6, sections, len(pe))
    prefix_file = rva_to_offset(call_rva - 26, 26, sections, len(pe))
    if prefix_file + 26 != call_file:
        fail(f"{symbol} callsite ABI prefix is not contiguous in the raw image")
    call_bytes = pe[call_file:call_file + 6]
    if call_bytes[:2] != b"\xFF\x15":
        fail(f"{symbol} callsite is not FF 15 disp32")
    if sidecar.get("callsite_bytes_hex") != call_bytes.hex():
        fail(f"{symbol} sidecar callsite bytes differ from raw final PE")
    displacement = struct.unpack_from("<i", call_bytes, 2)[0]
    target_rva = call_rva + 6 + displacement
    if target_rva != expected_iat_rva or sidecar.get("iat_rva") != expected_iat_rva:
        fail(f"{symbol} RIP-relative IAT target is not the exact admitted thunk")
    if sidecar.get("call_instruction") != "FF 15 disp32 ; call qword ptr [rip+disp32]":
        fail(f"{symbol} call instruction metadata is not the approved indirect IAT call")
    if symbol == "RtlUnwindEx":
        if pe[prefix_file:call_file] != EXPECTED_PREFIX:
            fail("RtlUnwindEx register/stack argument setup differs from the six-argument ABI contract")
        if pe[call_file + 6:call_file + 12] != EXPECTED_POST_CALL:
            fail("RtlUnwindEx post-call stack restoration/test return sequence is invalid")
        if sidecar.get("argument_count") != 6 or sidecar.get("calling_convention") != "Windows-x64":
            fail("RtlUnwindEx callsite ABI sidecar is incomplete")
        if (sidecar.get("caller_shadow_space_bytes"), sidecar.get("stack_argument_bytes"),
            sidecar.get("callsite_stack_allocation_bytes")) != (32, 16, 48):
            fail("RtlUnwindEx caller shadow/stack-argument allocation is invalid")
        if sidecar.get("imported_dll") != "KERNEL32.dll" or sidecar.get("imported_symbol") != "RtlUnwindEx":
            fail("RtlUnwindEx sidecar import identity is invalid")
        if sidecar.get("imported_symbols") != EXPECTED_IMPORTS:
            fail("RtlUnwindEx sidecar does not admit exactly the two C3 imports")
    else:
        if sidecar.get("imported_dll") != "KERNEL32.dll" or sidecar.get("imported_symbol") != "RaiseException":
            fail("RaiseException sidecar import identity is invalid")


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
        fail("workflow source SHA does not match checked-out exact head")
    if report["source_commit"] != actual_head or report["workflow_commit"] != actual_head:
        fail("evidence is not bound to the exact source/workflow head")
    if report["qualified_parent_c2c"] != PARENT_C2C:
        fail("C3.0 does not name the exact C2C-qualified parent")
    if report["total"] != report["passed"] + report["failed"] or report["passed"] != report["total"]:
        fail("assertion accounting is inconsistent")
    if report["mutation_rejections"] < 12:
        fail("C3.0 did not reject the minimum adversarial import mutation corpus")

    for path, expected_hash, label in (
        (DLL, report["final_pe_sha256"], "final PE"),
        (RAISE_REPORT, report["raise_callsite_report_sha256"], "RaiseException callsite sidecar"),
        (UNWIND_REPORT, report["rtlunwindex_callsite_report_sha256"], "RtlUnwindEx callsite sidecar"),
    ):
        if sha256(path) != expected_hash:
            fail(f"{label} SHA-256 differs from the C3.0 evidence record")

    header_path = Path(report["winnt_header_path"])
    if sha256(header_path) != report["winnt_header_sha256"]:
        fail("installed Windows SDK winnt.h bytes no longer match the captured SHA-256")
    if report["windows_sdk_version"] != "10.0.26100.0":
        fail("SDK version is not the pinned Windows Server 2025 SDK")
    declaration = report["rtlunwindex_declaration"]
    expected_types = (
        "PVOID TargetFrame", "PVOID TargetIp", "PEXCEPTION_RECORD ExceptionRecord",
        "PVOID ReturnValue", "PCONTEXT ContextRecord", "PUNWIND_HISTORY_TABLE HistoryTable",
    )
    if "RtlUnwindEx" not in declaration or any(item not in declaration for item in expected_types):
        fail("reported RtlUnwindEx declaration does not contain the six exact SDK parameter types")
    if "RtlUnwind" not in report["rtlunwind_declaration"]:
        fail("the four-argument RtlUnwind alternative was not captured for comparison")

    pe_bytes = DLL.read_bytes()
    pe = parse_pe_and_imports(pe_bytes)
    if report["final_pe_sha256"] != hashlib.sha256(pe_bytes).hexdigest():
        fail("raw final PE hash differs from the report")
    if report["image_size"] != pe["image_size"]:
        fail("PE SizeOfImage differs from evidence")
    if report["import_directory_rva"] != f"0x{pe['import_rva']:08X}" or report["import_directory_size"] != pe["import_size"]:
        fail("raw Import Directory RVA/size differs from evidence")
    if report["iat_directory_rva"] != f"0x{pe['iat_rva']:08X}" or report["iat_directory_size"] != pe["iat_size"]:
        fail("raw IAT data directory RVA/size differs from evidence")
    if report["imported_dll"] != "KERNEL32.dll" or report["imported_symbols"] != EXPECTED_IMPORTS:
        fail("reported imports differ from the independently parsed two-symbol import table")

    raise_sidecar = load_json(RAISE_REPORT)
    unwind_sidecar = load_json(UNWIND_REPORT)
    for symbol, sidecar in (("RaiseException", raise_sidecar), ("RtlUnwindEx", unwind_sidecar)):
        if sidecar.get("source_commit") != actual_head or sidecar.get("workflow_commit") != actual_head:
            fail(f"{symbol} sidecar does not bind the exact source/workflow SHA")
        if sidecar.get("final_pe_sha256") != report["final_pe_sha256"]:
            fail(f"{symbol} sidecar is not bound to the final PE hash")
        if sidecar.get("api_invocation_enabled", False) or sidecar.get("api_executed", False):
            fail(f"{symbol} callsite evidence incorrectly enables or reports API execution")
    verify_callsite(pe_bytes, pe["sections"], pe["text"], raise_sidecar,
                    int(report["raiseexception_iat_rva"], 16), "RaiseException")
    verify_callsite(pe_bytes, pe["sections"], pe["text"], unwind_sidecar,
                    int(report["rtlunwindex_iat_rva"], 16), "RtlUnwindEx")

    module_base = hex_value(report["loaded_module_base_hex"], "loaded module base")
    raise_iat_rva = int(report["raiseexception_iat_rva"], 16)
    unwind_iat_rva = int(report["rtlunwindex_iat_rva"], 16)
    expected_raise_slot = module_base + raise_iat_rva
    expected_unwind_slot = module_base + unwind_iat_rva
    if expected_raise_slot > 0xFFFFFFFFFFFFFFFF or expected_unwind_slot > 0xFFFFFFFFFFFFFFFF:
        fail("loaded IAT slot address arithmetic overflowed")
    if hex_value(report["raiseexception_iat_slot_address_hex"], "RaiseException IAT slot") != expected_raise_slot:
        fail("loaded RaiseException slot address is not module base plus raw IAT RVA")
    if hex_value(report["rtlunwindex_iat_slot_address_hex"], "RtlUnwindEx IAT slot") != expected_unwind_slot:
        fail("loaded RtlUnwindEx slot address is not module base plus raw IAT RVA")
    raise_target = hex_value(report["raiseexception_iat_target_hex"], "RaiseException IAT target")
    unwind_target = hex_value(report["rtlunwindex_iat_target_hex"], "RtlUnwindEx IAT target")
    raise_export = hex_value(report["kernel32_raiseexception_export_hex"], "Kernel32 RaiseException export")
    unwind_export = hex_value(report["kernel32_rtlunwindex_export_hex"], "Kernel32 RtlUnwindEx export")
    if raise_target != raise_export or unwind_target != unwind_export:
        fail("live loaded IAT targets do not match the Kernel32 GetProcAddress results")
    if not report["live_iat_resolution_verified"] or not report["raw_import_layout_verified"]:
        fail("raw import layout or live IAT resolution was not verified")
    if report["loaded_address_values_invalidated_after_freelibrary"] is not True:
        fail("evidence does not mark loaded module addresses invalid after FreeLibrary")

    disabled = (
        "api_invocation_enabled", "api_executed", "catch_scope_selection_enabled",
        "catch_transfer_enabled", "cleanup_execution_enabled",
        "exception_object_lifecycle_enabled", "cpuid_executed", "xgetbv_executed",
    )
    if any(report[name] for name in disabled):
        fail("C3.0 crossed the API execution, catch selection/transfer, cleanup, object-lifecycle or CPUID boundary")
    if not report["default_dynamic_library_no_import_verified"] or not report["c2b1_single_import_profile_preserved"]:
        fail("C3.0 weakened the default no-import or qualified C2B.1 import profile")

    print(
        "PASS: C3.0 exact SDK declaration, independently parsed raw PE imports and callsites, "
        "live loader-resolved Kernel32 IAT, C2B.1/default-profile preservation and mutation corpus"
    )
    print(
        f"C3.0 assertions: {report['passed']} PASS / {report['failed']} FAIL; "
        f"mutations rejected={report['mutation_rejections']}; head={actual_head}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
