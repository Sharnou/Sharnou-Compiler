#!/usr/bin/env python3
"""Independent Windows x64 runtime reproduction for all seven C5 probe exports.

This runner does not import the C5.4 PowerShell runtime harness. It loads the
Sharnou-generated PE DLL with LoadLibraryW, resolves each export with
GetProcAddress, calls it through explicit Win64 function types, and records
input/output vectors, count bounds, pointer-width observations and canary
snapshots. Only Python's standard library is used.
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any


FOUR_GIB = 0x1_0000_0000
CANARY_BYTES = 16
LEADING_CANARY = bytes.fromhex("a7 31 c9 5e 82 14 d0 6b f3 49 ac 27 90 5d e1 38")
TRAILING_CANARY = bytes.fromhex("5c e2 19 b4 73 0a d6 8f 21 9d 44 fa 67 30 bc 05")
EXPORTS = (
    "SharnouProbeReadU8Span",
    "SharnouProbeWriteU8Span",
    "SharnouProbeTransformI32Span",
    "SharnouProbeCopyU8Pair",
    "SharnouProbeMergeThreeBuffers",
    "SharnouProbeReadU8Single",
    "SharnouProbeReadWriteI32Single",
)
COUNT_EXPORTS = frozenset(EXPORTS[:5])


class QualificationError(RuntimeError):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise QualificationError(message)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_json_no_duplicates(path: Path) -> dict[str, Any]:
    def object_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        value: dict[str, Any] = {}
        for key, item in pairs:
            require(key not in value, f"duplicate JSON property: {key}")
            value[key] = item
        return value

    result = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=object_pairs)
    require(isinstance(result, dict), "C5.4 runtime evidence root must be an object")
    return result


class GuardedBuffer:
    """ctypes-backed native allocation with independent prefix/suffix canaries."""

    def __init__(self, name: str, payload: bytes, alignment: int = 1):
        require(len(payload) > 0, f"{name}: zero-sized allocations are not used")
        require(alignment in (1, 4), f"{name}: unsupported alignment requested")
        self.name = name
        self.payload_length = len(payload)
        self.alignment = alignment
        self._allocation = ctypes.create_string_buffer(len(payload) + 2 * CANARY_BYTES)
        self.base_address = int(ctypes.addressof(self._allocation))
        self.data_address = self.base_address + CANARY_BYTES
        require(self.data_address > FOUR_GIB,
                f"{name}: payload pointer is not strictly above 0x{FOUR_GIB:016X}")
        require(self.data_address % alignment == 0,
                f"{name}: pointer does not satisfy {alignment}-byte alignment")
        ctypes.memmove(self.base_address, LEADING_CANARY, CANARY_BYTES)
        ctypes.memmove(self.data_address, payload, len(payload))
        ctypes.memmove(self.data_address + len(payload), TRAILING_CANARY, CANARY_BYTES)

    def read(self) -> bytes:
        return ctypes.string_at(self.data_address, self.payload_length)

    def check_canaries(self) -> dict[str, Any]:
        leading = ctypes.string_at(self.base_address, CANARY_BYTES)
        trailing = ctypes.string_at(self.data_address + self.payload_length, CANARY_BYTES)
        return {
            "leading_expected_hex": LEADING_CANARY.hex(),
            "leading_observed_hex": leading.hex(),
            "leading_intact": leading == LEADING_CANARY,
            "trailing_expected_hex": TRAILING_CANARY.hex(),
            "trailing_observed_hex": trailing.hex(),
            "trailing_intact": trailing == TRAILING_CANARY,
            "intact": leading == LEADING_CANARY and trailing == TRAILING_CANARY,
        }

    def pointer_hex(self) -> str:
        return f"0x{self.data_address:016X}"

    def base_hex(self) -> str:
        return f"0x{self.base_address:016X}"

    def evidence(self) -> dict[str, Any]:
        guards = self.check_canaries()
        return {
            "name": self.name,
            "allocation_base_address": self.base_address,
            "allocation_base_address_hex": self.base_hex(),
            "data_pointer": self.data_address,
            "data_pointer_hex": self.pointer_hex(),
            "pointer_above_4_gib": self.data_address > FOUR_GIB,
            "payload_capacity_bytes": self.payload_length,
            "required_alignment": self.alignment,
            "actual_alignment_remainder": self.data_address % self.alignment,
            "canaries": guards,
        }


def parse_pe_exports(data: bytes) -> tuple[str, set[str]]:
    """Bounded PE32+ export parser, independent of GetProcAddress."""
    def u16(offset: int) -> int:
        require(0 <= offset <= len(data) - 2, "truncated PE U16")
        return int.from_bytes(data[offset:offset + 2], "little")

    def u32(offset: int) -> int:
        require(0 <= offset <= len(data) - 4, "truncated PE U32")
        return int.from_bytes(data[offset:offset + 4], "little")

    require(len(data) >= 0x100 and data[:2] == b"MZ", "invalid DOS header")
    pe = u32(0x3C)
    require(pe + 24 <= len(data) and data[pe:pe + 4] == b"PE\0\0",
            "invalid PE signature")
    require(u16(pe + 4) == 0x8664, "probe DLL is not AMD64")
    optional = pe + 24
    optional_size = u16(pe + 20)
    require(u16(optional) == 0x20B and optional_size >= 240,
            "probe DLL is not PE32+")
    section_count = u16(pe + 6)
    section_table = optional + optional_size
    require(section_table + 40 * section_count <= len(data), "truncated section table")
    sections: list[tuple[int, int, int, int, int]] = []
    for index in range(section_count):
        header = section_table + 40 * index
        name = data[header:header + 8].split(b"\0", 1)[0].decode("ascii", "strict")
        virtual_size = u32(header + 8)
        rva = u32(header + 12)
        raw_size = u32(header + 16)
        raw_pointer = u32(header + 20)
        characteristics = u32(header + 36)
        require(raw_pointer + raw_size <= len(data), "section raw bytes exceed image")
        sections.append((rva, raw_size, raw_pointer, virtual_size, characteristics))

    def rva_to_offset(rva: int, size: int) -> tuple[int, tuple[int, int, int, int, int]]:
        hits = []
        for section in sections:
            section_rva, raw_size, raw_pointer, virtual_size, _ = section
            if (section_rva <= rva and rva + size <= section_rva + raw_size
                    and rva + size <= section_rva + max(raw_size, virtual_size)):
                hits.append((raw_pointer + rva - section_rva, section))
        require(len(hits) == 1, f"RVA 0x{rva:08X} is not uniquely raw-backed")
        require(hits[0][0] + size <= len(data), "RVA maps past end of file")
        return hits[0]

    export_rva = u32(optional + 112)
    export_size = u32(optional + 116)
    require(export_rva != 0 and export_size >= 40, "export directory is missing")
    export, export_section = rva_to_offset(export_rva, 40)
    require(export_section[0] <= export_rva and export_rva + export_size <= export_section[0] + export_section[3],
            "export directory exceeds its section virtual extent")
    module_name_rva = u32(export + 12)
    function_count = u32(export + 20)
    name_count = u32(export + 24)
    functions_rva = u32(export + 28)
    names_rva = u32(export + 32)
    ordinals_rva = u32(export + 36)
    require(function_count == 7 and name_count == 7,
            "probe DLL must contain exactly seven named exports/functions")
    functions_offset, _ = rva_to_offset(functions_rva, function_count * 4)
    names_offset, _ = rva_to_offset(names_rva, name_count * 4)
    ordinals_offset, _ = rva_to_offset(ordinals_rva, name_count * 2)
    module_offset, _ = rva_to_offset(module_name_rva, 1)
    module_end = data.find(b"\0", module_offset)
    require(module_end >= 0, "unterminated PE export module name")
    module_name = data[module_offset:module_end].decode("ascii", "strict")

    decoded_names: list[str] = []
    seen_ordinals: set[int] = set()
    for index in range(name_count):
        name_rva = u32(names_offset + index * 4)
        name_offset, _ = rva_to_offset(name_rva, 1)
        name_end = data.find(b"\0", name_offset)
        require(name_end >= 0, "unterminated export name")
        name = data[name_offset:name_end].decode("ascii", "strict")
        ordinal = u16(ordinals_offset + index * 2)
        require(ordinal < function_count, f"export ordinal out of range: {name}")
        require(ordinal not in seen_ordinals, f"duplicate export ordinal: {ordinal}")
        seen_ordinals.add(ordinal)
        target_rva = u32(functions_offset + ordinal * 4)
        require(target_rva != 0, f"export has a null target: {name}")
        target_hits = [section for section in sections
                       if section[0] <= target_rva < section[0] + section[3]
                       and (section[4] & 0x20000000)]
        require(len(target_hits) == 1, f"export target is not uniquely executable: {name}")
        rva_to_offset(target_rva, 1)
        decoded_names.append(name)
    require(len(set(decoded_names)) == len(decoded_names), "duplicate export name")
    require(decoded_names == sorted(decoded_names), "export name table is not ordinal sorted")
    return module_name, set(decoded_names)


def resolve_functions(module_path: Path) -> tuple[int, Any, dict[str, Any], dict[str, int]]:
    require(os.name == "nt", "the independent C5 runtime runner requires Windows")
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    load_library = kernel32.LoadLibraryW
    load_library.argtypes = (ctypes.c_wchar_p,)
    load_library.restype = ctypes.c_void_p
    get_proc_address = kernel32.GetProcAddress
    get_proc_address.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
    get_proc_address.restype = ctypes.c_void_p
    free_library = kernel32.FreeLibrary
    free_library.argtypes = (ctypes.c_void_p,)
    free_library.restype = ctypes.c_int

    handle = load_library(str(module_path.resolve()))
    require(bool(handle), f"LoadLibraryW failed with Win32 error {ctypes.get_last_error()}")
    module_base = int(handle)
    require(module_base > FOUR_GIB,
            f"LoadLibraryW mapped the DLL at/below 0x{FOUR_GIB:016X}: 0x{module_base:016X}")

    signatures: dict[str, tuple[Any, ...]] = {
        "SharnouProbeReadU8Span": (ctypes.c_void_p, ctypes.c_uint64),
        "SharnouProbeWriteU8Span": (ctypes.c_void_p, ctypes.c_uint64),
        "SharnouProbeTransformI32Span": (ctypes.c_void_p, ctypes.c_uint64),
        "SharnouProbeCopyU8Pair": (
            ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_uint64
        ),
        "SharnouProbeMergeThreeBuffers": (
            ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p,
            ctypes.c_uint64, ctypes.c_void_p, ctypes.c_uint64
        ),
        "SharnouProbeReadU8Single": (ctypes.c_void_p,),
        "SharnouProbeReadWriteI32Single": (ctypes.c_void_p,),
    }
    resolved: dict[str, Any] = {}
    addresses: dict[str, int] = {}
    try:
        for symbol in EXPORTS:
            address = get_proc_address(handle, symbol.encode("ascii"))
            require(bool(address),
                    f"GetProcAddress failed for {symbol}: Win32 error {ctypes.get_last_error()}")
            address_int = int(address)
            require(address_int > FOUR_GIB,
                    f"export address for {symbol} is not above 4 GiB")
            prototype = ctypes.WINFUNCTYPE(ctypes.c_uint32, *signatures[symbol])
            resolved[symbol] = prototype(address)
            addresses[symbol] = address_int
    except Exception:
        free_library(handle)
        raise
    return module_base, free_library, resolved, addresses


def run(args: argparse.Namespace) -> dict[str, Any]:
    require(os.name == "nt" and ctypes.sizeof(ctypes.c_void_p) == 8,
            "C5 alternative runtime requires a 64-bit Windows process")
    dll = args.dll.resolve()
    runtime_evidence_path = args.runtime_evidence.resolve()
    require(dll.is_file(), f"probe DLL not found: {dll}")
    require(dll.name == "SharnouNativeMemoryProbe.dll",
            "DLL path must identify the canonical SharnouNativeMemoryProbe.dll")
    require(runtime_evidence_path.is_file(),
            f"C5.4 runtime evidence not found: {runtime_evidence_path}")
    expected_head = args.expected_head.lower()
    require(len(expected_head) == 40
            and all(ch in "0123456789abcdef" for ch in expected_head),
            "expected head must be a full 40-character Git SHA")

    runtime_evidence = load_json_no_duplicates(runtime_evidence_path)
    dll_raw = dll.read_bytes()
    dll_digest = sha256_bytes(dll_raw)
    require(runtime_evidence.get("schema") == "sharnou.a4-c5-4.probe-dll-runtime-evidence.v1",
            "C5.4 runtime evidence schema mismatch")
    require(runtime_evidence.get("candidate_sha", "").lower() == expected_head,
            "C5.4 runtime evidence is not bound to the requested exact head")
    require(runtime_evidence.get("dll_sha256") == dll_digest,
            "actual probe DLL hash differs from C5.4 runtime evidence")
    require(int(runtime_evidence.get("dll_bytes", -1)) == len(dll_raw) == 5120,
            "probe DLL size differs from the accepted C5.4 5,120-byte image")
    direct_calls = runtime_evidence.get("direct_export_calls", [])
    require(isinstance(direct_calls, list) and len(direct_calls) == 7,
            "C5.4 runtime evidence does not record all seven exports")
    require(all(isinstance(row, dict) for row in direct_calls),
            "C5.4 direct-export evidence contains a non-object row")
    require([row.get("symbol") for row in direct_calls] == list(EXPORTS),
            "C5.4 direct-export evidence does not preserve the exact seven-symbol order")
    require(all(row.get("result") == "PASS" for row in direct_calls),
            "C5.4 baseline direct-export record contains a non-PASS result")
    require(runtime_evidence.get("disposition") == "PASS_C5_4_PROBE_DLL_AND_SYNCHRONOUS_RUNTIME"
            and int(runtime_evidence.get("checks_failed", -1)) == 0
            and runtime_evidence.get("runner_image") == "windows-2022"
            and runtime_evidence.get("host_process_64bit") is True,
            "C5.4 evidence disposition/runner/zero-failure contract mismatch")

    module_name, pe_exports = parse_pe_exports(dll_raw)
    require(module_name == "SharnouNativeMemoryProbe.dll",
            f"raw PE export module name is not canonical: {module_name}")
    require(pe_exports == set(EXPORTS),
            f"raw PE export table differs from seven-symbol contract: {sorted(pe_exports ^ set(EXPORTS))}")

    module_base, free_library, functions, function_addresses = resolve_functions(dll)
    buffers: list[GuardedBuffer] = []
    calls: list[dict[str, Any]] = []

    def make_buffer(name: str, payload: bytes, alignment: int = 1) -> GuardedBuffer:
        buffer = GuardedBuffer(name, payload, alignment)
        buffers.append(buffer)
        return buffer

    def canary_snapshot(stage: str) -> dict[str, Any]:
        snapshot = {buffer.name: buffer.check_canaries() for buffer in buffers}
        require(all(row["intact"] for row in snapshot.values()),
                f"{stage}: at least one buffer's prefix/suffix canary was modified")
        return snapshot

    def invoke_export(stage: str, function: Any, *call_args: Any) -> tuple[int, dict[str, Any], dict[str, Any]]:
        """Capture every live allocation's canaries immediately before and after one native call."""
        before = canary_snapshot(stage + " pre-call")
        result = int(function(*call_args))
        after = canary_snapshot(stage + " post-call")
        return result, before, after

    def record_count_call(symbol: str, result: int, capacity: int,
                          inputs: dict[str, Any], outputs: dict[str, Any],
                          canaries_before: dict[str, Any], canaries_after: dict[str, Any],
                          extra: dict[str, Any] | None = None) -> None:
        require(0 <= result <= capacity,
                f"{symbol} returned DWORD count {result} beyond capacity {capacity}")
        item: dict[str, Any] = {
            "symbol": symbol,
            "return_kind": "DWORD_BYTE_COUNT",
            "return_value": result,
            "capacity_bytes": capacity,
            "return_within_capacity": True,
            "inputs": inputs,
            "outputs": outputs,
            "canaries_before": canaries_before,
            "canaries_after": canaries_after,
            "all_pre_call_canaries_intact": all(row["intact"] for row in canaries_before.values()),
            "all_post_call_canaries_intact": all(row["intact"] for row in canaries_after.values()),
        }
        if extra:
            item.update(extra)
        calls.append(item)

    try:
        # 1. Read-only U8 span: new non-fixture data remains byte-identical.
        read_payload = bytes(((index * 29 + 0x43) ^ (index >> 1)) & 0xFF
                             for index in range(37))
        read_buffer = make_buffer("read_u8_span", read_payload)
        read_before = read_buffer.read()
        read_result, read_canaries_before, read_canaries_after = invoke_export(
            "ReadU8Span", functions["SharnouProbeReadU8Span"],
            ctypes.c_void_p(read_buffer.data_address), ctypes.c_uint64(len(read_payload))
        )
        read_after = read_buffer.read()
        require(read_result == len(read_payload), "ReadU8Span returned an unexpected byte count")
        require(read_after == read_before, "ReadU8Span modified its read-only input bytes")
        record_count_call(
            EXPORTS[0], read_result, read_buffer.payload_length,
            {"buffer": read_buffer.name, "bytes_hex": read_before.hex()},
            {"buffer": read_buffer.name, "bytes_hex": read_after.hex(), "unchanged": True},
            read_canaries_before, read_canaries_after,
        )

        # 2. Write-only U8 span: fresh initial vector, exact generated pattern.
        write_capacity = 29
        write_initial = bytes([0xE6] * write_capacity)
        write_expected = bytes((index * 13 + 0x5A) & 0xFF for index in range(write_capacity))
        write_buffer = make_buffer("write_u8_span", write_initial)
        write_result, write_canaries_before, write_canaries_after = invoke_export(
            "WriteU8Span", functions["SharnouProbeWriteU8Span"],
            ctypes.c_void_p(write_buffer.data_address), ctypes.c_uint64(write_capacity)
        )
        write_after = write_buffer.read()
        require(write_result == write_capacity, "WriteU8Span returned an unexpected byte count")
        require(write_after == write_expected,
                "WriteU8Span output differs from the exact contract byte pattern")
        record_count_call(
            EXPORTS[1], write_result, write_buffer.payload_length,
            {"buffer": write_buffer.name, "initial_bytes_hex": write_initial.hex()},
            {"buffer": write_buffer.name, "bytes_hex": write_after.hex(),
             "expected_bytes_hex": write_expected.hex(), "matches_expected": True},
            write_canaries_before, write_canaries_after,
        )

        # 3. I32 span and the mandatory invalid seven-byte rejection.
        i32_values = (0x10203040, -901, 0x24681357, -0x1234567,
                      0, 0x7FFFFFF0, -0x7FFFFFF0, 0x01010101)
        i32_payload = b"".join(int(value).to_bytes(4, "little", signed=True)
                               for value in i32_values)
        i32_buffer = make_buffer("transform_i32_span", i32_payload, alignment=4)
        transform_result, transform_canaries_before, transform_canaries_after = invoke_export(
            "TransformI32Span valid length", functions["SharnouProbeTransformI32Span"],
            ctypes.c_void_p(i32_buffer.data_address), ctypes.c_uint64(len(i32_payload))
        )
        expected_i32 = tuple(
            ((value + 0x01020304 + 0x80000000) & 0xFFFFFFFF) - 0x80000000
            for value in i32_values
        )
        transform_bytes = i32_buffer.read()
        transformed_i32 = tuple(
            int.from_bytes(transform_bytes[offset:offset + 4], "little", signed=True)
            for offset in range(0, len(transform_bytes), 4)
        )
        require(transform_result == len(i32_payload),
                "TransformI32Span returned an unexpected byte count")
        require(transformed_i32 == expected_i32,
                "TransformI32Span produced unexpected I32 values")
        # The malformed-length call gets its own fresh allocation, separate from
        # the successful TransformI32Span call, so the negative case cannot rely
        # on prior payload state.
        invalid_i32_buffer = make_buffer("transform_i32_invalid_length", i32_payload, alignment=4)
        before_invalid = invalid_i32_buffer.read()
        invalid_result, invalid_canaries_before, invalid_canaries_after = invoke_export(
            "TransformI32Span invalid seven-byte length", functions["SharnouProbeTransformI32Span"],
            ctypes.c_void_p(invalid_i32_buffer.data_address), ctypes.c_uint64(7)
        )
        after_invalid = invalid_i32_buffer.read()
        require(invalid_result == 0,
                "TransformI32Span did not reject the non-divisible seven-byte length")
        require(after_invalid == before_invalid,
                "invalid seven-byte I32 length modified the payload")
        record_count_call(
            EXPORTS[2], transform_result, i32_buffer.payload_length,
            {"buffer": i32_buffer.name, "values_i32": list(i32_values),
             "bytes_hex": i32_payload.hex(), "length_bytes": len(i32_payload)},
            {"values_i32": list(transformed_i32), "bytes_hex": transform_bytes.hex()},
            transform_canaries_before, transform_canaries_after,
        )
        invalid_i32_test = {
            "symbol": "SharnouProbeTransformI32Span",
            "test": "reject_non_divisible_i32_byte_length",
            "return_kind": "DWORD_BYTE_COUNT",
            "buffer": invalid_i32_buffer.name,
            "buffer_capacity_bytes": invalid_i32_buffer.payload_length,
            "passed_length_bytes": 7,
            "return_value": invalid_result,
            "expected_return_value": 0,
            "return_within_requested_length": 0 <= invalid_result <= 7,
            "return_within_buffer_capacity": 0 <= invalid_result <= invalid_i32_buffer.payload_length,
            "payload_before_hex": before_invalid.hex(),
            "payload_after_hex": after_invalid.hex(),
            "payload_unchanged": before_invalid == after_invalid,
            "canaries_before": invalid_canaries_before,
            "canaries_after": invalid_canaries_after,
            "all_pre_call_canaries_intact": all(row["intact"] for row in invalid_canaries_before.values()),
            "all_post_call_canaries_intact": all(row["intact"] for row in invalid_canaries_after.values()),
        }

        # 4. Pair copy with source capacity > destination capacity.
        copy_source_payload = bytes((index * 17 + 0x2B) & 0xFF for index in range(31))
        copy_destination_payload = bytes([0xB9] * 17)
        copy_source = make_buffer("copy_source", copy_source_payload)
        copy_destination = make_buffer("copy_destination", copy_destination_payload)
        copy_result, copy_canaries_before, copy_canaries_after = invoke_export(
            "CopyU8Pair", functions["SharnouProbeCopyU8Pair"],
            ctypes.c_void_p(copy_source.data_address), ctypes.c_uint64(len(copy_source_payload)),
            ctypes.c_void_p(copy_destination.data_address), ctypes.c_uint64(len(copy_destination_payload))
        )
        copy_expected = copy_source_payload[:len(copy_destination_payload)]
        copy_after = copy_destination.read()
        require(copy_result == len(copy_expected), "CopyU8Pair returned an unexpected byte count")
        require(copy_after == copy_expected, "CopyU8Pair destination differs from source prefix")
        require(copy_source.read() == copy_source_payload, "CopyU8Pair modified its read-only source")
        record_count_call(
            EXPORTS[3], copy_result, min(copy_source.payload_length, copy_destination.payload_length),
            {"source": {"buffer": copy_source.name, "bytes_hex": copy_source_payload.hex(),
                        "capacity_bytes": copy_source.payload_length},
             "destination": {"buffer": copy_destination.name,
                             "initial_bytes_hex": copy_destination_payload.hex(),
                             "capacity_bytes": copy_destination.payload_length}},
            {"destination_bytes_hex": copy_after.hex(),
             "expected_bytes_hex": copy_expected.hex(), "source_unchanged": True},
            copy_canaries_before, copy_canaries_after,
        )

        # 5. Three-buffer merge; pointer/length arguments five and six cross stack slots.
        merge_a_payload = bytes((index * 7 + 0x11) & 0xFF for index in range(23))
        merge_b_payload = bytes((index * 23 + 0x37) & 0xFF for index in range(16))
        merge_destination_payload = bytes([0xCD] * 19)
        merge_a = make_buffer("merge_source_a", merge_a_payload)
        merge_b = make_buffer("merge_source_b", merge_b_payload)
        merge_destination = make_buffer("merge_destination", merge_destination_payload)
        merge_result, merge_canaries_before, merge_canaries_after = invoke_export(
            "MergeThreeBuffers", functions["SharnouProbeMergeThreeBuffers"],
            ctypes.c_void_p(merge_a.data_address), ctypes.c_uint64(len(merge_a_payload)),
            ctypes.c_void_p(merge_b.data_address), ctypes.c_uint64(len(merge_b_payload)),
            ctypes.c_void_p(merge_destination.data_address), ctypes.c_uint64(len(merge_destination_payload))
        )
        merge_capacity = min(len(merge_a_payload), len(merge_b_payload),
                             len(merge_destination_payload))
        merge_prefix = bytes((merge_a_payload[index] + merge_b_payload[index]) & 0xFF
                             for index in range(merge_capacity))
        merge_expected = merge_prefix + merge_destination_payload[merge_capacity:]
        merge_after = merge_destination.read()
        require(merge_result == merge_capacity, "MergeThreeBuffers returned an unexpected byte count")
        require(merge_after == merge_expected,
                "MergeThreeBuffers output or untouched destination tail is incorrect")
        require(merge_a.read() == merge_a_payload and merge_b.read() == merge_b_payload,
                "MergeThreeBuffers modified a read-only source")
        record_count_call(
            EXPORTS[4], merge_result, merge_capacity,
            {"source_a": {"buffer": merge_a.name, "bytes_hex": merge_a_payload.hex(),
                          "capacity_bytes": len(merge_a_payload)},
             "source_b": {"buffer": merge_b.name, "bytes_hex": merge_b_payload.hex(),
                          "capacity_bytes": len(merge_b_payload)},
             "destination": {"buffer": merge_destination.name,
                             "initial_bytes_hex": merge_destination_payload.hex(),
                             "capacity_bytes": len(merge_destination_payload)}},
            {"destination_bytes_hex": merge_after.hex(),
             "expected_bytes_hex": merge_expected.hex(),
             "source_a_unchanged": True, "source_b_unchanged": True,
             "destination_tail_unchanged": True},
            merge_canaries_before, merge_canaries_after,
            {"stack_pointer_length_arguments": ["RSP+0x28", "RSP+0x30"]},
        )

        # 6. Scalar U8 read returns a value, not a byte-count contract.
        single_u8_payload = bytes([0x6D])
        single_u8 = make_buffer("read_u8_single", single_u8_payload)
        single_u8_result, single_u8_canaries_before, single_u8_canaries_after = invoke_export(
            "ReadU8Single", functions["SharnouProbeReadU8Single"],
            ctypes.c_void_p(single_u8.data_address)
        )
        require(single_u8_result == single_u8_payload[0],
                "ReadU8Single returned a value different from its fresh U8 input")
        calls.append({
            "symbol": EXPORTS[5], "return_kind": "DWORD_SCALAR_VALUE",
            "return_value": single_u8_result,
            "inputs": {"buffer": single_u8.name, "byte_value": single_u8_payload[0]},
            "outputs": {"returned_byte_value": single_u8_result,
                        "matches_input": single_u8_result == single_u8_payload[0]},
            "canaries_before": single_u8_canaries_before,
            "canaries_after": single_u8_canaries_after,
            "all_pre_call_canaries_intact": all(row["intact"] for row in single_u8_canaries_before.values()),
            "all_post_call_canaries_intact": all(row["intact"] for row in single_u8_canaries_after.values()),
        })

        # 7. In/out I32 pointer returns status 1; the pointed value increments by seven.
        single_i32_value = -123456789
        single_i32_payload = int(single_i32_value).to_bytes(4, "little", signed=True)
        single_i32 = make_buffer("read_write_i32_single", single_i32_payload, alignment=4)
        single_i32_result, single_i32_canaries_before, single_i32_canaries_after = invoke_export(
            "ReadWriteI32Single", functions["SharnouProbeReadWriteI32Single"],
            ctypes.c_void_p(single_i32.data_address)
        )
        single_i32_after = int.from_bytes(single_i32.read(), "little", signed=True)
        require(single_i32_result == 1 and single_i32_after == single_i32_value + 7,
                "ReadWriteI32Single did not preserve status and increment I32 by seven")
        calls.append({
            "symbol": EXPORTS[6], "return_kind": "DWORD_STATUS",
            "return_value": single_i32_result,
            "inputs": {"buffer": single_i32.name, "value_i32": single_i32_value,
                       "bytes_hex": single_i32_payload.hex()},
            "outputs": {"value_i32": single_i32_after,
                        "expected_value_i32": single_i32_value + 7,
                        "matches_expected": single_i32_after == single_i32_value + 7},
            "canaries_before": single_i32_canaries_before,
            "canaries_after": single_i32_canaries_after,
            "all_pre_call_canaries_intact": all(row["intact"] for row in single_i32_canaries_before.values()),
            "all_post_call_canaries_intact": all(row["intact"] for row in single_i32_canaries_after.values()),
        })

        all_guards = {buffer.name: buffer.check_canaries() for buffer in buffers}
        require(all(status["intact"] for status in all_guards.values()),
                "one or more C5 direct-call buffer canaries changed")
        buffer_rows = [buffer.evidence() for buffer in buffers]
        require(len(calls) == 7 and [row["symbol"] for row in calls] == list(EXPORTS),
                "independent runtime did not invoke exactly seven ordered DLL exports")
        count_calls = [row for row in calls if row["return_kind"] == "DWORD_BYTE_COUNT"]
        require(len(count_calls) == 5 and all(row["return_within_capacity"] for row in count_calls),
                "one or more byte-count exports failed their capacity bounds")
        require(invalid_i32_test["return_value"] == 0
                and invalid_i32_test["return_within_requested_length"]
                and invalid_i32_test["return_within_buffer_capacity"]
                and invalid_i32_test["payload_unchanged"]
                and invalid_i32_test["all_pre_call_canaries_intact"]
                and invalid_i32_test["all_post_call_canaries_intact"],
                "invalid seven-byte I32 rejection changed data or damaged canaries")
        require(all(row.get("all_pre_call_canaries_intact") and row.get("all_post_call_canaries_intact")
                    for row in calls),
                "one or more export calls lack intact pre-/post-call canary snapshots")
        require(all(row["pointer_above_4_gib"] for row in buffer_rows),
                "one or more ctypes buffer data pointers are not strictly above 4 GiB")

        return {
            "schema": "sharnou.a4-c6.c5-alternative-runtime.v1",
            "candidate_sha": expected_head,
            "runner": "Windows x64 Python ctypes / LoadLibraryW / GetProcAddress",
            "pointer_size_bytes": ctypes.sizeof(ctypes.c_void_p),
            "dll_path_name": dll.name,
            "dll_sha256": dll_digest,
            "dll_size_bytes": dll.stat().st_size,
            "dll_base_address": module_base,
            "dll_base_address_hex": f"0x{module_base:016X}",
            "dll_base_above_4_gib": module_base > FOUR_GIB,
            "runtime_evidence_sha256": sha256_file(runtime_evidence_path),
            "runtime_evidence_schema": runtime_evidence["schema"],
            "raw_pe_export_module_name": module_name,
            "raw_pe_export_names": sorted(pe_exports),
            "load_library": "PASS",
            "get_proc_address_count": len(functions),
            "resolved_export_addresses": {
                symbol: {"address": address, "address_hex": f"0x{address:016X}",
                         "above_4_gib": address > FOUR_GIB}
                for symbol, address in function_addresses.items()
            },
            "calls": calls,
            "call_count": len(calls),
            "count_return_call_count": len(count_calls),
            "native_invocation_count": len(calls) + 1,
            "negative_tests": [invalid_i32_test],
            "invalid_i32_byte_length": 7,
            "invalid_i32_return": 0,
            "invalid_i32_payload_unchanged": invalid_i32_test["payload_unchanged"],
            "invalid_i32_canaries_intact": (
                invalid_i32_test["all_pre_call_canaries_intact"]
                and invalid_i32_test["all_post_call_canaries_intact"]
            ),
            "pointer_observations": buffer_rows,
            "buffer_count": len(buffer_rows),
            "all_pointers_above_4_gib": all(row["pointer_above_4_gib"] for row in buffer_rows),
            "all_canaries_intact": True,
            "canaries": all_guards,
            "disposition": "PASS_C5_ALTERNATIVE_INPUT_RUNTIME",
        }
    finally:
        buffers.clear()
        functions.clear()
        if not free_library(ctypes.c_void_p(module_base)):
            raise OSError(f"FreeLibrary failed with Win32 error {ctypes.get_last_error()}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--runtime-evidence", type=Path, required=True)
    parser.add_argument("--expected-head", required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    args.report.parent.mkdir(parents=True, exist_ok=True)
    try:
        report = run(args)
        args.report.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n",
                               encoding="utf-8")
        print("C5 independent alternative runtime: PASS")
        print(f"Exact candidate: {report['candidate_sha']}")
        print(f"Seven exports invoked: {report['call_count']}")
        print(f"DLL base above 4 GiB: {report['dll_base_address_hex']}")
        print(f"Buffer pointers above 4 GiB: {len(report['pointer_observations'])}/{report['buffer_count']}")
        print("Invalid seven-byte I32 length rejected; every pre-/post-canary intact.")
        print(f"Evidence: {args.report}")
        return 0
    except (OSError, ValueError, TypeError, KeyError, ctypes.ArgumentError,
            QualificationError) as exc:
        failure = {
            "schema": "sharnou.a4-c6.c5-alternative-runtime-failure.v1",
            "candidate_sha": str(args.expected_head).lower(),
            "disposition": "FAIL_C5_ALTERNATIVE_INPUT_RUNTIME",
            "error": str(exc),
        }
        args.report.write_text(json.dumps(failure, indent=2, sort_keys=True) + "\n",
                               encoding="utf-8")
        print(f"C5 independent alternative runtime: FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
