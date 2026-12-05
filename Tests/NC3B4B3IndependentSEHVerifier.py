#!/usr/bin/env python3
"""Independent raw-PE verifier for NC.3B.4B.3.

Uses only Python's standard library. It deliberately does not import or invoke the
NC.3B.4B.2 serializer/parser, PowerShell PE verifier, or sidecar verifier.
"""
from __future__ import annotations

import hashlib
import json
import os
import struct
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any


class VerifyError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerifyError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_json(path: Path) -> Any:
    require(path.is_file(), f"required input file missing: {path}")
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise VerifyError(f"invalid JSON at {path}: {exc}") from exc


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
        return self.virtual_address + self.virtual_size

    @property
    def raw_end(self) -> int:
        return self.raw_pointer + self.raw_size


@dataclass(frozen=True)
class RuntimeFunction:
    index: int
    begin: int
    end: int
    unwind: int


def checked_slice(data: bytes, offset: int, size: int, what: str) -> bytes:
    require(offset >= 0 and size >= 0, f"{what}: negative offset/size")
    require(offset <= len(data) and size <= len(data) - offset, f"{what}: truncated extent")
    return data[offset : offset + size]


class PEImage:
    IMAGE_FILE_MACHINE_AMD64 = 0x8664
    PE32_PLUS_MAGIC = 0x20B
    IMAGE_SCN_MEM_EXECUTE = 0x20000000
    IMAGE_SCN_MEM_READ = 0x40000000
    IMAGE_SCN_MEM_WRITE = 0x80000000
    IMAGE_SCN_CNT_INITIALIZED_DATA = 0x00000040

    def __init__(self, image: bytes):
        self.data = image
        require(len(image) >= 0x40, "PE: file is shorter than DOS header")
        require(image[:2] == b"MZ", "PE: invalid DOS signature")
        self.pe_offset = struct.unpack_from("<I", image, 0x3C)[0]
        checked_slice(image, self.pe_offset, 24, "PE/COFF headers")
        require(image[self.pe_offset : self.pe_offset + 4] == b"PE\0\0", "PE: invalid PE signature")
        coff = self.pe_offset + 4
        (
            self.machine,
            section_count,
            _timestamp,
            _symbols,
            _symbol_count,
            optional_size,
            _characteristics,
        ) = struct.unpack_from("<HHIIIHH", image, coff)
        require(self.machine == self.IMAGE_FILE_MACHINE_AMD64, "PE: image is not AMD64")
        require(1 <= section_count <= 96, "PE: unreasonable section count")
        self.optional_offset = coff + 20
        optional = checked_slice(image, self.optional_offset, optional_size, "optional header")
        require(len(optional) >= 112 + 4 * 8, "PE: optional header lacks exception data-directory entry")
        magic = struct.unpack_from("<H", image, self.optional_offset)[0]
        require(magic == self.PE32_PLUS_MAGIC, "PE: image is not PE32+")
        self.image_base = struct.unpack_from("<Q", image, self.optional_offset + 24)[0]
        self.size_of_image = struct.unpack_from("<I", image, self.optional_offset + 56)[0]
        self.size_of_headers = struct.unpack_from("<I", image, self.optional_offset + 60)[0]
        number_of_dirs = struct.unpack_from("<I", image, self.optional_offset + 108)[0]
        require(number_of_dirs > 3, "PE: no exception data-directory entry")
        self.exception_rva, self.exception_size = struct.unpack_from(
            "<II", image, self.optional_offset + 112 + 3 * 8
        )
        require(self.exception_rva != 0 and self.exception_size != 0, "PE: missing exception directory")
        table = self.optional_offset + optional_size
        checked_slice(image, table, section_count * 40, "section table")
        sections: list[Section] = []
        seen: set[str] = set()
        for index in range(section_count):
            offset = table + index * 40
            name = image[offset : offset + 8].split(b"\0", 1)[0].decode("ascii", "strict")
            virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
                "<IIII", image, offset + 8
            )
            characteristics = struct.unpack_from("<I", image, offset + 36)[0]
            require(name and name not in seen, f"PE: empty or duplicate section name {name!r}")
            seen.add(name)
            require(virtual_address + virtual_size <= 0x100000000, f"PE: {name} virtual range overflows")
            require(raw_pointer + raw_size <= len(image), f"PE: {name} raw range exceeds file")
            require(virtual_address + virtual_size <= self.size_of_image, f"PE: {name} exceeds SizeOfImage")
            sections.append(
                Section(name, virtual_size, virtual_address, raw_size, raw_pointer, characteristics)
            )
        virtual_sorted = sorted(sections, key=lambda s: s.virtual_address)
        for previous, current in zip(virtual_sorted, virtual_sorted[1:]):
            require(previous.virtual_end <= current.virtual_address, "PE: section virtual ranges overlap")
        raw_ranges = sorted(
            (s.raw_pointer, s.raw_end, s.name) for s in sections if s.raw_size
        )
        for previous, current in zip(raw_ranges, raw_ranges[1:]):
            require(previous[1] <= current[0], f"PE: section raw ranges overlap ({previous[2]}/{current[2]})")
        self.sections = {section.name: section for section in sections}
        for name in (".text", ".pdata", ".xdata"):
            require(name in self.sections, f"PE: required {name} section is missing")
        self.text = self.sections[".text"]
        self.pdata = self.sections[".pdata"]
        self.xdata = self.sections[".xdata"]
        text_flags = self.text.characteristics
        require(text_flags & self.IMAGE_SCN_MEM_EXECUTE, "PE: .text is not executable")
        require(text_flags & self.IMAGE_SCN_MEM_READ, "PE: .text is not readable")
        require(not (text_flags & self.IMAGE_SCN_MEM_WRITE), "PE: .text is writable")
        for section in (self.pdata, self.xdata):
            flags = section.characteristics
            require(flags & self.IMAGE_SCN_MEM_READ, f"PE: {section.name} is not readable")
            require(not (flags & self.IMAGE_SCN_MEM_WRITE), f"PE: {section.name} is writable")
            require(not (flags & self.IMAGE_SCN_MEM_EXECUTE), f"PE: {section.name} is executable")
            require(flags & self.IMAGE_SCN_CNT_INITIALIZED_DATA, f"PE: {section.name} is not initialized data")
        require(self.exception_rva >= self.pdata.virtual_address, "PE: exception directory is not in .pdata")
        require(
            self.exception_rva + self.exception_size <= self.pdata.virtual_end,
            "PE: exception directory exceeds .pdata",
        )
        require(self.exception_size % 12 == 0, "PE: exception directory size is not a RUNTIME_FUNCTION multiple of 12")

    def rva_to_offset(self, rva: int, size: int, expected: Section | None = None) -> int:
        require(0 <= rva <= 0xFFFFFFFF and size >= 0, "PE RVA: invalid input")
        candidates = [expected] if expected is not None else list(self.sections.values())
        for section in candidates:
            if section is None:
                continue
            delta = rva - section.virtual_address
            if (
                delta >= 0
                and delta + size <= section.virtual_size
                and delta + size <= section.raw_size
            ):
                offset = section.raw_pointer + delta
                checked_slice(self.data, offset, size, f"RVA {rva:#x}")
                return offset
        raise VerifyError(f"RVA {rva:#x}+{size:#x} is not backed by exactly the requested section raw bytes")

    def functions(self) -> list[RuntimeFunction]:
        offset = self.rva_to_offset(self.exception_rva, self.exception_size, self.pdata)
        result: list[RuntimeFunction] = []
        previous_end = 0
        count = self.exception_size // 12
        for index in range(count):
            begin, end, unwind = struct.unpack_from("<III", self.data, offset + index * 12)
            require(begin < end, f".pdata[{index}]: empty/reversed runtime function")
            require(
                self.text.virtual_address <= begin < end <= self.text.virtual_end,
                f".pdata[{index}]: function range is outside .text",
            )
            require(index == 0 or begin >= previous_end, f".pdata[{index}]: runtime functions overlap or are unsorted")
            require(unwind % 4 == 0, f".pdata[{index}]: UnwindData is not DWORD-aligned")
            self.rva_to_offset(unwind, 4, self.xdata)
            previous_end = end
            result.append(RuntimeFunction(index, begin, end, unwind))
        require(bool(result), "PE: exception directory contains no runtime functions")
        return result


