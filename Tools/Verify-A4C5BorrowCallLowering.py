#!/usr/bin/env python3
"""Independent raw-PE verifier for C5.3 Win64 native-memory borrow lowering.

Uses only Python's standard library. It parses the final PE32+ import directory and
checks the recorded .text callsites, argument staging, ABI placement, IAT fixups,
outgoing frames, and generated DWORD return guards. It never loads or executes the PE.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import struct
import sys
from dataclasses import dataclass
from typing import Any


EXPECTED_C5 = [
    "SharnouProbeReadU8Span",
    "SharnouProbeWriteU8Span",
    "SharnouProbeTransformI32Span",
    "SharnouProbeCopyU8Pair",
    "SharnouProbeMergeThreeBuffers",
    "SharnouProbeReadU8Single",
    "SharnouProbeReadWriteI32Single",
]
BASELINE = {
    ("KERNEL32.dll", n) for n in (
        "GetStdHandle", "WriteFile", "ExitProcess", "CreateFileA",
        "GetFileSizeEx", "ReadFile", "CloseHandle", "GetModuleHandleA",
        "CreateThread", "WaitForSingleObject", "CreateMutexA",
        "ReleaseMutex", "QueryPerformanceCounter",
        "QueryPerformanceFrequency", "GetCurrentProcess", "GetProcessId",
        "GetCurrentProcessId", "IsProcessorFeaturePresent",
    )
} | {
    ("USER32.dll", n) for n in (
        "wsprintfA", "CreateWindowExA", "ShowWindow", "UpdateWindow",
        "PeekMessageA", "TranslateMessage", "DispatchMessageA",
        "DestroyWindow", "IsWindow",
    )
} | {
    ("D3D11.dll", "D3D11CreateDeviceAndSwapChain"),
    ("DXGI.dll", "CreateDXGIFactory"),
}
PROBE_DLL = "SharnouNativeMemoryProbe.dll"


class VerifyError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerifyError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def u16(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 2, f"U16 out of bounds at 0x{off:X}")
    return struct.unpack_from("<H", data, off)[0]


def u32(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 4, f"U32 out of bounds at 0x{off:X}")
    return struct.unpack_from("<I", data, off)[0]


def u64(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 8, f"U64 out of bounds at 0x{off:X}")
    return struct.unpack_from("<Q", data, off)[0]


def i32(data: bytes, off: int) -> int:
    require(0 <= off <= len(data) - 4, f"I32 out of bounds at 0x{off:X}")
    return struct.unpack_from("<i", data, off)[0]


def hex_bytes(data: bytes) -> str:
    return data.hex()


@dataclass(frozen=True)
class Section:
    name: str
    virtual_size: int
    virtual_address: int
    raw_size: int
    raw_pointer: int


@dataclass
class PEImage:
    data: bytes
    sections: list[Section]
    optional_offset: int
    import_rva: int
    import_size: int
    iat_rva: int
    iat_size: int
    text: Section
    idata: Section

    def rva_offset(self, rva: int, size: int = 1) -> int:
        require(rva >= 0 and size >= 0, "Negative RVA/size")
        for sec in self.sections:
            start = sec.virtual_address
            raw_end = start + sec.raw_size
            if start <= rva and rva + size <= raw_end:
                off = sec.raw_pointer + (rva - start)
                require(0 <= off <= len(self.data) - size,
                        f"RVA 0x{rva:X} maps outside file")
                return off
        raise VerifyError(f"Unmapped or non-raw-backed RVA 0x{rva:X} size {size}")

    def read_rva(self, rva: int, size: int) -> bytes:
        off = self.rva_offset(rva, size)
        return self.data[off:off + size]

    def read_ascii_z(self, rva: int) -> str:
        off = self.rva_offset(rva, 1)
        end = self.data.find(b"\0", off)
        require(end >= 0, f"Unterminated ASCII string at RVA 0x{rva:X}")
        raw = self.data[off:end]
        require(all(b < 0x80 for b in raw), f"Non-ASCII import string at RVA 0x{rva:X}")
        return raw.decode("ascii")


def parse_pe(data: bytes) -> PEImage:
    require(len(data) >= 0x100 and data[:2] == b"MZ", "Missing DOS MZ signature")
    pe_off = u32(data, 0x3C)
    require(data[pe_off:pe_off + 4] == b"PE\0\0", "Missing PE signature")
    coff = pe_off + 4
    machine = u16(data, coff)
    section_count = u16(data, coff + 2)
    optional_size = u16(data, coff + 16)
    require(machine == 0x8664, f"PE machine is 0x{machine:04X}, not AMD64")
    opt = coff + 20
    require(u16(data, opt) == 0x20B, "Optional header is not PE32+")
    require(optional_size >= 240, "PE32+ optional header is shorter than 240 bytes")
    number_dirs = u32(data, opt + 108)
    require(number_dirs >= 13, "PE image does not expose the IAT data directory")
    import_rva = u32(data, opt + 112 + 8)
    import_size = u32(data, opt + 112 + 12)
    iat_rva = u32(data, opt + 112 + 12 * 8)
    iat_size = u32(data, opt + 112 + 12 * 8 + 4)
    section_table = opt + optional_size
    sections: list[Section] = []
    for index in range(section_count):
        h = section_table + 40 * index
        require(h + 40 <= len(data), "Section header extends beyond PE file")
        name = data[h:h + 8].split(b"\0", 1)[0].decode("ascii", errors="strict")
        sections.append(Section(
            name=name,
            virtual_size=u32(data, h + 8),
            virtual_address=u32(data, h + 12),
            raw_size=u32(data, h + 16),
            raw_pointer=u32(data, h + 20),
        ))
    text = next((x for x in sections if x.name == ".text"), None)
    idata = next((x for x in sections if x.name == ".idata"), None)
    require(text is not None and idata is not None, "PE must contain .text and .idata")
    require(import_rva and import_size, "PE import directory is empty")
    return PEImage(data, sections, opt, import_rva, import_size,
                   iat_rva, iat_size, text, idata)


def parse_imports(pe: PEImage) -> tuple[dict[tuple[str, str], int], set[str]]:
    identities: dict[tuple[str, str], int] = {}
    dlls: set[str] = set()
    descriptor_count = 0
    terminated = False
    desc_rva = pe.import_rva
    max_desc = min(64, pe.import_size // 20)
    for di in range(max_desc):
        desc = pe.read_rva(desc_rva + di * 20, 20)
        oft, timestamp, forwarder, name_rva, first_thunk = struct.unpack("<IIIII", desc)
        if oft == 0 and timestamp == 0 and forwarder == 0 and name_rva == 0 and first_thunk == 0:
            terminated = True
            break
        require(oft != 0 and name_rva != 0 and first_thunk != 0,
                f"Import descriptor {di} is incomplete")
        dll = pe.read_ascii_z(name_rva)
        dlls.add(dll)
        descriptor_count += 1
        thunk_terminated = False
        for ti in range(256):
            lookup_rva = oft + ti * 8
            lookup_value = u64(pe.read_rva(lookup_rva, 8), 0)
            iat_rva = first_thunk + ti * 8
            iat_value = u64(pe.read_rva(iat_rva, 8), 0)
            if lookup_value == 0:
                require(iat_value == 0, f"Nonzero IAT terminator for {dll}")
                thunk_terminated = True
                break
            require((lookup_value >> 63) == 0, f"Ordinal import rejected: {dll} thunk {ti}")
            name = pe.read_ascii_z(lookup_value + 2)
            key = (dll, name)
            require(key not in identities, f"Duplicate PE import identity: {dll}!{name}")
            require(iat_value == lookup_value,
                    f"Initial IAT/lookup thunk mismatch for {dll}!{name}")
            identities[key] = iat_rva
        require(thunk_terminated, f"Unterminated lookup table for {dll}")
    require(terminated, "Import descriptor table lacks its null terminator")
    require(descriptor_count == 10, f"Expected ten descriptors (four baseline module groups plus C5), got {descriptor_count}")
    return identities, dlls


def check_rel32_to_failure(text: bytes, off: int, opcode: bytes, function_start: int,
                           function_end: int, failure_off: int, label: str) -> int:
    require(text[off:off + 2] == opcode, f"{label}: expected opcode {opcode.hex()} at .text+0x{off:X}")
    disp = i32(text, off + 2)
    target = off + 6 + disp
    require(target == failure_off, f"{label}: branch target .text+0x{target:X}, expected failure .text+0x{failure_off:X}")
    require(function_start <= target < function_end, f"{label}: failure edge escaped owning function")
    return off + 6


def check_disp32_instruction(text: bytes, off: int, opcode: bytes, displacement: int,
                             label: str) -> int:
    require(text[off:off + len(opcode)] == opcode,
            f"{label}: expected {opcode.hex()} at .text+0x{off:X}")
    actual = i32(text, off + len(opcode))
    require(actual == displacement,
            f"{label}: disp32 {actual} does not match semantic displacement {displacement}")
    return off + len(opcode) + 4


def verify_one_call(text: bytes, call: dict[str, Any],
                    import_slots: dict[tuple[str, str], int],
                    by_parameter: dict[str, list[dict[str, Any]]]) -> None:
    symbol = call["symbol"]
    require(call["module"] == PROBE_DLL, f"{symbol}: module is not the approved probe DLL")
    key = (PROBE_DLL, symbol)
    require(key in import_slots, f"{symbol}: no actual PE IAT binding")
    require(call["iatRva"] == import_slots[key],
            f"{symbol}: sidecar IAT RVA differs from parsed PE descriptor")
    function_start = int(call["functionCodeStartOffset"])
    function_end = int(call["functionCodeEndOffset"])
    failure_off = int(call["failureLabelOffset"])
    require(0 <= function_start < function_end <= len(text), f"{symbol}: invalid owning function range")
    alloc_off = int(call["frameAllocationOffset"])
    frame_size = int(call["callFrameSize"])
    require(frame_size == int(call["frameSize"]), f"{symbol}: frame size disagrees with ABI planner")
    require(frame_size >= 0x20 and frame_size % 16 == 0, f"{symbol}: outgoing frame is not aligned")

    staging = call["argumentStaging"]
    cursor = int(call["callStartOffset"])
    require(0 <= cursor < alloc_off, f"{symbol}: staged arguments must precede the outgoing frame allocation")
    placements = call["placements"]
    require(len(staging) == len(placements) == int(call["abiArgumentCount"]),
            f"{symbol}: expanded argument staging/placement cardinality mismatch")
    require([int(x["ordinal"]) for x in staging] == list(range(len(staging))),
            f"{symbol}: staging ordinals are not contiguous")
    require([int(x["Ordinal"]) for x in placements] == list(range(len(placements))),
            f"{symbol}: ABI planner ordinals are not contiguous")

    for arg in staging:
        start = int(arg["stagingStartOffset"])
        end = int(arg["stagingEndOffset"])
        require(start == cursor, f"{symbol}: argument staging has an unexpected gap/overlap at .text+0x{cursor:X}")
        temp_disp = int(arg["temporaryFrameDisplacement"])
        role = arg["role"]
        kind = arg["sourceKind"]
        if role == "data_pointer":
            source_disp = int(arg["sourceFrameDisplacement"])
            if kind == "native_buffer":
                cursor = check_disp32_instruction(text, cursor, b"\x48\x8D\x85", source_disp,
                                                   f"{symbol} NativeBuffer payload LEA")
                require(int(arg["payloadOffset"]) > 0, f"{symbol}: payload offset is missing")
            elif kind == "native_pointer":
                cursor = check_disp32_instruction(text, cursor, b"\x48\x8B\x85", source_disp,
                                                   f"{symbol} NativePointer variable load")
                require(arg.get("pointerVariableSlot") is not None, f"{symbol}: pointer slot provenance missing")
            else:
                raise VerifyError(f"{symbol}: unsupported pointer source kind {kind}")
            cursor = check_disp32_instruction(text, cursor, b"\x48\x89\x85", temp_disp,
                                               f"{symbol} staged pointer store")
        elif role == "length_bytes":
            require(kind == "native_buffer", f"{symbol}: length_bytes must come from NativeBuffer")
            capacity = int(arg["capacityBytes"])
            require(1 <= capacity <= 4096, f"{symbol}: capacity outside C4 bounds")
            require(text[cursor:cursor + 1] == b"\xB8", f"{symbol}: capacity is not loaded as imm32")
            require(u32(text, cursor + 1) == capacity, f"{symbol}: emitted capacity immediate differs")
            cursor += 5
            cursor = check_disp32_instruction(text, cursor, b"\x48\x89\x85", temp_disp,
                                               f"{symbol} staged capacity store")
        else:
            raise VerifyError(f"{symbol}: unsupported argument role {role}")
        require(cursor == end, f"{symbol}: staged argument end offset disagrees with decoded instruction sequence")

    require(cursor == alloc_off,
            f"{symbol}: argument staging does not end at the outgoing frame allocation")
    require(text[alloc_off:alloc_off + 3] == b"\x48\x81\xEC", f"{symbol}: missing SUB RSP,imm32")
    require(u32(text, alloc_off + 3) == frame_size, f"{symbol}: wrong outgoing frame allocation")
    cursor = alloc_off + 7

    call_off = int(call["callInstructionOffset"])
    for place in placements:
        ordinal = int(place["Ordinal"])
        arg = staging[ordinal]
        require(arg["sourceParameter"] == place["SourceParameter"] and arg["role"] == place["Role"],
                f"{symbol}: ABI slot {ordinal} source mapping differs from call-plan mapping")
        temp_disp = int(arg["temporaryFrameDisplacement"])
        cursor = check_disp32_instruction(text, cursor, b"\x48\x8B\x85", temp_disp,
                                           f"{symbol} reload ABI argument {ordinal}")
        location = place["Location"]
        if location == "Register":
            reg = place["Register"]
            moves = {
                "RCX": b"\x48\x89\xC1",
                "RDX": b"\x48\x89\xC2",
                "R8": b"\x49\x89\xC0",
                "R9": b"\x49\x89\xC1",
            }
            require(reg in moves, f"{symbol}: unsupported Win64 argument register {reg}")
            ins = moves[reg]
            require(text[cursor:cursor + len(ins)] == ins,
                    f"{symbol}: ordinal {ordinal} not moved into {reg}")
            cursor += len(ins)
        elif location == "Stack":
            offset = int(place["StackOffset"])
            require(offset == 0x20 + (ordinal - 4) * 8,
                    f"{symbol}: wrong Win64 stack argument offset for ordinal {ordinal}")
            ins = b"\x48\x89\x44\x24" + bytes([offset])
            require(text[cursor:cursor + len(ins)] == ins,
                    f"{symbol}: ordinal {ordinal} not stored at [RSP+0x{offset:X}]")
            cursor += len(ins)
        else:
            raise VerifyError(f"{symbol}: unsupported ABI location {location}")

    require(cursor == call_off, f"{symbol}: decoded argument marshalling ends at 0x{cursor:X}, CALL is at 0x{call_off:X}")
    require(text[call_off:call_off + 2] == b"\xFF\x15", f"{symbol}: missing CALL qword ptr [RIP+disp32]")
    disp = i32(text, call_off + 2)
    call_rva = 0x1000 + call_off
    resolved_iat = call_rva + 6 + disp
    require(resolved_iat == int(call["iatRva"]),
            f"{symbol}: .text CALL resolves to IAT RVA 0x{resolved_iat:X}, expected 0x{int(call['iatRva']):X}")
    require(int(call["callInstructionEndOffset"]) == call_off + 6,
            f"{symbol}: call instruction end offset is inconsistent")
    release_off = int(call["frameReleaseOffset"])
    require(release_off == call_off + 6, f"{symbol}: outgoing frame release does not immediately follow call")
    require(text[release_off:release_off + 3] == b"\x48\x81\xC4", f"{symbol}: missing ADD RSP,imm32")
    require(u32(text, release_off + 3) == frame_size, f"{symbol}: outgoing frame release size differs")
    require(release_off + 7 == int(call["returnNormalizationEndOffset"]) - 2,
            f"{symbol}: return normalization boundary has unexpected length")
    require(text[release_off + 7:release_off + 9] == b"\x89\xC0",
            f"{symbol}: DWORD return is not zero-extended in EAX/RAX")
    require(int(call["returnNormalizationEndOffset"]) == release_off + 9,
            f"{symbol}: return normalization end offset mismatch")
    check = call["returnCheck"]
    contract = call["returnContract"]
    check_start = int(check["startOffset"])
    check_end = int(check["endOffset"])
    require(check_start == int(call["returnNormalizationEndOffset"]),
            f"{symbol}: return guard does not immediately follow DWORD normalization")
    if contract["maximum"] == "not_applicable":
        require(check["kind"] == "unbounded_scalar_value", f"{symbol}: scalar return was incorrectly treated as bounded")
        require(check_start == check_end, f"{symbol}: scalar return emitted unexpected guard instructions")
        require(check_end == int(call["codeEndOffset"]), f"{symbol}: scalar callsite code-end mismatch")
        return

    require(check["kind"] == "bounded_byte_count", f"{symbol}: byte-count return has no bound guard")
    capacity_by_name: dict[str, int] = {}
    for arg in staging:
        if arg["role"] == "length_bytes":
            capacity_by_name[str(arg["sourceParameter"])] = int(arg["capacityBytes"])
    names = re.findall(r"([A-Za-z][A-Za-z0-9]*)\.capacity_bytes", str(contract["maximum"]))
    require(names and len(names) == len(set(names)), f"{symbol}: malformed return-capacity expression")
    require(set(names) == set(check["capacityParameters"]),
            f"{symbol}: sidecar return-bound capacity names differ from contract")
    require(all(name in capacity_by_name for name in names),
            f"{symbol}: return bound references an unlowered buffer capacity")
    maximum = min(capacity_by_name[name] for name in names)
    divisor = int(contract["divisibleBy"])
    require(int(check["maximumBytes"]) == maximum and int(check["divisibleBy"]) == divisor,
            f"{symbol}: emitted byte-count guard metadata differs from semantic contract")
    require(check_start + 5 <= len(text), f"{symbol}: truncated CMP EAX,imm32")
    require(text[check_start] == 0x3D and u32(text, check_start + 1) == maximum,
            f"{symbol}: missing CMP EAX,maximum-capacity")
    cursor = check_rel32_to_failure(text, check_start + 5, b"\x0F\x87",
                                   function_start, function_end, failure_off,
                                   f"{symbol} unsigned capacity guard")
    if divisor > 1:
        require(divisor & (divisor - 1) == 0, f"{symbol}: divisor is not power-of-two")
        require(text[cursor] == 0xA9 and u32(text, cursor + 1) == divisor - 1,
                f"{symbol}: missing TEST EAX,element-width-mask")
        cursor += 5
        cursor = check_rel32_to_failure(text, cursor, b"\x0F\x85",
                                        function_start, function_end, failure_off,
                                        f"{symbol} element alignment guard")
    require(cursor == check_end == int(call["codeEndOffset"]),
            f"{symbol}: return-check end offset differs from decoded instructions")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", required=True)
    ap.add_argument("--sidecar", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--expected-head", required=True)
    ap.add_argument("--report", required=True)
    args = ap.parse_args()
    try:
        require(len(args.expected_head) == 40 and all(c in "0123456789abcdefABCDEF" for c in args.expected_head),
                "Expected head must be a 40-character Git commit SHA")
        image_bytes = open(args.image, "rb").read()
        sidecar_bytes = open(args.sidecar, "rb").read()
        manifest_bytes = open(args.manifest, "rb").read()
        sidecar = json.loads(sidecar_bytes.decode("utf-8"))
        manifest = json.loads(manifest_bytes.decode("utf-8"))

        require(sidecar["schema"] == "sharnou.compiler.native-memory-borrow-call-lowering.v1",
                "Unsupported C5.3 callsite sidecar schema")
        require(sidecar["source_commit"].lower() == args.expected_head.lower(),
                "Callsite sidecar is not bound to EXPECTED_SOURCE_SHA")
        require(sha256(image_bytes) == sidecar["output_image_sha256"].lower(),
                "Final PE SHA-256 differs from the sidecar")
        require(sha256(manifest_bytes) == sidecar["borrow_manifest_sha256"].lower(),
                "Borrow manifest SHA-256 differs from the sidecar")
        require(manifest["schema"] == "sharnou.native.win64-memory-borrow-signatures.v1",
                "Unexpected C5 borrow manifest schema")
        require(manifest["executionStatus"] == "C5_BORROW_CONTRACT",
                "C5 borrow manifest must remain a contract-only declaration")
        declared_symbols = [x["symbol"] for x in manifest["signatures"]]
        require(declared_symbols == EXPECTED_C5, "C5 manifest symbol order or closed seven-symbol set changed")
        require(manifest["allowedModules"] == [PROBE_DLL], "C5 manifest allowed-module set is not closed")

        pe = parse_pe(image_bytes)
        require(sha256(pe.read_rva(pe.text.virtual_address, pe.text.raw_size)[:int(sidecar["text_size_bytes"])])
                == sidecar["text_sha256"].lower(), "Final .text bytes differ from sidecar text SHA-256")
        require(int(sidecar["text_size_bytes"]) == pe.text.virtual_size,
                "C5 sidecar text size differs from PE .text VirtualSize")
        identities, dlls = parse_imports(pe)
        expected_identities = BASELINE | {(PROBE_DLL, n) for n in EXPECTED_C5}
        require(identities.keys() == expected_identities,
                f"PE import closure differs from expected 29 baseline + 7 C5 imports: missing={expected_identities - identities.keys()}, extra={identities.keys() - expected_identities}")
        require(dlls == {"KERNEL32.dll", "USER32.dll", "D3D11.dll", "DXGI.dll", PROBE_DLL},
                f"Unexpected C5.3 DLL closure: {sorted(dlls)}")
        require(len(identities) == 36, f"Expected exactly 36 imported API identities, got {len(identities)}")

        import_directory_expected = pe.idata.virtual_address + 0x700
        iat_directory_expected = pe.idata.virtual_address + 0x70
        require(pe.import_rva == import_directory_expected and pe.import_size == 0xDC,
                "PE import directory does not match the closed C5 descriptor layout")
        require(pe.iat_rva == iat_directory_expected and pe.iat_size == 0x168,
                "PE IAT directory does not cover the closed C5 IAT range")
        require(int(sidecar["import_directory_rva"]) == pe.import_rva and
                int(sidecar["import_directory_size"]) == pe.import_size,
                "Sidecar import directory differs from PE optional header")
        require(int(sidecar["iat_directory_rva"]) == pe.iat_rva and
                int(sidecar["iat_directory_size"]) == pe.iat_size,
                "Sidecar IAT directory differs from PE optional header")

        imports = sidecar["imports"]
        require(len(imports) == 7 and [x["symbol"] for x in imports] == EXPECTED_C5,
                "Sidecar does not contain the deterministic seven-symbol C5 IAT list")
        idata_base = pe.idata.virtual_address
        for index, item in enumerate(imports):
            symbol = EXPECTED_C5[index]
            expected_offset = 0x1A0 + index * 8
            expected_rva = idata_base + expected_offset
            require(item["module"] == PROBE_DLL and item["symbol"] == symbol,
                    f"Sidecar probe import {index} is not closed/ordered")
            require(int(item["ordinal"]) == index and int(item["iat_offset"]) == expected_offset,
                    f"Sidecar IAT offset mismatch for {symbol}")
            require(int(item["iat_rva"]) == expected_rva,
                    f"Sidecar IAT RVA mismatch for {symbol}")
            require(identities[(PROBE_DLL, symbol)] == expected_rva,
                    f"Actual PE IAT slot differs from sidecar for {symbol}")
        require(int(sidecar["import_count"]) == 36,
                "Sidecar import count does not state the exact PE import closure")

        calls = sidecar["calls"]
        require(len(calls) == int(sidecar["callsite_count"]) and len(calls) == 1,
                "Each positive C5.3 source fixture must emit exactly one borrow callsite")
        require(calls[0]["symbol"] in EXPECTED_C5, "Callsite symbol is not in the seven-entry C5 registry")
        verify_one_call(pe.read_rva(pe.text.virtual_address, int(sidecar["text_size_bytes"])),
                        calls[0], identities, {})
        require(sidecar["executable_import_activation"] is True and
                sidecar["machine_code_lowering"] is True and
                sidecar["native_probe_runtime_executed"] is False and
                sidecar["probe_dll_pe_emitted"] is False,
                "C5.3 sidecar crossed the static-lowering/no-runtime boundary")

        report = {
            "schema": "sharnou.a4c5-3.borrow-lowering-verification.v1",
            "result": "PASS_A4C5_BORROW_LOWERING",
            "candidate_sha": args.expected_head.lower(),
            "image_sha256": sha256(image_bytes),
            "sidecar_sha256": sha256(sidecar_bytes),
            "manifest_sha256": sha256(manifest_bytes),
            "text_sha256": sidecar["text_sha256"],
            "baseline_import_count": len(BASELINE),
            "c5_import_count": 7,
            "total_import_count": len(identities),
            "dll_count": len(dlls),
            "callsite_count": len(calls),
            "symbol": calls[0]["symbol"],
            "abi_argument_count": int(calls[0]["abiArgumentCount"]),
            "shadow_space_bytes": int(calls[0]["shadowSpaceBytes"]),
            "stack_argument_count": int(calls[0]["stackArgumentCount"]),
            "frame_size": int(calls[0]["callFrameSize"]),
            "return_check_kind": calls[0]["returnCheck"]["kind"],
            "binary_import_table_verified": True,
            "binary_text_callsite_verified": True,
            "runtime_executed": False,
            "probe_dll_emitted": False,
        }
        out_dir = os.path.dirname(os.path.abspath(args.report))
        os.makedirs(out_dir, exist_ok=True)
        with open(args.report, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2, sort_keys=True)
            f.write("\n")
        print(json.dumps(report, sort_keys=True))
        return 0
    except (OSError, KeyError, TypeError, ValueError, struct.error, VerifyError) as exc:
        print(f"C5.3 independent verification FAILED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
