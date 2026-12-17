#!/usr/bin/env python3
"""Independent C5.4 PE/export/runtime evidence verifier (stdlib only)."""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Dict, Iterable, List, Tuple


EXPECTED_EXPORTS = [
    "SharnouProbeCopyU8Pair",
    "SharnouProbeMergeThreeBuffers",
    "SharnouProbeReadU8Single",
    "SharnouProbeReadU8Span",
    "SharnouProbeReadWriteI32Single",
    "SharnouProbeTransformI32Span",
    "SharnouProbeWriteU8Span",
]
EXPECTED_IMPORT_DLLS = {"KERNEL32.dll", "USER32.dll", "D3D11.dll", "DXGI.dll", "SharnouNativeMemoryProbe.dll"}
EXPECTED_BASE_IMPORTS = {
    "GetStdHandle", "WriteFile", "ExitProcess", "wsprintfA", "CreateFileA",
    "GetFileSizeEx", "ReadFile", "CloseHandle", "GetModuleHandleA",
    "CreateThread", "WaitForSingleObject", "CreateMutexA", "ReleaseMutex",
    "CreateWindowExA", "ShowWindow", "UpdateWindow", "PeekMessageA",
    "TranslateMessage", "DispatchMessageA", "DestroyWindow",
    "D3D11CreateDeviceAndSwapChain", "CreateDXGIFactory",
    "QueryPerformanceCounter", "QueryPerformanceFrequency", "IsWindow",
    "GetCurrentProcess", "GetProcessId", "GetCurrentProcessId",
    "IsProcessorFeaturePresent",
}
EXPECTED_FIXTURES = {
    "positive_read_u8_span.sharnou": "SharnouProbeReadU8Span",
    "positive_write_u8_span.sharnou": "SharnouProbeWriteU8Span",
    "positive_transform_i32_span.sharnou": "SharnouProbeTransformI32Span",
    "positive_copy_u8_pair.sharnou": "SharnouProbeCopyU8Pair",
    "positive_merge_three_buffers.sharnou": "SharnouProbeMergeThreeBuffers",
    "positive_read_u8_single.sharnou": "SharnouProbeReadU8Single",
    "positive_read_write_i32_single.sharnou": "SharnouProbeReadWriteI32Single",
}
EXPECTED_GUARD_MUTATIONS = {
    "leading": (196, "4989ca4901d2", "488d49ff9090"),
    "trailing": (197, "4c3bc20f83", "4c3bc20f87"),
}


class VerificationError(RuntimeError):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise VerificationError(message)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def u16(data: bytes, offset: int) -> int:
    require(offset >= 0 and offset + 2 <= len(data), f"U16 outside file at 0x{offset:X}")
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    require(offset >= 0 and offset + 4 <= len(data), f"U32 outside file at 0x{offset:X}")
    return struct.unpack_from("<I", data, offset)[0]


def u64(data: bytes, offset: int) -> int:
    require(offset >= 0 and offset + 8 <= len(data), f"U64 outside file at 0x{offset:X}")
    return struct.unpack_from("<Q", data, offset)[0]


class CodeBuilder:
    def __init__(self) -> None:
        self.data = bytearray()
        self.labels: Dict[str, int] = {}
        self.fixups: List[Tuple[int, str]] = []

    def emit(self, *values: int) -> None:
        self.data.extend(values)

    def mark(self, name: str) -> None:
        require(name not in self.labels, f"duplicate internal code label {name}")
        self.labels[name] = len(self.data)

    def branch(self, opcode: Iterable[int], target: str) -> None:
        self.data.extend(opcode)
        offset = len(self.data)
        self.data.extend(b"\0\0\0\0")
        self.fixups.append((offset, target))

    def finish(self) -> bytes:
        for offset, target in self.fixups:
            require(target in self.labels, f"unresolved internal code label {target}")
            displacement = self.labels[target] - (offset + 4)
            require(-(1 << 31) <= displacement < (1 << 31), "rel32 branch overflow")
            struct.pack_into("<i", self.data, offset, displacement)
        return bytes(self.data)