@dataclass(frozen=True)
class Scope:
    protected_begin: int
    protected_end: int
    handler_begin: int
    handler_end: int
    filter_rva: int
    parent: int
    kind: int
    flags: int
    depth: int
    order: int


@dataclass(frozen=True)
class UnwindRecord:
    runtime: RuntimeFunction
    file_offset: int
    length: int
    version: int
    flags: int
    count_of_codes: int
    handler_rva_offset: int | None
    handler_rva: int | None
    handler_data_offset: int | None
    handler_data: bytes | None
    scopes: tuple[Scope, ...]


def parse_scope_data(
    data: bytes,
    *,
    function_begin: int,
    function_end: int,
    text: Section,
) -> tuple[Scope, ...]:
    require(len(data) >= 32, "HandlerData: truncated 32-byte header")
    (
        magic,
        version,
        header_size,
        total_size,
        count,
        entry_size,
        flags,
        owner_begin,
        owner_end,
        reserved,
    ) = struct.unpack_from("<IHHIIHHIII", data, 0)
    require(magic == 0x48454853, "HandlerData: invalid SHEH magic")
    require(version == 1, "HandlerData: unsupported version")
    require(header_size == 32 and entry_size == 32, "HandlerData: invalid fixed structure sizes")
    require(flags == 0 and reserved == 0, "HandlerData: nonzero reserved header fields")
    require(count <= 4096, "HandlerData: ScopeCount exceeds 4096")
    require(total_size == 32 + count * 32, "HandlerData: TotalSize does not match ScopeCount")
    require(total_size == len(data), "HandlerData: trailing or truncated bytes")
    require(total_size <= 1_048_576, "HandlerData: exceeds 1 MiB")
    require(owner_begin == function_begin and owner_end == function_end, "HandlerData: owner RVAs disagree with .pdata")
    require(function_begin < function_end, "HandlerData: owning function range is empty")

    scopes: list[Scope] = []
    sibling_orders: set[tuple[int, int]] = set()
    text_end = text.virtual_end
    for index in range(count):
        offset = 32 + index * 32
        item = Scope(*struct.unpack_from("<IIIIIIHHHH", data, offset))
        require(
            function_begin <= item.protected_begin < item.protected_end <= function_end,
            f"HandlerData scope {index}: protected range is not a nonempty owner subrange",
        )
        require(
            text.virtual_address <= item.handler_begin < item.handler_end <= text_end,
            f"HandlerData scope {index}: handler range is outside .text",
        )
        if item.filter_rva:
            require(
                text.virtual_address <= item.filter_rva < text_end,
                f"HandlerData scope {index}: FilterRva is outside .text",
            )
        require(item.kind in (1, 2), f"HandlerData scope {index}: unsupported Kind")
        require(item.flags == 0, f"HandlerData scope {index}: Flags must be zero")
        if item.kind == 2:
            require(item.filter_rva == 0, f"HandlerData scope {index}: CLEANUP must have FilterRva zero")
        if item.parent == 0xFFFFFFFF:
            require(item.depth == 0, f"HandlerData scope {index}: root depth must be zero")
        else:
            require(item.parent < index, f"HandlerData scope {index}: parent does not precede child")
            parent = scopes[item.parent]
            require(
                parent.protected_begin <= item.protected_begin
                and parent.protected_end >= item.protected_end
                and (
                    parent.protected_begin < item.protected_begin
                    or parent.protected_end > item.protected_end
                ),
                f"HandlerData scope {index}: parent does not strictly contain child",
            )
            require(item.depth == parent.depth + 1, f"HandlerData scope {index}: wrong lexical depth")
        sibling_key = (item.parent, item.order)
        require(sibling_key not in sibling_orders, f"HandlerData scope {index}: duplicate sibling Order")
        sibling_orders.add(sibling_key)
        scopes.append(item)
    return tuple(scopes)


