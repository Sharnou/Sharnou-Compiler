"""R2.7.3 canonical reason-code registry and fixture-closure qualification."""
from __future__ import annotations

import ast
import csv
import hashlib
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
R2_6_TESTS = ROOT / "Tests" / "R2_6"
if str(R2_6_TESTS) not in sys.path:
    sys.path.insert(0, str(R2_6_TESTS))

REGISTRY_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.7.3-Canonical-Reason-Code-Registry.json"
PROTOCOL_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-Decoder-Physical-Read-Boundary-Qualification-Protocol.md"
REGISTRY_CSV_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.7.3-Canonical-Reason-Code-Registry.csv"
FIXTURE_CSV_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.7.3-99-Row-Reason-Code-Fixture-Coverage.csv"
INVARIANTS_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.5-Invariant-Matrix.csv"
MATRIX_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6-Validation-Matrix.csv"
COVERAGE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv"
MANIFEST_PATH = ROOT / "Tests" / "R2_6" / "fixtures" / "r2_6_4" / "fixture-manifest.csv"
SEMANTIC_PATH = ROOT / "Tools" / "R2_6" / "semantic.py"
CONTRACT_PATH = ROOT / "Tools" / "R2_6" / "contract.py"
HARNESS_PATH = ROOT / "Tools" / "R2_6" / "fixture_harness.py"

from Tools.R2_6.contract import (
    ContractValidationError,
    validate_instance,
)
from Tools.R2_6.semantic import (
    ValidationContext,
    compute_evidence_set_digest,
    compute_lifecycle_event_digest,
    validate_semantics,
)
from test_r2_6_2 import minimal_valid_record
from test_r2_6_3 import (
    SCHEMA,
    FeatureSemanticTests,
    ProvenanceSemanticTests,
    draft,
    seal,
)


REASON_RE = re.compile(r"^[A-Z][A-Z0-9_]+\.[A-Z][A-Z0-9_]+$")
REASON_OCCURRENCE_RE = re.compile(r"\b[A-Z][A-Z0-9_]+\.[A-Z][A-Z0-9_]+\b")


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))




