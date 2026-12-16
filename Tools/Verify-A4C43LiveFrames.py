#!/usr/bin/env python3
"""Independent raw-byte audit for A4-C.4.3 live NativeBuffer frame integration.

Uses only Python's standard library. It does not import or execute Stage0,
the PowerShell ownership verifier, or the NC.3B unwind encoder.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import pathlib
import re
import struct
import sys


def fail(message: str) -> None:
    raise ValueError(message)


def check(condition: bool, message: str) -> None:
    if not condition:
        fail(message)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_json(path: pathlib.Path):
    def unique(pairs):
        out = {}
        for k, v in pairs:
            check(k not in out, f"{path.name}: duplicate JSON property {k}")
            out[k] = v
        return out
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def parse_pe(data: bytes):
    check(data[:2] == b"MZ", "DOS signature is not MZ")
    peoff = struct.unpack_from("<I", data, 0x3C)[0]
    check(data[peoff:peoff+4] == b"PE\0\0", "PE signature is invalid")
    machine, section_count = struct.unpack_from("<HH", data, peoff+4)
    optional_size = struct.unpack_from("<H", data, peoff+20)[0]
    opt = peoff + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    check(machine == 0x8664 and magic == 0x20B, "image is not AMD64 PE32+")
    image_base = struct.unpack_from("<Q", data, opt+24)[0]
    section_alignment, file_alignment = struct.unpack_from("<II", data, opt+32)
    size_image, size_headers = struct.unpack_from("<II", data, opt+56)
    number_dirs = struct.unpack_from("<I", data, opt+108)[0]
    dirs = {}
    for idx in range(min(number_dirs, 16)):
        dirs[idx] = struct.unpack_from("<II", data, opt+112+idx*8)
    sections = {}
    for i in range(section_count):
        off = opt + optional_size + i*40
        name = data[off:off+8].rstrip(b"\0").decode("ascii")
        virtual_size, rva, raw_size, raw_ptr = struct.unpack_from("<IIII", data, off+8)
        sections[name] = {
            "virtual_size": virtual_size, "rva": rva,
            "raw_size": raw_size, "raw_pointer": raw_ptr
        }
        check(raw_ptr + raw_size <= len(data), f"section {name} raw range exceeds image")
    def rva_to_offset(rva: int, size: int = 1) -> int:
        if rva < size_headers:
            check(rva + size <= len(data), "header RVA exceeds image")
            return rva
        for name, s in sections.items():
            span = max(s["virtual_size"], s["raw_size"])
            if s["rva"] <= rva < s["rva"] + span:
                delta = rva - s["rva"]
                check(delta + size <= s["raw_size"], f"RVA range crosses raw section {name}")
                off = s["raw_pointer"] + delta
                check(off + size <= len(data), "mapped RVA exceeds image")
                return off
        fail(f"unmapped RVA 0x{rva:x}")
    return {
        "machine": machine, "magic": magic, "image_base": image_base,
        "section_alignment": section_alignment, "file_alignment": file_alignment,
        "size_image": size_image, "size_headers": size_headers,
        "dirs": dirs, "sections": sections, "rva_to_offset": rva_to_offset
    }


def parse_imports(data: bytes, pe):
    rva, size = pe["dirs"].get(1, (0, 0))
    if not rva or not size:
        return []
    off = pe["rva_to_offset"](rva, min(size, 20))
    result = []
    for _ in range(1024):
        oft, timestamp, chain, name_rva, ft = struct.unpack_from("<IIIII", data, off)
        if not any((oft, timestamp, chain, name_rva, ft)):
            break
        noff = pe["rva_to_offset"](name_rva, 1)
        end = data.find(b"\0", noff)
        check(end >= 0, "unterminated DLL name")
        dll = data[noff:end].decode("ascii")
        thunk_rva = oft or ft
        thunk_off = pe["rva_to_offset"](thunk_rva, 8)
        names = []
        for j in range(4096):
            value = struct.unpack_from("<Q", data, thunk_off+j*8)[0]
            if value == 0:
                break
            if value & (1 << 63):
                names.append(f"#{value & 0xffff}")
            else:
                ibn = pe["rva_to_offset"](value, 3)
                e = data.find(b"\0", ibn+2)
                check(e >= 0, "unterminated import name")
                names.append(data[ibn+2:e].decode("ascii"))
        result.append({"dll": dll, "names": names})
        off += 20
    else:
        fail("unterminated import descriptor list")
    return result


def expected_descriptor_code(init: dict) -> bytes:
    payload_disp = int(init["payload_offset"]) - 0xF0
    ptr_disp = int(init["descriptor_pointer_offset"]) - 0xF0
    cap_disp = int(init["descriptor_capacity_offset"]) - 0xF0
    capacity = int(init["capacity_bytes"])
    check(-(1 << 31) <= payload_disp < (1 << 31), "payload displacement outside disp32")
    check(-(1 << 31) <= ptr_disp < (1 << 31), "descriptor pointer displacement outside disp32")
    check(-(1 << 31) <= cap_disp < (1 << 31), "descriptor capacity displacement outside disp32")
    return (
        b"\x48\x8D\x85" + struct.pack("<i", payload_disp) +
        b"\x48\x89\x85" + struct.pack("<i", ptr_disp) +
        b"\x48\xB8" + struct.pack("<Q", capacity) +
        b"\x48\x89\x85" + struct.pack("<i", cap_disp)
    )


def verify(root: pathlib.Path, expected_sha: str) -> dict:
    exe = root / "NativeBufferLiveFrame.exe"
    frame_path = pathlib.Path(str(exe) + ".native-buffer-frames.json")
    ledger_path = pathlib.Path(str(exe) + ".nc3b3a.json")
    unwind_bin_path = pathlib.Path(str(exe) + ".unwindinfo.bin")
    unwind_path = pathlib.Path(str(exe) + ".unwindinfo.json")
    link_path = pathlib.Path(str(exe) + ".unwind-linkmap.json")
    evidence_path = root / "a4c4-live-frame-unwind-evidence.json"
    for p in (exe, frame_path, ledger_path, unwind_bin_path, unwind_path, link_path, evidence_path):
        check(p.is_file(), f"required actual output missing: {p.name}")

    raw = exe.read_bytes()
    pe = parse_pe(raw)
    frames_doc = load_json(frame_path)
    ledger = load_json(ledger_path)
    unwind = load_json(unwind_path)
    link = load_json(link_path)
    evidence = load_json(evidence_path)
    unwind_binary = unwind_bin_path.read_bytes()

    exe_sha = sha(raw)
    check(frames_doc["schema"] == "sharnou.compiler.native-buffer-live-frame-audit/1", "frame audit schema mismatch")
    check(frames_doc["source_commit"] == expected_sha, "frame audit source commit mismatch")
    check(evidence["source_commit"] == expected_sha and evidence["result"] == "PASS_LIVE_NATIVEBUFFER_FRAME_AND_UNWIND_CANDIDATE", "runtime evidence identity/result mismatch")
    check(evidence["executable_sha256"] == exe_sha == frames_doc["output_image_sha256"], "final executable SHA-256 mismatch")
    check(frames_doc["ownership_ledger_sha256"] == sha(ledger_path.read_bytes()), "ownership ledger SHA mismatch")
    check(frames_doc["unwind_binary_sha256"] == sha(unwind_binary), "unwind binary SHA mismatch")
    check(frames_doc["unwind_manifest_sha256"] == sha(unwind_path.read_bytes()), "unwind manifest SHA mismatch")
    check(frames_doc["unwind_link_map_sha256"] == sha(link_path.read_bytes()), "unwind link-map SHA mismatch")

    text_section = link["text_section"]
    pdata_section = link["pdata_section"]
    xdata_section = link["xdata_section"]
    check(text_section["rva"] == pe["sections"][".text"]["rva"] and text_section["raw_pointer"] == pe["sections"][".text"]["raw_pointer"], "link-map .text location differs from actual PE")
    for name, recorded in ((".pdata", pdata_section), (".xdata", xdata_section)):
        actual = pe["sections"][name]
        check(recorded["rva"] == actual["rva"] and recorded["raw_pointer"] == actual["raw_pointer"] and recorded["raw_size"] == actual["raw_size"], f"link-map {name} location differs from actual PE")
    exc_rva, exc_size = pe["dirs"].get(3, (0, 0))
    check(pdata_section["raw_pointer"] + exc_size <= pdata_section["raw_pointer"] + pdata_section["raw_size"], ".pdata used range exceeds raw section")
    check(xdata_section["raw_pointer"] + len(unwind_binary) <= xdata_section["raw_pointer"] + xdata_section["raw_size"], ".xdata used range exceeds raw section")
    check(sha(raw[pdata_section["raw_pointer"]:pdata_section["raw_pointer"]+exc_size]) == pdata_section["sha256"], ".pdata runtime-function-table SHA mismatch")
    check(sha(raw[xdata_section["raw_pointer"]:xdata_section["raw_pointer"]+len(unwind_binary)]) == xdata_section["sha256"], ".xdata unwind-payload SHA mismatch")

    exc = link["exception_directory"]
    check((exc_rva, exc_size) == (exc["rva"], exc["size"]), "PE exception directory does not match the independent link map")
    check(exc_rva == pdata_section["rva"] and exc_size == exc["size"] == exc["record_count"]*12, "exception directory is not the exact .pdata runtime-function table")
    pdata_off = pe["rva_to_offset"](exc_rva, exc_size)
    pdata_bytes = raw[pdata_off:pdata_off+exc_size]
    check(sha(pdata_bytes) == link["runtime_function_table_sha256"], "actual runtime-function table hash mismatch")
    xdata_used = unwind_binary
    check(sha(xdata_used) == unwind["binary_sha256"] == link["unwind_payload_sha256"], "raw unwind payload hash mismatch")
    check(len(xdata_used) == unwind["binary_size_bytes"] and len(xdata_used) <= xdata_section["raw_size"], "unwind binary size invalid")

    ledger_functions = {f["function_id"]: f for f in ledger["functions"]}
    unwind_records = {r["function_id"]: r for r in unwind["records"]}
    link_functions = {f["function_id"]: f for f in link["functions"]}
    check(len(ledger_functions) == len(ledger["functions"]), "duplicate ownership function ID")
    check(len(unwind_records) == len(unwind["records"]), "duplicate unwind function ID")
    check(len(link_functions) == len(link["functions"]), "duplicate PE link function ID")

    expected_ids = {f["function_id"] for f in frames_doc["frames"]}
    check(expected_ids == set(ledger_functions) & expected_ids, "frame records are missing from the ownership ledger")
    check(expected_ids == set(unwind_records), "unwind manifest function set does not exactly match NativeBuffer frames")
    check(expected_ids == set(link_functions), "PE runtime function set does not exactly match NativeBuffer frames")
    check(len(frames_doc["frames"]) == 2 and evidence["frame_count"] == 2, "expected exactly the entry and nested function frame records")

    descriptor_instructions = 0
    total_allocations = 0
    for frame in frames_doc["frames"]:
        fid = frame["function_id"]
        lf = ledger_functions[fid]
        ur = unwind_records[fid]
        pf = link_functions[fid]
        layout = frame["native_buffer_layout"]
        allocations = layout["allocations"]
        objects = frame["native_buffer_objects"]
        inits = frame["descriptor_initializations"]
        check(len(allocations) == len(objects) == len(inits) > 0, f"{fid}: allocation/object/descriptor-init cardinality mismatch")
        check(layout["function_id"] == fid and layout["schema"] == "sharnou.native-buffer-frame-layout.v1", f"{fid}: layout identity mismatch")
        check(int(frame["required_local_bytes"]) == int(layout["frame_end_offset"]), f"{fid}: frame allocation does not reach payload end")
        check(int(frame["sub_allocation_bytes"]) >= int(frame["required_local_bytes"]), f"{fid}: actual stack allocation is smaller than required frame")
        expected_buffer_base = ((int(frame["scratch_position"]) + 0x1010 + 15) // 16) * 16
        check(int(layout["frame_base_offset"]) == expected_buffer_base, f"{fid}: NativeBuffer storage starts before/after the canonical scratch boundary")
        cursor = expected_buffer_base
        requests = layout["requested_buffers"]
        check(len(requests) == len(allocations), f"{fid}: requested-buffer/allocation count mismatch")
        widths = {"U8": (1,1), "I32": (4,4)}
        for request, allocation in zip(requests, allocations):
            element = request["element_type"]
            check(element in widths, f"{fid}: unregistered element type {element}")
            width, alignment = widths[element]
            cap = int(request["capacity_bytes"])
            check(1 <= cap <= 4096 and cap % width == 0, f"{fid}/{request['name']}: capacity violates C1 v1 bounds")
            check(request["owner_function_id"] == fid and request["owner_scope_id"] == allocation["owner_scope_id"], f"{fid}/{request['name']}: lexical owner mismatch")
            expected_layout = {
                "element_width_bytes": width,
                "element_alignment": alignment,
                "element_count": cap // width,
                "leading_guard_offset": cursor,
                "payload_offset": cursor + 16,
                "trailing_guard_offset": cursor + 16 + cap,
                "storage_end_offset": cursor + 32 + cap,
                "next_allocation_offset": (cursor + 32 + cap + 15) & ~15,
                "descriptor_offset": int(request["descriptor_offset"]),
                "descriptor_pointer_offset": int(request["descriptor_offset"]),
                "descriptor_capacity_offset": int(request["descriptor_offset"]) + 8,
                "capacity_bytes": cap
            }
            for key, value in expected_layout.items():
                check(int(allocation[key]) == value, f"{fid}/{request['name']}: independent C4.1 recomputation mismatch: {key}")
            check(allocation["name"] == request["name"] and allocation["symbol_id"] == request["symbol_id"], f"{fid}/{request['name']}: symbol/name identity mismatch")
            cursor = expected_layout["next_allocation_offset"]
        check(int(layout["frame_end_offset"]) == cursor and int(layout["buffer_storage_bytes"]) == cursor-expected_buffer_base, f"{fid}: independent frame end/storage recomputation mismatch")
        check(int(lf["required_local_bytes"]) == int(frame["required_local_bytes"]), f"{fid}: NC.3B ownership ledger local byte count mismatch")
        check(int(lf["sub_allocation_bytes"]) == int(frame["sub_allocation_bytes"]), f"{fid}: NC.3B ownership ledger SUB RSP mismatch")
        check(int(lf["total_stack_delta_bytes"]) == int(frame["total_stack_delta_bytes"]), f"{fid}: stack delta mismatch")
        extra_pushes = sum(1 for op in frame["prologue_operations"] if op["kind"] == "push_nonvol" and op.get("register") != "RBP")
        expected_sub = ((int(frame["required_local_bytes"]) + 8*extra_pushes + 15)//16)*16 - 8*extra_pushes
        check(int(frame["sub_allocation_bytes"]) == expected_sub, f"{fid}: Win64 frame allocation arithmetic mismatch")
        check(int(frame["total_stack_delta_bytes"]) == 8*(1+extra_pushes)+int(frame["sub_allocation_bytes"]), f"{fid}: stack-delta formula mismatch")
        check(int(frame["total_stack_delta_bytes"]) % 16 == 8, f"{fid}: Win64 entry stack alignment is invalid")
        prologue = [op for op in frame["prologue_operations"]]
        probe_ops = [op for op in prologue if op["kind"] == "stack_probe"]
        alloc_ops = [op for op in prologue if op["kind"] == "alloc_stack"]
        push_ops = [op for op in prologue if op["kind"] == "push_nonvol"]
        frame_ops = [op for op in prologue if op["kind"] == "set_frame_pointer"]
        check(len(probe_ops) == 1 and len(alloc_ops) == 1 and len(frame_ops) == 1, f"{fid}: stack probe/allocation/frame-pointer operation is missing or duplicated")
        check(int(alloc_ops[0]["immediate"]) == int(frame["sub_allocation_bytes"]), f"{fid}: prologue allocation immediate mismatch")
        check(int(lf["code_start_offset"]) == int(frame["code_start_offset"]) and int(lf["code_end_offset"]) == int(frame["code_end_offset"]), f"{fid}: emitted code range mismatch")
        check(ur["code_start_offset"] == frame["code_start_offset"] and ur["code_end_offset"] == frame["code_end_offset"], f"{fid}: unwind code range mismatch")
        check(ur["prologue_size"] == (int(frame["prologue_end_offset"])-int(frame["code_start_offset"])), f"{fid}: UNWIND_INFO prologue size mismatch")
        check(ur["record_size_bytes"] == pf["unwind_size_bytes"] and ur["unwind_info_sha256"] == pf["unwind_sha256"], f"{fid}: unwind sidecar/link-map identity mismatch")
        check(int(pf["begin_rva"]) == text_section["rva"] + int(frame["code_start_offset"]), f"{fid}: PE begin RVA mismatch")
        check(int(pf["end_rva"]) == text_section["rva"] + int(frame["code_end_offset"]), f"{fid}: PE end RVA mismatch")
        check(int(pf["unwind_rva"]) == xdata_section["rva"] + int(pf["unwind_sidecar_offset"]), f"{fid}: PE unwind RVA mismatch")

        # Verify raw machine code for prologue operations and NativeBuffer initializers.
        code_start = int(frame["code_start_offset"])
        for op in prologue:
            begin, end = int(op["instruction_start"]), int(op["instruction_end"])
            raw_off = text_section["raw_pointer"] + code_start + begin
            inst = raw[raw_off:raw_off+(end-begin)]
            check(len(inst) == end-begin and sha(inst) == op["instruction_sha256"], f"{fid}: prologue instruction hash mismatch: {op['kind']}")
        # Reconstruct the actual Win64 stack-probe loop and frame setup bytes.
        probe = probe_ops[0]
        probe_off = text_section["raw_pointer"] + code_start + int(probe["instruction_start"])
        probe_bytes = raw[probe_off:probe_off+int(probe["instruction_end"])-int(probe["instruction_start"])]
        expected_probe = (
            b"\\x49\\x89\\xE2" +
            b"\\x49\\x81\\xEA" + struct.pack("<I",int(frame["sub_allocation_bytes"])) +
            b"\\x48\\x89\\xE0" + b"\\x48\\x2D\\x00\\x10\\x00\\x00" +
            b"\\x4C\\x39\\xD0" + b"\\x0F\\x86\\x07\\x00\\x00\\x00" +
            b"\\x85\\x00" + b"\\xE9\\xEA\\xFF\\xFF\\xFF" +
            b"\\x4C\\x89\\xD0" + b"\\x85\\x00"
        )
        check(probe_bytes == expected_probe, f"{fid}: emitted page-by-page stack-probe machine code differs from independent construction")
        alloc_op = alloc_ops[0]
        alloc_off = text_section["raw_pointer"] + code_start + int(alloc_op["instruction_start"])
        alloc_bytes = raw[alloc_off:alloc_off+int(alloc_op["instruction_end"])-int(alloc_op["instruction_start"])]
        check(alloc_bytes == b"\\x48\\x81\\xEC" + struct.pack("<I",int(frame["sub_allocation_bytes"])), f"{fid}: actual SUB RSP immediate does not match frame size")
        frame_op = frame_ops[0]
        frame_off = text_section["raw_pointer"] + code_start + int(frame_op["instruction_start"])
        frame_bytes = raw[frame_off:frame_off+int(frame_op["instruction_end"])-int(frame_op["instruction_start"])]
        check(frame_bytes == b"\\x48\\x8D\\xAC\\x24\\xF0\\x00\\x00\\x00", f"{fid}: RBP setup is not the expected Win64 frame anchor")
        check(len(push_ops) == 1 and push_ops[0]["register"] == "RBP", f"{fid}: unexpected nonvolatile prologue pushes in bounded fixture")
        push_op = push_ops[0]
        push_off = text_section["raw_pointer"] + code_start + int(push_op["instruction_start"])
        check(raw[push_off:push_off+1] == b"\\x55", f"{fid}: expected PUSH RBP byte not present")
        alloc = next(x for x in allocations)
        for allocation, obj, init in zip(allocations, objects, inits):
            total_allocations += 1
            check(obj["source_name"] == allocation["name"] and obj["source_symbol_id"] == allocation["symbol_id"], f"{fid}: object/source symbol identity mismatch")
            check(obj["canonical_type"] == f"NativeBuffer<{allocation['element_type']}>" and obj["pass_by_value"] is False and obj["local_only"] is True and obj["is_os_handle"] is False, f"{fid}: NativeBuffer semantic ABI identity mismatch")
            for field in ("descriptor_offset","descriptor_pointer_offset","descriptor_capacity_offset","payload_offset","leading_guard_offset","trailing_guard_offset","storage_end_offset","capacity_bytes","element_count","owner_scope_id"):
                check(int(obj[field]) == int(allocation[field]), f"{fid}/{allocation['name']}: object/layout mismatch: {field}")
            check(int(allocation["leading_guard_offset"]) + 16 == int(allocation["payload_offset"]), f"{fid}/{allocation['name']}: leading guard extent invalid")
            check(int(allocation["payload_offset"]) + int(allocation["capacity_bytes"]) == int(allocation["trailing_guard_offset"]), f"{fid}/{allocation['name']}: payload/trailing guard adjacency invalid")
            check(int(allocation["trailing_guard_offset"]) + 16 == int(allocation["storage_end_offset"]), f"{fid}/{allocation['name']}: trailing guard extent invalid")
            check(int(allocation["storage_end_offset"]) <= int(frame["sub_allocation_bytes"]), f"{fid}/{allocation['name']}: payload exceeds actual allocated frame")
            check(int(init["source_symbol_id"]) == int(allocation["symbol_id"]) and int(init["capacity_bytes"]) == int(allocation["capacity_bytes"]), f"{fid}/{allocation['name']}: descriptor initialization metadata mismatch")
            check(int(init["code_length"]) == 31, f"{fid}/{allocation['name']}: descriptor initialization byte length mismatch")
            text_offset = code_start + int(init["code_offset"])
            raw_offset = text_section["raw_pointer"] + text_offset
            actual = raw[raw_offset:raw_offset+int(init["code_length"])]
            payload_disp = int(allocation["payload_offset"])-0xF0
            ptr_disp = int(allocation["descriptor_pointer_offset"])-0xF0
            cap_disp = int(allocation["descriptor_capacity_offset"])-0xF0
            expected = (b"\x48\x8D\x85"+struct.pack("<i",payload_disp)+
                        b"\x48\x89\x85"+struct.pack("<i",ptr_disp)+
                        b"\x48\xB8"+struct.pack("<Q",int(allocation["capacity_bytes"]))+
                        b"\x48\x89\x85"+struct.pack("<i",cap_disp))
            check(actual == expected, f"{fid}/{allocation['name']}: emitted descriptor pointer/capacity bytes mismatch")
            check(sha(actual) == init["code_sha256"], f"{fid}/{allocation['name']}: descriptor initialization SHA mismatch")
            descriptor_instructions += 1

        # Independently inspect both normal and failure epilogues: LEA RSP,
        # [RBP + (SUB_RSP-0xF0)]; POP RBP; RET.
        epilogue_bytes = b"\\x48\\x8D\\xA5" + struct.pack("<i",int(frame["sub_allocation_bytes"])-0xF0) + b"\\x5D\\xC3"
        for start_key, end_key in (("normal_epilogue_start_offset","normal_epilogue_end_offset"),("failure_epilogue_start_offset","failure_epilogue_end_offset")):
            begin_global = int(lf[start_key]); end_global = int(lf[end_key])
            check(end_global-begin_global == len(epilogue_bytes), f"{fid}: {start_key} range length is not the canonical 9-byte epilogue")
            epioff = text_section["raw_pointer"] + begin_global
            check(raw[epioff:epioff+len(epilogue_bytes)] == epilogue_bytes, f"{fid}: actual {start_key} epilogue bytes do not restore RSP/RBP exactly")
        # Actual .pdata entries are raw RUNTIME_FUNCTION DWORD triples.
        idx = int(pf["runtime_function_index"])
        begin, end, unwind_rva = struct.unpack_from("<III", pdata_bytes, idx*12)
        check((begin,end,unwind_rva) == (pf["begin_rva"],pf["end_rva"],pf["unwind_rva"]), f"{fid}: raw .pdata RUNTIME_FUNCTION triple mismatch")
        # Actual .xdata UNWIND_INFO bytes must match both the encoder and linker records.
        off = int(pf["unwind_sidecar_offset"])
        actual_unwind = unwind_binary[off:off+int(ur["record_size_bytes"])]
        expected_unwind = bytes.fromhex(ur["unwind_info_hex"])
        check(actual_unwind == expected_unwind and sha(actual_unwind) == ur["unwind_info_sha256"], f"{fid}: raw .xdata bytes mismatch")
        check(actual_unwind == raw[xdata_section["raw_pointer"]+off:xdata_section["raw_pointer"]+off+len(actual_unwind)], f"{fid}: PE .xdata bytes mismatch")

    imports = parse_imports(raw, pe)
    dlls = {x["dll"].lower() for x in imports}
    apis = {n for module in imports for n in module["names"]}
    check("d3dcompiler_47.dll" not in dlls and "d3dcompiler_47.dll" not in {x.lower() for x in dlls}, "unexpected D3DCompiler import added by C4.3")
    check(not ({"LoadLibraryA","LoadLibraryW","GetProcAddress"} & apis), "dynamic loader imports introduced by C4.3")
    check(evidence["runtime_exit_code"] == 0 and evidence["failures"] == 0, "positive runtime evidence did not exit successfully")
    check(evidence["buffer_count"] == total_allocations == 6 and evidence["descriptor_initialization_count"] == 6, "evidence buffer totals mismatch")

    return {
        "schema":"sharnou.a4c4.3-independent-live-frame-byte-replay.v1",
        "source_commit":expected_sha,
        "executable_bytes":len(raw),
        "executable_sha256":exe_sha,
        "frames_reconstructed":len(frames_doc["frames"]),
        "buffer_allocations_reconstructed":total_allocations,
        "descriptor_machine_code_sequences_verified":descriptor_instructions,
        "pdata_runtime_function_records_verified":exc["record_count"],
        "xdata_unwind_records_verified":len(unwind_records),
        "frame_sizes_verified":len(frames_doc["frames"]),
        "prologue_instruction_ranges_verified":sum(len(f["prologue_operations"]) for f in frames_doc["frames"]),
        "import_descriptors":len(imports),
        "import_dlls":sorted(dlls),
        "runtime_exit_code":evidence["runtime_exit_code"],
        "result":"PASS_INDEPENDENT_RAW_PE_FRAME_AND_UNWIND_REPLAY"
    }


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--root", required=True)
    p.add_argument("--expected-source-sha", required=True)
    p.add_argument("--out", required=True)
    args = p.parse_args()
    check(re.fullmatch(r"[0-9a-fA-F]{40}",args.expected_source_sha) is not None,"invalid exact source SHA")
    result = verify(pathlib.Path(args.root).resolve(),args.expected_source_sha.lower())
    output = json.dumps(result,indent=2,sort_keys=True)+"\n"
    out = pathlib.Path(args.out)
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(output,encoding="utf-8",newline="\n")
    print(output,end="")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"A4-C.4.3 independent raw replay FAILED: {exc}",file=sys.stderr)
        sys.exit(1)
