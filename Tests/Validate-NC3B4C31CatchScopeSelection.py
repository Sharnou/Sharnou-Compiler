#!/usr/bin/env python3
"""Independent C3.1 closed-schema, raw-PE, SDK-layout and catch-selector verifier."""
from __future__ import annotations

import hashlib
import json
import re
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

import jsonschema

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build" / "NC3B" / "SEH4C31"
EVIDENCE = BUILD / "c3-1-catch-scope-selection-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C31-CatchScopeSelection-Evidence-v1.schema.json"
DLL = BUILD / "CatchScopeOwner.dll"
C30_BUILD = ROOT / "Build" / "NC3B" / "SEH4C3"
C30_REPORT = C30_BUILD / "c3-api-import-admission-evidence.json"
C30_DLL = C30_BUILD / "CatchTransferImportOwner.dll"
C30_HEAD = "db0732c287f7739007eaa447ae27bef44b52fe9f"
C2C_HEAD = "2035d416bc5997175ad9a6f126fd1832d0db5dd9"
PERSONALITY_BYTES = bytes.fromhex("b801000000ccc3")
EXPECTED_IMPORTS = ("RaiseException", "RtlUnwindEx")
FIELD_NAMES = (
    "ControlPc", "ImageBase", "FunctionEntry", "EstablisherFrame", "TargetIp",
    "ContextRecord", "LanguageHandler", "HandlerData", "HistoryTable", "ScopeIndex", "Fill0",
)
FIELD_TYPES = (
    {"ULONG64", "DWORD64", "ULONGLONG"},
    {"ULONG64", "DWORD64", "ULONGLONG"},
    {"PRUNTIME_FUNCTION"},
    {"ULONG64", "DWORD64", "ULONGLONG"},
    {"ULONG64", "DWORD64", "ULONGLONG"},
    {"PCONTEXT"},
    {"PEXCEPTION_ROUTINE"},
    {"PVOID"},
    {"PUNWIND_HISTORY_TABLE", "struct _UNWIND_HISTORY_TABLE *", "struct _UNWIND_HISTORY_TABLE*"},
    {"ULONG", "DWORD"},
    {"ULONG", "DWORD"},
)


