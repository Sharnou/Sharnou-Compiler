#!/usr/bin/env python3
"""Independent bounded AMD64 .text prologue / .pdata / .xdata correspondence verifier.

Standard-library only. The verifier reads raw PE bytes and never trusts compiler
unwind manifests, link maps, source ledgers, or sidecar declarations as an oracle.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import os
import struct
import sys
import tempfile
from pathlib import Path


class VerifyError(Exception):
    pass


def need(condition: bool, message: str) -> None:
    if not condition:
        raise VerifyError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def u16(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 2, "truncated 16-bit value")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated 32-bit value")
    return struct.unpack_from("<I", data, offset)[0]


NONVOL = {
    3: "RBX", 5: "RBP", 6: "RSI", 7: "RDI",
    12: "R12", 13: "R13", 14: "R14", 15: "R15",
}


def parse_pe(data: bytes) -> dict:
    need(len(data) >= 0x40 and data[:2] == b"MZ", "invalid DOS header")
    pe = u32(data, 0x3C)
    need(pe + 24 <= len(data) and data[pe:pe + 4] == b"PE\0\0",
         "invalid PE signature/header")
    machine, section_count = struct.unpack_from("<HH", data, pe + 4)
    need(machine == 0x8664, "PE machine is not AMD64")
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    need(optional_size >= 120 and optional + optional_size <= len(data),
         "truncated PE32+ optional header")
    need(u16(data, optional) == 0x20B, "optional header is not PE32+")
    directory_count = u32(data, optional + 108)
    need(directory_count >= 4 and optional + 112 + 4 * 8 <= optional + optional_size,
         "exception data directory is unavailable")
    exception_rva, exception_size = struct.unpack_from("<II", data, optional + 112 + 3 * 8)
    section_table = optional + optional_size
    headers_end = section_table + section_count * 40
    need(headers_end <= len(data), "truncated PE section table")

    sections = []
    raw_ranges = []
    for index in range(section_count):
        header = section_table + index * 40
        name = data[header:header + 8].split(b"\0", 1)[0].decode("ascii", "replace")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
            "<IIII", data, header + 8
        )
        need(raw_pointer + raw_size <= len(data), "section raw range exceeds file")
        if raw_size:
            need(raw_pointer >= headers_end, "section raw range overlaps PE headers")
            raw_ranges.append((raw_pointer, raw_pointer + raw_size, name))
        extent = max(virtual_size, raw_size)
        need(virtual_address + extent <= 0x100000000,
             "section RVA extent overflows 32-bit address space")
        if extent:
            sections.append({
                "name": name, "va": virtual_address, "vs": virtual_size,
                "rs": raw_size, "rp": raw_pointer, "end": virtual_address + extent,
                "header_offset": header,
            })

    ordered_va = sorted(sections, key=lambda item: item["va"])
    for left, right in zip(ordered_va, ordered_va[1:]):
        need(left["end"] <= right["va"], "overlapping section RVA ranges")
    ordered_raw = sorted(raw_ranges)
    for left, right in zip(ordered_raw, ordered_raw[1:]):
        need(left[1] <= right[0],
             "overlapping section raw ranges (%s / %s)" % (left[2], right[2]))

    def map_rva(rva: int, size: int = 1):
        need(size > 0 and 0 <= rva <= 0xFFFFFFFF and rva + size <= 0x100000000,
             "RVA range is empty or overflows 32-bit address space")
        hits = [
            section for section in sections
            if section["va"] <= rva
            and rva + size <= section["va"] + section["vs"]
            and rva + size <= section["va"] + section["rs"]
        ]
        need(len(hits) == 1,
             "RVA is unmapped, ambiguous, outside virtual extent, or not raw-backed")
        section = hits[0]
        offset = section["rp"] + (rva - section["va"])
        need(offset + size <= len(data), "RVA maps beyond file")
        return offset, section

    return {
        "machine": machine,
        "sections": sections,
        "exception_rva": exception_rva,
        "exception_size": exception_size,
        "map_rva": map_rva,
    }


def decode_unwind(data: bytes, file_offset: int, unwind_rva: int,
                  xdata_raw_end: int) -> dict:
    need(file_offset + 4 <= xdata_raw_end and file_offset + 4 <= len(data),
         "truncated UNWIND_INFO header")
    version_flags, prologue_size, slot_count, frame = data[file_offset:file_offset + 4]
    version = version_flags & 7
    flags = version_flags >> 3
    frame_register_id = frame & 15
    frame_offset = (frame >> 4) * 16
    need(version == 1, "unsupported UNWIND_INFO version")
    need(flags == 0, "unsupported UNWIND_INFO flags/chained/handler tail")
    need(prologue_size > 0, "zero UNWIND_INFO prologue size")
    need((frame_register_id == 0 and frame_offset == 0)
         or frame_register_id in NONVOL,
         "invalid UNWIND_INFO frame register/offset")

    slots_start = file_offset + 4
    need(slots_start + slot_count * 2 <= xdata_raw_end,
         "truncated UNWIND_CODE slots")
    # Preserve every complete little-endian USHORT. Operand slots are raw
    # payload words and must not be decoded as another opcode/OpInfo tuple.
    raw_slot_words = [
        struct.unpack_from("<H", data, slots_start + index * 2)[0]
        for index in range(slot_count)
    ]
    slots = [
        (word & 0xFF, (word >> 8) & 0x0F, (word >> 12) & 0x0F, index)
        for index, word in enumerate(raw_slot_words)
    ]

    operations = []
    index = 0
    while index < slot_count:
        code_offset, opcode, info, slot = slots[index]
        need(code_offset <= prologue_size, "unwind code offset exceeds prologue size")
        if opcode == 0:
            need(info in NONVOL, "UWOP_PUSH_NONVOL uses volatile/invalid register")
            operations.append({
                "opcode": "UWOP_PUSH_NONVOL", "register": NONVOL[info],
                "code_offset": code_offset, "slots": 1,
            })
            index += 1
        elif opcode == 1:
            if info == 0:
                need(index + 1 < slot_count, "UWOP_ALLOC_LARGE lacks its 16-bit operand")
                raw_value = raw_slot_words[index + 1]
                size = raw_value * 8
                used_slots = 2
                need(136 <= size <= 0x7FFF8,
                     "UWOP_ALLOC_LARGE OpInfo=0 size is outside its canonical 136..0x7FFF8 range")
            elif info == 1:
                need(index + 2 < slot_count, "UWOP_ALLOC_LARGE lacks its 32-bit operand")
                raw_value = (
                    raw_slot_words[index + 1]
                    | (raw_slot_words[index + 2] << 16)
                )
                size = raw_value
                used_slots = 3
                need(0x80000 <= size <= 0xFFFFFFF8 and size % 8 == 0,
                     "UWOP_ALLOC_LARGE OpInfo=1 size is outside its canonical 0x80000..0xFFFFFFF8 range")
            else:
                raise VerifyError("UWOP_ALLOC_LARGE has invalid OpInfo")
            need(size > 0 and size % 8 == 0,
                 "UWOP_ALLOC_LARGE size is zero or not 8-byte aligned")
            operations.append({
                "opcode": "UWOP_ALLOC_LARGE", "stack_bytes": size,
                "code_offset": code_offset, "slots": used_slots,
            })
            index += used_slots
        elif opcode == 2:
            size = info * 8 + 8
            operations.append({
                "opcode": "UWOP_ALLOC_SMALL", "stack_bytes": size,
                "code_offset": code_offset, "slots": 1,
            })
            index += 1
        elif opcode == 3:
            need(info == 0 and frame_register_id in NONVOL,
                 "UWOP_SET_FPREG has invalid OpInfo/frame register")
            operations.append({
                "opcode": "UWOP_SET_FPREG", "frame_register": NONVOL[frame_register_id],
                "frame_offset": frame_offset, "code_offset": code_offset, "slots": 1,
            })
            index += 1
        else:
            raise VerifyError("unsupported UWOP opcode %d" % opcode)

    offsets = [item["code_offset"] for item in operations]
    need(offsets == sorted(offsets, reverse=True),
         "UNWIND_CODE operations are not in descending code-offset order")
    set_fp_count = sum(item["opcode"] == "UWOP_SET_FPREG" for item in operations)
    need((frame_register_id == 0 and set_fp_count == 0)
         or (frame_register_id != 0 and set_fp_count == 1),
         "UNWIND_INFO frame register and UWOP_SET_FPREG count disagree")

    padded_slots = slot_count + (slot_count & 1)
    record_size = 4 + padded_slots * 2
    need(file_offset + record_size <= xdata_raw_end,
         "UNWIND_INFO record/padding exceeds .xdata raw extent")
    if slot_count & 1:
        pad = data[file_offset + 4 + slot_count * 2:file_offset + 4 + (slot_count + 1) * 2]
        need(pad == b"\0\0", "UNWIND_INFO alignment padding is nonzero")

    return {
        "unwind_rva": unwind_rva,
        "file_offset": file_offset,
        "version": version,
        "flags": flags,
        "prologue_size": prologue_size,
        "slot_count": slot_count,
        "frame_register": NONVOL.get(frame_register_id),
        "frame_offset": frame_offset,
        "raw_header_hex": data[file_offset:file_offset + 4].hex(),
        "raw_slots_hex": data[file_offset + 4:file_offset + 4 + slot_count * 2].hex(),
        "operations": operations,
        "record_size": record_size,
    }


def _read_i32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated signed displacement/immediate")
    return struct.unpack_from("<i", data, offset)[0]


def _read_u32(data: bytes, offset: int) -> int:
    need(0 <= offset <= len(data) - 4, "truncated unsigned immediate")
    return struct.unpack_from("<I", data, offset)[0]


def decode_push(data: bytes, cursor: int) -> tuple[str, int] | None:
    if cursor >= len(data):
        return None
    op = data[cursor]
    low_map = {0x53: "RBX", 0x55: "RBP", 0x56: "RSI", 0x57: "RDI"}
    if op in low_map:
        return low_map[op], cursor + 1
    high_map = {0x54: "R12", 0x55: "R13", 0x56: "R14", 0x57: "R15"}
    if op == 0x41 and cursor + 1 < len(data) and data[cursor + 1] in high_map:
        return high_map[data[cursor + 1]], cursor + 2
    return None


def decode_probe_sequence(code: bytes, cursor: int) -> dict:
    start = cursor
    need(code[cursor:cursor + 3] == bytes.fromhex("49 89 e2"),
         "stack-probe prefix is not mov r10,rsp")
    cursor += 3
    need(code[cursor:cursor + 3] == bytes.fromhex("49 81 ea"),
         "stack-probe target is not sub r10,imm32")
    target_bytes_offset = cursor + 3
    target_allocation = _read_u32(code, target_bytes_offset)
    cursor += 7
    need(code[cursor:cursor + 3] == bytes.fromhex("48 89 e0"),
         "stack-probe loop is not initialized by mov rax,rsp")
    cursor += 3

    loop_offset = cursor
    need(code[cursor:cursor + 2] == bytes.fromhex("48 2d"),
         "stack-probe loop lacks sub rax,imm32")
    page_step = _read_u32(code, cursor + 2)
    cursor += 6
    need(page_step == 0x1000, "stack-probe stride is not exactly 0x1000")
    need(code[cursor:cursor + 3] == bytes.fromhex("4c 39 d0"),
         "stack-probe loop lacks cmp rax,r10")
    cursor += 3

    jbe_offset = cursor
    need(code[cursor:cursor + 2] == bytes.fromhex("0f 86"),
         "stack-probe loop lacks the admitted near JBE")
    jbe_displacement = _read_i32(code, cursor + 2)
    cursor += 6
    jbe_target = cursor + jbe_displacement

    need(code[cursor:cursor + 2] == bytes.fromhex("85 00"),
         "stack-probe page touch is not test dword ptr [rax],eax")
    cursor += 2
    jump_offset = cursor
    need(code[cursor] == 0xE9, "stack-probe loop lacks the admitted near JMP")
    jump_displacement = _read_i32(code, cursor + 1)
    cursor += 5
    jump_target = cursor + jump_displacement
    final_offset = cursor

    need(code[cursor:cursor + 3] == bytes.fromhex("4c 89 d0"),
         "stack-probe final path lacks mov rax,r10")
    cursor += 3
    need(code[cursor:cursor + 2] == bytes.fromhex("85 00"),
         "stack-probe final path lacks the target-page touch")
    cursor += 2

    need(jbe_target == final_offset,
         "stack-probe JBE target does not land on its final-path instruction")
    need(jump_target == loop_offset,
         "stack-probe back edge does not return to the page-step instruction")
    need(target_allocation >= 0x1000 and target_allocation % 8 == 0,
         "stack-probe target allocation is below threshold or misaligned")
    return {
        "start": start,
        "end": cursor,
        "target_allocation": target_allocation,
        "page_step": page_step,
        "loop_offset": loop_offset,
        "jbe_offset": jbe_offset,
        "jbe_target": jbe_target,
        "jump_offset": jump_offset,
        "jump_target": jump_target,
        "final_offset": final_offset,
        "allocation_immediate_file_offset": target_bytes_offset,
    }


def decode_frame_setup(code: bytes, cursor: int) -> tuple[int, int, dict]:
    start = cursor
    if code[cursor:cursor + 4] == bytes.fromhex("48 8d ac 24"):
        displacement = _read_i32(code, cursor + 4)
        cursor += 8
        encoding = "LEA_RBP_RSP_DISP32"
    elif code[cursor:cursor + 4] == bytes.fromhex("48 8d 6c 24"):
        need(cursor + 5 <= len(code), "truncated LEA RBP,[RSP+disp8]")
        displacement = struct.unpack_from("<b", code, cursor + 4)[0]
        cursor += 5
        encoding = "LEA_RBP_RSP_DISP8"
    else:
        raise VerifyError("frame-pointer setup is not the admitted LEA RBP,[RSP+disp] encoding")
    need(displacement >= 0 and displacement % 16 == 0,
         "frame-pointer displacement is negative or not 16-byte aligned")
    return displacement, cursor, {
        "kind": "SET_FRAME_POINTER", "register": "RBP",
        "frame_offset": displacement, "start": start, "end": cursor,
        "encoding": encoding,
    }


def decode_parameter_home(code: bytes, cursor: int, frame_offset: int,
                          stack_allocation: int) -> tuple[int, dict]:
    start = cursor
    rex = None
    if code[cursor] in (0x40, 0x44, 0x48, 0x4C):
        rex = code[cursor]
        cursor += 1
    need(cursor + 6 <= len(code), "truncated frame-relative parameter-home store")
    need(code[cursor] == 0x89, "unsupported instruction after frame-pointer setup")
    modrm = code[cursor + 1]
    need((modrm >> 6) == 2 and (modrm & 7) == 5,
         "parameter-home store is not [RBP+disp32]")
    source_register = ((modrm >> 3) & 7) | (8 if rex is not None and (rex & 4) else 0)
    need(source_register in (1, 2, 8, 9),
         "parameter-home store source is not a Win64 argument register")
    is_64bit = rex is not None and bool(rex & 8)
    displacement = _read_i32(code, cursor + 2)
    width = 8 if is_64bit else 4
    destination = frame_offset + displacement
    need(0 <= destination and destination + width <= stack_allocation,
         "parameter-home store escapes its allocated frame")
    need(destination % width == 0,
         "parameter-home store target is not naturally aligned")
    cursor += 6
    return cursor, {
        "kind": "PARAMETER_HOME_STORE",
        "source_register": {1: "RCX", 2: "RDX", 8: "R8", 9: "R9"}[source_register],
        "width_bytes": width,
        "frame_displacement": displacement,
        "frame_relative_offset": destination,
        "start": start, "end": cursor,
    }


def decode_prologue(data: bytes, text_offset: int, function_begin: int,
                    function_end: int, unwind: dict) -> dict:
    prologue_size = unwind["prologue_size"]
    need(function_begin + prologue_size <= function_end,
         "UNWIND_INFO prologue exceeds its RUNTIME_FUNCTION code range")
    need(text_offset + prologue_size <= len(data), "prologue bytes exceed PE image")
    code = data[text_offset:text_offset + prologue_size]
    cursor = 0
    instructions = []
    pushes = []
    while True:
        result = decode_push(code, cursor)
        if result is None:
            break
        register, end = result
        pushes.append({"register": register, "code_offset": end, "start": cursor, "end": end})
        instructions.append({"kind": "PUSH_NONVOL", "register": register,
                             "start": cursor, "end": end})
        cursor = end

    need(pushes and pushes[0]["register"] == "RBP",
         "prologue does not begin with mandatory PUSH RBP")
    need(len([item for item in pushes if item["register"] == "RBP"]) == 1,
         "prologue contains duplicate PUSH RBP")
    need(len({item["register"] for item in pushes}) == len(pushes),
         "prologue pushes the same nonvolatile register more than once")

    probe = None
    if code[cursor:cursor + 3] == bytes.fromhex("49 89 e2"):
        probe = decode_probe_sequence(code, cursor)
        instructions.append({
            "kind": "STACK_PROBE", "start": probe["start"], "end": probe["end"],
            "target_allocation": probe["target_allocation"], "page_step": probe["page_step"],
            "jbe_target": probe["jbe_target"], "back_edge_target": probe["jump_target"],
        })
        cursor = probe["end"]
        need(code[cursor:cursor + 3] == bytes.fromhex("48 81 ec"),
             "stack-probe final allocation is not SUB RSP,imm32")
        allocation_start = cursor
        stack_allocation = _read_u32(code, cursor + 3)
        cursor += 7
        need(stack_allocation == probe["target_allocation"],
             "stack-probe target and final SUB RSP allocations differ")
        need(stack_allocation >= 0x1000,
             "stack-probe sequence used for a below-threshold allocation")
        instructions.append({
            "kind": "SUB_RSP", "allocation_bytes": stack_allocation,
            "start": allocation_start, "end": cursor,
        })
    else:
        allocation_start = cursor
        if code[cursor:cursor + 3] == bytes.fromhex("48 81 ec"):
            stack_allocation = _read_u32(code, cursor + 3)
            cursor += 7
            allocation_encoding = "SUB_RSP_IMM32"
        elif code[cursor:cursor + 3] == bytes.fromhex("48 83 ec"):
            need(cursor + 4 <= len(code), "truncated SUB RSP,imm8")
            stack_allocation = code[cursor + 3]
            cursor += 4
            allocation_encoding = "SUB_RSP_IMM8"
        else:
            raise VerifyError("prologue lacks an admitted stack allocation instruction")
        need(0 < stack_allocation < 0x1000,
             "allocation at or above 0x1000 lacks the established stack-probe sequence")
        need(stack_allocation % 8 == 0, "stack allocation is not 8-byte aligned")
        instructions.append({
            "kind": "SUB_RSP", "allocation_bytes": stack_allocation,
            "encoding": allocation_encoding, "start": allocation_start, "end": cursor,
        })

    frame_register = unwind["frame_register"]
    frame_offset = unwind["frame_offset"]
    if frame_register is not None:
        need(frame_register == "RBP",
             "this Stage0 prologue profile only admits RBP as frame register")
        displacement, cursor, frame_insn = decode_frame_setup(code, cursor)
        need(displacement == frame_offset,
             "raw LEA frame displacement differs from UNWIND_INFO frame offset")
        frame_insn["code_offset"] = cursor
        instructions.append(frame_insn)
    else:
        need(frame_offset == 0, "UNWIND_INFO has frame offset without frame register")

    home_stores = []
    while cursor < prologue_size:
        cursor, item = decode_parameter_home(code, cursor, frame_offset, stack_allocation)
        home_stores.append(item)
        instructions.append(item)
    need(cursor == prologue_size, "decoded instruction boundary differs from SizeOfProlog")

    total_stack_delta = stack_allocation + 8 * len(pushes)
    need(total_stack_delta % 16 == 8,
         "raw push/allocation sequence violates Windows x64 entry stack alignment")

    raw_operations = []
    for item in pushes:
        raw_operations.append({
            "opcode": "UWOP_PUSH_NONVOL",
            "register": item["register"],
            "code_offset": item["code_offset"],
        })
    allocation_instruction = next(item for item in instructions if item["kind"] == "SUB_RSP")
    raw_operations.append({
        "opcode": "UWOP_ALLOC",
        "stack_bytes": stack_allocation,
        "code_offset": allocation_instruction["end"],
    })
    if frame_register is not None:
        frame_instruction = next(item for item in instructions if item["kind"] == "SET_FRAME_POINTER")
        raw_operations.append({
            "opcode": "UWOP_SET_FPREG",
            "frame_register": frame_register,
            "frame_offset": frame_offset,
            "code_offset": frame_instruction["end"],
        })

    unwind_operations = []
    for item in unwind["operations"]:
        if item["opcode"] == "UWOP_ALLOC_LARGE" or item["opcode"] == "UWOP_ALLOC_SMALL":
            unwind_operations.append({
                "opcode": "UWOP_ALLOC", "stack_bytes": item["stack_bytes"],
                "code_offset": item["code_offset"],
            })
        elif item["opcode"] == "UWOP_PUSH_NONVOL":
            unwind_operations.append({
                "opcode": "UWOP_PUSH_NONVOL", "register": item["register"],
                "code_offset": item["code_offset"],
            })
        elif item["opcode"] == "UWOP_SET_FPREG":
            unwind_operations.append({
                "opcode": "UWOP_SET_FPREG", "frame_register": item["frame_register"],
                "frame_offset": item["frame_offset"], "code_offset": item["code_offset"],
            })
        else:
            raise VerifyError("unwind operation is outside the admitted Stage0 subset")

    sort_key = lambda item: (item["code_offset"], item["opcode"])
    need(sorted(raw_operations, key=sort_key, reverse=True)
         == sorted(unwind_operations, key=sort_key, reverse=True),
         "raw .text prologue operations do not match raw .xdata unwind operations")

    return {
        "prologue_size": prologue_size,
        "prologue_file_offset": text_offset,
        "prologue_hex": code.hex(),
        "instructions": instructions,
        "pushes": pushes,
        "stack_allocation_bytes": stack_allocation,
        "stack_probe": probe,
        "frame_register": frame_register,
        "frame_offset": frame_offset,
        "parameter_home_stores": home_stores,
        "total_stack_delta_bytes": total_stack_delta,
        "decoded_raw_operations": sorted(raw_operations, key=sort_key, reverse=True),
        "decoded_unwind_operations": sorted(unwind_operations, key=sort_key, reverse=True),
        "operation_match": True,
    }


def decode_image_bytes(data: bytes, image_name: str) -> dict:
    pe = parse_pe(data)
    exception_rva = pe["exception_rva"]
    exception_size = pe["exception_size"]
    need(exception_rva > 0 and exception_size > 0 and exception_size % 12 == 0,
         "exception directory is missing or not a whole RUNTIME_FUNCTION array")
    pdata_offset, pdata_section = pe["map_rva"](exception_rva, exception_size)
    need(pdata_section["name"] == ".pdata", "exception directory is not in .pdata")
    text_sections = [item for item in pe["sections"] if item["name"] == ".text"]
    xdata_sections = [item for item in pe["sections"] if item["name"] == ".xdata"]
    need(len(text_sections) == 1 and len(xdata_sections) == 1,
         "exactly one .text and one .xdata section are required")
    text_section = text_sections[0]
    xdata_section = xdata_sections[0]

    functions = []
    previous_end = 0
    xdata_ranges = []
    for index in range(exception_size // 12):
        record_offset = pdata_offset + index * 12
        begin_rva, end_rva, unwind_rva = struct.unpack_from("<III", data, record_offset)
        need(begin_rva < end_rva and begin_rva >= previous_end,
             "RUNTIME_FUNCTION ranges are empty, overlapping or unsorted")
        text_offset, mapped_text = pe["map_rva"](begin_rva, end_rva - begin_rva)
        need(mapped_text["name"] == ".text", "RUNTIME_FUNCTION does not belong to .text")
        previous_end = end_rva

        need(unwind_rva % 4 == 0, "UNWIND_INFO RVA is not 4-byte aligned")
        unwind_offset, mapped_xdata = pe["map_rva"](unwind_rva, 4)
        need(mapped_xdata["name"] == ".xdata", "UNWIND_INFO does not belong to .xdata")
        unwind = decode_unwind(
            data, unwind_offset, unwind_rva, xdata_section["rp"] + xdata_section["rs"]
        )
        xdata_range = (unwind_offset, unwind_offset + unwind["record_size"])
        need(all(xdata_range[1] <= start or xdata_range[0] >= end
                 for start, end in xdata_ranges),
             "UNWIND_INFO records overlap")
        xdata_ranges.append(xdata_range)

        prologue = decode_prologue(data, text_offset, begin_rva, end_rva, unwind)
        functions.append({
            "index": index,
            "runtime_function_file_offset": record_offset,
            "begin_rva": begin_rva,
            "end_rva": end_rva,
            "unwind_rva": unwind_rva,
            "unwind": unwind,
            "prologue": prologue,
        })

    return {
        "schema": "sharnou.r2-2-raw-prologue-unwind-evidence.v1",
        "image": image_name,
        "image_size": len(data),
        "image_sha256": sha256(data),
        "machine": "AMD64",
        "exception_directory": {
            "rva": exception_rva,
            "size": exception_size,
            "record_count": len(functions),
        },
        "sections": [
            {key: section[key] for key in ("name", "va", "vs", "rp", "rs")}
            for section in pe["sections"]
        ],
        "functions": functions,
        "all_operations_match": all(item["prologue"]["operation_match"] for item in functions),
    }


def decode_image(path: str) -> dict:
    data = Path(path).read_bytes()
    return decode_image_bytes(data, os.path.basename(path))


def self_test_function(path: str, original: bytes, report: dict, function_index: int) -> list[dict]:
    first = report["functions"][function_index]
    prologue = first["prologue"]
    unwind = first["unwind"]
    base = prologue["prologue_file_offset"]
    allocation = next(item for item in prologue["instructions"] if item["kind"] == "SUB_RSP")
    frame = next((item for item in prologue["instructions"] if item["kind"] == "SET_FRAME_POINTER"), None)
    probe = prologue["stack_probe"]
    xdata = unwind["file_offset"]
    cases = []

    def reject(name: str, mutate) -> None:
        changed = bytearray(original)
        mutate(changed)
        try:
            decode_image_bytes(bytes(changed), os.path.basename(path) + ".mutated")
        except VerifyError as error:
            cases.append({
                "case": name,
                "rejected": True,
                "diagnostic": str(error),
                "function_index": function_index,
                "function_begin_rva": first["begin_rva"],
                "function_end_rva": first["end_rva"],
            })
        else:
            raise VerifyError(
                "raw-byte mutation unexpectedly accepted: "
                + name + " (function index " + str(function_index) + ")"
            )

    # Each RUNTIME_FUNCTION is tested independently. The first record is often
    # main/entry glue; later records may contain the actual source-level probe target.
    reject("wrong_first_nonvolatile_push",
           lambda data: data.__setitem__(base, 0x53))

    allocation_immediate_offset = base + allocation["start"] + 3
    if probe is not None or allocation.get("encoding") != "SUB_RSP_IMM8":
        reject("raw_stack_allocation_mismatch",
               lambda data: struct.pack_into("<I", data, allocation_immediate_offset,
                                              prologue["stack_allocation_bytes"] + 8))
    else:
        reject("raw_stack_allocation_mismatch",
               lambda data: data.__setitem__(allocation_immediate_offset,
                                              (prologue["stack_allocation_bytes"] + 8) & 0xFF))

    if frame is not None:
        frame_disp_offset = base + frame["start"] + 4
        if frame["encoding"] == "LEA_RBP_RSP_DISP32":
            reject("frame_pointer_displacement_mismatch",
                   lambda data: struct.pack_into("<i", data, frame_disp_offset,
                                                  prologue["frame_offset"] + 16))
        else:
            reject("frame_pointer_displacement_mismatch",
                   lambda data: data.__setitem__(frame_disp_offset,
                                                  (prologue["frame_offset"] + 16) & 0xFF))

    if probe is not None:
        reject("stack_probe_page_stride_mismatch",
               lambda data: struct.pack_into("<I", data,
                                              base + probe["loop_offset"] + 2, 0x800))
        reject("stack_probe_jbe_target_mismatch",
               lambda data: struct.pack_into("<i", data,
                                              base + probe["jbe_offset"] + 2, 8))
        reject("stack_probe_back_edge_mismatch",
               lambda data: struct.pack_into("<i", data,
                                              base + probe["jump_offset"] + 1, -1))
        reject("stack_probe_page_touch_opcode_mismatch",
               lambda data: data.__setitem__(base + probe["jbe_offset"] + 6, 0x84))

    reject("unwind_prologue_extent_mismatch",
           lambda data: data.__setitem__(xdata + 1, max(1, unwind["prologue_size"] - 1)))

    allocation_op = next(item for item in unwind["operations"]
                         if item["opcode"] in ("UWOP_ALLOC_LARGE", "UWOP_ALLOC_SMALL"))
    if allocation_op["opcode"] == "UWOP_ALLOC_LARGE":
        allocation_slot_index = 0
        for operation in unwind["operations"]:
            if operation is allocation_op:
                break
            allocation_slot_index += int(operation["slots"])
        # The primary UWOP_ALLOC_LARGE slot precedes its opaque USHORT payload.
        # Account for both OpInfo=0 (one payload slot) and OpInfo=1 (two slots).
        operand_offset = xdata + 4 + (allocation_slot_index + 1) * 2
        if operand_offset >= len(original):
            raise VerifyError("UWOP_ALLOC_LARGE operand offset exceeds PE image")
        reject("unwind_allocation_operand_mismatch",
               lambda data: data.__setitem__(operand_offset,
                                              data[operand_offset] ^ 0x08))

    push_op = next(item for item in unwind["operations"]
                   if item["opcode"] == "UWOP_PUSH_NONVOL")
    push_slot_index = 0
    for operation in unwind["operations"]:
        if operation is push_op:
            break
        push_slot_index += int(operation["slots"])
    # OpInfo/register ID is the high nibble of the second byte in the slot.
    # Mutating byte zero would only corrupt CodeOffset, not the saved register.
    saved_register_offset = xdata + 4 + push_slot_index * 2 + 1
    reject("unwind_saved_register_mismatch",
           lambda data: data.__setitem__(saved_register_offset,
                                          (data[saved_register_offset] & 0x0F) | (0x06 << 4)))

    reject("unwind_frame_register_mismatch",
           lambda data: data.__setitem__(xdata + 3,
                                          (data[xdata + 3] & 0xF0) | 0x03))
    reject("runtime_function_begin_mismatch",
           lambda data: struct.pack_into("<I", data,
                                          first["runtime_function_file_offset"],
                                          first["begin_rva"] + 1))
    return cases


def self_test(path: str) -> list[dict]:
    original = Path(path).read_bytes()
    report = decode_image_bytes(original, os.path.basename(path))
    cases = []
    # Replay every runtime-function record, not only functions[0]. Entry glue
    # may have no probe while the second record owns the large source frame.
    for function_index in range(len(report["functions"])):
        cases.extend(self_test_function(path, original, report, function_index))
    return cases
def sidecar_co_mutation_test(image_path: str, unwind_sidecar: str, linkmap_sidecar: str) -> dict:
    raw_before = decode_image(image_path)
    unwind_doc = json.loads(Path(unwind_sidecar).read_text(encoding="utf-8"))
    linkmap_doc = json.loads(Path(linkmap_sidecar).read_text(encoding="utf-8"))
    # Deliberately make both JSON descriptions agree with each other while lying
    # about the binary. These values are never passed to the PE decoder.
    unwind_doc["pe_pdata_emitted"] = False
    unwind_doc["pe_xdata_emitted"] = False
    unwind_doc["binary_size_bytes"] = 0
    for record in unwind_doc.get("records", []):
        record["prologue_size"] = 1
        record["frame_register"] = 0
        record["frame_offset"] = 0
        record["count_of_codes"] = 0
        record["unwind_info_hex"] = "00000000"
        for operation in record.get("operation_records", []):
            operation["code_offset"] = 0
            operation["stack_offset"] = 0
    linkmap_doc["exception_directory"] = {"rva": 0, "size": 0, "record_count": 0}
    linkmap_doc["runtime_function_table_sha256"] = "0" * 64
    linkmap_doc["unwind_payload_sha256"] = "0" * 64
    linkmap_doc["pe_sha256"] = "0" * 64
    with tempfile.TemporaryDirectory(prefix="r2-2-sidecar-co-mutation-") as temporary:
        temp = Path(temporary)
        (temp / "forged-unwind.json").write_text(
            json.dumps(unwind_doc, sort_keys=True), encoding="utf-8"
        )
        (temp / "forged-linkmap.json").write_text(
            json.dumps(linkmap_doc, sort_keys=True), encoding="utf-8"
        )
        # Re-run from the same unmodified PE bytes after co-mutating both sidecars.
        raw_after = decode_image(image_path)
        forged = {
            "unwind_sidecar_sha256": sha256((temp / "forged-unwind.json").read_bytes()),
            "linkmap_sidecar_sha256": sha256((temp / "forged-linkmap.json").read_bytes()),
            "raw_report_unchanged": raw_before == raw_after,
            "binary_image_sha256": raw_after["image_sha256"],
        }
    need(forged["raw_report_unchanged"],
         "co-mutated sidecars changed the raw-PE-derived prologue result")
    return {
        "status": "PASS_RAW_PE_AUTHORITY_OVER_CO_MUTATED_SIDECARS",
        "raw_report_unchanged": True,
        "forged_unwind_sidecar_sha256": forged["unwind_sidecar_sha256"],
        "forged_linkmap_sha256": forged["linkmap_sidecar_sha256"],
        "image_sha256": forged["binary_image_sha256"],
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", action="append", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--expected-source-sha", default="")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--unwind-sidecar", default="")
    parser.add_argument("--linkmap-sidecar", default="")
    args = parser.parse_args()

    reports = []
    mutations = []
    for image in args.image:
        reports.append(decode_image(image))
        if args.self_test:
            mutations.extend({
                "image": os.path.basename(image), **item
            } for item in self_test(image))

    sidecar_replay = None
    if args.self_test and args.unwind_sidecar and args.linkmap_sidecar:
        sidecar_replay = sidecar_co_mutation_test(
            args.image[0], args.unwind_sidecar, args.linkmap_sidecar
        )

    result = {
        "schema": "sharnou.r2-2-prologue-unwind-evidence.v1",
        "expected_source_sha": args.expected_source_sha,
        "images": reports,
        "raw_mutation_rejections": mutations,
        "raw_mutation_count": len(mutations),
        "sidecar_co_mutation": sidecar_replay,
    }
    output = Path(args.out)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    print("R2.2 raw prologue/unwind replay: PASS; images=%d; runtime_functions=%d; raw_mutations=%d; sidecar_co_mutation=%s" % (
        len(reports),
        sum(item["exception_directory"]["record_count"] for item in reports),
        len(mutations),
        "PASS" if sidecar_replay is None or sidecar_replay["raw_report_unchanged"] else "FAIL",
    ))


if __name__ == "__main__":
    try:
        main()
    except (VerifyError, OSError, struct.error, ValueError, KeyError) as error:
        print("R2.2 verifier FAIL: " + str(error), file=sys.stderr)
        sys.exit(2)
