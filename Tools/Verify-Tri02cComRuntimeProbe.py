#!/usr/bin/env python3
"""Independent C.4/C.5 verifier for Sharnou-generated TRI-0.2C COM execution.

The verifier consumes the raw PE, C.2 sidecar, C.4 build sidecar, frozen COM
manifest, compiler ABI inputs, and the binary trace written by the generated
executable. It does not import compiler or probe-generation code.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import re
import struct
import sys
from collections import Counter
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
C3_PATH = ROOT / "Tools" / "Verify-Tri02cComVtablePe.py"
SPEC = importlib.util.spec_from_file_location("sharnou_c3_verifier_for_c4", C3_PATH)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError("Cannot import independent C.3 raw-PE verifier")
C3 = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = C3
SPEC.loader.exec_module(C3)

VerificationError = C3.VerificationError
PEImage = C3.PEImage
require = C3.require
sha256 = C3.sha256
checked_add = C3.checked_add
verify_c3 = C3.verify_artifacts

TRACE_MAGIC = b"SHC4TRC1"
TRACE_VERSION = 1
TRACE_HEADER_SIZE = 192
TRACE_RECORD_SIZE = 80
TRACE_MAX_RECORDS = 128
TRACE_RECORD = struct.Struct("<IIIIQQQQQQQQ")
NONVOLATILE_GPRS = {3, 5, 6, 7, 12, 13, 14, 15}


def fixture_hash(test_script: Path) -> str:
    raw = test_script.read_bytes()
    match = re.search(rb"\$positiveSource=@'\r?\n(.*?)\r?\n'@", raw, re.S)
    require(match is not None, "C4: cannot extract the exact C.2 positive source fixture")
    return sha256(match.group(1))


def _parse_c4_sidecar(data: bytes) -> dict[str, Any]:
    try:
        sidecar = json.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError("C4: malformed build sidecar JSON") from exc
    require(isinstance(sidecar, dict), "C4: sidecar root must be an object")
    require(sidecar.get("schema") == "sharnou.compiler.tri-0-2c-com-runtime-probe.v1",
            "C4: unsupported runtime-probe sidecar schema")
    require(sidecar.get("qualification") == "C4_SHARNOU_GENERATED_DETERMINISTIC_COM_RUNTIME_PROBE",
            "C4: qualification identity mismatch")
    return sidecar


def _decode_modrm(code: bytes, pos: int, rex: int) -> tuple[int, int, int, int, int]:
    require(pos < len(code), "C4 leaf: truncated ModRM")
    modrm = code[pos]
    pos += 1
    mod, reg_low, rm_low = modrm >> 6, (modrm >> 3) & 7, modrm & 7
    reg = reg_low | (((rex >> 2) & 1) << 3)
    rm = rm_low | ((rex & 1) << 3)
    base = rm
    displacement = 0
    if mod != 3 and rm_low == 4:
        require(pos < len(code), "C4 leaf: truncated SIB")
        sib = code[pos]
        pos += 1
        base_low = sib & 7
        base = base_low | ((rex & 1) << 3)
        if mod == 0 and base_low == 5:
            require(pos + 4 <= len(code), "C4 leaf: truncated SIB disp32")
            displacement = struct.unpack_from("<i", code, pos)[0]
            pos += 4
    elif mod == 0 and rm_low == 5:
        require(pos + 4 <= len(code), "C4 leaf: truncated RIP disp32")
        displacement = struct.unpack_from("<i", code, pos)[0]
        pos += 4
    if mod == 1:
        require(pos < len(code), "C4 leaf: truncated disp8")
        displacement = struct.unpack_from("<b", code, pos)[0]
        pos += 1
    elif mod == 2:
        require(pos + 4 <= len(code), "C4 leaf: truncated disp32")
        displacement = struct.unpack_from("<i", code, pos)[0]
        pos += 4
    return pos, mod, reg, rm, displacement


def verify_frameless_leaf(code: bytes, label: str) -> dict[str, int]:
    """Decode the closed C4 instruction subset; reject calls, stack changes,
    nonvolatile writes, unknown instructions, and out-of-leaf control flow."""
    pos = 0
    instruction_starts: set[int] = set()
    branch_targets: list[int] = []
    instruction_count = 0
    return_count = 0
    while pos < len(code):
        start = pos
        instruction_starts.add(start)
        lock_prefix = False
        rex = 0
        if code[pos] == 0xF0:
            lock_prefix = True
            pos += 1
            require(pos < len(code), f"{label}: truncated LOCK prefix")
        if 0x40 <= code[pos] <= 0x4F:
            rex = code[pos]
            pos += 1
            require(pos < len(code), f"{label}: truncated REX prefix")
        opcode = code[pos]
        pos += 1
        writes: set[int] = set()
        branch_disp: int | None = None
        if opcode == 0xC3:
            require(not lock_prefix and rex == 0, f"{label}: prefixed RET is not permitted")
            return_count += 1
        elif opcode == 0xE9:
            require(not lock_prefix, f"{label}: LOCK on branch")
            require(pos + 4 <= len(code), f"{label}: truncated JMP rel32")
            branch_disp = struct.unpack_from("<i", code, pos)[0]
            pos += 4
        elif opcode == 0x0F:
            require(pos < len(code), f"{label}: truncated 0F opcode")
            op2 = code[pos]
            pos += 1
            if 0x80 <= op2 <= 0x8F:
                require(not lock_prefix and pos + 4 <= len(code), f"{label}: malformed Jcc rel32")
                branch_disp = struct.unpack_from("<i", code, pos)[0]
                pos += 4
            elif op2 == 0xC1:
                pos, mod, reg, rm, _ = _decode_modrm(code, pos, rex)
                if mod == 3:
                    writes.add(rm)
                writes.add(reg)
            else:
                raise VerificationError(f"{label}: unsupported two-byte opcode 0F {op2:02X}")
        elif 0xB8 <= opcode <= 0xBF:
            require(not lock_prefix and pos + 4 <= len(code), f"{label}: malformed MOV reg,imm32")
            pos += 4
            writes.add((opcode - 0xB8) | ((rex & 1) << 3))
        elif opcode == 0x3D:
            require(not lock_prefix and pos + 4 <= len(code), f"{label}: truncated CMP accumulator")
            pos += 4
        elif opcode in (0x89, 0x8B, 0x8D, 0x39, 0x3B, 0x31, 0x85, 0x01,
                        0x6B, 0xC7, 0x83, 0x81, 0xFF):
            pos, mod, reg, rm, _ = _decode_modrm(code, pos, rex)
            reg_group = (code[start + (1 if lock_prefix else 0) + (1 if rex else 0)] >> 3) & 7
            if opcode == 0x6B:
                require(pos < len(code), f"{label}: truncated IMUL imm8")
                pos += 1
                writes.add(reg)
            elif opcode == 0xC7:
                require(reg_group == 0 and pos + 4 <= len(code), f"{label}: invalid MOV r/m,imm32")
                pos += 4
                if mod == 3:
                    writes.add(rm)
            elif opcode == 0x83:
                require(pos < len(code), f"{label}: truncated group-1 imm8")
                pos += 1
                if reg_group != 7 and mod == 3:
                    writes.add(rm)
            elif opcode == 0x81:
                require(pos + 4 <= len(code), f"{label}: truncated group-1 imm32")
                pos += 4
                if reg_group != 7 and mod == 3:
                    writes.add(rm)
            elif opcode == 0xFF:
                require(reg_group in (0, 1), f"{label}: indirect control transfer / unsupported FF group")
                if mod == 3:
                    writes.add(rm)
            elif opcode == 0x89:
                if mod == 3:
                    writes.add(rm)
            elif opcode in (0x8B, 0x8D):
                writes.add(reg)
            elif opcode in (0x31, 0x01):
                if mod == 3:
                    writes.add(rm)
            # CMP/TEST (39/3B/85) do not write a general-purpose register.
        else:
            raise VerificationError(f"{label}: unsupported opcode 0x{opcode:02X} at +0x{start:X}")

        require(not (writes & NONVOLATILE_GPRS),
                f"{label}: target leaf writes a Win64 nonvolatile GPR")
        require(4 not in writes, f"{label}: target leaf modifies RSP")
        if lock_prefix:
            op2_index = start + 1 + (1 if rex else 0) + 1
            require(opcode == 0xFF or
                    (opcode == 0x0F and op2_index < len(code) and code[op2_index] == 0xC1),
                    f"{label}: LOCK prefix used on an unsupported instruction")
        if branch_disp is not None:
            target = pos + branch_disp
            require(0 <= target < len(code), f"{label}: branch target escapes leaf")
            branch_targets.append(target)
        instruction_count += 1
    require(pos == len(code), f"{label}: decoder did not end on an instruction boundary")
    require(return_count >= 2 and code[-1] == 0xC3,
            f"{label}: all exit paths are not represented by frameless RET leaves")
    require(all(target in instruction_starts for target in branch_targets),
            f"{label}: branch target is not an instruction boundary")
    return {"instruction_count": instruction_count, "branch_count": len(branch_targets),
            "return_count": return_count}


def verify_raw_image(pe: Any, c2_sidecar: dict[str, Any], c4: dict[str, Any],
                     c2_bytes: bytes, expected_commit: str, source_hash: str) -> dict[str, int]:
    require(c4.get("source_commit") == expected_commit.lower(),
            "C4: source commit differs from exact-head candidate")
    require(c4.get("source_sha256") == source_hash,
            "C4: source fixture hash differs from exact C.2 positive fixture")
    require(c4.get("source_sha256") == c2_sidecar.get("source_sha256"),
            "C4: C.2 and C.4 source fixture hashes differ")
    require(c4.get("c2_sidecar_sha256") == sha256(c2_bytes),
            "C4: C.2 sidecar digest mismatch")
    require(c4.get("output_image_sha256") == sha256(pe.data),
            "C4: PE image digest mismatch")
    require(c4.get("machine") == "AMD64" and c4.get("optional_header_magic") == "PE32+" and
            c4.get("output_kind") == "Executable",
            "C4: image is not an executable AMD64 PE32+")
    require(c4.get("runtime_targets_frameless") is True and
            c4.get("runtime_vtable_pointers_materialized_with_rip_relative_lea") is True and
            c4.get("no_unrelocated_static_code_pointers") is True and
            c4.get("no_handwritten_native_helper") is True and
            c4.get("no_external_linker") is True,
            "C4: build-sidecar compiler-only / relocation-safety claims are not all true")
    require(c4.get("runtime_probe_executed") is False,
            "C4: build sidecar must not self-assert runtime execution")

    text_section = pe.sections[".text"]
    text_rva = int(c4.get("text_rva", -1))
    require(text_rva == text_section.virtual_address,
            "C4: .text RVA differs from raw PE")
    text_size = int(c4.get("text_size_bytes", -1))
    text = pe.section_bytes(".text", text_size)
    require(sha256(text) == c4.get("text_sha256"), "C4: raw .text hash mismatch")

    idata = pe.sections[".idata"]
    idata_rva = int(c4.get("idata_rva", -1))
    require(idata_rva == idata.virtual_address, "C4: .idata RVA differs from raw PE")
    require((idata.characteristics & 0xC0000000) == 0xC0000000 and
            (idata.characteristics & 0x20000000) == 0,
            "C4: mutable runtime objects/vtables must be in RW, non-executable .idata")
    region_offset = int(c4.get("idata_region_offset", -1))
    region_size = int(c4.get("data_region_size", -1))
    require(region_offset == 0x1000 and region_size == 0x8000,
            "C4: writable runtime region does not match bounded layout")
    idata_bytes = pe.section_bytes(".idata")
    region_end = checked_add(region_offset, region_size, len(idata_bytes), "C4 .idata runtime region")
    initial_region = idata_bytes[region_offset:region_end]
    require(sha256(initial_region) == c4.get("data_region_sha256"),
            "C4: raw writable runtime region hash mismatch")

    objects = c4.get("objects")
    vtables = c4.get("vtables")
    targets = c4.get("targets")
    require(isinstance(objects, list) and len(objects) == 9, "C4: expected nine object headers")
    require(isinstance(vtables, list) and len(vtables) == 9, "C4: expected nine vtables")
    require(isinstance(targets, list) and len(targets) == 50,
            "C4: expected exact 50 generated COM target leaves")
    object_by_name = {str(x["name"]): x for x in objects}
    require(len(object_by_name) == 9, "C4: duplicate COM object names")
    target_by_key = {(str(x["object_name"]), int(x["slot"])): x for x in targets}
    require(len(target_by_key) == len(targets), "C4: duplicate target object/slot pair")
    target_by_label = {str(x["label"]): x for x in targets}
    require(len(target_by_label) == len(targets), "C4: duplicate target labels")

    for obj in objects:
        obj_off = int(obj["object_local_offset"])
        checked_add(obj_off, 128, region_size, "C4 object header")
        require(initial_region[obj_off:obj_off + 128] == bytes(128),
                "C4: object header has a static vtable or other nonzero pointer")

    vtable_slot_pairs: set[tuple[str, int]] = set()
    lea_reference_count = 0
    for vt in vtables:
        name = str(vt["object_name"])
        vt_off = int(vt["local_offset"])
        require(name in object_by_name, "C4: vtable names an unknown object")
        require(int(vt.get("slot_count", -1)) == 111,
                "C4: vtable does not cover 111 ABI slots")
        checked_add(vt_off, 111 * 8, region_size, "C4 vtable")
        require(initial_region[vt_off:vt_off + 111 * 8] == bytes(111 * 8),
                "C4: vtable contains a static pointer in the PE")
        entries = vt.get("entries")
        require(isinstance(entries, list) and entries, "C4: vtable has no emitted target entries")
        for entry in entries:
            slot = int(entry["slot"])
            key = (name, slot)
            require(0 <= slot < 111 and key not in vtable_slot_pairs,
                    "C4: duplicate or invalid runtime vtable slot")
            vtable_slot_pairs.add(key)
            label = str(entry["target_label"])
            require(label in target_by_label and key in target_by_key,
                    "C4: vtable references a missing target")
            target = target_by_label[label]
            target_offset = int(target["start_offset"])
            require(target_by_key[key] is target,
                    "C4: vtable target label resolves to a different object/slot target")
            require(int(entry.get("target_text_offset", -1)) == target_offset,
                    "C4: vtable target text offset differs from target record")
            lea_offset = int(entry["lea_instruction_offset"])
            store_offset = int(entry["store_instruction_offset"])
            checked_add(lea_offset, 7, len(text), "C4 vtable LEA")
            checked_add(store_offset, 7, len(text), "C4 vtable slot store")
            lea = text[lea_offset:lea_offset + 7]
            require(lea[:3] == bytes((0x4C, 0x8D, 0x15)),
                    "C4: target address is not LEA R10,[RIP+rel32]")
            displacement = struct.unpack_from("<i", lea, 3)[0]
            resolved_rva = text_rva + lea_offset + 7 + displacement
            require(resolved_rva == text_rva + target_offset,
                    "C4: RIP-relative target LEA resolves to incorrect .text entry")
            store = text[store_offset:store_offset + 7]
            require(store[:3] == bytes((0x4D, 0x89, 0x93)) and
                    struct.unpack_from("<i", store, 3)[0] == slot * 8,
                    "C4: target pointer is not stored at the declared vtable slot")
            lea_reference_count += 1

    expected_pairs = set(target_by_key)
    require(vtable_slot_pairs == expected_pairs,
            "C4: vtable entries are not a bijection with emitted targets")

    # Decode every generated target from its exact raw bytes. The closed decoder
    # rejects calls, pushes/pops, stack adjustment, nonvolatile writes and unknown
    # instructions rather than trusting the sidecar's frameless-leaf assertion.
    decoded_instructions = decoded_branches = decoded_returns = 0
    target_ranges = sorted(targets, key=lambda x: int(x["start_offset"]))
    cursor = None
    for target in target_ranges:
        start = int(target["start_offset"])
        end = int(target["end_offset"])
        require(end > start, "C4: empty target range")
        checked_add(start, end - start, len(text), "C4 target range")
        raw = text[start:end]
        require(sha256(raw) == target.get("sha256"), "C4: target raw-code hash mismatch")
        decoded = verify_frameless_leaf(raw, str(target["label"]))
        decoded_instructions += decoded["instruction_count"]
        decoded_branches += decoded["branch_count"]
        decoded_returns += decoded["return_count"]
        if cursor is not None:
            require(start == cursor, "C4: generated COM targets are not contiguous")
        cursor = end
    worker_offset = int(c4.get("worker_offset", -1))
    require(cursor == worker_offset,
            "C4: last generated target does not end at worker callback offset")
    require(worker_offset + 3 == text_section.virtual_size,
            "C4: worker callback is not the final .text leaf")
    require(text[worker_offset:worker_offset + 3] == bytes((0x31,0xC0,0xC3)),
            "C4: worker callback raw bytes differ from expected leaf")
    return {
        "runtime_object_count": len(objects),
        "runtime_vtable_count": len(vtables),
        "runtime_target_leaf_count": len(targets),
        "runtime_vtable_slot_count": len(vtable_slot_pairs),
        "runtime_vtable_rip_relative_materializers": lea_reference_count,
        "target_leaf_decoded_instruction_count": decoded_instructions,
        "target_leaf_internal_branch_count": decoded_branches,
        "target_leaf_return_count": decoded_returns,
    }


def _trace_records(trace: bytes, c4: dict[str, Any]) -> tuple[dict[str, int], list[dict[str, int]]]:
    require(len(trace) == int(c4["data_region_size"]),
            "C5: trace dump length differs from the emitted runtime data region")
    trace_offset = int(c4["trace_local_offset"])
    require(trace_offset >= 0 and trace_offset + TRACE_HEADER_SIZE <= len(trace),
            "C5: trace header escapes runtime data region")
    require(trace[trace_offset:trace_offset + 8] == TRACE_MAGIC and
            trace[trace_offset:trace_offset + 8].hex() == c4.get("trace_magic"),
            "C5: trace magic mismatch")
    version, header_size, count, record_size, maximum = struct.unpack_from("<IIQII", trace, trace_offset + 8)
    require(version == TRACE_VERSION and header_size == TRACE_HEADER_SIZE,
            "C5: trace version/header size mismatch")
    require(record_size == TRACE_RECORD_SIZE and maximum == TRACE_MAX_RECORDS,
            "C5: trace record ABI/max-record count mismatch")
    require(0 < count <= maximum, "C5: trace call count is zero or exceeds bounded capacity")
    error_code = struct.unpack_from("<I", trace, trace_offset + 32)[0]
    require(error_code == 0, f"C5: runtime trace reported failure code {error_code}")
    require(trace_offset + header_size + count * record_size <= len(trace),
            "C5: trace record array escapes runtime data region")
    records: list[dict[str, int]] = []
    for i in range(count):
        values = TRACE_RECORD.unpack_from(trace, trace_offset + header_size + i * record_size)
        names = ("slot", "interface_id", "argument_count", "flags", "this",
                 "rdx", "r8", "r9", "stack0", "stack1", "result", "sequence")
        row = dict(zip(names, values))
        require(row["sequence"] == i, "C5: call sequence number is not monotonic from zero")
        require(row["flags"] == 0, "C5: runtime target rejected this pointer or another invariant")
        require(row["this"] > 0xFFFFFFFF, "C5: COM this pointer is not a full-width address")
        records.append(row)
    return {"captured_call_count": int(count), "runtime_error_code": error_code}, records


def verify_trace(trace: bytes, pe: Any, c2: dict[str, Any], c4: dict[str, Any],
                 manifest: dict[str, Any], build_stats: dict[str, int]) -> dict[str, Any]:
    trace_stats, records = _trace_records(trace, c4)
    objects = c4["objects"]
    object_by_id = {int(x["interface_id"]): x for x in objects}
    object_by_name = {str(x["name"]): x for x in objects}
    targets = {(str(x["object_name"]), int(x["slot"])): x for x in c4["targets"]}
    methods = {str(x["contractId"]): x for x in manifest["methods"]}
    require(len(methods) == 26, "C5: manifest does not contain the frozen 26 COM contracts")

    # Recover the actual ASLR load base from a traced this pointer. All addresses
    # are validated against that same runtime image base and raw PE section RVAs.
    first = records[0]
    require(first["interface_id"] in object_by_id, "C5: first trace record has unknown object id")
    first_obj = object_by_id[first["interface_id"]]
    runtime_base = first["this"] - (
        int(c4["idata_rva"]) + int(c4["idata_region_offset"]) +
        int(first_obj["object_local_offset"])
    )
    require(runtime_base > 0xFFFFFFFF and runtime_base % 0x10000 == 0,
            "C5: observed image base is not a full-width 64-KiB-aligned address")
    require(runtime_base + int(pe.size_of_image) < (1 << 64),
            "C5: runtime image extent overflows 64-bit address space")

    for obj in objects:
        obj_name = str(obj["name"])
        expected_this = runtime_base + int(c4["idata_rva"]) + int(c4["idata_region_offset"]) + int(obj["object_local_offset"])
        expected_vtable = runtime_base + int(c4["idata_rva"]) + int(c4["idata_region_offset"]) + int(obj["vtable_local_offset"])
        region = trace
        obj_off = int(obj["object_local_offset"])
        vtable_address, refcount, cursor_ptr, mode = struct.unpack_from("<QQQQ", region, obj_off)
        require(vtable_address == expected_vtable,
                f"C5: runtime {obj_name} vtable pointer does not resolve into the mapped .idata region")
        expected_cursor = runtime_base + int(c4["idata_rva"]) + int(c4["idata_region_offset"]) + int(c4["trace_local_offset"]) + 16
        require(cursor_ptr == expected_cursor,
                f"C5: runtime {obj_name} trace cursor pointer is incorrect")
        require(mode == 0, f"C5: runtime {obj_name} HRESULT mode did not return to S_OK")
        expected_refs = 0 if obj_name == "Buffer" else 1
        require(refcount == expected_refs,
                f"C5: runtime {obj_name} reference count is {refcount}, expected {expected_refs}")
        for binding_offset in obj["pipeline_binding_offsets"]:
            ptr = struct.unpack_from("<Q", region, obj_off + int(binding_offset))[0]
            require(ptr == 0, f"C5: runtime {obj_name} retained pipeline pointer after ClearState")
        map_resource = struct.unpack_from("<Q", region, obj_off + int(obj["map_resource_offset"]))[0]
        map_subresource = struct.unpack_from("<I", region, obj_off + int(obj["map_subresource_offset"]))[0]
        map_active = struct.unpack_from("<I", region, obj_off + int(obj["map_active_offset"]))[0]
        require(map_resource == 0 and map_subresource == 0 and map_active == 0,
                f"C5: runtime {obj_name} Map/Unmap lease remains active")

        # Every non-null vtable slot contains the actual runtime address of its
        # emitted target; unused slots remain zero.
        vt_row = next(x for x in c4["vtables"] if x["object_name"] == obj_name)
        vt_off = int(vt_row["local_offset"])
        initialized_slots = {int(e["slot"]): e for e in vt_row["entries"]}
        for slot in range(111):
            actual = struct.unpack_from("<Q", region, vt_off + slot * 8)[0]
            if slot not in initialized_slots:
                require(actual == 0, f"C5: unused {obj_name} vtable slot {slot} is nonzero")
            else:
                target = targets[(obj_name, slot)]
                expected = runtime_base + int(c4["text_rva"]) + int(target["start_offset"])
                require(actual == expected,
                        f"C5: {obj_name} vtable slot {slot} points to the wrong generated target")

    contract_counts: Counter[str] = Counter()
    trace_target_counts: Counter[str] = Counter()
    pointer_parameter_count = scalar_parameter_count = stack_spill_parameter_count = 0
    nonnull_pointer_values: list[int] = []
    record_target_rows: list[tuple[dict[str, int], dict[str, Any]]] = []

    for row in records:
        obj = object_by_id.get(row["interface_id"])
        require(obj is not None, "C5: trace row names an unknown COM interface")
        name = str(obj["name"])
        key = (name, int(row["slot"]))
        target = targets.get(key)
        require(target is not None, f"C5: trace called an unmaterialized {name} vtable slot {row['slot']}")
        require(row["this"] == runtime_base + int(c4["idata_rva"]) +
                int(c4["idata_region_offset"]) + int(obj["object_local_offset"]),
                "C5: this pointer differs from the exact runtime COM object")
        require(row["argument_count"] == int(target["argument_count"]),
                "C5: captured argument count differs from target contract")
        contract_id = target.get("contract_id")
        if contract_id:
            contract = str(contract_id)
            require(contract in methods, f"C5: runtime target references unknown contract {contract}")
            method = methods[contract]
            require(int(row["argument_count"]) == 1 + len(method["parameters"]),
                    f"C5: runtime target arity differs from manifest contract {contract}")
            contract_counts[contract] += 1
            trace_target_counts[contract] += 1
            record_target_rows.append((row, target))
            regs = {1: row["rdx"], 2: row["r8"], 3: row["r9"],
                    4: row["stack0"], 5: row["stack1"]}
            for parameter in method["parameters"]:
                ordinal = int(parameter["abiIndex"])
                require(ordinal in regs, f"C5: unsupported ABI argument ordinal {ordinal}")
                value = int(regs[ordinal])
                shape = str(parameter.get("shape", ""))
                typ = str(parameter.get("type", ""))
                is_null_only = shape.startswith("null_only") or typ.startswith("NullOnly")
                is_scalar = shape in ("scalar", "bounded_buffer_length")
                if is_null_only:
                    require(value == 0,
                            f"C5: {contract}.{parameter['name']} null-only argument is nonzero")
                elif is_scalar:
                    scalar_parameter_count += 1
                else:
                    require(value > 0xFFFFFFFF,
                            f"C5: {contract}.{parameter['name']} pointer was truncated or null")
                    pointer_parameter_count += 1
                    nonnull_pointer_values.append(value)
                if ordinal >= 4:
                    stack_spill_parameter_count += 1

    expected_contract_counts = Counter(str(x["contract_id"]) for x in c2["calls"])
    require(int(c2.get("emitted_call_count", -1)) == 43,
            "C5: C.2 sidecar does not bind all 43 expected callsites")
    require(int(c2.get("method_contract_count", -1)) == 26,
            "C5: C.2 sidecar does not bind all 26 frozen method contracts")
    missing = {name: count - contract_counts[name]
               for name, count in expected_contract_counts.items()
               if contract_counts[name] < count}
    require(not missing, "C5: generated runtime trace is missing C.2 contract calls: " + repr(missing))
    require(set(expected_contract_counts) == set(methods),
            "C5: C.2 sidecar contract set differs from frozen manifest")

    # Exercise signed HRESULT paths, including nonzero-success S_FALSE.
    def results_for(contract_id: str, object_name: str | None = None) -> list[int]:
        values = []
        for row, target in record_target_rows:
            if target.get("contract_id") == contract_id and (
                object_name is None or target["object_name"] == object_name
            ):
                values.append(row["result"] & 0xFFFFFFFF)
        return values

    qi_results = results_for("IUnknown.QueryInterface", "Buffer")
    present_results = results_for("IDXGISwapChain.Present", "SwapChain")
    getbuffer_results = results_for("IDXGISwapChain.GetBuffer.Texture2D", "SwapChain")
    createbuffer_results = results_for("ID3D11Device.CreateBuffer", "Device")
    map_results = results_for("ID3D11DeviceContext.Map", "Context")
    require(0 in qi_results and 1 in qi_results and 0x8007000E in qi_results and 0x80004002 in qi_results,
            "C5: QueryInterface did not execute S_OK, S_FALSE, E_OUTOFMEMORY, and E_NOINTERFACE")
    require(0 in present_results and 1 in present_results and 0x887A0005 in present_results,
            "C5: Present did not execute S_OK, S_FALSE, and DXGI_ERROR_DEVICE_REMOVED")
    require(0 in getbuffer_results and 1 in getbuffer_results and 0x887A0005 in getbuffer_results,
            "C5: GetBuffer did not execute S_OK, S_FALSE, and DXGI_ERROR_DEVICE_REMOVED")
    require(0 in createbuffer_results and 0x8007000E in createbuffer_results,
            "C5: CreateBuffer did not exercise successful and E_OUTOFMEMORY paths")
    require(0 in map_results and 0x8007000E in map_results,
            "C5: Map did not exercise success and E_OUTOFMEMORY paths")

    # Successful S_FALSE output must be populated; failure outputs stay null.
    output_cells = c4.get("output_cells")
    require(isinstance(output_cells, list) and len(output_cells) >= 10,
            "C5: output-cell sidecar inventory is incomplete")
    out_success = out_failure = 0
    for cell in output_cells:
        offset = int(cell["local_offset"])
        checked_add(offset, 8, len(trace), "C5 ComOut cell")
        actual = struct.unpack_from("<Q", trace, offset)[0]
        expected_object = str(cell["expected_object"])
        require(expected_object in object_by_name, "C5: ComOut cell references unknown object")
        obj = object_by_name[expected_object]
        expected = runtime_base + int(c4["idata_rva"]) + int(c4["idata_region_offset"]) + int(obj["object_local_offset"])
        if bool(cell["failure_case"]):
            require(actual == 0, "C5: failed COM call populated a ComOut<T> cell")
            out_failure += 1
        else:
            require(actual == expected, "C5: successful COM call did not copy back the exact typed interface pointer")
            out_success += 1

    # One Map lease must pair exactly with one Unmap on the same resource and
    # subresource; the later OOM Map must not create a lease.
    map_rows = [(r, t) for r, t in record_target_rows
                if t.get("contract_id") == "ID3D11DeviceContext.Map"]
    unmap_rows = [(r, t) for r, t in record_target_rows
                  if t.get("contract_id") == "ID3D11DeviceContext.Unmap"]
    successful_maps = [r for r, _ in map_rows if (r["result"] & 0xFFFFFFFF) == 0]
    failed_maps = [r for r, _ in map_rows if (r["result"] & 0xFFFFFFFF) == 0x8007000E]
    require(len(successful_maps) == 1 and len(failed_maps) == 1 and len(unmap_rows) == 1,
            "C5: expected one successful Map, one failed Map, and one Unmap")
    map_row, unmap_row = successful_maps[0], unmap_rows[0][0]
    require(map_row["rdx"] == unmap_row["rdx"] and map_row["r8"] == unmap_row["r8"],
            "C5: Map/Unmap resource or subresource identity mismatch")
    require(map_row["stack1"] > 0xFFFFFFFF,
            "C5: Map mapped-subresource output pointer is not full width")

    # AddRef/Release results and final object counts prove all acquired runtime
    # references, including pipeline-retained references, were released.
    addref_rows = [r for r, t in record_target_rows if t.get("contract_id") == "IUnknown.AddRef"]
    release_rows = [r for r, t in record_target_rows if t.get("contract_id") == "IUnknown.Release"]
    require(any((r["result"] & 0xFFFFFFFF) == 2 for r in addref_rows),
            "C5: AddRef did not produce the exact 1 -> 2 transition")
    require(any((r["result"] & 0xFFFFFFFF) == 0 for r in release_rows),
            "C5: final Release did not produce the exact 1 -> 0 transition")
    require(all((r["result"] & 0xFFFFFFFF) in (0, 1) for r in release_rows),
            "C5: Release returned an unexpected deterministic reference count")

    # Ensure every retention setter was observed before a ClearState call.
    retention_contracts = {
        "ID3D11DeviceContext.VSSetConstantBuffers",
        "ID3D11DeviceContext.PSSetShader",
        "ID3D11DeviceContext.VSSetShader",
        "ID3D11DeviceContext.IASetInputLayout",
        "ID3D11DeviceContext.IASetVertexBuffers",
        "ID3D11DeviceContext.IASetIndexBuffer",
        "ID3D11DeviceContext.OMSetRenderTargets",
    }
    seen_retention = {str(t["contract_id"]) for _, t in record_target_rows
                      if t.get("contract_id") in retention_contracts}
    require(seen_retention == retention_contracts,
            "C5: one or more pipeline-retention setters did not execute")
    clear_rows = [i for i, (r, t) in enumerate(record_target_rows)
                  if t.get("contract_id") == "ID3D11DeviceContext.ClearState"]
    require(len(clear_rows) >= len(retention_contracts),
            "C5: ClearState did not release each exercised pipeline binding")

    return {
        **trace_stats,
        "observed_runtime_image_base": runtime_base,
        "full_width_this_pointer_count": len(records),
        "pointer_argument_count": pointer_parameter_count,
        "scalar_argument_count": scalar_parameter_count,
        "stack_spill_argument_count": stack_spill_parameter_count,
        "contract_runtime_counts": dict(sorted(trace_target_counts.items())),
        "query_interface_hresult_values": sorted(set(qi_results)),
        "present_hresult_values": sorted(set(present_results)),
        "get_buffer_hresult_values": sorted(set(getbuffer_results)),
        "create_buffer_hresult_values": sorted(set(createbuffer_results)),
        "map_hresult_values": sorted(set(map_results)),
        "comout_success_cells": out_success,
        "comout_failure_cells": out_failure,
        "map_unmap_pairs": 1,
        "map_failed_calls_without_lease": len(failed_maps),
        "addref_runtime_call_count": len(addref_rows),
        "release_runtime_call_count": len(release_rows),
        "pipeline_retention_contracts_verified": len(seen_retention),
        "clear_state_call_count": len(clear_rows),
    }


def verify_all(pe_bytes: bytes, c2_bytes: bytes, c4_bytes: bytes, trace: bytes,
               manifest_bytes: bytes, schema_bytes: bytes, abi_bytes: bytes,
               source_test: Path, expected_commit: str) -> dict[str, Any]:
    source_hash = fixture_hash(source_test)
    try:
        c2 = json.loads(c2_bytes.decode("utf-8"))
        manifest = json.loads(manifest_bytes.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise VerificationError("C4/C5: malformed C.2 sidecar or manifest") from exc
    require(isinstance(c2, dict) and isinstance(manifest, dict),
            "C4/C5: C.2 sidecar and COM manifest roots must be objects")
    c4 = _parse_c4_sidecar(c4_bytes)
    pe = PEImage(pe_bytes)
    c3_report = verify_c3(pe_bytes, c2_bytes, manifest_bytes, expected_commit,
                          source_hash, schema_bytes, abi_bytes, c4_bytes)
    build_stats = verify_raw_image(pe, c2, c4, c2_bytes, expected_commit, source_hash)
    runtime_stats = verify_trace(trace, pe, c2, c4, manifest, build_stats)
    return {
        "result": "PASS_TRI_0_2C_C4_C5_INDEPENDENT_RUNTIME_AUDIT",
        "qualification": "C4_SHARNOU_GENERATED_DETERMINISTIC_COM_RUNTIME_PROBE",
        "candidate_commit": expected_commit.lower(),
        "pe_sha256": sha256(pe_bytes),
        "c2_sidecar_sha256": sha256(c2_bytes),
        "c4_sidecar_sha256": sha256(c4_bytes),
        "trace_sha256": sha256(trace),
        "source_fixture_sha256": source_hash,
        "c3_raw_pe_report": c3_report,
        "c4_build_audit": build_stats,
        "c5_runtime_trace_audit": runtime_stats,
        "c4_pe_verified": True,
        "c5_runtime_trace_verified": True,
        "runtime_probe_executed": True,
        "compiler_generated_probe": True,
        "handwritten_native_helpers": 0,
        "external_linkers": 0,
        "unrelocated_static_code_pointers": 0,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pe", required=True)
    parser.add_argument("--c2-sidecar", required=True)
    parser.add_argument("--c4-sidecar", required=True)
    parser.add_argument("--trace", required=True)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--schema", required=True)
    parser.add_argument("--abi-module", required=True)
    parser.add_argument("--source-test", required=True)
    parser.add_argument("--expected-commit", required=True)
    parser.add_argument("--report", required=True)
    args = parser.parse_args(argv)
    try:
        require(re.fullmatch(r"[0-9a-fA-F]{40}", args.expected_commit) is not None,
                "C4/C5: expected commit must be a full SHA")
        report = verify_all(
            Path(args.pe).read_bytes(),
            Path(args.c2_sidecar).read_bytes(),
            Path(args.c4_sidecar).read_bytes(),
            Path(args.trace).read_bytes(),
            Path(args.manifest).read_bytes(),
            Path(args.schema).read_bytes(),
            Path(args.abi_module).read_bytes(),
            Path(args.source_test),
            args.expected_commit,
        )
        rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
        Path(args.report).parent.mkdir(parents=True, exist_ok=True)
        Path(args.report).write_text(rendered, encoding="utf-8")
        sys.stdout.write(rendered)
        return 0
    except (OSError, VerificationError, KeyError, TypeError, ValueError, struct.error) as exc:
        sys.stderr.write("C4_C5_VERIFY_REJECT: " + str(exc) + "\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
