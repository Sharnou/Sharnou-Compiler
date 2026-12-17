#!/usr/bin/env python3
"""Check raw-prologue mutation coverage for every function in the R2 aggregate."""
from __future__ import annotations

import argparse
import json
import sys
from collections import defaultdict
from pathlib import Path

EXPECTED_FRAMES = {
    "StackProbe_0FF8.exe": 0x0FF8,
    "StackProbe_1000.exe": 0x1000,
    "StackProbe_1008.exe": 0x1008,
    "StackProbe_3000.exe": 0x3000,
    "StackProbe_4008.exe": 0x4008,
    "StackProbe_FFFF8.exe": 0xFFFF8,
    "StackProbe_100000.exe": 0x100000,
}
EXPECTED_IMAGES = set(EXPECTED_FRAMES) | {
    "GuardLifecyclePositive.exe",
    "GuardLeadingCorruption.exe",
    "GuardTrailingCorruption.exe",
}
PROBE_CASES = {
    "stack_probe_page_stride_mismatch",
    "stack_probe_jbe_target_mismatch",
    "stack_probe_back_edge_mismatch",
    "stack_probe_page_touch_opcode_mismatch",
}
BASE_CASES = {
    "wrong_first_nonvolatile_push",
    "raw_stack_allocation_mismatch",
    "unwind_prologue_extent_mismatch",
    "unwind_saved_register_mismatch",
    "unwind_frame_register_mismatch",
    "runtime_function_begin_mismatch",
}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", required=True)
    parser.add_argument("--expected-source-sha", required=True)
    args = parser.parse_args()

    report = json.loads(Path(args.report).read_text(encoding="utf-8"))
    if report.get("expected_source_sha", "").lower() != args.expected_source_sha.lower():
        raise ValueError("raw-prologue report candidate SHA mismatch")

    images = report.get("images", [])
    by_name = {item.get("image"): item for item in images}
    if len(images) != 10 or set(by_name) != EXPECTED_IMAGES:
        raise ValueError("expected exactly the three guard images and seven R1.3 boundary images")

    runtime_function_count = 0
    expected_mutations = 0
    expected_probe_targets = {
        name: frame for name, frame in EXPECTED_FRAMES.items() if frame >= 0x1000
    }

    cases_by_function = defaultdict(list)
    all_mutations = report.get("raw_mutation_rejections", [])
    for mutation in all_mutations:
        if mutation.get("rejected") is not True:
            raise ValueError("a raw prologue/unwind mutation was not rejected")
        key = (mutation.get("image"), int(mutation.get("function_index", -1)))
        cases_by_function[key].append(mutation.get("case"))

    expected_function_keys = {
        (image_name, index)
        for image_name, image_report in by_name.items()
        for index in range(len(image_report.get("functions", [])))
    }
    if set(cases_by_function) != expected_function_keys:
        missing = sorted(expected_function_keys - set(cases_by_function))
        extra = sorted(set(cases_by_function) - expected_function_keys)
        raise ValueError(f"missing or foreign function-scoped mutation groups; missing={missing}; extra={extra}")

    for image_name, image_report in by_name.items():
        if image_report.get("all_operations_match") is not True:
            raise ValueError(f"raw .text/.xdata operation mismatch: {image_name}")
        functions = image_report.get("functions", [])
        runtime_function_count += len(functions)
        for function_index, function in enumerate(functions):
            if function.get("prologue", {}).get("operation_match") is not True:
                raise ValueError(f"prologue/unwind mismatch: {image_name} function {function_index}")

            prologue = function["prologue"]
            unwind = function["unwind"]
            required = set(BASE_CASES)
            if any(item.get("kind") == "SET_FRAME_POINTER" for item in prologue.get("instructions", [])):
                required.add("frame_pointer_displacement_mismatch")
            if any(item.get("opcode") == "UWOP_ALLOC_LARGE" for item in unwind.get("operations", [])):
                required.add("unwind_allocation_operand_mismatch")

            probe = prologue.get("stack_probe")
            if probe is not None:
                required |= PROBE_CASES
                if int(probe.get("page_step", 0)) != 0x1000:
                    raise ValueError(f"wrong 4 KiB probe stride: {image_name} function {function_index}")
                if int(probe.get("target_allocation", 0)) != int(prologue["stack_allocation_bytes"]):
                    raise ValueError(f"probe target differs from final SUB RSP allocation: {image_name}")
            elif int(prologue["stack_allocation_bytes"]) >= 0x1000:
                raise ValueError(f"at/above-threshold function lacks a raw probe sequence: {image_name}")

            actual = cases_by_function.get((image_name, function_index), [])
            if len(actual) != len(set(actual)):
                raise ValueError(f"duplicate mutation case for {image_name} function {function_index}")
            if set(actual) != required:
                missing = sorted(required - set(actual))
                extra = sorted(set(actual) - required)
                raise ValueError(
                    f"mutation coverage mismatch for {image_name} function {function_index}; "
                    f"missing={missing}; extra={extra}"
                )
            expected_mutations += len(required)

    if runtime_function_count != 18:
        raise ValueError(f"expected 18 .pdata runtime-function records, got {runtime_function_count}")
    if report.get("raw_mutation_count") != expected_mutations or expected_mutations != 172:
        raise ValueError(
            f"expected 172 function-scoped raw mutations, report={report.get('raw_mutation_count')}, "
            f"computed={expected_mutations}"
        )

    for image_name, expected_frame in EXPECTED_FRAMES.items():
        functions = by_name[image_name]["functions"]
        matches = [
            item for item in functions
            if int(item["prologue"]["stack_allocation_bytes"]) == expected_frame
        ]
        if len(matches) != 1:
            raise ValueError(f"{image_name} does not contain exactly one function with frame {expected_frame:#x}")
        target = matches[0]["prologue"]
        if expected_frame < 0x1000:
            if target.get("stack_probe") is not None:
                raise ValueError("0x0FF8 control unexpectedly uses a page-probe loop")
        else:
            probe = target.get("stack_probe")
            if probe is None or int(probe.get("target_allocation", 0)) != expected_frame:
                raise ValueError(f"{image_name} does not prove its real stack-probe allocation")

    sidecar = report.get("sidecar_co_mutation")
    if not isinstance(sidecar, dict) or sidecar.get("raw_report_unchanged") is not True:
        raise ValueError("co-mutated sidecars changed the raw-PE-derived report")

    print(
        "R2.2 function-scoped raw prologue coverage: PASS; "
        f"images={len(images)}; runtime_functions={runtime_function_count}; "
        f"mutations={expected_mutations}; source_boundaries=7"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        print("R2.2 raw prologue coverage FAIL: " + str(error), file=sys.stderr)
        raise SystemExit(2)
