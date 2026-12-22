#!/usr/bin/env python3
"""Independent verifier for the TRI-0.2C C4 runtime frame export.

This verifier is intentionally standard-library-only. It parses the captured
WriteFile stream, validates the raw 27,040-byte frame, binds all 16 object views
and 26 COM method ordinals to the frozen manifests, normalizes ASLR-dependent
pointers, and exercises adversarial frame mutations. The C4 dispatcher is a
bounded compiler-owned simulation; this is not a real Direct3D/GPU test.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
import uuid
from pathlib import Path
from typing import Any


FRAME_SIZE = 27040
TRACE_HEADER_OFFSET = 0x0FC0
TRACE_RING_OFFSET = 0x0FD0
TRACE_HEADER_SIZE = 16
RECORD_SIZE = 176
RECORD_COUNT = 35
RECORD_MAGIC = b"SHC4REC1"
TRACE_MAGIC = b"SHC4TRAC"
BEGIN_MARKER = b"SHC4FRAMEDUMP_BEGIN_27040\n"
END_MARKER = b"SHC4FRAMEDUMP_END_27040\n"
ZERO_TAIL_START = 26948
ZERO_TAIL_END = 27040
EXPECTED_FRAME_MANIFEST_SHA256 = "7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b"
EXPECTED_COM_MANIFEST_SHA256 = "c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92"
ALLOWED_OVERALL_DISPOSITIONS = {"DEFER_NOT_ACCEPTED"}


# All 26 frozen method contracts are exercised. The eight successful COM out
# calls are balanced by explicit Release dispatches, and ClearState is repeated
# once to prove idempotence. The bounded ring capacity remains 128.
EXPECTED_CONTRACTS = [
    "IUnknown.QueryInterface",
    "IUnknown.Release",
    "IUnknown.AddRef",
    "IUnknown.Release",
    "IDXGISwapChain.Present",
    "IDXGISwapChain.GetBuffer.Texture2D",
    "IUnknown.Release",
    "ID3D11Device.CreateBuffer",
    "IUnknown.Release",
    "ID3D11Device.CreateTexture2D",
    "IUnknown.Release",
    "ID3D11Device.CreateRenderTargetView",
    "IUnknown.Release",
    "ID3D11Device.CreateInputLayout",
    "IUnknown.Release",
    "ID3D11Device.CreateVertexShader",
    "IUnknown.Release",
    "ID3D11Device.CreatePixelShader",
    "IUnknown.Release",
    "ID3D11DeviceContext.VSSetConstantBuffers",
    "ID3D11DeviceContext.PSSetShader",
    "ID3D11DeviceContext.VSSetShader",
    "ID3D11DeviceContext.DrawIndexed",
    "ID3D11DeviceContext.Map",
    "ID3D11DeviceContext.Unmap",
    "ID3D11DeviceContext.IASetInputLayout",
    "ID3D11DeviceContext.IASetVertexBuffers",
    "ID3D11DeviceContext.IASetIndexBuffer",
    "ID3D11DeviceContext.IASetPrimitiveTopology",
    "ID3D11DeviceContext.OMSetRenderTargets",
    "ID3D11DeviceContext.RSSetViewports",
    "ID3D11DeviceContext.CopyResource",
    "ID3D11DeviceContext.ClearRenderTargetView",
    "ID3D11DeviceContext.ClearState",
    "ID3D11DeviceContext.ClearState",
]

# Receiver view IDs from the v4.1 frame manifest. ComOut receiver releases use
# the returned interface view (not the address of the output cell itself).
EXPECTED_VIEW_IDS = [
    9, 9, 6, 6, 4, 4, 10, 5, 9, 5, 10, 5, 11, 5, 13, 5, 14, 5, 15,
    16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16,
]


class VerificationError(Exception):
    """Raised when the runtime export or its evidence does not satisfy contract."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerificationError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_u32(data: bytes, offset: int, label: str) -> int:
    require(0 <= offset <= len(data) - 4, f"{label}: uint32 read is out of bounds")
    return struct.unpack_from("<I", data, offset)[0]


def read_u64(data: bytes, offset: int, label: str) -> int:
    require(0 <= offset <= len(data) - 8, f"{label}: uint64 read is out of bounds")
    return struct.unpack_from("<Q", data, offset)[0]


def parse_stdout_export(stdout: bytes) -> bytes:
    require(stdout.startswith(BEGIN_MARKER), "stdout: missing exact C4 frame begin marker")
    end = stdout.find(END_MARKER, len(BEGIN_MARKER))
    require(end >= 0, "stdout: missing exact C4 frame end marker")
    require(stdout[end + len(END_MARKER):] == b"", "stdout: unexpected bytes after the frame footer")
    body = stdout[len(BEGIN_MARKER):end]
    lines = body.split(b"\n")
    require(lines and lines[-1] == b"", "stdout: final hex chunk is not LF-terminated")
    lines = lines[:-1]
    require(len(lines) == 423, f"stdout: expected 423 hex chunks, found {len(lines)}")
    chunks = []
    for index, line in enumerate(lines):
        expected_bytes = 64 if index < 422 else 32
        require(len(line) == expected_bytes * 2,
                f"stdout: chunk {index} must encode exactly {expected_bytes} bytes")
        require(all(ch in b"0123456789ABCDEF" for ch in line),
                f"stdout: chunk {index} is not canonical uppercase hexadecimal")
        try:
            chunks.append(bytes.fromhex(line.decode("ascii")))
        except (UnicodeDecodeError, ValueError) as exc:
            raise VerificationError(f"stdout: malformed hex chunk {index}") from exc
    frame = b"".join(chunks)
    require(len(frame) == FRAME_SIZE, f"stdout: decoded frame length is {len(frame)}, not {FRAME_SIZE}")
    return frame


