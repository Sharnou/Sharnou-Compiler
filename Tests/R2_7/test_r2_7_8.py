"""R2.7.9 — deterministic Intel A3.4 candidate-census invariants."""
from __future__ import annotations

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CENSUS_PATH = ROOT / "Docs/H4.0-E.3.6.3-A3.4.0-Intel-Microcode-Release-Note-Candidate-Census.json"
REGISTER_PATH = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


class R279IntelCandidateCensusTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.census = load_json(CENSUS_PATH)
        cls.register = load_json(REGISTER_PATH)

    def test_discovery_snapshot_is_pinned_to_exact_intel_commit_and_blob(self) -> None:
        source = self.census["source_snapshot"]
        self.assertEqual(source["repository"], "intel/Intel-Linux-Processor-Microcode-Data-Files")
        self.assertEqual(source["path"], "releasenote.md")
        self.assertEqual(source["upstream_commit"], "d71fe4e2f0f70a49ebbac7f2c7e915f181361974")
        self.assertEqual(source["git_blob_sha1"], "7b6882a7c0abb5540863657d80704cdeb680edd6")
        self.assertEqual(source["git_blob_bytes"], 157503)
        self.assertEqual(source["release_section_count"], 43)
        self.assertEqual(source["newest_release_tag"], "20261110")
        self.assertEqual(source["oldest_release_tag"], "20190312")
        self.assertEqual(len(source["release_tags"]), 43)

    def test_all_35_linked_document_ids_are_unique_official_candidates(self) -> None:
        candidates = self.census["linked_documents"]
        ids = [item["document_number"] for item in candidates]
        self.assertEqual(len(candidates), 35)
        self.assertEqual(ids, sorted(ids, key=int))
        self.assertEqual(len(ids), len(set(ids)))
        for item in candidates:
            with self.subTest(document_number=item["document_number"]):
                self.assertRegex(item["document_number"], r"^\d{6}$")
                self.assertTrue(item["canonical_acquisition_url"].startswith(
                    "https://cdrdv2-public.intel.com/v1/dl/getContent/"
                ))
                self.assertTrue(item["canonical_acquisition_url"].endswith(item["document_number"]))
                self.assertGreaterEqual(item["reference_count"], 1)
                self.assertTrue(item["release_tags"])
                self.assertTrue(set(item["release_tags"]).issubset(
                    set(self.census["source_snapshot"]["release_tags"])
                ))

    def test_latest_release_references_nine_distinct_document_ids(self) -> None:
        expected = {
            "740518", "772415", "793902", "914196", "869992",
            "820922", "835486", "917802", "843306",
        }
        actual = {
            item["document_number"]
            for item in self.census["linked_documents"]
            if "20261110" in item["release_tags"]
        }
        self.assertEqual(actual, expected)

    def test_existing_three_seed_pins_match_the_applicability_register(self) -> None:
        candidates = {item["document_number"]: item for item in self.census["linked_documents"]}
        source_candidates = {
            item["document_number"]: item
            for item in self.register["source_discovery"]["candidates"]
        }
        for document_id in ("682436", "792254", "834774"):
            with self.subTest(document_id=document_id):
                candidate = candidates[document_id]
                pinned = candidate["existing_seed_pin"]
                source = source_candidates[document_id]
                self.assertEqual(candidate["status"], "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED")
                self.assertEqual(pinned["sha256"], source["raw_pdf_sha256"])
                self.assertEqual(pinned["byte_length"], source["byte_length"])
        self.assertEqual(self.census["census"]["remaining_linked_documents_not_yet_byte_pinned"], 32)

    def test_legacy_and_unlinked_references_are_preserved_as_open_reconciliation_items(self) -> None:
        self.assertEqual(len(self.census["legacy_external_references"]), 11)
        self.assertEqual(len(self.census["unlinked_text_candidates"]), 1)
        unlinked = self.census["unlinked_text_candidates"][0]
        self.assertIn("Core Series 2", unlinked["title"])
        self.assertTrue(unlinked["reconciliation_status"].startswith("UNLINKED_"))
        self.assertFalse(self.census["census"]["edc_catalog_exhaustive"])
        self.assertFalse(self.census["census"]["complete_intel_product_update_catalog_proven"])

    def test_evidence_writer_schema_names_the_combined_r27_9_suite(self) -> None:
        writer = (ROOT / "Tools/R2_7/write_evidence_binding.py").read_text(encoding="utf-8")
        self.assertIn('"R2.7.1_through_R2.7.10": r27', writer)
        self.assertIn("R2.7.1-R2.7.10 tests:", writer)
        self.assertNotIn('"R2.7.1_through_R2.7.8": r27', writer)

    def test_no_owner_approval_or_personal_product_sku_is_inferred(self) -> None:
        policy = self.census["governing_policy"]
        self.assertFalse(policy["owner_approval_required"])
        self.assertFalse(policy["owner_approval_claimed"])
        self.assertFalse(policy["product_sku_selected"])
        self.assertEqual(self.census["status"],
            "EXACT_HEAD_WINDOWS_QUALIFIED_CENSUS_SNAPSHOT_FULL_INTEL_EDC_CATALOG_CLOSURE_NOT_PROVEN")
        self.assertFalse(self.census["existing_a3_3_boundary"]["corpus_frozen"])
        self.assertEqual(self.census["existing_a3_3_boundary"]["vectors_derived"], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
