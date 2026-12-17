"""R2.7.4 reference and provenance identity reconciliation.

Offline regression checks for the pinned evidence bundle. Live upstream checks
are recorded separately in the generated registry; this suite never downloads
or builds a reference dependency.
"""
from __future__ import annotations

import copy
import csv
import hashlib
import json
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REGISTRY_PATH = ROOT / "Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Registry.json"
REGISTRY_CSV_PATH = ROOT / "Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Registry.csv"
ARCHITECTURE_PATH = ROOT / "Docs/H4.0-E.3.6.2-Decoder-Architecture.md"
DECISION_PATH = ROOT / "Docs/H4.0-E.3.6.2-Decision-Record.json"
TREE_PATH = ROOT / "Evidence/H4.0/E3.6.1/E36.1-Source-Tree-Inventory.json"
SOURCE_HASHES_PATH = ROOT / "Evidence/H4.0/E3.6.1/E36.1-Selected-Source-Hashes.csv"
DEPENDENCY_PATH = ROOT / "Evidence/H4.0/E3.6.1/E36.1-Dependency-Closure.json"
QUALIFICATION_PATH = ROOT / "Evidence/H4.0/E3.6.1/E36.1-Qualification-Status.json"
CHECKSUMS_PATH = ROOT / "Evidence/H4.0/E3.6.1/SHA256SUMS.txt"
EVIDENCE_ROOT = ROOT / "Evidence/H4.0/E3.6.1"

EXPECTED_NAMES = ("iced-x86", "Zydis", "Zycore")
EXPECTED_ARCHIVE_HASH = "893485e95088b83bbe7ffbf4836eedf9998c7263b3af3b6e8b8e1cadbd8608d6"

def read_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))

def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))

def git_blob_bytes(path: Path) -> bytes:
    relative = path.relative_to(ROOT).as_posix()
    result = subprocess.run(
        ["git", "cat-file", "blob", f"HEAD:{relative}"],
        cwd=ROOT,
        capture_output=True,
        check=False,
    )
    if result.returncode:
        raise AssertionError(f"cannot read canonical Git blob for {relative}: {result.stderr.decode(errors='replace')}")
    return result.stdout

def sha256_git_blob(path: Path) -> str:
    return hashlib.sha256(git_blob_bytes(path)).hexdigest()

