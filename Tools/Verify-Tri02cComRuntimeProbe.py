#!/usr/bin/env python3
"""Independent verifier for the TRI-0.2C C4 native runtime trace and live .data snapshot.

Standard-library only. This tool verifies the raw PE, the process-memory snapshot,
the complete 26-record SHC4REC1 trace, the frame/vtable/GUID layout, Map/Unmap
state, pipeline replacement/ClearState deltas, diagnostic counters, and the
zero-tail invariant. It does not treat the Windows harness report as the source
of truth for frame or trace values; those are decoded from the captured bytes.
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


FRAME_BYTES = 27040
DATA_BYTES = 27044
TRACE_HEADER_OFFSET = 4032
TRACE_RING_OFFSET = 4048
TRACE_RECORD_BYTES = 176
TRACE_CAPACITY = 128
TRACE_COUNT = 26
TRACE_MAGIC = b"SHC4TRAC"
RECORD_MAGIC = b"SHC4REC1"
ZERO_TAIL_START = 26980
ZERO_TAIL_END = 27040
MAX_REFCOUNT = 0xFFFFFFFE
PIPELINE_SLOTS = 7


class VerificationError(Exception):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerificationError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_json(path: Path, label: str) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise VerificationError(f"{label}: cannot read valid JSON: {exc}") from exc
    require(isinstance(value, dict), f"{label}: root must be a JSON object")
    return value


def u16(data: bytes, offset: int) -> int:
    require(0 <= offset <= len(data) - 2, f"u16 read escapes image at 0x{offset:X}")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    require(0 <= offset <= len(data) - 4, f"u32 read escapes image at 0x{offset:X}")
    return struct.unpack_from("<I", data, offset)[0]


def u64(data: bytes, offset: int) -> int:
    require(0 <= offset <= len(data) - 8, f"u64 read escapes image at 0x{offset:X}")
    return struct.unpack_from("<Q", data, offset)[0]


def parse_pe(path: Path) -> tuple[bytes, dict[str, dict[str, int]], int]:
    image = path.read_bytes()
    require(len(image) >= 0x200, "PE image is too small")
    require(image[:2] == b"MZ", "PE image lacks the DOS MZ signature")
    pe = u32(image, 0x3C)
    require(pe + 24 <= len(image), "PE header escapes image")
    require(image[pe:pe + 4] == b"PE\x00\x00", "PE signature is invalid")
    require(u16(image, pe + 4) == 0x8664, "PE machine is not AMD64")
    section_count = u16(image, pe + 6)
    optional_size = u16(image, pe + 20)
    optional = pe + 24
    require(u16(image, optional) == 0x020B, "PE optional header is not PE32+")
    image_base = u64(image, optional + 24)
    section_table = optional + optional_size
    require(section_table + section_count * 40 <= len(image), "PE section table escapes image")
    sections: dict[str, dict[str, int]] = {}
    for index in range(section_count):
        header = section_table + index * 40
        name = image[header:header + 8].split(b"\x00", 1)[0].decode("ascii", errors="strict")
        require(name not in sections, f"PE has duplicate section {name!r}")
        sections[name] = {
            "virtual_size": u32(image, header + 8),
            "rva": u32(image, header + 12),
            "raw_size": u32(image, header + 16),
            "raw_pointer": u32(image, header + 20),
            "characteristics": u32(image, header + 36),
        }
    for required_name in (".text", ".rdata", ".data", ".idata", ".reloc", ".pdata", ".xdata"):
        require(required_name in sections, f"PE is missing required C4 section {required_name}")
    data_section = sections[".data"]
    require(data_section["virtual_size"] == DATA_BYTES,
            f".data virtual size must be {DATA_BYTES}, got {data_section['virtual_size']}")
    require(data_section["raw_size"] >= DATA_BYTES, ".data raw extent is shorter than the complete C4 frame")
    flags = data_section["characteristics"]
    require((flags & 0xC0000040) == 0xC0000040,
            ".data does not have initialized/read/write section characteristics")
    require((flags & 0x20000000) == 0, ".data must not be executable")
    return image, sections, image_base


def section_raw_bytes(image: bytes, section: dict[str, int], offset: int, size: int, label: str) -> bytes:
    require(offset >= 0 and size >= 0 and offset + size <= section["raw_size"],
            f"{label}: requested range escapes section raw size")
    start = section["raw_pointer"] + offset
    require(start + size <= len(image), f"{label}: requested bytes escape PE image")
    return image[start:start + size]


def check_source_contract(source: str, interfaces: list[dict[str, Any]]) -> None:
    required = [
        "c4_probe_init_frame();",
        "c4_probe_fixture_ptr(0)",
        "c4_probe_fixture_ptr(1)",
        "c4_probe_fixture_ptr(2)",
        "c4_probe_trace_header()",
        "c4_probe_diag_counters()",
        "dump_struct(trace_header);",
        "dump_struct(diag_counters);",
        'Log("SHARNOU_C4_RUNTIME_READY");',
        "while (1) { }",
    ]
    for token in required:
        require(token in source, f"runtime .sharnou fixture is missing required source operation: {token}")
    for interface in interfaces:
        type_name = str(interface["interface"])
        require(f"c4_probe_view<{type_name}>()" in source,
                f"runtime .sharnou fixture does not materialize C4 view {type_name}")
        require(f"c4_probe_set_hresult_mode<{type_name}>" in source,
                f"runtime .sharnou fixture does not set HRESULT mode for {type_name}")
    require(source.count("c4_probe_fixture_ptr(") == 3,
            "runtime fixture must contain exactly three compile-time fixture-pointer requests")


def check_c4_manifest(manifest: dict[str, Any]) -> None:
    require(str(manifest.get("schema", "")) == "sharnou.native.tri02c-c4-linked-probe-manifest.v1",
            "linked C4 manifest schema mismatch")
    require(str(manifest.get("qualificationDisposition", "")) == "DEFER_NOT_ACCEPTED",
            "linked C4 manifest must preserve DEFER_NOT_ACCEPTED")
    inventory = manifest.get("bodyInventory", {})
    require(int(inventory.get("runtimeFunctions", -1)) == 136,
            "linked C4 manifest must inventory exactly 136 runtime bodies")
    require(len(manifest.get("bodies", [])) == 136,
            "linked C4 manifest body array must contain exactly 136 entries")
    require(int(manifest.get("codeLengthBytes", -1)) == 7848,
            "linked C4 code unit must remain exactly 7,848 bytes")
    unwind = manifest.get("unwind", {})
    require(int(unwind.get("total_xdata_bytes", -1)) == 552,
            "linked C4 manifest must preserve the 552-byte xdata contract")
    require(int(unwind.get("pdataRuntimeFunctionCount", -1)) == 136,
            "linked C4 manifest must preserve the 136-entry C4 pdata contract")


def check_layout(frame_manifest: dict[str, Any],
                 policy: dict[str, Any],
                 contracts: dict[str, Any],
                 snapshot: bytes,
                 runtime: dict[str, Any],
                 sections: dict[str, dict[str, int]],
                 image_base: int,
                 image: bytes,
                 c4_manifest: dict[str, Any]) -> tuple[list[dict[str, Any]], dict[str, int]]:
    frame = frame_manifest.get("frame", {})
    require(int(frame.get("totalSizeBytes", -1)) == FRAME_BYTES,
            "frame manifest total size must be 27,040 bytes")
    require(int(frame.get("alignmentBytes", -1)) == 16, "frame alignment must remain 16 bytes")
    regions = {str(r["name"]): r for r in frame.get("regions", [])}
    expected_regions = {
        "object_headers": (0, 1792),
        "vtable_storage": (1792, 2240),
        "trace_header": (4032, 16),
        "trace_ring": (4048, 22528),
        "mapped_subresource_cell": (26576, 16),
        "io_scratch": (26592, 32),
        "guid_table": (26624, 256),
        "pipeline_table": (26880, 56),
        "dropped_record_counter": (26936, 4),
        "corrupt_refcount_errors": (26940, 4),
        "refcount_saturation_errors": (26944, 4),
        "zero_padding": (26948, 92),
    }
    for name, (offset, size) in expected_regions.items():
        require(name in regions, f"frame manifest is missing region {name}")
        actual = regions[name]
        require(int(actual["offsetBytes"]) == offset and int(actual["sizeBytes"]) == size,
                f"frame region {name} layout changed")
    trace_contract = frame_manifest.get("trace", {})
    trace_header_contract = trace_contract.get("header", {})
    trace_record_contract = trace_contract.get("record", {})
    require(str(trace_header_contract.get("magicAscii", "")) == TRACE_MAGIC.decode("ascii") and
            int(trace_header_contract.get("capacity", -1)) == TRACE_CAPACITY and
            int(trace_header_contract.get("cursorOffsetBytes", -1)) == 12,
            "frame-manifest trace-header contract mismatch")
    require(str(trace_record_contract.get("magicAscii", "")) == RECORD_MAGIC.decode("ascii") and
            int(trace_record_contract.get("sizeBytes", -1)) == TRACE_RECORD_BYTES and
            str(trace_record_contract.get("magicPublication", "")) == "write_last_after_SFENCE",
            "frame-manifest SHC4REC1 publication/size contract mismatch")

    require(len(snapshot) == DATA_BYTES,
            f"live .data snapshot must be {DATA_BYTES} bytes (frame plus init-state dword), got {len(snapshot)}")
    frame_bytes = snapshot[:FRAME_BYTES]
    require(u32(snapshot, FRAME_BYTES) == 2, "C4 initialization state is not READY=2")

    trace = frame_bytes[TRACE_HEADER_OFFSET:TRACE_HEADER_OFFSET + 16]
    require(trace[:8] == TRACE_MAGIC, "live trace header magic is not SHC4TRAC")
    capacity, cursor = struct.unpack_from("<II", trace, 8)
    require(capacity == TRACE_CAPACITY, f"trace capacity must be 128, got {capacity}")
    require(cursor == TRACE_COUNT, f"trace cursor must be exactly 26, got {cursor}")

    for offset, name in ((26936, "dropped_record_counter"),
                         (26940, "corrupt_refcount_errors"),
                         (26944, "refcount_saturation_errors")):
        value = u32(frame_bytes, offset)
        require(value == 0, f"{name} must remain zero, got {value}")
    require(frame_bytes[26948:FRAME_BYTES] == bytes(FRAME_BYTES - 26948),
            "C4 zero-padding and 60-byte zero-tail region contains nonzero bytes")
    require(frame_bytes[ZERO_TAIL_START:ZERO_TAIL_END] == bytes(60),
            "C4 final 60-byte zero tail is not all zero")

    # The Map lease must be fully released by Unmap before the snapshot.
    context = next((x for x in frame_manifest["codeUnit"]["interfaces"]
                    if str(x["interface"]) == "ID3D11DeviceContext"), None)
    require(context is not None, "frame manifest has no ID3D11DeviceContext view")
    context_header = int(context["headerOffsetBytes"])
    require(u32(frame_bytes, context_header + 64) == 0,
            "Map lease state was not returned to IDLE after Unmap")
    require(u32(frame_bytes, context_header + 68) == 0,
            "Map lease flags were not cleared after Unmap")
    require(u64(frame_bytes, context_header + 72) == 0,
            "Map resource pointer was not cleared after Unmap")

    # The seven pointer-bearing pipeline slots must be empty after ClearState.
    pipeline = frame_bytes[26880:26880 + PIPELINE_SLOTS * 8]
    require(pipeline == bytes(PIPELINE_SLOTS * 8),
            "ClearState did not empty all seven pipeline-held pointer slots")
    require(u32(frame_bytes, context_header + 16) == 0,
            "ClearState did not return the context header pipeline_held_count to zero")

    interfaces = list(frame_manifest["codeUnit"]["interfaces"])
    require(len(interfaces) == 16, "frame manifest must define exactly 16 interface views")
    view_by_name = {str(x["interface"]): x for x in interfaces}
    require(len(view_by_name) == 16, "duplicate interface view names in frame manifest")
    require(sorted(int(x["viewId"]) for x in interfaces) == list(range(1, 17)),
            "C4 interface view IDs must be the contiguous range 1..16")

    # Every object header must point at its own frame-resident vtable and carry
    # its immutable view ID. Every one of the 280 vtable cells must target .text.
    text = sections[".text"]
    text_start = image_base + text["rva"]
    text_end = text_start + text["virtual_size"]
    total_cells = 0
    for view in interfaces:
        view_id = int(view["viewId"])
        header = int(view["headerOffsetBytes"])
        vtable_offset = int(view["vtableOffsetBytes"])
        require(u64(frame_bytes, header) == int(runtime["frame_base"]) + vtable_offset,
                f"{view['interface']}: object header does not point to its frame vtable")
        require(u32(frame_bytes, header + 8) == view_id,
                f"{view['interface']}: object header view ID mismatch")
        cells = list(view.get("cells", []))
        require(len(cells) == int(view["vtableCellCount"]),
                f"{view['interface']}: vtable cell inventory count mismatch")
        for cell in cells:
            slot = int(cell["slot"])
            target = u64(frame_bytes, vtable_offset + slot * 8)
            require(text_start <= target < text_end,
                    f"{view['interface']} vtable slot {slot} points outside .text")
            total_cells += 1
    require(total_cells == 280, f"expected 280 frame vtable cells, found {total_cells}")

    # The frame GUID table uses Windows GUID byte order.
    guid_table = frame_bytes[26624:26624 + 256]
    for view in interfaces:
        view_id = int(view["viewId"])
        expected_guid = uuid.UUID(str(view["iid"])).bytes_le
        actual_guid = guid_table[(view_id - 1) * 16:view_id * 16]
        require(actual_guid == expected_guid,
                f"{view['interface']}: live frame GUID differs from manifest")

    methods = list(contracts.get("methods", []))
    require(len(methods) == 26, "frozen COM manifest must contain exactly 26 methods")
    return methods, view_by_name


def check_trace(snapshot: bytes,
                methods: list[dict[str, Any]],
                view_by_name: dict[str, dict[str, Any]],
                runtime: dict[str, Any]) -> list[dict[str, Any]]:
    frame_base = int(runtime["frame_base"])
    ring = snapshot[TRACE_RING_OFFSET:TRACE_RING_OFFSET + TRACE_CAPACITY * TRACE_RECORD_BYTES]
    records: list[dict[str, Any]] = []
    runtime_calls = list(runtime.get("method_calls", []))
    require(len(runtime_calls) == TRACE_COUNT,
            f"native harness must report exactly 26 thunk invocations, got {len(runtime_calls)}")
    require(len(methods) == TRACE_COUNT, "frozen method count changed")

    fixture_addresses = runtime.get("fixture_addresses", {})
    require(set(fixture_addresses) == {"fixture_0", "fixture_1", "fixture_2"},
            "runtime harness must report exactly fixture IDs 0, 1, and 2")
    fixture_0 = int(fixture_addresses["fixture_0"])
    fixture_1 = int(fixture_addresses["fixture_1"])
    fixture_2 = int(fixture_addresses["fixture_2"])
    require(fixture_0 > 0 and fixture_1 == fixture_0 + 16 and fixture_2 == fixture_0 + 32,
            "runtime fixture-pointer table must preserve the +16/+32/+48 .rdata bundle offsets")
    pipeline_counts = {
        1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 0, 8: 0, 9: 0, 10: 0, 11: 0,
        12: 1, 13: 2, 14: 3, 15: 3, 16: 3, 17: 3, 18: 4, 19: 5, 20: 6,
        21: 6, 22: 7, 23: 7, 24: 7, 25: 7, 26: 0,
    }

    for index, method in enumerate(methods):
        ordinal = index + 1
        start = index * TRACE_RECORD_BYTES
        record = ring[start:start + TRACE_RECORD_BYTES]
        require(len(record) == TRACE_RECORD_BYTES, f"trace record {ordinal} is truncated")
        require(record[:8] == RECORD_MAGIC, f"trace record {ordinal} magic mismatch")
        seq, view_id, vtable_slot, return_value = struct.unpack_from("<IIII", record, 8)
        require(seq == index, f"trace sequence must be zero-based and contiguous at index {index}; got {seq}")
        interface = str(method["interface"])
        expected_view = view_by_name[interface]
        expected_view_id = int(expected_view["viewId"])
        require(view_id == expected_view_id,
                f"record {ordinal} receiver view mismatch: expected {expected_view_id}, got {view_id}")
        require(vtable_slot == int(method["slot"]),
                f"record {ordinal} vtable slot mismatch for {method['contractId']}")

        if ordinal == 9:
            require(u64(record, 48) == fixture_0, "CreateInputLayout did not receive fixture ID 0")
        elif ordinal == 10:
            require(u64(record, 32) == fixture_1, "CreateVertexShader did not receive fixture ID 1")
        elif ordinal == 11:
            require(u64(record, 32) == fixture_2, "CreatePixelShader did not receive fixture ID 2")
        elif ordinal == 25:
            require(u64(record, 40) == fixture_2, "ClearRenderTargetView did not receive fixture ID 2")
        this_ptr = u64(record, 24)
        expected_this = frame_base + int(expected_view["headerOffsetBytes"])
        require(this_ptr == expected_this,
                f"record {ordinal} this pointer does not reference the expected C4 view header")

        result_type = str(method.get("return", {}).get("type", ""))
        if result_type in ("HRESULT", "void"):
            require(return_value == 0,
                    f"{method['contractId']} returned 0x{return_value:08X}, expected success")
        else:
            require(1 <= return_value <= MAX_REFCOUNT,
                    f"{method['contractId']} returned an out-of-range reference count")

        before = u32(record, 108)
        after = u32(record, 112)
        expected_refcounts = [
            (1, 2), (2, 3), (3, 2), (2, 2), (2, 3), (3, 4), (4, 5), (5, 6),
            (6, 7), (7, 8), (8, 9), (9, 10), (10, 11), (11, 12), (12, 12),
            (12, 12), (12, 12), (12, 13), (13, 14), (14, 15), (15, 15),
            (15, 16), (16, 16), (16, 16), (16, 16), (16, 9),
        ]
        expected_before, expected_after = expected_refcounts[index]
        require(before == expected_before and after == expected_after,
                f"{method['contractId']} refcount trace mismatch: expected {expected_before}->{expected_after}, got {before}->{after}")
        for label, count in (("before", before), ("after", after)):
            require(1 <= count <= MAX_REFCOUNT,
                    f"{method['contractId']} ref_count_{label} is outside 1..0xFFFFFFFE")
        if method["name"] == "AddRef":
            require(return_value == after,
                    "IUnknown.AddRef return value differs from the recorded bounded count")
        elif method["name"] == "Release":
            require(return_value == after,
                    "IUnknown.Release return value differs from the recorded bounded count")

        held = u32(record, 116)
        require(held == pipeline_counts[ordinal],
                f"record {ordinal} pipeline occupancy delta mismatch: expected {pipeline_counts[ordinal]}, got {held}")

        if method["name"] == "QueryInterface":
            expected_iid = uuid.UUID("48570b85-d1ee-4fcd-a250-eb350722b037").bytes_le
            require(record[88:104] == expected_iid, "QueryInterface trace did not capture the ID3D11Buffer IID")
            require(u32(record, 104) == 1, "QueryInterface trace did not report a matching registered IID")
        elif method["name"] == "GetBuffer":
            expected_iid = uuid.UUID("6f15aaf2-d208-4e89-9ab4-489535d34f9c").bytes_le
            require(record[88:104] == expected_iid, "GetBuffer trace did not capture the ID3D11Texture2D IID")
            require(u32(record, 104) == 1, "GetBuffer trace did not report a matching registered IID")

        if method["name"] == "Map":
            resource_ptr = u64(record, 120)
            require(resource_ptr == frame_base + int(view_by_name["ID3D11Buffer"]["headerOffsetBytes"]),
                    "Map trace resource pointer differs from the ID3D11Buffer view")
            require(u32(record, 128) == 0, "Map subresource must be zero")
            require(u32(record, 132) == 1, "Map trace must publish ACTIVE lease state")
            require(u64(record, 136) == frame_base + 26592,
                    "Map trace pData does not reference the frame-owned I/O scratch region")
            require(u32(record, 144) == 16 and u32(record, 148) == 16,
                    "Map trace row/depth pitch must both equal 16 bytes")

        require(record[152:176] == bytes(24),
                f"trace record {ordinal} reserved bytes 152..175 are not zero")

        records.append({
            "ordinal": ordinal,
            "contract_id": str(method["contractId"]),
            "interface": interface,
            "view_id": view_id,
            "vtable_slot": vtable_slot,
            "return_value": return_value,
            "ref_count_before": before,
            "ref_count_after": after,
            "pipeline_held_count": held,
        })

    # The unused 102-record tail of the ring remains zero, proving no overwrite,
    # cursor wrap, stale trace record, or out-of-capacity publication occurred.
    unused_start = TRACE_COUNT * TRACE_RECORD_BYTES
    require(ring[unused_start:] == bytes(len(ring) - unused_start),
            "unused C4 trace-ring records were modified")
    return records


def check_output_cells(snapshot: bytes,
                       runtime: dict[str, Any],
                       view_by_name: dict[str, dict[str, Any]],
                       records: list[dict[str, Any]]) -> dict[str, Any]:
    outputs = runtime.get("output_cells", {})
    expected = {
        "query_interface": ("ID3D11Buffer", 1),
        "get_buffer": ("ID3D11Texture2D", 5),
        "create_buffer": ("ID3D11Buffer", 6),
        "create_texture2d": ("ID3D11Texture2D", 7),
        "create_rtv": ("ID3D11RenderTargetView", 8),
        "create_input_layout": ("ID3D11InputLayout", 9),
        "create_vertex_shader": ("ID3D11VertexShader", 10),
        "create_pixel_shader": ("ID3D11PixelShader", 11),
    }
    require(set(outputs) == set(expected),
            "runtime harness output-cell set differs from the eight frozen COM out contracts")
    checked: dict[str, Any] = {}
    for key, (interface, ordinal) in expected.items():
        value = outputs[key]
        cell_address = int(value["cell_address"])
        returned_pointer = int(value["returned_pointer"])
        view = view_by_name[interface]
        expected_pointer = int(runtime["frame_base"]) + int(view["headerOffsetBytes"])
        require(returned_pointer == expected_pointer,
                f"{key}: COM out cell received an unexpected interface-view pointer")
        require(cell_address > 0, f"{key}: caller-owned COM out cell address is null")
        trace_record = snapshot[TRACE_RING_OFFSET + (ordinal - 1) * TRACE_RECORD_BYTES:
                                TRACE_RING_OFFSET + ordinal * TRACE_RECORD_BYTES]
        require(u64(trace_record, 72) == cell_address,
                f"{key}: SHC4REC1 com_out_cell_ptr does not match the caller-owned cell")
        require(u64(trace_record, 80) == returned_pointer,
                f"{key}: SHC4REC1 com_out_written_ptr does not match the written interface pointer")
        checked[key] = {
            "contract_ordinal": ordinal,
            "cell_address": cell_address,
            "returned_pointer": returned_pointer,
            "expected_view": interface,
        }
    return checked


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pe", required=True, type=Path)
    parser.add_argument("--snapshot", required=True, type=Path)
    parser.add_argument("--runtime-report", required=True, type=Path)
    parser.add_argument("--stdout-dump", required=True, type=Path)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--frame-manifest", required=True, type=Path)
    parser.add_argument("--policy", required=True, type=Path)
    parser.add_argument("--com-manifest", required=True, type=Path)
    parser.add_argument("--c4-probe-manifest", required=True, type=Path)
    parser.add_argument("--expected-commit", required=True)
    parser.add_argument("--report", required=True, type=Path)
    args = parser.parse_args()

    try:
        expected_commit = args.expected_commit.lower()
        require(len(expected_commit) == 40 and all(c in "0123456789abcdef" for c in expected_commit),
                "expected commit must be a full 40-character SHA-1")

        runtime = load_json(args.runtime_report, "runtime harness report")
        frame_manifest = load_json(args.frame_manifest, "C4 frame manifest")
        policy = load_json(args.policy, "C4 policy")
        contracts = load_json(args.com_manifest, "Win64 COM manifest")
        c4_manifest = load_json(args.c4_probe_manifest, "linked C4 probe manifest")

        require(str(runtime.get("schema", "")) == "sharnou.compiler.tri02c-c4-runtime-harness.v1",
                "runtime harness report schema mismatch")
        require(str(runtime.get("candidate_commit", "")).lower() == expected_commit,
                "runtime harness report was not produced for the expected exact commit")
        require(runtime.get("native_process_started") is True and
                runtime.get("ready_marker_seen") is True and
                runtime.get("remote_thread_completed") is True and
                int(runtime.get("remote_thread_exit_code", -1)) == 0,
                "native Windows process/remote COM-call thread did not complete successfully")

        check_c4_manifest(c4_manifest)
        source_text = args.source.read_text(encoding="utf-8")
        check_source_contract(source_text, list(frame_manifest["codeUnit"]["interfaces"]))

        image, sections, image_base = parse_pe(args.pe)
        require(sha256(image) == str(runtime.get("pe_sha256", "")).lower(),
                "runtime report PE SHA-256 differs from the compiled executable")
        require(int(runtime["module_base"]) > 0, "native process module base is invalid")
        require(int(runtime["data_rva"]) == sections[".data"]["rva"],
                "runtime report .data RVA differs from the raw PE section header")
        require(int(runtime["data_size"]) == DATA_BYTES,
                "runtime report did not read the full 27,044-byte .data section")
        expected_frame_base = int(runtime["module_base"]) + sections[".data"]["rva"]
        require(int(runtime["frame_base"]) == expected_frame_base,
                "live frame pointer does not equal loaded-module base + .data RVA")

        snapshot = args.snapshot.read_bytes()
        require(sha256(snapshot) == str(runtime.get("snapshot_sha256", "")).lower(),
                "live .data snapshot SHA-256 differs from the runtime report")
        stdout_dump = args.stdout_dump.read_bytes()
        require(sha256(stdout_dump) == str(runtime.get("stdout_sha256", "")).lower(),
                "stdout dump SHA-256 differs from the runtime report")
        marker = b"SHARNOU_C4_RUNTIME_READY"
        marker_at = stdout_dump.find(marker)
        require(marker_at >= 28, "stdout did not contain header + diagnostics before the ready marker")
        require(stdout_dump[:16] == snapshot[TRACE_HEADER_OFFSET:TRACE_HEADER_OFFSET + 16],
                "dump_struct(C4_TRACE_HEADER_V1) bytes differ from live .data")
        require(stdout_dump[16:28] == snapshot[26936:26948],
                "dump_struct(C4_DIAG_COUNTERS_V1) bytes differ from live .data")

        fixture = c4_manifest["rdataFixtureBundle"]
        fixture_bytes = section_raw_bytes(
            image, sections[".rdata"], int(fixture["sectionOffsetBytes"]),
            int(fixture["sizeBytes"]), "rdata fixture bundle"
        )
        require(sha256(fixture_bytes) == str(fixture["sha256"]).lower(),
                "raw .rdata fixture bundle differs from the linked C4 manifest")

        methods, view_by_name = check_layout(
            frame_manifest, policy, contracts, snapshot, runtime,
            sections, image_base, image, c4_manifest
        )
        records = check_trace(snapshot, methods, view_by_name, runtime)
        checked_outputs = check_output_cells(snapshot, runtime, view_by_name, records)

        # Validate the actual stack-cell values observed after Map returned.
        mapped = runtime.get("mapped_output", {})
        require(int(mapped.get("p_data", -1)) == int(runtime["frame_base"]) + 26592,
                "Map output cell pData does not point into frame I/O scratch")
        require(int(mapped.get("row_pitch", -1)) == 16 and
                int(mapped.get("depth_pitch", -1)) == 16,
                "Map output cell row/depth pitches differ from the C4 Map contract")

        report = {
            "schema": "sharnou.compiler.tri02c-c4-runtime-probe-verification.v1",
            "result": "PASS_TRI_0_2C_C4_NATIVE_RUNTIME_TRACE",
            "candidate_commit": expected_commit,
            "qualificationDisposition": "DEFER_NOT_ACCEPTED",
            "pe_sha256": sha256(image),
            "snapshot_sha256": sha256(snapshot),
            "stdout_sha256": sha256(stdout_dump),
            "architecture": "AMD64",
            "image_format": "PE32+",
            "data_section": {
                "rva": sections[".data"]["rva"],
                "virtual_size_bytes": sections[".data"]["virtual_size"],
                "captured_bytes": len(snapshot),
            },
            "trace": {
                "magic": TRACE_MAGIC.decode("ascii"),
                "capacity": TRACE_CAPACITY,
                "cursor": TRACE_COUNT,
                "record_magic": RECORD_MAGIC.decode("ascii"),
                "record_size_bytes": TRACE_RECORD_BYTES,
                "verified_records": len(records),
                "sequential_indices_zero_to_25": True,
                "records": records,
            },
            "interface_views_verified": 16,
            "vtable_cells_verified": 280,
            "registered_iids_verified": 16,
            "com_out_cells_verified": checked_outputs,
            "map_unmap": {
                "map_pdata": int(mapped["p_data"]),
                "row_pitch": int(mapped["row_pitch"]),
                "depth_pitch": int(mapped["depth_pitch"]),
                "lease_returned_to_idle": True,
            },
            "pipeline": {
                "slot_count": PIPELINE_SLOTS,
                "occupancy_deltas_verified": True,
                "all_slots_empty_after_clear_state": True,
            },
            "diagnostics": {
                "dropped_record_counter": u32(snapshot, 26936),
                "corrupt_refcount_errors": u32(snapshot, 26940),
                "refcount_saturation_errors": u32(snapshot, 26944),
                "all_zero": True,
            },
            "zero_tail": {"offset": ZERO_TAIL_START, "size_bytes": 60, "all_zero": True},
            "native_runtime_executed": True,
            "independent_raw_bytes_verified": True,
        }
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({
            "result": report["result"],
            "candidate_commit": expected_commit,
            "trace_records": len(records),
            "interface_views": 16,
            "vtable_cells": 280,
            "pipeline_slots_cleared": PIPELINE_SLOTS,
            "diagnostics_zero": True,
            "zero_tail_bytes": 60,
            "qualificationDisposition": "DEFER_NOT_ACCEPTED",
            "report": str(args.report),
        }, indent=2))
        return 0
    except (VerificationError, OSError, KeyError, TypeError, ValueError, struct.error) as exc:
        print(f"C4_RUNTIME_VERIFY_REJECT: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