def independent_unwind_records(
    image: PEImage,
    runtime_functions: list[RuntimeFunction],
    manifest: dict[str, Any],
    sidecar: bytes,
) -> list[UnwindRecord]:
    manifest_records = manifest.get("records")
    require(isinstance(manifest_records, list), "manifest v3: records must be an array")
    require(len(manifest_records) == len(runtime_functions), "manifest/.pdata record count mismatch")
    require(manifest.get("schema_version") == 3, "manifest: independent verifier expects schema v3")
    require(manifest.get("handler_data_profile") == "SHAR_EH_DATA_V1", "manifest: wrong HandlerData profile")
    require(manifest.get("native_dispatch_enabled") is False, "manifest: dispatch must remain disabled")
    require(manifest.get("binary_size_bytes") == len(sidecar), "manifest: sidecar byte size mismatch")
    require(manifest.get("binary_sha256") == sha256(sidecar), "manifest: sidecar SHA-256 mismatch")
    require(len(sidecar) <= 1_048_576, "sidecar: size exceeds HandlerData profile ceiling")
    xdata_bytes = checked_slice(
        image.data,
        image.xdata.raw_pointer,
        image.xdata.virtual_size,
        ".xdata content",
    )
    require(xdata_bytes == sidecar, ".xdata raw bytes differ from the independently generated sidecar")
    records: list[UnwindRecord] = []
    cursor = 0
    for runtime, metadata in zip(runtime_functions, manifest_records):
        require(metadata.get("sidecar_offset") == cursor, f"{metadata.get('symbol')}: sidecar records are not contiguous")
        require(metadata.get("function_begin_rva") == runtime.begin, f"{metadata.get('symbol')}: manifest begin RVA differs from .pdata")
        require(metadata.get("function_end_rva") == runtime.end, f"{metadata.get('symbol')}: manifest end RVA differs from .pdata")
        expected_unwind_rva = image.xdata.virtual_address + cursor
        require(runtime.unwind == expected_unwind_rva, f"{metadata.get('symbol')}: .pdata UnwindData differs from sequential .xdata offset")
        file_offset = image.rva_to_offset(runtime.unwind, 4, image.xdata)
        header = checked_slice(image.data, file_offset, 4, "UNWIND_INFO header")
        version = header[0] & 0x07
        flags = header[0] >> 3
        count_of_codes = header[2]
        require(version == 1, f"{metadata.get('symbol')}: unsupported UNWIND_INFO version")
        require(flags in (0, 1, 2, 3), f"{metadata.get('symbol')}: unsupported EH/UH/CHAININFO flag mask")
        padded_slots = count_of_codes + (count_of_codes & 1)
        handler_offset = 4 + 2 * padded_slots
        minimum_length = handler_offset + (4 if flags else 0)
        checked_slice(image.data, file_offset, minimum_length, "UNWIND_INFO base record")
        handler_rva: int | None = None
        handler_data_offset: int | None = None
        handler_data: bytes | None = None
        scopes: tuple[Scope, ...] = ()
        if flags:
            handler_rva = struct.unpack_from("<I", image.data, file_offset + handler_offset)[0]
            require(handler_rva != 0, f"{metadata.get('symbol')}: zero HandlerRVA")
            handler_target_offset = image.rva_to_offset(handler_rva, 1, image.text)
            require(handler_target_offset is not None, f"{metadata.get('symbol')}: HandlerRVA does not resolve to .text")
            handler_data_offset = handler_offset + 4
            absolute_data_offset = file_offset + handler_data_offset
            magic = struct.unpack_from("<I", image.data, absolute_data_offset)[0]
            require(magic == 0x48454853, f"{metadata.get('symbol')}: SHAR_EH_DATA_V1 is missing immediately after HandlerRVA")
            if absolute_data_offset < image.xdata.raw_pointer or (
                absolute_data_offset - image.xdata.raw_pointer
            ) >= image.xdata.virtual_size:
                raise VerifyError(f"{metadata.get('symbol')}: HandlerData begins outside .xdata")
            remaining = image.xdata.virtual_size - (absolute_data_offset - image.xdata.raw_pointer)
            checked_slice(image.data, absolute_data_offset, remaining, "HandlerData candidate extent")
            total_size = struct.unpack_from("<I", image.data, absolute_data_offset + 8)[0]
            handler_data = checked_slice(image.data, absolute_data_offset, total_size, "SHAR_EH_DATA_V1 extent")
            scopes = parse_scope_data(
                handler_data,
                function_begin=runtime.begin,
                function_end=runtime.end,
                text=image.text,
            )
            record_length = handler_data_offset + total_size
            require(metadata.get("handler_flags") == flags, f"{metadata.get('symbol')}: manifest flags mismatch")
            require(metadata.get("handler_rva_offset") == handler_offset, f"{metadata.get('symbol')}: manifest HandlerRVA offset mismatch")
            require(metadata.get("handler_rva") == handler_rva, f"{metadata.get('symbol')}: manifest HandlerRVA mismatch")
            require(metadata.get("handler_data_offset") == handler_data_offset, f"{metadata.get('symbol')}: manifest HandlerData offset mismatch")
            require(metadata.get("handler_data_size_bytes") == len(handler_data), f"{metadata.get('symbol')}: manifest HandlerData size mismatch")
            require(metadata.get("handler_data_sha256") == sha256(handler_data), f"{metadata.get('symbol')}: manifest HandlerData digest mismatch")
            require(metadata.get("handler_data_hex") == handler_data.hex(), f"{metadata.get('symbol')}: manifest HandlerData hex mismatch")
            require(metadata.get("handler_scope_count") == len(scopes), f"{metadata.get('symbol')}: manifest scope count mismatch")
        else:
            require(metadata.get("handler_flags") == 0, f"{metadata.get('symbol')}: Flags-0 manifest flag mismatch")
            require(metadata.get("handler_data_size_bytes") is None, f"{metadata.get('symbol')}: Flags-0 record must not have HandlerData")
            record_length = minimum_length
        require(record_length % 4 == 0, f"{metadata.get('symbol')}: record is not DWORD-aligned")
        record_bytes = checked_slice(image.data, file_offset, record_length, "full UNWIND_INFO record")
        require(len(record_bytes) == metadata.get("record_size_bytes"), f"{metadata.get('symbol')}: record size mismatch")
        require(record_bytes.hex() == metadata.get("unwind_info_hex"), f"{metadata.get('symbol')}: record hex differs from manifest")
        require(sha256(record_bytes) == metadata.get("unwind_info_sha256"), f"{metadata.get('symbol')}: record digest mismatch")
        require(
            record_bytes == checked_slice(sidecar, cursor, record_length, "sidecar record"),
            f"{metadata.get('symbol')}: PE record bytes differ from sidecar",
        )
        records.append(
            UnwindRecord(
                runtime,
                file_offset,
                record_length,
                version,
                flags,
                count_of_codes,
                handler_offset if flags else None,
                handler_rva,
                handler_data_offset,
                handler_data,
                scopes,
            )
        )
        cursor += record_length
    require(cursor == len(sidecar), "unwind records do not consume the full sidecar")
    require(cursor == image.xdata.virtual_size, "unwind records do not consume the full .xdata virtual extent")
    return records


