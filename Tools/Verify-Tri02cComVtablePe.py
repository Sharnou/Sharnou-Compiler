#!/usr/bin/env python3
"""Independent raw-PE verifier for TRI-0.2C C.3.

Standard-library only. This module deliberately does not import Sharnou compiler
code, ABI modules, or any code generator. The PE image is the authority for
instruction bytes and unwind coverage; sidecar values are treated as claims
that must be checked against the raw image and frozen contract manifest.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import struct
import sys
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Any


class VerificationError(Exception):
    """Raised when a PE, sidecar, or manifest invariant fails."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerificationError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def checked_add(a: int, b: int, limit: int, label: str) -> int:
    require(isinstance(a, int) and isinstance(b, int), f"{label}: non-integer range")
    require(a >= 0 and b >= 0, f"{label}: negative range")
    end = a + b
    require(end >= a and end <= limit, f"{label}: range overflow or out of bounds")
    return end


def parse_hex(value: Any, label: str) -> bytes:
    require(isinstance(value, str) and len(value) % 2 == 0, f"{label}: malformed hex")
    try:
        result = bytes.fromhex(value)
    except ValueError as exc:
        raise VerificationError(f"{label}: malformed hex") from exc
    require(result.hex() == value.lower(), f"{label}: non-canonical hex")
    return result


@dataclass(frozen=True)
class Section:
    name: str
    virtual_size: int
    virtual_address: int
    raw_size: int
    raw_pointer: int
    characteristics: int

    @property
    def virtual_end(self) -> int:
        return self.virtual_address + max(self.virtual_size, self.raw_size)

    @property
    def raw_end(self) -> int:
        return self.raw_pointer + self.raw_size


