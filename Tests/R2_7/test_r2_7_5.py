"""R2.7.5 evidence-binding and discrepancy-closure regression suite."""
from __future__ import annotations

import csv
import hashlib
import json
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
R274_REGISTRY = ROOT / "Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Registry.json"
R274_REPORT = ROOT / "Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Reconciliation.md"
R274_TEST = ROOT / "Tests/R2_7/test_r2_7_4.py"
DECISION = ROOT / "Docs/H4.0-E.3.6.2-Decision-Record.json"
CROSSWALK = ROOT / "Docs/H4.0-E.3.6.2-R2.7.2-Architecture-Contract-Schema-Crosswalk.json"
REASON_REGISTRY = ROOT / "Docs/H4.0-E.3.6.2-R2.7.3-Canonical-Reason-Code-Registry.json"
TREE_SUMMARY = ROOT / "Evidence/H4.0/E3.6.1/E36.1-Source-Tree-Inventory.json"
TREE_INDEX = ROOT / "Evidence/H4.0/E3.6.1/R2.7.5/Recursive-Tree-Inventory-Index.json"
CURRENT_EVIDENCE = ROOT / "Evidence/H4.0/E3.6.1/R2.7.5/Current-Tracked-E3.6.1-Evidence-Snapshot.json"
CURRENT_EVIDENCE_CSV = ROOT / "Evidence/H4.0/E3.6.1/R2.7.5/Current-Tracked-E3.6.1-Evidence-SHA256.csv"
CHECKSUMS = ROOT / "Evidence/H4.0/E3.6.1/SHA256SUMS.txt"
TREE_ROOT = ROOT / "Evidence/H4.0/E3.6.1/R2.7.5"