def expected_leaf_code() -> Dict[str, bytes]:
    read = CodeBuilder()
    read.emit(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)
    read.branch((0x0F,0x87),"invalid")
    read.emit(0x48,0x85,0xD2)
    read.branch((0x0F,0x84),"done")
    read.emit(0x48,0x85,0xC9)
    read.branch((0x0F,0x84),"invalid")
    read.emit(0x49,0x89,0xCA,0x49,0x01,0xD2)
    read.branch((0x0F,0x82),"invalid")
    read.emit(0x45,0x31,0xC0,0x45,0x31,0xC9)
    read.mark("loop")
    read.emit(0x4C,0x3B,0xC2)
    read.branch((0x0F,0x83),"done")
    read.emit(0x46,0x0F,0xB6,0x14,0x01,0x45,0x01,0xD1,0x49,0xFF,0xC0)
    read.branch((0xE9,),"loop")
    read.mark("done")
    read.emit(0x89,0xD0,0xC3)
    read.mark("invalid")
    read.emit(0x31,0xC0,0xC3)

    write = CodeBuilder()
    write.emit(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)
    write.branch((0x0F,0x87),"invalid")
    write.emit(0x48,0x85,0xD2)
    write.branch((0x0F,0x84),"done")
    write.emit(0x48,0x85,0xC9)
    write.branch((0x0F,0x84),"invalid")
    write.emit(0x49,0x89,0xCA,0x49,0x01,0xD2)
    write.branch((0x0F,0x82),"invalid")
    write.emit(0x45,0x31,0xC0)
    write.mark("loop")
    write.emit(0x4C,0x3B,0xC2)
    write.branch((0x0F,0x83),"done")
    write.emit(0x45,0x89,0xC2,0x45,0x6B,0xD2,0x0D,0x41,0x80,0xC2,0x5A,0x46,0x88,0x14,0x01,0x49,0xFF,0xC0)
    write.branch((0xE9,),"loop")
    write.mark("done")
    write.emit(0x89,0xD0,0xC3)
    write.mark("invalid")
    write.emit(0x31,0xC0,0xC3)

    transform = CodeBuilder()
    transform.emit(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)
    transform.branch((0x0F,0x87),"invalid")
    transform.emit(0xF6,0xC2,0x03)
    transform.branch((0x0F,0x85),"invalid")
    transform.emit(0x48,0x85,0xD2)
    transform.branch((0x0F,0x84),"done")
    transform.emit(0x48,0x85,0xC9)
    transform.branch((0x0F,0x84),"invalid")
    transform.emit(0x49,0x89,0xCA,0x49,0x01,0xD2)
    transform.branch((0x0F,0x82),"invalid")
    transform.emit(0x45,0x31,0xC0)
    transform.mark("loop")
    transform.emit(0x4C,0x3B,0xC2)
    transform.branch((0x0F,0x83),"done")
    transform.emit(0x46,0x8B,0x14,0x01)
    transform.emit(0x41,0x81,0xC2,0x04,0x03,0x02,0x01)
    transform.emit(0x46,0x89,0x14,0x01,0x49,0x83,0xC0,0x04)
    transform.branch((0xE9,),"loop")
    transform.mark("done")
    transform.emit(0x89,0xD0,0xC3)
    transform.mark("invalid")
    transform.emit(0x31,0xC0,0xC3)

    copy = CodeBuilder()
    copy.emit(0x49,0x3B,0xD1,0x49,0x0F,0x47,0xD1)
    copy.emit(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)
    copy.branch((0x0F,0x87),"invalid")
    copy.emit(0x48,0x85,0xD2)
    copy.branch((0x0F,0x84),"done")
    copy.emit(0x48,0x85,0xC9)
    copy.branch((0x0F,0x84),"invalid")
    copy.emit(0x4D,0x85,0xC0)
    copy.branch((0x0F,0x84),"invalid")
    copy.emit(0x49,0x89,0xCA,0x49,0x01,0xD2)
    copy.branch((0x0F,0x82),"invalid")
    copy.emit(0x4D,0x89,0xC3,0x49,0x01,0xD3)
    copy.branch((0x0F,0x82),"invalid")
    copy.emit(0x31,0xC0)
    copy.mark("loop")
    copy.emit(0x48,0x3B,0xC2)
    copy.branch((0x0F,0x83),"done")
    copy.emit(0x44,0x0F,0xB6,0x14,0x01,0x45,0x88,0x14,0x00,0x48,0xFF,0xC0)
    copy.branch((0xE9,),"loop")
    copy.mark("done")
    copy.emit(0xC3)
    copy.mark("invalid")
    copy.emit(0x31,0xC0,0xC3)

    merge = CodeBuilder()
    merge.emit(0x4C,0x8B,0x54,0x24,0x28,0x4C,0x8B,0x5C,0x24,0x30)
    merge.emit(0x49,0x3B,0xD1,0x49,0x0F,0x47,0xD1,0x49,0x3B,0xD3,0x49,0x0F,0x47,0xD3)
    merge.emit(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)
    merge.branch((0x0F,0x87),"invalid")
    merge.emit(0x48,0x85,0xD2)
    merge.branch((0x0F,0x84),"done")
    merge.emit(0x48,0x85,0xC9)
    merge.branch((0x0F,0x84),"invalid")
    merge.emit(0x4D,0x85,0xC0)
    merge.branch((0x0F,0x84),"invalid")
    merge.emit(0x4D,0x85,0xD2)
    merge.branch((0x0F,0x84),"invalid")
    merge.emit(0x49,0x89,0xCB,0x49,0x01,0xD3)
    merge.branch((0x0F,0x82),"invalid")
    merge.emit(0x4D,0x89,0xC3,0x49,0x01,0xD3)
    merge.branch((0x0F,0x82),"invalid")
    merge.emit(0x4D,0x89,0xD3,0x49,0x01,0xD3)
    merge.branch((0x0F,0x82),"invalid")
    merge.emit(0x31,0xC0)
    merge.mark("loop")
    merge.emit(0x48,0x3B,0xC2)
    merge.branch((0x0F,0x83),"done")
    merge.emit(0x44,0x0F,0xB6,0x0C,0x01,0x45,0x0F,0xB6,0x1C,0x00)
    merge.emit(0x45,0x00,0xD9,0x45,0x88,0x0C,0x02,0x48,0xFF,0xC0)
    merge.branch((0xE9,),"loop")
    merge.mark("done")
    merge.emit(0x89,0xD0,0xC3)
    merge.mark("invalid")
    merge.emit(0x31,0xC0,0xC3)

    return {
        "SharnouProbeReadU8Span": read.finish(),
        "SharnouProbeWriteU8Span": write.finish(),
        "SharnouProbeTransformI32Span": transform.finish(),
        "SharnouProbeCopyU8Pair": copy.finish(),
        "SharnouProbeMergeThreeBuffers": merge.finish(),
        "SharnouProbeReadU8Single": bytes((0x0F,0xB6,0x01,0xC3)),
        "SharnouProbeReadWriteI32Single": bytes((0x8B,0x01,0x83,0xC0,0x07,0x89,0x01,0xB8,0x01,0x00,0x00,0x00,0xC3)),
    }