class PEImage:
    def __init__(self, data: bytes):
        self.data = data
        self.size = len(data)
        require(self.size >= 0x40, "PE: truncated DOS header")
        require(data[:2] == b"MZ", "PE: DOS signature is not MZ")
        peoff = self.u32(0x3C, "e_lfanew")
        require(peoff >= 0x40, "PE: e_lfanew points inside DOS header")
        checked_add(peoff, 24, self.size, "PE/COFF header")
        require(data[peoff:peoff + 4] == b"PE\0\0", "PE: invalid signature")
        self.pe_offset = peoff
        coff = peoff + 4
        self.machine = self.u16(coff, "COFF machine")
        self.number_of_sections = self.u16(coff + 2, "COFF section count")
        self.optional_size = self.u16(coff + 16, "COFF optional-header size")
        require(1 <= self.number_of_sections <= 96, "PE: unreasonable section count")
        self.optional_offset = coff + 20
        checked_add(self.optional_offset, self.optional_size, self.size, "optional header")
        require(self.optional_size >= 112, "PE: truncated PE32+ optional header")
        self.magic = self.u16(self.optional_offset, "optional-header magic")
        require(self.machine == 0x8664, "PE: machine is not AMD64")
        require(self.magic == 0x20B, "PE: optional header is not PE32+")
        o = self.optional_offset
        self.entry_point = self.u32(o + 16, "AddressOfEntryPoint")
        self.image_base = self.u64(o + 24, "ImageBase")
        self.section_alignment = self.u32(o + 32, "SectionAlignment")
        self.file_alignment = self.u32(o + 36, "FileAlignment")
        self.size_of_image = self.u32(o + 56, "SizeOfImage")
        self.size_of_headers = self.u32(o + 60, "SizeOfHeaders")
        self.number_of_rva_and_sizes = self.u32(o + 108, "NumberOfRvaAndSizes")
        require(self.number_of_rva_and_sizes <= 16, "PE: unsupported data-directory count")
        required_opt = 112 + self.number_of_rva_and_sizes * 8
        require(required_opt <= self.optional_size, "PE: data directories exceed optional header")
        self.directories: list[tuple[int, int]] = []
        for i in range(self.number_of_rva_and_sizes):
            self.directories.append((self.u32(o + 112 + i * 8, f"directory[{i}].rva"),
                                     self.u32(o + 116 + i * 8, f"directory[{i}].size")))
        self.sections: dict[str, Section] = {}
        self.section_order: list[Section] = []
        table = o + self.optional_size
        table_end = checked_add(table, self.number_of_sections * 40, self.size, "section table")
        require(table_end <= self.size, "PE: truncated section table")
        raw_ranges: list[tuple[int, int, str]] = []
        virtual_ranges: list[tuple[int, int, str]] = []
        for i in range(self.number_of_sections):
            p = table + i * 40
            name_raw = data[p:p + 8].split(b"\0", 1)[0]
            try:
                name = name_raw.decode("ascii")
            except UnicodeDecodeError as exc:
                raise VerificationError("PE: non-ASCII section name") from exc
            vs, va, rs, rp = struct.unpack_from("<IIII", data, p + 8)
            chars = self.u32(p + 36, f"section[{name}].characteristics")
            require(name and name not in self.sections, f"PE: duplicate/empty section name {name!r}")
            require(va % max(1, self.section_alignment) == 0, f"PE: section {name} RVA is misaligned")
            if rs:
                raw_end = checked_add(rp, rs, self.size, f"section {name} raw data")
                require(rp >= self.size_of_headers, f"PE: section {name} overlaps headers")
                raw_ranges.append((rp, raw_end, name))
            vend = checked_add(va, max(vs, rs), 0x100000000, f"section {name} virtual range")
            require(vend <= self.size_of_image, f"PE: section {name} exceeds SizeOfImage")
            if max(vs, rs):
                virtual_ranges.append((va, vend, name))
            sec = Section(name, vs, va, rs, rp, chars)
            self.sections[name] = sec
            self.section_order.append(sec)
        for ranges, label in ((raw_ranges, "raw"), (virtual_ranges, "virtual")):
            ordered = sorted(ranges)
            for left, right in zip(ordered, ordered[1:]):
                require(left[1] <= right[0],
                        f"PE: overlapping {label} sections {left[2]} and {right[2]}")
        for required_name in (".text", ".rdata", ".idata", ".pdata", ".xdata", ".reloc"):
            require(required_name in self.sections, f"PE: required section {required_name} missing")
        require(self.size_of_headers <= self.size, "PE: SizeOfHeaders exceeds file")
        require(self.entry_point != 0, "PE: entry point is zero")
        self._validate_directories()

    def _slice(self, offset: int, size: int, label: str) -> bytes:
        end = checked_add(offset, size, self.size, label)
        return self.data[offset:end]

    def u16(self, offset: int, label: str) -> int:
        return struct.unpack("<H", self._slice(offset, 2, label))[0]

    def u32(self, offset: int, label: str) -> int:
        return struct.unpack("<I", self._slice(offset, 4, label))[0]

    def i32(self, offset: int, label: str) -> int:
        return struct.unpack("<i", self._slice(offset, 4, label))[0]

    def u64(self, offset: int, label: str) -> int:
        return struct.unpack("<Q", self._slice(offset, 8, label))[0]

    def rva_to_offset(self, rva: int, size: int, label: str) -> int:
        require(0 <= rva <= 0xFFFFFFFF, f"{label}: RVA outside uint32")
        checked_add(rva, size, 0x100000000, f"{label} RVA range")
        if rva < self.size_of_headers:
            require(rva + size <= self.size_of_headers, f"{label}: header RVA exceeds headers")
            checked_add(rva, size, self.size, label)
            return rva
        matches = []
        for sec in self.section_order:
            if sec.virtual_address <= rva and rva + size <= sec.virtual_address + sec.raw_size:
                delta = rva - sec.virtual_address
                matches.append(sec.raw_pointer + delta)
        require(len(matches) == 1, f"{label}: RVA is not backed by exactly one raw section")
        offset = matches[0]
        checked_add(offset, size, self.size, label)
        return offset

    def section_bytes(self, name: str, used_size: int | None = None) -> bytes:
        sec = self.sections[name]
        size = sec.virtual_size if used_size is None else used_size
        require(size <= sec.raw_size, f"PE: section {name} virtual bytes exceed raw bytes")
        return self._slice(sec.raw_pointer, size, f"section {name}")

    def directory(self, index: int) -> tuple[int, int]:
        if index >= len(self.directories):
            return (0, 0)
        return self.directories[index]

    def _validate_directories(self) -> None:
        # Import directory, exception directory and base-relocation directory
        # are all required for this compiler-produced PE profile.
        for index, label in ((1, "imports"), (3, "exception"), (5, "base relocations")):
            rva, size = self.directory(index)
            require(rva != 0 and size != 0, f"PE: {label} directory missing")
            self.rva_to_offset(rva, size, f"{label} directory")
        exc_rva, exc_size = self.directory(3)
        pdata = self.sections[".pdata"]
        require(exc_rva == pdata.virtual_address and exc_size == pdata.virtual_size,
                "PE: exception directory does not exactly bind .pdata")
        reloc_rva, reloc_size = self.directory(5)
        reloc = self.sections[".reloc"]
        require(reloc_rva == reloc.virtual_address and reloc_size == reloc.virtual_size,
                "PE: base-relocation directory does not exactly bind .reloc")
        self._parse_relocations(reloc_rva, reloc_size)

    def _parse_relocations(self, rva: int, size: int) -> None:
        off = self.rva_to_offset(rva, size, "base relocation table")
        pos = 0
        while pos < size:
            require(size - pos >= 8, "PE: truncated base-relocation block")
            page, block_size = struct.unpack_from("<II", self.data, off + pos)
            require(page % 0x1000 == 0, "PE: base-relocation page RVA is not page aligned")
            require(block_size >= 8 and block_size % 2 == 0 and block_size <= size - pos,
                    "PE: malformed base-relocation block size")
            count = (block_size - 8) // 2
            for i in range(count):
                entry = self.u16(off + pos + 8 + i * 2, "base relocation entry")
                kind, displacement = entry >> 12, entry & 0xFFF
                require(kind in (0, 10), "PE: unsupported base-relocation type")
                if kind == 10:
                    self.rva_to_offset(page + displacement, 8, "DIR64 relocation target")
            pos += block_size
        require(pos == size, "PE: base-relocation directory has trailing bytes")


