"""R2.7.6 durable final-evidence reconciliation tests."""
from __future__ import annotations
import gzip, hashlib, json, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
EVIDENCE_GZIP=ROOT/"Evidence/H4.0/E3.6.1/R2.7.6/R2.7.5-Evidence-Binding-46986032898.json.gz"
RECORD_PATH=ROOT/"Docs/H4.0-E.3.6.2-R2.7.6-Final-Qualification-Record.json"
REGISTRY_PATH=ROOT/"Docs/H4.0-E.3.6.2-R2.7.5-Evidence-Binding-Registry.json"
DECISION_PATH=ROOT/"Docs/H4.0-E.3.6.2-Decision-Record.json"
PRIOR_HEAD="8593a6c4dceac160eb9ffd2fb5c1f6e9120fd0f6"
def load_json(path:Path):
    return json.loads(path.read_text(encoding="utf-8"))
class R276PriorArtifactIdentityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.compressed=EVIDENCE_GZIP.read_bytes()
        cls.raw=gzip.decompress(cls.compressed)
        cls.binding=json.loads(cls.raw.decode("utf-8",errors="strict"))
        cls.record=load_json(RECORD_PATH)
    def test_compressed_evidence_payload_sha256_is_pinned(self):
        self.assertEqual(hashlib.sha256(self.compressed).hexdigest(),"ebbc497845a1a074d7e25ad0551107f9878a692189183796f46dc7bc8fb6cb76")
        self.assertEqual(len(self.compressed),7856)
    def test_uncompressed_evidence_json_sha256_and_size_are_pinned(self):
        self.assertEqual(hashlib.sha256(self.raw).hexdigest(),"7e9319ecfe5d2f5ee4bc2542989e4e8cfcc9c1698308f13ec0bf1b6c7480420e")
        self.assertEqual(len(self.raw),24673)
    def test_prior_run_exact_commit_tree_and_workflow_identity(self):
        self.assertEqual(self.binding["status"],"PASS")
        self.assertEqual(self.binding["repository"],"Sharnou/Sharnou-Compiler")
        self.assertEqual(self.binding["workflow_run"]["head_sha"],PRIOR_HEAD)
        self.assertEqual(self.binding["workflow_run"]["head_tree_sha"],"c8f902c8a66abe4ff49e6df5b576e8cef010f61c")
        self.assertEqual(self.binding["workflow_sha"],PRIOR_HEAD)
        self.assertIn("@refs/heads/audit/h4-e36-2-decoder-contract",self.binding["workflow_ref"])
    def test_record_resolves_numeric_job_ids_without_rewriting_the_prior_artifact(self):
        self.assertEqual(self.binding["job"]["numeric_job_id"],"RESOLVED_FROM_GITHUB_ACTIONS_RUN_JOBS_API_AFTER_COMPLETION")
        q=self.record["prior_exact_head_qualification"]
        self.assertEqual(q["numeric_job_id"],143839867865)
        self.assertEqual(q["pr_confirmation"]["job_id"],143839905415)
        self.assertEqual(q["pr_confirmation"]["head_sha"],PRIOR_HEAD)
    def test_test_suite_counts_are_exact_and_all_successful(self):
        r=self.binding["test_results"]
        self.assertEqual(r["R2.6"]["tests"],170)
        self.assertEqual(r["R2.6"]["status"],"PASS")
        self.assertEqual(r["R2.7.1_through_R2.7.5"]["tests"],112)
        self.assertEqual(r["R2.7.1_through_R2.7.5"]["status"],"PASS")
        self.assertEqual(r["source_encoding"]["regression_cases_passed"],5)
        self.assertEqual(r["source_encoding"]["repository_files_valid_utf8_without_bom"],65)
        self.assertEqual(r["Stage_7A"],{"failed":0,"passed":23,"status":"PASS","total":23})
    def test_captured_log_manifest_and_sha256_values_match_the_record(self):
        self.assertEqual(set(self.binding["captured_logs"]),{"encoding.log","r26-tests.log","r27-tests.log","stage7a.log"})
        for name,actual in self.binding["captured_logs"].items():
            expected=self.record["captured_logs"][name]
            self.assertEqual(actual["bytes"],expected["bytes"],name)
            self.assertEqual(actual["sha256"],expected["sha256"],name)
            self.assertRegex(actual["sha256"],r"^[0-9a-f]{64}$")
    def test_source_inventory_is_complete_unique_sorted_and_digest_pinned(self):
        entries=self.binding["source_binding"]["files"]
        self.assertEqual(self.binding["source_binding"]["file_count"],74)
        self.assertEqual(len(entries),74)
        paths=[x["path"] for x in entries]
        self.assertEqual(paths,sorted(paths))
        self.assertEqual(len(paths),len(set(paths)))
        for x in entries:
            self.assertRegex(x["git_blob_sha1"],r"^[0-9a-f]{40}$")
            self.assertRegex(x["canonical_blob_sha256"],r"^[0-9a-f]{64}$")
            self.assertGreaterEqual(x["canonical_blob_bytes"],0)
        canonical=json.dumps(entries,ensure_ascii=False,sort_keys=True,separators=(",",":")).encode("utf-8")+b"\n"
        self.assertEqual(len(canonical),17682)
        self.assertEqual(hashlib.sha256(canonical).hexdigest(),"2daa46def3b434c5b6aa7a3c8c1ccf44ae2a8fa7f7b4396dde1b19fe2f23e6b5")
        required={".github/workflows/stage7a-control-flow.yml","Docs/H4.0-E.3.6.2-R2.7.5-Evidence-Binding-Registry.json","Tests/Test-R2.7.py","Tests/R2_7/test_r2_7_5.py","Tools/R2_7/write_evidence_binding.py"}
        self.assertTrue(required.issubset(set(paths)))