def parse_pe(data: bytes) -> dict:
    require(len(data) >= 0x400 and data[:2] == b"MZ", "invalid or truncated DOS image")
    pe = u32(data, 0x3C)
    require(pe + 24 <= len(data) and data[pe:pe+4] == b"PE\0\0", "invalid PE signature or offset")
    machine = u16(data, pe + 4)
    section_count = u16(data, pe + 6)
    optional_size = u16(data, pe + 20)
    characteristics = u16(data, pe + 22)
    opt = pe + 24
    require(machine == 0x8664, "DLL machine is not AMD64")
    require(opt + optional_size <= len(data) and u16(data, opt) == 0x20B, "optional header is not PE32+")
    require(optional_size >= 240, "PE32+ optional header is incomplete")
    directory_count = u32(data, opt + 108)
    require(directory_count >= 16, "PE data-directory count is less than 16")
    section_table = opt + optional_size
    require(section_table + section_count * 40 <= len(data), "section table exceeds file bounds")
    sections = {}
    order = []
    for index in range(section_count):
        h = section_table + index * 40
        name = data[h:h+8].split(b"\0",1)[0].decode("ascii")
        require(name not in sections, f"duplicate PE section {name}")
        section = {
            "name": name,
            "virtual_size": u32(data,h+8),
            "rva": u32(data,h+12),
            "raw_size": u32(data,h+16),
            "raw_pointer": u32(data,h+20),
            "characteristics": u32(data,h+36),
        }
        require(section["raw_pointer"] + section["raw_size"] <= len(data), f"section {name} raw range exceeds file")
        sections[name] = section
        order.append(name)
    return {
        "pe":pe,"optional":opt,"section_count":section_count,"sections":sections,
        "section_order":order,"characteristics":characteristics,"entry_rva":u32(data,opt+16),
        "image_base":u64(data,opt+24),"size_of_image":u32(data,opt+56),
        "data_directories":[(u32(data,opt+112+i*8),u32(data,opt+116+i*8)) for i in range(16)],
    }


def rva_to_offset(layout: dict, rva: int, size: int) -> int:
    require(size > 0, "zero-length RVA mapping requested")
    for section in layout["sections"].values():
        start = section["rva"]
        end = start + section["raw_size"]
        if rva >= start and rva + size <= end:
            result = section["raw_pointer"] + (rva - start)
            require(result + size <= layout["_file_size"], "RVA mapping extends beyond file")
            return result
    raise VerificationError(f"RVA 0x{rva:08X}+0x{size:X} is not backed by a section")


def read_c_string(data: bytes, offset: int, max_end: int) -> str:
    require(0 <= offset < max_end <= len(data), "C string start/end is outside file")
    end = data.find(b"\0", offset, max_end)
    require(end >= 0, "unterminated PE string")
    raw = data[offset:end]
    require(raw and all(value < 0x80 for value in raw), "PE string is empty or non-ASCII")
    return raw.decode("ascii")


