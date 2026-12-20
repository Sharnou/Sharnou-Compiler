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
    def __init__(self, data: bytes, require_c4_profile: bool = False):
        self.data = data
        self.size = len(data)
        self.require_c4_profile = require_c4_profile
        self.dir64_reloc_targets: list[int] = []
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
        required_names = [".text", ".rdata", ".idata", ".pdata", ".xdata", ".reloc"]
        if self.require_c4_profile:
            required_names.append(".data")
        for required_name in required_names:
            require(required_name in self.sections, f"PE: required section {required_name} missing")
        if self.require_c4_profile:
            expected_order = [".text", ".rdata", ".data", ".idata", ".reloc", ".pdata", ".xdata"]
            require([x.name for x in self.section_order] == expected_order,
                    "C4 PE: section order must be .text/.rdata/.data/.idata/.reloc/.pdata/.xdata")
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
                    self.dir64_reloc_targets.append(page + displacement)
            pos += block_size
        require(pos == size, "PE: base-relocation directory has trailing bytes")


def _check_c4_manifest(pe: PEImage, manifest: dict[str, Any]) -> dict[str, Any]:
    require(manifest.get("schema") == "sharnou.native.tri02c-c4-linked-probe-manifest.v1",
            "C4 manifest: unsupported schema")
    require(manifest.get("qualificationDisposition") == "DEFER_NOT_ACCEPTED",
            "C4 manifest: qualification disposition must remain DEFER_NOT_ACCEPTED")
    integrity = manifest.get("integrity")
    require(isinstance(integrity, dict) and integrity.get("algorithm") == "SHA-256",
            "C4 manifest: missing SHA-256 integrity envelope")
    payload = {key: value for key, value in manifest.items() if key != "integrity"}
    canonical = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    require(sha256(canonical) == integrity.get("payloadSha256"),
            "C4 manifest: canonical payload digest mismatch")

    text_sec = pe.sections[".text"]
    rdata_sec = pe.sections[".rdata"]
    data_sec = pe.sections[".data"]
    require(data_sec.virtual_size >= 27044 and data_sec.raw_size >= 27044,
            "C4 .data: virtual/raw size must cover the 27,044-byte writable layout")
    require((data_sec.characteristics & 0xC0000040) == 0xC0000040 and
            (data_sec.characteristics & 0x20000000) == 0,
            "C4 .data: characteristics must be initialized read/write and non-executable")
    require(rdata_sec.virtual_size >= 64 and rdata_sec.raw_size >= 64,
            "C4 .rdata: insufficient bytes for the fixture bundle at +16")
    fixture = pe.section_bytes(".rdata", 64)[16:64]
    require(sha256(fixture) == "9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf",
            "C4 .rdata+16: frozen 48-byte fixture bundle SHA-256 mismatch")

    text_bytes = pe.section_bytes(".text")
    require(int(manifest.get("finalTextLengthBytes", -1)) == len(text_bytes) and
            sha256(text_bytes) == manifest.get("finalTextSha256"),
            "C4 manifest: final .text length/SHA-256 does not bind raw PE bytes")
    code_base = int(manifest.get("codeBaseOffset", -1))
    code_length = int(manifest.get("codeLengthBytes", -1))
    # The 7,907-byte unit includes the 28-byte Map/Unmap disp32 correction and
    # 24 bytes for host-refcount snapshots at trace-record offsets 0x6C and 0x70.
    require(code_base > 0 and code_base % 16 == 0 and code_length == 7907 and
            code_base + code_length <= len(text_bytes),
            "C4 manifest: linked code-unit range is not positive/aligned/exactly 7,907 bytes")
    require(sha256(text_bytes[code_base:code_base + code_length]) == manifest.get("codeUnitSha256"),
            "C4 manifest: linked code-unit SHA-256 mismatch")

    gap = manifest.get("alignmentGap")
    require(isinstance(gap, dict), "C4 manifest: alignment-gap record is missing")
    gap_start = int(gap.get("startOffset", -2))
    gap_size = int(gap.get("sizeBytes", -1))
    require(0 <= gap_size <= 15 and int(gap.get("pdataEntryCount", -1)) == 0 and
            gap.get("runtimeFunctionEntry") is False,
            "C4 manifest: alignment gap must be 0..15 bytes and must not create .pdata")
    if gap_size == 0:
        require(gap_start == -1 and int(gap.get("endOffset", -1)) == code_base,
                "C4 manifest: zero-length alignment gap has noncanonical bounds")
    else:
        require(gap_start >= 0 and gap_start + gap_size == code_base and
                int(gap.get("endOffset", -1)) == code_base and gap.get("fillByteHex") == "90",
                "C4 manifest: alignment gap does not end at codeBaseOffset")
        require(text_bytes[gap_start:code_base] == b"\x90" * gap_size,
                "C4 .text: alignment gap contains a non-NOP byte")

    bodies = manifest.get("bodies")
    require(isinstance(bodies, list) and len(bodies) == 136,
            "C4 manifest: exact 136-body inventory is required")
    inventory = manifest.get("bodyInventory", {})
    require(inventory.get("runtimeFunctions") == 136 and inventory.get("dispatcher") == 1 and
            inventory.get("framelessInitializer") == 1 and inventory.get("contractTailJumpThunks") == 26 and
            inventory.get("fallbackThunks") == 108 and inventory.get("framelessLeaves") == 135,
            "C4 manifest: body-kind totals differ from 1 + 1 + 26 + 108")
    sorted_bodies = sorted(bodies, key=lambda row: int(row["startOffset"]))
    body_by_symbol: dict[str, dict[str, Any]] = {}
    body_by_begin_rva: dict[int, dict[str, Any]] = {}
    kind_counts = {"dispatcher": 0, "frameless_initializer": 0, "contract_thunk": 0, "fallback_thunk": 0}
    previous_end = code_base
    for body in sorted_bodies:
        symbol = str(body.get("symbol", ""))
        kind = str(body.get("kind", ""))
        start = int(body.get("startOffset", -1))
        end = int(body.get("endOffset", -1))
        size = int(body.get("sizeBytes", -1))
        require(symbol and symbol not in body_by_symbol, f"C4 manifest: empty/duplicate body symbol {symbol!r}")
        require(kind in kind_counts, f"C4 manifest: unsupported body kind {kind!r} for {symbol}")
        require(start == previous_end and end > start and end - start == size and
                start >= code_base and end <= code_base + code_length,
                f"C4 manifest: C4 runtime bodies are not contiguous, ordered, or in range at {symbol}")
        raw = text_bytes[start:end]
        require(sha256(raw) == body.get("sha256"), f"C4 raw .text body SHA-256 mismatch: {symbol}")
        expected_unwind = "010b03050bf2040301500000" if kind == "dispatcher" else "01000000"
        require("".join(str(body.get("unwindInfoHex", "")).split()).lower() == expected_unwind,
                f"C4 manifest: unexpected UNWIND_INFO for {symbol}")
        require(int(body.get("unwindOperationCount", -1)) == (3 if kind == "dispatcher" else 0),
                f"C4 manifest: unexpected unwind operation count for {symbol}")
        body_by_symbol[symbol] = body
        begin_rva = text_sec.virtual_address + start
        require(begin_rva not in body_by_begin_rva, f"C4 manifest: duplicate BeginAddress for {symbol}")
        body_by_begin_rva[begin_rva] = body
        kind_counts[kind] += 1
        if kind == "dispatcher":
            require(symbol == "__c4_dispatcher" and start == code_base and size >= 20,
                    "C4 dispatcher: invalid symbol/start/size")
            require(raw[:11] == bytes((0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC, 0x80, 0, 0, 0)),
                    "C4 dispatcher: raw 0x80-frame prologue mismatch")
            dispatcher_info = manifest.get("dispatcher", {})
            epi = int(dispatcher_info.get("mainEpilogueOffset", -1))
            require(epi >= 11 and epi + 9 <= len(raw) and
                    raw[epi:epi + 9] == bytes((0x48, 0x81, 0xC4, 0x80, 0, 0, 0, 0x5D, 0xC3)),
                    "C4 dispatcher: raw main epilogue mismatch")
            require(dispatcher_info.get("symbol") == symbol and
                    int(dispatcher_info.get("startOffset", -1)) == start and
                    int(dispatcher_info.get("endOffset", -1)) == end and
                    dispatcher_info.get("unwind_info_hex") == "01 0B 03 05 0B F2 04 03 01 50 00 00",
                    "C4 dispatcher: summary record differs from body/raw contract")
        elif kind == "frameless_initializer":
            require(symbol == "SharnouC4_InitProbeInterface" and raw[-1:] == b"\xC3",
                    "C4 initializer: exact symbol or RET terminator mismatch")
        elif kind == "contract_thunk":
            require(size == 11 and raw[:2] == b"\x41\xBA" and raw[6:7] == b"\xE9",
                    f"C4 contract thunk: expected 11-byte MOV R10D,ordinal / JMP rel32: {symbol}")
            ordinal_text = symbol.removeprefix("__c4_contract_thunk_")
            require(len(ordinal_text) == 2 and ordinal_text.isdigit() and 1 <= int(ordinal_text) <= 26 and
                    struct.unpack_from("<I", raw, 2)[0] == int(ordinal_text),
                    f"C4 contract thunk: raw ordinal differs from symbol: {symbol}")
            target = start + 11 + struct.unpack_from("<i", raw, 7)[0]
            require(target == code_base, f"C4 contract thunk: tail-jump target is not dispatcher: {symbol}")
        elif kind == "fallback_thunk":
            require(size == 6 and raw == bytes((0xB8, 0x01, 0x40, 0x00, 0x80, 0xC3)),
                    f"C4 fallback thunk: exact E_NOTIMPL/RET bytes mismatch: {symbol}")
        previous_end = end

    require(kind_counts == {"dispatcher": 1, "frameless_initializer": 1,
                            "contract_thunk": 26, "fallback_thunk": 108},
            "C4 manifest: raw body-kind count mismatch")
    require(previous_end == code_base + code_length,
            "C4 manifest: body inventory does not cover the complete linked code unit")
    require(text_bytes[-3:] == bytes((0x31, 0xC0, 0xC3)),
            "C4 .text: final worker tail must remain 31 C0 C3")

    dispatcher = manifest.get("dispatcher", {})
    helper_labels = dispatcher.get("helperLabels", [])
    handler_labels = dispatcher.get("handlerLabels", [])
    for label in list(helper_labels) + list(handler_labels):
        label_offset = int(label.get("textOffset", -1))
        require(int(dispatcher["startOffset"]) <= label_offset < int(dispatcher["endOffset"]),
                f"C4 label is not strictly inside __c4_dispatcher: {label.get('name')}")
    expected_handlers = {f"C4_Handler_{n:02d}" for n in range(1, 27)}
    require({str(row.get("name")) for row in handler_labels} == expected_handlers and
            len({str(row.get("name")) for row in helper_labels}) >= 6,
            "C4 dispatcher helper/handler label inventory is incomplete")

    call_edges = manifest.get("c4CallEdges", [])
    seen_sources: set[int] = set()
    for edge in call_edges:
        source = int(edge.get("sourceOffset", -1))
        target = int(edge.get("targetOffset", -1))
        symbol = str(edge.get("targetSymbol", ""))
        require(source not in seen_sources, "C4 source CALL rel32 has a duplicate source offset")
        seen_sources.add(source)
        require(source >= 0 and source + 5 <= code_base and
                text_bytes[source:source + 1] == b"\xE8",
                "C4 source CALL rel32 has an invalid/duplicate source")
        require(str(edge.get("sourceFunctionId", "")) and symbol in body_by_symbol and
                target == int(body_by_symbol[symbol]["startOffset"]),
                "C4 source CALL rel32 owner/target escapes the manifest inventory")
        decoded = source + 5 + struct.unpack_from("<i", text_bytes, source + 1)[0]
        require(decoded == target, "C4 source CALL rel32 does not decode to its manifest target")

    text_begin = text_sec.virtual_address
    for body in sorted_bodies:
        body_begin = text_begin + int(body["startOffset"])
        body_end = text_begin + int(body["endOffset"])
        for relocation in pe.dir64_reloc_targets:
            require(not (relocation < body_end and relocation + 8 > body_begin),
                    f"C4 .text body contains a DIR64 relocation: {body['symbol']}")

    return {
        "body_count": len(sorted_bodies),
        "dispatcher_count": kind_counts["dispatcher"],
        "frameless_body_count": 135,
        "contract_tail_jump_thunk_count": kind_counts["contract_thunk"],
        "fallback_thunk_count": kind_counts["fallback_thunk"],
        "call_edge_count": len(call_edges),
        "code_base_offset": code_base,
        "code_length_bytes": code_length,
        "xdata_bytes": 552,
    }