def verify_link_map(
    image: PEImage,
    pe_bytes: bytes,
    sidecar: bytes,
    manifest: dict[str, Any],
    link_map: dict[str, Any],
    ledger_bytes: bytes,
    handler_map_bytes: bytes,
    scope_map_bytes: bytes,
    records: list[UnwindRecord],
) -> None:
    require(link_map.get("schema_version") == 3, "PE link-map: expected schema version 3")
    require(link_map.get("machine") == "AMD64", "PE link-map: machine mismatch")
    require(link_map.get("handler_data_profile") == "SHAR_EH_DATA_V1", "PE link-map: wrong HandlerData profile")
    require(link_map.get("native_dispatch_enabled") is False, "PE link-map: native dispatch must remain disabled")
    require(link_map.get("pe_sha256") == sha256(pe_bytes), "PE link-map: final PE SHA-256 mismatch")
    require(link_map.get("source_commit") == manifest.get("source_commit"), "PE link-map: source commit differs from manifest")
    require(manifest.get("scope_map_sha256") == sha256(scope_map_bytes), "manifest: scope-map source SHA-256 mismatch")
    require(manifest.get("scope_map_size_bytes") == len(scope_map_bytes), "manifest: scope-map source size mismatch")
    require(manifest.get("handler_map_sha256") == sha256(handler_map_bytes), "manifest: handler-map source SHA-256 mismatch")
    require(manifest.get("source_ledger_sha256") == sha256(ledger_bytes), "manifest: ownership-ledger SHA-256 mismatch")
    require(link_map.get("scope_map_sha256") == sha256(scope_map_bytes), "PE link-map: scope-map digest mismatch")
    require(link_map.get("scope_map_size_bytes") == len(scope_map_bytes), "PE link-map: scope-map size mismatch")

    text_bytes = image.rva_to_offset(image.text.virtual_address, image.text.virtual_size, image.text)
    actual_text = checked_slice(image.data, text_bytes, image.text.virtual_size, ".text")
    pdata_offset = image.rva_to_offset(image.exception_rva, image.exception_size, image.pdata)
    pdata_bytes = checked_slice(image.data, pdata_offset, image.exception_size, ".pdata runtime-function table")
    xdata_bytes = checked_slice(image.data, image.xdata.raw_pointer, image.xdata.virtual_size, ".xdata")
    require(manifest.get("text_rva") == image.text.virtual_address, "manifest: .text RVA mismatch")
    require(manifest.get("text_size_bytes") == image.text.virtual_size, "manifest: .text virtual size mismatch")
    require(manifest.get("text_sha256") == sha256(actual_text), "manifest: .text SHA-256 mismatch")
    require(link_map.get("runtime_function_table_sha256") == sha256(pdata_bytes), "PE link-map: .pdata runtime-function digest mismatch")
    require(link_map.get("unwind_payload_sha256") == sha256(xdata_bytes), "PE link-map: .xdata payload digest mismatch")
    require(manifest.get("binary_sha256") == sha256(sidecar), "manifest: sidecar SHA-256 mismatch")
    require(manifest.get("binary_size_bytes") == len(sidecar), "manifest: sidecar byte size mismatch")

    def section_tuple(section: Section) -> dict[str, int]:
        return {
            "rva": section.virtual_address,
            "virtual_size": section.virtual_size,
            "raw_pointer": section.raw_pointer,
            "raw_size": section.raw_size,
            "characteristics": section.characteristics,
        }

    require(link_map.get("text_section") == section_tuple(image.text), "PE link-map: .text section metadata mismatch")
    expected_pdata = section_tuple(image.pdata) | {"sha256": sha256(pdata_bytes)}
    expected_xdata = section_tuple(image.xdata) | {"sha256": sha256(xdata_bytes)}
    require(link_map.get("pdata_section") == expected_pdata, "PE link-map: .pdata section metadata mismatch")
    require(link_map.get("xdata_section") == expected_xdata, "PE link-map: .xdata section metadata mismatch")
    require(
        link_map.get("exception_directory")
        == {"rva": image.exception_rva, "size": image.exception_size, "record_count": len(records)},
        "PE link-map: exception-directory metadata mismatch",
    )

    entries = link_map.get("functions")
    require(isinstance(entries, list) and len(entries) == len(records), "PE link-map: function count mismatch")
    for index, (entry, record, meta) in enumerate(zip(entries, records, manifest["records"])):
        require(entry.get("runtime_function_index") == index, f"link-map[{index}]: runtime-function index mismatch")
        require(entry.get("function_id") == meta.get("function_id"), f"link-map[{index}]: function ID mismatch")
        require(entry.get("symbol") == meta.get("symbol"), f"link-map[{index}]: symbol mismatch")
        require(entry.get("begin_rva") == record.runtime.begin, f"link-map[{index}]: BeginAddress mismatch")
        require(entry.get("end_rva") == record.runtime.end, f"link-map[{index}]: EndAddress mismatch")
        require(entry.get("unwind_rva") == record.runtime.unwind, f"link-map[{index}]: UnwindData mismatch")
        require(entry.get("unwind_sidecar_offset") == meta.get("sidecar_offset"), f"link-map[{index}]: sidecar offset mismatch")
        require(entry.get("unwind_size_bytes") == record.length, f"link-map[{index}]: record size mismatch")
        require(entry.get("unwind_sha256") == sha256(sidecar[meta["sidecar_offset"] : meta["sidecar_offset"] + record.length]), f"link-map[{index}]: record digest mismatch")
        require(entry.get("handler_flags") == record.flags, f"link-map[{index}]: EH/UH flags mismatch")
        require(entry.get("handler_symbol") == meta.get("handler_symbol"), f"link-map[{index}]: handler symbol mismatch")
        require(entry.get("handler_rva") == record.handler_rva, f"link-map[{index}]: HandlerRVA mismatch")
        require(entry.get("handler_rva_offset") == record.handler_rva_offset, f"link-map[{index}]: HandlerRVA offset mismatch")
        require(entry.get("handler_data_offset") == meta.get("handler_data_offset"), f"link-map[{index}]: HandlerData offset mismatch")
        require(entry.get("handler_data_size_bytes") == meta.get("handler_data_size_bytes"), f"link-map[{index}]: HandlerData size mismatch")
        require(entry.get("handler_data_sha256") == meta.get("handler_data_sha256"), f"link-map[{index}]: HandlerData digest mismatch")
        require(entry.get("handler_scope_count") == meta.get("handler_scope_count"), f"link-map[{index}]: scope count mismatch")