def verify_probe_dll(path: Path) -> dict:
    data = path.read_bytes()
    layout = parse_pe(data)
    layout["_file_size"] = len(data)
    require(layout["characteristics"] == 0x2022,
            f"probe DLL COFF characteristics expected 0x2022, got 0x{layout['characteristics']:04X}")
    require(layout["section_order"] == [".text",".rdata",".idata",".reloc",".edata",".pdata",".xdata"],
            f"unexpected DLL section order: {layout['section_order']}")
    sections = layout["sections"]
    text = sections[".text"]
    edata = sections[".edata"]
    idata = sections[".idata"]
    pdata = sections[".pdata"]
    xdata = sections[".xdata"]
    require(text["rva"] == 0x1000 and text["virtual_size"] > 0, "invalid .text placement or size")
    for name in (".rdata",".idata",".reloc",".edata",".pdata",".xdata"):
        require(sections[name]["raw_size"] > 0, f"section {name} has no raw backing")
    require((text["characteristics"] & 0x60000000) == 0x60000000 and (text["characteristics"] & 0x80000000) == 0,
            ".text is not read/execute and non-writable")
    require((idata["characteristics"] & 0x40000000) != 0 and (idata["characteristics"] & 0xA0000000) == 0,
            ".idata must be read-only and non-executable")
    require(not any(data[idata["raw_pointer"]:idata["raw_pointer"]+idata["raw_size"]]),
            "C5.4 DLL .idata is not completely zeroed")
    import_rva, import_size = layout["data_directories"][1]
    iat_rva, iat_size = layout["data_directories"][12]
    require((import_rva,import_size,iat_rva,iat_size) == (0,0,0,0),
            "probe DLL contains an import or IAT directory")
    require(layout["data_directories"][3] == (pdata["rva"],pdata["virtual_size"]),
            "exception directory does not exactly cover .pdata")
    export_rva, export_size = layout["data_directories"][0]
    require(export_rva == edata["rva"] and export_size == edata["virtual_size"] and export_size >= 40,
            "export directory does not exactly describe .edata")
    export_offset = rva_to_offset(layout,export_rva,40)
    module_name_rva = u32(data,export_offset+12)
    ordinal_base = u32(data,export_offset+16)
    number_functions = u32(data,export_offset+20)
    number_names = u32(data,export_offset+24)
    functions_rva = u32(data,export_offset+28)
    names_rva = u32(data,export_offset+32)
    ordinals_rva = u32(data,export_offset+36)
    require(ordinal_base == 1 and number_functions == number_names == 7,
            "export ordinal base or exact seven-export cardinality is wrong")
    expected_functions = export_rva + 40
    expected_names = expected_functions + 4 * number_functions
    expected_ordinals = expected_names + 4 * number_names
    require((functions_rva,names_rva,ordinals_rva) == (expected_functions,expected_names,expected_ordinals),
            "export address/name/ordinal arrays are not in canonical nonoverlapping order")
    require(export_rva <= module_name_rva < export_rva + export_size, "module name is outside .edata")
    module_name_offset = rva_to_offset(layout,module_name_rva,1)
    module_name = read_c_string(data,module_name_offset,edata["raw_pointer"]+edata["raw_size"])
    require(module_name == "SharnouNativeMemoryProbe.dll", f"incorrect export module name: {module_name}")
    functions_offset = rva_to_offset(layout,functions_rva,4*number_functions)
    names_offset = rva_to_offset(layout,names_rva,4*number_names)
    ordinals_offset = rva_to_offset(layout,ordinals_rva,2*number_names)
    string_cursor = module_name_rva + len(module_name.encode("ascii")) + 1
    exports = {}
    seen_targets = set()
    export_names=[]
    for index in range(number_names):
        name_rva = u32(data,names_offset+4*index)
        require(name_rva == string_cursor, "export name strings contain gaps, overlap or reordering")
        name_offset = rva_to_offset(layout,name_rva,1)
        name = read_c_string(data,name_offset,edata["raw_pointer"]+edata["raw_size"])
        ordinal_index = u16(data,ordinals_offset+2*index)
        require(ordinal_index == index, "export ordinal index is not canonical and sequential")
        function_rva = u32(data,functions_offset+4*ordinal_index)
        require(text["rva"] <= function_rva < text["rva"]+text["virtual_size"],
                f"export {name} is forwarded or does not target .text")
        require(function_rva not in seen_targets, "two named exports alias one function RVA")
        seen_targets.add(function_rva)
        exports[name]=function_rva
        export_names.append(name)
        string_cursor += len(name.encode("ascii"))+1
    require(export_names == EXPECTED_EXPORTS, "export directory names/order are not the exact seven registered C5 symbols")
    require(string_cursor == export_rva+export_size, ".edata contains trailing or unreferenced bytes")

    entry_offset = rva_to_offset(layout,layout["entry_rva"],6)
    require(data[entry_offset:entry_offset+6] == bytes((0xB8,1,0,0,0,0xC3)),
            "DllMain is not the loader-safe TRUE leaf stub")

    expected = expected_leaf_code()
    actual_ranges=[]
    for symbol in EXPECTED_EXPORTS:
        rva=exports[symbol]
        expected_bytes=expected[symbol]
        offset=rva_to_offset(layout,rva,len(expected_bytes))
        actual=data[offset:offset+len(expected_bytes)]
        require(actual == expected_bytes,
                f"{symbol} emitted bytes do not match independently reconstructed bounds-checked leaf contract")
        actual_ranges.append((rva,rva+len(expected_bytes),symbol))
    for left,right in zip(sorted(actual_ranges),sorted(actual_ranges)[1:]):
        require(left[1] <= right[0], f"export leaf ranges overlap: {left[2]} / {right[2]}")

    # Independently decode the AMD64 RUNTIME_FUNCTION / UNWIND_INFO records.
    exception_rva,exception_size=layout["data_directories"][3]
    require(exception_size > 0 and exception_size % 12 == 0, ".pdata must contain aligned RUNTIME_FUNCTION records")
    require(pdata["virtual_size"] == exception_size and pdata["virtual_size"] % 12 == 0,
            ".pdata extent is malformed")
    pdata_offset=rva_to_offset(layout,exception_rva,exception_size)
    xdata_offset=rva_to_offset(layout,xdata["rva"],xdata["virtual_size"])
    runtime_records=[]
    xdata_ranges=[]
    previous_end=0
    record_count=exception_size//12
    for index in range(record_count):
        off=pdata_offset+index*12
        begin=u32(data,off); end=u32(data,off+4); unwind=u32(data,off+8)
        require(text["rva"] <= begin < end <= text["rva"]+text["virtual_size"],
                f"RUNTIME_FUNCTION[{index}] is outside .text")
        require(index == 0 or begin >= previous_end, ".pdata entries overlap or are not sorted")
        require(unwind%4 == 0 and xdata["rva"] <= unwind < xdata["rva"]+xdata["virtual_size"],
                f"RUNTIME_FUNCTION[{index}] UNWIND_INFO pointer is invalid")
        unwind_off=rva_to_offset(layout,unwind,4)
        version_flags=data[unwind_off]
        version=version_flags&7
        flags=version_flags>>3
        prolog=data[unwind_off+1]
        count_codes=data[unwind_off+2]
        frame=data[unwind_off+3]
        require(version == 1 and flags == 0, f"UNWIND_INFO[{index}] version/flags outside leaf-profile contract")
        require(0 < prolog <= end-begin and (frame&0x0F) in (0,5), f"UNWIND_INFO[{index}] prologue/frame fields invalid")
        require((frame>>4) in (0,15), f"UNWIND_INFO[{index}] frame offset is unsupported")
        padded=count_codes+(count_codes%2)
        record_len=4+2*padded
        require(unwind_off+record_len <= len(data), f"UNWIND_INFO[{index}] exceeds file")
        slot=0
        last_code_offset=256
        while slot<count_codes:
            word=u16(data,unwind_off+4+slot*2)
            code_offset=word&0xff
            opbyte=word>>8
            op=opbyte&0x0f
            info=(opbyte>>4)&0x0f
            require(0 < code_offset <= prolog and code_offset < last_code_offset,
                    f"UNWIND_INFO[{index}] code offsets are not strictly descending/in-range")
            last_code_offset=code_offset
            if op==0:
                require(info in (3,5,6,7,12,13,14,15),"UWOP_PUSH_NONVOL names a volatile/reserved GPR")
                operand_slots=0
            elif op==1:
                require(info in (0,1),"UWOP_ALLOC_LARGE has invalid OpInfo")
                operand_slots=1 if info==0 else 2
            elif op==2:
                operand_slots=0
            elif op==3:
                require(info==0,"UWOP_SET_FPREG OpInfo must be zero")
                operand_slots=0
            elif op==4:
                require(info in (3,5,6,7,12,13,14,15),"UWOP_SAVE_NONVOL names a volatile/reserved GPR")
                operand_slots=1
            elif op==5:
                require(info in (3,5,6,7,12,13,14,15),"UWOP_SAVE_NONVOL_FAR names a volatile/reserved GPR")
                operand_slots=2
            else:
                raise VerificationError(f"UNWIND_INFO[{index}] uses unsupported UnwindOp {op}")
            require(slot+operand_slots < count_codes,f"UNWIND_INFO[{index}] operation operands are truncated")
            slot+=1+operand_slots
        if count_codes%2:
            require(u16(data,unwind_off+4+2*count_codes)==0,"UNWIND_INFO alignment padding is nonzero")
        xdata_ranges.append((unwind,unwind+record_len))
        runtime_records.append({"begin_rva":begin,"end_rva":end,"unwind_rva":unwind,"prologue_bytes":prolog,"code_slots":count_codes})
        previous_end=end
    for a,b in zip(sorted(xdata_ranges),sorted(xdata_ranges)[1:]):
        require(a[1] <= b[0], ".xdata UNWIND_INFO records overlap")
    for begin,end,symbol in actual_ranges:
        for record in runtime_records:
            require(not (begin < record["end_rva"] and record["begin_rva"] < end),
                    f"leaf export {symbol} is incorrectly assigned a non-leaf unwind range")

    return {
        "dll_sha256":hashlib.sha256(data).hexdigest(),
        "dll_bytes":len(data),
        "machine":"AMD64",
        "optional_header":"PE32+",
        "coff_characteristics":"0x2022",
        "section_order":layout["section_order"],
        "export_module":module_name,
        "export_count":len(exports),
        "exports":{name:{"rva":f"0x{rva:08X}","code_size":len(expected[name]),"code_sha256":hashlib.sha256(expected[name]).hexdigest()} for name,rva in exports.items()},
        "import_directory":"ABSENT",
        "iat_directory":"ABSENT",
        "idata_zero_filled":True,
        "runtime_function_count":len(runtime_records),
        "runtime_functions":runtime_records,
        "all_seven_exports_verified_as_leaf_code":True,
    }