def _check_unwind(pe: PEImage, c4_manifest: dict[str, Any] | None = None
                  ) -> tuple[dict[str, int], list[dict[str, int]]]:
    text = pe.sections[".text"]
    pdata = pe.sections[".pdata"]
    xdata = pe.sections[".xdata"]
    pdata_bytes = pe.section_bytes(".pdata")
    xdata_bytes = pe.section_bytes(".xdata")
    require(pdata.virtual_size % 12 == 0, ".pdata: size is not a multiple of RUNTIME_FUNCTION")
    require(len(pdata_bytes) == pdata.virtual_size, ".pdata: raw/virtual size mismatch")
    require(len(xdata_bytes) == xdata.virtual_size, ".xdata: raw/virtual size mismatch")
    c4_bodies: dict[int, dict[str, Any]] = {}
    c4_gap: tuple[int, int] | None = None
    if c4_manifest is not None:
        c4_bodies = {
            text.virtual_address + int(body["startOffset"]): body
            for body in c4_manifest["bodies"]
        }
        gap = c4_manifest["alignmentGap"]
        if int(gap["sizeBytes"]):
            c4_gap = (text.virtual_address + int(gap["startOffset"]),
                      text.virtual_address + int(gap["endOffset"]))
    records: list[dict[str, int]] = []
    previous_end = text.virtual_address
    unwind_rvas: list[int] = []
    seen_c4: set[str] = set()
    xdata_cursor = 0
    c4_seen_gap = False
    code_rva_start = text.virtual_address + int(c4_manifest["codeBaseOffset"]) if c4_manifest is not None else 0
    code_rva_end = code_rva_start + int(c4_manifest["codeLengthBytes"]) if c4_manifest is not None else 0
    gap_rva_start = text.virtual_address + int(c4_manifest["alignmentGap"]["startOffset"]) if c4_manifest is not None and int(c4_manifest["alignmentGap"]["sizeBytes"]) else 0
    gap_rva_end = text.virtual_address + int(c4_manifest["alignmentGap"]["endOffset"]) if c4_manifest is not None and int(c4_manifest["alignmentGap"]["sizeBytes"]) else 0
    for offset in range(0, pdata.virtual_size, 12):
        begin, end, unwind_rva = struct.unpack_from("<III", pdata_bytes, offset)
        require(begin < end, ".pdata: empty/reversed function range")
        if c4_manifest is not None:
            if begin < code_rva_end and end > code_rva_start:
                require(begin in c4_bodies,
                        ".pdata: synthetic/unknown RUNTIME_FUNCTION overlaps the C4 linked code-unit range")
            if gap_rva_end > gap_rva_start:
                require(not (begin < gap_rva_end and end > gap_rva_start),
                        ".pdata: fabricated RUNTIME_FUNCTION overlaps the NOP alignment gap")
        if begin != previous_end:
            allowed_gap = (c4_gap is not None and not c4_seen_gap and
                           previous_end == c4_gap[0] and begin == c4_gap[1])
            require(allowed_gap, ".pdata: function ranges overlap or leave an unrecorded gap")
            c4_seen_gap = True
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
        if begin in c4_bodies:
            body = c4_bodies[begin]
            symbol = str(body["symbol"])
            require(symbol not in seen_c4, f"C4 .pdata: duplicate RUNTIME_FUNCTION for {symbol}")
            seen_c4.add(symbol)
            require(end == text.virtual_address + int(body["endOffset"]),
                    f"C4 .pdata: EndAddress does not match manifest body {symbol}")
            dispatcher = body["kind"] == "dispatcher"
            expected = (bytes((0x01, 0x0B, 0x03, 0x05, 0x0B, 0xF2, 0x04, 0x03, 0x01, 0x50, 0x00, 0x00))
                        if dispatcher else bytes((0x01, 0x00, 0x00, 0x00)))
            record_size = len(expected)
            raw_record_offset = pe.rva_to_offset(unwind_rva, record_size, "C4 UNWIND_INFO record")
            raw_record = pe.data[raw_record_offset:raw_record_offset + record_size]
            require(raw_record == expected, f"C4 .xdata: raw UNWIND_INFO bytes mismatch for {symbol}")
            require((version, flags) == (1, 0), f"C4 .xdata: unsupported version/flags for {symbol}")
            if dispatcher:
                require((prolog_size, count_codes, frame) == (0x0B, 3, 0x05),
                        "C4 dispatcher .xdata: SizeOfProlog/CountOfCodes/Frame byte mismatch")
                slots = [raw_record[4 + i * 2:6 + i * 2] for i in range(3)]
                decoded = [(slot[0], slot[1] & 0x0F, slot[1] >> 4) for slot in slots]
                require(decoded == [(11, 2, 15), (4, 3, 0), (1, 0, 5)],
                        "C4 dispatcher .xdata: expected ALLOC_SMALL(0x80), SET_FPREG, PUSH_NONVOL RBP")
                function_offset = begin - text.virtual_address
                prologue = pe.section_bytes(".text")[function_offset:function_offset + 11]
                require(prologue == bytes((0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC, 0x80, 0, 0, 0)),
                        "C4 dispatcher .text prologue does not match raw UNWIND_INFO")
            else:
                require((prolog_size, count_codes, frame) == (0, 0, 0),
                        f"C4 frameless .xdata header is not 01 00 00 00 for {symbol}")
            unwind_rvas.append(unwind_rva)
            records.append({
                "begin_rva": begin, "end_rva": end, "unwind_rva": unwind_rva,
                "prologue_size": prolog_size, "unwind_codes": count_codes,
                "stack_allocation_bytes": 128 if dispatcher else 0,
                "frame_register": frame_register, "frame_offset_bytes": frame_offset,
                "unwind_size_bytes": record_size, "is_c4": 1,
            })
            previous_end = end
            require(unwind_rva == xdata.virtual_address + xdata_cursor,
                    "C4 .xdata: records are not a contiguous table in .pdata order")
            xdata_cursor += record_size
            continue

        require(version == 1 and flags == 0, ".xdata: unsupported UNWIND_INFO version/flags")
        require(4 <= count_codes <= 8, f".xdata: unexpected unwind-code count {count_codes}")
        require(frame_register == 5 and frame_offset == 0xF0,
                ".xdata: frame register/offset do not match emitted RBP frame")
        # The Win64 UNWIND_INFO code array is padded to an even number
        # of 16-bit slots. The padding is part of the encoded record size and
        # therefore of the .xdata sidecar cursor, but not CountOfCodes.
        padded_count_codes = count_codes + (count_codes & 1)
        info_size = 4 + padded_count_codes * 2
        xoff = pe.rva_to_offset(unwind_rva, info_size, "UNWIND_INFO codes")
        raw_info = pe.data[xoff:xoff + info_size]
        if count_codes & 1:
            require(raw_info[4 + count_codes * 2:6 + count_codes * 2] == b"\x00\x00",
                    ".xdata: odd UNWIND_CODE array has nonzero DWORD-alignment padding")
        slots = [raw_info[4 + i * 2:6 + i * 2] for i in range(count_codes)]
        parsed_ops: list[tuple[int, int, int]] = []
        i = 0
        alloc_size = None
        alloc_opinfo = None
        while i < len(slots):
            code_offset = slots[i][0]
            opbyte = slots[i][1]
            op = opbyte & 0x0F
            opinfo = opbyte >> 4
            if op == 3:
                require(opinfo == 0, ".xdata: SET_FPREG has nonzero OpInfo")
                parsed_ops.append((code_offset, op, opinfo))
                i += 1
            elif op == 1:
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
                alloc_opinfo = opinfo
                parsed_ops.append((code_offset, op, opinfo))
            elif op == 0:
                # C4I001 makes RDI nonvolatile in the owning source function.
                # The compiler records PUSH RDI as well as the mandatory PUSH RBP.
                require(opinfo in (5, 7), ".xdata: ordinary prologue saves an unapproved nonvolatile register")
                parsed_ops.append((code_offset, op, opinfo))
                i += 1
            else:
                raise VerificationError(f".xdata: unsupported unwind operation {op}")
        push_ops = [row for row in parsed_ops if row[1] == 0]
        push_regs = [row[2] for row in push_ops]  # unwind order is reverse prologue order
        require(push_regs in ([5], [7, 5]),
                f".xdata: expected PUSH RBP with optional compiler-owned PUSH RDI; found {push_regs}")
        alloc_ops = [row for row in parsed_ops if row[1] == 1]
        frame_ops = [row for row in parsed_ops if row[1] == 3]
        require(len(alloc_ops) == 1 and len(frame_ops) == 1 and alloc_size is not None and
                alloc_opinfo in (0, 1) and len(parsed_ops) == len(push_regs) + 2,
                ".xdata: unwind operations contain duplicates or missing allocation/frame setup")
        expected_count_codes = len(push_regs) + 1 + (2 if alloc_opinfo == 0 else 3)
        require(count_codes == expected_count_codes,
                ".xdata: CountOfCodes does not match PUSH/ALLOC_LARGE/SET_FPREG slot consumption")
        require(all(code_offset > 0 and code_offset <= prolog_size
                    for code_offset, _, _ in parsed_ops),
                ".xdata: unwind code offset escapes declared prologue")
        require(prolog_size >= 16 and prolog_size <= end - begin,
                ".xdata: invalid prologue size")

        function_offset = begin - text.virtual_address
        prologue = pe.section_bytes(".text")[function_offset:function_offset + prolog_size]
        chronological_push_regs = list(reversed(push_regs))
        expected_push_bytes = bytes(0x55 if reg == 5 else 0x57 for reg in chronological_push_regs)
        require(prologue[:len(expected_push_bytes)] == expected_push_bytes,
                ".text: PUSH_NONVOL instruction bytes do not match decoded RBP/RDI unwind records")
        # CodeOffset is the end of the described instruction. Do not assume
        # the SUB immediately follows PUSH: large frames contain the compiler's
        # page-touching stack-probe loop before the final SUB. Also, SizeOfProlog
        # may include post-LEA register-home stores not represented by unwind ops.
        sub_end = alloc_ops[0][0]
        sub_offset = sub_end - 7
        require(sub_offset >= len(expected_push_bytes) and
                prologue[sub_offset:sub_offset + 3] == b"\x48\x81\xEC",
                ".text: ALLOC_LARGE CodeOffset does not identify SUB RSP, imm32")
        stack_alloc = struct.unpack_from("<I", prologue, sub_offset + 3)[0]
        require(stack_alloc == alloc_size, ".xdata: ALLOC_LARGE does not match emitted SUB RSP")

        probe = prologue[len(expected_push_bytes):sub_offset]
        if alloc_size < 0x1000:
            require(len(probe) == 0,
                    ".text: unexpected stack-probe instructions below the 0x1000-byte threshold")
        else:
            # Exact bounded decoder for Emit-StackProbe's Win64 page-touch loop:
            # MOV R10,RSP; SUB R10,frame; MOV RAX,RSP; loop SUB RAX,0x1000 /
            # CMP RAX,R10 / JBE final / TEST [RAX],EAX / JMP loop; final
            # MOV RAX,R10 / TEST [RAX],EAX. Both rel32 edges are decoded.
            require(len(probe) == 40 and
                    probe[0:3] == bytes((0x49,0x89,0xE2)) and
                    probe[3:6] == bytes((0x49,0x81,0xEA)) and
                    struct.unpack_from("<I",probe,6)[0] == alloc_size and
                    probe[10:13] == bytes((0x48,0x89,0xE0)) and
                    probe[13:19] == bytes((0x48,0x2D,0x00,0x10,0x00,0x00)) and
                    probe[19:22] == bytes((0x4C,0x39,0xD0)) and
                    probe[22:24] == bytes((0x0F,0x86)) and
                    probe[28:30] == bytes((0x85,0x00)) and
                    probe[30:31] == bytes((0xE9,)) and
                    probe[35:38] == bytes((0x4C,0x89,0xD0)) and
                    probe[38:40] == bytes((0x85,0x00)),
                    ".text: large-frame stack probe does not match the bounded page-touch sequence")
            conditional_target = 28 + struct.unpack_from("<i",probe,24)[0]
            loop_target = 35 + struct.unpack_from("<i",probe,31)[0]
            require(conditional_target == 35 and loop_target == 13,
                    ".text: stack-probe rel32 branches do not target final block and loop head")

        require((8 - 8 * len(push_regs) - alloc_size) % 16 == 0,
                ".xdata: push count plus allocation does not preserve 16-byte call-site alignment")
        frame_code_offset = frame_ops[0][0]
        frame_start = frame_code_offset - 8
        require(frame_start == sub_end and frame_code_offset <= prolog_size,
                ".xdata: SET_FPREG CodeOffset does not identify the immediately following LEA within SizeOfProlog")
        require(prologue[frame_start:frame_start + 4] == b"\x48\x8D\xAC\x24",
                ".text: expected LEA RBP,[RSP+disp32] frame setup after stack allocation")
        frame_disp = struct.unpack_from("<I", prologue, frame_start + 4)[0]
        require(frame_disp == frame_offset, ".xdata: SET_FPREG offset does not match emitted LEA")

        # Cross-check each decoded operation's CodeOffset against its actual
        # instruction boundary, including the optional RDI save. The unwind
        # frame-pointer operation is allowed before the full prolog_size because
        # the compiler homes incoming arguments after setting RBP.
        push_expected_offsets = list(range(len(push_regs), 0, -1))
        require([row[0] for row in push_ops] == push_expected_offsets,
                ".xdata: PUSH_NONVOL CodeOffset order does not match emitted PUSH sequence")
        require(alloc_ops[0][0] == sub_end and frame_ops[0][0] == frame_start + 8 and
                frame_ops[0][0] <= prolog_size,
                ".xdata: ALLOC_LARGE/SET_FPREG CodeOffset does not match decoded instruction boundaries")
        unwind_rvas.append(unwind_rva)
        records.append({
            "begin_rva": begin, "end_rva": end, "unwind_rva": unwind_rva,
            "prologue_size": prolog_size, "unwind_codes": count_codes,
            "stack_allocation_bytes": alloc_size, "frame_register": frame_register,
            "frame_offset_bytes": frame_offset, "unwind_size_bytes": info_size, "is_c4": 0,
        })
        if c4_manifest is not None:
            require(unwind_rva == xdata.virtual_address + xdata_cursor,
                    ".xdata: ordinary records are not contiguous in .pdata order")
            xdata_cursor += info_size
        previous_end = end

    if c4_manifest is not None:
        require(len(seen_c4) == 136, ".pdata: not all 136 manifest-bound C4 bodies have RUNTIME_FUNCTION records")
        require(unwind_rvas == sorted(unwind_rvas), ".pdata/.xdata: unwind records are not in increasing .xdata order")
        require(xdata_cursor == xdata.virtual_size,
                ".xdata: independently decoded ordinary records plus the exact 552-byte C4 extension do not consume the section")
    else:
        require(unwind_rvas == [xdata.virtual_address + i * 12 for i in range(len(records))],
                ".pdata: unwind records are not a contiguous 12-byte .xdata table")
        require(len(records) * 12 == xdata.virtual_size,
                ".xdata: unused or overlapping unwind records remain")

    text_bytes = pe.section_bytes(".text")
    covered = previous_end - text.virtual_address
    require(0 <= covered <= text.virtual_size, ".pdata: function-table end escapes .text")
    require(text_bytes[covered:text.virtual_size] == bytes((0x31, 0xC0, 0xC3)),
            ".text: untracked tail is not the expected frameless worker stub")
    require(len(set(unwind_rvas)) == len(unwind_rvas), ".pdata: duplicate UNWIND_INFO pointer")
    return {
        "runtime_function_count": len(records),
        "unwind_record_count": len(records),
        "c4_runtime_function_count": 136 if c4_manifest is not None else 0,
        "c4_xdata_bytes": 552 if c4_manifest is not None else 0,
    }, records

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
                     c4_probe_manifest_bytes: bytes | None = None) -> dict[str, Any]:
    try:
        sidecar = json.loads(sidecar_bytes.decode("utf-8"))
        manifest = json.loads(manifest_bytes.decode("utf-8"))
        c4_manifest = json.loads(c4_probe_manifest_bytes.decode("utf-8")) if c4_probe_manifest_bytes is not None else None
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError("C3/C4: malformed JSON input") from exc
    require(isinstance(sidecar, dict) and isinstance(manifest, dict), "C3: JSON roots must be objects")
    require(c4_manifest is None or isinstance(c4_manifest, dict), "C4: manifest root must be an object")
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
    pe = PEImage(pe_bytes, require_c4_profile=c4_manifest is not None)
    c4_stats = _check_c4_manifest(pe, c4_manifest) if c4_manifest is not None else None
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
    pdata_stats, unwind_records = _check_unwind(pe, c4_manifest)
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
        "c4_probe_manifest_verified": c4_manifest is not None,
        "c4_body_count": c4_stats["body_count"] if c4_stats is not None else 0,
        "c4_frameless_body_count": c4_stats["frameless_body_count"] if c4_stats is not None else 0,
        "c4_call_edge_count": c4_stats["call_edge_count"] if c4_stats is not None else 0,
        "c4_xdata_bytes": pdata_stats["c4_xdata_bytes"],
        "c4_dir64_relocations_in_code_bodies": 0,
        "native_runtime_executed": False,
    }