def validate_binary_frame(frame: bytes) -> list[dict[str, int]]:
    """Validate non-pointer invariants; also used by the mutation tests."""
    require(len(frame) == FRAME_SIZE, "frame: exact byte length must be 27,040")
    magic, capacity, cursor = struct.unpack_from("<QII", frame, TRACE_HEADER_OFFSET)
    expected_magic = int.from_bytes(TRACE_MAGIC, "little")
    require(magic == expected_magic, "trace header: SHC4TRAC magic mismatch")
    require(capacity == 128, f"trace header: capacity must be 128, got {capacity}")
    require(cursor == RECORD_COUNT, f"trace header: cursor must be {RECORD_COUNT}, got {cursor}")

    records: list[dict[str, int]] = []
    for sequence in range(RECORD_COUNT):
        offset = TRACE_RING_OFFSET + sequence * RECORD_SIZE
        require(offset + RECORD_SIZE <= FRAME_SIZE, f"record {sequence}: escapes frame bounds")
        raw = frame[offset:offset + RECORD_SIZE]
        require(raw[:8] == RECORD_MAGIC, f"record {sequence}: SHC4REC1 magic mismatch")
        observed_sequence = read_u32(raw, 8, f"record {sequence}.sequence_index")
        require(observed_sequence == sequence,
                f"record order: expected sequence {sequence}, got {observed_sequence}")
        ref_count_before = read_u32(raw, 108, f"record {sequence}.ref_count_before")
        ref_count_after = read_u32(raw, 112, f"record {sequence}.ref_count_after")
        require(1 <= ref_count_before <= 0xFFFFFFFE,
                f"record {sequence}: pre-call host refcount snapshot is outside [1, 0xFFFFFFFE]")
        require(1 <= ref_count_after <= 0xFFFFFFFE,
                f"record {sequence}: post-call host refcount snapshot is outside [1, 0xFFFFFFFE]")
        reserved = raw[152:176]
        require(reserved == bytes(24), f"record {sequence}: reserved 24-byte tail is not zero")
        records.append({
            "sequence_index": observed_sequence,
            "interface_view_id": read_u32(raw, 12, f"record {sequence}.interface_view_id"),
            "vtable_slot": read_u32(raw, 16, f"record {sequence}.vtable_slot"),
            "return_i32": read_u32(raw, 20, f"record {sequence}.return_i32"),
            "this_ptr": read_u64(raw, 24, f"record {sequence}.this_ptr"),
            "arg1_rdx": read_u64(raw, 32, f"record {sequence}.arg1_rdx"),
            "arg2_r8": read_u64(raw, 40, f"record {sequence}.arg2_r8"),
            "arg3_r9": read_u64(raw, 48, f"record {sequence}.arg3_r9"),
            "arg4_stack28": read_u64(raw, 56, f"record {sequence}.arg4_stack28"),
            "arg5_stack30": read_u64(raw, 64, f"record {sequence}.arg5_stack30"),
            "com_out_cell_ptr": read_u64(raw, 72, f"record {sequence}.com_out_cell_ptr"),
            "com_out_written_ptr": read_u64(raw, 80, f"record {sequence}.com_out_written_ptr"),
            "guid_match_flag": read_u32(raw, 104, f"record {sequence}.guid_match_flag"),
            "ref_count_before": ref_count_before,
            "ref_count_after": ref_count_after,
            "pipeline_held_count": read_u32(raw, 116, f"record {sequence}.pipeline_held_count"),
            "map_resource_ptr": read_u64(raw, 120, f"record {sequence}.map_resource_ptr"),
            "map_subresource": read_u32(raw, 128, f"record {sequence}.map_subresource"),
            "map_lease_status": read_u32(raw, 132, f"record {sequence}.map_lease_status"),
            "mapped_pdata": read_u64(raw, 136, f"record {sequence}.mapped_pdata"),
            "mapped_row_pitch": read_u32(raw, 144, f"record {sequence}.mapped_row_pitch"),
            "mapped_depth_pitch": read_u32(raw, 148, f"record {sequence}.mapped_depth_pitch"),
            "guid_snapshot_hex": raw[88:104].hex(),
        })

    diagnostics = (read_u32(frame, 26936, "dropped_record_counter"),
                   read_u32(frame, 26940, "corrupt_refcount_errors"),
                   read_u32(frame, 26944, "refcount_saturation_errors"))
    require(diagnostics == (0, 0, 0), f"diagnostics: expected three zero counters, got {diagnostics}")
    require(frame[ZERO_TAIL_START:ZERO_TAIL_END] == bytes(92),
            "frame tail: exact 92-byte region 26948..27039 is not zero")
    return records