class R276DiscrepancyAndGovernanceTests(unittest.TestCase):
    def test_both_r274_discrepancies_remain_closed(self):
        x=load_json(RECORD_PATH)["discrepancy_adjudication"]
        self.assertEqual(x["R274-D-001"]["status"],"CLOSED")
        self.assertEqual(x["R274-D-001"]["matches"],8)
        self.assertEqual(x["R274-D-002"]["status"],"CLOSED")
        self.assertEqual(len(x["R274-D-002"]["manifests"]),3)
    def test_reference_inventory_digests_remain_exact(self):
        refs={x["name"]:x for x in load_json(RECORD_PATH)["discrepancy_adjudication"]["R274-D-002"]["manifests"]}
        self.assertEqual(set(refs),{"iced-x86","Zydis","Zycore"})
        self.assertEqual(refs["iced-x86"]["entries"],2303)
        self.assertEqual(refs["Zydis"]["entries"],607)
        self.assertEqual(refs["Zycore"]["entries"],69)
        self.assertEqual(refs["Zydis"]["sha256"],"9b8d6305fef9f8a271f8f6b13bcf319f8802c3d808e1d8799b98bbef73e92d9b")
    def test_registry_and_decision_record_keep_native_and_owner_gates_open(self):
        registry=load_json(REGISTRY_PATH); decision=load_json(DECISION_PATH)
        self.assertEqual(registry["governance"]["full_r2_7"],"INCOMPLETE")
        self.assertEqual(registry["governance"]["owner_acceptance"],"PENDING")
        self.assertEqual(decision["r2_7_5"]["owner_acceptance"],"PENDING")
        self.assertFalse(decision["r2_7_5"]["merge_authorized"])
        self.assertFalse(decision["scope"]["decoder_source_changes"])
        self.assertFalse(decision["scope"]["vector_corpus_frozen"])
        self.assertFalse(decision["scope"]["re5_authorized"])
if __name__=="__main__":
    unittest.main(verbosity=2)