def _check_unwind(pe: PEImage, c4_probe_sidecar: dict[str, Any] | None = None) -> tuple[dict[str, int], list[dict[str, int]]]:
    text = pe.sections[".text"]
    pdata = pe.sections[".pdata"]
    xdata = pe.sections[".xdata"]
    pdata_bytes = pe.section_bytes(".pdata")
    xdata_bytes = pe.section_bytes(".xdata")
    require(pdata.virtual_size % 12 == 0, ".pdata: size is not a multiple of RUNTIME_FUNCTION")
    require(len(pdata_bytes) == pdata.virtual_size, ".pdata: raw/virtual size mismatch")
    require(len(xdata_bytes) == xdata.virtual_size, ".xdata: raw/virtual size mismatch")
    records: list[dict[str, int]] = []
    previous_end = text.virtual_address
    unwind_rvas: list[int] = []
    for offset in range(0, pdata.virtual_size, 12):
        begin, end, unwind_rva = struct.unpack_from("<III", pdata_bytes, offset)
        require(begin < end, ".pdata: empty/reversed function range")
        require(begin == previous_end, ".pdata: function ranges overlap or leave a gap")
        require(text.virtual_address <= begin < end <= text.virtual_address + text.virtual_size,
                ".pdata: function range escapes .text")
        require(unwind_rva % 4 == 0, ".pdata: unwind-info RVA is not 4-byte aligned")
        uoff = pe.rva_to_offset(unwind_rva, 4, "UNWIND_INFO header")
        sec_xdata = xdata.virtual_address <= unwind_rva < xdata.virtual_address + xdata.virtual_size
        require(sec_xdata, ".pdata: UNWIND_INFO pointer is outside .xdata")
        version_flags, prolog_size, count_codes, frame = pe.data[uoff:uoff + 4]
        version = version_flags & 0x7
        flags = version_flags >> 3
        frame_register = frame & 0x0F
        frame_offset = (frame >> 4) * 16
        require(version == 1 and flags == 0, ".xdata: unsupported UNWIND_INFO version/flags")
        require(count_codes == 4, ".xdata: unexpected unwind-code count")
        require(frame_register == 5 and frame_offset == 0xF0,
                ".xdata: frame register/offset do not match emitted RBP frame")
        info_size = 4 + count_codes * 2
        xoff = pe.rva_to_offset(unwind_rva, info_size, "UNWIND_INFO codes")
        raw_info = pe.data[xoff:xoff + info_size]
        slots = [raw_info[4 + i * 2:6 + i * 2] for i in range(count_codes)]
        parsed_ops: list[tuple[int, int, int]] = []
        i = 0
        alloc_size = None
        while i < len(slots):
            code_offset = slots[i][0]
            opbyte = slots[i][1]
            op = opbyte & 0x0F
            opinfo = opbyte >> 4
            if op == 3:  # UWOP_SET_FPREG
                require(opinfo == 0, ".xdata: SET_FPREG has nonzero OpInfo")
                parsed_ops.append((code_offset, op, opinfo))
                i += 1
            elif op == 1:  # UWOP_ALLOC_LARGE
                if opinfo == 0:
                    require(i + 1 < len(slots), ".xdata: ALLOC_LARGE operand is truncated")
                    alloc_size = struct.unpack("<H", slots[i + 1])[0] * 8
                    i += 2
                elif opinfo == 1:
                    require(i + 2 < len(slots), ".xdata: ALLOC_LARGE 32-bit operand is truncated")
                    alloc_size = struct.unpack("<I", slots[i + 1] + slots[i + 2])[0]
                    i += 3
                else:
                    raise VerificationError(".xdata: invalid ALLOC_LARGE OpInfo")
                parsed_ops.append((code_offset, op, opinfo))
            elif op == 0:  # UWOP_PUSH_NONVOL
                require(opinfo == 5, ".xdata: expected PUSH_NONVOL RBP")
                parsed_ops.append((code_offset, op, opinfo))
                i += 1
            else:
                raise VerificationError(f".xdata: unsupported unwind operation {op}")
        require({op for _, op, _ in parsed_ops} == {0, 1, 3},
                ".xdata: unwind operations do not describe PUSH RBP, ALLOC, SET_FPREG")
        require(len(parsed_ops) == 3 and alloc_size is not None,
                ".xdata: unwind operations contain duplicates or missing allocation")
        require(all(code_offset > 0 and code_offset <= prolog_size
                    for code_offset, _, _ in parsed_ops),
                ".xdata: unwind code offset escapes declared prologue")
        require(prolog_size >= 16 and prolog_size <= end - begin,
                ".xdata: invalid prologue size")
        # Match unwind operations to the raw AMD64 prologue, not merely to
        # sidecar offsets or compiler annotations.
        function_offset = begin - text.virtual_address
        prologue = pe.section_bytes(".text")[function_offset:function_offset + prolog_size]
        require(prologue[:1] == b"\x55", ".text: expected PUSH RBP prologue")
        require(prologue[1:4] == b"\x48\x81\xEC", ".text: expected SUB RSP, imm32 prologue")
        stack_alloc = struct.unpack_from("<I", prologue, 4)[0]
        require(stack_alloc == alloc_size, ".xdata: ALLOC_LARGE does not match emitted SUB RSP")
        require(alloc_size % 16 == 0,
                ".xdata: function stack allocation does not preserve 16-byte call-site alignment")
        require(prologue[8:12] == b"\x48\x8D\xAC\x24",
                ".text: expected LEA RBP,[RSP+disp32] frame setup")
        frame_disp = struct.unpack_from("<I", prologue, 12)[0]
        require(frame_disp == frame_offset, ".xdata: SET_FPREG offset does not match emitted LEA RBP")
        unwind_rvas.append(unwind_rva)
        records.append({
            "begin_rva": begin, "end_rva": end, "unwind_rva": unwind_rva,
            "prologue_size": prolog_size, "unwind_codes": count_codes,
            "stack_allocation_bytes": alloc_size, "frame_register": frame_register,
            "frame_offset_bytes": frame_offset,
        })
        previous_end = end
    # Framed language functions are covered by .pdata. C.4 appends
    # compiler-generated frameless COM target leaves before the fixed worker.
    text_bytes = pe.section_bytes(".text")
    covered = previous_end - text.virtual_address
    require(0 <= covered <= text.virtual_size, ".pdata: function-table end escapes .text")
    if c4_probe_sidecar is None:
        require(text_bytes[covered:text.virtual_size] == bytes((0x31,0xC0,0xC3)),
                ".text: untracked tail is not the expected frameless leaf stub")
    else:
        worker_offset = int(c4_probe_sidecar.get("worker_offset", -1))
        target_rows = c4_probe_sidecar.get("targets")
        require(isinstance(target_rows, list) and len(target_rows) >= 40,
                "C4 sidecar: emitted target leaf coverage is incomplete")
        cursor = covered
        for target in sorted(target_rows, key=lambda x: int(x.get("start_offset", -1))):
            begin, end = int(target.get("start_offset", -1)), int(target.get("end_offset", -1))
            require(begin == cursor and end > begin and end <= worker_offset,
                    "C4 sidecar: target leaf ranges are not contiguous after .pdata")
            require(sha256(text_bytes[begin:end]) == str(target.get("sha256", "")),
                    "C4 sidecar: raw target leaf bytes/hash mismatch")
            cursor = end
        require(cursor == worker_offset and worker_offset + 3 == text.virtual_size,
                "C4 sidecar: target sequence does not terminate at worker callback")
        require(text_bytes[worker_offset:worker_offset + 3] == bytes((0x31,0xC0,0xC3)),
                ".text: C4 worker callback is not the expected frameless leaf stub")
    require(len(set(unwind_rvas)) == len(unwind_rvas), ".pdata: duplicate UNWIND_INFO pointer")
    expected_unwind_rvas = [xdata.virtual_address + i * 12 for i in range(len(records))]
    require(unwind_rvas == expected_unwind_rvas,
            ".pdata: unwind records are not a contiguous, non-overlapping .xdata table")
    require(len(records) * 12 == xdata.virtual_size,
            ".xdata: unused or overlapping unwind records remain")
    return {"runtime_function_count": len(records), "unwind_record_count": len(records)}, records


