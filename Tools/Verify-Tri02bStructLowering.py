#!/usr/bin/env python3
"""Independent TRI-0.2B raw PE/.text and runtime NativeStruct byte verifier.

This verifier does not accept compiler-reported field offsets as an oracle.
It recomputes field paths and expected bytes from the closed Win64 layout
manifest plus the checked-in execution fixture, then uses the compiler ledger
only to locate candidate machine instructions which it independently decodes.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Any


class VerifyError(Exception):
    pass


def need(condition: bool, message: str) -> None:
    if not condition:
        raise VerifyError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_u16(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 2, "truncated PE u16")
    return struct.unpack_from("<H", data, offset)[0]


def read_u32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated PE u32")
    return struct.unpack_from("<I", data, offset)[0]


def parse_pe(data: bytes) -> dict[str, Any]:
    need(len(data) >= 0x40 and data[:2] == b"MZ", "invalid DOS header")
    pe = read_u32(data, 0x3C)
    need(pe + 24 <= len(data) and data[pe:pe + 4] == b"PE\0\0",
         "invalid PE signature")
    machine = read_u16(data, pe + 4)
    section_count = read_u16(data, pe + 6)
    optional_size = read_u16(data, pe + 20)
    optional = pe + 24
    need(machine == 0x8664, "image machine is not AMD64")
    need(optional + optional_size <= len(data) and read_u16(data, optional) == 0x20B,
         "image optional header is not a complete PE32+ header")
    directory_count = read_u32(data, optional + 108)
    need(directory_count >= 4 and optional_size >= 112 + 4 * 8,
         "PE exception data directory is unavailable")
    exception_rva, exception_size = struct.unpack_from(
        "<II", data, optional + 112 + 3 * 8
    )
    section_table = optional + optional_size
    need(section_table + section_count * 40 <= len(data),
         "truncated PE section table")

    sections: dict[str, dict[str, int | str]] = {}
    raw_ranges: list[tuple[int, int, str]] = []
    for index in range(section_count):
        header = section_table + index * 40
        name = data[header:header + 8].split(b"\0", 1)[0].decode("ascii", "strict")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
            "<IIII", data, header + 8
        )
        need(name not in sections, "duplicate PE section name: " + name)
        need(raw_pointer + raw_size <= len(data), "section raw data exceeds image")
        if raw_size:
            raw_ranges.append((raw_pointer, raw_pointer + raw_size, name))
        sections[name] = {
            "va": virtual_address, "vs": virtual_size,
            "rs": raw_size, "rp": raw_pointer,
        }

    raw_ranges.sort()
    for left, right in zip(raw_ranges, raw_ranges[1:]):
        need(left[1] <= right[0], "overlapping PE section raw ranges")

    need(".text" in sections and ".pdata" in sections and ".xdata" in sections,
         "PE must contain .text, .pdata and .xdata sections")
    need(exception_rva > 0 and exception_size >= 12 and exception_size % 12 == 0,
         "PE exception directory is empty or malformed")

    def map_rva(rva: int, size: int = 1) -> tuple[int, str]:
        need(size > 0 and 0 <= rva <= 0xFFFFFFFF and rva + size <= 0x100000000,
             "invalid RVA range")
        matches = []
        for name, section in sections.items():
            va, vs, rs, rp = (int(section[k]) for k in ("va", "vs", "rs", "rp"))
            if va <= rva and rva + size <= va + vs and rva + size <= va + rs:
                matches.append((rp + rva - va, name))
        need(len(matches) == 1, "RVA does not map uniquely to raw section data")
        return matches[0]

    pdata_offset, pdata_name = map_rva(exception_rva, exception_size)
    need(pdata_name == ".pdata", "exception directory does not map to .pdata")
    pdata = data[pdata_offset:pdata_offset + exception_size]
    xdata = sections[".xdata"]
    xdata_va, xdata_vs, xdata_rs, xdata_rp = (
        int(xdata[k]) for k in ("va", "vs", "rs", "rp")
    )
    need(xdata_rs > 0 and xdata_rp + xdata_rs <= len(data),
         ".xdata is not raw-backed")

    runtime_functions = []
    previous_end = 0
    for i in range(0, len(pdata), 12):
        begin_rva, end_rva, unwind_rva = struct.unpack_from("<III", pdata, i)
        need(begin_rva < end_rva, "invalid RUNTIME_FUNCTION range")
        need(begin_rva >= previous_end, "RUNTIME_FUNCTION records overlap or are unsorted")
        previous_end = end_rva
        _, begin_section = map_rva(begin_rva, 1)
        need(begin_section == ".text", "RUNTIME_FUNCTION begin is outside .text")
        _, end_section = map_rva(end_rva - 1, 1)
        need(end_section == ".text", "RUNTIME_FUNCTION end is outside .text")
        need(xdata_va <= unwind_rva < xdata_va + xdata_vs
             and xdata_va <= unwind_rva < xdata_va + xdata_rs,
             "RUNTIME_FUNCTION UnwindInfoAddress is outside raw-backed .xdata")
        runtime_functions.append({
            "begin_rva": begin_rva, "end_rva": end_rva,
            "unwind_rva": unwind_rva,
        })

    text_section = sections[".text"]
    text_raw = data[int(text_section["rp"]):
                    int(text_section["rp"]) + int(text_section["rs"])]
    need(int(text_section["va"]) == 0x1000,
         "TRI-0.2B .text RVA differs from the compiler's fixed code base")
    return {
        "sections": sections,
        "text": text_raw,
        "text_virtual_size": int(text_section["vs"]),
        "text_rva": int(text_section["va"]),
        "pdata_sha256": sha256(pdata),
        "xdata_sha256": sha256(data[xdata_rp:xdata_rp + xdata_rs]),
        "exception_directory": {
            "rva": exception_rva, "size": exception_size,
            "runtime_function_count": len(runtime_functions),
        },
        "runtime_functions": runtime_functions,
    }


def align_up(value: int, alignment: int) -> int:
    need(alignment > 0 and alignment & (alignment - 1) == 0,
         "alignment is not a positive power of two")
    return (value + alignment - 1) & ~(alignment - 1)


def resolve_field(layouts: dict[str, dict], root_type: str,
                  field_path: str) -> dict[str, Any]:
    """Resolve nested and anonymous-union paths without compiler metadata."""
    need(root_type in layouts, "fixture names an unregistered root structure")
    parts = field_path.split(".")
    need(parts and all(parts), "empty field path component")
    current_type = root_type
    offset = 0
    selections: list[dict[str, str]] = []
    for part_index, part in enumerate(parts):
        need(current_type in layouts, "path descends through an unknown nested layout")
        fields = layouts[current_type]["fields"]
        direct = [f for f in fields if f["name"] == part]
        if len(direct) == 1:
            field = direct[0]
            offset += int(field["offsetBytes"])
            if field["kind"] == "nested":
                need(part_index < len(parts) - 1,
                     "nested structure path terminates before a scalar field")
                current_type = str(field["type"])
                continue
            need(field["kind"] == "scalar" and part_index == len(parts) - 1,
                 "field path terminates at a non-scalar or continues through a scalar")
            return {
                "offset": offset, "width": int(field["sizeBytes"]),
                "alignment": int(field["alignmentBytes"]),
                "type": str(field["type"]),
                "union_selections": selections,
            }

        union_hits = []
        for union_field in fields:
            if union_field["kind"] != "union":
                continue
            for arm in union_field["arms"]:
                if arm["name"] == part:
                    union_hits.append((union_field, arm))
        need(len(union_hits) == 1,
             "unknown or ambiguous field/union arm: %s.%s" % (current_type, part))
        union_field, arm = union_hits[0]
        offset += int(union_field["offsetBytes"])
        selections.append({
            "union_path": current_type + "." + str(union_field["name"]),
            "arm": str(arm["name"]),
        })
        arm_type = str(arm["type"])
        if arm_type in layouts:
            need(part_index < len(parts) - 1,
                 "aggregate union arm path must continue to a scalar member")
            current_type = arm_type
            continue
        need(part_index == len(parts) - 1,
             "scalar union arm cannot contain child fields")
        return {
            "offset": offset, "width": int(arm["sizeBytes"]),
            "alignment": int(arm["alignmentBytes"]),
            "type": arm_type,
            "union_selections": selections,
        }

    raise VerifyError("field path did not resolve to a scalar: " + field_path)


def encode_fixture_object(layouts: dict[str, dict], scalar_types: dict[str, dict], item: dict) -> tuple[bytes, list[dict]]:
    type_name = str(item["type"])
    need(type_name in layouts, "fixture contains an unregistered NativeStruct type")
    size = int(layouts[type_name]["sizeBytes"])
    alignment = int(layouts[type_name]["alignmentBytes"])
    need(size > 0 and alignment in (4, 8), "invalid closed NativeStruct extent/alignment")
    image = bytearray(size)
    resolved_fields = []
    union_state: dict[str, str] = {}
    field_values = item.get("fields")
    need(isinstance(field_values, dict) and field_values,
         "fixture object must contain an explicit field-value map")
    for path, value in field_values.items():
        need(isinstance(value, dict) and set(value) == {"kind", "value"},
             "fixture field values require exact kind/value keys")
        resolved = resolve_field(layouts, type_name, path)
        for selection in resolved["union_selections"]:
            key = selection["union_path"]
            prior = union_state.get(key)
            need(prior is None or prior == selection["arm"],
                 "fixture selects conflicting union arms for %s" % key)
            union_state[key] = selection["arm"]

        kind = str(value["kind"])
        raw_value = value["value"]
        if kind == "u32":
            need(resolved["width"] == 4 and resolved["type"] != "FLOAT",
                 "u32 fixture value does not target a 32-bit non-FLOAT field")
            number = int(raw_value)
            need(0 <= number <= 0xFFFFFFFF, "u32 fixture value is out of range")
            encoded = struct.pack("<I", number)
        elif kind == "i32":
            scalar = scalar_types.get(str(resolved["type"]))
            need(resolved["width"] == 4 and scalar is not None and scalar.get("signed") is True,
                 "i32 fixture value does not target a registered signed 32-bit field")
            number = int(raw_value)
            need(-(1 << 31) <= number <= (1 << 31) - 1,
                 "i32 fixture value is outside the signed INT32 range")
            encoded = struct.pack("<i", number)
        elif kind == "f32":
            need(resolved["width"] == 4 and resolved["type"] == "FLOAT",
                 "f32 fixture value does not target a FLOAT field")
            encoded = struct.pack("<f", float(raw_value))
        elif kind == "null64":
            need(resolved["width"] == 8 and resolved["type"] in ("NativePointer", "LPCSTR"),
                 "null64 fixture value does not target a registered pointer field")
            need(int(raw_value) == 0, "only an explicit null pointer is admitted in this fixture")
            encoded = struct.pack("<Q", 0)
        else:
            raise VerifyError("unsupported fixture field kind: " + kind)

        start = int(resolved["offset"])
        end = start + len(encoded)
        need(0 <= start < end <= size, "independent field offset escapes structure extent")
        need(start % int(resolved["alignment"]) == 0,
             "independent field offset violates field alignment")
        image[start:end] = encoded
        resolved_fields.append({
            "path": path, "offset": start, "width": len(encoded),
            "alignment": int(resolved["alignment"]),
            "type": resolved["type"], "kind": kind,
            "expected_hex": encoded.hex(),
            "union_selections": resolved["union_selections"],
        })
    return bytes(image), resolved_fields


def decode_store(code: bytes, offset: int, width: int, expected_displacement: int) -> dict:
    need(0 <= offset < len(code), "store instruction offset exceeds .text")
    if width == 4:
        expected_opcode = b"\x89\x85"
        displacement_offset = offset + 2
    elif width == 8:
        expected_opcode = b"\x48\x89\x85"
        displacement_offset = offset + 3
    else:
        raise VerifyError("unsupported NativeStruct store width")
    need(code[offset:offset + len(expected_opcode)] == expected_opcode,
         "raw .text instruction is not the required MOV DWORD/QWORD [RBP+disp32], EAX/RAX")
    need(displacement_offset + 4 <= len(code), "truncated MOV displacement")
    displacement = struct.unpack_from("<i", code, displacement_offset)[0]
    need(displacement == expected_displacement,
         "raw MOV disp32 mismatch: expected %d, observed %d" %
         (expected_displacement, displacement))
    return {"offset": offset, "width": width, "displacement": displacement}


def decode_mov_eax_immediate(code: bytes, store_offset: int, expected_bits: int) -> dict:
    immediate_offset = store_offset - 5
    need(immediate_offset >= 0 and code[immediate_offset] == 0xB8,
         "DWORD field-store is not preceded by MOV EAX,imm32")
    actual = struct.unpack_from("<I", code, immediate_offset + 1)[0]
    need(actual == expected_bits,
         "raw MOV EAX immediate differs from independent manifest/fixture bits")
    return {"offset": immediate_offset, "bits": actual}


def decode_lea(code: bytes, offset: int, expected_displacement: int) -> dict:
    need(0 <= offset and offset + 7 <= len(code), "LEA instruction escapes .text")
    need(code[offset:offset + 3] == b"\x48\x8D\x85",
         "raw .text address instruction is not LEA RAX,[RBP+disp32]")
    displacement = struct.unpack_from("<i", code, offset + 3)[0]
    need(displacement == expected_displacement,
         "raw LEA disp32 mismatch: expected %d, observed %d" %
         (expected_displacement, displacement))
    return {"offset": offset, "displacement": displacement}


def compare_runtime_bytes(observed: bytes, expected: bytes) -> None:
    need(len(observed) == len(expected),
         "runtime dump length mismatch: expected %d bytes, observed %d" %
         (len(expected), len(observed)))
    need(observed == expected, "runtime NativeStruct memory bytes differ from independent layout bytes")


def verify(args: argparse.Namespace) -> dict[str, Any]:
    image_path = Path(args.image)
    ledger_path = Path(args.ledger)
    manifest_path = Path(args.manifest)
    fixture_path = Path(args.fixture)
    runtime_path = Path(args.runtime_bytes)

    image_bytes = image_path.read_bytes()
    pe = parse_pe(image_bytes)
    ledger = json.loads(ledger_path.read_text(encoding="utf-8"))
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    fixture = json.loads(fixture_path.read_text(encoding="utf-8"))
    runtime_bytes = runtime_path.read_bytes()

    need(ledger.get("image_kind") == "Executable", "ledger is not an executable image")
    need(ledger.get("source_commit", "").lower() == args.expected_source_sha.lower(),
         "ownership ledger source commit does not match exact candidate")
    need(fixture.get("schema") == "sharnou.tri-0-2b-struct-lowering-fixture.v1",
         "unexpected fixture schema")
    need(manifest.get("schema") == "sharnou.native.win64-d3d11-struct-layouts.v1",
         "unexpected NativeStruct layout manifest schema")
    need(manifest.get("target", {}).get("architecture") == "AMD64"
         and manifest.get("target", {}).get("format") == "PE32+"
         and manifest.get("target", {}).get("endianness") == "little",
         "layout manifest target is not Win64 AMD64 little-endian PE32+")
    layouts = {str(item["name"]): item for item in manifest["layouts"]}
    scalar_types = {str(item["name"]): item for item in manifest.get("scalarTypes", [])}
    need(len(layouts) == 16, "closed manifest must contain exactly sixteen layouts")

    functions = ledger.get("functions")
    need(isinstance(functions, list) and functions, "ownership ledger has no function records")
    owners = [fn for fn in functions if fn.get("native_struct_local_objects")]
    need(len(owners) == 1, "fixture must place all NativeStruct locals in one entry frame")
    owner = owners[0]
    need(owner.get("function_id") == "entry:__entry",
         "fixture NativeStruct stack objects are not owned by executable entry")
    need(owner.get("native_struct_frame_layout"), "NativeStruct frame layout is absent")
    frame_layout = owner["native_struct_frame_layout"]
    need(frame_layout.get("schema") == "sharnou.compiler.native-struct-frame-layout.v1",
         "unexpected NativeStruct frame layout schema")
    need(frame_layout.get("pointer_only_abi") is True
         and frame_layout.get("by_value_allowed") is False,
         "NativeStruct frame layout violates pointer-only ABI")
    need(owner.get("scratch_plan") is not None, "AST-derived scratch plan is absent")

    objects = fixture.get("objects")
    need(isinstance(objects, list) and len(objects) == 14,
         "fixture must contain fourteen independently dumped struct objects")
    expected_names = [str(item["name"]) for item in objects]
    need(len(set(expected_names)) == len(expected_names), "fixture object names are not unique")
    need({str(item["type"]) for item in objects} == {
        "D3D11_BUFFER_DESC", "D3D11_SUBRESOURCE_DATA", "D3D11_TEXTURE2D_DESC",
        "D3D11_RENDER_TARGET_VIEW_DESC", "D3D11_INPUT_ELEMENT_DESC",
        "D3D11_VIEWPORT", "D3D11_MAPPED_SUBRESOURCE",
    }, "fixture does not cover all seven root structure identities")

    ledger_objects = owner.get("native_struct_local_objects", [])
    frame_objects = frame_layout.get("objects", [])
    need(len(ledger_objects) == len(objects) == len(frame_objects),
         "fixture, ownership ledger and frame layout object counts differ")
    by_symbol = {int(item["source_symbol_id"]): item for item in ledger_objects}
    need(len(by_symbol) == len(ledger_objects), "duplicate NativeStruct symbol IDs")
    for left, right in zip(ledger_objects, frame_objects):
        need(left == right, "frame layout and ownership object rows disagree")

    # Recompute compiler-owned frame packing order from the first frame byte.
    cursor = int(frame_layout["frame_base_offset"])
    ordered_frame_objects = sorted(frame_objects, key=lambda item: int(item["source_symbol_id"]))
    for obj in ordered_frame_objects:
        type_name = str(obj["target_struct"])
        need(type_name in layouts, "frame object target is not in the closed layout manifest")
        size = int(layouts[type_name]["sizeBytes"])
        alignment = int(layouts[type_name]["alignmentBytes"])
        start = align_up(cursor, alignment)
        end = start + size
        need(int(obj["size_bytes"]) == size and int(obj["alignment_bytes"]) == alignment,
             "compiler frame object's extent/alignment differs from manifest")
        need(int(obj["frame_offset"]) == start and int(obj["frame_end_offset"]) == end,
             "compiler frame allocation is not the independently recomputed aligned layout")
        need(int(obj["frame_displacement"]) == start - 0xF0,
             "compiler frame object RBP displacement is inconsistent")
        cursor = end
    need(int(frame_layout["frame_end_offset"]) == cursor,
         "NativeStruct frame end is not the recomputed object extent")
    need(int(frame_layout["allocated_bytes"]) == cursor - int(frame_layout["frame_base_offset"]),
         "NativeStruct frame allocated byte count is inconsistent")
    need(int(frame_layout["object_count"]) == len(objects),
         "NativeStruct frame object count is inconsistent")
    need(cursor <= int(owner["required_local_bytes"])
         and cursor <= int(owner["sub_allocation_bytes"]),
         "NativeStruct frame escapes function local stack reservation")

    expected_object_map = {str(item["name"]): item for item in objects}
    actual_object_map = {str(item["name"]): item for item in ledger_objects}
    need(set(expected_object_map) == set(actual_object_map),
         "expected fixture objects differ from compiler-owned NativeStruct locals")

    expected_runtime = bytearray()
    object_expected_fields: dict[str, list[dict]] = {}
    for item in objects:
        name = str(item["name"])
        type_name = str(item["type"])
        actual = actual_object_map[name]
        need(actual.get("target_struct") == type_name,
             "NativeStruct local type differs from fixture for " + name)
        expected_bytes, fields = encode_fixture_object(layouts, scalar_types, item)
        need(int(actual["size_bytes"]) == len(expected_bytes),
             "NativeStruct local size differs from independent expected layout")
        expected_runtime.extend(expected_bytes)
        object_expected_fields[name] = fields

    required_rtv_arms = {
        "Buffer", "Texture1D", "Texture1DArray", "Texture2D",
        "Texture2DArray", "Texture2DMS", "Texture2DMSArray", "Texture3D",
    }
    covered_rtv_arms: set[str] = set()
    for name, fields in object_expected_fields.items():
        if str(expected_object_map[name]["type"]) != "D3D11_RENDER_TARGET_VIEW_DESC":
            continue
        for field in fields:
            for selection in field["union_selections"]:
                if selection["union_path"] == "D3D11_RENDER_TARGET_VIEW_DESC.$anonymous0":
                    covered_rtv_arms.add(selection["arm"])
    need(covered_rtv_arms == required_rtv_arms,
         "fixture does not select all eight registered D3D11_RENDER_TARGET_VIEW_DESC union arms")
    compare_runtime_bytes(runtime_bytes, bytes(expected_runtime))

    init_events = owner.get("native_struct_init_events", [])
    store_events = owner.get("native_struct_store_events", [])
    address_events = owner.get("native_struct_address_events", [])
    need(isinstance(init_events, list) and isinstance(store_events, list)
         and isinstance(address_events, list),
         "NativeStruct initialization/store/address event arrays are missing")

    expected_init_count = sum(int(layouts[str(item["type"])]["sizeBytes"]) // 4
                              for item in objects)
    need(len(init_events) == expected_init_count,
         "NativeStruct zero-initialization event count differs from full object extents")
    need(len(store_events) == sum(len(item["fields"]) for item in objects),
         "typed field-store event count differs from independent fixture field count")
    need(len(address_events) == len(objects),
         "NativeStructRef argument/dump address event count differs from object count")

    code = pe["text"]
    text_size = int(ledger["text_size_bytes"])
    need(0 < text_size <= len(code) and text_size <= int(pe["text_virtual_size"]),
         "ownership .text size exceeds PE section bounds")
    code = code[:text_size]
    need(sha256(code) == ledger.get("text_sha256"),
         "raw PE .text SHA-256 differs from exact compiler ownership ledger")
    need(int(ledger["text_size_bytes"]) == text_size,
         "compiler ledger .text extent is malformed")
    function_start = int(owner["code_start_offset"])
    function_end = int(owner["code_end_offset"])
    need(0 <= function_start < function_end <= text_size,
         "entry function code range is outside raw PE .text")
    def require_entry_instruction(offset: int, size: int, purpose: str) -> None:
        need(function_start <= offset and offset + size <= function_end,
             "%s instruction offset escapes the owning executable-entry function" % purpose)

    # Verify all zero stores span every byte of each object exactly once.
    init_by_symbol: dict[int, list[dict]] = {}
    for event in init_events:
        symbol_id = int(event["source_symbol_id"])
        init_by_symbol.setdefault(symbol_id, []).append(event)
        obj = by_symbol.get(symbol_id)
        need(obj is not None, "zero-init event references an unknown NativeStruct symbol")
        offset = int(event["object_offset_bytes"])
        need(int(event["width_bytes"]) == 4 and int(event["zero_value"]) == 0,
             "NativeStruct zero-init event is not a 32-bit zero store")
        need(0 <= offset and offset + 4 <= int(obj["size_bytes"]) and offset % 4 == 0,
             "NativeStruct zero-init event exceeds object extent")
        frame_slot = int(obj["frame_offset"]) + offset
        displacement = frame_slot - 0xF0
        need(int(event["frame_offset"]) == frame_slot
             and int(event["frame_displacement"]) == displacement,
             "NativeStruct zero-init event frame location is inconsistent")
        init_instruction = int(event["instruction_offset"])
        require_entry_instruction(init_instruction, 6, "NativeStruct zero-init MOV")
        decode_store(code, init_instruction, 4, displacement)
    for obj in ledger_objects:
        symbol_id = int(obj["source_symbol_id"])
        rows = init_by_symbol.get(symbol_id, [])
        offsets = sorted(int(row["object_offset_bytes"]) for row in rows)
        expected_offsets = list(range(0, int(obj["size_bytes"]), 4))
        need(offsets == expected_offsets,
             "zero initialization does not cover each byte of " + str(obj["name"]))
    init_offsets = [int(event["instruction_offset"]) for event in init_events]
    need(len(set(init_offsets)) == len(init_offsets),
         "multiple NativeStruct zero-init events claim the same raw MOV instruction")
    ordered_init_events = sorted(init_events, key=lambda event: int(event["instruction_offset"]))
    first_init = int(ordered_init_events[0]["instruction_offset"])
    require_entry_instruction(first_init - 2, 2, "NativeStruct zero-init XOR")
    need(first_init >= 2 and code[first_init - 2:first_init] == b"\x31\xC0",
         "NativeStruct full-record zero initialization is not preceded by XOR EAX,EAX")
    for previous, current in zip(ordered_init_events, ordered_init_events[1:]):
        need(int(current["instruction_offset"]) == int(previous["instruction_offset"]) + 6,
             "zero-initialization store stream is not contiguous; EAX could have changed between stores")

    # Every expected source field must map to one verified raw MOV with its
    # manifest-derived displacement and exact operand width.
    stores_by_symbol: dict[int, list[dict]] = {}
    for event in store_events:
        symbol_id = int(event["source_symbol_id"])
        stores_by_symbol.setdefault(symbol_id, []).append(event)
    field_store_count = 0
    dword_immediates_verified = 0
    signed_int32_field_count = 0
    unsigned_uint32_high_range_field_count = 0
    for name, item in expected_object_map.items():
        obj = actual_object_map[name]
        symbol_id = int(obj["source_symbol_id"])
        expected_fields = object_expected_fields[name]
        events = stores_by_symbol.get(symbol_id, [])
        need(len(events) == len(expected_fields),
             "compiler field-store count differs for NativeStruct " + name)
        event_by_path = {str(event["field_path"]): event for event in events}
        need(len(event_by_path) == len(events), "duplicate compiler field-store path for " + name)
        need(set(event_by_path) == {str(field["path"]) for field in expected_fields},
             "compiler field-store paths differ from positive fixture for " + name)
        for field in expected_fields:
            event = event_by_path[str(field["path"])]
            field_offset = int(field["offset"])
            width = int(field["width"])
            frame_offset = int(obj["frame_offset"]) + field_offset
            displacement = frame_offset - 0xF0
            need(int(event["field_offset_bytes"]) == field_offset
                 and int(event["field_width_bytes"]) == width
                 and int(event["frame_offset"]) == frame_offset
                 and int(event["frame_displacement"]) == displacement,
                 "compiler field metadata disagrees with independent manifest arithmetic")
            need(str(event["field_type"]) == str(field["type"]),
                 "compiler field type differs from closed layout manifest")
            need(int(event["field_alignment_bytes"]) == int(field["alignment"]),
                 "compiler field alignment differs from closed layout manifest")
            instruction_offset = int(event["instruction_offset"])
            require_entry_instruction(instruction_offset, 6 if width == 4 else 7,
                                       "NativeStruct typed field MOV")
            decode_store(code, instruction_offset, width, displacement)
            if width == 4:
                expected_bits = int.from_bytes(bytes.fromhex(str(field["expected_hex"])), "little")
                decode_mov_eax_immediate(code, instruction_offset, expected_bits)
                event_bits = event.get("value_bits")
                need(event_bits is not None and int(event_bits) == expected_bits,
                     "compiler DWORD value_bits differs from independently encoded field bits")
                dword_immediates_verified += 1
                if field["kind"] == "i32":
                    signed_int32_field_count += 1
                elif field["kind"] == "u32" and expected_bits > 0x7FFFFFFF:
                    unsigned_uint32_high_range_field_count += 1
            field_store_count += 1

    typed_instruction_offsets = [int(event["instruction_offset"]) for event in store_events]
    address_instruction_offsets = [int(event["instruction_offset"]) for event in address_events]
    need(len(set(typed_instruction_offsets)) == len(typed_instruction_offsets),
         "multiple typed field-store events claim the same raw MOV instruction")
    need(set(init_offsets).isdisjoint(typed_instruction_offsets),
         "zero-initialization and typed assignment events alias the same raw MOV instruction")

    # NativeStruct local -> NativeStructRef<T> argument lowering must materialize
    # the exact object base, not an address of a 16-byte language descriptor.
    address_by_symbol: dict[int, list[dict]] = {}
    for event in address_events:
        symbol_id = int(event["source_symbol_id"])
        address_by_symbol.setdefault(symbol_id, []).append(event)
        obj = by_symbol.get(symbol_id)
        need(obj is not None, "NativeStruct address event references an unknown symbol")
        need(event.get("kind") == "local_struct_address"
             and event.get("address_kind") == "NativeStructRefArgumentOrDump",
             "unexpected NativeStruct address-lowering event kind")
        displacement = int(obj["frame_offset"]) - 0xF0
        need(int(event["frame_offset"]) == int(obj["frame_offset"])
             and int(event["frame_displacement"]) == displacement
             and event.get("target_struct") == obj.get("target_struct"),
             "NativeStruct address event disagrees with owning local object")
        address_instruction = int(event["instruction_offset"])
        require_entry_instruction(address_instruction, 7, "NativeStructRef LEA")
        decode_lea(code, address_instruction, displacement)
    for obj in ledger_objects:
        rows = address_by_symbol.get(int(obj["source_symbol_id"]), [])
        need(len(rows) == 1,
             "NativeStruct local is not bound exactly once to a NativeStructRef argument: "
             + str(obj["name"]))

    # Cheap self-contained raw decoder mutation checks. These exercise the same
    # decoder used above rather than accepting a compiler-generated PASS marker.
    first_store = store_events[0]
    first_width = int(first_store["field_width_bytes"])
    first_disp = int(first_store["frame_displacement"])
    first_offset = int(first_store["instruction_offset"])
    mutated = bytearray(code)
    disp_pos = first_offset + (2 if first_width == 4 else 3)
    struct.pack_into("<i", mutated, disp_pos, first_disp + 4)
    displacement_rejected = False
    try:
        decode_store(bytes(mutated), first_offset, first_width, first_disp)
    except VerifyError:
        displacement_rejected = True
    need(displacement_rejected, "raw MOV displacement mutation was not rejected")

    mutated_opcode = bytearray(code)
    mutated_opcode[first_offset] ^= 0x01
    opcode_rejected = False
    try:
        decode_store(bytes(mutated_opcode), first_offset, first_width, first_disp)
    except VerifyError:
        opcode_rejected = True
    need(opcode_rejected, "raw MOV opcode mutation was not rejected")

    mutated_runtime = bytearray(runtime_bytes)
    mutated_runtime[0] ^= 0x01
    runtime_rejected = False
    try:
        compare_runtime_bytes(bytes(mutated_runtime), bytes(expected_runtime))
    except VerifyError:
        runtime_rejected = True
    need(runtime_rejected, "runtime memory-byte mutation was not rejected")

    dword_store_count = sum(
        1 for fields in object_expected_fields.values()
        for field in fields if int(field["width"]) == 4
    )
    qword_store_count = sum(
        1 for fields in object_expected_fields.values()
        for field in fields if int(field["width"]) == 8
    )
    need(dword_store_count == 65 and qword_store_count == 3,
         "expected Win64 typed-store width distribution is not 65 DWORD plus 3 QWORD pointer stores")
    need(dword_immediates_verified == 65,
         "not all 65 typed DWORD stores have independently decoded MOV EAX immediates")
    need(signed_int32_field_count == 1,
         "positive fixture must prove one negative signed INT32/DXGI_FORMAT field")
    need(unsigned_uint32_high_range_field_count == 1,
         "positive fixture must prove a UINT32 value above INT32_MAX")

    return {
        "schema": "sharnou.tri-0-2b.raw-struct-lowering-evidence.v1",
        "candidate_commit": args.expected_source_sha.lower(),
        "result": "PASS_TRI_0_2B_B5_B6_NATIVE_STRUCT_LOWERING",
        "generated_pe_image": True,
        "native_runtime_executed": True,
        "native_d3d11_invoked": False,
        "com_dispatch_executed": False,
        "gpu_readback_executed": False,
        "object_count": len(objects),
        "root_structure_count": 7,
        "rtv_outer_union_arms_covered": len(covered_rtv_arms),
        "nested_dxgi_sample_desc_paths": [
            field["path"] for field in object_expected_fields["texture"]
            if field["path"].startswith("SampleDesc.")
        ],
        "typed_field_store_count": field_store_count,
        "typed_dword_store_count": dword_store_count,
        "typed_qword_store_count": qword_store_count,
        "dword_immediates_verified": dword_immediates_verified,
        "signed_int32_field_count": signed_int32_field_count,
        "unsigned_uint32_high_range_field_count": unsigned_uint32_high_range_field_count,
        "zero_init_dword_store_count": len(init_events),
        "native_struct_ref_address_count": len(address_events),
        "entry_function_code_start_offset": function_start,
        "entry_function_code_end_offset": function_end,
        "entry_function_code_length": function_end - function_start,
        "distinct_zero_and_typed_store_instruction_offsets": len(set(init_offsets + typed_instruction_offsets)),
        "runtime_bytes_expected": len(expected_runtime),
        "runtime_bytes_observed": len(runtime_bytes),
        "runtime_bytes_sha256": sha256(runtime_bytes),
        "expected_bytes_sha256": sha256(bytes(expected_runtime)),
        "text_sha256": sha256(code),
        "pdata_sha256": pe["pdata_sha256"],
        "xdata_sha256": pe["xdata_sha256"],
        "runtime_function_count": pe["exception_directory"]["runtime_function_count"],
        "raw_decoder_mutations_rejected": [
            "field_store_displacement_plus_four",
            "field_store_opcode_bit_flip",
            "runtime_struct_byte_flip",
        ],
        "functions": [{
            "function_id": owner["function_id"],
            "frame_base_offset": int(frame_layout["frame_base_offset"]),
            "frame_end_offset": int(frame_layout["frame_end_offset"]),
            "required_local_bytes": int(owner["required_local_bytes"]),
            "sub_allocation_bytes": int(owner["sub_allocation_bytes"]),
        }],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", required=True)
    parser.add_argument("--ledger", required=True)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--fixture", required=True)
    parser.add_argument("--runtime-bytes", required=True)
    parser.add_argument("--expected-source-sha", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    report = verify(args)
    output = Path(args.out)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n",
                      encoding="utf-8")
    print(
        "TRI-0.2B raw PE/.text and runtime NativeStruct verification: PASS; "
        "objects=%d; stores=%d; zero_stores=%d; runtime_bytes=%d; "
        "RUNTIME_FUNCTION=%d" % (
            report["object_count"], report["typed_field_store_count"],
            report["zero_init_dword_store_count"], report["runtime_bytes_observed"],
            report["runtime_function_count"],
        )
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (VerifyError, OSError, json.JSONDecodeError, KeyError, TypeError,
            ValueError, struct.error) as error:
        print("TRI-0.2B verifier FAIL: " + str(error), file=sys.stderr)
        sys.exit(2)
