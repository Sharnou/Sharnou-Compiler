#!/usr/bin/env python3
"""Independent, fail-closed AMD64 PE .pdata/.xdata decoder (R2.1).

Standard-library only. Does not consume compiler unwind manifests or encoders.
The adversarial self-test is function-scoped: every mutation records the exact
RUNTIME_FUNCTION index/RVA and the diagnostic required for that mutation.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import struct
import sys
import tempfile
from pathlib import Path


class DecodeError(Exception):
    pass


def need(ok, msg):
    if not ok:
        raise DecodeError(msg)


def u16(data, offset):
    need(0 <= offset <= len(data) - 2, "truncated u16")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data, offset):
    need(0 <= offset <= len(data) - 4, "truncated u32")
    return struct.unpack_from("<I", data, offset)[0]


def digest(data):
    return hashlib.sha256(data).hexdigest()


def parse_pe(data: bytes):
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
    exception_rva, exception_size = struct.unpack_from(
        "<II", data, optional + 112 + 3 * 8
    )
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
             "section RVA extent overflows the 32-bit address space")
        if extent:
            sections.append({
                "name": name,
                "va": virtual_address,
                "vs": virtual_size,
                "rs": raw_size,
                "rp": raw_pointer,
                "end": virtual_address + extent,
                "header_offset": header,
            })

    ordered = sorted(sections, key=lambda item: item["va"])
    for left, right in zip(ordered, ordered[1:]):
        need(left["end"] <= right["va"], "overlapping section RVA ranges")
    raw_ordered = sorted(raw_ranges)
    for left, right in zip(raw_ordered, raw_ordered[1:]):
        need(left[1] <= right[0],
             "overlapping section raw file ranges (%s / %s)" % (left[2], right[2]))

    def map_rva(rva, size=1):
        need(size > 0 and 0 <= rva <= 0xFFFFFFFF and rva + size <= 0x100000000,
             "RVA range is empty or overflows 32-bit address space")
        hits = [
            section for section in sections
            if section["va"] <= rva
            and rva + size <= section["va"] + section["vs"]
            and rva + size <= section["va"] + section["rs"]
        ]
        need(len(hits) == 1,
             "RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes")
        section = hits[0]
        offset = section["rp"] + (rva - section["va"])
        need(offset + size <= len(data), "RVA maps beyond file")
        return offset, section

    return {
        "machine": machine,
        "sections": sections,
        "section_table_offset": section_table,
        "exception_rva": exception_rva,
        "exception_size": exception_size,
        "map_rva": map_rva,
    }


NONVOL = {
    3: "RBX", 5: "RBP", 6: "RSI", 7: "RDI",
    12: "R12", 13: "R13", 14: "R14", 15: "R15",
}


def decode_unwind(data, offset, unwind_rva, image, section_raw_end):
    need(offset + 4 <= section_raw_end and offset + 4 <= len(data),
         "truncated UNWIND_INFO header")
    version_flags, prologue_size, slot_count, frame = data[offset:offset + 4]
    version = version_flags & 7
    flags = version_flags >> 3
    need(version == 1, "unsupported UNWIND_INFO version")
    need((flags & ~0x7) == 0, "reserved UNWIND_INFO flags are not admitted")
    need((flags & 0x1) == 0, "UNW_FLAG_EHANDLER is not admitted")
    need((flags & 0x2) == 0, "UNW_FLAG_UHANDLER is not admitted")
    need((flags & 0x4) == 0, "UNW_FLAG_CHAININFO is not admitted")
    need(prologue_size > 0, "zero prologue size")

    frame_register = frame & 15
    frame_offset = (frame >> 4) * 16
    # FrameRegister is physically a four-bit field: values > 15 cannot be
    # represented in a PE UNWIND_INFO byte. Reject encoded volatile/reserved
    # register IDs explicitly, and test an offset without SET_FPREG below.
    need(frame_register == 0 or frame_register in NONVOL,
         "invalid UNWIND_INFO frame register")
    need(frame_register != 0 or frame_offset == 0,
         "non-zero frame offset without UWOP_SET_FPREG")

    slots_start = offset + 4
    need(slots_start + slot_count * 2 <= section_raw_end
         and slots_start + slot_count * 2 <= len(data),
         "truncated UNWIND_CODE array")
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
        code_offset, opcode, info, slot_index = slots[index]
        need(code_offset <= prologue_size, "unwind code offset exceeds prologue size")
        if opcode == 0:
            need(info in NONVOL, "UWOP_PUSH_NONVOL uses volatile/invalid register")
            operations.append({
                "opcode": "UWOP_PUSH_NONVOL",
                "register": NONVOL[info],
                "code_offset": code_offset,
                "slots": 1,
            })
            index += 1
        elif opcode == 1:
            if info == 0:
                need(index + 1 < slot_count,
                     "UWOP_ALLOC_LARGE missing 16-bit operand slot")
                raw = raw_slot_words[index + 1]
                size = raw * 8
                used = 2
                need(136 <= size <= 0x7FFF8,
                     "UWOP_ALLOC_LARGE OpInfo=0 size is outside its canonical 136..0x7FFF8 range")
            elif info == 1:
                need(index + 2 < slot_count,
                     "UWOP_ALLOC_LARGE missing 32-bit operand slots")
                raw = raw_slot_words[index + 1] | (raw_slot_words[index + 2] << 16)
                size = raw
                used = 3
                need(0x80000 <= size <= 0xFFFFFFF8 and size % 8 == 0,
                     "UWOP_ALLOC_LARGE OpInfo=1 size is outside its canonical 0x80000..0xFFFFFFF8 range")
            else:
                raise DecodeError("UWOP_ALLOC_LARGE has invalid OpInfo")
            need(size > 0 and size % 8 == 0,
                 "UWOP_ALLOC_LARGE size is zero or not 8-byte aligned")
            operations.append({
                "opcode": "UWOP_ALLOC_LARGE",
                "stack_bytes": size,
                "code_offset": code_offset,
                "op_info": info,
                "primary_slot_index": slot_index,
                "slots": used,
            })
            index += used
        elif opcode == 2:
            size = info * 8 + 8
            operations.append({
                "opcode": "UWOP_ALLOC_SMALL",
                "stack_bytes": size,
                "code_offset": code_offset,
                "slots": 1,
            })
            index += 1
        elif opcode == 3:
            need(info == 0 and frame_register in NONVOL,
                 "UWOP_SET_FPREG has invalid OpInfo/frame register")
            operations.append({
                "opcode": "UWOP_SET_FPREG",
                "frame_register": NONVOL[frame_register],
                "frame_offset": frame_offset,
                "code_offset": code_offset,
                "slots": 1,
            })
            index += 1
        else:
            raise DecodeError("unsupported UWOP opcode %d" % opcode)

    offsets = [operation["code_offset"] for operation in operations]
    need(offsets == sorted(offsets, reverse=True),
         "unwind operations are not in descending code-offset order")
    set_fpreg_count = sum(
        1 for operation in operations if operation["opcode"] == "UWOP_SET_FPREG"
    )
    need((frame_register == 0 and set_fpreg_count == 0)
         or (frame_register != 0 and set_fpreg_count == 1),
         "UNWIND_INFO frame register and UWOP_SET_FPREG operation disagree")

    padded_count = slot_count + (slot_count & 1)
    end = offset + 4 + padded_count * 2
    need(end <= section_raw_end and end <= len(data),
         "truncated UNWIND_INFO alignment padding")
    if slot_count & 1:
        need(data[offset + 4 + slot_count * 2:offset + 4 + (slot_count + 1) * 2] == b"\0\0",
             "nonzero UNWIND_INFO padding slot")

    return {
        "unwind_rva": unwind_rva,
        "unwind_file_offset": offset,
        "version": version,
        "flags": flags,
        "prologue_size": prologue_size,
        "code_slot_count": slot_count,
        "frame_register": NONVOL.get(frame_register),
        "frame_offset": frame_offset,
        "raw_header_hex": data[offset:offset + 4].hex(),
        "raw_codes_hex": data[offset + 4:offset + 4 + slot_count * 2].hex(),
        "operations": operations,
        "record_size_bytes": end - offset,
    }


def decode_image(path):
    raw = Path(path).read_bytes()
    pe = parse_pe(raw)
    exception_rva = pe["exception_rva"]
    exception_size = pe["exception_size"]
    need((exception_rva == 0 and exception_size == 0)
         or (exception_rva > 0 and exception_size > 0),
         "exception directory RVA/size zero mismatch")
    need(exception_size % 12 == 0,
         "exception directory size is not a multiple of RUNTIME_FUNCTION size")

    if not exception_size:
        records = []
    else:
        pdata_offset, pdata_section = pe["map_rva"](exception_rva, exception_size)
        need(pdata_section["name"] == ".pdata", "exception directory is not in .pdata")
        text_sections = [section for section in pe["sections"] if section["name"] == ".text"]
        need(len(text_sections) == 1, "PE must contain exactly one .text section")
        text_section = text_sections[0]
        records = []
        previous_end = 0
        unwind_ranges = []
        for index in range(exception_size // 12):
            record_offset = pdata_offset + index * 12
            begin, end, unwind_rva = struct.unpack_from("<III", raw, record_offset)
            need(begin < end, "RUNTIME_FUNCTION has empty/reversed code range")
            need(begin >= previous_end,
                 "RUNTIME_FUNCTION ranges overlap or are unsorted")
            need(text_section["va"] <= begin < end
                 and end <= text_section["va"] + text_section["vs"]
                 and end <= text_section["va"] + text_section["rs"],
                 "RUNTIME_FUNCTION code range is outside .text")
            code_offset, code_section = pe["map_rva"](begin, end - begin)
            need(code_section["name"] == ".text",
                 "RUNTIME_FUNCTION code range is outside .text")
            previous_end = end
            need(unwind_rva % 4 == 0, "UNWIND_INFO RVA is not 4-byte aligned")
            unwind_offset, unwind_section = pe["map_rva"](unwind_rva, 4)
            need(unwind_section["name"] == ".xdata", "UNWIND_INFO is not in .xdata")
            decoded = decode_unwind(
                raw, unwind_offset, unwind_rva, pe,
                unwind_section["rp"] + unwind_section["rs"],
            )
            unwind_range = (
                unwind_offset, unwind_offset + decoded["record_size_bytes"]
            )
            need(all(unwind_range[1] <= left or unwind_range[0] >= right
                     for left, right in unwind_ranges),
                 "UNWIND_INFO records overlap")
            unwind_ranges.append(unwind_range)
            records.append({
                "index": index,
                "pdata_file_offset": record_offset,
                "begin_rva": begin,
                "end_rva": end,
                "unwind_rva": unwind_rva,
                "unwind": decoded,
            })

    return {
        "schema": "sharnou.independent-pe-unwind-decode.v1",
        "image": os.path.basename(path),
        "image_sha256": digest(raw),
        "image_size": len(raw),
        "machine": "AMD64",
        "sections": [
            {key: section[key] for key in ("name", "va", "vs", "rp", "rs")}
            for section in pe["sections"]
        ],
        "exception_directory": {
            "rva": exception_rva,
            "size": exception_size,
            "record_count": len(records),
        },
        "runtime_functions": records,
    }


def _record_alloc_large_heads(data, unwind_offset, slot_count):
    """Return (slot index, OpInfo) for every real UWOP_ALLOC_LARGE head."""
    result = []
    slot = 0
    while slot < slot_count:
        word = struct.unpack_from("<H", data, unwind_offset + 4 + slot * 2)[0]
        opcode = (word >> 8) & 0x0F
        info = (word >> 12) & 0x0F
        if opcode == 1:
            result.append((slot, info))
            slot += 2 if info == 0 else 3 if info == 1 else 1
        elif opcode in (0, 2, 3):
            slot += 1
        else:
            # An admitted original PE never reaches this path because the
            # positive decode has already rejected unsupported opcodes.
            raise DecodeError("positive UNWIND_INFO contains unsupported opcode")
    return result


def self_test(path):
    raw = bytearray(Path(path).read_bytes())
    pe = parse_pe(raw)
    exception_rva = pe["exception_rva"]
    exception_size = pe["exception_size"]
    need(exception_size >= 12 and exception_size % 12 == 0,
         "self-test requires one or more complete RUNTIME_FUNCTION records")
    pdata_offset, pdata_section = pe["map_rva"](exception_rva, exception_size)
    need(pdata_section["name"] == ".pdata", "self-test exception directory is not .pdata")
    valid_report = decode_image(path)
    records = valid_report["runtime_functions"]
    need(len(records) == exception_size // 12,
         "self-test function inventory differs from raw .pdata")
    text_section = next(
        section for section in pe["sections"] if section["name"] == ".text"
    )
    pdata = next(section for section in pe["sections"] if section["name"] == ".pdata")
    xdata = next(section for section in pe["sections"] if section["name"] == ".xdata")

    cases = []

    def reject(function, mutation_name, expected_diagnostic, mutate):
        candidate = bytearray(raw)
        mutate(candidate)
        try:
            with tempfile.NamedTemporaryFile(suffix=".exe", delete=False) as stream:
                stream.write(candidate)
                temporary_path = stream.name
            try:
                decode_image(temporary_path)
            finally:
                os.unlink(temporary_path)
        except DecodeError as error:
            actual_diagnostic = str(error)
            need(expected_diagnostic in actual_diagnostic,
                 "%s diagnostic mismatch for function %d: expected %r in %r" % (
                     mutation_name, function["index"], expected_diagnostic,
                     actual_diagnostic,
                 ))
            cases.append({
                "function_index": function["index"],
                "begin_rva": function["begin_rva"],
                "mutation_name": mutation_name,
                "expected_diagnostic": expected_diagnostic,
                "actual_diagnostic": actual_diagnostic,
                "rejected": True,
            })
        else:
            raise DecodeError(
                "mutation unexpectedly accepted: %s (function %d, RVA %#x)" % (
                    mutation_name, function["index"], function["begin_rva"],
                )
            )

    for function in records:
        index = function["index"]
        record_offset = function["pdata_file_offset"]
        begin = function["begin_rva"]
        unwind_offset, unwind_section = pe["map_rva"](function["unwind_rva"], 4)
        need(unwind_section["name"] == ".xdata",
             "positive report references a non-.xdata unwind record")
        raw_slot_count = function["unwind"]["code_slot_count"]
        alloc_heads = _record_alloc_large_heads(raw, unwind_offset, raw_slot_count)

        # Whole-image/header mutations are repeated with an owning function
        # attribution so the corpus is explicitly complete for every record.
        reject(function, "wrong_machine", "PE machine is not AMD64",
               lambda data: struct.pack_into("<H", data, u16(data, 0x3C) + 4, 0x014C))
        reject(function, "truncated_exception_directory",
               "exception directory size is not a multiple of RUNTIME_FUNCTION size",
               lambda data: struct.pack_into(
                   "<I", data, u16(data, 0x3C) + 24 + 112 + 3 * 8 + 4, 11
               ))

        # Extending any one function beyond the actual .text virtual/raw range
        # must fail as a code-ownership bounds error, not as a sidecar mismatch.
        text_end = min(
            text_section["va"] + text_section["vs"],
            text_section["va"] + text_section["rs"],
        )
        need(text_end < 0xFFFFFFFF and begin < text_end,
             "cannot construct an out-of-bounds function-end mutation")
        reject(function, "wrong_function_end_rva",
               "RUNTIME_FUNCTION code range is outside .text",
               lambda data, off=record_offset, value=text_end + 1:
                   struct.pack_into("<I", data, off + 4, value))

        reject(function, "aligned_unmapped_unwind_rva",
               "RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes",
               lambda data, off=record_offset:
                   struct.pack_into("<I", data, off + 8, 0xFFFFFFFC))

        text_unwind_rva = (text_section["va"] + 3) & ~3
        need(text_unwind_rva + 4 <= text_section["va"] + text_section["vs"]
             and text_unwind_rva + 4 <= text_section["va"] + text_section["rs"],
             "cannot construct aligned .text unwind-RVA mutation")
        reject(function, "wrong_section_unwind_rva", "UNWIND_INFO is not in .xdata",
               lambda data, off=record_offset, value=text_unwind_rva:
                   struct.pack_into("<I", data, off + 8, value))

        for flag_value, flag_name in (
            (0x01, "unwind_flag_ehandler"),
            (0x02, "unwind_flag_uhandler"),
            (0x04, "unwind_flag_chaininfo"),
        ):
            expected = {
                0x01: "UNW_FLAG_EHANDLER is not admitted",
                0x02: "UNW_FLAG_UHANDLER is not admitted",
                0x04: "UNW_FLAG_CHAININFO is not admitted",
            }[flag_value]
            reject(function, flag_name, expected,
                   lambda data, off=unwind_offset, flag=flag_value:
                       data.__setitem__(off, (data[off] & 0x07) | (flag << 3)))

        reject(function, "unsupported_unwind_version", "unsupported UNWIND_INFO version",
               lambda data, off=unwind_offset:
                   data.__setitem__(off, (data[off] & 0xF8) | 0x02))
        reject(function, "zero_prologue_size", "zero prologue size",
               lambda data, off=unwind_offset: data.__setitem__(off + 1, 0))

        # FrameRegister is a four-bit packed field; values > 15 are not
        # encodable. Use RSP (4), a representable but prohibited volatile ID.
        reject(function, "invalid_frame_register", "invalid UNWIND_INFO frame register",
               lambda data, off=unwind_offset: data.__setitem__(off + 3, 0x04))

        # Preserve a nonzero RBP frame description but turn its only SET_FPREG
        # slot into PUSH_NONVOL RBP. The decoder must reject the now-unpaired
        # nonzero FrameOffset instead of silently accepting header metadata.
        set_fpreg_slot = None
        slot_index = 0
        while slot_index < raw_slot_count:
            word = struct.unpack_from("<H", raw, unwind_offset + 4 + slot_index * 2)[0]
            opcode = (word >> 8) & 0x0F
            info = (word >> 12) & 0x0F
            if opcode == 3:
                set_fpreg_slot = slot_index
                break
            if opcode == 1:
                slot_index += 2 if info == 0 else 3 if info == 1 else 1
            else:
                slot_index += 1
        def mutate_missing_fpreg(data, off=unwind_offset, slot=set_fpreg_slot):
            data[off + 3] = 0x15  # RBP + 16-byte frame offset.
            if slot is not None:
                data[off + 4 + slot * 2 + 1] = 0x50  # UWOP_PUSH_NONVOL, OpInfo=RBP.
        reject(function, "nonzero_frame_offset_without_set_fpreg",
               "UNWIND_INFO frame register and UWOP_SET_FPREG operation disagree",
               mutate_missing_fpreg)

        if raw_slot_count:
            first_slot_offset = unwind_offset + 4
            reject(function, "unsupported_unwind_opcode", "unsupported UWOP opcode",
                   lambda data, off=first_slot_offset:
                       data.__setitem__(off + 1, (data[off + 1] & 0xF0) | 0x0F))

        for slot_index, op_info in alloc_heads:
            if op_info not in (0, 1):
                continue
            truncated_count = slot_index + (1 if op_info == 0 else 2)
            expected = (
                "UWOP_ALLOC_LARGE missing 16-bit operand slot"
                if op_info == 0 else "UWOP_ALLOC_LARGE missing 32-bit operand slots"
            )
            mutation_name = "truncated_alloc_large_opinfo_%d_operand_slot_%d" % (
                op_info, slot_index,
            )
            reject(function, mutation_name, expected,
                   lambda data, off=unwind_offset, count=truncated_count:
                       data.__setitem__(off + 2, count))

        reject(function, "overlapping_section_raw_ranges",
               "overlapping section raw file ranges",
               lambda data, off=xdata["header_offset"], value=pdata["rp"]:
                   struct.pack_into("<I", data, off + 20, value))
        reject(function, "exception_directory_outside_virtual_section",
               "RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes",
               lambda data, off=pdata["header_offset"], size=exception_size:
                   struct.pack_into("<I", data, off + 8, size - 1))

    if len(records) >= 2:
        first = records[0]
        second = records[1]
        reject(second, "overlapping_pdata_ranges",
               "RUNTIME_FUNCTION ranges overlap or are unsorted",
               lambda data, off=second["pdata_file_offset"], value=first["begin_rva"] + 1:
                   struct.pack_into("<I", data, off, value))
        reject(second, "out_of_order_pdata_records",
               "RUNTIME_FUNCTION ranges overlap or are unsorted",
               lambda data, off=pdata_offset:
                   data.__setitem__(slice(off, off + 24),
                                    bytes(data[off + 12:off + 24]) + bytes(data[off:off + 12])))

    return cases


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", action="append", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--expected-source-sha", default="")
    args = parser.parse_args()

    reports = []
    mutations = []
    for image in args.image:
        report = decode_image(image)
        reports.append(report)
        if args.self_test:
            mutations.extend({"image": os.path.basename(image), **case}
                             for case in self_test(image))

    result = {
        "schema": "sharnou.r2-1-independent-pe-unwind-evidence.v2",
        "expected_source_sha": args.expected_source_sha,
        "images": reports,
        "mutation_rejections": mutations,
        "mutation_count": len(mutations),
    }
    output = Path(args.out)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n",
                      encoding="utf-8")
    runtime_function_count = sum(
        image["exception_directory"]["record_count"] for image in reports
    )
    print(
        "R2.1 independent raw PE/.pdata/.xdata decoder: PASS; "
        "images=%d; runtime_functions=%d; mutations=%d" % (
            len(reports), runtime_function_count, len(mutations),
        )
    )


if __name__ == "__main__":
    try:
        main()
    except (DecodeError, OSError, struct.error) as error:
        print("R2.1 decoder FAIL: " + str(error), file=sys.stderr)
        sys.exit(2)