def _abi_expected(method: dict[str, Any]) -> list[dict[str, Any]]:
    result = [{
        "ordinal": 0, "name": "this", "canonical_type": "ComRef<" + str(method["interface"]) + ">",
        "abi_class": "Pointer", "width_bits": 64, "signed": False,
        "location": "Register", "register": "RCX", "stack_offset": -1,
    }]
    registers = ("RCX", "RDX", "R8", "R9")
    for p in method["parameters"]:
        ordinal = int(p["abiIndex"])
        require(ordinal >= 1, f"{method['contractId']}: explicit parameter has ABI ordinal zero")
        shape = str(p["shape"])
        if shape == "scalar":
            width = int(p["widthBits"])
            signed = bool(p["signed"])
            abi_class = "Integer"
        elif shape == "bounded_buffer_length":
            width = int(p["widthBits"])
            signed = bool(p["signed"])
            abi_class = "Integer"
        else:
            width = 64
            signed = False
            abi_class = "Pointer"
        if ordinal < 4:
            location, register, stack_offset = "Register", registers[ordinal], -1
        else:
            location, register, stack_offset = "Stack", "", 0x20 + (ordinal - 4) * 8
        declared = p["abiLocation"]
        require(declared["kind"] == ("register" if location == "Register" else "stack"),
                f"{method['contractId']}.{p['name']}: manifest ABI kind conflicts with ordinal")
        if location == "Register":
            require(declared["register"] == register,
                    f"{method['contractId']}.{p['name']}: manifest register conflicts with ABI ordinal")
        else:
            require(int(declared["callerStackOffsetBytes"]) == stack_offset,
                    f"{method['contractId']}.{p['name']}: manifest stack offset conflicts with ABI ordinal")
        result.append({
            "ordinal": ordinal, "name": str(p["name"]), "canonical_type": str(p["type"]),
            "abi_class": abi_class, "width_bits": width, "signed": signed,
            "location": location, "register": register, "stack_offset": stack_offset,
        })
    result.sort(key=lambda x: x["ordinal"])
    require([x["ordinal"] for x in result] == list(range(len(result))),
            f"{method['contractId']}: ABI ordinals are not contiguous")
    return result


def _find_bytes(data: bytes, needle: bytes, start: int, end: int, label: str) -> int:
    pos = data.find(needle, start, end)
    require(pos >= 0, f"{label}: expected machine instruction not present in PE bytes")
    return pos


