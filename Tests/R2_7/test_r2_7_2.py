"""Executable cross-artifact audit for the R2.7.2 architecture/contract/schema crosswalk."""
from __future__ import annotations

import ast
import csv
import hashlib
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CROSSWALK_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.7.2-Architecture-Contract-Schema-Crosswalk.json"
SCHEMA_PATH = ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json"
INVARIANTS_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.5-Invariant-Matrix.csv"
COVERAGE_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv"
MANIFEST_PATH = ROOT / "Tests" / "R2_6" / "fixtures" / "r2_6_4" / "fixture-manifest.csv"
MATRIX99_PATH = ROOT / "Docs" / "H4.0-E.3.6.2-R2.6-Validation-Matrix.csv"


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def module_path(module: str) -> Path:
    parts = module.split(".")
    if parts[0] in ("Tools", "Tests"):
        return ROOT.joinpath(*parts).with_suffix(".py")
    raise AssertionError(f"unexpected module root: {module}")


def ast_functions(path: Path) -> set[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    return {node.name for node in ast.walk(tree) if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))}


def json_pointer(root: object, pointer: str) -> object:
    if pointer == "":
        return root
    if not pointer.startswith("/"):
        raise AssertionError(f"not a JSON pointer: {pointer}")
    node = root
    for raw in pointer.lstrip("/").split("/"):
        token = raw.replace("~1", "/").replace("~0", "~")
        if token == "*":
            if not isinstance(node, dict) or node.get("type") != "array" or "items" not in node:
                raise AssertionError(f"wildcard pointer does not target array items: {pointer}")
            node = node["items"]
        elif isinstance(node, dict) and token in node:
            node = node[token]
        else:
            raise AssertionError(f"unresolved schema pointer {pointer} at {token!r}")
    return node


def git_blob_sha1(path: Path) -> str:
    raw = path.read_bytes().replace(b"\r\n", b"\n")
    header = b"blob " + str(len(raw)).encode("ascii") + b"\0"
    return hashlib.sha1(header + raw).hexdigest()


