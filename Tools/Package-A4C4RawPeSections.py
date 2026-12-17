#!/usr/bin/env python3
"""Extract and hash raw AMD64 PE32+ .text/.pdata/.xdata bytes.

This is a byte-packaging verifier only. Semantic unwind validation is performed
by Verify-A4C4RawPeUnwind.py and Verify-A4C4RawPrologueUnwind.py.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import struct
import sys
from pathlib import Path


class PEError(ValueError):
    pass


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def checked(data: bytes, offset: int, size: int, label: str) -> None:
    if offset < 0 or size < 0 or offset > len(data) or size > len(data) - offset:
        raise PEError(f"{label} exceeds file bounds: offset=0x{offset:X}, size=0x{size:X}")


def u16(data: bytes, offset: int, label: str) -> int:
    checked(data, offset, 2, label)
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int, label: str) -> int:
    checked(data, offset, 4, label)
    return struct.unpack_from("<I", data, offset)[0]


def parse_pe(data: bytes) -> dict:
    if len(data) < 0x40 or data[:2] != b"MZ":
        raise PEError("missing DOS MZ header")
    pe = u32(data, 0x3C, "e_lfanew")
    checked(data, pe, 24, "PE and COFF headers")
    if data[pe:pe + 4] != b"PE\0\0":
        raise PEError("invalid PE signature")
    coff = pe + 4
    machine = u16(data, coff, "Machine")
    count = u16(data, coff + 2, "NumberOfSections")
    optional_size = u16(data, coff + 16, "SizeOfOptionalHeader")
    if machine != 0x8664:
        raise PEError(f"expected AMD64 0x8664, got 0x{machine:04X}")
    if not 1 <= count <= 96:
        raise PEError(f"invalid section count {count}")
    optional = coff + 20
    checked(data, optional, optional_size, "optional header")
    if optional_size < 112 or u16(data, optional, "OptionalHeader.Magic") != 0x20B:
        raise PEError("expected PE32+ optional header")
    directories = u32(data, optional + 108, "NumberOfRvaAndSizes")
    exception_rva = exception_size = 0
    if directories > 3:
        directory = optional + 112 + 3 * 8
        checked(data, directory, 8, "Exception DataDirectory")
        exception_rva = u32(data, directory, "Exception RVA")
        exception_size = u32(data, directory + 4, "Exception size")
    if (exception_rva == 0) != (exception_size == 0):
        raise PEError("exception directory RVA/size pair is incomplete")
    if exception_size and exception_size % 12:
        raise PEError("exception directory size is not a multiple of 12")

    table = optional + optional_size
    checked(data, table, count * 40, "section table")
    sections = {}
    for index in range(count):
        h = table + index * 40
        try:
            name = data[h:h + 8].split(b"\0", 1)[0].decode("ascii")
        except UnicodeDecodeError as exc:
            raise PEError(f"section {index} has a non-ASCII name") from exc
        if name in sections:
            raise PEError(f"duplicate section name {name}")
        virtual_size = u32(data, h + 8, f"{name}.VirtualSize")
        virtual_address = u32(data, h + 12, f"{name}.VirtualAddress")
        raw_size = u32(data, h + 16, f"{name}.SizeOfRawData")
        raw_pointer = u32(data, h + 20, f"{name}.PointerToRawData")
        checked(data, raw_pointer, raw_size, f"{name} raw data")
        sections[name] = {
            "virtual_address": virtual_address,
            "virtual_size": virtual_size,
            "raw_pointer": raw_pointer,
            "raw_size": raw_size,
        }

    exception_offset = None
    if exception_size:
        pdata = sections.get(".pdata")
        if pdata is None:
            raise PEError("exception directory exists without .pdata")
        start_rva = int(pdata["virtual_address"])
        end_rva = start_rva + int(pdata["raw_size"])
        if exception_rva < start_rva or exception_rva + exception_size > end_rva:
            raise PEError("exception directory is not backed by raw .pdata")
        exception_offset = int(pdata["raw_pointer"]) + exception_rva - start_rva
        checked(data, exception_offset, exception_size, "exception directory bytes")

    return {
        "machine": machine,
        "sections": sections,
        "exception_directory": {
            "rva": exception_rva,
            "size": exception_size,
            "raw_file_offset": exception_offset,
            "record_count": exception_size // 12 if exception_size else 0,
        },
    }


def extract(image: Path, root: Path, out: Path) -> dict:
    raw = image.read_bytes()
    parsed = parse_pe(raw)
    rel = image.relative_to(root).as_posix()
    dump = out / "Sections" / (rel + ".sections")
    dump.mkdir(parents=True, exist_ok=True)
    section_rows = {}
    for source_name, key in ((".text", "text"), (".pdata", "pdata"), (".xdata", "xdata")):
        section = parsed["sections"].get(source_name)
        if section is None:
            section_rows[key] = {"present": False}
            continue
        start, size = int(section["raw_pointer"]), int(section["raw_size"])
        payload = raw[start:start + size]
        target = dump / f"{key}.bin"
        target.write_bytes(payload)
        replay = target.read_bytes()
        if replay != payload or digest(replay) != digest(payload):
            raise PEError(f"section byte replay failed for {rel}:{source_name}")
        section_rows[key] = {
            **section,
            "present": True,
            "sha256": digest(payload),
            "package_path": target.relative_to(out).as_posix(),
        }

    exception = parsed["exception_directory"]
    if exception["size"]:
        start, size = int(exception["raw_file_offset"]), int(exception["size"])
        payload = raw[start:start + size]
        target = dump / "exception-directory.bin"
        target.write_bytes(payload)
        if target.read_bytes() != payload:
            raise PEError(f"exception directory byte replay failed for {rel}")
        exception["sha256"] = digest(payload)
        exception["package_path"] = target.relative_to(out).as_posix()
    else:
        exception["sha256"] = None
        exception["package_path"] = None

    return {
        "image": rel,
        "image_size_bytes": len(raw),
        "image_sha256": digest(raw),
        "machine": "AMD64",
        "pe32_plus": True,
        "exception_directory": exception,
        "sections": section_rows,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--candidate-sha", required=True)
    args = parser.parse_args()
    candidate = args.candidate_sha.lower()
    if not re.fullmatch(r"[0-9a-f]{40}", candidate):
        parser.error("--candidate-sha must be a full 40-character SHA")
    root, out = args.root.resolve(), args.out.resolve()
    if not root.is_dir():
        parser.error(f"root directory does not exist: {root}")
    out.mkdir(parents=True, exist_ok=True)
    images = sorted(
        p for p in root.rglob("*")
        if p.is_file() and p.suffix.lower() in {".exe", ".dll"} and out not in p.resolve().parents
    )
    if not images:
        print("ERROR: no PE images found", file=sys.stderr)
        return 2
    rows, failures = [], []
    for image in images:
        try:
            rows.append(extract(image, root, out))
        except (OSError, PEError) as exc:
            failures.append({"image": image.relative_to(root).as_posix(), "error": str(exc)})
    report = {
        "schema": "sharnou.a4c4.raw-pe-section-bytes.v1",
        "candidate_sha": candidate,
        "image_count": len(rows),
        "failed_image_count": len(failures),
        "images": rows,
        "failures": failures,
        "authority": "RAW_PE_FILE_BYTES",
    }
    manifest = out / "pe-sections-manifest.json"
    encoded = (json.dumps(report, indent=2, sort_keys=True) + "\n").encode("utf-8")
    manifest.write_bytes(encoded)
    if manifest.read_bytes() != encoded:
        print("ERROR: manifest byte replay failed", file=sys.stderr)
        return 2
    if failures:
        for failure in failures:
            print(f"ERROR {failure['image']}: {failure['error']}", file=sys.stderr)
        return 1
    print(
        f"A4-C4 raw PE section packaging: PASS; candidate={candidate}; "
        f"images={len(rows)}; section bytes extracted/re-read and hashed."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