def verify_native_personality_leaf(image: PEImage, ledger: dict[str, Any], native_manifest: dict[str, Any]) -> dict[str, Any]:
    """Independently bind the one C1 personality leaf to raw PE .text bytes."""
    require(native_manifest.get("schema_version") == 1, "native personality manifest: unsupported schema")
    require(native_manifest.get("profile_id") == "SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1", "native personality manifest: wrong profile")
    require(native_manifest.get("source_commit") == ledger.get("source_commit"), "native personality manifest: source commit differs from ledger")
    require(native_manifest.get("image_kind") == "DynamicLibrary" and ledger.get("image_kind") == "DynamicLibrary", "native personality manifest: image kind must be DynamicLibrary")
    require(native_manifest.get("machine") == "AMD64" and native_manifest.get("pointer_width_bits") == 64, "native personality manifest: machine/pointer width mismatch")
    require(native_manifest.get("calling_convention") == "Windows-x64", "native personality manifest: calling convention mismatch")
    require(native_manifest.get("text_rva") == image.text.virtual_address, "native personality manifest: .text RVA mismatch")
    text_bytes = checked_slice(image.data, image.text.raw_pointer, image.text.virtual_size, "native personality .text bytes")
    require(native_manifest.get("text_size_bytes") == len(text_bytes) == ledger.get("text_size_bytes"), "native personality manifest: .text size mismatch")
    require(native_manifest.get("text_sha256") == sha256(text_bytes) == ledger.get("text_sha256"), "native personality manifest: .text SHA-256 mismatch")
    for flag in ("dispatcher_invocation_enabled", "native_dispatch_enabled", "filters_enabled", "catch_transfer_enabled", "cleanup_execution_enabled", "cpuid_executed", "xgetbv_executed"):
        require(native_manifest.get(flag) is False, f"native personality manifest: {flag} must remain false")
    exports = native_manifest.get("exports")
    require(isinstance(exports, list) and len(exports) >= 1, "native personality manifest: exports must be a nonempty array")
    symbols = [item.get("symbol") for item in exports if isinstance(item, dict)]
    require(len(symbols) == len(exports) and len(set(symbols)) == len(symbols), "native personality manifest: duplicate/malformed export symbols")
    entries = [item for item in exports if item.get("symbol") == "SharnouSehPersonality"]
    require(len(entries) == 1, "native personality manifest: exactly one SharnouSehPersonality record is required")
    ledger_entries = [item for item in ledger.get("leaf_ranges", []) if item.get("symbol") == "SharnouSehPersonality"]
    require(len(ledger_entries) == 1, "ownership ledger: exactly one SharnouSehPersonality leaf is required")
    require(not any(item.get("symbol") == "SharnouSehPersonality" for item in ledger.get("functions", [])), "ownership ledger: personality leaf must not be an ordinary RUNTIME_FUNCTION owner")
    metadata, leaf = entries[0], ledger_entries[0]
    start, end = leaf.get("code_start_offset"), leaf.get("code_end_offset")
    require(isinstance(start, int) and isinstance(end, int) and 0 <= start < end <= len(text_bytes), "ownership ledger: invalid personality leaf range")
    require(leaf.get("kind") == "native_seh_personality_leaf" and metadata.get("kind") == "native_seh_personality_leaf", "native personality manifest/ledger: wrong leaf kind")
    require(metadata.get("code_start_offset") == start and metadata.get("code_end_offset") == end, "native personality manifest: leaf range mismatch")
    observer = native_manifest.get("catch_scope_selection_test_enabled") is True
    if observer:
        require(native_manifest.get("direct_callback_test_profile") == "ENABLED_BY_TEST_ONLY",
                "C3.1 observer personality is not explicitly test-only")
        expected = bytes.fromhex("b801000000ccc3")
    else:
        expected = bytes.fromhex("b801000000c3")
    require(metadata.get("size_bytes") == end - start == len(expected),
            "native personality manifest: personality leaf size differs from its explicitly admitted profile")
    actual = checked_slice(text_bytes, start, end - start, "native personality leaf code")
    require(actual == expected, "raw PE .text: personality leaf bytes differ from the manifest-selected fixed implementation")
    require(metadata.get("bytes_hex") == expected.hex(), "native personality manifest: bytes_hex mismatch")
    require(metadata.get("sha256") == sha256(expected) == sha256(actual), "native personality manifest: leaf SHA-256 mismatch")
    expected_rva = image.text.virtual_address + start
    require(metadata.get("rva") == expected_rva, "native personality manifest: leaf RVA mismatch")
    properties = leaf.get("required_properties")
    require(isinstance(properties, list), "ownership ledger: native personality leaf properties are missing")
    for prop in ("no_call", "no_stack_adjustment", "no_nonvolatile_clobber", "win64_native_leaf"):
        require(prop in properties, f"ownership ledger: personality leaf lacks {prop}")
    for runtime in image.functions():
        require(runtime.end <= expected_rva or runtime.begin >= expected_rva + len(expected),
                "PE .pdata: personality leaf unexpectedly intersects a RUNTIME_FUNCTION entry")
    raw_offset = image.rva_to_offset(expected_rva, len(expected), image.text)
    require(checked_slice(image.data, raw_offset, len(expected), "raw PE personality leaf") == expected,
            "raw PE personality leaf bytes mismatch")
    return leaf | {"rva": expected_rva, "size_bytes": len(expected), "sha256": sha256(expected)}


def run_native_personality_mutation_tests(
    image: PEImage,
    ledger: dict[str, Any],
    native_manifest: dict[str, Any],
    records: list[UnwindRecord],
    unwind_manifest: dict[str, Any],
    handler_map: dict[str, Any],
    scope_map: dict[str, Any],
) -> int:
    import copy
    tests: list[tuple[str, Any]] = []
    mutations = [
        ("wrong source commit", lambda m: m.__setitem__("source_commit", "0" * 40)),
        ("wrong image kind", lambda m: m.__setitem__("image_kind", "Executable")),
        ("wrong machine", lambda m: m.__setitem__("machine", "I386")),
        ("wrong pointer width", lambda m: m.__setitem__("pointer_width_bits", 32)),
        ("wrong calling convention", lambda m: m.__setitem__("calling_convention", "cdecl")),
        ("wrong .text RVA", lambda m: m.__setitem__("text_rva", m["text_rva"] + 1)),
        ("wrong .text size", lambda m: m.__setitem__("text_size_bytes", m["text_size_bytes"] - 1)),
        ("wrong .text SHA", lambda m: m.__setitem__("text_sha256", "0" * 64)),
        ("dispatcher flag enabled", lambda m: m.__setitem__("dispatcher_invocation_enabled", True)),
        ("native dispatch flag enabled", lambda m: m.__setitem__("native_dispatch_enabled", True)),
    ]
    for name, mutate in mutations:
        candidate = copy.deepcopy(native_manifest)
        mutate(candidate)
        tests.append((name, lambda candidate=candidate: verify_native_personality_leaf(image, ledger, candidate)))
    leaf_mutations = [
        ("wrong leaf kind", lambda e: e.__setitem__("kind", "native_seh_abi_probe_leaf")),
        ("altered leaf bytes", lambda e: e.__setitem__("bytes_hex", "909090909090")),
        ("wrong leaf digest", lambda e: e.__setitem__("sha256", "0" * 64)),
        ("wrong leaf offset", lambda e: e.__setitem__("code_start_offset", e["code_start_offset"] + 1)),
        ("wrong leaf RVA", lambda e: e.__setitem__("rva", e["rva"] + 1)),
        ("wrong leaf size", lambda e: e.__setitem__("size_bytes", e["size_bytes"] + 1)),
    ]
    for name, mutate in leaf_mutations:
        candidate = copy.deepcopy(native_manifest)
        entry = next(item for item in candidate["exports"] if item.get("symbol") == "SharnouSehPersonality")
        mutate(entry)
        tests.append((name, lambda candidate=candidate: verify_native_personality_leaf(image, ledger, candidate)))
    candidate = copy.deepcopy(native_manifest)
    candidate["exports"] = [e for e in candidate["exports"] if e.get("symbol") != "SharnouSehPersonality"]
    tests.append(("missing personality entry", lambda candidate=candidate: verify_native_personality_leaf(image, ledger, candidate)))
    candidate = copy.deepcopy(native_manifest)
    candidate["exports"].append(copy.deepcopy(next(e for e in candidate["exports"] if e.get("symbol") == "SharnouSehPersonality")))
    tests.append(("duplicate personality entry", lambda candidate=candidate: verify_native_personality_leaf(image, ledger, candidate)))
    for name, target_symbol, pass_native_manifest in (
        ("ABI probe cannot be used as HandlerRVA", "SharnouSehAbiProbe", native_manifest),
        ("stack probe cannot be used as HandlerRVA", "SharnouSehStackProbe", native_manifest),
        ("personality leaf is rejected without its manifest", "SharnouSehPersonality", None),
    ):
        bad_map = copy.deepcopy(handler_map)
        bad_map["handlers"][0]["handler_symbol"] = target_symbol
        def verify_bad_mapping(bad_map=bad_map, pass_native_manifest=pass_native_manifest) -> None:
            verify_scope_sources(records, unwind_manifest, ledger, bad_map, scope_map, image, pass_native_manifest)
        tests.append((name, verify_bad_mapping))
    damaged = bytearray(image.data)
    leaf = verify_native_personality_leaf(image, ledger, native_manifest)
    damaged[image.rva_to_offset(leaf["rva"], 1, image.text)] ^= 1
    changed_image = PEImage(bytes(damaged))
    tests.append(("altered raw PE .text byte", lambda changed_image=changed_image: verify_native_personality_leaf(changed_image, ledger, native_manifest)))
    passed = 0
    for name, action in tests:
        rejected = False
        try:
            action()
        except (VerifyError, struct.error, KeyError, TypeError, ValueError):
            rejected = True
        require(rejected, f"native personality mutation was not rejected: {name}")
        passed += 1
    return passed


