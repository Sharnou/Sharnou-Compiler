#!/usr/bin/env python3
"""C5.5 adversarial raw-PE/ABI mutation and C5.1-C5.4 aggregate verifier.

Uses only Python's standard library. The C5.4 and C5.3 validators are loaded
from the exact candidate source tree and invoked as independent oracles.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any, Callable


EXPECTED_HEAD_PARENT = "34f845250356394da721751b3bc2b8dbc4aaa8c9"
EXPECTED_CALLERS = {
    "positive_read_u8_span.exe": "SharnouProbeReadU8Span",
    "positive_write_u8_span.exe": "SharnouProbeWriteU8Span",
    "positive_transform_i32_span.exe": "SharnouProbeTransformI32Span",
    "positive_copy_u8_pair.exe": "SharnouProbeCopyU8Pair",
    "positive_merge_three_buffers.exe": "SharnouProbeMergeThreeBuffers",
    "positive_read_u8_single.exe": "SharnouProbeReadU8Single",
    "positive_read_write_i32_single.exe": "SharnouProbeReadWriteI32Single",
}


class BoundaryError(RuntimeError):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise BoundaryError(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256(path.read_bytes())


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    require(spec is not None and spec.loader is not None, f"cannot load verifier module: {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def u16(data: bytes | bytearray, off: int) -> int:
    require(0 <= off and off + 2 <= len(data), f"U16 outside image at 0x{off:X}")
    return struct.unpack_from("<H", data, off)[0]


def u32(data: bytes | bytearray, off: int) -> int:
    require(0 <= off and off + 4 <= len(data), f"U32 outside image at 0x{off:X}")
    return struct.unpack_from("<I", data, off)[0]


def u64(data: bytes | bytearray, off: int) -> int:
    require(0 <= off and off + 8 <= len(data), f"U64 outside image at 0x{off:X}")
    return struct.unpack_from("<Q", data, off)[0]


def p16(data: bytearray, off: int, value: int) -> None:
    require(0 <= off and off + 2 <= len(data), f"P16 outside image at 0x{off:X}")
    struct.pack_into("<H", data, off, value)


def p32(data: bytearray, off: int, value: int) -> None:
    require(0 <= off and off + 4 <= len(data), f"P32 outside image at 0x{off:X}")
    struct.pack_into("<I", data, off, value)


def p64(data: bytearray, off: int, value: int) -> None:
    require(0 <= off and off + 8 <= len(data), f"P64 outside image at 0x{off:X}")
    struct.pack_into("<Q", data, off, value)


def pe_layout(data: bytes | bytearray) -> dict[str, Any]:
    require(len(data) >= 0x400 and data[:2] == b"MZ", "image is not a complete MZ PE")
    pe = u32(data, 0x3C)
    require(pe + 24 <= len(data) and data[pe:pe + 4] == b"PE\0\0", "invalid PE signature")
    section_count = u16(data, pe + 6)
    optional_size = u16(data, pe + 20)
    optional = pe + 24
    require(optional + optional_size <= len(data), "optional header extends past file")
    section_table = optional + optional_size
    sections: dict[str, dict[str, int]] = {}
    for i in range(section_count):
        h = section_table + i * 40
        require(h + 40 <= len(data), "section table extends past file")
        name = data[h:h + 8].split(b"\0", 1)[0].decode("ascii")
        require(name not in sections, f"duplicate PE section {name}")
        vs, rva, raw_size, raw_ptr = struct.unpack_from("<IIII", data, h + 8)
        require(raw_ptr + raw_size <= len(data), f"section {name} raw data exceeds file")
        sections[name] = {
            "header": h, "virtual_size": vs, "rva": rva,
            "raw_size": raw_size, "raw_pointer": raw_ptr,
        }
    return {
        "pe": pe,
        "optional": optional,
        "section_count": section_count,
        "sections": sections,
        "characteristics": u16(data, pe + 22),
    }


def rva_offset(layout: dict[str, Any], rva: int, size: int) -> int:
    require(size > 0, "zero-size RVA mapping")
    for sec in layout["sections"].values():
        start = sec["rva"]
        end = start + sec["raw_size"]
        if start <= rva and rva + size <= end:
            off = sec["raw_pointer"] + rva - start
            require(off + size <= len(layout.get("_data", b"")) or off + size <= layout.get("file_size", 0),
                    "RVA maps past file")
            return off
    raise BoundaryError(f"RVA 0x{rva:08X}+0x{size:X} is not backed by raw section data")


def mapped_offset(layout: dict[str, Any], data: bytes | bytearray, rva: int, size: int) -> int:
    layout["file_size"] = len(data)
    return rva_offset(layout, rva, size)


def read_z(data: bytes | bytearray, offset: int, end: int) -> bytes:
    require(0 <= offset < end <= len(data), "string range is outside image")
    term = data.find(b"\0", offset, end)
    require(term >= 0, "unterminated PE string")
    return bytes(data[offset:term])


def export_directory(data: bytes | bytearray, layout: dict[str, Any]) -> dict[str, Any]:
    opt = layout["optional"]
    export_rva, export_size = struct.unpack_from("<II", data, opt + 112)
    require(export_rva and export_size >= 40, "missing PE export directory")
    off = mapped_offset(layout, data, export_rva, 40)
    module_rva = u32(data, off + 12)
    ordinal_base = u32(data, off + 16)
    nf = u32(data, off + 20)
    nn = u32(data, off + 24)
    functions_rva = u32(data, off + 28)
    names_rva = u32(data, off + 32)
    ordinals_rva = u32(data, off + 36)
    functions_off = mapped_offset(layout, data, functions_rva, max(4, nf * 4))
    names_off = mapped_offset(layout, data, names_rva, max(4, nn * 4))
    ordinals_off = mapped_offset(layout, data, ordinals_rva, max(2, nn * 2))
    edata = layout["sections"][".edata"]
    edata_raw_end = edata["raw_pointer"] + edata["raw_size"]
    module_off = mapped_offset(layout, data, module_rva, 1)
    module_name = read_z(data, module_off, edata_raw_end).decode("ascii")
    exports: dict[str, int] = {}
    names: list[str] = []
    for index in range(nn):
        name_rva = u32(data, names_off + index * 4)
        name_off = mapped_offset(layout, data, name_rva, 1)
        name = read_z(data, name_off, edata_raw_end).decode("ascii")
        ordinal = u16(data, ordinals_off + index * 2)
        target_index = ordinal
        target = u32(data, functions_off + target_index * 4) if target_index < nf else 0
        exports[name] = target
        names.append(name)
    return {
        "export_rva": export_rva, "export_size": export_size,
        "directory_offset": off, "module_name_rva": module_rva,
        "module_name": module_name, "ordinal_base": ordinal_base,
        "number_functions": nf, "number_names": nn,
        "functions_rva": functions_rva, "names_rva": names_rva,
        "ordinals_rva": ordinals_rva, "functions_offset": functions_off,
        "names_offset": names_off, "ordinals_offset": ordinals_off,
        "exports": exports, "names": names,
    }


def rebuild_export_directory(
    original: bytes,
    layout: dict[str, Any],
    export_map: dict[str, int],
    module_name: str = "SharnouNativeMemoryProbe.dll",
) -> bytes:
    """Rebuild canonical Sharnou .edata (including exact export string layout)."""
    edata = layout["sections"][".edata"]
    export_rva = edata["rva"]
    names = sorted(export_map)
    count = len(names)
    functions_offset = 40
    names_offset = functions_offset + count * 4
    ordinals_offset = names_offset + count * 4
    cursor = ordinals_offset + count * 2
    module_offset = cursor
    cursor += len(module_name.encode("ascii")) + 1
    name_offsets: dict[str, int] = {}
    for name in names:
        name_offsets[name] = cursor
        cursor += len(name.encode("ascii")) + 1
    payload = bytearray(cursor)
    p32(payload, 12, export_rva + module_offset)
    p32(payload, 16, 1)
    p32(payload, 20, count)
    p32(payload, 24, count)
    p32(payload, 28, export_rva + functions_offset)
    p32(payload, 32, export_rva + names_offset)
    p32(payload, 36, export_rva + ordinals_offset)
    payload[module_offset:module_offset + len(module_name)] = module_name.encode("ascii")
    for index, name in enumerate(names):
        p32(payload, functions_offset + index * 4, int(export_map[name]))
        p32(payload, names_offset + index * 4, export_rva + name_offsets[name])
        p16(payload, ordinals_offset + index * 2, index)
        start = name_offsets[name]
        payload[start:start + len(name)] = name.encode("ascii")
    require(len(payload) <= edata["raw_size"], "rebuilt .edata exceeds existing raw section backing")
    mutated = bytearray(original)
    start = edata["raw_pointer"]
    mutated[start:start + edata["raw_size"]] = b"\0" * edata["raw_size"]
    mutated[start:start + len(payload)] = payload
    p32(mutated, edata["header"] + 8, len(payload))
    p32(mutated, layout["optional"] + 112, export_rva)
    p32(mutated, layout["optional"] + 116, len(payload))
    return bytes(mutated)


def decode_injected_import(data: bytes | bytearray) -> str:
    """Decode the deliberately injected import descriptor, lookup thunk and IAT slot."""
    layout = pe_layout(data)
    optional = layout["optional"]
    import_rva, import_size = struct.unpack_from("<II", data, optional + 120)
    iat_rva, iat_size = struct.unpack_from("<II", data, optional + 208)
    require(import_size == 40 and iat_size == 16, "injected import/IAT directories have unexpected extents")
    descriptor = mapped_offset(layout, data, import_rva, 40)
    lookup_rva, timestamp, forward, module_rva, first_thunk = struct.unpack_from("<IIIII", data, descriptor)
    require(timestamp == 0 and forward == 0 and lookup_rva and module_rva and first_thunk,
            "injected import descriptor fields are malformed")
    module_off = mapped_offset(layout, data, module_rva, 1)
    module = read_z(data, module_off, len(data)).decode("ascii")
    lookup_off = mapped_offset(layout, data, lookup_rva, 16)
    hint_name_rva = u64(data, lookup_off)
    require(u64(data, lookup_off + 8) == 0, "injected import lookup table lacks a null terminator")
    hint_off = mapped_offset(layout, data, hint_name_rva, 3)
    symbol = read_z(data, hint_off + 2, len(data)).decode("ascii")
    iat_off = mapped_offset(layout, data, first_thunk, 16)
    require(u64(data, iat_off) == hint_name_rva and u64(data, iat_off + 8) == 0,
            "injected IAT slot does not match the lookup thunk")
    null_descriptor = data[descriptor + 20:descriptor + 40]
    require(null_descriptor == b"\0" * 20, "injected import directory lacks a null descriptor")
    return f"{module}!{symbol}"


def make_dll_mutants(dll_bytes: bytes, c54: Any) -> list[tuple[str, bytes, str, dict[str, Any]]]:
    layout = pe_layout(dll_bytes)
    layout["_data"] = dll_bytes
    edata = layout["sections"][".edata"]
    pdata = layout["sections"][".pdata"]
    xdata = layout["sections"][".xdata"]
    idata = layout["sections"][".idata"]
    exp = export_directory(dll_bytes, layout)
    results: list[tuple[str, bytes, str, dict[str, Any]]] = []

    # 1. Wrong exported module identity; string length and directory shape stay valid.
    wrong_name = bytearray(dll_bytes)
    module_off = mapped_offset(layout, wrong_name, exp["module_name_rva"], len(exp["module_name"]) + 1)
    wrong_name[module_off] = ord("X")
    results.append(("wrong_module_name", bytes(wrong_name), "incorrect export module name", {"mutated": "SharnouNativeMemoryProbe.dll -> XharnouNativeMemoryProbe.dll"}))

    # 2. Missing export; rebuild a structurally consistent six-name directory.
    missing_map = dict(exp["exports"])
    missing_symbol = "SharnouProbeWriteU8Span"
    require(missing_symbol in missing_map, "missing-export mutation symbol not found")
    del missing_map[missing_symbol]
    missing = rebuild_export_directory(dll_bytes, layout, missing_map)
    results.append(("missing_export", missing, "export ordinal base or exact seven-export cardinality is wrong", {"removed_export": missing_symbol, "remaining_exports": 6}))

    # 3. Additional valid named export, ordinal and unique .text target.
    extra_map = dict(exp["exports"])
    extra_symbol = "SharnouProbeUnauthorized"
    text = layout["sections"][".text"]
    used = set(extra_map.values())
    candidate = next((text["rva"] + i for i in range(1, text["virtual_size"]) if text["rva"] + i not in used), None)
    require(candidate is not None, "cannot allocate a distinct .text target for extra export")
    extra_map[extra_symbol] = int(candidate)
    extra = rebuild_export_directory(dll_bytes, layout, extra_map)
    results.append(("extra_export", extra, "export ordinal base or exact seven-export cardinality is wrong", {"added_export": extra_symbol, "target_rva": f"0x{candidate:08X}", "advertised_exports": 8}))

    # 4. A non-canonical ordinal-index mapping.
    bad_ordinal = bytearray(dll_bytes)
    ordinals_off = exp["ordinals_offset"]
    p16(bad_ordinal, ordinals_off, 1)
    results.append(("invalid_ordinal", bytes(bad_ordinal), "export ordinal index is not canonical and sequential", {"ordinal_index": 1, "expected_index": 0}))

    # 5. An export target RVA outside executable .text.
    bad_rva = bytearray(dll_bytes)
    p32(bad_rva, exp["functions_offset"], 0x7FFF0000)
    results.append(("invalid_export_rva", bytes(bad_rva), "does not target .text", {"mutated_rva": "0x7FFF0000"}))

    # 6. A valid-shaped unauthorized import descriptor, lookup thunk and IAT slot.
    import_mutant = bytearray(dll_bytes)
    idata_base = idata["rva"]
    idata_off = idata["raw_pointer"]
    import_mutant[idata_off:idata_off + idata["raw_size"]] = b"\0" * idata["raw_size"]
    descriptor = idata_off
    lookup_rva = idata_base + 0x80
    module_rva = idata_base + 0x40
    iat_rva = idata_base + 0xA0
    name_rva = idata_base + 0xC0
    p32(import_mutant, descriptor, lookup_rva)
    p32(import_mutant, descriptor + 12, module_rva)
    p32(import_mutant, descriptor + 16, iat_rva)
    import_mutant[idata_off + 0x40:idata_off + 0x40 + 8] = b"evil.dll\0"
    p64(import_mutant, idata_off + 0x80, name_rva)
    p64(import_mutant, idata_off + 0xA0, name_rva)
    p16(import_mutant, idata_off + 0xC0, 0)
    injected = b"SharnouProbeUnauthorized"
    import_mutant[idata_off + 0xC2:idata_off + 0xC2 + len(injected)] = injected
    p32(import_mutant, layout["optional"] + 120, idata_base)
    p32(import_mutant, layout["optional"] + 124, 40)
    p32(import_mutant, layout["optional"] + 208, iat_rva)
    p32(import_mutant, layout["optional"] + 212, 16)
    # Independently decode enough of the mutated descriptor to prove this is a real import injection.
    injected_identity = decode_injected_import(import_mutant)
    require(injected_identity == "evil.dll!SharnouProbeUnauthorized", "unauthorized import mutation did not decode to the intended DLL/symbol")
    results.append(("unauthorized_import", bytes(import_mutant), ".idata is not completely zeroed", {"injected_identity": injected_identity, "import_directory_rva": f"0x{idata_base:08X}", "iat_rva": f"0x{iat_rva:08X}", "descriptor_lookup_iat_verified": True}))

    # 7. Corrupt the RUNTIME_FUNCTION begin RVA in .pdata.
    bad_pdata = bytearray(dll_bytes)
    exception_rva = u32(dll_bytes, layout["optional"] + 136)
    pdata_offset = mapped_offset(layout, bad_pdata, exception_rva, 12)
    bad_begin = text["rva"] + text["virtual_size"] + 0x10
    p32(bad_pdata, pdata_offset, bad_begin)
    results.append(("corrupt_pdata", bytes(bad_pdata), "RUNTIME_FUNCTION[0] is outside .text", {"mutated_begin_rva": f"0x{bad_begin:08X}"}))

    # 8. Corrupt the referenced UNWIND_INFO version byte in .xdata.
    bad_xdata = bytearray(dll_bytes)
    unwind_rva = u32(dll_bytes, pdata_offset + 8)
    unwind_offset = mapped_offset(layout, bad_xdata, unwind_rva, 4)
    original_version = bad_xdata[unwind_offset]
    bad_xdata[unwind_offset] = 0
    require(original_version & 0x07 == 1, "baseline unwind version is not the expected version 1")
    results.append(("corrupt_xdata", bytes(bad_xdata), "version/flags outside leaf-profile contract", {"original_version_flags": original_version, "mutated_version_flags": 0, "unwind_rva": f"0x{unwind_rva:08X}"}))

    return results


def verify_expected_dll_rejection(c54: Any, name: str, image: bytes, expected: str, path: Path, detail: dict[str, Any]) -> dict[str, Any]:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(image)
    actual_error = ""
    rejected = False
    try:
        c54.verify_probe_dll(path)
    except c54.VerificationError as exc:
        rejected = True
        actual_error = str(exc)
    require(rejected, f"DLL adversarial mutation was incorrectly accepted: {name}")
    require(expected.lower() in actual_error.lower(),
            f"DLL mutation {name} rejected for the wrong reason: expected {expected!r}; got {actual_error!r}")
    return {
        "mutation": name,
        "result": "PASS_REJECTED",
        "mutant_sha256": sha256(image),
        "mutant_path": str(path),
        "expected_rejection": expected,
        "observed_rejection": actual_error,
        **detail,
    }


def refresh_caller_sidecar(image: bytes, sidecar: dict[str, Any], layout: dict[str, Any]) -> dict[str, Any]:
    text = layout["sections"][".text"]
    text_bytes = image[text["raw_pointer"]:text["raw_pointer"] + int(sidecar["text_size_bytes"])]
    updated = json.loads(json.dumps(sidecar))
    updated["output_image_sha256"] = sha256(image)
    updated["text_sha256"] = sha256(text_bytes)
    return updated


def run_c53_verifier(
    c53_path: Path,
    image_path: Path,
    sidecar_path: Path,
    manifest_path: Path,
    expected_head: str,
    report_path: Path,
) -> tuple[int, str]:
    command = [
        sys.executable, str(c53_path), "--image", str(image_path),
        "--sidecar", str(sidecar_path), "--manifest", str(manifest_path),
        "--expected-head", expected_head, "--report", str(report_path),
    ]
    process = subprocess.run(command, capture_output=True, text=True, check=False)
    return process.returncode, (process.stdout + process.stderr).strip()


def verify_caller_baselines(
    c53_path: Path,
    callers_root: Path,
    manifest_path: Path,
    expected_head: str,
    work_root: Path,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for executable, symbol in EXPECTED_CALLERS.items():
        image = callers_root / executable
        sidecar_path = Path(str(image) + ".c5-borrow-calls.json")
        require(image.is_file() and sidecar_path.is_file(), f"C5.3 caller/sidecar is missing: {executable}")
        sidecar = json.loads(sidecar_path.read_text(encoding="utf-8"))
        require(sidecar.get("source_commit", "").lower() == expected_head.lower(), f"{executable} sidecar is not bound to this C5.5 exact head")
        require(len(sidecar.get("calls", [])) == 1 and sidecar["calls"][0].get("symbol") == symbol,
                f"{executable} does not contain its registered single callsite")
        report_path = work_root / "baseline-c53" / (image.stem + ".json")
        code, output = run_c53_verifier(c53_path, image, sidecar_path, manifest_path, expected_head, report_path)
        require(code == 0, f"C5.3 baseline raw-PE verifier failed for {executable}: {output}")
        report = json.loads(report_path.read_text(encoding="utf-8"))
        require(report.get("candidate_sha") == expected_head.lower() and report.get("symbol") == symbol,
                f"C5.3 baseline report is not bound to the exact head/symbol: {executable}")
        rows.append({
            "executable": executable,
            "symbol": symbol,
            "sha256": sha256_file(image),
            "result": "PASS_C53_RAW_PE_CALLSITE",
            "report_sha256": sha256_file(report_path),
        })
    return rows


def make_caller_return_mutant(
    source_image: Path,
    source_sidecar: Path,
    mutation_name: str,
    caller_root: Path,
    c53_path: Path,
    manifest_path: Path,
    expected_head: str,
    output_root: Path,
    expected_error: str,
) -> dict[str, Any]:
    original = source_image.read_bytes()
    sidecar = json.loads(source_sidecar.read_text(encoding="utf-8"))
    layout = pe_layout(original)
    text = layout["sections"][".text"]
    call = sidecar["calls"][0]
    check = call["returnCheck"]
    check_start = int(check["startOffset"])
    mutated = bytearray(original)
    if mutation_name == "return_count_over_capacity":
        maximum = int(check["maximumBytes"])
        require(mutated[text["raw_pointer"] + check_start] == 0x3D, "caller lacks expected CMP EAX,imm32 at return guard")
        actual = u32(mutated, text["raw_pointer"] + check_start + 1)
        require(actual == maximum, "caller return guard immediate differs from sidecar before mutation")
        p32(mutated, text["raw_pointer"] + check_start + 1, maximum + 1)
        detail = {"export": call["symbol"], "capacity_bytes": maximum, "mutated_maximum": maximum + 1}
    elif mutation_name == "i32_non_four_byte_return":
        require(call["symbol"] == "SharnouProbeTransformI32Span", "I32 alignment mutation must use the TransformI32 caller")
        require(int(call["returnContract"]["divisibleBy"]) == 4, "I32 manifest contract is not four-byte divisible")
        mask_offset = check_start + 5 + 6  # CMP EAX,imm32 followed by Jcc rel32.
        require(mutated[text["raw_pointer"] + mask_offset] == 0xA9, "caller lacks TEST EAX,mask alignment guard")
        old_mask = u32(mutated, text["raw_pointer"] + mask_offset + 1)
        require(old_mask == 3, f"I32 return guard mask expected 3, got {old_mask}")
        p32(mutated, text["raw_pointer"] + mask_offset + 1, 0)
        detail = {"export": call["symbol"], "required_divisor": 4, "original_mask": old_mask, "mutated_mask": 0}
    else:
        raise BoundaryError(f"unknown caller mutation: {mutation_name}")

    image_path = output_root / "Mutants" / (mutation_name + ".exe")
    sidecar_path = Path(str(image_path) + ".c5-borrow-calls.json")
    report_path = output_root / "Mutants" / (mutation_name + ".verifier-report.json")
    image_path.parent.mkdir(parents=True, exist_ok=True)
    bytes_out = bytes(mutated)
    image_path.write_bytes(bytes_out)
    updated = refresh_caller_sidecar(bytes_out, sidecar, layout)
    sidecar_path.write_text(json.dumps(updated, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    code, output = run_c53_verifier(c53_path, image_path, sidecar_path, manifest_path, expected_head, report_path)
    require(code != 0, f"C5.3 independent verifier incorrectly accepted caller mutation {mutation_name}")
    require(expected_error.lower() in output.lower(),
            f"caller mutation {mutation_name} was rejected for the wrong reason: expected {expected_error!r}; got {output!r}")
    return {
        "mutation": mutation_name,
        "result": "PASS_REJECTED_BY_RAW_PE_SEMANTIC_DECODER",
        "mutant_sha256": sha256(bytes_out),
        "mutant_path": str(image_path),
        "mutant_sidecar_sha256": sha256_file(sidecar_path),
        "expected_rejection": expected_error,
        "observed_rejection": output,
        **detail,
    }


def verify_source_manifest(source_root: Path, manifest_path: Path, expected_head: str) -> dict[str, Any]:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    require(manifest.get("schema") == "sharnou.a4c5-5.source-closure.v1", "C5.5 source-manifest schema mismatch")
    require(manifest.get("candidate_sha", "").lower() == expected_head.lower(), "source closure is bound to a different head")
    rows = manifest.get("files", [])
    require(rows and len(rows) == int(manifest.get("file_count", -1)), "source closure row count mismatch")
    seen: set[str] = set()
    for row in rows:
        rel = str(row.get("path", "")).replace("\\", "/")
        require(rel and rel not in seen and not rel.startswith("/") and ".." not in Path(rel).parts,
                f"invalid or duplicate source-closure path: {rel}")
        seen.add(rel)
        path = source_root / rel
        raw = path.read_bytes()
        require(len(raw) == int(row.get("size_bytes", -1)), f"source closure size mismatch: {rel}")
        require(sha256(raw) == row.get("sha256"), f"source closure SHA-256 mismatch: {rel}")
        git_blob = hashlib.sha1(b"blob " + str(len(raw)).encode("ascii") + b"\0" + raw).hexdigest()
        require(git_blob == row.get("git_blob_sha1"), f"source closure Git blob mismatch: {rel}")
    return {"file_count": len(rows), "all_source_hashes_and_git_blobs_verified": True}


def verify_checksum_manifest(package_root: Path, checksums_path: Path) -> dict[str, Any]:
    seen: set[str] = set()
    count = 0
    for line_no, line in enumerate(checksums_path.read_text(encoding="ascii").splitlines(), 1):
        if not line.strip():
            continue
        parts = line.split("  ", 1)
        require(len(parts) == 2, f"SHA256SUMS line {line_no} has invalid syntax")
        digest, relative = parts
        relative = relative.replace("\\", "/")
        require(len(digest) == 64 and all(c in "0123456789abcdef" for c in digest), f"SHA256SUMS line {line_no} has invalid SHA-256")
        require(relative not in seen and relative and not relative.startswith("/") and ".." not in Path(relative).parts,
                f"SHA256SUMS line {line_no} has duplicate/traversal path")
        seen.add(relative)
        path = (package_root / relative).resolve()
        require(path.is_file() and package_root.resolve() in path.parents, f"SHA256SUMS member missing or escapes root: {relative}")
        require(sha256_file(path) == digest, f"SHA256SUMS digest mismatch: {relative}")
        count += 1
    require(count > 0, "SHA256SUMS is empty")
    actual = {p.relative_to(package_root).as_posix() for p in package_root.rglob("*") if p.is_file() and p != checksums_path}
    require(actual == seen, f"SHA256SUMS closure differs: unlisted={sorted(actual-seen)[:10]}, missing={sorted(seen-actual)[:10]}")
    return {"entries": count, "all_package_files_verified": True}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--runtime-evidence", type=Path, required=True)
    parser.add_argument("--source-root", type=Path, required=True)
    parser.add_argument("--runtime-source-root", type=Path)
    parser.add_argument("--callers-root", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--c54-verifier", type=Path, required=True)
    parser.add_argument("--c53-verifier", type=Path, required=True)
    parser.add_argument("--expected-head", required=True)
    parser.add_argument("--mutation-root", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--package-root", type=Path)
    parser.add_argument("--checksums", type=Path)
    parser.add_argument("--source-manifest", type=Path)
    args = parser.parse_args()
    try:
        require(len(args.expected_head) == 40 and all(c in "0123456789abcdef" for c in args.expected_head.lower()),
                "--expected-head must be a 40-character Git SHA")
        c54 = load_module(args.c54_verifier, "c5_4_verifier_for_c5_5")
        # Baseline DLL and all seven live C5.4 caller/runtime records.
        dll_report = c54.verify_probe_dll(args.dll)
        runtime_source_root = args.runtime_source_root or args.source_root
        runtime_report = c54.verify_runtime(args.runtime_evidence, args.dll, runtime_source_root)
        runtime_evidence = json.loads(args.runtime_evidence.read_text(encoding="utf-8"))
        require(runtime_evidence.get("candidate_sha", "").lower() == args.expected_head.lower(),
                "C5.4 runtime evidence candidate SHA differs from C5.5 exact head")
        require(dll_report.get("dll_bytes") == 5120 and dll_report.get("export_count") == 7,
                "C5.4 baseline DLL is not the accepted 5,120-byte/seven-export image")

        c53_reports = verify_caller_baselines(
            args.c53_verifier, args.callers_root, args.manifest, args.expected_head, args.mutation_root
        )

        # Eight DLL adversaries: export identity/cardinality/mapping, import closure and unwind.
        dll_mutation_rows = []
        dll_mutant_root = args.mutation_root / "Mutants" / "DLL"
        for name, image, expected_error, detail in make_dll_mutants(args.dll.read_bytes(), c54):
            dll_mutation_rows.append(verify_expected_dll_rejection(
                c54, name, image, expected_error, dll_mutant_root / (name + ".dll"), detail
            ))

        # Two caller PEs: the sidecar hashes are rebound, so only semantic machine-code checks reject.
        caller_mutations = [
            make_caller_return_mutant(
                args.callers_root / "positive_read_u8_span.exe",
                args.callers_root / "positive_read_u8_span.exe.c5-borrow-calls.json",
                "return_count_over_capacity", args.callers_root, args.c53_verifier,
                args.manifest, args.expected_head, args.mutation_root,
                "missing CMP EAX,maximum-capacity",
            ),
            make_caller_return_mutant(
                args.callers_root / "positive_transform_i32_span.exe",
                args.callers_root / "positive_transform_i32_span.exe.c5-borrow-calls.json",
                "i32_non_four_byte_return", args.callers_root, args.c53_verifier,
                args.manifest, args.expected_head, args.mutation_root,
                "missing TEST EAX,element-width-mask",
            ),
        ]

        package_integrity = None
        source_integrity = None
        if args.package_root or args.checksums or args.source_manifest:
            require(args.package_root is not None and args.checksums is not None and args.source_manifest is not None,
                    "--package-root, --checksums and --source-manifest must be supplied together")
            package_integrity = verify_checksum_manifest(args.package_root, args.checksums)
            source_integrity = verify_source_manifest(args.source_root, args.source_manifest, args.expected_head)

        report = {
            "schema": "sharnou.a4-c5-5.adversarial-borrow-boundary.v1",
            "disposition": "PASS_A4C5_5_ADVERSARIAL_AND_AGGREGATE_REPLAY",
            "candidate_sha": args.expected_head.lower(),
            "baseline": {
                "dll_sha256": dll_report["dll_sha256"],
                "dll_bytes": dll_report["dll_bytes"],
                "export_count": dll_report["export_count"],
                "runtime": runtime_report,
                "independent_c53_caller_count": len(c53_reports),
                "callers": c53_reports,
            },
            "dll_adversarial_mutations": dll_mutation_rows,
            "caller_adversarial_mutations": caller_mutations,
            "package_integrity": package_integrity,
            "source_integrity": source_integrity,
            "mutation_count": len(dll_mutation_rows) + len(caller_mutations),
            "all_mutations_rejected_for_expected_semantic_reason": True,
        }
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print("C5.5 adversarial borrow boundary: PASS")
        print(f"Exact candidate: {args.expected_head}")
        print(f"C5.3 callers independently replayed: {len(c53_reports)}")
        print(f"DLL mutations rejected: {len(dll_mutation_rows)}")
        print(f"Caller ABI/return mutations rejected: {len(caller_mutations)}")
        print(f"Evidence: {args.report}")
        return 0
    except (OSError, KeyError, TypeError, ValueError, struct.error, BoundaryError) as exc:
        print(f"C5.5 adversarial borrow boundary: FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