def verify_c4_only_pe(pe_path: str, c4_manifest_path: str,
                      expected_commit: str, expected_source_sha256: str,
                      report_path: str | None = None) -> dict[str, Any]:
    """Independently verify a C4-only PE without the C3 26-contract sidecar."""
    try:
        pe_bytes = Path(pe_path).read_bytes()
        manifest_bytes = Path(c4_manifest_path).read_bytes()
        manifest = json.loads(manifest_bytes.decode("utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError("C4-only: cannot read PE or C4 linked-probe manifest") from exc

    require(isinstance(manifest, dict), "C4-only: linked-probe manifest root must be an object")
    require(len(expected_commit) == 40 and all(ch in "0123456789abcdef" for ch in expected_commit.lower()),
            "C4-only: expected commit must be a full SHA-1")
    require(len(expected_source_sha256) == 64 and all(ch in "0123456789abcdef" for ch in expected_source_sha256.lower()),
            "C4-only: expected source fixture SHA-256 is malformed")
    require(str(manifest.get("sourceCommit", "")).lower() == expected_commit.lower(),
            "C4-only: linked manifest sourceCommit differs from the exact candidate head")

    pe = PEImage(pe_bytes, require_c4_profile=True)
    required_order = [".text", ".rdata", ".data", ".idata", ".reloc", ".pdata", ".xdata"]
    require([section.name for section in pe.section_order] == required_order,
            "C4-only: PE does not have the exact seven-section order")
    c4_stats = _check_c4_manifest(pe, manifest)
    pdata_stats, unwind_records = _check_unwind(pe, manifest)
    require(c4_stats["body_count"] == 136 and c4_stats["frameless_body_count"] == 135,
            "C4-only: expected 136 C4 bodies and 135 frameless bodies")
    require(pdata_stats["c4_runtime_function_count"] == 136 and pdata_stats["c4_xdata_bytes"] == 552,
            "C4-only: raw .pdata/.xdata coverage does not match 136 records / 552 C4 bytes")

    c4_records = [row for row in unwind_records if row["is_c4"] == 1]
    ordinary_records = [row for row in unwind_records if row["is_c4"] == 0]
    require(len(c4_records) == 136 and sum(row["unwind_size_bytes"] for row in c4_records) == 552,
            "C4-only: C4 unwind records do not total 552 bytes")
    require(sum(row["unwind_size_bytes"] == 4 for row in c4_records) == 135 and
            sum(row["unwind_size_bytes"] == 12 for row in c4_records) == 1,
            "C4-only: expected 135 frameless 4-byte records and one 12-byte dispatcher record")
    require(bool(ordinary_records) and all(row["frame_register"] == 5 and row["frame_offset_bytes"] == 0xF0
                                           for row in ordinary_records),
            "C4-only: ordinary compiler frames do not retain RBP + 0xF0 unwind metadata")

    text_sec = pe.sections[".text"]
    text_bytes = pe.section_bytes(".text", text_sec.virtual_size)
    require(text_bytes[-3:] == bytes((0x31, 0xC0, 0xC3)),
            "C4-only: final worker tail is not 31 C0 C3")

    # Resolve the imports by name from the raw PE import descriptors. 0x70
    # and 0x78 are offsets in the compiler's logical IAT layout; the final PE
    # stores that table at the actual .idata RVA (0xD000 in this image).
    def read_ascii_rva(rva: int, label: str) -> str:
        offset = pe.rva_to_offset(rva, 1, label)
        section = next((sec for sec in pe.section_order
                        if sec.raw_pointer <= offset < sec.raw_pointer + sec.raw_size), None)
        require(section is not None, f"{label}: string is not inside a raw section")
        section_end = section.raw_pointer + section.raw_size
        terminator = pe.data.find(b"\x00", offset, section_end)
        require(terminator >= 0, f"{label}: unterminated import string")
        try:
            return pe.data[offset:terminator].decode("ascii")
        except UnicodeDecodeError as exc:
            raise VerificationError(f"{label}: import string is not ASCII") from exc

    import_rva, import_size = pe.directory(1)
    require(import_rva != 0 and import_size >= 20,
            "C4-only: PE import directory is missing or truncated")
    import_offset = pe.rva_to_offset(import_rva, import_size, "import descriptor table")
    imported_slots: dict[tuple[str, str], list[int]] = {}
    import_terminated = False
    for descriptor_offset in range(0, import_size, 20):
        require(import_size - descriptor_offset >= 20,
                "C4-only: truncated 20-byte import descriptor")
        original_thunk, timestamp, forwarder, name_rva, first_thunk = struct.unpack_from(
            "<IIIII", pe.data, import_offset + descriptor_offset
        )
        if not any((original_thunk, timestamp, forwarder, name_rva, first_thunk)):
            import_terminated = True
            break
        require(name_rva != 0 and first_thunk != 0,
                "C4-only: import descriptor has a null DLL name or FirstThunk")
        dll_name = read_ascii_rva(name_rva, "import DLL name").lower()
        lookup_rva = original_thunk or first_thunk
        thunk_terminated = False
        for thunk_index in range(4096):
            thunk_rva = lookup_rva + thunk_index * 8
            thunk_offset = pe.rva_to_offset(thunk_rva, 8, "import lookup thunk")
            thunk_value = struct.unpack_from("<Q", pe.data, thunk_offset)[0]
            if thunk_value == 0:
                thunk_terminated = True
                break
            if thunk_value & 0x8000000000000000:
                continue
            name_value = thunk_value & 0x7FFFFFFFFFFFFFFF
            require(name_value <= 0xFFFFFFFF,
                    "C4-only: import-by-name thunk contains a non-RVA value")
            name_offset = pe.rva_to_offset(int(name_value), 3, "import-by-name record")
            function_name_end = pe.data.find(
                b"\x00", name_offset + 2,
                min(len(pe.data), name_offset + 2 + 4096)
            )
            require(function_name_end >= 0,
                    "C4-only: import-by-name function name is unterminated")
            try:
                function_name = pe.data[name_offset + 2:function_name_end].decode("ascii")
            except UnicodeDecodeError as exc:
                raise VerificationError("C4-only: import function name is not ASCII") from exc
            imported_slots.setdefault((dll_name, function_name), []).append(
                first_thunk + thunk_index * 8
            )
        require(thunk_terminated,
                f"C4-only: import lookup table for {dll_name} has no bounded terminator")
    require(import_terminated,
            "C4-only: import descriptor array has no all-zero terminator")

    get_std_handle_slots = imported_slots.get(("kernel32.dll", "GetStdHandle"), [])
    write_file_slots = imported_slots.get(("kernel32.dll", "WriteFile"), [])
    require(len(get_std_handle_slots) == 1 and len(write_file_slots) == 1,
            "C4-only: raw import table must contain exactly one KERNEL32 GetStdHandle and WriteFile slot")
    idata = pe.sections[".idata"]
    get_std_handle_iat_rva = get_std_handle_slots[0]
    write_file_iat_rva = write_file_slots[0]
    require(get_std_handle_iat_rva - idata.virtual_address == 0x70 and
            write_file_iat_rva - idata.virtual_address == 0x78,
            "C4-only: GetStdHandle/WriteFile import slots moved from logical IAT offsets 0x70/0x78")

    # C4I007 is an inline source intrinsic in the owning entry function. Bound
    # its machine-code region using its unique 0xE0 local allocation and the
    # two explicit success/failure stack restorations, excluding the unrelated
    # GetStdHandle used earlier by ordinary executable startup.
    allocation = bytes((0x48, 0x81, 0xEC, 0xE0, 0x00, 0x00, 0x00))
    restoration = bytes((0x48, 0x81, 0xC4, 0xE0, 0x00, 0x00, 0x00))
    allocation_positions = [
        pos for pos in range(max(0, len(text_bytes) - len(allocation) + 1))
        if text_bytes.startswith(allocation, pos)
    ]
    require(len(allocation_positions) == 1,
            "C4-only: expected one unique C4I007 SUB RSP,0xE0 frame in .text")
    c4i007_start = allocation_positions[0]
    restoration_positions = [
        pos for pos in range(c4i007_start + len(allocation), len(text_bytes) - len(restoration) + 1)
        if text_bytes.startswith(restoration, pos)
    ]
    require(len(restoration_positions) == 2,
            "C4-only: C4I007 must have exactly two ADD RSP,0xE0 success/failure restores")
    c4i007_end = restoration_positions[1] + len(restoration)
    c4i007_text = text_bytes[c4i007_start:c4i007_end]
    require(c4i007_text.find(bytes((0xB9, 0xF5, 0xFF, 0xFF, 0xFF))) >= 0,
            "C4-only: C4I007 does not request STD_OUTPUT_HANDLE (-11) before GetStdHandle")

    iat_targets: list[int] = []
    for pos in range(0, max(0, len(c4i007_text) - 5)):
        if c4i007_text[pos:pos + 2] == b"\xFF\x15":
            displacement = struct.unpack_from("<i", c4i007_text, pos + 2)[0]
            iat_targets.append(text_sec.virtual_address + c4i007_start + pos + 6 + displacement)
    get_std_handle_calls = sum(target == get_std_handle_iat_rva for target in iat_targets)
    write_file_calls = sum(target == write_file_iat_rva for target in iat_targets)
    require(len(iat_targets) == 4 and get_std_handle_calls == 1 and write_file_calls == 3,
            ("C4-only: bounded C4I007 frame must contain exactly one GetStdHandle and "
             f"three WriteFile calls; raw IAT call targets={[hex(x) for x in iat_targets]}"))

    # RSP displacements >= 0x80 must use ModR/M mod=10 + SIB + disp32.
    # Any matching ModR/M mod=01 disp8 byte is sign-extended by AMD64.
    disp32_modrm = {0x84, 0x8C, 0x94, 0x9C, 0xA4, 0xAC, 0xB4, 0xBC}
    disp8_modrm = {0x44, 0x4C, 0x54, 0x5C, 0x64, 0x6C, 0x74, 0x7C}
    required_displacements = (0xB8, 0xC0, 0xC8, 0xCC)
    verified_disp32_counts: dict[int, int] = {}
    for displacement in required_displacements:
        encoded = struct.pack("<I", displacement)
        disp32_positions = [
            pos for pos in range(max(0, len(c4i007_text) - 5))
            if c4i007_text[pos] in disp32_modrm and c4i007_text[pos + 1] == 0x24 and
            c4i007_text[pos + 2:pos + 6] == encoded
        ]
        require(len(disp32_positions) > 0,
                f"C4-only: [RSP+0x{displacement:02X}] lacks SIB + disp32 encoding")
        disp8_positions = [
            pos for pos in range(max(0, len(c4i007_text) - 2))
            if c4i007_text[pos] in disp8_modrm and c4i007_text[pos + 1] == 0x24 and
            c4i007_text[pos + 2] == displacement
        ]
        require(not disp8_positions,
                f"C4-only: signed disp8 encoding found for [RSP+0x{displacement:02X}]")
        verified_disp32_counts[displacement] = len(disp32_positions)

    report = {
        "schema": "sharnou.compiler.tri-0-2c-c4-only-independent-pe-report.v1",
        "result": "PASS_TRI_0_2C_C4_ONLY_INDEPENDENT_RAW_PE_VERIFICATION",
        "candidate_commit": expected_commit.lower(),
        "source_fixture_sha256": expected_source_sha256.lower(),
        "pe_sha256": sha256(pe_bytes),
        "c4_manifest_sha256": sha256(manifest_bytes),
        "architecture": "AMD64",
        "image_format": "PE32+",
        "section_count": len(pe.sections),
        "c4_probe_manifest_verified": True,
        "c4_body_count": c4_stats["body_count"],
        "c4_frameless_body_count": c4_stats["frameless_body_count"],
        "c4_xdata_bytes": pdata_stats["c4_xdata_bytes"],
        "c4_dir64_relocations_in_code_bodies": 0,
        "c4i007_getstdhandle_callsites": get_std_handle_calls,
        "c4i007_writefile_callsites": write_file_calls,
        "c4_dispatcher_prologue_and_unwind_verified": True,
        "ordinary_rbp_f0_frames_verified": len(ordinary_records),
        "worker_tail_31_c0_c3_verified": True,
        "c4i007_frame_text_offset_start": c4i007_start,
        "c4i007_frame_text_offset_end": c4i007_end,
        "getstdhandle_iat_rva": get_std_handle_iat_rva,
        "writefile_iat_rva": write_file_iat_rva,
        "getstdhandle_iat_offset": get_std_handle_iat_rva - idata.virtual_address,
        "writefile_iat_offset": write_file_iat_rva - idata.virtual_address,
        "rsp_disp32_offsets_verified": [0xB8, 0xC0, 0xC8, 0xCC],
        "rsp_disp32_operand_counts": {f"0x{k:02X}": v for k, v in verified_disp32_counts.items()},
        "native_runtime_executed": False,
    }
    if report_path:
        Path(report_path).parent.mkdir(parents=True, exist_ok=True)
        Path(report_path).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return report

def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pe", required=True, help="Raw generated AMD64 PE32+ image")
    parser.add_argument("--sidecar", help="C.2 .tri02c-com-callsites.json")
    parser.add_argument("--manifest", help="Frozen Win64 D3D11 COM manifest JSON")
    parser.add_argument("--expected-commit", required=True, help="Exact source commit SHA")
    parser.add_argument("--expected-source-sha256", required=True,
                        help="SHA-256 of the original positive .sharnou fixture source")
    parser.add_argument("--schema", help="Frozen COM manifest JSON schema")
    parser.add_argument("--abi-module", help="Win64 ABI module whose source hash is recorded in the sidecar")
    parser.add_argument("--c4-probe-manifest", help="Independently checked C4 linked-probe manifest JSON")
    parser.add_argument("--c4-only", action="store_true",
                        help="Verify a C4-only PE without requiring the 26-contract C3 callsite set.")
    parser.add_argument("--report", help="Write the JSON verifier report to this path")
    args = parser.parse_args(argv)
    try:
        if args.c4_only:
            if not args.c4_probe_manifest:
                raise VerificationError("C4-only: --c4-probe-manifest is required")
            report = verify_c4_only_pe(args.pe, args.c4_probe_manifest,
                                       args.expected_commit, args.expected_source_sha256, args.report)
        else:
            if not args.sidecar or not args.manifest:
                raise VerificationError("C3/C4 verification requires both --sidecar and --manifest")
            pe_bytes = Path(args.pe).read_bytes()
            sidecar_bytes = Path(args.sidecar).read_bytes()
            manifest_bytes = Path(args.manifest).read_bytes()
            schema_bytes = Path(args.schema).read_bytes() if args.schema else None
            abi_module_bytes = Path(args.abi_module).read_bytes() if args.abi_module else None
            c4_probe_manifest_bytes = Path(args.c4_probe_manifest).read_bytes() if args.c4_probe_manifest else None
            report = verify_artifacts(pe_bytes, sidecar_bytes, manifest_bytes,
                                      args.expected_commit, args.expected_source_sha256,
                                      schema_bytes, abi_module_bytes, c4_probe_manifest_bytes)
            if args.report:
                Path(args.report).parent.mkdir(parents=True, exist_ok=True)
                Path(args.report).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
        return 0
    except (OSError, VerificationError, KeyError, TypeError, ValueError, struct.error) as exc:
        prefix = "C4_VERIFY_REJECT" if args.c4_only else "C3_VERIFY_REJECT"
        sys.stderr.write(prefix + ": " + str(exc) + "\n")
        return 1

if __name__ == "__main__":
    raise SystemExit(main())
