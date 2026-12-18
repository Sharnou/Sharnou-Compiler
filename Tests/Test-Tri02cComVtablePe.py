#!/usr/bin/env python3
"""Adversarial qualification harness for Verify-Tri02cComVtablePe.py.

All mutations are performed on raw PE bytes or a detached sidecar object.
The verifier must reject each one while accepting the unmodified C.2 image.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import struct
import sys
from pathlib import Path
from typing import Callable

ROOT = Path(__file__).resolve().parents[1]
import importlib.util

TOOL_PATH = ROOT / "Tools" / "Verify-Tri02cComVtablePe.py"
SPEC = importlib.util.spec_from_file_location("sharnou_tri02c_pe_verifier", TOOL_PATH)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError("Could not load independent C.3 verifier module")
VERIFIER = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = VERIFIER
SPEC.loader.exec_module(VERIFIER)
PEImage = VERIFIER.PEImage
VerificationError = VERIFIER.VerificationError
verify_artifacts = VERIFIER.verify_artifacts


def fixture_hash(test_script: Path) -> str:
    raw = test_script.read_bytes()
    match = re.search(rb"\$positiveSource=@'\r?\n(.*?)\r?\n'@", raw, re.S)
    if not match:
        raise RuntimeError("Could not extract raw positive .sharnou fixture from C.2 test")
    return hashlib.sha256(match.group(1)).hexdigest()


def fail_closed(label: str, pe_bytes: bytes, sidecar: dict,
                manifest_bytes: bytes, schema_bytes: bytes, abi_bytes: bytes,
                expected_commit: str, source_hash: str,
                c4_sidecar: dict | None = None) -> None:
    try:
        # Rebind only the outer image/.text integrity claims for PE-byte mutations.
        # The semantic byte ranges and sidecar callsite claims remain unchanged,
        # so every mutation must still be rejected by raw structural/instruction
        # verification rather than by a stale top-level image digest.
        try:
            mutated_pe = PEImage(pe_bytes)
            sidecar["output_image_sha256"] = hashlib.sha256(pe_bytes).hexdigest()
            text_section = mutated_pe.sections[".text"]
            raw_text = mutated_pe.section_bytes(".text", int(sidecar["text_size_bytes"]))
            sidecar["text_sha256"] = hashlib.sha256(raw_text).hexdigest()
            if c4_sidecar is not None:
                c4_sidecar["output_image_sha256"] = hashlib.sha256(pe_bytes).hexdigest()
        except VerificationError:
            pass
        verify_artifacts(
            pe_bytes,
            json.dumps(sidecar, separators=(",", ":"), ensure_ascii=False).encode("utf-8"),
            manifest_bytes,
            expected_commit,
            source_hash,
            schema_bytes,
            abi_bytes,
            json.dumps(c4_sidecar, separators=(",", ":"), ensure_ascii=False).encode("utf-8") if c4_sidecar is not None else None,
        )
    except VerificationError:
        return
    raise AssertionError("Verifier accepted adversarial mutation: " + label)


def patch(pe_bytes: bytes, offset: int, replacement: bytes) -> bytes:
    if offset < 0 or offset + len(replacement) > len(pe_bytes):
        raise AssertionError("mutation offset is outside PE")
    return pe_bytes[:offset] + replacement + pe_bytes[offset + len(replacement):]


def pe_offsets(pe_bytes: bytes) -> tuple[PEImage, int, int]:
    pe = PEImage(pe_bytes)
    text = pe.sections[".text"]
    return pe, text.raw_pointer, pe.sections[".rdata"].raw_pointer


def call_row(sidecar: dict, predicate: Callable[[dict], bool]) -> dict:
    for row in sidecar["calls"]:
        if predicate(row):
            return row
    raise AssertionError("No suitable callsite for adversarial mutation")


def run_mutations(pe_bytes: bytes, sidecar: dict, manifest_bytes: bytes,
                  schema_bytes: bytes, abi_bytes: bytes,
                  expected_commit: str, source_hash: str,
                  c4_sidecar: dict | None = None) -> list[str]:
    pe, text_raw, rdata_raw = pe_offsets(pe_bytes)
    passed: list[str] = []

    # PE-only instruction mutations. Hash binding is deliberately left stale:
    # the PE must be rejected rather than trusted over the sidecar.
    row = call_row(sidecar, lambda x: x["exact_call_bytes_hex"].startswith("41ff52"))
    call_off = text_raw + int(row["call_instruction_offset"])
    passed_row = ("slot-displacement", patch(pe_bytes, call_off + 3,
                                             bytes((pe_bytes[call_off + 3] ^ 0x08,))))
    row_vt = call_row(sidecar, lambda x: True)
    vt_off = text_raw + int(row_vt["vtable_load_offset"])
    cases = [
        ("slot-displacement", passed_row[1]),
        ("receiver-vtable-base-register", patch(pe_bytes, vt_off + 2, b"\x19")),
        ("indirect-call-opcode", patch(pe_bytes, call_off + 1, b"\xFE")),
    ]

    # Mutate every integer argument register using a six-argument call:
    # this=RCX and explicit parameters occupy RDX, R8, R9.
    spill_row = call_row(sidecar, lambda x: x["argument_count"] == 6)
    text_raw_bytes = pe_bytes[text_raw:text_raw + pe.sections[".text"].raw_size]
    spill_start = int(spill_row["frame_allocation_offset"]) + 7
    spill_end = int(spill_row["vtable_load_offset"])
    register_encodings = {
        0: (bytes((0x48,0x89,0xC1)), 2),
        1: (bytes((0x48,0x89,0xC2)), 2),
        2: (bytes((0x49,0x89,0xC0)), 2),
        3: (bytes((0x49,0x89,0xC1)), 2),
    }
    for ordinal, (opcode, mutate_at) in register_encodings.items():
        position = text_raw_bytes.find(opcode, spill_start, spill_end)
        if position < 0:
            raise AssertionError(f"Could not locate Win64 argument-register move for ordinal {ordinal}")
        replacement = bytes((opcode[mutate_at] ^ 0x01,))
        cases.append((f"argument-register-ordinal-{ordinal}",
                       patch(pe_bytes, text_raw + position + mutate_at, replacement)))

    # Mutate both caller stack argument slots independently.
    for stack_offset in (0x20, 0x28):
        opcode = bytes((0x48,0x89,0x44,0x24,stack_offset))
        position = text_raw_bytes.find(opcode, spill_start, spill_end)
        if position < 0:
            raise AssertionError(f"Could not locate [RSP+0x{stack_offset:02X}] stack argument store")
        cases.append((f"stack-argument-offset-0x{stack_offset:02X}",
                       patch(pe_bytes, text_raw + position + 4, bytes((stack_offset + 8,)))))

    # Outgoing stack frame and signed HRESULT return instruction.
    frame_at = text_raw + int(spill_row["frame_allocation_offset"])
    cases.append(("outgoing-frame-size", patch(pe_bytes, frame_at + 3,
                                               struct.pack("<I", int(spill_row["outgoing_frame_size"]) + 16))))
    signed_row = call_row(sidecar, lambda x: x["return_width_bits"] == 32 and x["return_signed"] is True)
    normalizer = text_raw + int(signed_row["return_normalization_end_offset"]) - 3
    cases.append(("HRESULT-sign-extension", patch(pe_bytes, normalizer, b"\x48\x63\xC1")))

    # Output-cell address/value confusion: replace LEA RAX,[RBP+disp32] with MOV.
    out_row = call_row(sidecar, lambda x: any(s.get("shape") == "typed_com_out_cell"
                                              for s in x["staging"]))
    out_stage = next(s for s in out_row["staging"] if s.get("shape") == "typed_com_out_cell")
    lea = b"\x48\x8D\x85" + struct.pack("<i", int(out_stage["temporary_frame_displacement"]))
    marshal_start = int(out_row["frame_allocation_offset"]) + 7
    marshal_end = int(out_row["vtable_load_offset"])
    lea_pos = text_raw_bytes.find(lea, marshal_start, marshal_end)
    if lea_pos < 0:
        raise AssertionError("Could not locate ComOut address LEA")
    cases.append(("ComOut-address-versus-value", patch(pe_bytes, text_raw + lea_pos + 1, b"\x8B")))

    # IID data and unwind metadata are mutated independently of their claims.
    iid = sidecar["registered_iids"][0]
    iid_pos = rdata_raw + int(iid["data_offset"])
    cases.append(("registered-IID-bytes", patch(pe_bytes, iid_pos, bytes((pe_bytes[iid_pos] ^ 0x01,)))))

    pdata = pe.sections[".pdata"]
    pdata_rva_offset = pdata.raw_pointer + 8
    cases.append(("pdata-unwind-pointer", patch(pe_bytes, pdata_rva_offset, b"\xFF\xFF\xFF\xFF")))

    xdata = pe.sections[".xdata"]
    xdata_op_offset = xdata.raw_pointer + 5  # first UNWIND_CODE's UnwindOp/OpInfo byte
    cases.append(("xdata-unwind-operation", patch(pe_bytes, xdata_op_offset, b"\x0F")))

    cases.append(("truncated-PE", pe_bytes[:-1]))

    for label, mutated in cases:
        fail_closed(label, mutated, copy.deepcopy(sidecar), manifest_bytes, schema_bytes,
                    abi_bytes, expected_commit, source_hash, copy.deepcopy(c4_sidecar))
        passed.append(label)

    # Sidecar-only mutations: preserve original PE bytes and alter metadata claims.
    sidecar_cases = []
    altered = copy.deepcopy(sidecar)
    altered["calls"][0]["vtable_slot"] += 1
    sidecar_cases.append(("sidecar-slot-metadata", altered))

    altered = copy.deepcopy(sidecar)
    target = call_row(altered, lambda x: len(x["placements"]) > 1)
    target["placements"][1]["register"] = "R9"
    sidecar_cases.append(("sidecar-register-placement", altered))

    altered = copy.deepcopy(sidecar)
    target = call_row(altered, lambda x: True)
    target["call_site_alignment"] = 8
    sidecar_cases.append(("sidecar-alignment", altered))

    altered = copy.deepcopy(sidecar)
    target = call_row(altered, lambda x: bool(x.get("out_cell_copybacks")))
    target["out_cell_copybacks"][0]["local_cell_displacement"] += 8
    sidecar_cases.append(("sidecar-ComOut-cell-identity", altered))

    altered = copy.deepcopy(sidecar)
    target = call_row(altered, lambda x: True)
    target["sequence_start_offset"] = int(target["function_code_start_offset"]) - 1
    sidecar_cases.append(("sidecar-function-bound", altered))

    altered = copy.deepcopy(sidecar)
    altered["registered_iids"][0]["data_offset"] += 1
    sidecar_cases.append(("sidecar-IID-alignment", altered))

    altered = copy.deepcopy(sidecar)
    altered["source_commit"] = "0" * 40
    sidecar_cases.append(("sidecar-source-identity", altered))

    for label, altered in sidecar_cases:
        fail_closed(label, pe_bytes, altered, manifest_bytes, schema_bytes,
                    abi_bytes, expected_commit, source_hash)
        passed.append(label)
    return passed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pe", required=True)
    parser.add_argument("--sidecar", required=True)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--schema", required=True)
    parser.add_argument("--abi-module", required=True)
    parser.add_argument("--source-test", required=True,
                        help="C.2 test script containing the exact positive source fixture")
    parser.add_argument("--expected-commit", required=True)
    parser.add_argument("--report", required=True)
    parser.add_argument("--c4-sidecar", help="C.4 runtime-probe sidecar for appended frameless target leaves")
    args = parser.parse_args()

    pe_bytes = Path(args.pe).read_bytes()
    sidecar_bytes = Path(args.sidecar).read_bytes()
    manifest_bytes = Path(args.manifest).read_bytes()
    schema_bytes = Path(args.schema).read_bytes()
    abi_bytes = Path(args.abi_module).read_bytes()
    source_hash = fixture_hash(Path(args.source_test))
    c4_sidecar_bytes = Path(args.c4_sidecar).read_bytes() if args.c4_sidecar else None
    c4_sidecar = json.loads(c4_sidecar_bytes) if c4_sidecar_bytes is not None else None
    verified = verify_artifacts(pe_bytes, sidecar_bytes, manifest_bytes,
                                 args.expected_commit, source_hash,
                                 schema_bytes, abi_bytes, c4_sidecar_bytes)
    mutations = run_mutations(pe_bytes, json.loads(sidecar_bytes), manifest_bytes,
                              schema_bytes, abi_bytes, args.expected_commit, source_hash, c4_sidecar)
    report = dict(verified)
    report.update({
        "adversarial_mutation_count": len(mutations),
        "adversarial_mutations_rejected": len(mutations),
        "adversarial_mutations": mutations,
        "pe_only_mutations_rejected": 16,
        "sidecar_only_mutations_rejected": 7,
        "mutation_test_result": "PASS",
    })
    rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
    Path(args.report).parent.mkdir(parents=True, exist_ok=True)
    Path(args.report).write_text(rendered, encoding="utf-8")
    sys.stdout.write(rendered)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, VerificationError, KeyError, TypeError, ValueError, struct.error,
            AssertionError) as exc:
        sys.stderr.write("C3_TEST_REJECT: " + str(exc) + "\n")
        raise SystemExit(1)