def test_adversarial_mutations(frame: bytes) -> dict[str, bool]:
    results: dict[str, bool] = {}

    def must_reject(name: str, candidate: bytes) -> None:
        try:
            validate_binary_frame(candidate)
        except VerificationError:
            results[name] = True
            return
        raise VerificationError(f"adversarial mutation '{name}' was not rejected")

    a = bytearray(frame)
    first = TRACE_RING_OFFSET
    second = TRACE_RING_OFFSET + RECORD_SIZE
    left = bytes(a[first:first + RECORD_SIZE])
    right = bytes(a[second:second + RECORD_SIZE])
    a[first:first + RECORD_SIZE] = right
    a[second:second + RECORD_SIZE] = left
    must_reject("record_reordering", bytes(a))

    a = bytearray(frame)
    a[TRACE_RING_OFFSET] ^= 0x01
    must_reject("record_magic_corruption", bytes(a))

    a = bytearray(frame)
    a[TRACE_RING_OFFSET + 108:TRACE_RING_OFFSET + 112] = bytes(4)
    must_reject("zero_refcount_before_snapshot", bytes(a))

    a = bytearray(frame)
    a[TRACE_RING_OFFSET + 112:TRACE_RING_OFFSET + 116] = bytes(4)
    must_reject("zero_refcount_after_snapshot", bytes(a))

    a = bytearray(frame)
    a[26936] = 1
    must_reject("nonzero_diagnostic_counter", bytes(a))

    a = bytearray(frame)
    a[ZERO_TAIL_END - 1] = 1
    must_reject("nonzero_92_byte_zero_tail", bytes(a))
    return results


def parse_pe_layout(pe_bytes: bytes) -> dict[str, Any]:
    require(len(pe_bytes) >= 0x100 and pe_bytes[:2] == b"MZ", "PE: invalid or truncated DOS image")
    pe_offset = struct.unpack_from("<I", pe_bytes, 0x3C)[0]
    require(pe_offset + 24 <= len(pe_bytes) and pe_bytes[pe_offset:pe_offset + 4] == b"PE\0\0",
            "PE: invalid PE signature")
    coff = pe_offset + 4
    machine, section_count = struct.unpack_from("<HH", pe_bytes, coff)
    optional_size = struct.unpack_from("<H", pe_bytes, coff + 16)[0]
    optional = coff + 20
    require(machine == 0x8664, "PE: machine must be AMD64")
    require(optional + optional_size <= len(pe_bytes) and optional_size >= 112,
            "PE: truncated PE32+ optional header")
    require(struct.unpack_from("<H", pe_bytes, optional)[0] == 0x20B, "PE: optional header must be PE32+")
    image_base = struct.unpack_from("<Q", pe_bytes, optional + 24)[0]
    section_alignment = struct.unpack_from("<I", pe_bytes, optional + 32)[0]
    table = optional + optional_size
    sections: dict[str, dict[str, int]] = {}
    for index in range(section_count):
        offset = table + index * 40
        require(offset + 40 <= len(pe_bytes), "PE: truncated section table")
        name = pe_bytes[offset:offset + 8].split(b"\0", 1)[0].decode("ascii", "strict")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from("<IIII", pe_bytes, offset + 8)
        require(name not in sections, f"PE: duplicate section {name}")
        require(virtual_address % max(1, section_alignment) == 0, f"PE: misaligned section {name}")
        sections[name] = {
            "virtual_size": virtual_size,
            "virtual_address": virtual_address,
            "raw_size": raw_size,
            "raw_pointer": raw_pointer,
        }
    for required in (".text", ".rdata", ".data", ".idata", ".pdata", ".xdata"):
        require(required in sections, f"PE: required section {required} is missing")
    return {"image_base": image_base, "sections": sections}


def normalize_pointer(value: int, module_base: int, sections: dict[str, dict[str, int]],
                      frame_base: int, frame_size: int, low_external_anchor: int | None,
                      high_external_anchor: int | None) -> str | int:
    """Normalize image-relative and non-image process-local pointer clusters.

    The fixture's typed native buffers are allocated in a low 32-bit process
    region, not on the OS thread stack. Other non-image pointers in a future
    fixture may be high 64-bit allocations. Normalize both address classes
    relative to their observed anchors instead of mislabelling low allocations
    as integers or requiring a stack pointer that the frozen COM calls do not
    actually pass.
    """
    if value == 0:
        return "NULL"
    for name in (".text", ".rdata", ".data"):
        section = sections[name]
        start = module_base + section["virtual_address"]
        size = max(section["virtual_size"], section["raw_size"])
        if start <= value < start + size:
            if name == ".data" and frame_base <= value < frame_base + frame_size + 4:
                return f"FRAME+0x{value - frame_base:X}"
            prefix = {".text": "TEXT", ".rdata": "RDATA", ".data": "DATA"}[name]
            return f"{prefix}+0x{value - start:X}"
    if value >= 0x100000000:
        require(high_external_anchor is not None,
                f"pointer 0x{value:X} has no high-address normalization anchor")
        delta = value - high_external_anchor
        require(0 <= delta <= 0x100000,
                f"pointer 0x{value:X} is outside the bounded high-address normalization window")
        return f"EXT64+0x{delta:X}"
    if value >= 0x10000:
        require(low_external_anchor is not None,
                f"pointer 0x{value:X} has no low-address normalization anchor")
        delta = value - low_external_anchor
        require(0 <= delta <= 0x100000,
                f"pointer 0x{value:X} is outside the bounded low-address normalization window")
        return f"EXT32+0x{delta:X}"
    return value


