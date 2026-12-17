#!/usr/bin/env python3
"""Assert R2.1 adversarial PE/unwind coverage for every .pdata function."""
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

EXPECTED_DIAGNOSTICS = {
    "wrong_machine": "PE machine is not AMD64",
    "truncated_exception_directory": "exception directory size is not a multiple of RUNTIME_FUNCTION size",
    "wrong_function_end_rva": "RUNTIME_FUNCTION code range is outside .text",
    "aligned_unmapped_unwind_rva": "RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes",
    "wrong_section_unwind_rva": "UNWIND_INFO is not in .xdata",
    "unwind_flag_ehandler": "UNW_FLAG_EHANDLER is not admitted",
    "unwind_flag_uhandler": "UNW_FLAG_UHANDLER is not admitted",
    "unwind_flag_chaininfo": "UNW_FLAG_CHAININFO is not admitted",
    "unsupported_unwind_version": "unsupported UNWIND_INFO version",
    "zero_prologue_size": "zero prologue size",
    "invalid_frame_register": "invalid UNWIND_INFO frame register",
    "nonzero_frame_offset_without_set_fpreg": "UNWIND_INFO frame register and UWOP_SET_FPREG operation disagree",
    "unsupported_unwind_opcode": "unsupported UWOP opcode",
    "overlapping_section_raw_ranges": "overlapping section raw file ranges",
    "exception_directory_outside_virtual_section": "RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes",
    "overlapping_pdata_ranges": "RUNTIME_FUNCTION ranges overlap or are unsorted",
    "out_of_order_pdata_records": "RUNTIME_FUNCTION ranges overlap or are unsorted",
}

FUNCTION_CASES = set(EXPECTED_DIAGNOSTICS) - {
    "overlapping_pdata_ranges",
    "out_of_order_pdata_records",
}