def verify_c2a_fixture(repo: Path) -> tuple[dict[str, Any], int]:
    build = repo / "Build" / "NC3B" / "SEH4C2A"
    pe_path = build / "PersonalityHandlerOwner.dll"
    native_path = Path(str(pe_path) + ".native-seh-personality.json")
    manifest_path = Path(str(pe_path) + ".unwindinfo.json")
    sidecar_path = Path(str(pe_path) + ".unwindinfo.bin")
    link_path = Path(str(pe_path) + ".unwind-linkmap.json")
    ledger_path = Path(str(pe_path) + ".nc3b3a.json")
    handler_path, scope_path = build / "handler-map.json", build / "scope-map.json"
    pe_bytes, sidecar = pe_path.read_bytes(), sidecar_path.read_bytes()
    native, manifest = read_json(native_path), read_json(manifest_path)
    link_map, ledger = read_json(link_path), read_json(ledger_path)
    handler_map, scope_map = read_json(handler_path), read_json(scope_path)
    image = PEImage(pe_bytes)
    records = independent_unwind_records(image, image.functions(), manifest, sidecar)
    leaf = verify_native_personality_leaf(image, ledger, native)
    verify_scope_sources(records, manifest, ledger, handler_map, scope_map, image, native)
    verify_link_map(image, pe_bytes, sidecar, manifest, link_map, ledger_path.read_bytes(), handler_path.read_bytes(), scope_path.read_bytes(), records)
    handled = [r for r in records if r.flags & 1]
    require(len(handled) == 1, "C2A fixture: exactly one EHANDLER owner is required")
    require(handled[0].handler_rva == leaf["rva"], "C2A fixture: HandlerRVA differs from native personality leaf RVA")
    require(handled[0].handler_data is not None and len(handled[0].handler_data) == 32 and len(handled[0].scopes) == 0, "C2A fixture: HandlerData must be exactly 32 bytes with zero scopes")
    require(handled[0].handler_data[:4] == struct.pack("<I", 0x48454853), "C2A fixture: HandlerData magic mismatch")
    require(link_map.get("pe_sha256") == sha256(pe_bytes), "C2A fixture: link map PE digest mismatch")
    rejected = run_native_personality_mutation_tests(image, ledger, native, records, manifest, handler_map, scope_map)
    return ({
        "result": "PASS_C2A_INDEPENDENT_PERSONALITY_LEAF_VERIFIER",
        "source_commit": manifest.get("source_commit"),
        "workflow_commit": manifest.get("source_commit"),
        "personality_rva": leaf["rva"],
        "personality_sha256": leaf["sha256"],
        "handler_data_size_bytes": len(handled[0].handler_data),
        "scope_count": len(handled[0].scopes),
        "mutation_rejections": rejected,
        "pe_sha256": sha256(pe_bytes),
    }, rejected)