def parse_imports(path: Path) -> dict:
    data=path.read_bytes()
    layout=parse_pe(data)
    layout["_file_size"]=len(data)
    sections=layout["sections"]
    import_rva,import_size=layout["data_directories"][1]
    iat_rva,iat_size=layout["data_directories"][12]
    require(import_rva and import_size>=20 and iat_rva and iat_size>=8,
            f"{path.name}: missing import/IAT directory")
    import_off=rva_to_offset(layout,import_rva,import_size)
    dlls=set(); identities=set(); total=0
    descriptor=0
    while True:
        off=import_off+descriptor*20
        require(off+20<=import_off+import_size,f"{path.name}: truncated import descriptor array")
        oft=u32(data,off); timestamp=u32(data,off+4); forward=u32(data,off+8)
        name_rva=u32(data,off+12); first_thunk=u32(data,off+16)
        if oft==name_rva==first_thunk==0:
            require(timestamp==0 and forward==0,"null descriptor has nonzero metadata")
            break
        require(name_rva and first_thunk,"import descriptor missing a required field")
        name_off=rva_to_offset(layout,name_rva,1)
        dll=read_c_string(data,name_off,len(data))
        dlls.add(dll)
        lookup=oft or first_thunk
        terminated=False
        for index in range(128):
            thunk_off=rva_to_offset(layout,lookup+index*8,8)
            value=u64(data,thunk_off)
            if value==0:
                terminated=True
                break
            require(value <= 0xffffffff,"ordinal/high-bit import thunk is prohibited")
            hint_name_off=rva_to_offset(layout,value,3)
            api=read_c_string(data,hint_name_off+2,len(data))
            identities.add(f"{dll}!{api}")
            rva_to_offset(layout,first_thunk+index*8,8)
            total+=1
        require(terminated,f"{path.name}: import lookup table has no null terminator")
        descriptor+=1
        require(descriptor<=16,"too many import descriptors")
    expected=EXPECTED_BASE_IMPORTS | set(EXPECTED_EXPORTS)
    actual=set(api.split("!",1)[1] for api in identities)
    require(dlls==EXPECTED_IMPORT_DLLS,
            f"{path.name}: DLL import closure differs: {sorted(dlls)}")
    require(actual==expected and total==36,
            f"{path.name}: API closure differs from 29 baseline + 7 C5: {sorted(actual ^ expected)}")
    c5={identity for identity in identities if identity.startswith("SharnouNativeMemoryProbe.dll!")}
    require(c5=={f"SharnouNativeMemoryProbe.dll!{name}" for name in EXPECTED_EXPORTS},
            f"{path.name}: C5 import identity set is not exact")
    return {"dlls":sorted(dlls),"import_count":total,"c5_symbols":sorted(c5)}


