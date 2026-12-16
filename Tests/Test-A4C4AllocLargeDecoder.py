#!/usr/bin/env python3
"""Cross-check both independent Stage0 AMD64 UNWIND_INFO readers.

Uses only Python's standard library and synthetic raw UNWIND_INFO records.
The corpus deliberately places non-zero values in payload-word high nibbles.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
import struct
import sys
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parents[1]


def load_module(name: str, relative_path: str):
    path = ROOT / relative_path
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load decoder module: " + str(path))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def make_unwind_info(op_info: int, allocation: Optional[int] = None,
                     *, truncated: bool = False) -> bytes:
    # UNWIND_CODE word: CodeOffset in bits 0..7, UnwindOp in bits 8..11,
    # OpInfo in bits 12..15. Following operand words remain opaque USHORTs.
    operation_word = 7 | (((op_info << 4) | 1) << 8)
    words = [operation_word]
    if op_info == 0 and not truncated:
        assert allocation is not None and allocation % 8 == 0
        words.append(allocation // 8)
    elif op_info == 1:
        assert allocation is not None
        words.extend((allocation & 0xFFFF, (allocation >> 16) & 0xFFFF))
    elif op_info not in (0, 1):
        words.append(0)
    count = len(words)
    record = bytearray((1, 7, count, 0))
    for word in words:
        record.extend(struct.pack("<H", word))
    if count & 1:
        record.extend(b"\\0\\0")
    return bytes(record)


POSITIVE = [
    ("opinfo0_minimum_0x88", 0, 0x88),
    ("opinfo0_high_bits_0x78000", 0, 0x78000),
    ("opinfo0_maximum_0x7fff8", 0, 0x7FFF8),
    ("opinfo1_minimum_0x80000", 1, 0x80000),
    ("opinfo1_high_bits_0xf1000", 1, 0xF1000),
    ("opinfo1_0xffff8", 1, 0xFFFF8),
    ("opinfo1_0x100000", 1, 0x100000),
]

NEGATIVE = [
    ("opinfo0_below_large_minimum_0x80", 0, 0x80, False),
    ("opinfo1_noncanonical_0x7fff0", 1, 0x7FFF0, False),
    ("opinfo1_noncanonical_opinfo0_max_0x7fff8", 1, 0x7FFF8, False),
    ("opinfo1_unaligned_0x80001", 1, 0x80001, False),
    ("opinfo1_unaligned_uint32_max_0xfffffff9", 1, 0xFFFFFFF9, False),
    ("invalid_opinfo_2", 2, 0x100000, False),
    ("truncated_opinfo0_operand", 0, None, True),
]


def decode(module, decoder_name: str, raw: bytes):
    if decoder_name == "R2.1":
        return module.decode_unwind(raw, 0, 0x1000, None, len(raw))
    return module.decode_unwind(raw, 0, 0x1000, len(raw))


def run_one(module, decoder_name: str) -> dict:
    cases = []
    for name, op_info, allocation in POSITIVE:
        raw = make_unwind_info(op_info, allocation)
        decoded = decode(module, decoder_name, raw)
        alloc_ops = [op for op in decoded["operations"]
                     if op["opcode"] == "UWOP_ALLOC_LARGE"]
        if len(alloc_ops) != 1 or alloc_ops[0]["stack_bytes"] != allocation:
            raise AssertionError(
                f"{decoder_name} {name}: expected {allocation:#x}, got {alloc_ops}"
            )
        cases.append({
            "case": name, "expected_stack_bytes": allocation,
            "decoded_stack_bytes": alloc_ops[0]["stack_bytes"], "accepted": True,
        })

    for name, op_info, allocation, truncated in NEGATIVE:
        raw = make_unwind_info(op_info, allocation, truncated=truncated)
        expected_exception = (module.DecodeError if decoder_name == "R2.1"
                              else module.VerifyError)
        try:
            decode(module, decoder_name, raw)
        except expected_exception as error:
            cases.append({"case": name, "rejected": True, "diagnostic": str(error)})
        else:
            raise AssertionError(f"{decoder_name} unexpectedly accepted {name}")

    return {
        "decoder": decoder_name,
        "positive_passed": len(POSITIVE),
        "negative_rejected": len(NEGATIVE),
        "cases": cases,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    decoders = [
        ("R2.1", load_module("sharnou_r2_1_decoder", "Tools/Verify-A4C4RawPeUnwind.py")),
        ("R2.2", load_module("sharnou_r2_2_decoder", "Tools/Verify-A4C4RawPrologueUnwind.py")),
    ]
    reports = [run_one(module, name) for name, module in decoders]
    result = {
        "schema": "sharnou.alloc-large-decoder-regression.v1",
        "positive_case_count": len(POSITIVE),
        "negative_case_count": len(NEGATIVE),
        "total_decoder_case_count": sum(len(item["cases"]) for item in reports),
        "decoders": reports,
    }
    output = Path(args.out)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, sort_keys=True, indent=2) + "\\n",
                      encoding="utf-8")
    print(
        "UWOP_ALLOC_LARGE regression: PASS; "
        f"decoders={len(reports)}; positive_per_decoder={len(POSITIVE)}; "
        f"negative_per_decoder={len(NEGATIVE)}; "
        f"total={result['total_decoder_case_count']}"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, OSError, ValueError, KeyError, TypeError) as error:
        print("UWOP_ALLOC_LARGE regression FAIL: " + str(error), file=sys.stderr)
        raise SystemExit(2)
