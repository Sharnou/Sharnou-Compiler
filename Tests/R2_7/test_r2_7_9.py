"""R2.7.10 — Intel A3.4.1-B cover, revision and publication metadata invariants."""
from __future__ import annotations

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REGISTER_PATH = ROOT / "Docs/H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json"
REPORT_PATH = ROOT / "Docs/H4.0-E.3.6.3-A3.4.1-B-Cover-Revision-Publication-Metadata-Audit.md"

EXPECTED = {
    "336345": ("022US", "March 2024", 53, 609935, "849a1ed015ad40cffa3d2386f2d3d300ac28bf57a770b35efe2d0595b7a5a893"),
    "336562": ("007", "October 2020", 29, 416464, "6157f50416039766277e98240ea0d4b73de6f2b3ba5e0a5d323f140b5ef943b9"),
    "337346": ("008", "November 2025", 64, 927149, "454ba48aa5b74f63764e38f17c82bbc6ad2acb621304ba1b41655a1846d5e5f4"),
    "338848": ("028", "October 2023", 44, 937133, "49ba22ce4851f6c44245ea94e7ee3273bb447f0ba34c0238c5d71eb6e39f1940"),
    "338854": ("019US", "May 2023", 64, 808550, "377d245e9d9be1cd053b2de3752f6063f2bde3f4e90e0a72a36e8496d3541a86"),
    "612204": ("003", "June 2021", 25, 372146, "cec441aae8abfe46a546b2336293ab5b3e6de6440d653e0baade2cddfe02aea6"),
    "634542": ("0.5", "January 2021", 15, 340382, "520cf9fc0ffb32d5d8019cbcbc7b002f1a1c8e1446a999790f7dad1623d12364"),
    "634808": ("012", "April 2023", 23, 401051, "7e28cacfd053acaf1ec4e007702f09e1aa449d2bc6c945908160765d439c9c33"),
    "634897": ("015US", "April 2023", 20, 281166, "118eaed01bd0711a1e8a45b32759575e4aa147d2b680f925e68e409a027d4095"),
    "637780": ("026US", "March 2026", 60, 720987, "b7bdf798371941505dad79d190d90995cd20872437cddf74ef0e18591549f8d3"),
    "709192": ("004US", "May 2023", 20, 450259, "95d659150849ee3fae1a92cde94195305072aa926585abdc52e64e05dc9ed6b4"),
    "764616": ("004", "January 2025", 18, 315112, "4e50a4974c47b0f11122524dfc60f87b535c2b74ce00211bc8375b4245ae8e54"),
}


def load_register() -> dict:
    return json.loads(REGISTER_PATH.read_text(encoding="utf-8"))


class R2710IntelCoverRevisionAuditTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.register = load_register()
        cls.discovery = cls.register["intel"]["specification_update_discovery"]
        cls.pins = {item["document_id"]: item for item in cls.discovery["additional_successful_byte_pins"]}

    def test_exact_twelve_candidate_inventory_has_unique_source_identities(self) -> None:
        self.assertEqual(set(self.pins), set(EXPECTED))
        self.assertEqual(len(self.pins), 12)
        audit = self.discovery["cover_revision_audit"]
        self.assertEqual(audit["status"], "COMPLETE_FOR_ALL_12_NEWLY_PINNED_CANDIDATES")
        self.assertEqual(audit["audited_candidate_count"], 12)
        self.assertEqual(audit["expected_candidate_count"], 12)
        self.assertTrue(audit["byte_identity_reused_from_a3_4_1"])
        self.assertEqual(audit["new_pdf_downloads_or_hash_changes"], 0)

    def test_cover_revision_date_page_count_and_prior_byte_identity_match_expected_records(self) -> None:
        for document_id, (revision, date, page_count, byte_length, digest) in EXPECTED.items():
            with self.subTest(document_id=document_id):
                pin = self.pins[document_id]
                audit = pin["cover_revision_audit"]
                self.assertEqual(pin["revision"], revision)
                self.assertEqual(pin["publication_date"], date)
                self.assertEqual(pin["pdf_page_count"], page_count)
                self.assertEqual(pin["byte_length"], byte_length)
                self.assertEqual(pin["sha256"], digest)
                self.assertEqual(audit["printed_revision"], revision)
                self.assertEqual(audit["printed_publication_date"], date)
                self.assertEqual(audit["pdf_page_count"], page_count)
                self.assertEqual(audit["source_pin_byte_length"], byte_length)
                self.assertEqual(audit["source_pin_sha256"], digest)
                self.assertEqual(audit["cover_pdf_page_number"], 1)
                self.assertGreaterEqual(audit["revision_history_pdf_page_number"], 4)
                self.assertTrue(audit["first_acquisition_and_independent_reverification_unchanged"])

    def test_typed_filename_and_document_number_revision_nuances_are_not_collapsed(self) -> None:
        addendum = self.pins["612204"]["cover_revision_audit"]
        self.assertEqual(addendum["printed_document_number"], "612204-003")
        self.assertEqual(addendum["printed_revision"], "003")
        self.assertEqual(addendum["status"], "CONTENT_IDENTITY_VERIFIED_FILENAME_ALIAS_MISMATCH")
        self.assertIn("612204-002", addendum["identity_note"])
        self.assertIn("not the controlling revision", addendum["identity_note"])

        jasper_lake = self.pins["634542"]["cover_revision_audit"]
        self.assertEqual(jasper_lake["printed_document_number"], "634542-001")
        self.assertEqual(jasper_lake["printed_revision"], "0.5")
        self.assertEqual(jasper_lake["status"], "COVER_AND_HISTORY_MATCHED_DISTINCT_DOCUMENT_NUMBER_AND_REVISION")
        self.assertIn("not the revision", jasper_lake["identity_note"])

    def test_pdf_and_printed_pagination_are_both_recorded_where_different(self) -> None:
        document = self.pins["709192"]["cover_revision_audit"]
        self.assertEqual(document["revision_history_pdf_page_number"], 4)
        self.assertEqual(document["revision_history_printed_page_number"], 1)
        self.assertEqual(document["status"], "COVER_AND_HISTORY_MATCHED_PDF_PAGE_DISTINCT_FROM_PRINTED_PAGE")
        for document_id, pin in self.pins.items():
            with self.subTest(document_id=document_id):
                audit = pin["cover_revision_audit"]
                self.assertTrue(audit["revision_history_current_entry"])
                self.assertIn("exact byte-pinned PDF", audit["audit_method"])

    def test_source_scope_and_corpus_freeze_remain_fail_closed(self) -> None:
        audit = self.discovery["cover_revision_audit"]
        self.assertFalse(audit["reviewer_scope"]["owner_approval_required"])
        self.assertFalse(audit["reviewer_scope"]["owner_approval_claimed"])
        self.assertEqual(audit["reviewer_scope"]["second_human_review"], "NOT_PERFORMED_NOT_CLAIMED")
        self.assertFalse(self.register["global_byte_status"]["corpus_frozen"])
        self.assertEqual(self.register["global_byte_status"]["corpus_vectors_derived"], 0)
        self.assertEqual(len(self.discovery["blocked_candidates"]), 20)
        self.assertFalse(self.discovery["current_result"]["source_set_complete"])
        self.assertIn("Cover, Revision", REPORT_PATH.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