def _verify_com_callsite(pe: PEImage, text_bytes: bytes, call: dict[str, Any],
                         method: dict[str, Any], text_rva: int) -> None:
    contract_id = str(method["contractId"])
    def get_int(key: str) -> int:
        value = call.get(key)
        require(isinstance(value, int), f"{contract_id}: {key} is not an integer")
        return value
    start = get_int("sequence_start_offset")
    end = get_int("sequence_end_offset")
    frame_at = get_int("frame_allocation_offset")
    vtable_at = get_int("vtable_load_offset")
    call_at = get_int("call_instruction_offset")
    call_end = get_int("call_instruction_end_offset")
    release_at = get_int("frame_release_offset")
    ret_end = get_int("return_normalization_end_offset")
    function_start = get_int("function_code_start_offset")
    function_end = get_int("function_code_end_offset")
    require(function_start <= start < frame_at < vtable_at < call_at < call_end <= release_at < ret_end <= end <= function_end,
            f"{contract_id}: invalid callsite/function offset ordering")
    require(function_start >= 0 and function_end <= len(text_bytes),
            f"{contract_id}: function range escapes .text")
    require(text_rva + function_start < text_rva + function_end,
            f"{contract_id}: invalid function RVA range")
    require(call.get("call_instruction_rva") == text_rva + call_at,
            f"{contract_id}: call instruction RVA does not match raw offset")
    require(call.get("vtable_load_rva") == text_rva + vtable_at,
            f"{contract_id}: vtable-load RVA does not match raw offset")
    sequence = text_bytes[start:end]
    require(sequence.hex() == call.get("sequence_bytes_hex"),
            f"{contract_id}: callsite sequence bytes mismatch")
    require(sha256(sequence) == call.get("sequence_sha256"),
            f"{contract_id}: callsite sequence SHA-256 mismatch")
    dispatch = text_bytes[vtable_at:call_end]
    require(dispatch.startswith(b"\x4C\x8B\x11"),
            f"{contract_id}: receiver vtable load is not MOV R10,[RCX]")
    require(dispatch.hex() == call.get("dispatch_bytes_hex"),
            f"{contract_id}: sidecar dispatch bytes differ from raw PE")
    require(sha256(dispatch) == call.get("dispatch_bytes_sha256"),
            f"{contract_id}: dispatch SHA-256 mismatch")
    slot = int(method["slot"])
    displacement = slot * 8
    require(get_int("vtable_slot") == slot and get_int("slot_displacement_bytes") == displacement,
            f"{contract_id}: slot/displacement differs from frozen manifest")
    call_bytes = text_bytes[call_at:call_end]
    require(call_bytes.hex() == call.get("exact_call_bytes_hex"),
            f"{contract_id}: indirect-call bytes differ from raw PE")
    require(sha256(call_bytes) == call.get("exact_call_bytes_sha256"),
            f"{contract_id}: indirect-call SHA-256 mismatch")
    if displacement <= 0x7F:
        expected_call = bytes((0x41, 0xFF, 0x52, displacement))
    else:
        expected_call = bytes((0x41, 0xFF, 0x92)) + struct.pack("<i", displacement)
    require(call_bytes == expected_call, f"{contract_id}: indirect-call opcode/displacement invalid")
    require(int(call["argument_count"]) == len(method["parameters"]) + 1,
            f"{contract_id}: argument count differs from manifest")
    require(int(call["shadow_space_bytes"]) == 0x20,
            f"{contract_id}: shadow space is not 32 bytes")
    stack_count = max(0, int(call["argument_count"]) - 4)
    frame_size = ((0x20 + stack_count * 8 + 15) // 16) * 16
    require(int(call["stack_argument_count"]) == stack_count,
            f"{contract_id}: stack argument count differs from independent ABI")
    require(int(call["stack_argument_bytes"]) == stack_count * 8,
            f"{contract_id}: stack argument byte count differs from independent ABI")
    require(int(call["outgoing_frame_size"]) == frame_size and frame_size % 16 == 0,
            f"{contract_id}: outgoing frame is not independently ABI-derived")
    require(int(call["call_site_alignment"]) == 16,
            f"{contract_id}: call-site alignment is not 16 bytes")
    require(call_at - vtable_at == 3,
            f"{contract_id}: unexpected instructions between vtable load and indirect call")
    require(text_bytes[frame_at:frame_at + 7] == b"\x48\x81\xEC" + struct.pack("<I", frame_size),
            f"{contract_id}: outgoing frame SUB RSP is absent or incorrect")
    require(text_bytes[release_at:release_at + 7] == b"\x48\x81\xC4" + struct.pack("<I", frame_size),
            f"{contract_id}: outgoing frame ADD RSP is absent or incorrect")
    expected_abi = _abi_expected(method)
    placements = call.get("placements")
    staging = call.get("staging")
    require(isinstance(placements, list) and isinstance(staging, list),
            f"{contract_id}: placements/staging must be arrays")
    require(len(placements) == len(expected_abi) and len(staging) == len(expected_abi),
            f"{contract_id}: placements/staging count mismatch")
    cursor = frame_at + 7
    for expected, actual, stage in zip(expected_abi, placements, staging):
        for key in ("ordinal", "name", "canonical_type", "abi_class", "width_bits", "signed",
                    "location", "register", "stack_offset"):
            require(actual.get(key) == expected.get(key),
                    f"{contract_id}: placement {expected['ordinal']} field {key} disagrees with ABI")
        require(int(stage["ordinal"]) == expected["ordinal"],
                f"{contract_id}: staging ordinal mismatch")
        if expected["ordinal"] == 0:
            require("shape" not in stage, f"{contract_id}: receiver staging unexpectedly has a parameter shape")
        else:
            parameter = method["parameters"][expected["ordinal"] - 1]
            require(stage.get("shape") == parameter["shape"],
                    f"{contract_id}: staged argument shape differs from frozen manifest")
            require(stage.get("canonical_type") == parameter["type"] and
                    actual.get("canonical_type") == parameter["type"],
                    f"{contract_id}: staged argument canonical type differs from frozen manifest")
            require(int(actual["width_bits"]) == int(parameter.get("widthBits", 64)) and
                    bool(actual["signed"]) == bool(parameter.get("signed", False)),
                    f"{contract_id}: staged argument width/signedness differs from manifest")
        expected_extension = "None"
        if expected["abi_class"] == "Integer" and int(expected["width_bits"]) < 64:
            expected_extension = "SignExtend" if expected["signed"] else "ZeroExtend"
        require(actual.get("extension") == expected_extension,
                f"{contract_id}: extension metadata differs from independent type classification")
        temp_disp = int(stage["temporary_frame_displacement"])
        # ComOut is an address argument: the staged value is LEA of its local cell,
        # whereas other argument values are loaded from their staged temp slot.
        if stage.get("shape") == "typed_com_out_cell":
            require(abs(temp_disp) % 8 == 0, f"{contract_id}: ComOut cell is not 8-byte aligned")
            zero = b"\x48\xC7\x85" + struct.pack("<i", temp_disp) + b"\0\0\0\0"
            sa, sz = int(stage["staging_start_offset"]), int(stage["staging_end_offset"])
            require(text_bytes[sa:sz].startswith(zero),
                    f"{contract_id}: ComOut local cell is not zero-initialized")
            marshal = b"\x48\x8D\x85" + struct.pack("<i", temp_disp)
        else:
            marshal = b"\x48\x8B\x85" + struct.pack("<i", temp_disp)
        load_pos = _find_bytes(text_bytes, marshal, cursor, vtable_at,
                               f"{contract_id} ABI ordinal {expected['ordinal']} temp load")
        cursor = load_pos + len(marshal)
        extension = str(actual["extension"])
        ext_bytes = b""
        width = int(actual["width_bits"])
        if extension == "SignExtend":
            ext_bytes = {8:b"\x48\x0F\xBE\xC0", 16:b"\x48\x0F\xBF\xC0", 32:b"\x48\x63\xC0"}.get(width, b"")
        elif extension == "ZeroExtend":
            ext_bytes = {8:b"\x0F\xB6\xC0", 16:b"\x0F\xB7\xC0", 32:b"\x89\xC0"}.get(width, b"")
        elif extension != "None":
            raise VerificationError(f"{contract_id}: unsupported extension {extension}")
        if ext_bytes:
            ext_pos = _find_bytes(text_bytes, ext_bytes, cursor, vtable_at,
                                  f"{contract_id} ABI ordinal {expected['ordinal']} extension")
            require(ext_pos - cursor <= 8,
                    f"{contract_id}: extension is not adjacent to staged argument load")
            cursor = ext_pos + len(ext_bytes)
        if expected["location"] == "Register":
            ordinal = expected["ordinal"]
            reg_bytes = (b"\x48\x89\xC1", b"\x48\x89\xC2", b"\x49\x89\xC0", b"\x49\x89\xC1")[ordinal]
            reg_pos = _find_bytes(text_bytes, reg_bytes, cursor, vtable_at,
                                  f"{contract_id} ABI ordinal {ordinal} register move")
            require(reg_pos - cursor <= 8,
                    f"{contract_id}: register move is not adjacent to staged value")
            cursor = reg_pos + len(reg_bytes)
        else:
            stack_bytes = b"\x48\x89\x44\x24" + bytes((expected["stack_offset"],))
            stack_pos = _find_bytes(text_bytes, stack_bytes, cursor, vtable_at,
                                    f"{contract_id} ABI ordinal {expected['ordinal']} stack store")
            require(stack_pos - cursor <= 8,
                    f"{contract_id}: stack store is not adjacent to staged value")
            cursor = stack_pos + len(stack_bytes)
    # The return register is EAX. For 32-bit HRESULT, sign extension must be
    # the final return normalization. Copyback instructions are restricted to
    # R10/R11 and cannot clobber EAX.
    copybacks = call.get("out_cell_copybacks", [])
    out_stages = [x for x in staging if x.get("shape") == "typed_com_out_cell"]
    require(len(copybacks) == len(out_stages),
            f"{contract_id}: ComOut local cells and copybacks are not one-to-one")
    for copy in copybacks:
        a, z = int(copy["copyback_start_offset"]), int(copy["copyback_end_offset"])
        require(start <= a < z <= end, f"{contract_id}: ComOut copyback escapes callsite")
        raw_copy = text_bytes[a:z]
        require(raw_copy.hex() == copy.get("instruction_bytes_hex"),
                f"{contract_id}: ComOut copyback bytes mismatch")
        require(sha256(raw_copy) == copy.get("instruction_sha256"),
                f"{contract_id}: ComOut copyback SHA-256 mismatch")
        require(call_end <= a and z <= release_at,
                f"{contract_id}: ComOut copyback is not after CALL and before frame release")
        require(len(raw_copy) == 17 and raw_copy[0:3] == b"\x4C\x8B\x95" and
                raw_copy[7:10] == b"\x4C\x8B\x9D" and raw_copy[14:17] == b"\x4D\x89\x1A",
                f"{contract_id}: ComOut copyback is not R10/R11-only pointer copy")
        caller_disp = struct.unpack_from("<i", raw_copy, 3)[0]
        local_disp = struct.unpack_from("<i", raw_copy, 10)[0]
        require(caller_disp == int(copy["caller_cell_pointer_displacement"]) and
                local_disp == int(copy["local_cell_displacement"]),
                f"{contract_id}: ComOut copyback source/destination displacement mismatch")
        matching = [x for x in out_stages if int(x["ordinal"]) == int(copy["ordinal"])]
        require(len(matching) == 1 and
                int(matching[0]["temporary_frame_displacement"]) == int(copy["local_cell_displacement"]),
                f"{contract_id}: ComOut cell/copyback identity mismatch")
        require(abs(int(copy["local_cell_displacement"])) % 8 == 0 and
                abs(int(copy["caller_cell_pointer_displacement"])) % 8 == 0,
                f"{contract_id}: ComOut copyback cell is not 8-byte aligned")
    return_type = str(method["return"]["type"])
    width = int(method["return"]["widthBits"])
    signed = bool(method["return"]["signed"])
    require(str(call["return_type"]) == return_type and
            int(call["return_width_bits"]) == width and bool(call["return_signed"]) == signed,
            f"{contract_id}: return ABI metadata differs from manifest")
    if width == 32:
        normalize = b"\x48\x63\xC0" if signed else b"\x89\xC0"
        normalize_size = len(normalize)
        require(ret_end >= normalize_size and text_bytes[ret_end - normalize_size:ret_end] == normalize,
                f"{contract_id}: signed/unsigned 32-bit return normalization is incorrect")
    else:
        require(ret_end == release_at + 7,
                f"{contract_id}: unexpected non-32-bit return normalization")
    require(release_at >= call_end and ret_end <= end,
            f"{contract_id}: return/copyback sequence is out of bounds")


def _verify_registered_iids(pe: PEImage, sidecar: dict[str, Any],
                            manifest: dict[str, Any]) -> int:
    interfaces = {x["name"]: x for x in manifest["interfaces"]}
    rdata = pe.sections[".rdata"]
    used = int(sidecar["data_size_bytes"])
    require(int(sidecar["data_rva"]) == rdata.virtual_address,
            "sidecar .rdata RVA differs from PE")
    require(0 < used <= rdata.virtual_size and used <= rdata.raw_size,
            "sidecar .rdata used range is invalid")
    rdata_bytes = pe.section_bytes(".rdata", used)
    keys: set[str] = set()
    for iid in sidecar.get("registered_iids", []):
        key = str(iid["key"])
        require(key.startswith("TRI02C_GUID_"), "registered IID key has invalid prefix")
        interface_name = key[len("TRI02C_GUID_"):]
        require(interface_name in interfaces, f"registered IID interface {interface_name} is not in manifest")
        offset = int(iid["data_offset"])
        require(offset % 16 == 0 and int(iid["alignment_bytes"]) == 16,
                f"registered IID {interface_name} is not 16-byte aligned")
        require(checked_add(offset, 16, used, f"registered IID {interface_name}") <= used,
                f"registered IID {interface_name} escapes .rdata")
        expected = uuid.UUID(str(interfaces[interface_name]["iid"])).bytes_le
        actual = rdata_bytes[offset:offset + 16]
        require(actual == expected, f"registered IID {interface_name} bytes differ from manifest IID")
        require(actual.hex() == iid["bytes_hex"] and sha256(actual) == iid["sha256"],
                f"registered IID {interface_name} sidecar bytes/hash mismatch")
        require(int(iid["data_rva"]) == rdata.virtual_address + offset,
                f"registered IID {interface_name} RVA does not match .rdata offset")
        require(interface_name not in keys, f"duplicate registered IID blob for {interface_name}")
        keys.add(interface_name)
    # Verify every RIP-relative LEA in .text computes to each registered IID blob.
    text = pe.section_bytes(".text", int(sidecar["text_size_bytes"]))
    lea_targets: set[int] = set()
    for pos in range(max(0, len(text) - 6)):
        if text[pos:pos + 3] == bytes((0x48,0x8D,0x05)):
            displacement = struct.unpack_from("<i", text, pos + 3)[0]
            lea_targets.add(int(sidecar["text_rva"]) + pos + 7 + displacement)
    for interface_name in keys:
        iid_row = next(x for x in sidecar["registered_iids"]
                       if x["key"] == "TRI02C_GUID_" + interface_name)
        require(int(iid_row["data_rva"]) in lea_targets,
                f"registered IID {interface_name} has no raw RIP-relative LEA reference")
    return len(keys)


def verify_artifacts(pe_bytes: bytes, sidecar_bytes: bytes, manifest_bytes: bytes,
                     expected_commit: str | None = None,
                     expected_source_sha256: str | None = None,
                     schema_bytes: bytes | None = None,
                     abi_module_bytes: bytes | None = None,
                     c4_probe_sidecar_bytes: bytes | None = None) -> dict[str, Any]:
    try:
        sidecar = json.loads(sidecar_bytes.decode("utf-8"))
        manifest = json.loads(manifest_bytes.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError("C3: malformed JSON input") from exc
    require(isinstance(sidecar, dict) and isinstance(manifest, dict), "C3: JSON roots must be objects")
    c4_probe_sidecar = None
    if c4_probe_sidecar_bytes is not None:
        try:
            c4_probe_sidecar = json.loads(c4_probe_sidecar_bytes.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise VerificationError("C4: malformed runtime-probe sidecar JSON") from exc
        require(isinstance(c4_probe_sidecar, dict) and c4_probe_sidecar.get("schema") == "sharnou.compiler.tri-0-2c-com-runtime-probe.v1",
                "C4: unsupported runtime-probe sidecar schema")
        require(c4_probe_sidecar.get("output_image_sha256") == sha256(pe_bytes),
                "C4: runtime-probe sidecar output-image hash mismatch")
    require(sidecar.get("schema") == "sharnou.compiler.tri-0-2c-com-vtable-callsites.v1",
            "C3: unsupported callsite sidecar schema")
    require(sidecar.get("qualification") == "C2_BOUNDED_WIN64_COM_VTABLE_LOWERING",
            "C3: sidecar is not a C.2 lowering result")
    require(sidecar.get("output_kind") == "Executable" and
            sidecar.get("machine") == "AMD64" and sidecar.get("optional_header_magic") == "PE32+",
            "C3: sidecar output profile is not AMD64 PE32+")
    commit = str(sidecar.get("source_commit", ""))
    require(len(commit) == 40 and all(c in "0123456789abcdef" for c in commit.lower()),
            "C3: source commit is not a full SHA")
    if expected_commit is not None:
        require(commit.lower() == expected_commit.lower(), "C3: source commit differs from exact-head candidate")
    source_hash = str(sidecar.get("source_sha256", ""))
    require(len(source_hash) == 64 and all(c in "0123456789abcdef" for c in source_hash),
            "C3: source fixture SHA-256 is malformed")
    if expected_source_sha256 is not None:
        require(source_hash == expected_source_sha256.lower(),
                "C3: source fixture SHA-256 differs from raw test source")
    require(sha256(manifest_bytes) == sidecar.get("com_manifest_sha256"),
            "C3: frozen COM manifest SHA-256 mismatch")
    if schema_bytes is not None:
        require(sha256(schema_bytes) == sidecar.get("com_schema_sha256"),
                "C3: COM manifest schema SHA-256 mismatch")
    if abi_module_bytes is not None:
        require(sha256(abi_module_bytes) == sidecar.get("abi_module_sha256"),
                "C3: ABI module source SHA-256 mismatch")
    require(sha256(pe_bytes) == sidecar.get("output_image_sha256"),
            "C3: raw PE SHA-256 differs from sidecar")
    pe = PEImage(pe_bytes)
    require(int(sidecar.get("text_rva", -1)) == pe.sections[".text"].virtual_address,
            "C3: sidecar .text RVA differs from PE")
    text_size = int(sidecar["text_size_bytes"])
    text = pe.section_bytes(".text", text_size)
    require(sha256(text) == sidecar.get("text_sha256"),
            "C3: raw .text SHA-256 differs from sidecar")
    require(int(sidecar.get("data_rva", -1)) == pe.sections[".rdata"].virtual_address,
            "C3: sidecar .rdata RVA differs from PE")
    require(int(sidecar.get("method_contract_count", -1)) == len(manifest["methods"]) == 26,
            "C3: manifest/sidecar method contract count mismatch")
    calls = sidecar.get("calls")
    require(isinstance(calls, list) and calls, "C3: callsite sidecar has no calls")
    require(int(sidecar.get("parsed_call_count", -1)) == len(calls) and
            int(sidecar.get("emitted_call_count", -1)) == len(calls),
            "C3: parsed/emitted call counts differ")
    methods = {str(x["contractId"]): x for x in manifest["methods"]}
    require(len(methods) == 26, "C3: manifest contract IDs are not unique")
    require({str(c["contract_id"]) for c in calls} == set(methods),
            "C3: emitted callsite contract set differs from frozen manifest")
    # The independent verifier re-derives the frame facts; do not accept the
    # sidecar's placement data as the ABI oracle.
    seen_ranges: list[tuple[int, int, str]] = []
    function_ranges: set[tuple[int, int]] = set()
    for call in calls:
        cid = str(call.get("contract_id", ""))
        require(cid in methods, f"C3: unknown method contract {cid}")
        _verify_com_callsite(pe, text, call, methods[cid], int(sidecar["text_rva"]))
        begin = int(call["sequence_start_offset"])
        end = int(call["sequence_end_offset"])
        seen_ranges.append((begin, end, cid))
        function_ranges.add((int(call["function_code_start_offset"]), int(call["function_code_end_offset"])))
    ordered = sorted(seen_ranges)
    for left, right in zip(ordered, ordered[1:]):
        require(left[1] <= right[0],
                f"C3: overlapping emitted callsite ranges {left[2]} and {right[2]}")
    pdata_stats, unwind_records = _check_unwind(pe, c4_probe_sidecar)
    # Every callsite's function interval must exactly match one raw .pdata entry.
    pdata_ranges = {(x["begin_rva"] - pe.sections[".text"].virtual_address,
                     x["end_rva"] - pe.sections[".text"].virtual_address)
                    for x in unwind_records}
    require(function_ranges <= pdata_ranges,
            "C3: sidecar function bounds are not backed by raw .pdata entries")
    iid_count = _verify_registered_iids(pe, sidecar, manifest)
    require(sidecar.get("machine_code_lowering") is True and
            sidecar.get("generated_pe_image") is True and
            sidecar.get("native_runtime_executed") is False,
            "C3: C.2 execution qualification flags are inconsistent")
    return {
        "schema": "sharnou.compiler.tri-0-2c-c3-independent-pe-report.v1",
        "result": "PASS_TRI_0_2C_C3_INDEPENDENT_RAW_PE_VERIFICATION",
        "candidate_commit": commit.lower(),
        "pe_sha256": sha256(pe_bytes),
        "manifest_sha256": sha256(manifest_bytes),
        "sidecar_sha256": sha256(sidecar_bytes),
        "architecture": "AMD64",
        "image_format": "PE32+",
        "section_count": len(pe.sections),
        "callsite_count": len(calls),
        "unique_contract_count": len(methods),
        "registered_iid_count": iid_count,
        "function_count": pdata_stats["runtime_function_count"],
        "unwind_record_count": pdata_stats["unwind_record_count"],
        "raw_call_bytes_verified": True,
        "abi_register_and_stack_placements_verified": True,
        "com_out_zero_init_address_and_copyback_verified": True,
        "registered_iid_rdata_bytes_verified": True,
        "pdata_xdata_and_prologue_unwind_verified": True,
        "native_runtime_executed": False,
        "c4_runtime_probe_sidecar_verified": c4_probe_sidecar is not None,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pe", required=True, help="Raw generated AMD64 PE32+ image")
    parser.add_argument("--sidecar", required=True, help="C.2 .tri02c-com-callsites.json")
    parser.add_argument("--manifest", required=True, help="Frozen Win64 D3D11 COM manifest JSON")
    parser.add_argument("--expected-commit", required=True, help="Exact source commit SHA")
    parser.add_argument("--expected-source-sha256", required=True,
                        help="SHA-256 of the original positive .sharnou fixture source")
    parser.add_argument("--schema", help="Frozen COM manifest JSON schema")
    parser.add_argument("--abi-module", help="Win64 ABI module whose source hash is recorded in the sidecar")
    parser.add_argument("--c4-sidecar", help="Optional C.4 sidecar binding compiler-generated runtime target leaves")
    parser.add_argument("--report", help="Write the JSON verifier report to this path")
    args = parser.parse_args(argv)
    try:
        pe_bytes = Path(args.pe).read_bytes()
        sidecar_bytes = Path(args.sidecar).read_bytes()
        manifest_bytes = Path(args.manifest).read_bytes()
        schema_bytes = Path(args.schema).read_bytes() if args.schema else None
        abi_module_bytes = Path(args.abi_module).read_bytes() if args.abi_module else None
        c4_probe_sidecar_bytes = Path(args.c4_sidecar).read_bytes() if args.c4_sidecar else None
        report = verify_artifacts(pe_bytes, sidecar_bytes, manifest_bytes,
                                  args.expected_commit, args.expected_source_sha256,
                                  schema_bytes, abi_module_bytes, c4_probe_sidecar_bytes)
        rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
        if args.report:
            Path(args.report).parent.mkdir(parents=True, exist_ok=True)
            Path(args.report).write_text(rendered, encoding="utf-8")
        sys.stdout.write(rendered)
        return 0
    except (OSError, VerificationError, KeyError, TypeError, ValueError, struct.error) as exc:
        sys.stderr.write("C3_VERIFY_REJECT: " + str(exc) + "\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
