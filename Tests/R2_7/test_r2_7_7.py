"""R2.7.8 source acquisition provenance and evidence-binding closure tests."""
from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

from Tools.R2_7 import write_evidence_binding

ROOT = Path(__file__).resolve().parents[2]
REGISTER = ROOT / "Docs/H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json"
SOURCE_TOOL_PATHS = {
    ".github/workflows/intel-sdm-source-pin.yml",
    "Tests/Test-IntelSdmSourceManifest.ps1",
    "Tools/E3_6_3/Acquire-IntelSdmManifest.ps1",
    "Tools/E3_6_3/IntelSourcePin.psm1",
    "Tools/E3_6_3/IndependentIntelDigest.psm1",
    "Tools/E3_6_3/Verify-IntelSdmManifest.ps1",
}


def load_register() -> dict:
    return json.loads(REGISTER.read_text(encoding="utf-8"))


class R278SourceAcquisitionEvidenceTests(unittest.TestCase):
    def test_all_source_pin_implementation_inputs_are_bound_by_exact_head_writer(self):
        selected = set(write_evidence_binding.tracked_input_paths())
        self.assertTrue(SOURCE_TOOL_PATHS.issubset(selected))
        for relative in sorted(SOURCE_TOOL_PATHS):
            with self.subTest(path=relative):
                binding = write_evidence_binding.bind_source_file(relative)
                self.assertEqual(binding["path"], relative)
                self.assertRegex(binding["git_blob_sha1"], r"^[0-9a-f]{40}$")
                self.assertRegex(binding["canonical_blob_sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(binding["canonical_blob_bytes"], 0)

    def test_all_official_intel_sdm_volumes_are_byte_pinned(self):
        register = load_register()
        documents = register["intel"]["volumes"]
        pinned = [item for item in documents if item.get("status") == "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED"]
        expected = [
            ("1", "253665-093US"),
            ("2A", "253666-093US"),
            ("2B", "253667-093US"),
            ("2C", "326018-093US"),
            ("2D", "334569-093US"),
            ("3A", "253668-093US"),
            ("3B", "253669-093US"),
            ("3C", "326019-093US"),
            ("3D", "332831-093US"),
            ("4", "335592-093US"),
        ]
        self.assertEqual([(item["volume"], item["document_id"]) for item in pinned], expected)
        for item in pinned:
            with self.subTest(document=item["document_id"]):
                self.assertRegex(item["sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(item["byte_length"], 131072)
                self.assertEqual(item["http_status"], 200)
                self.assertEqual(item["content_type"], "application/pdf")
                self.assertEqual(item["independent_reverification"]["status"], "PASS")
                self.assertTrue(item["independent_reverification"]["matched_byte_length_and_sha256"])
        changes = register["intel"]["documentation_changes"]
        self.assertEqual(changes["document_number"], "252046-085")
        self.assertEqual(changes["revision"], "085")
        self.assertEqual(changes["status"], "BYTE_PINNED_AND_IDENTITY_RESOLVED")
        self.assertRegex(changes["sha256"], r"^[0-9a-f]{64}$")
        self.assertGreater(changes["byte_length"], 131072)


    def test_source_pin_manifest_and_independent_transport_evidence_are_exactly_bound(self):
        register = load_register()
        acquisition = register["intel"]["acquisition_evidence"]
        self.assertEqual(acquisition["status"], "PASS")
        self.assertEqual(acquisition["workflow_run_id"], 47001957067)
        self.assertEqual(acquisition["source_pin_tool_commit"], "11f738f65aefc216297bf9f4c693992e838c925f")
        self.assertEqual(acquisition["artifact_id"], 15669963696)
        self.assertEqual(acquisition["artifact_zip_sha256"], "9686a59c873f61bb4b8c7ff3b5d39de83350cc90abf776103ec62edb59f71a0c")
        self.assertEqual(acquisition["manifest_file"]["sha256"], "ce6a63bf021155ce7bd0a64d700394f402bfa0ed0f01bd59e753acc0846f0285")
        self.assertEqual(acquisition["independent_verification_file"]["sha256"], "8f802975c5b63d797a35908b17966402ac0099ffad5dd2c3fd03399e386093cc")
        self.assertEqual(acquisition["acquisition_transport"], "System.Net.HttpClient")
        self.assertEqual(acquisition["independent_verification_transport"], "System.Net.HttpWebRequest")
        self.assertEqual(acquisition["downloaded_documents"], 4)
        self.assertEqual(acquisition["independently_reverified_documents"], 4)
        self.assertFalse(acquisition["raw_pdf_files_persisted_or_uploaded"])

        a2 = register["intel"]["a2_acquisition_evidence"]
        self.assertEqual(a2["status"], "PASS")
        self.assertEqual(a2["source_pin_tool_commit"], "942ad1001b36bd49413635262a3219cdba848335")
        self.assertEqual(a2["workflow_run_id"], 47058020890)
        self.assertEqual(a2["artifact_id"], 15694994800)
        self.assertEqual(a2["artifact_zip_sha256"], "3a5a98f7d977817efa468f3ed95841a2cbba6ef4da1ddff646810e0af9fe9297")
        self.assertEqual(a2["manifest_file"]["sha256"], "68c9f7a7b623821436938e3b687816fd7a1e81caaf99b729fbbca271c46b3d24")
        self.assertEqual(a2["independent_verification_file"]["sha256"], "806568b65aba93332ab1575b455b1a4ec45774a2e89d94efdcca815125499c09")
        self.assertEqual(a2["acquisition_transport"], "System.Net.HttpClient")
        self.assertEqual(a2["independent_verification_transport"], "System.Net.HttpWebRequest")
        self.assertEqual(a2["downloaded_documents"], 11)
        self.assertEqual(a2["independently_reverified_documents"], 11)
        self.assertEqual(a2["unit_tests"], "20/20 PASS")
        self.assertFalse(a2["raw_pdf_files_persisted_or_uploaded"])


    def test_manifest_hashes_and_lengths_match_repeated_byte_acquisition_records(self):
        register = load_register()
        acquisition = register["intel"]["a2_acquisition_evidence"]
        by_id = {item["document_id"]: item for item in register["intel"]["volumes"]}
        expected = {
            "253665-093US": (3656572, "f6ffc430dfa2dada4f791b1ecb462810e59827befe9a9c23f9160941eea642f9"),
            "253666-093US": (3404694, "87c5acb6f27e24d9d364841a0d2346c91a8482e36f403409954e2d2a8c817bac"),
            "253667-093US": (6915682, "a261998ace8e07f624bf3e2486bb6cfe950fb8be8d0dc9631bcecb4c5ec953e4"),
            "326018-093US": (3298721, "86651d693340a6fedb9851e459945eafbab83a877d4bbe2e4575fcfdb531bb68"),
            "334569-093US": (1814965, "17b632da847e4757448e8afc950487b5d489da6c238de4551dc8cf6f799d3dcd"),
            "253668-093US": (3365377, "310c6a64513e8095abfc32b6a158539560f499d53444050343022f7dda240211"),
            "253669-093US": (3152497, "a8335f8ccb8b2e82ac51a8ff31360699fc33f334e66133e822038702f52cd276"),
            "326019-093US": (2174145, "8272d3a4d89306060007a3fd26fab99e29b28ba2a5052c8383278991c205d394"),
            "332831-093US": (1659059, "3c85eb2ebdef9ecde252ec63c16615075b35c5dc843b544508d950de2876e11e"),
            "335592-093US": (3008109, "79f54b67b9bb3836856f04e0c45f50406c4d4b932c64800eb788b6b705a83dbd"),
        }
        self.assertEqual(acquisition["independently_reverified_documents"], 11)
        self.assertTrue(set(expected).issubset(by_id))
        for document_id, (byte_length, digest) in expected.items():
            with self.subTest(document_id=document_id):
                self.assertEqual(by_id[document_id]["byte_length"], byte_length)
                self.assertEqual(by_id[document_id]["sha256"], digest)
                self.assertEqual(by_id[document_id]["independent_reverification"]["status"], "PASS")
                self.assertTrue(by_id[document_id]["independent_reverification"]["matched_byte_length_and_sha256"])
        changes = register["intel"]["documentation_changes"]
        self.assertEqual(changes["byte_length"], 8377637)
        self.assertEqual(changes["sha256"], "74700796277bb34a5f7d6fb8021d8eec2f20cd5ed8c1cd544a49a15fc34bb8ec")
        self.assertEqual(changes["independent_reverification"]["status"], "PASS")


    def test_unpinned_sources_rights_issues_and_corpus_freeze_stay_fail_closed(self):
        register = load_register()
        self.assertFalse(register["global_byte_status"]["corpus_frozen"])
        self.assertEqual(register["global_byte_status"]["corpus_vectors_derived"], 0)
        self.assertEqual(register["amd"]["rights_review"]["status"], "REQUIRED_BEFORE_AMD_SOURCE_IS_USED_TO_DERIVE_OR_PUBLISH_CORPUS")
        self.assertEqual(register["status"], "INTEL_SDM_CORE_SET_BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED")
        self.assertEqual(register["intel"]["documentation_changes"]["status"], "BYTE_PINNED_AND_IDENTITY_RESOLVED")
        self.assertEqual(register["global_byte_status"]["raw_pdf_sha256_values_obtained"], 11)
        self.assertEqual(register["global_byte_status"]["independent_reverification_count"], 11)
        self.assertEqual(register["global_byte_status"]["source_page_count"], 0)
        self.assertEqual(register["global_byte_status"]["corpus_vectors_derived"], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