def validate_runtime_records(frame: bytes, records: list[dict[str, Any]], frame_manifest: dict[str, Any],
                             com_manifest: dict[str, Any], module_base: int,
                             sections: dict[str, dict[str, int]]) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    require(len(records) == RECORD_COUNT, f"runtime trace: exact {RECORD_COUNT} records are required")
    interfaces = frame_manifest["codeUnit"]["interfaces"]
    require(len(interfaces) == 16, "frame manifest must bind exactly 16 interface views")
    require(len(com_manifest["interfaces"]) == 16, "COM contract must define exactly 16 interfaces")
    by_view = {int(item["viewId"]): item for item in interfaces}
    require(sorted(by_view) == list(range(1, 17)), "frame manifest view IDs must be exactly 1..16")
    by_name = {str(item["name"]): item for item in com_manifest["interfaces"]}
    for view in interfaces:
        require(str(view["interface"]) in by_name, f"unknown frame interface {view['interface']}")

    methods = {str(item["contractId"]): item for item in com_manifest["methods"]}
    require(len(methods) == 26, "COM contract must define exactly 26 frozen methods")
    require(len(EXPECTED_CONTRACTS) == RECORD_COUNT,
            "verifier: expected method sequence length differs from RECORD_COUNT")
    require(set(EXPECTED_CONTRACTS) == set(methods),
            "runtime trace must exercise every one of the 26 frozen COM contracts")

    module_sections = sections
    data_rva = module_sections[".data"]["virtual_address"]
    frame_base = module_base + data_rva
    text_start = module_base + module_sections[".text"]["virtual_address"]
    text_end = text_start + max(module_sections[".text"]["virtual_size"], module_sections[".text"]["raw_size"])
    data_end = frame_base + max(module_sections[".data"]["virtual_size"], module_sections[".data"]["raw_size"])
    rdata_start = module_base + module_sections[".rdata"]["virtual_address"]
    rdata_end = rdata_start + max(module_sections[".rdata"]["virtual_size"], module_sections[".rdata"]["raw_size"])
    require(frame_base + FRAME_SIZE + 4 <= data_end, ".data: runtime frame and init-state cell exceed loaded section")

    # Every pointer field must resolve either into the PE image or into a
    # bounded external process-local allocation region. This fixture's
    # ComOut/mapped-subresource buffers are in a low 32-bit native allocation
    # pool; high non-image addresses are normalized separately when present.
    pointer_candidates: list[int] = []
    low_external_candidates: list[int] = []
    high_external_candidates: list[int] = []
    pointer_fields = (
        "this_ptr", "arg1_rdx", "arg2_r8", "arg3_r9", "arg4_stack28",
        "arg5_stack30", "com_out_cell_ptr", "com_out_written_ptr",
        "map_resource_ptr", "mapped_pdata",
    )
    for record in records:
        for field in pointer_fields:
            value = int(record[field])
            if value < 0x10000:
                continue
            in_image = any(
                module_base + section["virtual_address"] <= value <
                module_base + section["virtual_address"] +
                max(section["virtual_size"], section["raw_size"])
                for section in module_sections.values()
            )
            if not in_image:
                pointer_candidates.append(value)
                if value >= 0x100000000:
                    high_external_candidates.append(value)
                else:
                    low_external_candidates.append(value)
    require(pointer_candidates,
            "runtime trace: no non-image process pointers were captured for ASLR normalization")
    low_external_anchor = min(low_external_candidates) if low_external_candidates else None
    high_external_anchor = min(high_external_candidates) if high_external_candidates else None
    if low_external_candidates:
        require(max(low_external_candidates) - low_external_anchor <= 0x100000,
                "runtime trace: low-address native buffers exceed the one-megabyte normalization window")
    if high_external_candidates:
        require(max(high_external_candidates) - high_external_anchor <= 0x100000,
                "runtime trace: high-address external pointers exceed the one-megabyte normalization window")

    # Bind all 16 runtime object headers, not only the subset used as COM receivers.
    header = frame_manifest["objectHeader"]
    header_size = int(header["sizeBytes"])
    header_fields = {str(field["name"]): int(field["offsetBytes"]) for field in header["fields"]}
    bindings = frame_manifest.get("framePointerBindings")
    if bindings is None:
        # The authoritative bindings are frozen in the C4 policy; these v4.1
        # offsets are repeated here as a contract cross-check.
        expected_bindings = {
            "traceHeader": 0x0FC0, "traceRingBase": 0x0FD0, "iidTable": 0x6800,
            "childObjectPool": 0x0000, "mapBacking": 0x67E0, "pipelineTable": 0x6900,
            "vtableStorage": 0x0700,
        }
    else:
        expected_bindings = {k: int(v) for k, v in bindings.items()}
    object_headers = []
    for view_id in range(1, 17):
        interface = by_view[view_id]
        offset = int(interface["headerOffsetBytes"])
        require(offset == (view_id - 1) * header_size, f"view {view_id}: noncanonical object-header offset")
        require(offset + header_size <= FRAME_SIZE, f"view {view_id}: object header escapes frame")
        vtable = read_u64(frame, offset + header_fields["vtable_ptr"], f"view {view_id}.vtable")
        expected_vtable = frame_base + int(interface["vtableOffsetBytes"])
        require(vtable == expected_vtable, f"view {view_id}: vtable pointer is not bound to its manifest table")
        observed_id = read_u32(frame, offset + header_fields["interface_view_id"], f"view {view_id}.id")
        require(observed_id == view_id, f"view {view_id}: interface ID mismatch")
        for field_name, target_offset in (
            ("trace_header_ptr", 0x0FC0),
            ("trace_ring_base", 0x0FD0),
            ("iid_table_ptr", 0x6800),
            ("child_obj_pool_ptr", 0x0000),
            ("map_backing_ptr", 0x67E0),
            ("pipeline_state_ptr", 0x6900),
        ):
            ptr = read_u64(frame, offset + header_fields[field_name], f"view {view_id}.{field_name}")
            require(ptr == frame_base + target_offset,
                    f"view {view_id}: {field_name} does not match its frozen frame binding")
        reserved = frame[offset + header_fields["reserved_zero"]:offset + header_size]
        require(reserved == bytes(24), f"view {view_id}: object-header reserved bytes are nonzero")
        object_headers.append({
            "view_id": view_id,
            "interface": str(interface["interface"]),
            "header_offset": offset,
            "vtable_offset": int(interface["vtableOffsetBytes"]),
        })

    # C4I003's zero-success mode is bound to the ID3D11Device view in this fixture.
    device_header = (5 - 1) * header_size
    require(read_u32(frame, device_header + header_fields["hresult_mode"], "device hresult_mode") == 0,
            "C4I003: device view must retain zero-success HRESULT mode")
    require(read_u32(frame, header_fields["map_lease_state"], "map lease final state") == 0,
            "Map/Unmap: final map lease state must be idle")
    context_header = (16 - 1) * header_size
    final_pipeline_count = read_u32(frame, context_header + header_fields["pipeline_held_count"],
                                    "context pipeline held count")
    require(final_pipeline_count == 0, "ClearState: final context pipeline occupancy must be zero")

    com_method_iids: dict[int, bytes] = {
        0: uuid.UUID(str(by_name["ID3D11Buffer"]["iid"])).bytes_le,
        5: uuid.UUID(str(by_name["ID3D11Texture2D"]["iid"])).bytes_le,
    }
    canonical_records: list[dict[str, Any]] = []
    pipeline_counts: list[int] = []
    for index, record in enumerate(records):
        ordinal = index + 1
        expected_view = EXPECTED_VIEW_IDS[index]
        contract_id = EXPECTED_CONTRACTS[index]
        method = methods[contract_id]
        require(int(record["interface_view_id"]) == expected_view,
                f"record {index}: receiver view ID must be {expected_view} for {contract_id}")
        require(int(record["vtable_slot"]) == int(method["slot"]),
                f"record {index}: vtable slot mismatch for {contract_id}")
        expected_this = frame_base + (expected_view - 1) * header_size
        require(int(record["this_ptr"]) == expected_this,
                f"record {index}: this pointer does not identify the expected view header")
        before = int(record["ref_count_before"])
        after = int(record["ref_count_after"])
        require(1 <= before <= 0xFFFFFFFE and 1 <= after <= 0xFFFFFFFE,
                f"record {index}: refcount escaped host-anchored [1, 0xFFFFFFFE] range")
        # The fixture starts at the host anchor (1), then exercises a successful
        # QueryInterface/Release pair and a direct AddRef/Release pair across aliases.
        first_four_refcount_transitions = ((1, 2), (2, 1), (1, 2), (2, 1))
        if index < len(first_four_refcount_transitions):
            expected_before, expected_after = first_four_refcount_transitions[index]
            require((before, after) == (expected_before, expected_after),
                    f"record {index}: expected host-anchor transition "
                    f"{expected_before}->{expected_after}, got {before}->{after}")
        pipeline = int(record["pipeline_held_count"])
        require(0 <= pipeline <= 7, f"record {index}: pipeline occupancy outside 0..7")
        pipeline_counts.append(pipeline)

        if index in com_method_iids:
            expected_iid = com_method_iids[index]
            raw_offset = TRACE_RING_OFFSET + index * RECORD_SIZE + 88
            actual_guid = frame[raw_offset:raw_offset + 16]
            require(int(record["guid_match_flag"]) == 1, f"record {index}: expected a positive registered-IID match")
            require(actual_guid == expected_iid, f"record {index}: GUID snapshot does not match registered target IID")
        else:
            require(int(record["guid_match_flag"]) == 0, f"record {index}: unexpected GUID match flag")
            require(record["guid_snapshot_hex"] == bytes(16).hex(),
                    f"record {index}: unexpected nonzero GUID snapshot")

        if contract_id in ("IUnknown.AddRef", "IUnknown.Release"):
            returned_count = int(record["return_i32"])
            require(returned_count >= 1,
                    f"record {index}: AddRef/Release count is below host anchor")
            require(returned_count == after,
                    f"record {index}: AddRef/Release return count {returned_count} "
                    f"does not equal canonical post-call snapshot {after}")
        elif str(method["return"]["type"]) == "HRESULT":
            require(int(record["return_i32"]) == 0,
                    f"record {index}: expected successful HRESULT 0")
        else:
            require(int(record["return_i32"]) == 0,
                    f"record {index}: void contract must return EAX zero")

        has_com_out = any(str(parameter.get("shape", "")) == "typed_com_out_cell"
                          for parameter in method["parameters"])
        if has_com_out:
            require(int(record["com_out_cell_ptr"]) != 0,
                    f"record {index}: COM output cell pointer was not captured")
            require(int(record["com_out_written_ptr"]) != 0,
                    f"record {index}: COM output write target was not captured")
        else:
            require(int(record["com_out_cell_ptr"]) == 0 and int(record["com_out_written_ptr"]) == 0,
                    f"record {index}: unexpected COM output-cell trace on a non-output method")

        if contract_id == "ID3D11DeviceContext.IASetIndexBuffer":
            expected_index_buffer = frame_base + (9 - 1) * header_size
            require(int(record["arg1_rdx"]) == expected_index_buffer,
                    "IASetIndexBuffer: pIndexBuffer must be the registered ID3D11Buffer view")
            require(int(record["arg2_r8"]) in (57, 42),
                    "IASetIndexBuffer: format must be DXGI_FORMAT_R16_UINT (57) or R32_UINT (42)")

        if contract_id in ("ID3D11DeviceContext.Map", "ID3D11DeviceContext.Unmap"):
            expected_resource = frame_base + (8 - 1) * header_size
            require(int(record["map_resource_ptr"]) == expected_resource,
                    f"record {index}: Map/Unmap resource pointer differs from ID3D11Resource view")
            require(int(record["map_subresource"]) == 0, f"record {index}: Map/Unmap subresource must be zero")
        else:
            require(int(record["map_resource_ptr"]) == 0 and int(record["map_subresource"]) == 0,
                    f"record {index}: unexpected Map/Unmap trace fields")
        if contract_id == "ID3D11DeviceContext.Map":
            require(int(record["map_lease_status"]) == 1, "Map: successful lease must end active")
            require(int(record["mapped_pdata"]) == frame_base + 0x67E0, "Map: pData must bind the frozen map backing")
            require(int(record["mapped_row_pitch"]) == 16 and int(record["mapped_depth_pitch"]) == 16,
                    "Map: row/depth pitch must both be 16")
        elif contract_id == "ID3D11DeviceContext.Unmap":
            require(int(record["map_lease_status"]) == 0, "Unmap: successful lease must end idle")
        else:
            require(int(record["map_lease_status"]) == 0 and int(record["mapped_pdata"]) == 0 and
                    int(record["mapped_row_pitch"]) == 0 and int(record["mapped_depth_pitch"]) == 0,
                    f"record {index}: unexpected mapped-resource state")

        normalized = {key: normalize_pointer(int(record[key]), module_base, module_sections,
                                              frame_base, FRAME_SIZE, low_external_anchor,
                                              high_external_anchor)
                      for key in pointer_fields}
        canonical_records.append({
            "sequence_index": index,
            "contract_id": contract_id,
            "interface_view_id": expected_view,
            "vtable_slot": int(record["vtable_slot"]),
            "return_i32": int(record["return_i32"]),
            "pointers": normalized,
            "guid_snapshot": record["guid_snapshot_hex"],
            "guid_match_flag": int(record["guid_match_flag"]),
            "ref_count_before": before,
            "ref_count_after": after,
            "pipeline_held_count": pipeline,
            "map_subresource": int(record["map_subresource"]),
            "map_lease_status": int(record["map_lease_status"]),
            "mapped_row_pitch": int(record["mapped_row_pitch"]),
            "mapped_depth_pitch": int(record["mapped_depth_pitch"]),
        })

    require(pipeline_counts[-2:] == [0, 0],
            "ClearState: both terminal ClearState records must observe zero pipeline occupancy")
    require(max(pipeline_counts) == 7,
            "pipeline test did not occupy all seven frozen state slots before ClearState")
    require(min(pipeline_counts) == 0,
            "pipeline test did not return to empty state")
    return canonical_records, {
        "module_base": f"0x{module_base:X}",
        "frame_base": "FRAME",
        "text_section_va": f"0x{module_sections['.text']['virtual_address']:X}",
        "rdata_section_va": f"0x{module_sections['.rdata']['virtual_address']:X}",
        "data_section_va": f"0x{module_sections['.data']['virtual_address']:X}",
        "low_external_anchor": "EXT32+0x0" if low_external_anchor is not None else None,
        "high_external_anchor": "EXT64+0x0" if high_external_anchor is not None else None,
        "low_external_pointer_count": len(low_external_candidates),
        "high_external_pointer_count": len(high_external_candidates),
        "pointer_candidates": len(pointer_candidates),
        "object_view_count": len(object_headers),
        "object_views": object_headers,
        "pipeline_held_counts": pipeline_counts,
    }


