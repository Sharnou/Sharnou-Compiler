"""R2.7.1 cross-artifact identity and fixture-harness exit-contract audit.

This suite is deliberately separate from the frozen R2.6 runner. It checks
that the current schema identity, its consumers, the decoder-reference pins,
the 99-row manifest, the decision record, and the executable exit taxonomy
remain mutually consistent.
"""
from __future__ import annotations

import csv
import io
import json
import re
import subprocess
import sys
import unittest
from contextlib import redirect_stderr
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json"
ARCHITECTURE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-Decoder-Architecture.md"
DECISION_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-Decision-Record.json"
MATRIX_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6-Validation-Matrix.csv"
MANIFEST_PATH = ROOT / "Tests" / "R2_6" / "fixtures" / "r2_6_4" / "fixture-manifest.csv"
R2_5_INVARIANTS_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.5-Invariant-Matrix.csv"
CAN_COVERAGE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv"

sys.path.insert(0, str(ROOT))
from Tools.R2_6 import fixture_harness


def _read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


class SchemaIdentityCrossArtifactTests(unittest.TestCase):
    def setUp(self):
        self.schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
        self.decision = json.loads(DECISION_PATH.read_text(encoding="utf-8"))
        self.version = self.schema["properties"]["schema_version"]["const"]

    def test_schema_id_const_and_description_use_one_current_version(self):
        self.assertEqual(self.version, "1.3.0")
        self.assertTrue(self.schema["$id"].endswith(":" + self.version))
        self.assertIn("Version " + self.version + " structural contract", self.schema["description"])

    def test_current_schema_consumers_and_decision_record_match(self):
        schema_record = self.decision["r2_6_schema_semantic_validation"]
        self.assertEqual(schema_record["schema_id"], self.schema["properties"]["schema_id"]["const"])
        self.assertEqual(schema_record["schema_version"], self.version)

        r261 = _read_text(ROOT / "Docs/H4.0-E.3.6.2-R2.6.1-Strict-Normalized-AMD64-Record-Schema.md")
        r262 = _read_text(ROOT / "Docs/H4.0-E.3.6.2-R2.6.2-Strict-Parser-Schema-Subset-and-JCS.md")
        r263 = _read_text(ROOT / "Docs/H4.0-E.3.6.2-R2.6.3-Executable-Semantic-Validation.md")
        test_source = _read_text(ROOT / "Tests/R2_6/test_r2_6_2.py")

        self.assertIn("**Schema version:** `" + self.version + "`", r261)
        self.assertIn("version `" + self.version + "`", r262)
        self.assertIn("version `" + self.version + "`", r263)
        self.assertIn('"schema_version": "' + self.version + '"', test_source)

        current_status = self.decision["status"]
        self.assertIn("R2.6.4 fixture suite PASS", current_status["r2_6_schema_semantic_validation"])
        self.assertIn("QUALIFIED", current_status["r2_6_4_fixture_corpus"])

    def test_matrix_manifest_and_invariant_coverage_cardinalities_align(self):
        matrix = _read_csv(MATRIX_PATH)
        manifest = _read_csv(MANIFEST_PATH)
        invariants = _read_csv(R2_5_INVARIANTS_PATH)
        can_coverage = _read_csv(CAN_COVERAGE_PATH)

        expected = [f"R26-{number:03d}" for number in range(1, 55)]
        expected.extend(f"R26-CAN-{number:03d}" for number in range(1, 46))
        self.assertEqual([row["id"] for row in matrix], expected)
        self.assertEqual([row["fixture_id"] for row in manifest], expected)
        self.assertTrue(all(row["fixture_status"] == "EXECUTABLE" for row in manifest))

        expected_can = [f"CAN-{number:03d}" for number in range(1, 46)]
        self.assertEqual([row["id"] for row in invariants], expected_can)
        self.assertEqual([row["invariant_id"] for row in can_coverage], expected_can)