class R272CrosswalkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.crosswalk = json.loads(CROSSWALK_PATH.read_text(encoding="utf-8"))
        cls.schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
        cls.rows = cls.crosswalk["rows"]
        cls.by_id = {row["id"]: row for row in cls.rows}
        cls.invariants = read_csv(INVARIANTS_PATH)
        cls.coverage = read_csv(COVERAGE_PATH)
        cls.manifest = read_csv(MANIFEST_PATH)
        cls.matrix99 = read_csv(MATRIX99_PATH)
        cls.semantic_source = (ROOT / "Tools/R2_6/semantic.py").read_text(encoding="utf-8")
        cls.contract_source = (ROOT / "Tools/R2_6/contract.py").read_text(encoding="utf-8")

    def test_crosswalk_identity_is_pinned_to_current_schema_and_contract(self):
        self.assertEqual(self.crosswalk["artifact"], "SHARNOU.E3.6.2.R2.7.2.CROSSWALK")
        self.assertEqual(self.crosswalk["version"], "1.0.0")
        self.assertEqual(self.crosswalk["milestone"], "R2.7.2")
        self.assertEqual(self.crosswalk["status"], "CANDIDATE_EXACT_HEAD_WINDOWS_PASS_FINAL_HEAD_REQUALIFICATION_PENDING")
        self.assertEqual(self.crosswalk["schema_identity"]["id"], self.schema["$id"])
        self.assertEqual(self.crosswalk["schema_identity"]["version"], self.schema["properties"]["schema_version"]["const"])
        self.assertEqual(self.crosswalk["schema_identity"]["digest_profile"], self.schema["properties"]["digest_profile"]["const"])
        schema_source = next(item for item in self.crosswalk["source_artifacts"] if item["path"] == "Schemas/E3.6.2/normalized-amd64-record.schema.json")
        self.assertEqual(self.crosswalk["schema_identity"]["git_blob_sha1"], schema_source["git_blob_sha1"])

    def test_source_artifact_blob_hashes_match_exact_repository_bytes(self):
        for item in self.crosswalk["source_artifacts"]:
            with self.subTest(path=item["path"]):
                path = ROOT / item["path"]
                self.assertTrue(path.is_file(), item["path"])
                self.assertEqual(git_blob_sha1(path), item["git_blob_sha1"])

    def test_required_high_level_requirement_sets_are_present_once(self):
        expected_prefixes = ("R21-", "R22-", "R23-", "R24-", "R25-")
        high = [row for row in self.rows if row["id"].startswith(expected_prefixes)]
        self.assertEqual(len(high), self.crosswalk["summary"]["high_level_requirement_rows"])
        self.assertGreaterEqual(len(high), 30)
        for prefix in expected_prefixes:
            self.assertTrue(any(row["id"].startswith(prefix) for row in high), prefix)
        self.assertEqual(len({row["id"] for row in high}), len(high))

    def test_all_45_CAN_rows_match_invariant_and_coverage_authorities(self):
        expected = [f"CAN-{number:03d}" for number in range(1, 46)]
        actual = [row["id"] for row in self.rows if row["id"].startswith("CAN-")]
        self.assertEqual(actual, expected)
        self.assertEqual([row["id"] for row in self.invariants], expected)
        self.assertEqual([row["invariant_id"] for row in self.coverage], expected)
        for row_id in expected:
            row = self.by_id[row_id]
            self.assertEqual(row["source"]["row_id"], row_id)
            self.assertEqual(row["source"]["coverage_id"], row_id)
            self.assertEqual(row["fixture_ids"], [f"R26-{row_id}"])
            self.assertTrue(row["test_bindings"], row_id)

    def test_all_99_validation_matrix_rows_remain_bound_to_manifest(self):
        expected = [f"R26-{number:03d}" for number in range(1, 55)]
        expected += [f"R26-CAN-{number:03d}" for number in range(1, 46)]
        self.assertEqual([row["id"] for row in self.matrix99], expected)
        self.assertEqual([row["fixture_id"] for row in self.manifest], expected)
        self.assertTrue(all(row["fixture_status"] == "EXECUTABLE" for row in self.manifest))

    def test_every_schema_pointer_resolves_against_pinned_schema(self):
        for row in self.rows:
            for pointer in row["schema_paths"]:
                with self.subTest(row=row["id"], pointer=pointer):
                    self.assertIsNotNone(json_pointer(self.schema, pointer))

    def test_every_validator_function_is_real_and_loaded_source_exists(self):
        cache = {}
        for row in self.rows:
            for ref in row["validator_functions"]:
                path = module_path(ref["module"])
                if ref["module"] not in cache:
                    cache[ref["module"]] = ast_functions(path)
                with self.subTest(row=row["id"], function=ref["function"]):
                    self.assertIn(ref["function"], cache[ref["module"]])

    def test_each_CAN_reason_code_matches_matrix_coverage_and_implementation(self):
        implementation = self.semantic_source + "\n" + self.contract_source
        coverage_by_id = {row["invariant_id"]: row for row in self.coverage}
        invariant_by_id = {row["id"]: row for row in self.invariants}
        for number in range(1, 46):
            row_id = f"CAN-{number:03d}"
            row = self.by_id[row_id]
            expected = set(filter(None, (invariant_by_id[row_id]["reason_code"] or "").split(";")))
            cov = coverage_by_id[row_id]
            expected.update(filter(None, (cov["expected_reason_codes"] or "").split(";")))
            expected.update(filter(None, (cov["supplementary_reason_codes"] or "").split(";")))
            self.assertEqual(set(row["reason_codes"]), expected, row_id)
            for code in expected:
                with self.subTest(row=row_id, reason_code=code):
                    self.assertIn(code, implementation)

    def test_all_bound_test_methods_exist_and_manifest_points_to_same_CAN_rows(self):
        cache = {}
        manifest_by_id = {row["fixture_id"]: row for row in self.manifest}
        matrix_by_id = {row["id"]: row for row in self.matrix99}
        for row in self.rows:
            for binding in row["test_bindings"]:
                for module in binding["modules"]:
                    path = module_path(module)
                    if module not in cache:
                        cache[module] = ast_functions(path)
                    for method in binding["methods"]:
                        with self.subTest(row=row["id"], module=module, method=method):
                            self.assertIn(method, cache[module])
            if row["id"].startswith("CAN-"):
                mf = manifest_by_id[row["fixture_ids"][0]]
                self.assertEqual(mf["source_invariant_id"], row["id"])
                self.assertEqual(mf["fixture_status"], "EXECUTABLE")
                matrix_id = mf["matrix_id"]
                self.assertEqual(mf["expected_result"], matrix_by_id[matrix_id]["expected_result"])

    def test_full_enforcement_claims_have_schema_code_and_executable_bindings(self):
        for row in self.rows:
            if row["enforcement_status"] == "FULL":
                with self.subTest(row=row["id"]):
                    self.assertTrue(row["schema_paths"])
                    self.assertTrue(row["validator_functions"])
                    self.assertTrue(row["covered_by_invariants"] or row["fixture_ids"] or row["test_bindings"])
                    self.assertEqual(row["disposition"], "ENFORCED")

    def test_deferred_and_partial_items_are_not_promoted_to_full(self):
        for row in self.rows:
            if row["disposition"] == "INTENTIONALLY_DEFERRED":
                self.assertNotEqual(row["enforcement_status"], "FULL", row["id"])
                self.assertTrue(row["next_gate"], row["id"])
                self.assertTrue(row["limitations"], row["id"])
            if row["disposition"] == "PARTIALLY_ENFORCED":
                self.assertNotEqual(row["enforcement_status"], "FULL", row["id"])
                self.assertTrue(row["limitations"], row["id"])

    def test_gate_register_preserves_decoder_corpus_and_owner_separation(self):
        gates = {item["id"]: item for item in self.crosswalk["scope_gates"]}
        self.assertEqual(gates["GATE-DECODER-IMPLEMENTATION"]["status"], "NOT_STARTED")
        self.assertEqual(gates["GATE-GOLDEN-CORPUS"]["status"], "NOT_FROZEN")
        self.assertEqual(gates["GATE-OWNER-REVIEW"]["status"], "DEFERRED")
        self.assertEqual(gates["GATE-PE-VERIFIER-RE5-COMPILER"]["status"], "SEPARATE_GATES")
        self.assertEqual(self.crosswalk["owner_acceptance"], "PENDING")

    def test_disposition_counts_and_row_count_are_self_consistent(self):
        counts = {}
        for row in self.rows:
            counts[row["disposition"]] = counts.get(row["disposition"], 0) + 1
        self.assertEqual(counts, self.crosswalk["summary"]["disposition_counts"])
        self.assertEqual(len(self.rows), self.crosswalk["row_count"])
        self.assertEqual(len(self.rows), self.crosswalk["summary"]["high_level_requirement_rows"] + 45)


if __name__ == "__main__":
    unittest.main(verbosity=2)
