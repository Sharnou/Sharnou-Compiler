import copy
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools" / "E3_6_5_1"))
from source_boundary import validate_decision, validate_existing_records


class CurrentReleaseSourceBoundaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.decision = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5-Current-Release-Source-Boundary.json")
            .read_text(encoding="utf-8")
        )

    def test_committed_decision_is_valid_and_fail_closed(self):
        self.assertEqual(validate_decision(self.decision), [])
        boundary = self.decision["current_release_boundary"]
        self.assertEqual(boundary["normative_corpus_allowlist"], [])
        self.assertEqual(boundary["normative_vector_count"], 0)
        self.assertFalse(boundary["decoder_implementation_authorized"])

    def test_no_source_is_normatively_admitted(self):
        self.assertTrue(all(not row["normative_admission"] for row in self.decision["sources"]))
        self.assertTrue(all(
            status != "ELIGIBLE"
            for row in self.decision["sources"]
            for status in row["activity_decisions"].values()
        ))

    def test_vendor_automated_and_derived_activities_cannot_be_enabled(self):
        for source_id in (
            "intel-sdm-revision-093",
            "amd-apm-rev-boundary",
            "amd-ppr-derived-third-party-fields",
        ):
            row = next(x for x in self.decision["sources"] if x["id"] == source_id)
            for activity in (
                "automated_retrieval", "parsing_text_mining", "independent_derivation",
                "ci_processing", "expected_result_publication", "redistribution", "commercial_use",
            ):
                self.assertEqual(row["activity_decisions"][activity], "EXCLUDED")

    def test_amd_ppr_field_group_is_fully_excluded(self):
        row = next(x for x in self.decision["sources"] if x["id"] == "amd-ppr-derived-third-party-fields")
        self.assertTrue(all(status == "EXCLUDED" for status in row["activity_decisions"].values()))

    def test_positive_source_admission_is_rejected(self):
        changed = copy.deepcopy(self.decision)
        changed["sources"][0]["normative_admission"] = True
        self.assertTrue(any("normative_admission must be false" in e for e in validate_decision(changed)))

    def test_eligible_activity_is_rejected(self):
        changed = copy.deepcopy(self.decision)
        changed["sources"][3]["activity_decisions"]["ci_processing"] = "ELIGIBLE"
        self.assertTrue(any("forbidden status" in e for e in validate_decision(changed)))

    def test_missing_activity_is_rejected(self):
        changed = copy.deepcopy(self.decision)
        del changed["sources"][0]["activity_decisions"]["redistribution"]
        self.assertTrue(any("exactly the nine required activities" in e for e in validate_decision(changed)))

    def test_unknown_activity_status_is_rejected(self):
        changed = copy.deepcopy(self.decision)
        changed["sources"][0]["activity_decisions"]["human_review"] = "MAYBE"
        self.assertTrue(any("forbidden status" in e for e in validate_decision(changed)))

    def test_duplicate_source_identity_is_rejected(self):
        changed = copy.deepcopy(self.decision)
        changed["sources"].append(copy.deepcopy(changed["sources"][0]))
        self.assertTrue(any("duplicate source id" in e for e in validate_decision(changed)))

    def test_vendor_source_acquisition_cannot_be_reenabled(self):
        changed = copy.deepcopy(self.decision)
        changed["current_release_boundary"]["vendor_source_acquisition_enabled"] = True
        self.assertTrue(any("vendor_source_acquisition_enabled" in e for e in validate_decision(changed)))

    def test_normative_corpus_cannot_be_frozen_with_empty_allowlist(self):
        changed = copy.deepcopy(self.decision)
        changed["current_release_boundary"]["corpus_status"] = "FROZEN"
        self.assertTrue(any("corpus_status" in e for e in validate_decision(changed)))

    def test_legal_opinion_or_independent_review_cannot_be_fabricated(self):
        changed = copy.deepcopy(self.decision)
        changed["governance"]["legal_opinion"] = True
        self.assertTrue(any("legal_opinion" in e for e in validate_decision(changed)))
        changed = copy.deepcopy(self.decision)
        changed["governance"]["independent_substantive_review_status"] = "ACCEPTED"
        self.assertTrue(any("NOT_RECORDED" in e for e in validate_decision(changed)))


    def test_existing_audit_and_scope_matrix_reconcile(self):
        audit = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json")
            .read_text(encoding="utf-8")
        )
        matrix = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Activity-Scope-Matrix.json")
            .read_text(encoding="utf-8")
        )
        self.assertEqual(validate_existing_records(audit, matrix), [])

    def test_existing_audit_cannot_enable_vendor_acquisition(self):
        audit = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json")
            .read_text(encoding="utf-8")
        )
        matrix = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Activity-Scope-Matrix.json")
            .read_text(encoding="utf-8")
        )
        audit["governance"]["vendor_source_acquisition_enabled"] = True
        self.assertTrue(any("vendor_source_acquisition_enabled" in e for e in validate_existing_records(audit, matrix)))

    def test_existing_matrix_cannot_remove_amd_ppr_permanent_exclusion(self):
        audit = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json")
            .read_text(encoding="utf-8")
        )
        matrix = json.loads(
            (ROOT / "Docs" / "H4.0-E.3.6.5.1-Activity-Scope-Matrix.json")
            .read_text(encoding="utf-8")
        )
        scope = next(x for x in matrix["scope_records"] if x["scope_id"] == "x86-net-amd-ppr-cpu-fields")
        scope["permanent_exclusion"] = False
        self.assertTrue(any("permanent_exclusion" in e for e in validate_existing_records(audit, matrix)))

    def test_personal_attestation_is_not_required(self):
        changed = copy.deepcopy(self.decision)
        changed["governance"]["no_personal_attestation_required"] = False
        self.assertTrue(any("personal attestation" in e for e in validate_decision(changed)))

    def test_decoder_authorization_cannot_be_turned_on(self):
        changed = copy.deepcopy(self.decision)
        changed["current_release_boundary"]["decoder_implementation_authorized"] = True
        self.assertTrue(any("decoder_implementation_authorized" in e for e in validate_decision(changed)))


if __name__ == "__main__":
    unittest.main(verbosity=2)