def verify_scope_sources(
    records: list[UnwindRecord],
    manifest: dict[str, Any],
    ledger: dict[str, Any],
    handler_map: dict[str, Any],
    scope_map: dict[str, Any],
    image: PEImage,
    native_personality_manifest: dict[str, Any] | None = None,
) -> None:
    owned: dict[str, dict[str, Any]] = {}
    for item in list(ledger.get("functions", [])) + list(ledger.get("leaf_ranges", [])):
        symbol = item.get("symbol")
        require(isinstance(symbol, str) and symbol not in owned, f"ledger contains empty/duplicate symbol {symbol!r}")
        owned[symbol] = item
    handler_entries = {entry["function_symbol"]: entry for entry in handler_map["handlers"]}
    scope_entries = {entry["function_symbol"]: entry for entry in scope_map["functions"]}
    require(set(handler_entries) == set(scope_entries), "scope-map and handler-map function-owner sets differ")
    require(len(handler_entries) == sum(1 for record in records if record.flags), "handler function count mismatch")
    for record, manifest_record in zip(records, manifest["records"]):
        symbol = manifest_record["symbol"]
        if record.flags == 0:
            require(symbol not in handler_entries, f"{symbol}: Flags-0 function unexpectedly appears in handler map")
            continue
        require(symbol in handler_entries and symbol in scope_entries, f"{symbol}: missing handler/scope-map owner")
        mapping = handler_entries[symbol]
        expected_flags = {"EHANDLER": 1, "UHANDLER": 2, "BOTH": 3}.get(mapping["handler_kind"])
        require(record.flags == expected_flags, f"{symbol}: raw flags differ from handler map")
        ordinary_symbols = {item.get("symbol") for item in ledger.get("functions", [])}
        if mapping["handler_symbol"] in ordinary_symbols:
            target = owned[mapping["handler_symbol"]]
        else:
            require(mapping["handler_symbol"] == "SharnouSehPersonality", f"{symbol}: arbitrary leaf is not an approved EHANDLER target")
            require(native_personality_manifest is not None, f"{symbol}: native personality manifest is required for a leaf HandlerRVA")
            target = verify_native_personality_leaf(image, ledger, native_personality_manifest)
        expected_handler = image.text.virtual_address + int(target["code_start_offset"])
        require(record.handler_rva == expected_handler, f"{symbol}: HandlerRVA differs from the owned handler entry")
        authored_scopes = scope_entries[symbol]["scopes"]
        require(len(authored_scopes) == len(record.scopes), f"{symbol}: scope-map count differs from raw payload")
        owner_begin = record.runtime.begin
        for index, (scope, authored) in enumerate(zip(record.scopes, authored_scopes)):
            expected_begin = owner_begin + int(authored["protected_begin_offset"])
            expected_end = owner_begin + int(authored["protected_end_offset"])
            require(scope.protected_begin == expected_begin, f"{symbol} scope {index}: ProtectedBeginRva source mismatch")
            require(scope.protected_end == expected_end, f"{symbol} scope {index}: ProtectedEndRva source mismatch")
            handler_symbol = authored["handler_symbol"]
            require(handler_symbol in owned, f"{symbol} scope {index}: handler is not owned")
            scope_handler = owned[handler_symbol]
            require(
                scope.handler_begin == image.text.virtual_address + int(scope_handler["code_start_offset"])
                and scope.handler_end == image.text.virtual_address + int(scope_handler["code_end_offset"]),
                f"{symbol} scope {index}: handler range does not match its owned code symbol",
            )
            filter_symbol = authored.get("filter_symbol")
            expected_filter = 0
            if filter_symbol:
                require(filter_symbol in owned, f"{symbol} scope {index}: filter is not owned")
                expected_filter = image.text.virtual_address + int(owned[filter_symbol]["code_start_offset"])
            require(scope.filter_rva == expected_filter, f"{symbol} scope {index}: FilterRva source mismatch")
            expected_parent = int(authored["parent_scope_index"])
            expected_kind = {"CATCH": 1, "CLEANUP": 2}[authored["kind"]]
            require(scope.parent == expected_parent, f"{symbol} scope {index}: ParentScopeIndex source mismatch")
            require(scope.kind == expected_kind, f"{symbol} scope {index}: Kind source mismatch")
            require(scope.flags == int(authored["flags"]), f"{symbol} scope {index}: Flags source mismatch")
            require(scope.depth == int(authored["lexical_depth"]), f"{symbol} scope {index}: LexicalDepth source mismatch")
            require(scope.order == int(authored["order"]), f"{symbol} scope {index}: Order source mismatch")


