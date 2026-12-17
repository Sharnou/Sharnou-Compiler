"""R2.6.4 executable 99-row fixture corpus and deterministic boundary regressions.

The 99-row manifest binds each validation-matrix row to concrete unittest
fixture methods. The canonical runner imports this module; references to the
R2.6.2 and R2.6.3 modules are executed by those suites, not merely documented.
"""
from __future__ import annotations

import csv
import hashlib
import io
import importlib
import inspect
import json
import shutil
import subprocess
import sys
import unittest
from contextlib import redirect_stderr
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE_ROOT = ROOT / "Tests" / "R2_6" / "fixtures" / "r2_6_4"
MANIFEST_PATH = FIXTURE_ROOT / "fixture-manifest.csv"
MATRIX_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6-Validation-Matrix.csv"
CAN_COVERAGE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv"
VECTOR_PATH = FIXTURE_ROOT / "supported-instruction-vectors.json"

sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "Tests" / "R2_6"))

import test_r2_6_2 as r262
import test_r2_6_3 as r263
from Tools.R2_6 import fixture_harness


def _read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def _split(value: str) -> list[str]:
    return [item for item in (value or "").split(";") if item]


def _raw(envelope: dict) -> bytes:
    return json.dumps(envelope, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def _make_valid_instruction(payload: bytes) -> dict:
    if not 1 <= len(payload) <= 15:
        raise ValueError("fixture instruction payload must contain 1..15 bytes")
    value = r263.DecodeSemanticTests().make_valid()
    record = value["record"]
    record["input"]["bytes_hex"] = payload.hex()
    record["input"]["byte_length"] = len(payload)
    record["input"]["bytes_sha256"] = hashlib.sha256(payload).hexdigest()
    record["input"]["instruction_address"]["address_kind"] = "INSTRUCTION"
    record["input"]["instruction_address"]["value"] = "0000000000001000"
    result = record["decode_result"]
    result["candidate_extent"] = {
        "state": "DETERMINED",
        "length": len(payload),
        "bytes_hex": payload.hex(),
    }
    result["bytes_examined"] = len(payload)
    result["instruction_length"] = len(payload)
    result["instruction_bytes_hex"] = payload.hex()
    result["next_decode_address"] = {
        "state": "COMPUTED",
        "value": f"{0x1000 + len(payload):016x}",
        "canonicality_state": "NOT_EVALUATED",
    }
    for artifact in record["provenance"]["artifacts"]:
        if artifact["artifact_role"] == "INPUT_BYTES":
            artifact["sha256"] = record["input"]["bytes_sha256"]
            artifact["byte_length"] = len(payload)
    return r263.seal(value)


def _relative_calculation(base: str, displacement: str, encoded: str, target: str) -> dict:
    return {
        "operation_kind": "RELATIVE_BRANCH_TARGET",
        "state": "COMPUTED",
        "base": base,
        "signed_displacement": displacement,
        "encoded_displacement_hex": encoded,
        "encoded_width_bits": len(bytes.fromhex(encoded)) * 8,
        "value": target,
        "canonicality_state": "NOT_EVALUATED",
    }


def _make_pe_boundary_record(payload: bytes, raw_size: int) -> tuple[dict, dict]:
    value, _, original_image = r263.ProvenanceSemanticTests().make_pe_record()
    image = bytearray(original_image)
    offset = 0x3FF
    image[offset] = 0x90
    image_bytes = bytes(image)
    image_sha = hashlib.sha256(image_bytes).hexdigest()
    input_sha = hashlib.sha256(payload).hexdigest()

    record = value["record"]
    record["input"]["bytes_hex"] = payload.hex()
    record["input"]["byte_length"] = len(payload)
    record["input"]["bytes_sha256"] = input_sha
    record["input"]["instruction_address"]["address_kind"] = "RVA"
    record["input"]["instruction_address"]["value"] = "000011ff"

    result = record["decode_result"]
    result["candidate_extent"] = {
        "state": "DETERMINED",
        "length": len(payload),
        "bytes_hex": payload.hex(),
    }
    result["bytes_examined"] = len(payload)
    result["instruction_length"] = len(payload)
    result["instruction_bytes_hex"] = payload.hex()
    result["next_decode_address"] = {
        "state": "COMPUTED",
        "value": f"{0x11FF + len(payload):08x}",
        "canonicality_state": "NOT_APPLICABLE",
    }

    for artifact in record["provenance"]["artifacts"]:
        if artifact["artifact_role"] == "INPUT_BYTES":
            artifact["sha256"] = input_sha
            artifact["byte_length"] = len(payload)
        elif artifact["artifact_role"] == "SOURCE_IMAGE":
            artifact["sha256"] = image_sha
            artifact["byte_length"] = len(image_bytes)
            artifact["immutable_locator"] = "sha256:" + image_sha

    pe = record["provenance"]["pe_location"]
    pe.update({
        "source_image_sha256": image_sha,
        "source_file_length": len(image_bytes),
        "rva": "000011ff",
        "file_offset": "00000000000003ff",
        "va": "00000001400011ff",
    })
    pe["sections"][0]["size_of_raw_data"] = f"{raw_size:08x}"
    return r263.seal(value), {image_sha: image_bytes}


def _test_method(module_name: str, method_name: str):
    if module_name not in {"test_r2_6_2", "test_r2_6_3", "test_r2_6_4_fixtures"}:
        raise AssertionError(f"module is not part of the approved R2.6 suite: {module_name}")
    module = importlib.import_module(module_name)
    matches = []
    for _, candidate in inspect.getmembers(module, inspect.isclass):
        if candidate.__module__ != module.__name__ or not issubclass(candidate, unittest.TestCase):
            continue
        method = candidate.__dict__.get(method_name)
        if method is not None:
            matches.append(method)
    if len(matches) != 1:
        raise AssertionError(
            f"{module_name}.{method_name}: expected exactly one unittest method, found {len(matches)}"
        )
    return matches[0]


class R264BoundaryAndPositiveFixtureTests(unittest.TestCase):
    """R2.6.4-specific executable fixtures not already in R2.6.2/R2.6.3."""

    def test_unknown_feature_state_cannot_be_coerced(self):
        helper = r263.FeatureSemanticTests()
        value = helper.make_intel_profile("UNKNOWN")
        result = value["record"]["decode_result"]
        result["feature_requirement_result"] = "TRUE"
        result["feature_eligibility"] = "AVAILABLE"
        r263.seal(value)
        context = r263.ValidationContext(feature_mappings=helper.mapping())
        r263.expect_code(
            self,
            "FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION",
            r263.validate_semantics,
            value,
            context,
        )

    def test_relative_u64_max_plus_zero_passes(self):
        value = _make_valid_instruction(b"\x90")
        value["record"]["decode_result"]["address_calculations"] = [
            _relative_calculation(
                "ffffffffffffffff",
                "0",
                "00",
                "ffffffffffffffff",
            )
        ]
        r263.seal(value)
        report = r263.validate_record_bytes(_raw(value), r263.SCHEMA)
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())

    def test_relative_u64_max_plus_one_overflows(self):
        value = _make_valid_instruction(b"\x90")
        value["record"]["decode_result"]["address_calculations"] = [
            _relative_calculation(
                "ffffffffffffffff",
                "1",
                "01",
                "0000000000000000",
            )
        ]
        r263.seal(value)
        r263.expect_code(
            self,
            "ADDRESS.U64_OVERFLOW",
            r263.validate_record_bytes,
            _raw(value),
            r263.SCHEMA,
        )

    def test_instruction_length_fifteen_passes(self):
        value = _make_valid_instruction(b"\x90" * 15)
        report = r263.validate_record_bytes(_raw(value), r263.SCHEMA)
        self.assertTrue(report.passed)
        self.assertEqual(value["record"]["decode_result"]["instruction_length"], 15)
        self.assertEqual(len(bytes.fromhex(value["record"]["decode_result"]["instruction_bytes_hex"])), 15)

    def test_instruction_length_zero_or_sixteen_rejected(self):
        for length in (0, 16):
            with self.subTest(length=length):
                value = _make_valid_instruction(b"\x90")
                result = value["record"]["decode_result"]
                result["instruction_length"] = length
                result["candidate_extent"]["length"] = length
                r263.seal(value)
                r263.expect_code(
                    self,
                    "RESULT.INSTRUCTION_LENGTH_MISMATCH",
                    r263.validate_record_bytes,
                    _raw(value),
                    r263.SCHEMA,
                )

    def test_pe_span_ending_exactly_at_file_end_passes(self):
        value, artifact_bytes = _make_pe_boundary_record(b"\x90", 0x200)
        report = r263.validate_semantics(value, r263.ValidationContext(artifact_bytes=artifact_bytes))
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())
        self.assertEqual(value["record"]["provenance"]["pe_location"]["file_offset"], "00000000000003ff")
        self.assertEqual(
            int(value["record"]["provenance"]["pe_location"]["file_offset"], 16)
            + value["record"]["input"]["byte_length"],
            value["record"]["provenance"]["pe_location"]["source_file_length"],
        )

    def test_pe_span_ending_one_byte_past_file_rejected(self):
        value, artifact_bytes = _make_pe_boundary_record(b"\x90\x90", 0x201)
        r263.expect_code(
            self,
            "PE.FILE_RANGE_OUT_OF_BOUNDS",
            r263.validate_semantics,
            value,
            r263.ValidationContext(artifact_bytes=artifact_bytes),
        )

    def test_complete_supported_instruction_positive_corpus(self):
        vectors = json.loads(VECTOR_PATH.read_text(encoding="utf-8"))
        self.assertEqual(vectors["schema_version"], "R2.6.4.1")
        fixtures = vectors["fixtures"]
        self.assertEqual(len(fixtures), 10)
        self.assertEqual(len({item["fixture_id"] for item in fixtures}), 10)
        for fixture in fixtures:
            with self.subTest(fixture_id=fixture["fixture_id"], mnemonic=fixture["mnemonic"]):
                payload = bytes.fromhex(fixture["bytes_hex"])
                self.assertGreaterEqual(len(payload), 1)
                self.assertLessEqual(len(payload), 15)
                value = _make_valid_instruction(payload)
                report = r263.validate_record_bytes(_raw(value), r263.SCHEMA)
                independent_digest = hashlib.sha256(
                    b"SHARNOU:E3.6.2:RECORD:V1\x00" + r262.canonicalize_jcs(value["record"])
                ).hexdigest()
                self.assertTrue(report.passed)
                self.assertEqual(report.deferred_checks, ())
                self.assertEqual(report.record_sha256, independent_digest)
                self.assertEqual(report.record_sha256, value["record_sha256"])
                self.assertEqual(report.canonical_record, r262.canonicalize_jcs(value["record"]))

    def test_decoder_unsupported_is_not_architecturally_invalid(self):
        value = _make_valid_instruction(b"\x0f\x0b")
        value["record"]["decode_result"]["decoder_support"] = "UNSUPPORTED"
        r263.seal(value)
        report = r263.validate_record_bytes(_raw(value), r263.SCHEMA)
        self.assertTrue(report.passed)
        self.assertEqual(value["record"]["decode_result"]["architectural_validity"], "VALID")
        self.assertEqual(value["record"]["decode_result"]["decoder_support"], "UNSUPPORTED")

    def test_unknown_feature_profile_preserves_unknown(self):
        helper = r263.FeatureSemanticTests()
        value = helper.make_intel_profile("UNKNOWN")
        report = r263.validate_semantics(
            value,
            r263.ValidationContext(feature_mappings=helper.mapping()),
        )
        self.assertTrue(report.passed)
        self.assertEqual(value["record"]["decode_result"]["feature_requirement_result"], "UNKNOWN")
        self.assertEqual(value["record"]["decode_result"]["feature_eligibility"], "UNKNOWN")

    def test_synthetic_authored_origin_is_preserved(self):
        value = r263.draft()
        self.assertEqual(value["record"]["provenance"]["origin_kind"], "SYNTHETIC_AUTHORED")
        report = r263.validate_record_bytes(_raw(value), r263.SCHEMA)
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())
        self.assertEqual(value["record"]["provenance"]["origin_kind"], "SYNTHETIC_AUTHORED")


