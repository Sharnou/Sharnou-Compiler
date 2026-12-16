#!/usr/bin/env python3
"""A4-C.4.3-R1.3 stack-frame, probe-instruction and adversarial verifier.

This verifier is deliberately narrow: it validates the ordinary-source probe_target
fixture emitted by Stage0, independently recomputes its frame layout, decodes the
raw AMD64 prologue instruction stream, and reconciles the selected .pdata/.xdata
record. The PE-wide raw decoders are invoked separately by the Windows workflow.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

MAX_FRAME = 0x100000
PAGE_SIZE = 0x1000
STACK_RESERVE = 0x400000
STACK_COMMIT = 0x1000
NONVOL = {
    "RBX": 3, "RBP": 5, "RSI": 6, "RDI": 7,
    "R12": 12, "R13": 13, "R14": 14, "R15": 15,
}
PUSH_BYTES = {
    "RBX": b"\x53", "RSI": b"\x56", "RDI": b"\x57",
    "R12": b"\x41\x54", "R13": b"\x41\x55",
    "R14": b"\x41\x56", "R15": b"\x41\x57",
}
LEA_RBP_RSP_F0 = b"\x48\x8D\xAC\x24\xF0\x00\x00\x00"


class R13Error(Exception):
    pass


def need(condition: bool, message: str) -> None:
    if not condition:
        raise R13Error(message)


def align_up(value: int, alignment: int) -> int:
    need(value >= 0 and alignment > 0 and alignment & (alignment - 1) == 0,
         "invalid alignment operands")
    return (value + alignment - 1) & ~(alignment - 1)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def u16(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 2, "truncated 16-bit operand")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated 32-bit operand")
    return struct.unpack_from("<I", data, offset)[0]


def i32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated signed 32-bit operand")
    return struct.unpack_from("<i", data, offset)[0]


def parse_pe(data: bytes) -> dict:
    need(len(data) >= 0x40 and data[:2] == b"MZ", "invalid DOS header")
    pe = u32(data, 0x3C)
    need(pe + 24 <= len(data) and data[pe:pe + 4] == b"PE\x00\x00",
         "invalid PE signature or truncated COFF header")
    machine, section_count = struct.unpack_from("<HH", data, pe + 4)
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    need(machine == 0x8664, "PE machine is not AMD64")
    need(0 < section_count <= 96, "invalid PE section count")
    need(optional_size >= 120 and optional + optional_size <= len(data),
         "truncated PE32+ optional header")
    need(u16(data, optional) == 0x20B, "optional header is not PE32+")
    stack_reserve, stack_commit = struct.unpack_from("<QQ", data, optional + 72)
    need(stack_reserve == STACK_RESERVE,
         f"SizeOfStackReserve is {stack_reserve:#x}, expected {STACK_RESERVE:#x}")
    need(stack_commit == STACK_COMMIT,
         f"SizeOfStackCommit is {stack_commit:#x}, expected {STACK_COMMIT:#x}")
    directory_count = u32(data, optional + 108)
    need(directory_count >= 4 and 112 + 4 * 8 <= optional_size,
         "PE exception data directory is unavailable")
    exception_rva, exception_size = struct.unpack_from(
        "<II", data, optional + 112 + 3 * 8
    )
    need(exception_rva > 0 and exception_size > 0 and exception_size % 12 == 0,
         "invalid exception data directory extent")

    section_table = optional + optional_size
    need(section_table + section_count * 40 <= len(data),
         "truncated PE section table")
    sections = {}
    raw_ranges = []
    for index in range(section_count):
        off = section_table + index * 40
        name = data[off:off + 8].split(b"\x00", 1)[0].decode("ascii", "replace")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
            "<IIII", data, off + 8
        )
        need(name and name not in sections, "empty or duplicate PE section name")
        need(raw_pointer <= len(data) and raw_size <= len(data) - raw_pointer,
             f"section {name} raw range exceeds the PE image")
        if raw_size:
            raw_ranges.append((raw_pointer, raw_pointer + raw_size, name))
        sections[name] = {
            "name": name, "virtual_size": virtual_size,
            "virtual_address": virtual_address,
            "raw_size": raw_size, "raw_pointer": raw_pointer,
            "header_offset": off,
        }

    raw_ranges.sort()
    for left, right in zip(raw_ranges, raw_ranges[1:]):
        need(left[1] <= right[0],
             f"overlapping raw section ranges: {left[2]} and {right[2]}")
    need(all(name in sections for name in (".text", ".pdata", ".xdata")),
         "PE is missing .text, .pdata or .xdata")

    pe_info = {
        "optional_offset": optional,
        "stack_reserve": stack_reserve,
        "stack_commit": stack_commit,
        "exception_rva": exception_rva,
        "exception_size": exception_size,
        "sections": sections,
    }
    pdata = sections[".pdata"]
    need(pdata["virtual_address"] <= exception_rva and
         exception_rva + exception_size <= pdata["virtual_address"] + pdata["raw_size"],
         "exception directory is not fully backed by .pdata raw bytes")
    return pe_info


def rva_to_file(data: bytes, pe: dict, rva: int, size: int = 1) -> int:
    need(rva >= 0 and size >= 0, "negative RVA or range length")
    matches = []
    for section in pe["sections"].values():
        start = section["virtual_address"]
        end = start + section["raw_size"]
        if start <= rva and rva + size <= end:
            matches.append(section["raw_pointer"] + rva - start)
    need(len(matches) == 1,
         f"RVA range {rva:#x}+{size:#x} maps to {len(matches)} raw sections")
    offset = matches[0]
    need(offset <= len(data) and size <= len(data) - offset,
         "RVA range escapes PE file bytes")
    return offset


def read_runtime_functions(data: bytes, pe: dict) -> list[dict]:
    off = rva_to_file(data, pe, pe["exception_rva"], pe["exception_size"])
    records = []
    for cursor in range(0, pe["exception_size"], 12):
        begin, end, unwind = struct.unpack_from("<III", data, off + cursor)
        need(begin < end, "empty or reversed RUNTIME_FUNCTION range")
        need(unwind > 0, "RUNTIME_FUNCTION has a null UNWIND_INFO RVA")
        records.append({
            "begin_rva": begin, "end_rva": end, "unwind_rva": unwind,
            "file_offset": off + cursor,
        })
    records.sort(key=lambda item: item["begin_rva"])
    for left, right in zip(records, records[1:]):
        need(left["end_rva"] <= right["begin_rva"],
             "overlapping or unsorted RUNTIME_FUNCTION ranges")
    return records


def decode_unwind(data: bytes, pe: dict, unwind_rva: int) -> dict:
    header_off = rva_to_file(data, pe, unwind_rva, 4)
    version_flags, prolog_size, count_codes, frame_byte = struct.unpack_from(
        "<BBBB", data, header_off
    )
    version = version_flags & 7
    flags = version_flags >> 3
    need(version == 1 and flags == 0,
         f"unsupported UNWIND_INFO version/flags: {version}/{flags}")
    need(prolog_size > 0, "UNWIND_INFO has zero SizeOfProlog")
    words_size = count_codes * 2
    rva_to_file(data, pe, unwind_rva, 4 + words_size)
    words = [u16(data, header_off + 4 + index * 2)
             for index in range(count_codes)]
    cursor = 0
    previous_offset = 256
    pushes = []
    allocations = []
    allocation_record = None
    set_frame_ops = []
    operations = []

    while cursor < count_codes:
        primary_index = cursor
        word = words[cursor]
        cursor += 1
        code_offset = word & 0xFF
        opcode = (word >> 8) & 0x0F
        info = (word >> 12) & 0x0F
        need(0 < code_offset <= prolog_size,
             "UNWIND_CODE offset is outside SizeOfProlog")
        need(code_offset <= previous_offset,
             "UNWIND_CODE offsets are not in descending order")
        previous_offset = code_offset

        if opcode == 0:  # UWOP_PUSH_NONVOL
            need(info in NONVOL.values(), "UWOP_PUSH_NONVOL names a volatile register")
            pushes.append({"register_id": info, "code_offset": code_offset})
            operations.append({"opcode": opcode, "info": info, "code_offset": code_offset})
        elif opcode == 1:  # UWOP_ALLOC_LARGE
            if info == 0:
                need(cursor < count_codes, "truncated UWOP_ALLOC_LARGE OpInfo=0 payload")
                payload_indices = [cursor]
                size = words[cursor] * 8
                cursor += 1
                need(0x88 <= size <= 0x7FFF8,
                     f"noncanonical UWOP_ALLOC_LARGE OpInfo=0 size {size:#x}")
            elif info == 1:
                need(cursor + 1 < count_codes,
                     "truncated UWOP_ALLOC_LARGE OpInfo=1 payload")
                payload_indices = [cursor, cursor + 1]
                size = words[cursor] | (words[cursor + 1] << 16)
                cursor += 2
                need(0x80000 <= size <= 0xFFFFFFF8 and size % 8 == 0,
                     f"noncanonical UWOP_ALLOC_LARGE OpInfo=1 size {size:#x}")
            else:
                raise R13Error(f"reserved UWOP_ALLOC_LARGE OpInfo {info}")
            allocations.append(size)
            allocation_record = {
                "opcode": opcode, "op_info": info, "size": size,
                "code_offset": code_offset,
                "slot_indices": payload_indices,
                "operand_file_offsets": [
                    header_off + 4 + index * 2 for index in payload_indices
                ],
                "primary_slot_index": primary_index,
            }
            operations.append({"opcode": opcode, "info": info,
                               "code_offset": code_offset, "size": size})
        elif opcode == 2:  # UWOP_ALLOC_SMALL
            size = info * 8 + 8
            allocations.append(size)
            allocation_record = {
                "opcode": opcode, "op_info": info, "size": size,
                "code_offset": code_offset, "slot_indices": [primary_index],
                "operand_file_offsets": [header_off + 4 + primary_index * 2],
                "primary_slot_index": primary_index,
            }
            operations.append({"opcode": opcode, "info": info,
                               "code_offset": code_offset, "size": size})
        elif opcode == 3:  # UWOP_SET_FPREG
            need(info == 0, "UWOP_SET_FPREG has nonzero OpInfo")
            set_frame_ops.append(code_offset)
            operations.append({"opcode": opcode, "info": info, "code_offset": code_offset})
        else:
            raise R13Error(f"unsupported UNWIND_INFO opcode {opcode}")

    frame_register = frame_byte & 0x0F
    frame_offset = (frame_byte >> 4) * 16
    need(frame_register == 5 and frame_offset == 0xF0,
         "UNWIND_INFO frame register/offset is not RBP+0xF0")
    need(len(allocations) == 1 and allocation_record is not None,
         "UNWIND_INFO must contain exactly one stack allocation")
    need(len(set_frame_ops) == 1,
         "UNWIND_INFO must contain exactly one UWOP_SET_FPREG")
    need(pushes.count({"register_id": 5, "code_offset": 1}) == 1,
         "UNWIND_INFO must contain the mandatory RBP push at code offset 1")
    return {
        "prolog_size": prolog_size,
        "frame_register": frame_register,
        "frame_offset_bytes": frame_offset,
        "pushes": pushes,
        "alloc": allocations[0],
        "allocation": allocation_record,
        "set_frame_code_offsets": set_frame_ops,
        "operations": operations,
        "unwind_file_offset": header_off,
    }


def emit_push_prefix(registers: list[str]) -> bytes:
    result = bytearray(b"\x55")  # mandatory PUSH RBP
    for register in registers:
        need(register in PUSH_BYTES, f"unsupported fixture nonvolatile register {register}")
        result.extend(PUSH_BYTES[register])
    return bytes(result)


def decode_prologue(prolog: bytes, expected_frame: int,
                    expected_registers: list[str]) -> dict:
    need(expected_frame > 0 and expected_frame % 8 == 0,
         "expected frame is not a positive 8-byte multiple")
    cursor = 0
    need(prolog[:1] == b"\x55", "prologue does not begin with mandatory PUSH RBP")
    pushes = [{"register": "RBP", "code_offset": 1}]
    cursor += 1
    for register in expected_registers:
        encoding = PUSH_BYTES[register]
        need(prolog[cursor:cursor + len(encoding)] == encoding,
             f"missing or reordered PUSH {register}")
        cursor += len(encoding)
        pushes.append({"register": register, "code_offset": cursor})

    if expected_frame < PAGE_SIZE:
        need(prolog[cursor:cursor + 3] == b"\x48\x81\xEC",
             "frame below 0x1000 must use direct SUB RSP, imm32")
        need(cursor + 7 <= len(prolog), "truncated direct SUB RSP")
        immediate = u32(prolog, cursor + 3)
        need(immediate == expected_frame,
             f"direct SUB RSP immediate {immediate:#x} != expected {expected_frame:#x}")
        allocation_start = cursor
        cursor += 7
        need(prolog[cursor:cursor + 8] == LEA_RBP_RSP_F0,
             "direct allocation is not followed by LEA RBP,[RSP+0xF0]")
        cursor += 8
        need(cursor == len(prolog), "unexpected bytes after short allocation prologue")
        return {
            "route": "direct_sub_rsp",
            "pushes": pushes,
            "allocation_start": allocation_start,
            "allocation_end": cursor - 8,
            "frame_size": immediate,
            "loop_iterations": 0,
            "loop_touch_count": 0,
            "final_touch_count": 0,
            "executed_stack_touch_count": 0,
            "instructions": [
                "push rbp",
                *[f"push {r.lower()}" for r in expected_registers],
                f"sub rsp, {immediate:#x}",
                "lea rbp, [rsp+0xf0]",
            ],
        }

    need(prolog[cursor:cursor + 3] == b"\x49\x89\xE2",
         "large frame must begin probe with MOV R10,RSP")
    cursor += 3
    need(prolog[cursor:cursor + 3] == b"\x49\x81\xEA",
         "probe target must use SUB R10, imm32")
    probe_frame = u32(prolog, cursor + 3)
    need(probe_frame == expected_frame,
         f"probe target {probe_frame:#x} != expected frame {expected_frame:#x}")
    cursor += 7
    need(prolog[cursor:cursor + 3] == b"\x48\x89\xE0",
         "probe current pointer must be initialized with MOV RAX,RSP")
    cursor += 3

    loop_start = cursor
    need(prolog[cursor:cursor + 6] == b"\x48\x2D\x00\x10\x00\x00",
         "probe loop must decode SUB RAX,0x1000")
    cursor += 6
    need(prolog[cursor:cursor + 3] == b"\x4C\x39\xD0",
         "probe loop must compare RAX against R10")
    cursor += 3
    branch_start = cursor
    need(prolog[cursor:cursor + 2] == b"\x0F\x86",
         "probe loop must use JBE to reach the final-page touch")
    branch_displacement = i32(prolog, cursor + 2)
    branch_target = cursor + 6 + branch_displacement
    cursor += 6

    loop_touch_start = cursor
    need(prolog[cursor:cursor + 2] == b"\x85\x00",
         "probe loop is missing TEST DWORD PTR [RAX],EAX page touch")
    cursor += 2
    jump_start = cursor
    need(prolog[cursor:cursor + 1] == b"\xE9",
         "probe loop is missing its backward JMP")
    jump_displacement = i32(prolog, cursor + 1)
    jump_target = cursor + 5 + jump_displacement
    cursor += 5

    final_start = cursor
    need(branch_target == final_start,
         f"JBE target {branch_target} does not land on final-page sequence {final_start}")
    need(jump_target == loop_start,
         f"probe JMP target {jump_target} does not return to loop {loop_start}")
    need(prolog[cursor:cursor + 3] == b"\x4C\x89\xD0",
         "final-page sequence must restore RAX from R10")
    cursor += 3
    final_touch_start = cursor
    need(prolog[cursor:cursor + 2] == b"\x85\x00",
         "probe is missing final TEST DWORD PTR [RAX],EAX touch")
    cursor += 2
    allocation_start = cursor
    need(prolog[cursor:cursor + 3] == b"\x48\x81\xEC",
         "probe sequence must end with SUB RSP, imm32")
    need(cursor + 7 <= len(prolog), "truncated final SUB RSP")
    allocation_size = u32(prolog, cursor + 3)
    need(allocation_size == expected_frame,
         f"final SUB RSP {allocation_size:#x} != expected {expected_frame:#x}")
    cursor += 7
    need(prolog[cursor:cursor + 8] == LEA_RBP_RSP_F0,
         "probe allocation is not followed by LEA RBP,[RSP+0xF0]")
    cursor += 8
    need(cursor == len(prolog),
         f"unexpected {len(prolog) - cursor} trailing prologue bytes")

    loop_iterations = (expected_frame + PAGE_SIZE - 1) // PAGE_SIZE - 1
    final_touches = 1
    executed_touches = loop_iterations + final_touches
    need(executed_touches == math.ceil(expected_frame / PAGE_SIZE),
         "page-touch count does not cover the requested frame extent")
    need(loop_touch_start < final_start and final_touch_start < allocation_start,
         "probe page-touch instructions are not in the expected order")
    need(loop_iterations >= 0 and final_touches == 1,
         "invalid probe iteration count")
    return {
        "route": "inline_4k_page_probe",
        "pushes": pushes,
        "loop_start": loop_start,
        "branch_start": branch_start,
        "branch_target": branch_target,
        "loop_touch_start": loop_touch_start,
        "jump_start": jump_start,
        "jump_target": jump_target,
        "final_start": final_start,
        "final_touch_start": final_touch_start,
        "allocation_start": allocation_start,
        "allocation_end": cursor - 8,
        "frame_size": allocation_size,
        "loop_iterations": loop_iterations,
        "loop_touch_count": loop_iterations,
        "final_touch_count": final_touches,
        "executed_stack_touch_count": executed_touches,
        "instructions": [
            "push rbp",
            *[f"push {r.lower()}" for r in expected_registers],
            "mov r10, rsp",
            f"sub r10, {expected_frame:#x}",
            "mov rax, rsp",
            "loop: sub rax, 0x1000",
            "cmp rax, r10",
            f"jbe {final_start}",
            "test dword ptr [rax], eax",
            f"jmp {loop_start}",
            "final: mov rax, r10",
            "test dword ptr [rax], eax",
            f"sub rsp, {allocation_size:#x}",
            "lea rbp, [rsp+0xf0]",
        ],
    }


def validate_buffer_layout(layout: dict, scratch_end: int, local_end: int) -> dict:
    need(isinstance(layout, dict), "NativeBuffer frame layout is absent")
    base = align_up(max(0x100, scratch_end), 16)
    need(layout.get("schema") == "sharnou.native-buffer-frame-layout.v1",
         "NativeBuffer layout schema mismatch")
    need(int(layout.get("frame_base_offset", -1)) == base,
         "NativeBuffer frame base does not follow aligned scratch end")
    need(local_end <= scratch_end,
         "local/temporary storage overlaps scratch region")
    need(int(layout.get("alignment", 0)) == 16 and int(layout.get("guard_bytes", 0)) == 16,
         "NativeBuffer alignment or guard width changed")
    requests = layout.get("requested_buffers", [])
    allocations = layout.get("allocations", [])
    need(len(requests) == 1 and len(allocations) == 1,
         "fixture must own exactly one NativeBuffer allocation")
    request = requests[0]
    allocation = allocations[0]
    need(int(request.get("capacity_bytes", 0)) == 1 and
         request.get("element_type") == "U8" and
         request.get("access") == "write_only" and
         int(request.get("descriptor_offset", -1)) == 0x80,
         "NativeBuffer request does not match the one-byte U8 write-only fixture")
    payload = base + 0x10
    trailing = payload + 1
    storage_end = trailing + 0x10
    next_allocation = align_up(storage_end, 16)
    need(int(allocation.get("leading_guard_offset", -1)) == base,
         "NativeBuffer leading guard overlaps scratch or has drifted")
    need(int(allocation.get("payload_offset", -1)) == payload,
         "NativeBuffer payload offset mismatch")
    need(int(allocation.get("trailing_guard_offset", -1)) == trailing,
         "NativeBuffer trailing guard offset mismatch")
    need(int(allocation.get("storage_end_offset", -1)) == storage_end,
         "NativeBuffer storage end offset mismatch")
    need(int(allocation.get("next_allocation_offset", -1)) == next_allocation,
         "NativeBuffer aligned allocation end mismatch")
    need(int(layout.get("frame_end_offset", -1)) == next_allocation and
         int(layout.get("buffer_storage_bytes", -1)) == 0x30,
         "NativeBuffer 0x30 guarded storage extent mismatch")
    return {
        "frame_base": base, "payload": payload, "trailing_guard": trailing,
        "storage_end": storage_end, "frame_end": next_allocation,
        "storage_bytes": next_allocation - base,
    }


def validate_metadata_record(row: dict, args) -> dict:
    need(int(row.get("slot_count", -1)) == args.expected_slots,
         "ownership ledger slot_count differs from fixture contract")
    need(int(row.get("temp_slots", -1)) == args.expected_temp_slots,
         "ownership ledger temp_slots differs from fixture contract")
    scratch_position = 0x80 + 16 * args.expected_slots + 16 * args.expected_temp_slots
    scratch_end = scratch_position + args.expected_scratch_aligned
    need(int(row.get("scratch_position", -1)) == scratch_position,
         "ownership ledger scratch_position differs from independently recomputed AST layout")
    need(int(row.get("scratch_demand_bytes", -1)) == args.expected_scratch_raw,
         "ownership ledger raw scratch extent differs from fixture contract")
    need(int(row.get("scratch_aligned_demand_bytes", -1)) == args.expected_scratch_aligned,
         "ownership ledger aligned scratch extent differs from fixture contract")
    plan = row.get("scratch_plan")
    need(isinstance(plan, dict), "ownership ledger has no AST scratch plan")
    need(int(plan.get("slot_count", -1)) == args.expected_slots and
         int(plan.get("temp_high_water_slots", -1)) == args.expected_temp_slots,
         "AST scratch plan local/temp counts differ from expected fixture inputs")
    need(int(plan.get("scratch_position", -1)) == scratch_position and
         int(plan.get("scratch_byte_demand", -1)) == args.expected_scratch_raw and
         int(plan.get("scratch_aligned_demand_bytes", -1)) == args.expected_scratch_aligned and
         int(plan.get("scratch_end_offset", -1)) == scratch_end,
         "AST scratch plan is stale or undersized")
    need(plan.get("native_buffer_storage_separate") is True and
         plan.get("outgoing_call_frames_separate") is True,
         "AST scratch plan no longer separates NativeBuffer/outgoing call storage")
    need(int(plan.get("frame_limit_bytes", -1)) == MAX_FRAME,
         "AST scratch plan frame limit differs from the 1 MiB policy")

    expected_registers = ["RDI"] if args.expected_extra_pushes == 1 else []
    need(args.expected_extra_pushes in (0, 1),
         "R1.3 fixtures admit only zero or one extra nonvolatile push")
    need(row.get("extra_nonvolatile_push_order", []) == expected_registers,
         "saved nonvolatile register set/order differs from the fixture contract")
    need(int(row.get("pushed_nonvolatile_bytes", -1)) == 8 * (1 + args.expected_extra_pushes),
         "saved-register push byte count mismatch")

    local_end = 0x80 + 16 * args.expected_slots
    if args.expected_nativebuffer_capacity:
        need(args.expected_nativebuffer_capacity == 1,
             "R1.3 boundary fixture NativeBuffer capacity must be exactly one")
        layout = row.get("native_buffer_frame_layout")
        buffer = validate_buffer_layout(layout, scratch_end, local_end)
        required = buffer["frame_end"]
        need(len(row.get("native_buffer_local_objects", [])) == 1,
             "NativeBuffer compiler-owned local object record is missing")
        need(bool(row.get("native_buffer_guard_events")) and
             row.get("native_buffer_guard_profile") is not None,
             "NativeBuffer guard initialization/check lifecycle evidence is missing")
        call_sites = plan.get("ast_call_sites", [])
        memory_fills = [item for item in call_sites
                        if item.get("builtin_identity") == "MemoryFill"]
        need(len(memory_fills) == 1, "expected one MemoryFill AST call site")
        fill = memory_fills[0]
        fill_evidence = {
            "mode": fill.get("scratch_sizing_mode"),
            "length": fill.get("scratch_length_constant"),
            "raw": fill.get("scratch_byte_extent"),
            "aligned": fill.get("scratch_aligned_extent_bytes"),
        }
        need(fill_evidence["mode"] == "constant_length" and
             int(fill_evidence["length"] if fill_evidence["length"] is not None else -1) == 1 and
             int(fill_evidence["raw"] if fill_evidence["raw"] is not None else -1) == 1 and
             int(fill_evidence["aligned"] if fill_evidence["aligned"] is not None else -1) == 0x10,
             "MemoryFill AST call site does not prove one-byte constant specialization: " +
             json.dumps(fill_evidence, sort_keys=True))
    else:
        need(row.get("native_buffer_frame_layout") is None and
             len(row.get("native_buffer_local_objects", [])) == 0 and
             len(row.get("native_buffer_guard_events", [])) == 0,
             "no-buffer fixture unexpectedly acquired NativeBuffer frame or guard state")
        required = max(0xF8, scratch_end)
        buffer = None

    need(required <= MAX_FRAME,
         f"required local extent {required:#x} exceeds 1 MiB")
    expected_frame = align_up(required + 8 * args.expected_extra_pushes, 16) - 8 * args.expected_extra_pushes
    need(expected_frame <= MAX_FRAME,
         f"aligned frame {expected_frame:#x} exceeds 1 MiB")
    need(expected_frame == args.expected_frame,
         f"independently derived frame {expected_frame:#x} != expected {args.expected_frame:#x}")
    need(int(row.get("required_local_bytes", -1)) == required,
         "ownership ledger RequiredLocalBytes mismatch")
    need(int(row.get("sub_allocation_bytes", -1)) == expected_frame,
         "ownership ledger SubAllocationBytes mismatch")
    total_delta = 8 * (1 + args.expected_extra_pushes) + expected_frame
    need(int(row.get("total_stack_delta_bytes", -1)) == total_delta and total_delta % 16 == 8,
         "total RSP delta or Win64 alignment invariant mismatch")
    return {
        "slot_count": args.expected_slots, "temp_slots": args.expected_temp_slots,
        "scratch_position": scratch_position, "scratch_end": scratch_end,
        "required_local_bytes": required, "frame_size": expected_frame,
        "extra_pushes": expected_registers, "total_stack_delta_bytes": total_delta,
        "native_buffer": buffer,
    }


def verify_image(args) -> dict:
    image = args.exe.read_bytes()
    metadata_bytes = args.metadata.read_bytes()
    ledger = json.loads(metadata_bytes.decode("utf-8-sig"))
    need(int(ledger.get("schema_version", 0)) == 1,
         "ownership ledger schema_version mismatch")
    if args.expected_source_sha:
        need(str(ledger.get("source_commit", "")).lower() == args.expected_source_sha.lower(),
             "ownership ledger source_commit differs from tested candidate SHA")
    records = [row for row in ledger.get("functions", [])
               if row.get("symbol") == args.symbol]
    need(len(records) == 1,
         f"expected exactly one ownership-ledger function named {args.symbol}")
    row = records[0]
    frame_report = validate_metadata_record(row, args)

    pe = parse_pe(image)
    pdata = read_runtime_functions(image, pe)
    text_section = pe["sections"][".text"]
    code_start = int(row.get("code_start_offset", -1))
    code_end = int(row.get("code_end_offset", -1))
    prologue_end = int(row.get("prologue_end_offset", -1))
    need(0 <= code_start < code_end <= text_section["raw_size"],
         "ownership-ledger code range escapes .text")
    need(code_start < prologue_end <= code_end,
         "ownership-ledger prologue range escapes function code")
    begin_rva = text_section["virtual_address"] + code_start
    end_rva = text_section["virtual_address"] + code_end
    matches = [item for item in pdata
               if item["begin_rva"] == begin_rva and item["end_rva"] == end_rva]
    need(len(matches) == 1,
         "target function does not map to exactly one raw RUNTIME_FUNCTION record")
    runtime_function = matches[0]
    unwind = decode_unwind(image, pe, runtime_function["unwind_rva"])
    prolog = image[text_section["raw_pointer"] + code_start:
                   text_section["raw_pointer"] + code_start + unwind["prolog_size"]]
    need(prologue_end - code_start == unwind["prolog_size"],
         "ownership-ledger prologue boundary differs from raw UNWIND_INFO.SizeOfProlog")

    expected_registers = ["RDI"] if args.expected_extra_pushes == 1 else []
    decoded = decode_prologue(prolog, args.expected_frame, expected_registers)
    need(unwind["alloc"] == args.expected_frame,
         "raw .xdata allocation differs from independently derived frame size")
    expected_push_ids = sorted([NONVOL["RBP"]] + [NONVOL[r] for r in expected_registers])
    actual_push_ids = sorted(item["register_id"] for item in unwind["pushes"])
    need(actual_push_ids == expected_push_ids,
         f"raw .xdata PUSH_NONVOL register IDs {actual_push_ids} != {expected_push_ids}")
    need(unwind["allocation"]["op_info"] ==
         (1 if args.expected_frame >= 0x80000 else 0),
         "UWOP_ALLOC_LARGE OpInfo encoding does not match the frame boundary")
    need(unwind["allocation"]["code_offset"] == decoded["allocation_end"],
         "UWOP_ALLOC_LARGE CodeOffset does not terminate at the raw SUB RSP instruction")
    need(unwind["set_frame_code_offsets"] == [unwind["prolog_size"]],
         "UWOP_SET_FPREG CodeOffset does not terminate at the raw frame-pointer instruction")
    for item in unwind["pushes"]:
        expected_end = 1 if item["register_id"] == NONVOL["RBP"] else 2
        need(item["code_offset"] == expected_end,
             "UWOP_PUSH_NONVOL CodeOffset does not match the decoded PUSH instruction")

    return {
        "schema": "sharnou.a4c4.r1.3.stack-probe-verification.v1",
        "exe": args.exe.name,
        "exe_sha256": sha256(image),
        "metadata_sha256": sha256(metadata_bytes),
        "symbol": args.symbol,
        "stack_reserve": pe["stack_reserve"],
        "stack_commit": pe["stack_commit"],
        "frame_plan": frame_report,
        "runtime_function": {
            "begin_rva": runtime_function["begin_rva"],
            "end_rva": runtime_function["end_rva"],
            "unwind_rva": runtime_function["unwind_rva"],
        },
        "raw_prologue_hex": prolog.hex(),
        "decoded_prologue": decoded,
        "decoded_unwind": unwind,
    }


def build_probe_prologue(frame: int, registers: list[str]) -> bytes:
    need(frame >= PAGE_SIZE, "synthetic probe test frame must be >= 0x1000")
    code = bytearray(emit_push_prefix(registers))
    code.extend(b"\x49\x89\xE2")                    # mov r10,rsp
    code.extend(b"\x49\x81\xEA" + struct.pack("<I", frame))  # sub r10,frame
    code.extend(b"\x48\x89\xE0")                    # mov rax,rsp
    loop_start = len(code)
    code.extend(b"\x48\x2D\x00\x10\x00\x00")       # sub rax,0x1000
    code.extend(b"\x4C\x39\xD0")                    # cmp rax,r10
    branch_start = len(code)
    code.extend(b"\x0F\x86\x00\x00\x00\x00")       # jbe final
    code.extend(b"\x85\x00")                        # test dword ptr [rax],eax
    jump_start = len(code)
    code.extend(b"\xE9\x00\x00\x00\x00")            # jmp loop
    final_start = len(code)
    code.extend(b"\x4C\x89\xD0")                    # mov rax,r10
    code.extend(b"\x85\x00")                        # final touch
    code.extend(b"\x48\x81\xEC" + struct.pack("<I", frame))
    code.extend(LEA_RBP_RSP_F0)
    struct.pack_into("<i", code, branch_start + 2, final_start - (branch_start + 6))
    struct.pack_into("<i", code, jump_start + 1, loop_start - (jump_start + 5))
    return bytes(code)


def build_direct_prologue(frame: int, registers: list[str]) -> bytes:
    return emit_push_prefix(registers) + b"\x48\x81\xEC" + struct.pack("<I", frame) + LEA_RBP_RSP_F0


def run_adversarial(args, image: bytes, pe: dict, pdata_record: dict,
                    row: dict, unwind: dict, prolog: bytes,
                    decoded_actual: dict) -> list[dict]:
    results = []

    def expect_reject(name: str, action, expected_reason: str | None = None) -> None:
        try:
            action()
        except R13Error as error:
            diagnostic = str(error)
            if expected_reason is not None:
                need(
                    expected_reason in diagnostic,
                    f"{name} rejected for the wrong reason: expected {expected_reason!r}; got {diagnostic!r}",
                )
            results.append({"name": name, "rejected": True, "diagnostic": diagnostic})
            return
        raise R13Error("adversarial mutation was accepted: " + name)

    expected_registers = ["RDI"] if args.expected_extra_pushes == 1 else []

    # 1. Threshold off-by-one: a short frame cannot be routed through the probe,
    # and a frame at/above 0x1000 cannot use a direct SUB RSP.
    def threshold_mutation():
        if args.expected_frame < PAGE_SIZE:
            mutated = bytearray(prolog)
            start = decoded_actual["allocation_start"]
            struct.pack_into("<I", mutated, start + 3, PAGE_SIZE)
            decode_prologue(bytes(mutated), args.expected_frame, expected_registers)
        else:
            decode_prologue(build_direct_prologue(args.expected_frame, expected_registers),
                            args.expected_frame, expected_registers)
    expect_reject("threshold_off_by_one", threshold_mutation)

    # Mutate the tested image's actual probe prologue for all probe-path
    # fixtures. The below-threshold fixture has no probe bytes, so it uses a
    # separately generated 0x1008 instruction stream for decoder-negative tests.
    control = bytearray(
        prolog if args.expected_frame >= PAGE_SIZE
        else build_probe_prologue(0x1008, expected_registers)
    )
    # Probe-path mutations must be decoded against the frame actually emitted
    # for this fixture. Only the below-threshold 0x0FF8 fixture uses the
    # synthetic 0x1008 control stream because it has no probe prologue.
    mutation_expected_frame = (
        args.expected_frame if args.expected_frame >= PAGE_SIZE else 0x1008
    )

    # 2. Omitted page touch.
    def omitted_touch():
        index = control.find(b"\x85\x00")
        need(index >= 0, "synthetic probe fixture has no test touch to mutate")
        mutated = bytearray(control)
        mutated[index:index + 2] = b"\x90\x90"
        decode_prologue(bytes(mutated), mutation_expected_frame, expected_registers)
    expect_reject(
        "omitted_page_touch", omitted_touch,
        "probe loop is missing TEST DWORD PTR [RAX],EAX page touch",
    )

    # 3. Wrong branch condition/target.
    def wrong_branch():
        index = control.find(b"\x0F\x86")
        need(index >= 0, "synthetic probe fixture has no JBE to mutate")
        mutated = bytearray(control)
        mutated[index + 1] = 0x85  # JNE is not the required unsigned <= boundary.
        decode_prologue(bytes(mutated), mutation_expected_frame, expected_registers)
    expect_reject(
        "wrong_branch_condition", wrong_branch,
        "probe loop must use JBE to reach the final-page touch",
    )

    # 4. Incorrect loop bound.
    def wrong_loop_bound():
        index = control.find(b"\x48\x2D\x00\x10\x00\x00")
        need(index >= 0, "synthetic probe fixture has no page decrement")
        mutated = bytearray(control)
        mutated[index + 2:index + 6] = struct.pack("<I", 0x2000)
        decode_prologue(bytes(mutated), mutation_expected_frame, expected_registers)
    expect_reject(
        "incorrect_loop_bound", wrong_loop_bound,
        "probe loop must decode SUB RAX,0x1000",
    )

    # 5. Stale/undersized AST scratch plan.
    def undersized_scratch():
        bad = copy.deepcopy(row)
        if args.expected_scratch_aligned > 0:
            bad["scratch_plan"]["scratch_aligned_demand_bytes"] = (
                args.expected_scratch_aligned - 0x10
            )
        else:
            # A zero-demand plan cannot be made smaller in bytes; move its
            # reported base backward into the local/temp slot extent instead.
            bad["scratch_plan"]["scratch_position"] -= 0x10
            bad["scratch_plan"]["scratch_end_offset"] -= 0x10
        validate_metadata_record(bad, args)
    expect_reject("undersized_scratch_plan", undersized_scratch)

    # 6. Frame alignment drift.
    def alignment_drift():
        bad = copy.deepcopy(row)
        bad["sub_allocation_bytes"] = args.expected_frame + 8
        validate_metadata_record(bad, args)
    expect_reject("frame_alignment_drift", alignment_drift)

    # 7. NativeBuffer guard extent overlap. Construct a valid independent
    # one-byte guard layout even for a no-buffer probe, then move its leading
    # guard into the scratch extent.
    def extent_overlap():
        scratch_position = 0x80 + 16 * args.expected_slots + 16 * args.expected_temp_slots
        scratch_end = scratch_position + args.expected_scratch_aligned
        local_end = 0x80 + 16 * args.expected_slots
        base = align_up(max(0x100, scratch_end), 16)
        layout = {
            "schema": "sharnou.native-buffer-frame-layout.v1",
            "frame_base_offset": base,
            "frame_end_offset": base + 0x30,
            "buffer_storage_bytes": 0x30,
            "alignment": 16,
            "guard_bytes": 16,
            "requested_buffers": [{
                "capacity_bytes": 1, "element_type": "U8",
                "access": "write_only", "descriptor_offset": 0x80,
            }],
            "allocations": [{
                "leading_guard_offset": base,
                "payload_offset": base + 0x10,
                "trailing_guard_offset": base + 0x11,
                "storage_end_offset": base + 0x21,
                "next_allocation_offset": base + 0x30,
            }],
        }
        # Keep the canonical frame base intact and move only the leading guard
        # eight bytes into the scratch high-water range.
        layout["allocations"][0]["leading_guard_offset"] = scratch_end - 8
        validate_buffer_layout(layout, scratch_end, local_end)
    expect_reject("nativebuffer_extent_overlap", extent_overlap)

    # 8. More-than-1-MiB frame.
    def over_limit():
        bad = copy.deepcopy(row)
        bad_args = copy.copy(args)
        bad_args.expected_nativebuffer_capacity = 0
        bad_args.expected_scratch_raw = MAX_FRAME + 0x10
        bad_args.expected_scratch_aligned = MAX_FRAME + 0x10
        scratch_position = 0x80 + 16 * args.expected_slots + 16 * args.expected_temp_slots
        scratch_end = scratch_position + bad_args.expected_scratch_aligned
        bad["native_buffer_frame_layout"] = None
        bad["native_buffer_local_objects"] = []
        bad["native_buffer_guard_events"] = []
        bad["native_buffer_guard_profile"] = None
        bad["scratch_demand_bytes"] = bad_args.expected_scratch_raw
        bad["scratch_aligned_demand_bytes"] = bad_args.expected_scratch_aligned
        bad["required_local_bytes"] = scratch_end
        bad["scratch_plan"]["scratch_byte_demand"] = bad_args.expected_scratch_raw
        bad["scratch_plan"]["scratch_aligned_demand_bytes"] = bad_args.expected_scratch_aligned
        bad["scratch_plan"]["scratch_end_offset"] = scratch_end
        validate_metadata_record(bad, bad_args)
    expect_reject("over_1mib_frame", over_limit)

    # 9. Corrupt the raw .xdata allocation payload and require the independent
    # decoder to disagree with the expected frame.
    def raw_unwind_mismatch():
        mutated = bytearray(image)
        operand_offsets = unwind["allocation"]["operand_file_offsets"]
        need(bool(operand_offsets), "raw unwind allocation has no payload offset")
        word = u16(mutated, operand_offsets[0])
        struct.pack_into("<H", mutated, operand_offsets[0], (word + 1) & 0xFFFF)
        changed = decode_unwind(bytes(mutated), pe, pdata_record["unwind_rva"])
        need(changed["alloc"] == args.expected_frame,
             "mutated raw .xdata allocation unexpectedly still matches the expected frame")
    expect_reject("raw_unwind_allocation_mismatch", raw_unwind_mismatch)

    need(len(results) == 9, f"expected 9 adversarial cases, executed {len(results)}")
    return results


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--exe", required=True, type=Path)
    parser.add_argument("--metadata", required=True, type=Path)
    parser.add_argument("--symbol", default="probe_target")
    parser.add_argument("--expected-frame", required=True, type=lambda value: int(value, 0))
    parser.add_argument("--expected-extra-pushes", required=True, type=int)
    parser.add_argument("--expected-slots", required=True, type=int)
    parser.add_argument("--expected-temp-slots", required=True, type=int)
    parser.add_argument("--expected-scratch-raw", required=True, type=int)
    parser.add_argument("--expected-scratch-aligned", required=True, type=lambda value: int(value, 0))
    parser.add_argument("--expected-nativebuffer-capacity", type=int, default=0)
    parser.add_argument("--expected-stack-reserve", type=lambda value: int(value, 0), default=STACK_RESERVE)
    parser.add_argument("--expected-stack-commit", type=lambda value: int(value, 0), default=STACK_COMMIT)
    parser.add_argument("--expected-source-sha", default="")
    parser.add_argument("--run-adversarial", action="store_true")
    parser.add_argument("--out-report", required=True, type=Path)
    args = parser.parse_args()

    try:
        need(args.expected_frame <= MAX_FRAME,
             "expected frame exceeds the 1 MiB compiler allocation policy")
        need(args.expected_extra_pushes in (0, 1),
             "only zero-push and one-push R1.3 fixture classes are admitted")
        need(args.expected_nativebuffer_capacity in (0, 1),
             "fixture NativeBuffer capacity must be 0 or 1")
        need(args.expected_stack_reserve == STACK_RESERVE and
             args.expected_stack_commit == STACK_COMMIT,
             "requested stack header policy differs from the R1.3 contract")

        image = args.exe.read_bytes()
        metadata_bytes = args.metadata.read_bytes()
        ledger = json.loads(metadata_bytes.decode("utf-8-sig"))
        need(int(ledger.get("schema_version", 0)) == 1,
             "ownership ledger schema_version mismatch")
        if args.expected_source_sha:
            need(str(ledger.get("source_commit", "")).lower() == args.expected_source_sha.lower(),
                 "ownership ledger source_commit differs from exact candidate SHA")
        rows = [row for row in ledger.get("functions", [])
                if row.get("symbol") == args.symbol]
        need(len(rows) == 1, f"expected one ledger function named {args.symbol}")
        row = rows[0]
        frame_report = validate_metadata_record(row, args)
        pe = parse_pe(image)
        pdata = read_runtime_functions(image, pe)
        text_section = pe["sections"][".text"]
        code_start = int(row.get("code_start_offset", -1))
        code_end = int(row.get("code_end_offset", -1))
        prologue_end = int(row.get("prologue_end_offset", -1))
        need(0 <= code_start < code_end <= text_section["raw_size"],
             "ownership-ledger function code range escapes .text")
        need(code_start < prologue_end <= code_end,
             "ownership-ledger prologue range escapes function code")
        begin_rva = text_section["virtual_address"] + code_start
        end_rva = text_section["virtual_address"] + code_end
        matches = [item for item in pdata
                   if item["begin_rva"] == begin_rva and item["end_rva"] == end_rva]
        need(len(matches) == 1,
             "target function does not map to exactly one raw RUNTIME_FUNCTION")
        runtime_function = matches[0]
        unwind = decode_unwind(image, pe, runtime_function["unwind_rva"])
        prolog_offset = text_section["raw_pointer"] + code_start
        prolog = image[prolog_offset:prolog_offset + unwind["prolog_size"]]
        need(prologue_end - code_start == unwind["prolog_size"],
             "ownership-ledger prologue boundary differs from raw UNWIND_INFO.SizeOfProlog")
        expected_registers = ["RDI"] if args.expected_extra_pushes == 1 else []
        decoded = decode_prologue(prolog, args.expected_frame, expected_registers)
        need(unwind["alloc"] == args.expected_frame,
             "raw .xdata allocation differs from independently computed frame")
        expected_push_ids = sorted([NONVOL["RBP"]] + [NONVOL[r] for r in expected_registers])
        actual_push_ids = sorted(item["register_id"] for item in unwind["pushes"])
        need(actual_push_ids == expected_push_ids,
             f"raw .xdata push set {actual_push_ids} != expected {expected_push_ids}")
        expected_op_info = 1 if args.expected_frame >= 0x80000 else 0
        need(unwind["allocation"]["opcode"] == 1 and
             unwind["allocation"]["op_info"] == expected_op_info,
             "UWOP_ALLOC_LARGE OpInfo does not match the expected frame size range")
        need(unwind["allocation"]["code_offset"] == decoded["allocation_end"],
             "UWOP_ALLOC_LARGE CodeOffset does not match the final SUB RSP instruction")
        need(unwind["set_frame_code_offsets"] == [unwind["prolog_size"]],
             "UWOP_SET_FPREG CodeOffset does not match the final LEA RBP instruction")
        for push in unwind["pushes"]:
            expected_end = 1 if push["register_id"] == NONVOL["RBP"] else 2
            need(push["code_offset"] == expected_end,
                 "UWOP_PUSH_NONVOL CodeOffset does not match its raw PUSH instruction")

        report = {
            "schema": "sharnou.a4c4.r1.3.stack-probe-verification.v1",
            "exe": args.exe.name,
            "exe_sha256": sha256(image),
            "metadata_sha256": sha256(metadata_bytes),
            "candidate_commit": str(ledger.get("source_commit", "")).lower(),
            "symbol": args.symbol,
            "stack_reserve": pe["stack_reserve"],
            "stack_commit": pe["stack_commit"],
            "frame_plan": frame_report,
            "runtime_function": {
                "begin_rva": runtime_function["begin_rva"],
                "end_rva": runtime_function["end_rva"],
                "unwind_rva": runtime_function["unwind_rva"],
            },
            "raw_prologue_hex": prolog.hex(),
            "decoded_prologue": decoded,
            "decoded_unwind": unwind,
            "adversarial": [],
        }
        if args.run_adversarial:
            report["adversarial"] = run_adversarial(
                args, image, pe, runtime_function, row, unwind, prolog, decoded
            )
            report["adversarial_count"] = len(report["adversarial"])
        args.out_report.parent.mkdir(parents=True, exist_ok=True)
        args.out_report.write_text(
            json.dumps(report, sort_keys=True, indent=2) + "\n", encoding="utf-8"
        )
        print(
            "R1.3 stack-probe verification: PASS; frame=0x%X; reserve=0x%X; "
            "commit=0x%X; route=%s; executed_touches=%d; adversarial=%d"
            % (
                args.expected_frame, pe["stack_reserve"], pe["stack_commit"],
                decoded["route"], decoded["executed_stack_touch_count"],
                len(report["adversarial"]),
            )
        )
    except (R13Error, OSError, ValueError, KeyError, struct.error) as error:
        print("R1.3 stack-probe verification FAIL: " + str(error), file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