def verify_guard_sidecar(exe: Path, sidecar_path: Path, expect_native_buffer: bool) -> dict:
    sidecar=json.loads(sidecar_path.read_text(encoding="utf-8"))
    require(sidecar.get("schema")=="sharnou.compiler.native-buffer-guard-lifecycle.v1",
            f"{sidecar_path.name}: guard sidecar schema mismatch")
    require(sidecar.get("output_image_sha256")==sha256_file(exe),
            f"{sidecar_path.name}: sidecar binds to a different caller PE")
    profile=sidecar.get("profile",{})
    require(profile.get("guard_bytes")==16 and profile.get("leading_failure_exit_code")==196 and profile.get("trailing_failure_exit_code")==197,
            f"{sidecar_path.name}: guard contract is not C4.4 16-byte/196/197")
    require(sidecar.get("test_hook_enabled") is False,
            f"{sidecar_path.name}: test-only buffer corruption hook was enabled in a positive caller")
    functions=sidecar.get("functions",[])
    if not expect_native_buffer:
        require(all(not fn.get("local_objects",[]) for fn in functions),
                f"{sidecar_path.name}: caller declared scalar-only but contains NativeBuffer locals")
        return {"function_count":len(functions),"guarded_buffers":0,"checkpoint_count":0,"disposition":"NOT_APPLICABLE_SCALAR_POINTER"}
    require(len(functions)>=1,f"{sidecar_path.name}: no NativeBuffer caller frame was recorded")
    for fn in functions:
        objects=fn.get("local_objects",[])
        require(objects,f"{sidecar_path.name}: function has no compiler-owned NativeBuffer")
        events=fn.get("events",[])
        verified={(event.get("source_symbol_id"),event.get("side")) for event in events if event.get("kind")=="guard_verify"}
        checkpoints=[event for event in events if event.get("kind")=="call_checkpoint"]
        require(checkpoints,f"{sidecar_path.name}: no before/after synchronous-call guard checkpoint")
        for obj in objects:
            symbol=obj.get("source_symbol_id")
            require((symbol,"leading") in verified and (symbol,"trailing") in verified,
                    f"{sidecar_path.name}: both canaries are not checked for NativeBuffer symbol {symbol}")
        failures={row.get("side"):row.get("exit_code") for row in fn.get("failure_labels",[])}
        require(failures.get("leading")==196 and failures.get("trailing")==197,
                f"{sidecar_path.name}: generated failure labels do not retain 196/197")
    return {"function_count":len(functions),"guarded_buffers":sum(len(fn["local_objects"]) for fn in functions),"checkpoint_count":sum(1 for fn in functions for event in fn["events"] if event.get("kind")=="call_checkpoint"),"disposition":"PASS"}