def test_pointer_normalization_aslr() -> dict[str, bool]:
    """Prove image, frame, and external pointer values survive independent rebases."""
    sections = {
        ".text": {"virtual_address": 0x1000, "virtual_size": 0x1000, "raw_size": 0x1000},
        ".rdata": {"virtual_address": 0x2000, "virtual_size": 0x1000, "raw_size": 0x1000},
        ".data": {"virtual_address": 0x3000, "virtual_size": 0x10000, "raw_size": 0x10000},
    }

    def normal(value: int, base: int, low_anchor: int | None,
               high_anchor: int | None) -> str | int:
        return normalize_pointer(value, base, sections, base + 0x3000,
                                 FRAME_SIZE, low_anchor, high_anchor)

    text_a = normal(0x180001100, 0x180000000, None, None)
    text_b = normal(0x190001100, 0x190000000, None, None)
    require(text_a == text_b == "TEXT+0x100",
            "ASLR self-test: PE text pointer normalization changed after image rebase")

    frame_a = normal(0x180003020, 0x180000000, None, None)
    frame_b = normal(0x190003020, 0x190000000, None, None)
    require(frame_a == frame_b == "FRAME+0x20",
            "ASLR self-test: frame pointer normalization changed after image rebase")

    low_a = normal(0x015FF730, 0x180000000, 0x015FF710, None)
    low_b = normal(0x025FF730, 0x180000000, 0x025FF710, None)
    require(low_a == low_b == "EXT32+0x20",
            "ASLR self-test: low native-buffer pointer normalization changed after rebase")

    high_a = normal(0x7FFD00000030, 0x180000000, None, 0x7FFD00000010)
    high_b = normal(0x7FFE00000030, 0x180000000, None, 0x7FFE00000010)
    require(high_a == high_b == "EXT64+0x20",
            "ASLR self-test: high external pointer normalization changed after rebase")

    return {
        "image_pointer_rebase": True,
        "frame_pointer_rebase": True,
        "low_external_pointer_rebase": True,
        "high_external_pointer_rebase": True,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stdout-file", required=True, help="Captured raw stdout bytes from C4I007")
    parser.add_argument("--pe-file", required=True, help="Exact PE image executed by the workflow")
    parser.add_argument("--pe-report", required=True, help="Independent C4-only raw-PE verifier report")
    parser.add_argument("--frame-manifest", required=True, help="Frozen TRI-0.2C v4.1 frame manifest")
    parser.add_argument("--com-manifest", required=True, help="Frozen Win64 D3D11 COM contract manifest")
    parser.add_argument("--expected-commit", required=True, help="Exact Git head SHA")
    parser.add_argument("--module-base", required=True, help="Loaded process image base as decimal or 0x-prefixed integer")
    parser.add_argument("--report", required=True, help="Output JSON report path")
    args = parser.parse_args(argv)

    try:
        require(len(args.expected_commit) == 40 and all(c in "0123456789abcdefABCDEF" for c in args.expected_commit),
                "expected commit must be a 40-character Git SHA")
        pe_bytes = Path(args.pe_file).read_bytes()
        pe_report = json.loads(Path(args.pe_report).read_text(encoding="utf-8"))
        frame_manifest_path = Path(args.frame_manifest)
        com_manifest_path = Path(args.com_manifest)
        frame_manifest_bytes = frame_manifest_path.read_bytes()
        com_manifest_bytes = com_manifest_path.read_bytes()
        frame_manifest = json.loads(frame_manifest_bytes.decode("utf-8"))
        com_manifest = json.loads(com_manifest_bytes.decode("utf-8"))
        require(sha256(frame_manifest_bytes) == EXPECTED_FRAME_MANIFEST_SHA256,
                "frozen C4 v4.1 frame manifest SHA-256 changed")
        require(sha256(com_manifest_bytes) == EXPECTED_COM_MANIFEST_SHA256,
                "frozen Win64 D3D11 COM contract manifest SHA-256 changed")
        policy_path = frame_manifest_path.with_name("Tri02cComRuntimeProbePolicy.v1.json")
        policy_bytes = policy_path.read_bytes()
        policy = json.loads(policy_bytes.decode("utf-8"))
        require(policy.get("schema") == "sharnou.native.tri02c-com-runtime-probe-policy.v1",
                "C4 runtime policy schema mismatch")
        frozen_bindings = policy.get("qualificationEvidence", {}).get("frozenInputSha256", {})
        require(frozen_bindings.get("Manifests/Tri02cComRuntimeProbeFrame.v4_1.json") == EXPECTED_FRAME_MANIFEST_SHA256,
                "C4 runtime policy frame-manifest binding differs from the frozen SHA-256")
        require(frozen_bindings.get("Manifests/Win64D3D11ComContracts.v1.json") == EXPECTED_COM_MANIFEST_SHA256,
                "C4 runtime policy COM-manifest binding differs from the frozen SHA-256")
        overall_disposition = str(policy.get("qualificationDisposition", ""))
        candidate_readiness = str(policy.get("candidateReadiness", ""))
        close01_gate = policy.get("qualificationEvidence", {}).get("close01Gate", {})
        require(candidate_readiness == "READY_FOR_ACCEPTANCE_AUDIT",
                "C4 runtime policy candidateReadiness is not READY_FOR_ACCEPTANCE_AUDIT")
        require(overall_disposition == "DEFER_NOT_ACCEPTED" and overall_disposition in ALLOWED_OVERALL_DISPOSITIONS,
                "C4 runtime policy qualificationDisposition must remain DEFER_NOT_ACCEPTED during CLOSE-02")
        require(close01_gate.get("candidateEvidenceExecutionAuthorized") is True,
                "C4 runtime policy does not authorize candidate evidence execution")
        require(close01_gate.get("qualificationPromotionAuthorized") is False,
                "C4 runtime policy must not authorize qualification promotion during CLOSE-02")
        stdout = Path(args.stdout_file).read_bytes()

        require(str(pe_report.get("candidate_commit", "")).lower() == args.expected_commit.lower(),
                "PE report does not bind the expected exact commit")
        require(str(pe_report.get("result", "")).startswith("PASS_TRI_0_2C_C4_ONLY"),
                "independent PE report is not a successful C4-only verification")
        require(pe_report.get("c4_probe_manifest_verified") is True,
                "independent PE report did not verify the C4 linked-probe manifest")
        require(int(pe_report.get("c4_body_count", -1)) == 136,
                "independent PE report must verify the exact 136-body C4 unit")
        require(pe_report.get("native_runtime_executed") is False,
                "PE-only verifier report must not claim to have executed native runtime")

        module_base = int(args.module_base, 0)
        require(module_base > 0 and module_base % 0x10000 == 0,
                "loaded image base must be a nonzero 64-KiB-aligned Windows module base")
        pe_layout = parse_pe_layout(pe_bytes)
        sections = pe_layout["sections"]
        require(module_base >= 0x100000000, "loaded PE module base is outside the 64-bit user address space")

        frame = parse_stdout_export(stdout)
        records = validate_binary_frame(frame)
        mutation_results = test_adversarial_mutations(frame)
        mutation_results.update(test_pointer_normalization_aslr())
        canonical_records, normalization = validate_runtime_records(
            frame, records, frame_manifest, com_manifest, module_base, sections
        )
        canonical_json = json.dumps(canonical_records, sort_keys=True, separators=(",", ":")).encode("utf-8")
        report = {
            "schema": "sharnou.native.tri02c-c4-runtime-probe-report.v1",
            "result": "PASS_C4_RUNTIME_TRACE_AUDIT_ONLY",
            "candidate_commit": args.expected_commit.lower(),
            "stageDisposition": "PASS_C4_RUNTIME_TRACE_AUDIT_ONLY",
            "qualificationScope": "BOUNDED_SIMULATED_COM_DISPATCH_AND_FRAME_TRACE_ONLY",
            "candidateReadiness": candidate_readiness,
            "candidateEvidenceExecutionAuthorized": close01_gate.get("candidateEvidenceExecutionAuthorized") is True,
            "qualificationPromotionAuthorized": close01_gate.get("qualificationPromotionAuthorized") is True,
            "qualificationDisposition": overall_disposition,
            "nativeRuntimeExecuted": True,
            "realDirect3DExecution": False,
            "frame_size_bytes": FRAME_SIZE,
            "frame_sha256": sha256(frame),
            "stdout_sha256": sha256(stdout),
            "trace_header": {
                "offset": TRACE_HEADER_OFFSET,
                "size_bytes": TRACE_HEADER_SIZE,
                "format": "<QII",
                "magic_ascii": "SHC4TRAC",
                "capacity": 128,
                "cursor": RECORD_COUNT,
            },
            "trace_records": {
                "record_size_bytes": RECORD_SIZE,
                "record_count": len(records),
                "first_sequence": 0,
                "last_sequence": RECORD_COUNT - 1,
                "contract_method_count": 26,
                "terminal_duplicate_clear_state": True,
            },
            "diagnostics": {
                "dropped_record_counter": 0,
                "corrupt_refcount_errors": 0,
                "refcount_saturation_errors": 0,
                "zero_tail_offset": ZERO_TAIL_START,
                "zero_tail_size_bytes": ZERO_TAIL_END - ZERO_TAIL_START,
                "zero_tail_sha256": sha256(frame[ZERO_TAIL_START:ZERO_TAIL_END]),
            },
            "guid_match_records": [0, 4],
            "adversarial_mutations": mutation_results,
            "normalization": normalization,
            "canonical_records_sha256": sha256(canonical_json),
            "canonical_records": canonical_records,
            "pe_report_sha256": sha256(Path(args.pe_report).read_bytes()),
            "pe_sha256": sha256(pe_bytes),
            "source_frame_manifest_sha256": sha256(Path(args.frame_manifest).read_bytes()),
            "source_com_manifest_sha256": sha256(Path(args.com_manifest).read_bytes()),
            "source_policy_sha256": sha256(policy_bytes),
        }
        Path(args.report).parent.mkdir(parents=True, exist_ok=True)
        Path(args.report).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        sys.stdout.write(json.dumps({
            "result": report["result"],
            "candidate_commit": report["candidate_commit"],
            "record_count": report["trace_records"]["record_count"],
            "stageDisposition": report["stageDisposition"],
            "canonical_records_sha256": report["canonical_records_sha256"],
            "candidateReadiness": report["candidateReadiness"],
            "candidateEvidenceExecutionAuthorized": report["candidateEvidenceExecutionAuthorized"],
            "qualificationPromotionAuthorized": report["qualificationPromotionAuthorized"],
            "qualificationDisposition": report["qualificationDisposition"],
        }, sort_keys=True) + "\n")
        return 0
    except (OSError, ValueError, KeyError, TypeError, struct.error, VerificationError) as exc:
        sys.stderr.write("C4_RUNTIME_VERIFY_REJECT: " + str(exc) + "\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
