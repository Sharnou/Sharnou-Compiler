"""Adversarial, offline tests for the NC.1 source audit."""
from __future__ import annotations
import copy, sys, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools" / "NC_1"))
from linked_payload_audit import LEDGER, load, validate

class AuditTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.doc = load()

    def test_canonical_ledger(self): self.assertEqual(validate(self.doc), [])

    def test_all_user_links_are_registered(self):
        ids = {x["id"] for x in self.doc["records"]}
        self.assertTrue({
            "NC1-AMD-OPENCL-MISCOMPILE", "NC1-AMD-SP-GLITCH",
            "NC1-ATI-ATIECLXX-FIX", "NC1-RADEON-RESET-BUG-FIX",
            "NC1-AMD-OPTIMA", "NC1-GITHUB-STABILITY-FIX-TOPIC"
        }.issubset(ids))

    def test_commit_tree_and_file_blob_pins(self):
        for item in self.doc["records"]:
            if item.get("type") == "TOPIC": continue
            self.assertRegex(item["commit"], r"^[0-9a-f]{40}$")
            self.assertRegex(item["tree"], r"^[0-9a-f]{40}$")
            for blob in item.get("files", {}).values(): self.assertRegex(blob, r"^[0-9a-f]{40}$")

    def test_normative_promotion_fails(self):
        x = copy.deepcopy(self.doc); x["records"][0]["normative"] = True
        self.assertTrue(validate(x))

    def test_payload_acquisition_fails(self):
        x = copy.deepcopy(self.doc); x["records"][0]["acquired"] = True
        self.assertTrue(validate(x))

    def test_payload_execution_fails(self):
        x = copy.deepcopy(self.doc); x["records"][0]["executed"] = True
        self.assertTrue(validate(x))

    def test_vendor_contact_is_forbidden(self):
        x = copy.deepcopy(self.doc); x["policy"]["vendor_contact"] = "SEND_REQUEST"
        self.assertTrue(validate(x))

    def test_exploit_repository_remains_excluded(self):
        x = copy.deepcopy(self.doc)
        next(r for r in x["records"] if r["id"] == "NC1-AMD-SP-GLITCH")["disposition"] = "REUSE"
        self.assertTrue(validate(x))

    def test_unlicensed_opencl_sample_cannot_be_copied(self):
        x = copy.deepcopy(self.doc)
        next(r for r in x["records"] if r["id"] == "NC1-AMD-OPENCL-MISCOMPILE")["license"] = "MIT"
        self.assertTrue(validate(x))

    def test_aocl_mock_data_stays_quarantined(self):
        x = copy.deepcopy(self.doc)
        next(r for r in x["records"] if r["id"] == "NC1-AMD-AOCL-UTILS")["quarantined_paths"] = []
        self.assertTrue(validate(x))

    def test_gpu_isa_cannot_enter_amd64_namespace(self):
        x = copy.deepcopy(self.doc)
        next(r for r in x["records"] if r["id"] == "NC1-ROCM-AMDGPU-ISA-SPEC")["class"] = "AMD64_CPU_ISA"
        self.assertTrue(validate(x))

    def test_topic_is_not_a_repo(self):
        x = copy.deepcopy(self.doc)
        next(r for r in x["records"] if r["id"] == "NC1-GITHUB-STABILITY-FIX-TOPIC")["class"] = "LICENSED_SOURCE_CODE"
        self.assertTrue(validate(x))

    def test_corpus_stays_unfrozen(self):
        x = copy.deepcopy(self.doc); x["milestone_state"]["E367_NORMATIVE_VECTORS"] = 1
        self.assertTrue(validate(x))

if __name__ == "__main__": unittest.main(verbosity=2)