def git_blob_bytes(path: Path) -> bytes:
    relative = path.relative_to(ROOT).as_posix()
    result = subprocess.run(
        ["git", "cat-file", "blob", f"HEAD:{relative}"],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode:
        raise AssertionError(f"cannot read canonical Git blob {relative}: {result.stderr.decode(errors='replace')}")
    return result.stdout

def git_blob_sha1(path: Path) -> str:
    relative = path.relative_to(ROOT).as_posix()
    result = subprocess.run(
        ["git", "rev-parse", f"HEAD:{relative}"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        raise AssertionError(f"cannot resolve HEAD:{relative}: {result.stderr}")
    return result.stdout.strip()

def load_json(path: Path) -> dict:
    return json.loads(git_blob_bytes(path).decode("utf-8", errors="strict"))

def read_csv_blob(path: Path) -> list[dict[str, str]]:
    import io
    text = git_blob_bytes(path).decode("utf-8", errors="strict")
    return list(csv.DictReader(io.StringIO(text, newline="")))

def parse_inventory(path: Path) -> tuple[list[tuple[str, str, str, str, str]], bytes]:
    raw = git_blob_bytes(path)
    text = raw.decode("utf-8", errors="strict")
    rows = []
    for number, line in enumerate(text.splitlines(), 1):
        fields = line.split("\t")
        if len(fields) != 5:
            raise AssertionError(f"{path.name}:{number}: expected five tab-separated fields")
        rows.append(tuple(fields))
    return rows, raw

class R275DiscrepancyClosureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = load_json(R274_REGISTRY)
        cls.snapshot = load_json(CURRENT_EVIDENCE)
        cls.sidecar = git_blob_bytes(CHECKSUMS).decode("utf-8", errors="strict")

    def test_both_r274_findings_are_closed_with_distinct_resolution_types(self):
        findings = {item["id"]: item for item in self.registry["discrepancy_register"]}
        self.assertEqual(set(findings), {"R274-D-001", "R274-D-002"})
        self.assertEqual(findings["R274-D-001"]["status"], "CLOSED")
        self.assertEqual(findings["R274-D-001"]["resolution_kind"], "FALSE_POSITIVE_CORRECTED_BY_CANONICAL_GIT_BLOB_REHASH")
        self.assertEqual(findings["R274-D-002"]["status"], "CLOSED")
        self.assertEqual(findings["R274-D-002"]["resolution_kind"], "RECONSTRUCTED_AND_REHASHED_TREE_MANIFEST_3_OF_3")

    def test_original_sidecar_is_preserved_and_all_eight_git_blob_hashes_match(self):
        entries = {}
        for line in self.sidecar.splitlines():
            if not line:
                continue
            digest, name = line.split(None, 1)
            self.assertNotIn(name, entries)
            entries[name] = digest
        self.assertEqual(len(entries), 8)
        matched = 0
        for name, expected in entries.items():
            path = ROOT / "Evidence/H4.0/E3.6.1" / name
            actual = hashlib.sha256(git_blob_bytes(path)).hexdigest()
            with self.subTest(file=name):
                self.assertEqual(actual, expected)
            matched += actual == expected
        self.assertEqual(matched, 8)

    def test_current_evidence_snapshot_is_consistent_and_does_not_claim_worktree_identity(self):
        reconciliation = self.snapshot["historical_manifest_reconciliation"]
        self.assertEqual(reconciliation["files_compared"], 8)
        self.assertEqual(reconciliation["matching"], 8)
        self.assertEqual(reconciliation["mismatching"], 0)
        self.assertEqual(reconciliation["result"], "ALL_EIGHT_HISTORICAL_SIDECAR_HASHES_MATCH_CANONICAL_GIT_BLOB_BYTES")
        self.assertTrue(reconciliation["canonical_git_blob_bytes_verified"])
        self.assertFalse(self.snapshot["entries"][-1]["historical_match"] is True)
        rows = read_csv_blob(CURRENT_EVIDENCE_CSV)
        self.assertEqual(len(rows), 9)
        self.assertEqual(sum(row["historical_match"] == "True" for row in rows), 8)

    def test_r274_report_no_longer_asserts_the_false_eight_mismatch_result(self):
        text = git_blob_bytes(R274_REPORT).decode("utf-8", errors="strict")
        self.assertIn("false positive", text.lower())
        self.assertIn("canonical Git blob", text)
        self.assertIn("8/8", text)
        self.assertNotIn("8/8 mismatch; R274-D-001 OPEN", text)

class R275RecursiveInventoryClosureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.index = load_json(TREE_INDEX)
        cls.historical = load_json(TREE_SUMMARY)
        cls.registry = load_json(R274_REGISTRY)

    def test_index_pins_exact_three_upstream_roots_and_full_response_status(self):
        self.assertEqual(self.index["schema"], "SHARNOU_E3_6_2_R2_7_5_RECURSIVE_TREE_INVENTORY_INDEX_V1")
        self.assertFalse(self.index["all_recursive_responses_truncated"])
        refs = {item["name"]: item for item in self.index["references"]}
        self.assertEqual(set(refs), {"iced-x86", "Zydis", "Zycore"})
        for item in self.index["references"]:
            self.assertFalse(item["api_truncated"])
            self.assertTrue(item["matched_historical_e3_6_1_digest"])
            self.assertRegex(item["commit_sha1"], r"^[0-9a-f]{40}$")
            self.assertRegex(item["root_tree_sha1"], r"^[0-9a-f]{40}$")
            self.assertRegex(item["manifest_sha256"], r"^[0-9a-f]{64}$")

    def test_every_recursive_inventory_manifest_recomputes_exact_historical_digest(self):
        historical = {row["name"]: row for row in self.historical["source_repositories"]}
        for entry in self.index["references"]:
            rows, raw = parse_inventory(ROOT / entry["manifest_path"])
            with self.subTest(reference=entry["name"]):
                self.assertEqual(hashlib.sha256(raw).hexdigest(), entry["manifest_sha256"])
                self.assertEqual(entry["manifest_sha256"], historical[entry["name"]]["tree_inventory_manifest_sha256"])
                self.assertEqual(len(rows), entry["entry_count"])
                paths = [row[0] for row in rows]
                self.assertEqual(paths, sorted(paths))
                self.assertEqual(len(paths), len(set(paths)))
                blob_count = sum(row[2] == "blob" for row in rows)
                tree_count = sum(row[2] == "tree" for row in rows)
                commit_count = sum(row[2] == "commit" for row in rows)
                blob_bytes = sum(int(row[3]) for row in rows if row[2] == "blob")
                self.assertEqual(blob_count, entry["blob_count"])
                self.assertEqual(tree_count, entry["tree_count"])
                self.assertEqual(commit_count, entry["submodule_gitlink_count"])
                self.assertEqual(blob_bytes, entry["tracked_blob_bytes"])
                for path, mode, kind, size, object_id in rows:
                    self.assertRegex(object_id, r"^[0-9a-f]{40}$")
                    self.assertTrue(path)
                    self.assertTrue(mode)
                    self.assertIn(kind, {"blob", "tree", "commit"})
                    if kind == "blob":
                        self.assertTrue(size.isdigit())
                    else:
                        self.assertEqual(size, "")

    def test_inventory_entry_counts_and_byte_totals_match_e3_6_1_summary(self):
        registry_inventory = self.registry["evidence_package"]["inventory_evidence"]
        self.assertEqual(registry_inventory["status"], "REGENERATED_AND_RECOMPUTED_IN_R2_7_5")
        self.assertTrue(registry_inventory["full_entry_manifest_retained"])
        self.assertEqual(len(registry_inventory["manifests"]), 3)
        for new, old in zip(self.index["references"], self.historical["source_repositories"]):
            self.assertEqual(new["name"], old["name"])
            self.assertEqual(new["commit_sha1"], old["commit_sha1"])
            self.assertEqual(new["root_tree_sha1"], old["root_tree_sha1"])
            self.assertEqual(new["entry_count"], old["recursive_entries"])
            self.assertEqual(new["tracked_blob_bytes"], old["tracked_blob_bytes"])

    def test_zydis_gitlink_is_retained_in_the_complete_manifest(self):
        zydis = next(x for x in self.index["references"] if x["name"] == "Zydis")
        zycore = next(x for x in self.index["references"] if x["name"] == "Zycore")
        rows, _ = parse_inventory(ROOT / zydis["manifest_path"])
        matches = [row for row in rows if row[0] == "dependencies/zycore"]
        self.assertEqual(len(matches), 1)
        self.assertEqual(matches[0][1], "160000")
        self.assertEqual(matches[0][2], "commit")
        self.assertEqual(matches[0][4], zycore["commit_sha1"])

class R275CrossArtifactBindingTests(unittest.TestCase):
    def test_r272_and_r273_source_blob_claims_match_the_current_checkout(self):
        crosswalk = load_json(CROSSWALK)
        reason_registry = load_json(REASON_REGISTRY)
        for section_name, entries in (
            ("R2.7.2", crosswalk["source_artifacts"]),
            ("R2.7.3", reason_registry["sources"]),
        ):
            for item in entries:
                path = ROOT / item["path"]
                with self.subTest(section=section_name, path=item["path"]):
                    self.assertTrue(path.is_file(), item["path"])
                    self.assertEqual(git_blob_sha1(path), item["git_blob_sha1"])

    def test_cross_artifact_registries_keep_all_frozen_r26_rows_and_invariants(self):
        crosswalk = load_json(CROSSWALK)
        reason_registry = load_json(REASON_REGISTRY)
        self.assertEqual(crosswalk["row_count"], len(crosswalk["rows"]))
        self.assertEqual(crosswalk["summary"]["can_invariant_rows"], 45)
        self.assertEqual(reason_registry["coverage_summary"]["general_fixture_rows"], 54)
        self.assertEqual(reason_registry["coverage_summary"]["can_fixture_rows"], 45)
        self.assertEqual(reason_registry["coverage_summary"]["codes_without_test_method_reference"], [])

    def test_decision_record_and_r274_registry_are_consistent_about_closure(self):
        decision = load_json(DECISION)
        r275 = decision.get("r2_7_5", {})
        self.assertEqual(r275.get("r274_d_001"), "CLOSED_FALSE_POSITIVE_CANONICAL_GIT_BLOB_SHA256_MATCH_8_OF_8")
        self.assertEqual(r275.get("r274_d_002"), "CLOSED_TREE_INVENTORY_MANIFESTS_REBUILT_3_OF_3")
        self.assertEqual(r275.get("full_r2_7"), "INCOMPLETE")

    def test_full_r27_and_native_decoder_gate_are_not_promoted(self):
        decision = load_json(DECISION)
        scope = decision["scope"]
        self.assertFalse(scope["decoder_source_changes"])
        self.assertFalse(scope["vector_corpus_frozen"])
        self.assertFalse(scope["native_build"])
        self.assertFalse(scope["decoder_execution"])
        self.assertFalse(scope["pe_verifier_changed"])
        self.assertFalse(scope["re5_authorized"])
        self.assertFalse(scope["promotion_authorized"])
        self.assertFalse(scope["merge_authorized"])
        self.assertEqual(decision.get("r2_7_5", {}).get("owner_acceptance"), "PENDING")
        self.assertFalse(decision.get("r2_7_5", {}).get("merge_authorized"))
        self.assertFalse(decision.get("r2_7_5", {}).get("default_branch_updated"))
        self.assertEqual(decision.get("r2_7_5", {}).get("full_r2_7"), "INCOMPLETE")

class R275EvidenceWriterTests(unittest.TestCase):
    def test_writer_is_committed_and_uses_exact_head_and_git_blob_byte_domains(self):
        path = ROOT / "Tools/R2_7/write_evidence_binding.py"
        source = git_blob_bytes(path).decode("utf-8", errors="strict")
        self.assertIn('git("rev-parse", "HEAD")', source)
        self.assertIn('git("cat-file", "blob", f"HEAD:{relative}")', source)
        self.assertIn('git("hash-object", f"--path={relative}", relative)', source)
        self.assertIn("GITHUB_RUN_ATTEMPT", source)
        self.assertIn("source_binding", source)
        self.assertIn("workflow_run", source)
        self.assertNotIn("requests.", source)

    def test_writer_summary_requires_all_test_and_encoding_evidence(self):
        source = git_blob_bytes(ROOT / "Tools/R2_7/write_evidence_binding.py").decode("utf-8", errors="strict")
        for expected in ("R2.6 expected frozen 170-test baseline", "R2.7 combined regression count", "Stage 7A final test result", "source encoding regression inventory"):
            self.assertIn(expected, source)

if __name__ == "__main__":
    unittest.main(verbosity=2)