def git_blob_sha1(path: Path) -> str:
    relative = path.relative_to(ROOT).as_posix()
    committed = subprocess.run(
        ["git", "rev-parse", f"HEAD:{relative}"],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if committed.returncode != 0:
        raise AssertionError(
            f"cannot resolve committed Git blob for {relative}: {committed.stderr.strip()}"
        )
    worktree = subprocess.run(
        ["git", "hash-object", f"--path={relative}", relative],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if worktree.returncode != 0:
        raise AssertionError(
            f"cannot hash checked-out file {relative}: {worktree.stderr.strip()}"
        )
    committed_sha = committed.stdout.strip()
    worktree_sha = worktree.stdout.strip()
    if committed_sha != worktree_sha:
        raise AssertionError(
            f"worktree bytes differ from committed blob for {relative}: "
            f"HEAD={committed_sha}, worktree={worktree_sha}"
        )
    return committed_sha


def python_functions(path: Path) -> set[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    return {
        node.name
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }


def test_method_reason_codes(path: Path) -> dict[str, set[str]]:
    source = path.read_text(encoding="utf-8")
    tree = ast.parse(source, filename=str(path))
    result: dict[str, set[str]] = {}
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name.startswith("test_"):
            segment = ast.get_source_segment(source, node) or ""
            result[node.name] = set(REASON_OCCURRENCE_RE.findall(segment))
    return result


class R273RegistryIntegrityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = json.loads(REGISTRY_PATH.read_text(encoding="utf-8"))
        cls.codes = cls.registry["reason_codes"]
        cls.code_ids = [item["code"] for item in cls.codes]
        cls.code_by_id = {item["code"]: item for item in cls.codes}
        cls.invariants = read_csv(INVARIANTS_PATH)
        cls.matrix = read_csv(MATRIX_PATH)
        cls.coverage = read_csv(COVERAGE_PATH)
        cls.manifest = read_csv(MANIFEST_PATH)
        cls.fixture_rows = cls.registry["fixture_coverage"]
        cls.semantic = SEMANTIC_PATH.read_text(encoding="utf-8")
        cls.contract = CONTRACT_PATH.read_text(encoding="utf-8")
        cls.test_paths = [
            ROOT / "Tests/R2_6/test_r2_6_2.py",
            ROOT / "Tests/R2_6/test_r2_6_3.py",
            ROOT / "Tests/R2_6/test_r2_6_3_5_coverage.py",
            ROOT / "Tests/R2_6/test_r2_6_4_fixtures.py",
            ROOT / "Tests/R2_7/test_r2_7_1.py",
            ROOT / "Tests/R2_7/test_r2_7_2.py",
            ROOT / "Tests/R2_7/test_r2_7_3.py",
        ]
        cls.method_maps = {path: test_method_reason_codes(path) for path in cls.test_paths}

    def test_registry_identity_count_order_and_unique_names(self):
        self.assertEqual(self.registry["artifact"], "SHARNOU.E3.6.2.R2.7.3.REASON_CODE_REGISTRY")
        self.assertEqual(self.registry["version"], "1.0.0")
        self.assertEqual(self.registry["milestone"], "R2.7.3")
        self.assertEqual(self.registry["reason_code_count"], 70)
        self.assertEqual(self.code_ids, sorted(self.code_ids))
        self.assertEqual(len(self.code_ids), len(set(self.code_ids)))
        self.assertTrue(all(REASON_RE.fullmatch(code) for code in self.code_ids))

    def test_all_registry_source_blob_hashes_match_exact_repository_bytes(self):
        for item in self.registry["sources"]:
            path = ROOT / item["path"]
            with self.subTest(path=item["path"]):
                self.assertTrue(path.is_file(), item["path"])
                self.assertEqual(git_blob_sha1(path), item["git_blob_sha1"])

    def test_native_read_boundary_is_not_falsely_marked_qualified(self):
        gate = self.registry["physical_read_boundary"]
        self.assertEqual(gate["status"], "PROTOCOL_DEFINED_NATIVE_EXECUTION_NOT_RUN_NOT_QUALIFIED")
        self.assertFalse(gate["decoder_a_entry_present"])
        self.assertFalse(gate["decoder_b_entry_present"])
        self.assertEqual(gate["guard_page_execution"], "NOT_RUN")

    def test_adapter_boundary_protocol_separates_instruction_window_from_request_end(self):
        gate = self.registry["physical_read_boundary"]
        protocol = PROTOCOL_PATH.read_text(encoding="utf-8")
        self.assertEqual(gate["request_window"], "0..64")
        self.assertEqual(gate["decoder_window_cap"], 15)
        self.assertTrue(gate["request_end_requires_exact_watchpoints"])
        self.assertFalse(gate["page_guard_alone_proves_logical_request_end"])
        self.assertIn("architectural decode-window excess", protocol.lower())
        self.assertIn("[input + 15, input + r)", protocol)
        self.assertIn("caller request-end quarantine", protocol.lower())
        self.assertIn("q = (-(r + a)) mod 16", protocol)
        self.assertIn("page guard alone is insufficient", protocol.lower())
        self.assertIn("DPRB-010", protocol)

    def test_adapter_request_end_quarantine_covers_empty_to_64_and_all_alignments(self):
        gate = self.registry["physical_read_boundary"]
        self.assertIn("0..64", gate["request_end_boundary_method"])
        self.assertIn("alignment a=0..15", gate["request_end_boundary_method"])
        self.assertIn("DR0-DR3", gate["request_end_boundary_method"])
        self.assertIn("PAGE_NOACCESS", gate["request_end_boundary_method"])
        self.assertIn("15..request_length-1", gate["adapter_method"])
        self.assertIn("min(request_bytes,15)", gate["adapter_method"])

    def test_every_validator_emission_and_deferred_identifier_is_registered(self):
        literal_failures = set(re.findall(r'_fail\(\s*["\']([^"\']+)["\']', self.semantic + "\n" + self.contract))
        instance_inputs = set(re.findall(r'instance_fail\(\s*["\']([^"\']+)["\']', self.contract))
        deferred = set(re.findall(r'deferred\.append\(\s*["\']([^"\']+)["\']', self.semantic))
        normalized_outputs = {
            "BYTES.HEX_NON_CANONICAL",
            "CANONICAL.INVALID_HASH",
            "CANONICAL.NON_CANONICAL_INTEGER",
            "RESULT.INSTRUCTION_LENGTH_MISMATCH",
            "FEATURE.INVALID_EXPRESSION",
        }
        actual = literal_failures | instance_inputs | deferred | normalized_outputs
        self.assertEqual(actual, set(self.code_ids))

    def test_every_reason_has_real_producer_symbols(self):
        module_paths = {
            "Tools.R2_6.semantic": SEMANTIC_PATH,
            "Tools.R2_6.contract": CONTRACT_PATH,
        }
        cache = {module: python_functions(path) for module, path in module_paths.items()}
        for item in self.codes:
            self.assertTrue(item["producer_sites"], item["code"])
            for producer in item["producer_sites"]:
                with self.subTest(code=item["code"], producer=producer):
                    self.assertIn(producer["module"], cache)
                    self.assertIn(producer["function"], cache[producer["module"]])

    def test_all_registry_codes_have_executable_assertion_methods(self):
        observed: dict[str, list[str]] = {code: [] for code in self.code_ids}
        for path, methods in self.method_maps.items():
            for method, codes in methods.items():
                for code in codes.intersection(observed):
                    observed[code].append(f"{path.relative_to(ROOT).as_posix()}::{method}")
        for code, methods in observed.items():
            with self.subTest(code=code):
                self.assertTrue(methods, f"no executable test method directly asserts {code}")
                self.assertEqual(
                    self.code_by_id[code]["assertion_coverage"],
                    "EXECUTABLE_ASSERTION_BOUND",
                )

    def test_99_fixture_rows_are_exactly_reconciled_with_matrix_and_manifest(self):
        expected = [f"R26-{number:03d}" for number in range(1, 55)]
        expected.extend(f"R26-CAN-{number:03d}" for number in range(1, 46))
        ids = [row["fixture_id"] for row in self.fixture_rows]
        self.assertEqual(ids, expected)
        self.assertEqual([row["fixture_id"] for row in self.manifest], expected)
        self.assertEqual([row["id"] for row in self.matrix], expected)
        self.assertTrue(all(row["fixture_status"] == "EXECUTABLE" for row in self.manifest))

        for row in self.fixture_rows:
            for code in row["expected_reason_codes"]:
                self.assertIn(code, self.code_by_id, row["fixture_id"])
            for binding_name in ("negative_tests", "positive_tests"):
                binding = row[binding_name]
                if binding["module"] is None:
                    self.assertEqual(binding["methods"], [])
                    continue
                module_path = ROOT.joinpath(*binding["module"].split(".")).with_suffix(".py")
                self.assertTrue(module_path.is_file(), str(module_path))
                symbols = python_functions(module_path)
                for method in binding["methods"]:
                    self.assertIn(method, symbols, f"{row['fixture_id']} -> {binding['module']}::{method}")

    def test_all_45_CAN_invariants_keep_exact_fixture_and_test_traceability(self):
        expected = [f"CAN-{number:03d}" for number in range(1, 46)]
        self.assertEqual([row["id"] for row in self.invariants], expected)
        self.assertEqual([row["invariant_id"] for row in self.coverage], expected)
        can_rows = [row for row in self.fixture_rows if row["source_invariant_id"]]
        self.assertEqual([row["source_invariant_id"] for row in can_rows], expected)
        for row in can_rows:
            self.assertEqual(row["fixture_id"], "R26-" + row["source_invariant_id"])
            self.assertEqual(row["expected_result"], "BLOCK_PASS" if row["source_invariant_id"] == "CAN-027" else "REJECT")
            self.assertTrue(row["negative_tests"]["methods"])
            self.assertTrue(row["positive_tests"]["methods"])

    def test_every_manifest_reason_code_is_in_registry_and_has_policy(self):
        for row in self.manifest:
            for code in (row["expected_reason_codes"] or "").split(";"):
                code = code.strip()
                if not code:
                    continue
                self.assertIn(code, self.code_by_id, row["fixture_id"])
                self.assertIn(
                    self.code_by_id[code]["lifecycle_effect"],
                    ("REJECT_VALIDATION", "BLOCK_QUALIFICATION_UNTIL_EVIDENCE_RESOLVED", "REJECT_OR_BLOCK_DEPENDING_ON_CONTEXT"),
                )

    def test_deferred_codes_are_not_misclassified_as_record_rejection_only(self):
        for item in self.codes:
            if "DEFERRED_CHECK" in item["emission_modes"]:
                self.assertIn(
                    item["lifecycle_effect"],
                    ("BLOCK_QUALIFICATION_UNTIL_EVIDENCE_RESOLVED", "REJECT_OR_BLOCK_DEPENDING_ON_CONTEXT"),
                )
        self.assertIn("FEATURE.OS_STATE_EVIDENCE_MISSING", self.code_by_id)
        self.assertEqual(
            self.code_by_id["FEATURE.OS_STATE_EVIDENCE_MISSING"]["emission_modes"],
            ["DEFERRED_CHECK"],
        )

    def test_operational_harness_errors_remain_separate_from_record_reason_codes(self):
        errors = {item["code"]: item for item in self.registry["operational_harness_errors"]}
        self.assertEqual(set(errors), {
            "UNSUPPORTED_REQUIRED_CAPABILITY",
            "FIXTURE_INTERNAL_ERROR",
            "FIXTURE_EXPECTATION_MISMATCH",
            "UNKNOWN_FIXTURE",
        })
        self.assertTrue(all(item["code"] not in self.code_by_id for item in errors.values()))
        self.assertEqual({item["exit_code"] for item in errors.values()}, {3, 4})

    def test_flat_csv_views_match_primary_json(self):
        registry_rows = read_csv(REGISTRY_CSV_PATH)
        fixture_rows = read_csv(FIXTURE_CSV_PATH)
        self.assertEqual([row["code"] for row in registry_rows], self.code_ids)
        self.assertEqual([row["fixture_id"] for row in fixture_rows], [row["fixture_id"] for row in self.fixture_rows])


class R273PreviouslyUnassertedReasonTests(unittest.TestCase):
    def test_schema_const_reason_is_stable(self):
        value = minimal_valid_record()
        value["schema_version"] = "1.2.0"
        with self.assertRaises(ContractValidationError) as caught:
            validate_instance(value, SCHEMA)
        self.assertEqual(caught.exception.code, "SCHEMA.CONST")

    def test_schema_depth_limit_reason_is_stable(self):
        schema = {
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "$id": "urn:sharnou:r2.7.3:depth-test",
            "$defs": {},
            "type": "object",
            "properties": {
                "outer": {
                    "type": "object",
                    "properties": {
                        "inner": {
                            "type": "object",
                            "properties": {},
                            "required": [],
                            "additionalProperties": False,
                        }
                    },
                    "required": ["inner"],
                    "additionalProperties": False,
                }
            },
            "required": ["outer"],
            "additionalProperties": False,
        }
        with self.assertRaises(ContractValidationError) as caught:
            validate_instance({"outer": {"inner": {}}}, schema, max_depth=1)
        self.assertEqual(caught.exception.code, "SCHEMA.DEPTH_LIMIT")

    def test_schema_unique_items_reason_is_stable(self):
        schema = {
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "$id": "urn:sharnou:r2.7.3:unique-test",
            "$defs": {},
            "type": "object",
            "properties": {
                "items": {
                    "type": "array",
                    "items": {"type": "string"},
                    "uniqueItems": True,
                }
            },
            "required": ["items"],
            "additionalProperties": False,
        }
        with self.assertRaises(ContractValidationError) as caught:
            validate_instance({"items": ["duplicate", "duplicate"]}, schema)
        self.assertEqual(caught.exception.code, "SCHEMA.UNIQUE_ITEMS")

    def test_feature_not_applicable_mapping_deferral_is_visible(self):
        value = FeatureSemanticTests().make_intel_profile(feature_state="NOT_APPLICABLE")
        value["record"]["decode_result"]["feature_requirement_result"] = "NOT_APPLICABLE"
        value["record"]["decode_result"]["feature_eligibility"] = "NOT_APPLICABLE"
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("FEATURE.NOT_APPLICABLE_MAPPING_NOT_RESOLVED", report.deferred_checks)

    def test_lifecycle_history_anchor_deferral_is_visible(self):
        value = draft()
        record = value["record"]
        event = {
            "event_id": "event.genesis.draft",
            "previous_event_sha256": "f" * 64,
            "record_id": record["record_id"],
            "record_revision": record["record_revision"],
            "record_sha256": value["record_sha256"],
            "new_state": "DRAFT",
            "actor_identity": "author.local",
            "actor_role": "AUTHOR",
            "timestamp": "2026-12-02T00:00:00.000Z",
            "rationale": "exercise external history anchor deferral",
            "evidence_sha256s": [],
            "evidence_set_sha256": compute_evidence_set_digest([]),
        }
        value["lifecycle_history"] = [event]
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("LIFECYCLE.HISTORY_ANCHOR_MISSING", report.deferred_checks)

    def test_lifecycle_prior_revision_deferral_is_named_in_blocking_error(self):
        value = draft()
        record = value["record"]
        record["record_revision"] = "r1"
        record["lifecycle_status"] = "SUBMITTED"
        seal(value)
        first = {
            "event_id": "event.prior",
            "record_id": record["record_id"],
            "record_revision": "r0",
            "record_sha256": "a" * 64,
            "new_state": "DRAFT",
            "actor_identity": "author.local",
            "actor_role": "AUTHOR",
            "timestamp": "2026-12-02T00:00:00.000Z",
            "rationale": "prior revision catalog intentionally absent",
            "evidence_sha256s": [],
            "evidence_set_sha256": compute_evidence_set_digest([]),
        }
        second = {
            "event_id": "event.current",
            "previous_event_sha256": compute_lifecycle_event_digest(first),
            "record_id": record["record_id"],
            "record_revision": "r1",
            "record_sha256": value["record_sha256"],
            "prior_state": "DRAFT",
            "new_state": "SUBMITTED",
            "actor_identity": "author.local",
            "actor_role": "AUTHOR",
            "timestamp": "2026-12-02T00:00:01.000Z",
            "rationale": "current submitted revision",
            "evidence_sha256s": [],
            "evidence_set_sha256": compute_evidence_set_digest([]),
        }
        value["lifecycle_history"] = [first, second]
        seal(value)
        with self.assertRaises(ContractValidationError) as caught:
            validate_semantics(value, ValidationContext())
        self.assertEqual(caught.exception.code, "SEMANTIC.DEFERRED_CHECKS")
        self.assertIn("LIFECYCLE.PRIOR_REVISION_NOT_RESOLVED", str(caught.exception))

    def test_unknown_pe_mapping_semantics_are_deferred(self):
        value, _, _ = ProvenanceSemanticTests().make_pe_record()
        value["record"]["provenance"]["pe_location"]["applicability"] = "UNKNOWN"
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("PE.MAPPING_SEMANTICS_NOT_DETERMINED", report.deferred_checks)

    def test_preferred_va_mismatch_is_rejected(self):
        value, image_sha, image = ProvenanceSemanticTests().make_pe_record()
        address = value["record"]["input"]["instruction_address"]
        address["address_kind"] = "PREFERRED_VA"
        address["value"] = "0000000140001001"
        value["record"]["decode_result"]["next_decode_address"]["value"] = "0000000140001002"
        seal(value)
        with self.assertRaises(ContractValidationError) as caught:
            validate_semantics(value, ValidationContext(artifact_bytes={image_sha: image}))
        self.assertEqual(caught.exception.code, "PE.PREFERRED_VA_MISMATCH")

    def test_runtime_load_base_absence_is_deferred(self):
        value, image_sha, image = ProvenanceSemanticTests().make_pe_record()
        address = value["record"]["input"]["instruction_address"]
        address["address_kind"] = "RUNTIME_VA"
        address["value"] = "0000000140001000"
        value["record"]["decode_result"]["next_decode_address"]["value"] = "0000000140001001"
        seal(value)
        report = validate_semantics(value, ValidationContext(artifact_bytes={image_sha: image}))
        self.assertIn("PE.RUNTIME_LOAD_BASE_NOT_SUPPLIED", report.deferred_checks)

    def test_pe_rva_range_overflow_is_rejected(self):
        value, image_sha, image = ProvenanceSemanticTests().make_pe_record()
        section = value["record"]["provenance"]["pe_location"]["sections"][0]
        section["virtual_address"] = "fffffff0"
        section["virtual_size"] = "00000100"
        seal(value)
        with self.assertRaises(ContractValidationError) as caught:
            validate_semantics(value, ValidationContext(artifact_bytes={image_sha: image}))
        self.assertEqual(caught.exception.code, "PE.RVA_RANGE_OVERFLOW")

    def test_normative_source_bytes_absence_is_deferred(self):
        value = draft()
        record = value["record"]
        record["provenance"]["origin_kind"] = "SPECIFICATION_DERIVED"
        record["normative_sources"] = [{
            "source_id": "intel.sdm.test",
            "publisher": "Intel",
            "document_title": "Intel Architecture Manual Test Fixture",
            "document_id": "INTEL-SDM",
            "revision": "test-revision-1",
            "document_sha256": "d" * 64,
            "interpretation_status": "UNRESOLVED",
        }]
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("PROVENANCE.NORMATIVE_SOURCE_BYTES_NOT_SUPPLIED", report.deferred_checks)

    def test_parent_record_absence_is_deferred(self):
        value = draft()
        value["record"]["provenance"]["parent_record_ids"] = ["record.parent.missing"]
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("PROVENANCE.PARENT_RECORD_NOT_RESOLVED", report.deferred_checks)

    def test_transformation_tool_bytes_absence_is_deferred(self):
        value = draft()
        record = value["record"]
        provenance = record["provenance"]
        input_sha = record["input"]["bytes_sha256"]
        child_sha = "b" * 64
        tool_sha = "c" * 64
        child = {
            "artifact_id": "derived.child",
            "artifact_role": "TRANSFORM_OUTPUT",
            "sha256": child_sha,
            "byte_length": 1,
            "media_type": "application/octet-stream",
        }
        provenance["artifacts"].append(child)
        provenance["artifacts"].sort(key=lambda item: item["artifact_id"])
        provenance["origin_kind"] = "TRANSFORMED"
        provenance["transformations"] = [{
            "transformation_id": "transform.test",
            "version": "1",
            "parent_artifact_sha256s": [input_sha],
            "arguments": [],
            "environment": [],
            "executable_sha256": tool_sha,
            "child_artifact_sha256": child_sha,
            "child_byte_length": 1,
            "deterministic": True,
        }]
        seal(value)
        report = validate_semantics(value, ValidationContext())
        self.assertIn("PROVENANCE.TRANSFORM_TOOL_BYTES_NOT_SUPPLIED", report.deferred_checks)

    def test_non_draft_promotion_rejects_and_names_deferred_codes(self):
        value = draft()
        record = value["record"]
        record["lifecycle_status"] = "SUBMITTED"
        record["record_revision"] = "r1"
        record["provenance"]["parent_record_ids"] = ["record.parent.missing"]
        seal(value)
        event = {
            "event_id": "event.submitted",
            "record_id": record["record_id"],
            "record_revision": record["record_revision"],
            "record_sha256": value["record_sha256"],
            "new_state": "SUBMITTED",
            "actor_identity": "author.local",
            "actor_role": "AUTHOR",
            "timestamp": "2026-12-02T00:00:00.000Z",
            "rationale": "promotion blocked by unresolved parent record",
            "evidence_sha256s": [],
            "evidence_set_sha256": compute_evidence_set_digest([]),
        }
        value["lifecycle_history"] = [event]
        seal(value)
        with self.assertRaises(ContractValidationError) as caught:
            validate_semantics(value, ValidationContext())
        self.assertEqual(caught.exception.code, "SEMANTIC.DEFERRED_CHECKS")
        self.assertIn("PROVENANCE.PARENT_RECORD_NOT_RESOLVED", str(caught.exception))


if __name__ == "__main__":
    unittest.main(verbosity=2)