def verify_runtime(evidence_path: Path, dll_path: Path, source_root: Path) -> dict:
    evidence=json.loads(evidence_path.read_text(encoding="utf-8"))
    require(evidence.get("schema")=="sharnou.a4-c5-4.probe-dll-runtime-evidence.v1",
            "runtime evidence schema mismatch")
    require(evidence.get("candidate_sha") and len(evidence["candidate_sha"])==40,
            "runtime evidence has no exact source commit")
    require(evidence.get("runner_image")=="windows-2022" and evidence.get("runner_os")=="Windows",
            "runtime evidence was not produced by windows-2022")
    require(evidence.get("host_process_64bit") is True,"runtime harness was not a 64-bit process")
    production_sha=sha256_file(dll_path)
    require(evidence.get("dll_sha256")==production_sha,"runtime evidence DLL hash does not match the final probe DLL")
    source_checks={
        "compiler_sha256":"Stage0/SharnouCompiler.ps1",
        "probe_module_sha256":"Stage0/A4C5NativeMemoryProbe.ps1",
        "pe_verifier_sha256":"Tools/SharnouPEVerify.ps1",
        "manifest_sha256":"Manifests/Win64NativeMemoryBorrowSignatures.v1.json",
        "anchor_source_sha256":"Tests/A4C5.4/ProbeLibraryAnchor.sharnou",
    }
    for key,relative in source_checks.items():
        source=source_root/relative
        require(source.is_file(),f"source evidence input missing: {relative}")
        require(evidence.get(key)==sha256_file(source),f"runtime evidence source digest mismatch: {relative}")
    direct=evidence.get("direct_export_calls",[])
    direct_by_symbol={row.get("symbol"):row for row in direct}
    require(set(direct_by_symbol)==set(EXPECTED_EXPORTS),"runtime harness did not invoke all seven actual DLL exports")
    for symbol,row in direct_by_symbol.items():
        require(row.get("result")=="PASS",f"direct export call failed: {symbol}")
    pointers=evidence.get("direct_pointer_values_hex",[])
    require(len(pointers)>=10 and all(int(value,16)>0xffffffff for value in pointers),
            "runtime fixture did not exercise actual pointers above 4 GiB")
    callers=evidence.get("caller_executions",[])
    require(len(callers)==7,"runtime harness did not execute all seven C5.3 callers")
    by_fixture={row.get("fixture"):row for row in callers}
    require(set(by_fixture)==set(EXPECTED_FIXTURES),"caller execution fixture set differs from the seven C5.3 positive cases")
    for fixture,symbol in EXPECTED_FIXTURES.items():
        row=by_fixture[fixture]
        require(row.get("symbol")==symbol and row.get("process_exit_code")==0,
                f"compiled caller did not return zero: {fixture}")
        exe=dll_path.parent/"callers"/row.get("executable","")
        require(exe.is_file() and sha256_file(exe)==row.get("executable_sha256"),
                f"caller PE hash mismatch or missing executable: {fixture}")
        imports=parse_imports(exe)
        guard=verify_guard_sidecar(exe,Path(str(exe)+".native-buffer-guards.json"),expect_native_buffer=int(row.get("native_buffer_count",0))>0)
        expected_guard="PASS" if guard["guarded_buffers"]>0 else "NOT_APPLICABLE_SCALAR_POINTER"
        require(row.get("leading_guard_integrity")==expected_guard and row.get("trailing_guard_integrity")==expected_guard,
                f"caller guard result is inconsistent with its NativeBuffer objects: {fixture}")
        require(int(row.get("native_buffer_count",0))==guard["guarded_buffers"],
                f"NativeBuffer count differs from the independently read sidecar: {fixture}")
        row["independent_import_verification"]=imports
        row["independent_guard_verification"]=guard
    mutants=evidence.get("guard_mutations",[])
    require(len(mutants)==2,"runtime evidence must include leading and trailing OOB probe mutants")
    mutation_by_kind={row.get("kind"):row for row in mutants}
    require(set(mutation_by_kind)==set(EXPECTED_GUARD_MUTATIONS),"guard mutant set is incomplete")
    for kind,(exit_code,original,mutated) in EXPECTED_GUARD_MUTATIONS.items():
        row=mutation_by_kind[kind]
        require(row.get("observed_exit_code")==exit_code and row.get("expected_exit_code")==exit_code,
                f"{kind} OOB mutation did not produce C4.4 exit code {exit_code}")
        require(row.get("original_instruction_hex")==original and row.get("mutated_instruction_hex")==mutated,
                f"{kind} OOB mutation bytes do not match the intended instruction alteration")
        mutant=Path(str(dll_path.parent)/("adversarial-"+kind)/"SharnouNativeMemoryProbe.dll")
        require(mutant.is_file() and sha256_file(mutant)==row.get("mutant_sha256"),
                f"{kind} adversarial DLL mutant hash mismatch")
    require(evidence.get("checks_failed")==0 and evidence.get("disposition")=="PASS_C5_4_PROBE_DLL_AND_SYNCHRONOUS_RUNTIME",
            "runtime harness did not report a clean C5.4 pass")
    runtime_log=evidence_path.parent/"runtime.log"
    require(runtime_log.is_file(),"runtime.log is missing")
    log_text=runtime_log.read_text(encoding="utf-8")
    for symbol in EXPECTED_EXPORTS:
        require(f"PASS GetProcAddress resolves exact export {symbol}" in log_text,
                f"runtime log omits actual export resolution: {symbol}")
    for code in (196,197):
        require(f"exits {code}" in log_text,f"runtime log omits guard exit code {code}")
    return {
        "candidate_sha":evidence["candidate_sha"],
        "runner_image":evidence["runner_image"],
        "dll_sha256":production_sha,
        "direct_export_call_count":len(direct),
        "caller_execution_count":len(callers),
        "caller_import_and_guard_checks":"PASS",
        "adversarial_mutation_exit_codes":{"leading":196,"trailing":197},
        "runtime_log_sha256":sha256_file(runtime_log),
    }