class ReferenceIdentityCrossArtifactTests(unittest.TestCase):
    def test_iced_x86_zydis_and_zycore_pins_match_decision_record(self):
        architecture = _read_text(ARCHITECTURE_PATH)
        decision = json.loads(DECISION_PATH.read_text(encoding="utf-8"))
        expected = {
            "iced-x86": ("1.21.0", "c50f29b7bc305696895c075f3fc7719751426b12",
                         "49a92cd1c89d7cbf9f311013ae9c250ada04f6f2ed59d6aea089eccd30627e60"),
            "Zydis": ("4.1.1", "a2278f1d254e492f6a6b39f6cb5d1f5d515659dc",
                      "9b8d6305fef9f8a271f8f6b13bcf319f8802c3d808e1d8799b98bbef73e92d9b"),
            "Zycore": ("1.5.2", "0b2432ced0884fd152b471d97ecf0258ff4d859f",
                       "44e3b9ec154dd3923c041ca532c066bf06086398dd80b9d4bae70e9f600e0589"),
        }
        recorded = {item["name"]: item for item in decision["preserved_references"]}
        self.assertEqual(set(recorded), set(expected))

        for name, (version, commit, inventory_sha256) in expected.items():
            with self.subTest(reference=name):
                self.assertEqual(recorded[name]["version"], version)
                self.assertEqual(recorded[name]["commit"], commit)
                self.assertEqual(recorded[name]["tree_inventory_sha256"], inventory_sha256)
                escaped = re.escape(commit)
                self.assertRegex(architecture, escaped)
                self.assertIn(inventory_sha256, architecture)


class FixtureHarnessExitContractTests(unittest.TestCase):
    def _run_harness(self, *arguments: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, "-I", "-S", str(ROOT / "Tools/R2_6/fixture_harness.py"), *arguments],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )

    def test_error_classifications_match_r2_6_exit_contract(self):
        self.assertEqual(
            fixture_harness._error_exit_code("UNSUPPORTED_REQUIRED_CAPABILITY"), 3
        )
        self.assertEqual(fixture_harness._error_exit_code("FIXTURE_INTERNAL_ERROR"), 3)
        self.assertEqual(fixture_harness._error_exit_code("FIXTURE_EXPECTATION_MISMATCH"), 4)
        self.assertEqual(fixture_harness._error_exit_code("UNKNOWN_FIXTURE"), 4)
        self.assertEqual(fixture_harness._error_exit_code("UNCLASSIFIED_INTERNAL_ERROR"), 3)

        specification = _read_text(
            ROOT / "Docs/H4.0-E.3.6.2-R2.6-Strict-Schema-and-Executable-Semantic-Validation.md"
        )
        self.assertIn("| 3 | Validator internal error **or** unsupported required capability. |", specification)
        self.assertIn("| 4 | Fixture expectation mismatch **or** fixture test-harness failure", specification)

    def test_unsupported_required_capability_returns_three(self):
        result = self._run_harness("--require-capability", "full-draft-2020-12-runtime")
        self.assertEqual(result.returncode, 3, result.stderr.decode("utf-8", "replace"))
        self.assertIn(b"UNSUPPORTED_REQUIRED_CAPABILITY", result.stderr)

    def test_fixture_expectation_mismatch_returns_four(self):
        result = self._run_harness("--probe-expectation-mismatch")
        self.assertEqual(result.returncode, 4, result.stderr.decode("utf-8", "replace"))
        self.assertIn(b"FIXTURE_EXPECTATION_MISMATCH", result.stderr)

    def test_unknown_fixture_is_harness_failure_four(self):
        result = self._run_harness("--fixture", "R26-999")
        self.assertEqual(result.returncode, 4, result.stderr.decode("utf-8", "replace"))
        payload = json.loads(result.stderr.decode("utf-8"))
        self.assertEqual(payload["error"], "UNKNOWN_FIXTURE")

    def test_internal_validator_exception_returns_three(self):
        original_load_schema = fixture_harness.load_schema

        def injected_internal_error(_raw: bytes):
            raise RuntimeError("controlled test-only failure")

        fixture_harness.load_schema = injected_internal_error
        captured = io.StringIO()
        try:
            with redirect_stderr(captured):
                exit_code = fixture_harness._run_fixture("R26-049")
        finally:
            fixture_harness.load_schema = original_load_schema

        self.assertEqual(exit_code, 3)
        payload = json.loads(captured.getvalue())
        self.assertEqual(payload["error"], "FIXTURE_INTERNAL_ERROR")
        self.assertEqual(payload["exception_type"], "RuntimeError")


if __name__ == "__main__":
    unittest.main(verbosity=2)