class R264RunnerExitAndDeterminismTests(unittest.TestCase):
    """Exercise the fixture harness exit contract under the supported Windows host."""

    def _harness(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, "-I", "-S", str(ROOT / "Tools" / "R2_6" / "fixture_harness.py"), *args],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )

    @unittest.skipUnless(sys.platform == "win32", "Windows PowerShell 5.1 is required for this fixture")
    def test_windows_powershell_51_runs_fixture_harness_exit_zero(self):
        powershell = shutil.which("powershell.exe") or shutil.which("powershell")
        self.assertIsNotNone(powershell, "Windows PowerShell executable is not present on the runner")
        command = (
            "$v=$PSVersionTable.PSVersion; "
            "if (($v.Major -ne 5) -or ($v.Minor -ne 1)) { exit 3 }; "
            "Write-Output ('POWERSHELL_VERSION={0}.{1}' -f $v.Major,$v.Minor); "
            "& python -I -S 'Tools/R2_6/fixture_harness.py' --fixture R26-049; "
            "exit $LASTEXITCODE"
        )
        result = subprocess.run(
            [powershell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", command],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
        self.assertIn(b"POWERSHELL_VERSION=5.1", result.stdout)
        self.assertIn(b'"case_id":"R26-049"', result.stdout)
        self.assertIn(b'"outcome":"ACCEPT"', result.stdout)

    def test_fixture_expectation_mismatch_returns_exit_four(self):
        result = self._harness("--probe-expectation-mismatch")
        self.assertEqual(result.returncode, 4)
        self.assertIn(b"FIXTURE_EXPECTATION_MISMATCH", result.stderr)
        self.assertIn(b"R26-052", result.stderr)

    def test_unsupported_required_capability_returns_exit_three(self):
        result = self._harness("--require-capability", "full-draft-2020-12-runtime")
        self.assertEqual(result.returncode, 3)
        self.assertIn(b"UNSUPPORTED_REQUIRED_CAPABILITY", result.stderr)
        self.assertIn(b"full-draft-2020-12-runtime", result.stderr)

    def test_fixture_internal_error_returns_exit_three(self):
        original_load_schema = fixture_harness.load_schema

        def fail_schema_load(_raw: bytes):
            raise RuntimeError("deterministic injected internal failure")

        fixture_harness.load_schema = fail_schema_load
        captured = io.StringIO()
        try:
            with redirect_stderr(captured):
                exit_code = fixture_harness._run_fixture("R26-049")
        finally:
            fixture_harness.load_schema = original_load_schema

        self.assertEqual(exit_code, 3)
        payload = json.loads(captured.getvalue())
        self.assertEqual(payload["error"], "FIXTURE_INTERNAL_ERROR")
        self.assertEqual(payload["fixture_id"], "R26-049")
        self.assertEqual(fixture_harness._error_exit_code("UNCLASSIFIED_INTERNAL_ERROR"), 3)

    def test_unknown_fixture_is_harness_failure_exit_four(self):
        result = self._harness("--fixture", "R26-999")
        self.assertEqual(result.returncode, 4)
        payload = json.loads(result.stderr.decode("utf-8"))
        self.assertEqual(payload["error"], "UNKNOWN_FIXTURE")
        self.assertEqual(payload["fixture_id"], "R26-999")

    def test_fixture_repeat_run_has_identical_canonical_output(self):
        first = self._harness("--fixture", "R26-049")
        second = self._harness("--fixture", "R26-049")
        self.assertEqual(first.returncode, 0, first.stderr.decode("utf-8", "replace"))
        self.assertEqual(second.returncode, 0, second.stderr.decode("utf-8", "replace"))
        self.assertEqual(first.stdout, second.stdout)
        self.assertEqual(first.stderr, second.stderr)
        result = json.loads(first.stdout.decode("utf-8"))
        self.assertEqual(result["case_id"], "R26-049")
        self.assertEqual(result["outcome"], "ACCEPT")
        self.assertEqual(result["deferred_checks"], [])


class R264FixtureCorpusAuditTests(unittest.TestCase):
    """Fail closed if any of the 99 matrix rows loses its executable fixture."""

    def setUp(self):
        self.manifest = _read_csv(MANIFEST_PATH)
        self.matrix = _read_csv(MATRIX_PATH)
        self.can_coverage = _read_csv(CAN_COVERAGE_PATH)

    def test_fixture_corpus_has_exactly_99_rows_in_matrix_order(self):
        expected = [f"R26-{index:03d}" for index in range(1, 55)]
        expected.extend(f"R26-CAN-{index:03d}" for index in range(1, 46))
        self.assertEqual(len(self.matrix), 99)
        self.assertEqual(len(self.manifest), 99)
        self.assertEqual([row["id"] for row in self.matrix], expected)
        self.assertEqual([row["fixture_id"] for row in self.manifest], expected)
        self.assertEqual(len({row["fixture_id"] for row in self.manifest}), 99)

    def test_manifest_metadata_matches_the_authoritative_matrix(self):
        matrix_by_id = {row["id"]: row for row in self.matrix}
        for fixture in self.manifest:
            source = matrix_by_id[fixture["fixture_id"]]
            self.assertEqual(fixture["submilestone"], source["submilestone"], fixture["fixture_id"])
            self.assertEqual(fixture["category"], source["category"], fixture["fixture_id"])
            self.assertEqual(fixture["expected_result"], source["expected_result"], fixture["fixture_id"])
            self.assertEqual(
                fixture["expected_reason_or_evidence"],
                source["expected_reason_or_evidence"],
                fixture["fixture_id"],
            )
            self.assertEqual(fixture["fixture_status"], "EXECUTABLE", fixture["fixture_id"])
            self.assertTrue(fixture["fixture_recipe"], fixture["fixture_id"])
            self.assertGreaterEqual(
                int(fixture["fixture_count"]),
                int(source["minimum_coverage"]),
                fixture["fixture_id"],
            )

    def test_every_negative_fixture_has_the_exact_reason_assertion(self):
        for fixture in self.manifest:
            methods = _split(fixture["negative_tests"])
            codes = _split(fixture["expected_reason_codes"])
            self.assertEqual(len(methods), len(codes), fixture["fixture_id"])
            if fixture["expected_result"] not in ("REJECT", "BLOCK_PASS"):
                self.assertEqual(methods, [], fixture["fixture_id"])
                continue
            self.assertTrue(methods, fixture["fixture_id"])
            for name, code in zip(methods, codes):
                method = _test_method(fixture["negative_module"], name)
                source = inspect.getsource(method)
                self.assertIn(code, source, f"{fixture['fixture_id']} -> {name} must assert {code}")
                if fixture["expected_result"] == "BLOCK_PASS":
                    self.assertIn("assertFalse", source, fixture["fixture_id"])

    def test_every_positive_fixture_has_an_executable_acceptance_assertion(self):
        for fixture in self.manifest:
            methods = _split(fixture["positive_tests"])
            self.assertTrue(methods, fixture["fixture_id"])
            for name in methods:
                method = _test_method(fixture["positive_module"], name)
                source = inspect.getsource(method)
                self.assertRegex(
                    source,
                    r"assert(True|Equal|IsNone|In|GreaterEqual|LessEqual)",
                    f"{fixture['fixture_id']} positive control {name} must assert its outcome",
                )

    def test_all_mapped_can_rows_preserve_r2635_negative_and_positive_controls(self):
        manifest = {row["fixture_id"]: row for row in self.manifest}
        can_rows = {row["invariant_id"]: row for row in self.can_coverage}
        self.assertEqual(len(can_rows), 45)
        for index in range(1, 46):
            key = f"CAN-{index:03d}"
            fixture = manifest[f"R26-{key}"]
            source = can_rows[key]
            expected_negative_names = (
                _split(source["negative_tests"]) + _split(source["supplementary_negative_tests"])
            )
            actual_negative_names = _split(fixture["negative_tests"])
            self.assertEqual(actual_negative_names, expected_negative_names, key)
            expected_positive_names = _split(source["positive_tests"])
            self.assertEqual(_split(fixture["positive_tests"]), expected_positive_names, key)

    def test_fixture_references_are_loaded_by_the_canonical_runner(self):
        runner = (ROOT / "Tests" / "Test-R2.6.py").read_text(encoding="utf-8")
        permitted_modules = {"test_r2_6_2", "test_r2_6_3", "test_r2_6_4_fixtures"}
        for fixture in self.manifest:
            for module_field, methods_field in (
                ("negative_module", "negative_tests"),
                ("positive_module", "positive_tests"),
            ):
                methods = _split(fixture[methods_field])
                module_name = fixture[module_field]
                if not methods:
                    self.assertEqual(module_name, "", fixture["fixture_id"])
                    continue
                self.assertIn(module_name, permitted_modules, fixture["fixture_id"])
                self.assertIn(f'"{module_name}"', runner, fixture["fixture_id"])
                for method_name in methods:
                    method = _test_method(module_name, method_name)
                    self.assertTrue(callable(method), f"{fixture['fixture_id']} -> {method_name}")


if __name__ == "__main__":
    unittest.main()