def verify_checksum_manifest(root: Path, manifest: Path) -> dict:
    text=manifest.read_text(encoding="utf-8")
    seen=set()
    verified=0
    for line_number,line in enumerate(text.splitlines(),1):
        if not line.strip():
            continue
        parts=line.split("  ",1)
        require(len(parts)==2,f"SHA256SUMS line {line_number} is malformed")
        expected,relative=parts
        require(len(expected)==64 and all(ch in "0123456789abcdefABCDEF" for ch in expected),
                f"SHA256SUMS line {line_number} has an invalid digest")
        relative=relative.strip().replace("\\","/")
        require(relative and not relative.startswith("/") and ".." not in Path(relative).parts,
                f"SHA256SUMS path traversal at line {line_number}")
        require(relative not in seen,f"duplicate SHA256SUMS path: {relative}")
        seen.add(relative)
        target=(root/relative).resolve()
        require(target.is_file() and root.resolve() in target.parents,
                f"SHA256SUMS target is missing or escapes package root: {relative}")
        require(sha256_file(target).lower()==expected.lower(),
                f"SHA256SUMS digest mismatch: {relative}")
        verified+=1
    require(verified>0,"SHA256SUMS is empty")
    return {"entries":verified,"all_verified":True}


def main() -> int:
    parser=argparse.ArgumentParser()
    parser.add_argument("--dll",type=Path,required=True)
    parser.add_argument("--runtime-evidence",type=Path,required=True)
    parser.add_argument("--source-root",type=Path,required=True)
    parser.add_argument("--report",type=Path,required=True)
    parser.add_argument("--package-root",type=Path)
    parser.add_argument("--checksums",type=Path)
    args=parser.parse_args()
    try:
        dll_report=verify_probe_dll(args.dll)
        runtime_report=verify_runtime(args.runtime_evidence,args.dll,args.source_root)
        checksum_report=None
        if args.package_root or args.checksums:
            require(args.package_root is not None and args.checksums is not None,
                    "--package-root and --checksums must be supplied together")
            checksum_report=verify_checksum_manifest(args.package_root,args.checksums)
        result={
            "schema":"sharnou.a4-c5-4.independent-pe-runtime-verification.v1",
            "disposition":"PASS_C5_4_RAW_PE_EXPORT_RUNTIME_AND_INTEGRITY",
            "dll":dll_report,
            "runtime":runtime_report,
            "checksums":checksum_report,
        }
        args.report.parent.mkdir(parents=True,exist_ok=True)
        args.report.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n",encoding="utf-8")
        print("C5.4 independent verifier: PASS")
        print(f"DLL SHA-256: {dll_report['dll_sha256']}")
        print(f"Verified exports: {dll_report['export_count']}")
        print(f"Runtime callers: {runtime_report['caller_execution_count']}")
        if checksum_report:
            print(f"SHA256SUMS entries: {checksum_report['entries']}")
        print(f"Report: {args.report}")
        return 0
    except (OSError,ValueError,KeyError,TypeError,VerificationError,struct.error) as exc:
        print(f"C5.4 independent verifier: FAIL: {exc}",file=sys.stderr)
        return 1


if __name__=="__main__":
    raise SystemExit(main())
