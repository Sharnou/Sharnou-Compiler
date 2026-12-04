"""Adversarial offline tests for the AOCL-Utils CPUID source boundary."""
from __future__ import annotations
import copy,sys,unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"Tools"/"NC_2"))
from aocl_cpuid_boundary import MINIMAL_CORE,load,validate
class BoundaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.doc=load()
    def test_canonical_ledger(self): self.assertEqual(validate(self.doc),[])
    def test_upstream_commit_pinned(self): self.assertEqual(self.doc["upstream"]["commit"],"059f9a41719c6586507ad6f0bd9095565a1bbbf1")
    def test_upstream_tree_pinned(self): self.assertEqual(self.doc["upstream"]["tree_sha1"],"cf53c91406151ad2be61a92738980430a85d9f4b")
    def test_minimal_candidate_exactly_three_files(self): self.assertEqual(set(self.doc["minimal_c_core_candidate"]["files"]),MINIMAL_CORE)
    def test_candidate_headers_are_bsd3(self):
        rows={x["path"]:x for x in self.doc["files"]}
        for p in MINIMAL_CORE: self.assertEqual(rows[p]["file_header_license"],"BSD-3-Clause")
    def test_candidate_is_not_imported(self):
        c=self.doc["minimal_c_core_candidate"]
        self.assertEqual(c["status"],"LICENSE_REUSE_CANDIDATE_NOT_IMPORTED")
        self.assertEqual(c["integration"],"NOT_IMPORTED_NOT_BUILT_NOT_EXECUTED")
    def test_cpp_and_cmake_not_in_minimal_runtime(self):
        rows={x["path"]:x for x in self.doc["files"]}
        self.assertEqual(rows["Library/Cpuid/CMakeLists.txt"]["disposition"],"EXCLUDED_EXTERNAL_BUILD_SYSTEM")
        self.assertEqual(rows["Library/Cpuid/X86Cpu.cc"]["disposition"],"LICENSED_CXX_REFERENCE_NOT_FOR_SHARNOU_BUILD")
    def test_generated_header_excluded(self):
        rows={x["path"]:x for x in self.doc["files"]}
        self.assertEqual(rows["SDK/Include/Capi/au/cpuid/au_cpuid_header_only.h"]["disposition"],"EXCLUDED_GENERATED_NOT_SOURCE_OF_TRUTH")
    def test_unifier_script_excluded(self):
        rows={x["path"]:x for x in self.doc["files"]}
        self.assertEqual(rows["scripts/tools/unify_cpuid.py"]["disposition"],"EXCLUDED_NO_FILE_LEVEL_LICENSE_HEADER")
    def test_simnow_is_quarantined(self):
        q=self.doc["quarantines"][0]
        self.assertEqual((q["blob_file_count"],q["directory_count"]),(255,85))
        self.assertFalse(q["contents_inspected"]); self.assertFalse(q["acquired_or_parsed"])
        self.assertEqual(q["disposition"],"QUARANTINED_NOT_ADMITTED")
    def test_windows_subleaf_finding_preserved(self):
        r=next(x for x in self.doc["static_findings"] if x["id"]=="NC2-F001")
        self.assertEqual(r["disposition"],"DO_NOT_REUSE_RAW_CPUID_WINDOWS_PATH_UNCHANGED")
    def test_os_usable_state_finding_preserved(self):
        r=next(x for x in self.doc["static_findings"] if x["id"]=="NC2-F002")
        self.assertIn("XGETBV",r["finding"])
        self.assertEqual(r["disposition"],"OBSERVED_CPUID_FLAGS_ONLY; DO NOT_TRUST_USABLE_OR_X86_LEVEL_RESULTS")
    def test_zen_mapping_excluded(self):
        r=next(x for x in self.doc["static_findings"] if x["id"]=="NC2-F003")
        self.assertIn("MockTest.hh",r["finding"])
        self.assertEqual(r["disposition"],"EXCLUDE_ZEN_GENERATION_TABLE_FROM_SHARNOU_PROFILE")
    def test_feature_map_non_normative(self):
        r=next(x for x in self.doc["static_findings"] if x["id"]=="NC2-F005")
        self.assertEqual(r["disposition"],"NON_NORMATIVE_IMPLEMENTATION_OBSERVATION_ONLY")
    def test_no_source_or_runtime_execution(self):
        ex=self.doc["execution_record"]
        for k in ("source_files_copied_into_sharnou","simnow_profiles_read","simnow_profiles_parsed","aocl_compiles_or_tests_run","native_cpuid_execution","external_toolchain_invocations","vendor_contacts"):
            self.assertEqual(ex[k],0)
    def test_normative_gates_remain_closed(self):
        s=self.doc["milestone_state"]
        self.assertEqual((s["E365_NORMATIVE_ALLOWLIST"],s["E366_INSTRUCTION_FORMS"],s["E367_NORMATIVE_VECTORS"]),(0,0,0))
        self.assertEqual((s["E367_CORPUS"],s["DECODER_A"],s["DECODER_B"],s["DPRB"]),("NOT_FROZEN","NOT_AUTHORIZED","NOT_AUTHORIZED","NOT_RUN"))
    def test_normative_mutation_rejected(self):
        d=copy.deepcopy(self.doc); d["milestone_state"]["E367_NORMATIVE_VECTORS"]=1
        self.assertTrue(validate(d))
    def test_quarantine_mutation_rejected(self):
        d=copy.deepcopy(self.doc); d["quarantines"][0]["contents_inspected"]=True
        self.assertTrue(validate(d))
    def test_license_header_mutation_rejected(self):
        d=copy.deepcopy(self.doc)
        r=next(x for x in d["files"] if x["path"]=="SDK/Include/Capi/au/cpuid/cpuid_core.h")
        r["file_header_license"]="UNKNOWN"
        self.assertTrue(validate(d))
if __name__=="__main__": unittest.main(verbosity=2)