def run_mutation_tests(
    pe_bytes: bytes,
    sidecar: bytes,
    manifest: dict[str, Any],
    ledger: dict[str, Any],
    handler_map: dict[str, Any],
    scope_map: dict[str, Any],
    image: PEImage,
    good_records: list[UnwindRecord],
) -> int:
    tests: list[tuple[str, Any]] = []
    first = next(record for record in good_records if record.handler_data is not None)
    data_abs = first.file_offset + int(first.handler_data_offset or 0)
    data_size = len(first.handler_data or b"")

    def mutated_parser(name: str, relative: int, patch: bytes) -> None:
        copy = bytearray(first.handler_data or b"")
        copy[relative : relative + len(patch)] = patch
        tests.append(
            (
                name,
                lambda payload=bytes(copy), rec=first: parse_scope_data(
                    payload,
                    function_begin=rec.runtime.begin,
                    function_end=rec.runtime.end,
                    text=image.text,
                ),
            )
        )

    mutated_parser("bad HandlerData magic", 0, b"BAD!")
    mutated_parser("bad HandlerData version", 4, struct.pack("<H", 2))
    mutated_parser("bad HeaderSize", 6, struct.pack("<H", 31))
    mutated_parser("bad TotalSize", 8, struct.pack("<I", data_size - 1))
    mutated_parser("bad ScopeCount", 12, struct.pack("<I", 4097))
    mutated_parser("bad ScopeEntrySize", 16, struct.pack("<H", 16))
    mutated_parser("nonzero header Flags", 18, struct.pack("<H", 1))
    mutated_parser("wrong owner FunctionBeginRva", 20, struct.pack("<I", first.runtime.begin + 1))
    mutated_parser("nonzero Reserved", 28, struct.pack("<I", 1))
    mutated_parser("protected Begin before owner", 32, struct.pack("<I", first.runtime.begin - 1))
    mutated_parser("empty Handler range", 44, struct.pack("<I", first.scopes[0].handler_begin))
    mutated_parser("unknown scope Kind", 56, struct.pack("<H", 99))
    mutated_parser("nonzero scope Flags", 58, struct.pack("<H", 1))
    mutated_parser("root depth mismatch", 60, struct.pack("<H", 1))
    mutated_parser("invalid child parent index", 84, struct.pack("<I", 1))
    cleanup_index = next(i for i, item in enumerate(first.scopes) if item.kind == 2)
    mutated_parser(
        "cleanup FilterRva nonzero",
        32 + cleanup_index * 32 + 16,
        struct.pack("<I", first.scopes[cleanup_index].handler_begin),
    )
    if len(first.scopes) > 1:
        child_offset = 32 + 32
        def parent_not_strictly_containing() -> None:
            payload = bytearray(first.handler_data or b"")
            struct.pack_into("<I", payload, child_offset, first.scopes[0].protected_begin)
            struct.pack_into("<I", payload, child_offset + 4, first.scopes[0].protected_end)
            parse_scope_data(bytes(payload), function_begin=first.runtime.begin, function_end=first.runtime.end, text=image.text)
        tests.append(("parent must strictly contain child", parent_not_strictly_containing))
        mutated_parser("child lexical depth mismatch", child_offset + 28, struct.pack("<H", first.scopes[0].depth + 2))
        def duplicate_sibling_order() -> None:
            payload = bytearray(first.handler_data or b"")
            struct.pack_into("<I", payload, child_offset + 20, 0xFFFFFFFF)
            struct.pack_into("<H", payload, child_offset + 28, 0)
            struct.pack_into("<H", payload, child_offset + 30, first.scopes[0].order)
            parse_scope_data(bytes(payload), function_begin=first.runtime.begin, function_end=first.runtime.end, text=image.text)
        tests.append(("duplicate sibling Order", duplicate_sibling_order))
    mutated_parser("FilterRva outside .text", 32 + 16, struct.pack("<I", 0x7FFFFFF0))

    passed = 0
    for name, action in tests:
        rejected = False
        try:
            action()
        except VerifyError:
            rejected = True
        require(rejected, f"mutation was not rejected: {name}")
        passed += 1

    # Exercise complete-image checks separately: one HandlerRVA moved outside .text,
    # and one RUNTIME_FUNCTION owner end corrupted in the PE's actual .pdata bytes.
    for name, relative_offset, replacement in (
        ("PE HandlerRVA outside .text", int(first.handler_rva_offset or 0), struct.pack("<I", 0x7FFFFFF0)),
        ("PE .pdata EndAddress outside .text", 4, struct.pack("<I", image.text.virtual_end + 4)),
    ):
        copy = bytearray(pe_bytes)
        absolute = first.file_offset + relative_offset if name.startswith("PE Handler") else image.rva_to_offset(image.exception_rva, image.exception_size, image.pdata) + 4
        copy[absolute : absolute + 4] = replacement
        rejected = False
        try:
            mutated_image = PEImage(bytes(copy))
            mutated_functions = mutated_image.functions()
            independent_unwind_records(mutated_image, mutated_functions, manifest, sidecar)
        except (VerifyError, struct.error):
            rejected = True
        require(rejected, f"complete PE mutation was not rejected: {name}")
        passed += 1
    return passed


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    build = repo / "Build" / "NC3B" / "SEH4B2"
    report_dir = repo / "Build" / "NC3B" / "SEH4B3"
    report_dir.mkdir(parents=True, exist_ok=True)
    expected_head = os.environ.get("SHARNOU_EXACT_HEAD_SHA")
    import subprocess

    source_head = subprocess.check_output(
        ["git", "-C", str(repo), "rev-parse", "HEAD"], text=True
    ).strip()
    if expected_head and source_head != expected_head:
        raise SystemExit("NC.3B.4B.3 checkout does not match expected exact head")

    pe_path = build / "SEHHandlerDataProbe.dll"
    manifest_path = build / "SEHHandlerDataProbe.dll.unwindinfo.json"
    sidecar_path = build / "SEHHandlerDataProbe.dll.unwindinfo.bin"
    link_path = build / "SEHHandlerDataProbe.dll.unwind-linkmap.json"
    ledger_path = build / "SEHHandlerDataProbe.dll.nc3b3a.json"
    handler_path = build / "handler-map.json"
    scope_path = build / "scope-map.json"

    pe_bytes = pe_path.read_bytes()
    sidecar = sidecar_path.read_bytes()
    manifest = read_json(manifest_path)
    link_map = read_json(link_path)
    ledger = read_json(ledger_path)
    handler_map = read_json(handler_path)
    scope_map = read_json(scope_path)

    image = PEImage(pe_bytes)
    runtime_functions = image.functions()
    records = independent_unwind_records(image, runtime_functions, manifest, sidecar)
    verify_scope_sources(records, manifest, ledger, handler_map, scope_map, image)
    verify_link_map(
        image, pe_bytes, sidecar, manifest, link_map,
        ledger_path.read_bytes(), handler_path.read_bytes(), scope_path.read_bytes(), records
    )
    mutation_count = run_mutation_tests(
        pe_bytes,
        sidecar,
        manifest,
        ledger,
        handler_map,
        scope_map,
        image,
        records,
    )
    c2a_result = None
    c2a_mutation_count = 0
    if (repo / "Build" / "NC3B" / "SEH4C2A").is_dir():
        c2a_result, c2a_mutation_count = verify_c2a_fixture(repo)

    assertions = [
        {"name": "PE32+ AMD64 headers, sections and exception directory independently parsed", "result": "PASS"},
        {"name": "RUNTIME_FUNCTION order/ranges and .pdata ownership independently verified", "result": "PASS"},
        {"name": "Version-1 UNWIND_INFO headers and EH/UH flag matrix independently decoded", "result": "PASS"},
        {"name": "HandlerRVA resolves to exact same-image owned executable symbols", "result": "PASS"},
        {"name": "SHAR_EH_DATA_V1 fixed header and 32-byte records independently decoded", "result": "PASS"},
        {"name": "scope graph/range/order/filter invariants independently verified", "result": "PASS"},
        {"name": "scope-map symbols and authored offsets independently cross-checked", "result": "PASS"},
        {"name": "PE .xdata bytes exactly match sidecar records and consume section extent", "result": "PASS"},
        {"name": "manifest/link-map digests, sizes, RVAs and offsets independently cross-checked", "result": "PASS"},
        {"name": "all adversarial byte mutations were rejected", "result": "PASS", "detail": f"{mutation_count} mutations"},
        {"name": "native exception dispatch remains disabled", "result": "PASS"},
    ]
    if c2a_result is not None:
        assertions.extend([
            {"name": "C2A native personality leaf is independently bound to raw PE .text", "result": "PASS"},
            {"name": "C2A HandlerRVA is approved, absent from .pdata, and uses zero-scope 32-byte HandlerData", "result": "PASS"},
            {"name": "C2A malformed native leaf manifest and PE mutations were rejected", "result": "PASS", "detail": str(c2a_mutation_count) + " mutations"},
        ])
    report = {
        "schema_version": 1,
        "milestone": "NC.3B.4B.3",
        "source_commit": source_head,
        "workflow_commit": source_head,
        "platform": os.environ.get("RUNNER_OS", ""),
        "architecture": os.environ.get("PROCESSOR_ARCHITECTURE", ""),
        "passed": len(assertions) + mutation_count + c2a_mutation_count - 1,
        "failed": 0,
        "total": len(assertions) + mutation_count + c2a_mutation_count - 1,
        "assertions": assertions,
        "runtime_function_count": len(runtime_functions),
        "handler_data_record_count": sum(1 for record in records if record.handler_data is not None),
        "scope_count": sum(len(record.scopes) for record in records),
        "mutation_rejections": mutation_count,
        "c2a_personality_leaf_verified": c2a_result is not None,
        "c2a_mutation_rejections": c2a_mutation_count,
        "c2a_personality_leaf_evidence": c2a_result,
        "independent_implementation": "Python standard-library raw PE parser; no B2 serializer/parser imports",
        "native_dispatch_enabled": False,
        "cpuid_executed": False,
        "xgetbv_executed": False,
        "result": "PASS_INDEPENDENT_SHAR_EH_VERIFIER",
    }
    (report_dir / "nc3b4b3-independent-verifier-evidence.json").write_text(
        json.dumps(report, indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps(report, indent=2))
    print("NC.3B.4B.3 independent SEH-data verifier: PASS")


if __name__ == "__main__":
    try:
        main()
    except (VerifyError, OSError, KeyError, TypeError, ValueError, struct.error) as exc:
        print(f"NC.3B.4B.3 independent SEH-data verifier: FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
