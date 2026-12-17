import copy
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools" / "E3_6_5_1"))
from source_eligibility import validate_audit


class SourceEligibilityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.audit = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json")
            .read_text(encoding="utf-8")
        )

    def test_current_audit_is_structurally_valid_and_fail_closed(self):
        self.assertEqual(validate_audit(self.audit), [])
        self.assertEqual(self.audit["normative_corpus_allowlist"], [])
        self.assertEqual(self.audit["governance"]["normative_vector_count"], 0)

    def test_unexpected_top_level_field_is_rejected(self):
        changed = copy.deepcopy(self.audit)
        changed["surprise"] = True
        self.assertTrue(any("unexpected top-level keys" in e for e in validate_audit(changed)))

    def test_duplicate_source_ids_are_rejected(self):
        changed = copy.deepcopy(self.audit)
        changed["sources"].append(copy.deepcopy(changed["sources"][0]))
        self.assertTrue(any("duplicate source id" in e for e in validate_audit(changed)))

    def test_unknown_status_is_rejected(self):
        changed = copy.deepcopy(self.audit)
        changed["sources"][0]["status"] = "MAYBE"
        self.assertTrue(any("status is invalid" in e for e in validate_audit(changed)))

    def test_incomplete_activity_matrix_is_rejected(self):
        changed = copy.deepcopy(self.audit)
        del changed["sources"][0]["activity_decisions"]["ci_processing"]
        self.assertTrue(any("closed activity set" in e for e in validate_audit(changed)))

    def test_unknown_allowlist_source_is_rejected(self):
        changed = copy.deepcopy(self.audit)
        changed["normative_corpus_allowlist"] = ["not-in-register"]
        self.assertTrue(any("unknown source" in e for e in validate_audit(changed)))

    def test_curated_dataset_cannot_be_promoted_to_normative(self):
        changed = copy.deepcopy(self.audit)
        source = next(s for s in changed["sources"] if s["id"] == "isa-database-x86")
        source["status"] = "ELIGIBLE"
        changed["normative_corpus_allowlist"] = [source["id"]]
        errors = validate_audit(changed)
        self.assertTrue(any("source class is not normative_specification" in e for e in errors))
        self.assertTrue(any("raw_content_sha256 is not a verified SHA-256" in e for e in errors))

    def test_unverified_license_and_notice_metadata_block_admission(self):
        changed = copy.deepcopy(self.audit)
        source = next(s for s in changed["sources"] if s["id"] == "x86-64-net-insn")
        source["source_class"] = "normative_specification"
        source["status"] = "ELIGIBLE"
        changed["normative_corpus_allowlist"] = [source["id"]]
        errors = validate_audit(changed)
        self.assertTrue(any("license_file_sha256 is not a verified SHA-256" in e for e in errors))
        self.assertTrue(any("notice file digest is not VERIFIED" in e for e in errors))
        self.assertTrue(any("source provenance is not VERIFIED" in e for e in errors))

    def test_publisher_metadata_hashes_do_not_clear_rights_or_authorize_payload_use(self):
        isa = next(s for s in self.audit["sources"] if s["id"] == "isa-database-x86")
        x86 = next(s for s in self.audit["sources"] if s["id"] == "x86-64-net-insn")
        binprey = next(s for s in self.audit["sources"] if s["id"] == "binprey-x86-hardware-vectors")

        self.assertEqual(isa["identity"]["license_hash_status"], "CAPTURED_SHA256")
        self.assertEqual(isa["identity"]["license_file_sha256"], "4d3ff23234f12010c4c4f7a2e8f499a09ab8ad424bb4d5b583a143e9452d2c8e")
        self.assertEqual(isa["identity"]["notice_hash_status"], "CAPTURED_SHA256")
        self.assertEqual(isa["identity"]["notice_file_sha256"], "cdcf9513b9d80ca9956f3dfe3c280716ee1ded4154a4effe172fcf74fdf58a39")
        self.assertEqual(isa["identity"]["publisher_manifest_sha256_status"], "CAPTURED_SHA256")
        self.assertEqual(isa["identity"]["publisher_manifest_sha256"], "5f47b49feb38b9e851587f3360ac16d6e1f4dd83b09f1aabb31aa6a7626a7afe")
        self.assertFalse(isa["identity"]["publisher_declared_digest_independently_verified"])
        self.assertIsNone(isa["identity"]["raw_x86_json_sha256"])
        self.assertEqual(isa["status"], "LIMITED")

        self.assertEqual(x86["identity"]["notice_hash_status"], "CAPTURED_SHA256")
        self.assertEqual(x86["identity"]["notice_file_sha256"], "76e5f03481cac2cf965e4886e973edb83433833eeebb9d66554f644790f7d5ed")
        self.assertEqual(x86["identity"]["site_notice_raw_hash_status"], "CAPTURED_SHA256")
        self.assertEqual(x86["identity"]["dataset_hash_status"], "NOT_CAPTURED")
        self.assertEqual(x86["status"], "LIMITED")

        self.assertEqual(binprey["identity"]["dataset_card_hash_status"], "CAPTURED_SHA256")
        self.assertEqual(binprey["identity"]["dataset_card_sha256"], "1fa869fc3dd8e498efc8ac560d866959e9c69b1bb544ae1d5b65312d48bed632")
        self.assertEqual(binprey["identity"]["dataset_license_endpoint_http_status"], 404)
        self.assertEqual(binprey["identity"]["dataset_notice_endpoint_http_status"], 404)
        self.assertFalse(binprey["identity"]["contributor_rights_chain_verified"])
        self.assertEqual(binprey["status"], "LIMITED")

        for source in (isa, x86, binprey):
            self.assertEqual(source["activity_decisions"]["automated_retrieval"], "EXCLUDED")
            self.assertEqual(source["activity_decisions"]["parsing_text_mining"], "EXCLUDED")
            self.assertEqual(source["activity_decisions"]["ci_processing"], "EXCLUDED")
        self.assertEqual(self.audit["normative_corpus_allowlist"], [])
        self.assertFalse(self.audit["governance"]["vendor_source_acquisition_enabled"])
        self.assertFalse(self.audit["governance"]["p2_2_reconciliation"]["b2_payload_acquisition_authorized"])
        self.assertEqual(validate_audit(self.audit), [])

    def test_hardware_observations_cannot_be_normative(self):
        changed = copy.deepcopy(self.audit)
        source = next(s for s in changed["sources"] if s["id"] == "binprey-x86-hardware-vectors")
        source["status"] = "ELIGIBLE"
        changed["normative_corpus_allowlist"] = [source["id"]]
        errors = validate_audit(changed)
        self.assertTrue(any("source class is not normative_specification" in e for e in errors))
        self.assertTrue(any("activity commercial_use is not ELIGIBLE" in e for e in errors))

    def test_vendor_exclusions_cannot_be_implicitly_admitted(self):
        changed = copy.deepcopy(self.audit)
        source = next(s for s in changed["sources"] if s["id"] == "amd-apm-derived-input")
        self.assertEqual(source["status"], "EXCLUDED")
        self.assertTrue(all(v != "ELIGIBLE" for v in source["activity_decisions"].values()))
        self.assertEqual(changed["normative_corpus_allowlist"], [])

    def test_source_acquisition_cannot_be_reenabled_by_audit_edit(self):
        changed = copy.deepcopy(self.audit)
        changed["governance"]["vendor_source_acquisition_enabled"] = True
        self.assertTrue(any("must remain disabled" in e for e in validate_audit(changed)))

    def test_general_eligible_status_requires_normative_allowlist(self):
        changed = copy.deepcopy(self.audit)
        changed["sources"][0]["status"] = "ELIGIBLE"
        self.assertTrue(any("absent from normative_corpus_allowlist" in e for e in validate_audit(changed)))

    def test_non_normative_source_cannot_be_marked_generally_eligible(self):
        changed = copy.deepcopy(self.audit)
        changed["sources"][0]["status"] = "ELIGIBLE"
        changed["normative_corpus_allowlist"] = [changed["sources"][0]["id"]]
        self.assertTrue(any("non-normative source" in e for e in validate_audit(changed)))

    def test_personal_attestation_cannot_become_a_gate(self):
        changed = copy.deepcopy(self.audit)
        changed["governance"]["no_personal_attestation_required"] = False
        self.assertTrue(any("personal-attestation" in e for e in validate_audit(changed)))

if __name__ == "__main__":
    unittest.main(verbosity=2)