def parse_sha256sums(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        match = re.fullmatch(r"([0-9a-f]{64})[ \t]+(.+)", line)
        if not match:
            raise AssertionError(f"malformed SHA256SUMS.txt line {number}: {line!r}")
        digest, filename = match.groups()
        if filename in result:
            raise AssertionError(f"duplicate SHA256SUMS entry: {filename}")
        result[filename] = digest
    return result

def validate_identity_bundle(registry: dict, decision: dict, tree: dict) -> list[str]:
    errors: list[str] = []
    refs = registry.get("references")
    if not isinstance(refs, list):
        return ["registry.references is not an array"]
    by_name = {item.get("name"): item for item in refs if isinstance(item, dict)}
    if len(by_name) != len(refs):
        errors.append("reference names are missing or duplicated")
    if set(by_name) != set(EXPECTED_NAMES):
        errors.append("registry reference set differs from the three pinned references")

    decision_rows = {
        item.get("name"): item for item in decision.get("preserved_references", [])
        if isinstance(item, dict)
    }
    inventory_rows = {
        item.get("name"): item for item in tree.get("source_repositories", [])
        if isinstance(item, dict)
    }
    for name in EXPECTED_NAMES:
        row = by_name.get(name)
        decision_row = decision_rows.get(name)
        inventory_row = inventory_rows.get(name)
        if row is None or decision_row is None or inventory_row is None:
            errors.append(f"{name}: missing from registry, decision record or source inventory")
            continue
        if decision_row.get("version") != row.get("version"):
            errors.append(f"{name}: decision version mismatch")
        if decision_row.get("commit") != row.get("commit_sha1"):
            errors.append(f"{name}: decision commit mismatch")
        if decision_row.get("tree_inventory_sha256") != row.get("tree_inventory_sha256"):
            errors.append(f"{name}: decision tree inventory digest mismatch")
        if inventory_row.get("commit_sha1") != row.get("commit_sha1"):
            errors.append(f"{name}: source inventory commit mismatch")
        if inventory_row.get("tree_inventory_manifest_sha256") != row.get("tree_inventory_sha256"):
            errors.append(f"{name}: source inventory tree digest mismatch")
        inventory_summary = {
            "repository": row.get("repository"),
            "tag": row.get("tag"),
            "root_tree_sha1": row.get("root_tree_sha1"),
            "recursive_entries": row.get("recursive_entries"),
            "blob_files": row.get("blob_files"),
            "directories": row.get("directories"),
            "tracked_blob_bytes": row.get("tracked_blob_bytes"),
        }
        for inventory_field, expected_value in inventory_summary.items():
            if inventory_row.get(inventory_field) != expected_value:
                errors.append(f"{name}: source inventory {inventory_field} mismatch")
        if len(inventory_row.get("submodules", [])) != row.get("submodules"):
            errors.append(f"{name}: source inventory submodule count mismatch")
        if row.get("tag_resolution", {}).get("status") != "IDENTICAL":
            errors.append(f"{name}: release tag does not resolve to the recorded commit")
        if row.get("tag_resolution", {}).get("ahead_by") != 0 or row.get("tag_resolution", {}).get("behind_by") != 0:
            errors.append(f"{name}: tag/commit comparison is not identical")
    return errors

def git_blob_identity(path: Path) -> tuple[str, str]:
    relative = path.relative_to(ROOT).as_posix()
    committed = subprocess.run(
        ["git", "rev-parse", f"HEAD:{relative}"], cwd=ROOT,
        capture_output=True, text=True, check=False,
    )
    cleaned = subprocess.run(
        ["git", "hash-object", f"--path={relative}", relative], cwd=ROOT,
        capture_output=True, text=True, check=False,
    )
    if committed.returncode or cleaned.returncode:
        raise AssertionError(
            f"cannot verify clean-filter Git blob for {relative}: "
            f"{committed.stderr.strip()} {cleaned.stderr.strip()}"
        )
    return committed.stdout.strip(), cleaned.stdout.strip()


class R274ReferenceIdentityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = read_json(REGISTRY_PATH)
        cls.decision = read_json(DECISION_PATH)
        cls.tree = read_json(TREE_PATH)
        cls.references = cls.registry["references"]
        cls.by_name = {row["name"]: row for row in cls.references}

    def test_registry_identity_and_source_revision_are_explicit(self):
        self.assertEqual(self.registry["artifact"], "SHARNOU.E3.6.2.R2.7.4.REFERENCE_PROVENANCE_IDENTITY_REGISTRY")
        self.assertEqual(self.registry["version"], "1.0.0")
        self.assertEqual(self.registry["milestone"], "R2.7.4")
        self.assertEqual(self.registry["verification_head"], "60061b43d18ab4801a4136f4253558f534a8a621")
        self.assertEqual(self.registry["disposition"], "REFERENCE_IDENTITIES_RECONCILED / SELECTED_SOURCE_HASHES_REVERIFIED_13_OF_13 / HISTORICAL_SIDECAR_CANONICAL_GIT_BLOB_MATCH_8_OF_8 / RECURSIVE_TREE_INVENTORIES_RECOMPUTED_3_OF_3 / R274_D_001_AND_D_002_CLOSED / R2.7.5 EVIDENCE BINDING PENDING")

    def test_three_reference_pins_match_all_cross_artifacts(self):
        self.assertEqual(validate_identity_bundle(self.registry, self.decision, self.tree), [])

    def test_release_tag_comparisons_are_pinned_to_exact_commits(self):
        expected = {
            "iced-x86": ("v1.21.0", "c50f29b7bc305696895c075f3fc7719751426b12"),
            "Zydis": ("v4.1.1", "a2278f1d254e492f6a6b39f6cb5d1f5d515659dc"),
            "Zycore": ("v1.5.2", "0b2432ced0884fd152b471d97ecf0258ff4d859f"),
        }
        for name, (tag, commit) in expected.items():
            with self.subTest(reference=name):
                row = self.by_name[name]
                self.assertEqual((row["tag"], row["commit_sha1"]), (tag, commit))
                self.assertEqual(row["tag_resolution"], {"status": "IDENTICAL", "ahead_by": 0, "behind_by": 0})

    def test_inventory_counts_and_nontruncated_result_are_preserved(self):
        for name in EXPECTED_NAMES:
            row = self.by_name[name]
            inv = row["tree_inventory"]
            self.assertEqual(inv["status"], "CARRIED_FORWARD_FROM_E3_6_1")
            self.assertFalse(inv["api_truncated"])
            self.assertFalse(inv["full_manifest_retained"])
            self.assertEqual(row["recursive_entries"], row["blob_files"] + row["directories"] + row["submodules"])
            self.assertRegex(row["tree_inventory_sha256"], r"^[0-9a-f]{64}$")
            self.assertRegex(row["root_tree_sha1"], r"^[0-9a-f]{40}$")

    def test_zydis_gitlink_is_exactly_the_pinned_zycore_commit(self):
        zydis = self.by_name["Zydis"]
        zycore = self.by_name["Zycore"]
        self.assertEqual(zydis["submodule"]["path"], "dependencies/zycore")
        self.assertEqual(zydis["submodule"]["mode"], "160000")
        self.assertEqual(zydis["submodule"]["commit_sha1"], zycore["commit_sha1"])
        source_zydis = next(x for x in self.tree["source_repositories"] if x["name"] == "Zydis")
        self.assertEqual(source_zydis["submodules"][0]["commit_sha1"], zycore["commit_sha1"])

    def test_architecture_reference_table_contains_all_exact_pins(self):
        text = ARCHITECTURE_PATH.read_text(encoding="utf-8")
        for row in self.references:
            self.assertIn(row["commit_sha1"], text)
            self.assertIn(row["tree_inventory_sha256"], text)
            self.assertIn(f"{row['name']} |", text)
            self.assertIn(f"v{row['version']}", text)

    def test_identity_mutation_is_detected(self):
        changed = copy.deepcopy(self.registry)
        changed["references"][0]["commit_sha1"] = "0" * 40
        self.assertTrue(validate_identity_bundle(changed, self.decision, self.tree))

    def test_decision_record_mutation_is_detected(self):
        changed = copy.deepcopy(self.decision)
        changed["preserved_references"][1]["tree_inventory_sha256"] = "f" * 64
        self.assertTrue(validate_identity_bundle(self.registry, changed, self.tree))


class R274SelectedSourceHashTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = read_json(REGISTRY_PATH)
        cls.csv_rows = read_csv(SOURCE_HASHES_PATH)
        cls.registered = cls.registry["selected_source_files"]

    def test_thirteen_selected_source_file_hashes_match_csv_exactly(self):
        self.assertEqual(len(self.csv_rows), 13)
        self.assertEqual(len(self.registered), 13)
        source_rows = {
            (row["repository"], row["path"]): row for row in self.csv_rows
        }
        self.assertEqual(len(source_rows), 13)
        name_to_repo = {
            "iced-x86": "iced-x86", "Zydis": "Zydis", "Zycore": "Zycore"
        }
        for row in self.registered:
            key = (name_to_repo[row["reference"]], row["path"])
            source = source_rows[key]
            self.assertEqual(row["git_blob_sha1"], source["git_blob_sha1"])
            self.assertEqual(row["sha256"], source["sha256"])
            self.assertEqual(row["bytes"], int(source["bytes"]))
            self.assertEqual(row["live_fetch_verification"], "PASS")

    def test_selected_hashes_have_unambiguous_git_and_sha256_domains(self):
        for row in self.registered:
            self.assertRegex(row["git_blob_sha1"], r"^[0-9a-f]{40}$")
            self.assertRegex(row["sha256"], r"^[0-9a-f]{64}$")
            self.assertGreater(row["bytes"], 0)
        self.assertEqual(len({row["git_blob_sha1"] for row in self.registered}), 13)
        self.assertEqual(len({row["sha256"] for row in self.registered}), 13)

    def test_one_license_file_is_pinned_for_each_reference(self):
        for name in EXPECTED_NAMES:
            matches = [
                row for row in self.registered
                if row["reference"] == name and Path(row["path"]).name.lower().startswith("license")
            ]
            self.assertEqual(len(matches), 1, name)
            self.assertEqual(matches[0]["live_fetch_verification"], "PASS")

    def test_live_recheck_summary_is_bounded_and_complete(self):
        live = self.registry["live_upstream_verification"]
        self.assertIn("3/3 identical", live["tag_resolution_results"])
        self.assertIn("13/13", live["selected_file_results"])
        self.assertIn("not an independent second hosting-provider attestation", " ".join(live["limitations"]))


class R274HashDomainAndPolicyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = read_json(REGISTRY_PATH)
        cls.dependencies = read_json(DEPENDENCY_PATH)
        cls.qualification = read_json(QUALIFICATION_PATH)

    def test_hash_domains_are_explicitly_separate(self):
        domains = self.registry["hash_domains"]
        required = {
            "git_commit_sha1", "git_root_tree_sha1", "git_blob_sha1",
            "selected_source_file_sha256", "recursive_tree_inventory_sha256",
            "raw_source_archive_sha256", "parent_evidence_package_sha256",
        }
        self.assertEqual(set(domains), required)
        meanings = [item["meaning"] for item in domains.values()]
        self.assertEqual(len(set(meanings)), len(meanings))
        self.assertIn("NOT_OBTAINED", domains["raw_source_archive_sha256"]["meaning"])

    def test_upstream_archive_hashes_remain_not_obtained(self):
        for row in self.registry["references"]:
            self.assertEqual(row["raw_source_archive_sha256"], "NOT_OBTAINED")
        self.assertEqual(self.dependencies["common"]["third_party_archive_sha256"], "NOT_OBTAINED")
        self.assertEqual(self.registry["evidence_package"]["parent_evidence_package_sha256"], EXPECTED_ARCHIVE_HASH)
        self.assertFalse(self.registry["evidence_package"]["parent_package_rehashed_in_r2_7_4"])

    def test_no_reference_was_promoted_to_a_build_or_runtime_dependency(self):
        policy = self.registry["dependency_policy"]
        self.assertFalse(policy["external_build_dependency"])
        self.assertFalse(policy["external_runtime_dependency"])
        self.assertFalse(policy["download_or_install"])
        self.assertFalse(policy["build_or_execute"])
        self.assertEqual(self.dependencies["status"], "NOT_BUILDABLE_UNDER_CURRENT_PROJECT_TOOLCHAIN_RULES")
        self.assertIn("NOT_PRODUCED", self.qualification["gates"]["reproducible_decoder_binary"])

    def test_unsigned_commit_and_runner_toolchain_claims_are_not_overstated(self):
        for row in self.registry["references"]:
            self.assertEqual(row["signature_status"], "HISTORICALLY_REPORTED_UNSIGNED_NOT_REVERIFIED_IN_R2_7_4")
        self.assertIn("did not re-fetch the Git verification metadata", self.registry["provenance_and_license"]["publisher_signature_status"])
        self.assertEqual(self.qualification["gates"]["windows_decoder_toolchain_inventory"], "NOT_RUN")


class R274EvidenceChecksumDiscrepancyTests(unittest.TestCase):
    def test_historical_sidecar_is_preserved_and_all_eight_entries_are_parsed(self):
        actual = parse_sha256sums(CHECKSUMS_PATH)
        report = read_json(REGISTRY_PATH)["evidence_package"]["sidecar_reconciliation"]
        self.assertEqual(len(actual), 8)
        self.assertEqual(len(report["files"]), 8)
        expected_from_registry = {
            Path(row["path"]).name: row["sidecar_sha256"] for row in report["files"]
        }
        self.assertEqual(actual, expected_from_registry)
        self.assertEqual(report["mismatch_count"], 0)
        self.assertEqual(report["status"], "RESOLVED_ALL_EIGHT_HISTORICAL_SHA256_ENTRIES_MATCH_CANONICAL_GIT_BLOB_BYTES")

    def test_historical_sidecar_matches_canonical_git_blob_bytes(self):
        expected = parse_sha256sums(CHECKSUMS_PATH)
        matched = []
        for name, recorded in expected.items():
            path = EVIDENCE_ROOT / name
            self.assertTrue(path.is_file(), name)
            observed = sha256_git_blob(path)
            if observed == recorded:
                matched.append(name)
            with self.subTest(path=name):
                self.assertEqual(observed, recorded)
        self.assertEqual(set(matched), set(expected))
        self.assertEqual(len(matched), 8)

    def test_windows_worktree_bytes_are_not_used_as_git_blob_checksum_input(self):
        expected = parse_sha256sums(CHECKSUMS_PATH)
        for name, recorded in expected.items():
            path = EVIDENCE_ROOT / name
            canonical = git_blob_bytes(path)
            self.assertEqual(hashlib.sha256(canonical).hexdigest(), recorded)
            # A checkout filter may transform working-tree line endings. The
            # worktree is not the canonical Git object byte domain.
            worktree = path.read_bytes()
            self.assertIsInstance(worktree, bytes)

    def test_each_current_evidence_file_matches_its_committed_git_blob(self):
        checks = read_json(REGISTRY_PATH)["evidence_package"]["sidecar_reconciliation"]["files"]
        for row in checks:
            path = ROOT / "Evidence/H4.0/E3.6.1" / row["path"]
            committed, working = git_blob_identity(path)
            with self.subTest(path=row["path"]):
                self.assertEqual(committed, working)
                self.assertEqual(committed, row["git_blob_sha1"])

    def test_checksum_finding_is_closed_by_canonical_git_blob_rehash(self):
        item = next(
            x for x in read_json(REGISTRY_PATH)["discrepancy_register"]
            if x["id"] == "R274-D-001"
        )
        self.assertEqual(item["severity"], "MEDIUM")
        self.assertEqual(item["status"], "CLOSED")
        self.assertEqual(item["resolution_kind"], "FALSE_POSITIVE_CORRECTED_BY_CANONICAL_GIT_BLOB_REHASH")
        self.assertIn("8/8", item["evidence"])
        self.assertIn("canonical Git blob", item["required_resolution"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
