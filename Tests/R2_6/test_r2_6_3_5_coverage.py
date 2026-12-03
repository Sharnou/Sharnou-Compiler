"""Executable audit that binds every CAN invariant to real regressions.

The mapped test methods are also loaded by Tests/Test-R2.6.py. This module
checks that the reviewed matrix cannot silently drift from the executable
suite or from the authoritative R2.5 invariant reason-code column.
"""
from __future__ import annotations

import csv
import importlib
import inspect
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
COVERAGE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv"
INVARIANT_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.5-Invariant-Matrix.csv"


def _read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def _test_method(module_name: str, method_name: str):
    module = importlib.import_module(module_name)
    matches = []
    for _, candidate in inspect.getmembers(module, inspect.isclass):
        if candidate.__module__ != module.__name__:
            continue
        if not issubclass(candidate, unittest.TestCase):
            continue
        method = candidate.__dict__.get(method_name)
        if method is not None:
            matches.append(method)
    if len(matches) != 1:
        raise AssertionError(
            f"{module_name}.{method_name}: expected exactly one TestCase method; found {len(matches)}"
        )
    return matches[0]


def _split(value: str) -> list[str]:
    return [item for item in value.split(";") if item]


class InvariantCoverageAuditTests(unittest.TestCase):
    def setUp(self):
        self.coverage = _read_csv(COVERAGE_PATH)
        self.invariants = _read_csv(INVARIANT_PATH)

    def test_all_45_invariants_are_mapped_once_in_contract_order(self):
        expected = [f"CAN-{index:03d}" for index in range(1, 46)]
        mapped = [row["invariant_id"] for row in self.coverage]
        source = [row["id"] for row in self.invariants]
        self.assertEqual(len(self.coverage), 45)
        self.assertEqual(mapped, expected)
        self.assertEqual(source, expected)
        self.assertEqual(len(set(mapped)), 45)

    def test_primary_reason_codes_match_the_invariant_contract(self):
        source_reasons = {row["id"]: row["reason_code"] for row in self.invariants}
        for row in self.coverage:
            codes = _split(row["expected_reason_codes"])
            self.assertTrue(codes, row["invariant_id"])
            self.assertEqual(
                codes[0],
                source_reasons[row["invariant_id"]],
                f"{row['invariant_id']} primary reason-code drift",
            )
            supplemental_tests = _split(row["supplementary_negative_tests"])
            supplemental_codes = _split(row["supplementary_reason_codes"])
            self.assertEqual(
                len(supplemental_tests),
                len(supplemental_codes),
                f"{row['invariant_id']} supplementary test/reason cardinality",
            )

    def test_every_negative_mapping_is_an_executable_reason_assertion(self):
        for row in self.coverage:
            cases = [
                (row["negative_module"], method_name, expected_code)
                for method_name, expected_code in zip(
                    _split(row["negative_tests"]),
                    _split(row["expected_reason_codes"]),
                )
            ]
            supplementary_module = row["supplementary_negative_module"] or row["negative_module"]
            cases.extend(
                (supplementary_module, method_name, expected_code)
                for method_name, expected_code in zip(
                    _split(row["supplementary_negative_tests"]),
                    _split(row["supplementary_reason_codes"]),
                )
            )
            self.assertTrue(cases, row["invariant_id"])
            self.assertEqual(
                len(cases),
                len(_split(row["negative_tests"])) + len(_split(row["supplementary_negative_tests"])),
                row["invariant_id"],
            )
            for module_name, method_name, expected_code in cases:
                method = _test_method(module_name, method_name)
                source = inspect.getsource(method)
                self.assertIn(
                    expected_code,
                    source,
                    f"{row['invariant_id']} -> {module_name}.{method_name} "
                    f"does not assert {expected_code}",
                )

    def test_every_invariant_has_a_real_positive_acceptance_control(self):
        for row in self.coverage:
            positive_names = _split(row["positive_tests"])
            self.assertTrue(positive_names, row["invariant_id"])
            for method_name in positive_names:
                method = _test_method(row["positive_module"], method_name)
                source = inspect.getsource(method)
                self.assertIn(
                    "assert",
                    source,
                    f"{row['invariant_id']} positive control {method_name} has no assertion",
                )

    def test_coverage_rows_are_fully_classified(self):
        required = {
            "invariant_id", "invalid_case", "negative_module", "negative_tests",
            "expected_reason_codes", "supplementary_negative_module",
            "supplementary_negative_tests", "supplementary_reason_codes",
            "valid_case", "positive_module", "positive_tests", "validator_layer", "coverage_status",
        }
        self.assertTrue(self.coverage)
        self.assertTrue(required.issubset(self.coverage[0]))
        for row in self.coverage:
            self.assertTrue(row["invalid_case"], row["invariant_id"])
            self.assertTrue(row["valid_case"], row["invariant_id"])
            self.assertTrue(row["validator_layer"], row["invariant_id"])
            self.assertEqual(row["coverage_status"], "EXECUTABLE_LINKED")