def alloc_large_mutations(function: dict) -> dict[str, str]:
    """Derive expected operand-truncation names from decoded raw UNWIND_CODEs."""
    result = {}
    for operation in function.get("unwind", {}).get("operations", []):
        if operation.get("opcode") != "UWOP_ALLOC_LARGE":
            continue
        op_info = int(operation.get("op_info", -1))
        slot_index = int(operation.get("primary_slot_index", -1))
        if op_info == 0:
            diagnostic = "UWOP_ALLOC_LARGE missing 16-bit operand slot"
        elif op_info == 1:
            diagnostic = "UWOP_ALLOC_LARGE missing 32-bit operand slots"
        else:
            raise ValueError("positive PE contains unsupported UWOP_ALLOC_LARGE OpInfo")
        name = f"truncated_alloc_large_opinfo_{op_info}_operand_slot_{slot_index}"
        if name in result:
            raise ValueError(f"duplicate UWOP_ALLOC_LARGE slot in positive report: {name}")
        result[name] = diagnostic
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", required=True)
    parser.add_argument("--expected-source-sha", required=True)
    parser.add_argument("--expected-images", type=int, default=10)
    parser.add_argument("--expected-functions", type=int, default=18)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    report = json.loads(Path(args.report).read_text(encoding="utf-8"))
    if report.get("schema") != "sharnou.r2-1-independent-pe-unwind-evidence.v2":
        raise ValueError("unexpected R2.1 raw-PE report schema")
    if report.get("expected_source_sha", "").lower() != args.expected_source_sha.lower():
        raise ValueError("R2.1 report candidate SHA mismatch")

    images = report.get("images", [])
    by_name = {item.get("image"): item for item in images}
    if len(images) != args.expected_images or set(by_name) != EXPECTED_IMAGES:
        raise ValueError("expected exactly the three guard images and seven R1.3 boundary images")

    expected_by_function = {}
    runtime_function_count = 0
    for image_name, image_report in by_name.items():
        functions = image_report.get("runtime_functions", [])
        record_count = int(image_report.get("exception_directory", {}).get("record_count", -1))
        if len(functions) != record_count:
            raise ValueError(f".pdata record count differs from decoded functions: {image_name}")
        if [int(function.get("index", -1)) for function in functions] != list(range(record_count)):
            raise ValueError(f"runtime-function indices are not complete/ordered: {image_name}")
        runtime_function_count += len(functions)
        for function_index, function in enumerate(functions):
            key = (image_name, function_index)
            required = set(FUNCTION_CASES)
            required_diagnostics = {
                name: EXPECTED_DIAGNOSTICS[name] for name in FUNCTION_CASES
            }
            alloc_cases = alloc_large_mutations(function)
            required.update(alloc_cases)
            required_diagnostics.update(alloc_cases)
            if not alloc_cases:
                raise ValueError(f"function has no tested UWOP_ALLOC_LARGE operand: {image_name} #{function_index}")
            expected_by_function[key] = {
                "begin_rva": int(function.get("begin_rva", -1)),
                "required": required,
                "diagnostics": required_diagnostics,
            }

        if record_count >= 2:
            key = (image_name, 1)
            expected_by_function[key]["required"].update({
                "overlapping_pdata_ranges", "out_of_order_pdata_records"
            })
            expected_by_function[key]["diagnostics"].update({
                name: EXPECTED_DIAGNOSTICS[name]
                for name in ("overlapping_pdata_ranges", "out_of_order_pdata_records")
            })

    if runtime_function_count != args.expected_functions:
        raise ValueError(
            f"expected {args.expected_functions} .pdata runtime functions, got {runtime_function_count}"
        )

    grouped = defaultdict(list)
    all_mutations = report.get("mutation_rejections", [])
    for mutation in all_mutations:
        required_fields = (
            "image", "function_index", "begin_rva", "mutation_name",
            "expected_diagnostic", "actual_diagnostic",
        )
        if any(field not in mutation for field in required_fields):
            raise ValueError("R2.1 mutation record lacks structured attribution/diagnostic fields")
        if mutation.get("rejected") is not True:
            raise ValueError("an R2.1 raw PE mutation was not rejected")
        expected = str(mutation["expected_diagnostic"])
        actual = str(mutation["actual_diagnostic"])
        if expected not in actual:
            raise ValueError(
                f"expected diagnostic is not contained in actual diagnostic: "
                f"{mutation['mutation_name']}: expected={expected!r}, actual={actual!r}"
            )
        key = (mutation["image"], int(mutation["function_index"]))
        grouped[key].append(mutation)

    if set(grouped) != set(expected_by_function):
        missing = sorted(set(expected_by_function) - set(grouped))
        foreign = sorted(set(grouped) - set(expected_by_function))
        raise ValueError(f"missing or foreign R2.1 function mutation groups: missing={missing}; foreign={foreign}")

    expected_mutation_count = 0
    for key, expectation in expected_by_function.items():
        actual_rows = grouped[key]
        actual_names = [row["mutation_name"] for row in actual_rows]
        if len(actual_names) != len(set(actual_names)):
            raise ValueError(f"duplicate R2.1 mutation name for {key}")
        required = expectation["required"]
        if set(actual_names) != required:
            missing = sorted(required - set(actual_names))
            extra = sorted(set(actual_names) - required)
            raise ValueError(f"R2.1 mutation coverage mismatch for {key}: missing={missing}; extra={extra}")
        for row in actual_rows:
            if int(row["begin_rva"]) != expectation["begin_rva"]:
                raise ValueError(f"begin RVA attribution mismatch for {key}: {row['mutation_name']}")
            expected_diag = expectation["diagnostics"][row["mutation_name"]]
            if row["expected_diagnostic"] != expected_diag:
                raise ValueError(f"unexpected expected_diagnostic for {key}: {row['mutation_name']}")
            if expected_diag not in str(row["actual_diagnostic"]):
                raise ValueError(f"diagnostic assertion failed for {key}: {row['mutation_name']}")
        expected_mutation_count += len(required)

    if int(report.get("mutation_count", -1)) != expected_mutation_count:
        raise ValueError(
            f"R2.1 report mutation_count={report.get('mutation_count')} but coverage computes "
            f"{expected_mutation_count}"
        )
    if len(all_mutations) != expected_mutation_count:
        raise ValueError("R2.1 mutation list length differs from its reported/expected count")

    # Require real three-slot OpInfo=1 coverage in the two largest source-bound
    # probe fixtures, not merely a synthetic malformed byte sequence.
    for image_name in ("StackProbe_FFFF8.exe", "StackProbe_100000.exe"):
        matches = [
            row for row in grouped[(image_name, 1)]
            if row["mutation_name"].startswith("truncated_alloc_large_opinfo_1_operand_slot_")
        ]
        if len(matches) != 1:
            raise ValueError(f"{image_name} function 1 lacks the actual OpInfo=1 truncation case")

    output = {
        "schema": "sharnou.r2-1-raw-pe-coverage.v1",
        "candidate_sha": args.expected_source_sha,
        "image_count": len(images),
        "runtime_function_count": runtime_function_count,
        "mutation_count": len(all_mutations),
        "expected_mutation_count": expected_mutation_count,
        "function_groups": len(expected_by_function),
        "diagnostic_attribution": "ALL_CASES_EXPECTED_SUBSTRING_MATCHED",
        "result": "PASS",
    }
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(output, sort_keys=True, indent=2) + "\n",
                              encoding="utf-8")
    print(
        "R2.1 function-scoped raw PE mutation coverage: PASS; "
        f"images={len(images)}; runtime_functions={runtime_function_count}; "
        f"mutations={expected_mutation_count}; diagnostics=all"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        print("R2.1 raw PE coverage FAIL: " + str(error), file=sys.stderr)
        raise SystemExit(2)