def fail(message: str) -> None:
    raise SystemExit(f"C3.1 independent validation failed: {message}")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    if not path.is_file():
        fail(f"required file is missing: {path}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        fail(f"required JSON file is missing: {path}")
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot parse {path.name}: {exc}")
    if not isinstance(value, dict):
        fail(f"{path.name} root must be a JSON object")
    return value


def require(condition: bool, message: str) -> None:
    if not condition:
        fail(message)


def u16(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 2 > len(data):
        fail(f"U16 read out of raw-image bounds at 0x{offset:X}")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 4 > len(data):
        fail(f"U32 read out of raw-image bounds at 0x{offset:X}")
    return struct.unpack_from("<I", data, offset)[0]


def u64(data: bytes, offset: int) -> int:
    if offset < 0 or offset + 8 > len(data):
        fail(f"U64 read out of raw-image bounds at 0x{offset:X}")
    return struct.unpack_from("<Q", data, offset)[0]


def hexint(value: Any, width: int, label: str) -> int:
    if not isinstance(value, str) or not re.fullmatch(r"0x[0-9A-Fa-f]{%d}" % width, value):
        fail(f"{label} is not a fixed-width hexadecimal value")
    return int(value[2:], 16)


def rva_to_offset(rva: int, size: int, sections: list[dict[str, Any]], file_size: int) -> int:
    if rva < 0 or size <= 0 or rva + size > 0x1_0000_0000:
        fail("RVA range is empty or overflows PE32 address arithmetic")
    matches: list[int] = []
    for section in sections:
        begin = section["rva"]
        end = begin + section["raw_size"]
        if rva >= begin and rva + size <= end:
            offset = section["raw_pointer"] + (rva - begin)
            if offset < 0 or offset + size > file_size:
                fail("RVA-to-file mapping escapes the raw PE file")
            matches.append(offset)
    if len(matches) != 1:
        fail(f"RVA 0x{rva:08X} / size {size} does not map to exactly one raw section")
    return matches[0]


def read_ascii_z(data: bytes, offset: int, maximum: int, label: str) -> str:
    if offset < 0 or maximum < 1 or offset + maximum > len(data):
        fail(f"{label} extent is outside raw PE bytes")
    end = data.find(b"\0", offset, offset + maximum)
    if end < 0:
        fail(f"{label} is not NUL terminated in the admitted extent")
    try:
        return data[offset:end].decode("ascii", errors="strict")
    except UnicodeDecodeError:
        fail(f"{label} contains non-ASCII bytes")


def parse_pe(data: bytes) -> dict[str, Any]:
    require(len(data) >= 512 and data[:2] == b"MZ", "final DLL is not a complete MZ image")
    pe_offset = u32(data, 0x3C)
    require(pe_offset >= 0x40 and pe_offset + 24 <= len(data), "e_lfanew is invalid")
    require(data[pe_offset:pe_offset + 4] == b"PE\0\0", "PE signature is missing")
    machine = u16(data, pe_offset + 4)
    require(machine == 0x8664, f"COFF machine is 0x{machine:04X}, expected AMD64")
    section_count = u16(data, pe_offset + 6)
    optional_size = u16(data, pe_offset + 20)
    optional = pe_offset + 24
    require(optional_size >= 0xF0 and optional + optional_size <= len(data), "PE32+ optional header is truncated")
    require(u16(data, optional) == 0x20B, "optional header is not PE32+")
    image_size = u32(data, optional + 56)
    directory_count = u32(data, optional + 108)
    require(image_size > 0 and directory_count >= 16, "SizeOfImage or data-directory count is invalid")
    section_table = optional + optional_size
    require(section_count == 7, f"section count {section_count} differs from the compiler's closed seven-section DLL profile")
    require(section_table + section_count * 40 <= len(data), "section table exceeds raw image")
    sections: list[dict[str, Any]] = []
    names: list[str] = []
    for index in range(section_count):
        offset = section_table + index * 40
        try:
            name = data[offset:offset + 8].split(b"\0", 1)[0].decode("ascii")
        except UnicodeDecodeError:
            fail("PE section name is not ASCII")
        record = {
            "index": index,
            "name": name,
            "virtual_size": u32(data, offset + 8),
            "rva": u32(data, offset + 12),
            "raw_size": u32(data, offset + 16),
            "raw_pointer": u32(data, offset + 20),
            "characteristics": u32(data, offset + 36),
            "header_offset": offset,
        }
        require(record["virtual_size"] > 0, f"section {name} has zero virtual size")
        require(record["rva"] + record["virtual_size"] <= image_size, f"section {name} escapes SizeOfImage")
        require(record["raw_pointer"] + record["raw_size"] <= len(data), f"section {name} escapes raw PE")
        sections.append(record)
        names.append(name)
    for name in (".text", ".rdata", ".idata", ".reloc", ".edata", ".pdata", ".xdata"):
        require(names.count(name) == 1, f"expected exactly one {name} section")
    by_name = {section["name"]: section for section in sections}
    text = by_name[".text"]
    idata = by_name[".idata"]
    pdata = by_name[".pdata"]
    xdata = by_name[".xdata"]
    require((text["characteristics"] & 0xE0000000) == 0x60000000, ".text is not read/execute/non-writable")
    require((idata["virtual_size"], idata["raw_size"], idata["characteristics"]) == (0x200, 0x200, 0xC0000040),
            ".idata differs from the exact read/write/non-executable C3.0 import profile")
    require((xdata["characteristics"] & 0xA0000000) == 0 and (xdata["characteristics"] & 0x40000000) != 0,
            ".xdata is not read-only/non-executable")

    import_rva, import_size = struct.unpack_from("<II", data, optional + 120)
    iat_rva, iat_size = struct.unpack_from("<II", data, optional + 208)
    exception_rva, exception_size = struct.unpack_from("<II", data, optional + 136)
    require((import_rva, import_size) == (idata["rva"], 0x28), "Import Directory RVA/size is not the exact one-descriptor profile")
    require((iat_rva, iat_size) == (idata["rva"] + 0xA0, 0x18), "IAT data directory is not the exact two-thunk extent")
    require(exception_rva == pdata["rva"] and exception_size >= 12 and exception_size % 12 == 0,
            "Exception Directory is not a complete .pdata RUNTIME_FUNCTION array")
    descriptor = rva_to_offset(import_rva, 40, sections, len(data))
    descriptor_fields = struct.unpack_from("<IIIII", data, descriptor)
    require(descriptor_fields == (idata["rva"] + 0xC0, 0, 0, idata["rva"] + 0x40, idata["rva"] + 0xA0),
            "Import descriptor is not exact KERNEL32.dll ILT/IAT tuple")
    require(data[descriptor + 20:descriptor + 40] == bytes(20), "null import descriptor is not all zero")
    dll_name_offset = rva_to_offset(idata["rva"] + 0x40, 13, sections, len(data))
    dll_name = read_ascii_z(data, dll_name_offset, 13, "import DLL name")
    raise_hint = rva_to_offset(idata["rva"] + 0x60, 17, sections, len(data))
    unwind_hint = rva_to_offset(idata["rva"] + 0x78, 14, sections, len(data))
    raise_name = read_ascii_z(data, raise_hint + 2, 15, "RaiseException import name")
    unwind_name = read_ascii_z(data, unwind_hint + 2, 12, "RtlUnwindEx import name")
    require(dll_name == "KERNEL32.dll" and raise_name == "RaiseException" and unwind_name == "RtlUnwindEx",
            "actual raw PE import identity is not exactly KERNEL32.dll!RaiseException + RtlUnwindEx")
    require(u16(data, raise_hint) == 0 and u16(data, unwind_hint) == 0, "import-by-name hint values are not zero")
    ilt = rva_to_offset(idata["rva"] + 0xC0, 24, sections, len(data))
    iat = rva_to_offset(idata["rva"] + 0xA0, 24, sections, len(data))
    expected = (idata["rva"] + 0x60, idata["rva"] + 0x78, 0)
    require(tuple(u64(data, ilt + n * 8) for n in range(3)) == expected, "ILT thunks differ from exact two named imports")
    require(tuple(u64(data, iat + n * 8) for n in range(3)) == expected, "raw IAT does not mirror exact named thunks")
    occupied = ((0, 0x28), (0x40, 0x4D), (0x60, 0x71), (0x78, 0x86), (0xA0, 0xB8), (0xC0, 0xD8))
    idata_bytes = data[idata["raw_pointer"]:idata["raw_pointer"] + idata["raw_size"]]
    for index, value in enumerate(idata_bytes):
        if value and not any(start <= index < end for start, end in occupied):
            fail(f".idata contains unexpected nonzero byte at +0x{index:X}")

    pdata_offset = rva_to_offset(exception_rva, exception_size, sections, len(data))
    runtime_functions: list[dict[str, int]] = []
    previous_end = 0
    for index in range(exception_size // 12):
        offset = pdata_offset + index * 12
        begin, end, unwind = struct.unpack_from("<III", data, offset)
        require(begin < end, f".pdata row {index} has an empty or reversed function interval")
        require(index == 0 or begin >= previous_end, f".pdata row {index} overlaps or is unsorted")
        previous_end = end
        runtime_functions.append({
            "index": index, "begin_rva": begin, "end_rva": end, "unwind_rva": unwind,
            "row_rva": exception_rva + index * 12, "raw_offset": offset,
        })
    return {
        "machine": machine, "image_size": image_size, "sections": sections, "by_name": by_name,
        "text": text, "idata": idata, "pdata": pdata, "xdata": xdata,
        "import_rva": import_rva, "import_size": import_size, "iat_rva": iat_rva, "iat_size": iat_size,
        "exception_rva": exception_rva, "exception_size": exception_size,
        "runtime_functions": runtime_functions,
    }


def parse_handler_data(data: bytes, offset: int, size: int, owner_begin: int, owner_end: int) -> list[dict[str, int]]:
    require(size == 160 and offset >= 0 and offset + size <= len(data), "HandlerData raw extent is not exact four-scope payload")
    require(u32(data, offset) == 0x48454853, "HandlerData magic is not SHEH")
    require((u16(data, offset + 4), u16(data, offset + 6), u32(data, offset + 8),
             u32(data, offset + 12), u16(data, offset + 16), u16(data, offset + 18), u32(data, offset + 28))
            == (1, 32, 160, 4, 32, 0, 0), "HandlerData header/version/size/count/flags/reserved contract is invalid")
    require((u32(data, offset + 20), u32(data, offset + 24)) == (owner_begin, owner_end),
            "HandlerData header owner range differs from current RUNTIME_FUNCTION")
    scopes = []
    sibling_orders: set[tuple[int, int]] = set()
    for index in range(4):
        at = offset + 32 + index * 32
        begin, end, handler_begin, handler_end, filter_rva, parent = struct.unpack_from("<IIIIII", data, at)
        kind, flags, depth, order = struct.unpack_from("<HHHH", data, at + 24)
        require(begin < end and owner_begin <= begin < end <= owner_end, f"scope {index} protected interval escapes current owner")
        require(handler_begin < handler_end and filter_rva == 0, f"scope {index} handler/filter interval is invalid or filtered")
        require(kind in (1, 2) and flags == 0, f"scope {index} kind/flags are not in v1 profile")
        if parent == 0xFFFFFFFF:
            require(depth == 0, f"root scope {index} does not have lexical depth zero")
        else:
            require(parent < index, f"scope {index} parent does not precede child")
            parent_scope = scopes[parent]
            require(parent_scope["begin"] <= begin and end <= parent_scope["end"] and
                    (begin, end) != (parent_scope["begin"], parent_scope["end"]),
                    f"scope {index} is not strictly contained in its parent")
            require(depth == parent_scope["depth"] + 1, f"scope {index} depth is not parent depth plus one")
        key = (parent, order)
        require(key not in sibling_orders, f"scope {index} duplicates sibling order")
        sibling_orders.add(key)
        scopes.append({
            "index": index, "begin": begin, "end": end, "handler_begin": handler_begin,
            "handler_end": handler_end, "filter": filter_rva, "parent": parent,
            "kind": kind, "flags": flags, "depth": depth, "order": order,
        })
    require(scopes[0]["kind"] == 1 and scopes[0]["parent"] == 0xFFFFFFFF and scopes[0]["depth"] == 0,
            "scope 0 is not the root catch")
    require(scopes[1]["kind"] == scopes[2]["kind"] == 1 and scopes[1]["parent"] == scopes[2]["parent"] == 0,
            "scopes 1/2 are not sibling catch candidates")
    require(scopes[1]["begin"] == scopes[2]["begin"] and scopes[1]["end"] == scopes[2]["end"],
            "sibling catch intervals are not identical for deterministic order test")
    require((scopes[1]["order"], scopes[2]["order"]) == (7, 2), "sibling scope order fixtures differ")
    require(scopes[3]["kind"] == 2 and scopes[3]["parent"] == 0xFFFFFFFF and scopes[3]["depth"] == 0,
            "scope 3 is not the root cleanup metadata record")
    return scopes


def check_sdk_layout(header_path: Path, report: dict[str, Any]) -> None:
    require(header_path.is_file(), f"SDK header is not present on validation host: {header_path}")
    raw = header_path.read_bytes()
    require(sha256_bytes(raw) == report["winnt_header_sha256"], "winnt.h SHA-256 differs from the recorded SDK identity")
    text = raw.decode("utf-8", errors="replace")
    clean = re.sub(r"/\*.*?\*/|//[^\r\n]*", " ", text, flags=re.S)
    pattern = re.compile(
        r"\bstruct\s+_DISPATCHER_CONTEXT\s*\{(?P<body>.*?)\}",
        re.I | re.S,
    )
    definitions = list(pattern.finditer(clean))
    require(1 <= len(definitions) <= 4,
            f"SDK DISPATCHER_CONTEXT declaration count {len(definitions)} is outside 1..4")
    signatures: set[str] = set()
    offsets: dict[str, int] = {}
    fields_out = None
    candidate_count = 0
    diagnostics: list[str] = []
    for definition in definitions:
        declarations = [item.strip() for item in definition.group("body").split(";") if item.strip()]
        # The unpreprocessed SDK header may contain architecture-conditional
        # dispatcher variants. Select the exact AMD64 11-field form rather than
        # interpreting an ARM/ARM64 form as the active x64 callback contract.
        if len(declarations) != 11:
            first = " ".join(declarations[0].split()) if declarations else "<empty>"
            diagnostics.append(f"field_count={len(declarations)}; first={first}")
            continue
        first_token = " ".join(declarations[0].split())
        first_match = re.fullmatch(
            r"(?P<type>.+?)(?P<separator>\s*\*\s*|\s+)(?P<name>[A-Za-z_][A-Za-z0-9_]*)",
            first_token,
        )
        if first_match is None:
            diagnostics.append(f"unparsed_first_field={first_token}")
            continue
        first_type = first_match.group("type").strip()
        if "*" in first_match.group("separator") or first_type.endswith("*"):
            first_type = first_type.rstrip("*").rstrip() + " *"
        if first_match.group("name") != "ControlPc" or first_type not in FIELD_TYPES[0]:
            diagnostics.append(f"non_AMD64_first_field={first_token}")
            continue

        cursor = 0
        fields = []
        signature = []
        candidate_offsets: dict[str, int] = {}
        for index, declaration in enumerate(declarations):
            token = " ".join(declaration.split())
            # winnt.h spells HistoryTable as a pointer-to-struct, sometimes
            # without whitespace between '*' and the identifier.
            match = re.fullmatch(
                r"(?P<type>.+?)(?P<separator>\s*\*\s*|\s+)(?P<name>[A-Za-z_][A-Za-z0-9_]*)",
                token,
            )
            require(match is not None, f"unsupported AMD64 SDK field declaration: {token}")
            field_type = match.group("type").strip()
            if "*" in match.group("separator") or field_type.endswith("*"):
                field_type = field_type.rstrip("*").rstrip() + " *"
            name = match.group("name")
            require(name == FIELD_NAMES[index],
                    f"AMD64 SDK DISPATCHER_CONTEXT field order mismatch at {index}: {name}")
            require(field_type in FIELD_TYPES[index],
                    f"AMD64 SDK DISPATCHER_CONTEXT type mismatch for {name}: {field_type}")
            size = 4 if index >= 9 else 8
            align = size
            cursor = (cursor + align - 1) & ~(align - 1)
            fields.append({"name": name, "type": field_type, "offset": cursor, "size": size})
            signature.append(f"{field_type} {name}")
            candidate_offsets[name] = cursor
            cursor += size
        require((cursor + 7) & ~7 == 80,
                f"AMD64 SDK DISPATCHER_CONTEXT computed size is {cursor}, expected 80")
        signatures.add(";".join(signature))
        candidate_count += 1
        if fields_out is None:
            fields_out = fields
            offsets = candidate_offsets

    require(fields_out is not None and len(signatures) >= 1,
            "SDK header contains no exact 11-field AMD64 DISPATCHER_CONTEXT: " + " || ".join(diagnostics))
    require(len(signatures) == 1, "AMD64 SDK DISPATCHER_CONTEXT declaration variants disagree")
    normalized = next(iter(signatures))
    require(candidate_count == report["dispatcher_context_declaration_count"],
            "SDK AMD64 declaration count differs from evidence")
    require(normalized == report["dispatcher_context_signature"],
            "normalized SDK DispatcherContext signature differs from evidence")
    require(sha256_bytes(normalized.encode("utf-8")) == report["dispatcher_context_signature_sha256"],
            "normalized SDK DispatcherContext signature hash is invalid")
    require(fields_out == report["dispatcher_context_fields"],
            "SDK DispatcherContext field types/offsets differ from evidence")
    require(offsets == report["dispatcher_context_offsets"],
            "SDK DispatcherContext offset map differs from evidence")
    require((cursor + 7) & ~7 == report["dispatcher_context_size_bytes"],
            "SDK DispatcherContext size differs from evidence")
    require(report["dispatcher_context_declaration_count"] >= 1,
            "SDK AMD64 DispatcherContext declaration count is empty")
def check_callsite(data: bytes, sections: list[dict[str, Any]], text: dict[str, Any],
                   sidecar: dict[str, Any], expected_iat_rva: int, symbol: str,
                   require_api_disabled: bool = True) -> None:
    offset = sidecar.get("callsite_code_offset")
    require(isinstance(offset, int) and 0 <= offset and offset + 6 <= text["virtual_size"],
            f"{symbol} callsite offset is outside .text")
    require(offset >= sidecar.get("owner_code_start_offset", -1) and offset + 6 <= sidecar.get("owner_code_end_offset", -1),
            f"{symbol} callsite is outside its owner range")
    call_rva = text["rva"] + offset
    require(sidecar.get("callsite_rva") == call_rva, f"{symbol} sidecar callsite RVA is invalid")
    call_offset = rva_to_offset(call_rva, 6, sections, len(data))
    call_bytes = data[call_offset:call_offset + 6]
    require(call_bytes[:2] == b"\xFF\x15", f"{symbol} callsite is not the approved indirect IAT call")
    require(call_bytes.hex() == sidecar.get("callsite_bytes_hex"), f"{symbol} sidecar bytes differ from final PE")
    displacement = struct.unpack_from("<i", call_bytes, 2)[0]
    target = call_rva + 6 + displacement
    require(target == expected_iat_rva and sidecar.get("iat_rva") == expected_iat_rva,
            f"{symbol} RIP-relative call does not resolve to the approved IAT slot")
    require(sidecar.get("call_instruction") == "FF 15 disp32 ; call qword ptr [rip+disp32]",
            f"{symbol} sidecar instruction metadata is invalid")
    if require_api_disabled:
        require(sidecar.get("api_invocation_enabled") is False and sidecar.get("api_executed") is False,
                f"{symbol} sidecar crosses the API import-only boundary")


def main() -> int:
    jsonschema.Draft202012Validator.check_schema(load_json(SCHEMA))
    report = load_json(EVIDENCE)
    errors = sorted(jsonschema.Draft202012Validator(load_json(SCHEMA)).iter_errors(report),
                    key=lambda error: list(error.absolute_path))
    if errors:
        fail("closed evidence schema: " + "; ".join(
            f"{list(error.absolute_path)}: {error.message}" for error in errors[:10]
        ))

    head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, check=True,
                          capture_output=True, text=True).stdout.strip().lower()
    require(report["source_commit"] == head and report["workflow_commit"] == head,
            "report is not bound to exact checked-out source/workflow HEAD")
    require(report["qualified_c3_0_parent_commit"] == C30_HEAD and report["qualified_c2c_parent_commit"] == C2C_HEAD,
            "C3.1 parent hashes differ from the qualified C3.0/C2C ancestry")
    c30 = load_json(C30_REPORT)
    require(sha256_file(C30_REPORT) == report["c3_0_report_sha256"], "C3.0 predecessor report hash differs")
    require(c30["source_commit"] == head and c30["workflow_commit"] == head and
            c30["qualified_parent_c2c"] == C2C_HEAD and c30["result"] == "PASS_C3_API_IMPORT_ADMISSION" and
            c30["failed"] == 0 and c30["api_invocation_enabled"] is False and c30["api_executed"] is False,
            "C3.0 predecessor report is not a successful import-only exact-head report")
    require(sha256_file(C30_DLL) == report["c3_0_final_pe_sha256"] == c30["final_pe_sha256"],
            "C3.0 predecessor DLL hash differs from its exact-head report")

    final_hash = sha256_file(DLL)
    require(final_hash == report["final_pe_sha256"], "C3.1 final PE SHA-256 differs from the report")
    pe_bytes = DLL.read_bytes()
    pe = parse_pe(pe_bytes)
    require(pe["image_size"] == report["image_size"], "SizeOfImage differs from evidence")
    require(pe["import_rva"] == hexint(report["import_directory_rva"], 8, "Import Directory RVA") and
            pe["import_size"] == report["import_directory_size"], "Import Directory differs from report")
    require(pe["iat_rva"] == hexint(report["iat_rva"], 8, "IAT RVA") and
            pe["iat_size"] == report["iat_directory_size"], "IAT data directory differs from report")
    idata = pe["idata"]
    require(hexint(report["raiseexception_iat_rva"], 8, "RaiseException IAT RVA") == idata["rva"] + 0xA0 and
            hexint(report["rtlunwindex_iat_rva"], 8, "RtlUnwindEx IAT RVA") == idata["rva"] + 0xA8,
            "reported API IAT slots differ from raw PE layout")

    # Recompute raw PE owner, .pdata row, UNWIND_INFO, HandlerRVA and HandlerData positions.
    ledger_path = Path(str(DLL) + ".nc3b3a.json")
    manifest_path = Path(str(DLL) + ".unwindinfo.json")
    link_path = Path(str(DLL) + ".unwind-linkmap.json")
    native_path = Path(str(DLL) + ".native-seh-personality.json")
    raise_path = Path(str(DLL) + ".native-seh-raiseexception-callsite.json")
    unwind_path = Path(str(DLL) + ".native-seh-rtlunwindex-callsite.json")
    ledger = load_json(ledger_path)
    manifest = load_json(manifest_path)
    link = load_json(link_path)
    native = load_json(native_path)
    raise_call = load_json(raise_path)
    unwind_call = load_json(unwind_path)
    for sidecar in (ledger, manifest, link, native, raise_call, unwind_call):
        require(sidecar.get("source_commit") == head, "final image sidecar does not bind exact source commit")
    require(link.get("pe_sha256") == final_hash and raise_call.get("final_pe_sha256") == final_hash and
            unwind_call.get("final_pe_sha256") == final_hash, "PE hash differs from a linked/callsite sidecar")
    require(native.get("catch_scope_selection_test_enabled") is True, "native personality manifest lacks explicit C3.1 observer opt-in")
    for flag in ("dispatcher_invocation_enabled", "native_dispatch_enabled", "filters_enabled",
                 "catch_transfer_enabled", "cleanup_execution_enabled", "cpuid_executed", "xgetbv_executed"):
        require(native.get(flag) is False, f"native personality manifest enables forbidden flag {flag}")
    personality = [item for item in native["exports"] if item.get("symbol") == "SharnouSehPersonality"]
    require(len(personality) == 1 and personality[0]["bytes_hex"] == PERSONALITY_BYTES.hex() and
            personality[0]["size_bytes"] == len(PERSONALITY_BYTES) and
            personality[0]["sha256"] == sha256_bytes(PERSONALITY_BYTES),
            "native personality manifest does not bind exact C3.1 observer leaf")

    require(raise_call.get("imported_dll") == "KERNEL32.dll" and raise_call.get("imported_symbol") == "RaiseException",
            "RaiseException callsite sidecar import identity differs")
    require(unwind_call.get("imported_dll") == "KERNEL32.dll" and unwind_call.get("imported_symbol") == "RtlUnwindEx",
            "RtlUnwindEx callsite sidecar import identity differs")
    require(unwind_call.get("api_invocation_enabled") is False and unwind_call.get("api_executed") is False,
            "RtlUnwindEx sidecar crosses the import-only boundary")
    # RaiseException is deliberately invoked to generate the test exception;
    # only RtlUnwindEx remains admitted-but-uninvoked at C3.1.
    require(raise_call.get("handler_entry_observed") is False and
            raise_call.get("dispatcher_invocation_enabled") is False and
            raise_call.get("native_dispatch_enabled") is False and
            raise_call.get("catch_transfer_enabled") is False and
            raise_call.get("cleanup_execution_enabled") is False,
            "RaiseException sidecar crosses the pre-handler/pre-transfer test boundary")
    check_callsite(pe_bytes, pe["sections"], pe["text"], raise_call, idata["rva"] + 0xA0, "RaiseException", require_api_disabled=False)
    check_callsite(pe_bytes, pe["sections"], pe["text"], unwind_call, idata["rva"] + 0xA8, "RtlUnwindEx")
    require(unwind_call["callsite_code_offset"] > raise_call["callsite_code_offset"],
            "RtlUnwindEx import callsite must remain after the noncontinuable RaiseException callsite")

    owners = [item for item in ledger["functions"] if item.get("symbol") == "PersonalityHandlerOwner"]
    manifest_owners = [item for item in manifest["records"] if item.get("symbol") == "PersonalityHandlerOwner"]
    link_owners = [item for item in link["functions"] if item.get("symbol") == "PersonalityHandlerOwner"]
    require(len(owners) == len(manifest_owners) == len(link_owners) == 1, "owner ledger/manifest/link records are not unique")
    owner = owners[0]
    owner_begin = pe["text"]["rva"] + owner["code_start_offset"]
    owner_end = pe["text"]["rva"] + owner["code_end_offset"]
    require(owner_begin < owner_end <= pe["text"]["rva"] + pe["text"]["virtual_size"], "owner function range is outside .text")
    require(owner_begin == hexint(report["owner_function_begin_rva"], 8, "owner begin RVA") and
            owner_end == hexint(report["owner_function_end_rva"], 8, "owner end RVA"), "owner range differs from evidence")
    require(owner["function_id"] == report["owner_function_id"], "owner function ID differs from evidence")

    owner_rows = [row for row in pe["runtime_functions"]
                  if row["begin_rva"] == owner_begin and row["end_rva"] == owner_end]
    require(len(owner_rows) == 1, "owner does not have exactly one matching RUNTIME_FUNCTION")
    owner_row = owner_rows[0]
    require(owner_row["row_rva"] == hexint(report["function_entry_rva"], 8, "FunctionEntry row RVA"),
            "RUNTIME_FUNCTION row RVA differs from evidence")
    require(owner_row["row_rva"] == hexint(report["function_entry_rva"], 8, "FunctionEntry row RVA"),
            "FunctionEntry RVA was not recomputed from the actual .pdata row")
    unwind_offset = rva_to_offset(owner_row["unwind_rva"], 4, pe["sections"], len(pe_bytes))
    unwind_header = pe_bytes[unwind_offset]
    version = unwind_header & 0x7
    flags = unwind_header >> 3
    code_count = pe_bytes[unwind_offset + 2]
    handler_offset = 4 + 2 * (code_count + (code_count & 1))
    handler_rva = u32(pe_bytes, unwind_offset + handler_offset)
    require(version == 1 and flags == 1, "owner UNWIND_INFO is not version 1 EHANDLER")
    require(handler_rva == manifest_owners[0]["handler_rva"] == hexint(report["handler_rva"], 8, "HandlerRVA"),
            "final PE HandlerRVA differs from manifest/evidence")
    handler_data_rva = owner_row["unwind_rva"] + handler_offset + 4
    handler_data_size_offset = rva_to_offset(handler_data_rva, 32, pe["sections"], len(pe_bytes))
    handler_data_size = u32(pe_bytes, handler_data_size_offset + 8)
    scope_count = u32(pe_bytes, handler_data_size_offset + 12)
    require(handler_data_rva % 4 == 0, "HandlerData RVA is not DWORD-aligned")
    require(handler_data_size == 160 and scope_count == 4, "HandlerData is not the exact four-scope v1 payload")
    xdata = pe["xdata"]
    require(handler_data_rva >= xdata["rva"] and handler_data_rva + handler_data_size <= xdata["rva"] + xdata["virtual_size"],
            "HandlerData interval escapes .xdata virtual extent")
    handler_data_offset = rva_to_offset(handler_data_rva, handler_data_size, pe["sections"], len(pe_bytes))
    handler_bytes = pe_bytes[handler_data_offset:handler_data_offset + handler_data_size]
    handler_hash = sha256_bytes(handler_bytes)
    require(handler_hash == report["handler_data_sha256"] == report["remote_handler_data_sha256"],
            "raw PE, remote HandlerData and report SHA-256 disagree")
    require(handler_data_rva == hexint(report["handler_data_rva"], 8, "HandlerData RVA"),
            "HandlerData RVA differs from raw UNWIND_INFO-derived address")
    require(handler_data_size == report["handler_data_size_bytes"], "HandlerData size differs from evidence")
    scopes = parse_handler_data(handler_bytes, 0, handler_data_size, owner_begin, owner_end)
    require(len(scopes) == report["handler_scope_count"], "scope count differs from report")
    require(pe_bytes[rva_to_offset(handler_rva, len(PERSONALITY_BYTES), pe["sections"], len(pe_bytes)):
                     rva_to_offset(handler_rva, len(PERSONALITY_BYTES), pe["sections"], len(pe_bytes)) + len(PERSONALITY_BYTES)]
            == PERSONALITY_BYTES, "raw .text personality leaf differs from the explicit C3.1 observer bytes")

    # Every serialized handler range must identify one owned function and one .pdata row.
    for scope in scopes:
        candidates = [
            fn for fn in ledger["functions"]
            if pe["text"]["rva"] + fn["code_start_offset"] == scope["handler_begin"] and
            pe["text"]["rva"] + fn["code_end_offset"] == scope["handler_end"]
        ]
        require(len(candidates) == 1, f"scope {scope['index']} handler interval does not identify one compiler-owned function")
        matching_rows = [row for row in pe["runtime_functions"]
                         if row["begin_rva"] == scope["handler_begin"] and row["end_rva"] == scope["handler_end"]]
        require(len(matching_rows) == 1, f"scope {scope['index']} handler interval is not one .pdata runtime function")

    # Independently recompute the current ControlPc scope match and deterministic sibling selection.
    base = hexint(report["target_module_base_hex"], 16, "loaded module base")
    control_pc = hexint(report["dispatcher_control_pc_hex"], 16, "DispatcherContext.ControlPc")
    control_rva = hexint(report["dispatcher_control_pc_rva"], 8, "ControlPc RVA")
    require(base > 0 and base + pe["image_size"] > base, "loaded module base/SizeOfImage arithmetic overflows")
    require(control_pc >= base and control_pc - base == control_rva, "ControlPc/ImageBase arithmetic differs from evidence")
    require(owner_begin <= control_rva < owner_end, "ControlPc is outside the active owner function")
    eligible = [scope for scope in scopes if scope["kind"] == 1 and scope["filter"] == 0 and
                scope["begin"] <= control_rva < scope["end"]]
    require(len(eligible) >= 2, "active ControlPc did not make both sibling catch scopes eligible")
    max_depth = max(scope["depth"] for scope in eligible)
    deepest = [scope for scope in eligible if scope["depth"] == max_depth]
    parents = {scope["parent"] for scope in deepest}
    require(len(parents) == 1, "maximum-depth candidates belong to different parents")
    selected = min(deepest, key=lambda scope: (scope["order"], scope["index"]))
    require(selected["index"] == report["selected_scope_index"] == 2,
            "selector did not choose the lowest-order deepest sibling")
    require(report["selector_decision"] == "CANDIDATE_SELECTED", "selector decision is not candidate-selected")
    require(report["selected_function_symbol"] == "CatchSiblingLow", "selected function symbol is incorrect")
    selected_owned = [
        fn for fn in ledger["functions"]
        if pe["text"]["rva"] + fn["code_start_offset"] == selected["handler_begin"] and
        pe["text"]["rva"] + fn["code_end_offset"] == selected["handler_end"]
    ]
    require(len(selected_owned) == 1 and selected_owned[0]["symbol"] == "CatchSiblingLow",
            "selected scope does not resolve to the exact owned CatchSiblingLow function")
    require(selected_owned[0]["function_id"] == report["selected_function_id"], "selected function ID differs from ledger")
    require(selected["handler_begin"] == hexint(report["selected_handler_begin_rva"], 8, "selected HandlerBeginRVA") and
            selected["handler_end"] == hexint(report["selected_handler_end_rva"], 8, "selected HandlerEndRVA"),
            "selected handler range differs from raw HandlerData")
    frame = hexint(report["dispatcher_establisher_frame_hex"], 16, "DispatcherContext.EstablisherFrame")
    require(frame != 0 and frame == hexint(report["callback_establisher_frame_hex"], 16, "callback EstablisherFrame"),
            "callback and DispatcherContext EstablisherFrame differ")
    require(frame == hexint(report["target_frame_candidate_hex"], 16, "TargetFrame candidate"),
            "selector reconstructed TargetFrame instead of using actual EstablisherFrame")
    expected_target_ip = base + selected["handler_begin"]
    require(expected_target_ip < 1 << 64 and
            expected_target_ip == hexint(report["target_ip_candidate_hex"], 16, "TargetIp candidate"),
            "TargetIp candidate is not the exact same-image owned handler entry")

    # Check the SDK-derived callback context pointers and all independently reported absolute addresses.
    require(base == hexint(report["dispatcher_image_base_hex"], 16, "DispatcherContext.ImageBase"),
            "DispatcherContext.ImageBase differs from loaded target module base")
    require(base + owner_row["row_rva"] == hexint(report["dispatcher_function_entry_hex"], 16, "FunctionEntry pointer"),
            "DispatcherContext.FunctionEntry does not point at the active .pdata row")
    require(base + handler_rva == hexint(report["dispatcher_language_handler_hex"], 16, "LanguageHandler"),
            "DispatcherContext.LanguageHandler does not equal base plus HandlerRVA")
    require(base + handler_data_rva == hexint(report["dispatcher_handler_data_hex"], 16, "HandlerData pointer"),
            "DispatcherContext.HandlerData does not equal base plus raw HandlerData RVA")
    callback_context_pointer = hexint(report["callback_context_record_pointer_hex"], 16, "callback PCONTEXT (R8)")
    dispatcher_context_pointer = hexint(report["dispatcher_context_record_hex"], 16, "DispatcherContext.ContextRecord")
    require(callback_context_pointer > 0 and callback_context_pointer % 16 == 0 and
            callback_context_pointer + 1232 <= 0xFFFFFFFFFFFFFFFF,
            "callback PCONTEXT is null, misaligned, or its 1,232-byte extent overflows")
    require(dispatcher_context_pointer > 0 and dispatcher_context_pointer % 16 == 0 and
            dispatcher_context_pointer + 1232 <= 0xFFFFFFFFFFFFFFFF,
            "DispatcherContext.ContextRecord is null, misaligned, or its 1,232-byte extent overflows")
    require(hexint(report["callback_dispatcher_context_pointer_hex"], 16, "callback DispatcherContext") > 0,
            "callback DispatcherContext pointer is null")
    require(report["callback_context_record_sha256_before"] == report["callback_context_record_sha256_after"] and
            report["callback_context_record_unchanged"] is True,
            "callback-argument PCONTEXT bytes changed during selection")
    require(report["dispatcher_context_record_sha256_before"] == report["dispatcher_context_record_sha256_after"] and
            report["dispatcher_context_record_unchanged"] is True,
            "DispatcherContext.ContextRecord bytes changed during selection")
    require(report["dispatcher_context_size_bytes"] == 80, "SDK DispatcherContext structure size differs")
    check_sdk_layout(Path(report["winnt_header_path"]), report)

    # Resolve ownership sidecars and verify no API execution or control transfer was recorded.
    require(report["live_iat_resolution"]["verified"] is True, "Windows live IAT/export identity was not proven")
    require(hexint(report["live_iat_resolution"]["raise_iat_target_hex"], 16, "live RaiseException IAT") ==
            hexint(report["live_iat_resolution"]["kernel32_raise_export_hex"], 16, "Kernel32 RaiseException export"),
            "RaiseException live IAT target differs from Kernel32 export")
    require(hexint(report["live_iat_resolution"]["unwind_iat_target_hex"], 16, "live RtlUnwindEx IAT") ==
            hexint(report["live_iat_resolution"]["kernel32_unwind_export_hex"], 16, "Kernel32 RtlUnwindEx export"),
            "RtlUnwindEx live IAT target differs from Kernel32 export")
    require(report["passed"] == report["total"] == len(report["assertions"]) and report["failed"] == 0,
            "assertion count/result totals are inconsistent")
    require(all(item["result"] == "PASS" for item in report["assertions"]), "one or more C3.1 assertions did not pass")
    mutation_names = [item["name"] for item in report["mutation_cases"]]
    require(len(set(mutation_names)) == len(mutation_names), "mutation corpus contains duplicate case names")
    require(len(mutation_names) == report["mutation_rejections"] and len(mutation_names) >= 20 and
            all(item["rejected"] is True and item["reason"] for item in report["mutation_cases"]),
            "C3.1 mutation corpus is incomplete or contains an accepted malformed case")

    for flag in ("api_invocation_enabled", "api_executed", "context_modified", "set_thread_context_called",
                 "transfer_performed", "catch_code_executed", "cleanup_executed",
                 "handler_data_write_occurred", "target_image_modified",
                 "exception_object_lifecycle_enabled", "cpuid_executed", "xgetbv_executed"):
        require(report[flag] is False, f"report crosses disabled boundary: {flag}")
    test_script = (ROOT / "Tests" / "Test-NC3B4C31CatchScopeSelection.ps1").read_text(encoding="utf-8")
    require("DefinePInvokeMethod('SetThreadContext'" not in test_script and
            "DefinePInvokeMethod('WriteProcessMemory'" not in test_script and
            "DefinePInvokeMethod('VirtualProtectEx'" not in test_script,
            "C3.1 harness binds a remote target-image or CONTEXT mutation API")
    require("DefinePInvokeMethod('RtlUnwindEx'" not in test_script and
            "DefinePInvokeMethod('RtlUnwind'" not in test_script,
            "C3.1 harness binds an actual unwind API")
    print(f"PASS: C3.1 closed schema and exact-head evidence ({report['passed']} assertions)")
    print(f"PASS: raw AMD64 PE imports, live IAT, HandlerData, .pdata/.xdata and SDK DispatcherContext layout")
    print(f"PASS: deterministic current-frame catch candidate {report['selected_function_symbol']} / scope {report['selected_scope_index']}")
    print(f"PASS: {report['mutation_rejections']} malformed HandlerData profiles rejected")
    print("PASS: RtlUnwindEx, CONTEXT modification, catch transfer, cleanup, exception objects, CPUID and XGETBV remain disabled")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
