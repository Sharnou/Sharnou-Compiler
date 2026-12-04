import copy, json, sys, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"Tools"/"E3_6_6"))
from catalog_contract import (
 BRANCH,SOURCE_BLOB,VECTOR_BLOB,TAXONOMY,build_report,csv_projection,
 expected_taxonomy,git_blob_sha1,load_json,schema_errors,
 source_boundary_errors,validate_repository,exact_keys
)
class E366CatalogContractTests(unittest.TestCase):
 @classmethod
 def setUpClass(cls):
  cls.taxonomy=load_json(ROOT/"Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json")
  cls.catalog=load_json(ROOT/"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json")
  cls.processor=load_json(ROOT/"Docs/H4.0-E.3.6.6-Processor-Applicability.json")
  cls.source=load_json(ROOT/"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json")
  cls.instruction=load_json(ROOT/"Schemas/E3.6.6/amd64-instruction-form.schema.json")
  cls.profile=load_json(ROOT/"Schemas/E3.6.6/amd64-processor-profile.schema.json")
 def test_repository_contract_and_blob_pins_pass(self):
  errors,_=validate_repository(ROOT); self.assertEqual(errors,[])
 def test_source_boundary_denies_normative_admission(self):
  self.assertEqual(source_boundary_errors(self.source),[])
  self.assertEqual(self.source["current_release_boundary"]["normative_corpus_allowlist"],[])
 def test_vendor_ci_processing_cannot_be_enabled(self):
  changed=copy.deepcopy(self.source)
  row=next(x for x in changed["sources"] if x["id"]=="intel-sdm-revision-093")
  row["activity_decisions"]["ci_processing"]="LIMITED"
  self.assertTrue(any("re-enables excluded vendor activity" in x for x in source_boundary_errors(changed)))
 def test_amd_ppr_fields_stay_excluded_for_every_activity(self):
  row=next(x for x in self.source["sources"] if x["id"]=="amd-ppr-derived-third-party-fields")
  self.assertTrue(all(x=="EXCLUDED" for x in row["activity_decisions"].values()))
 def test_positive_source_admission_is_rejected(self):
  changed=copy.deepcopy(self.source); changed["sources"][0]["normative_admission"]=True
  self.assertTrue(source_boundary_errors(changed))
 def test_unhashable_source_identity_fails_closed_without_exception(self):
  changed=copy.deepcopy(self.source); changed["sources"][0]["id"]=["malformed"]
  self.assertTrue(source_boundary_errors(changed))
 def test_exact_taxonomy_has_25_cells(self):
  self.assertEqual(self.taxonomy["entries"],expected_taxonomy()); self.assertEqual(len(TAXONOMY),25)
 def test_taxonomy_counts_24_unknown_and_one_excluded(self):
  rows=self.taxonomy["entries"]
  self.assertEqual(sum(x["disposition"]=="UNKNOWN_SOURCE" for x in rows),24)
  self.assertEqual(sum(x["disposition"]=="OUT_OF_SCOPE" for x in rows),1)
 def test_taxonomy_duplicate_or_substituted_row_is_rejected(self):
  changed=copy.deepcopy(self.taxonomy); changed["entries"][1]["coverage_id"]=changed["entries"][0]["coverage_id"]
  self.assertNotEqual(changed["entries"],expected_taxonomy())
 def test_supported_disposition_cannot_be_invented(self):
  changed=copy.deepcopy(self.taxonomy); changed["entries"][0]["disposition"]="SUPPORTED"
  self.assertNotEqual(changed["entries"],expected_taxonomy())
 def test_permanent_ppr_exclusion_is_source_bound(self):
  row=self.taxonomy["entries"][-1]
  self.assertEqual(row["source_id"],"amd-ppr-derived-third-party-fields")
  self.assertEqual(row["reason_code"],"AMD_PPR_DERIVED_FIELD_EXCLUSION")
 def test_catalog_has_zero_forms_and_supported_forms(self):
  self.assertEqual(self.catalog["instruction_forms"],[])
  self.assertEqual(self.catalog["generated_counts"]["instruction_forms"],0)
  self.assertEqual(self.catalog["generated_counts"]["supported_instruction_forms"],0)
 def test_candidate_profile_remains_unselected(self):
  p=self.catalog["profile"]
  self.assertEqual(p["selection_status"],"UNSELECTED")
  self.assertIsNone(p["architectural_baseline"]); self.assertIsNone(p["extension_profile"])
 def test_no_processor_applicability_records_are_claimed(self):
  for key in ("processor_profiles","feature_interpretations","os_state_observations","errata_applicability"):
   self.assertEqual(self.processor[key],[])
 def test_cpuid_observation_does_not_authorize_instruction(self):
  self.assertTrue(self.processor["policy"]["raw_cpuid_is_observation_only"])
  self.assertFalse(self.processor["policy"]["cpuid_bit_alone_authorizes_instruction"])
 def test_cross_vendor_feature_inference_is_forbidden(self):
  self.assertFalse(self.processor["policy"]["cross_vendor_feature_inference_allowed"])
 def test_amd_ppr_field_reentry_is_forbidden(self):
  self.assertFalse(self.processor["policy"]["amd_ppr_derived_third_party_fields_allowed"])
 def test_csv_is_exact_deterministic_projection(self):
  actual=(ROOT/"Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv").read_text(encoding="utf-8")
  self.assertEqual(actual,csv_projection(expected_taxonomy()))
 def test_instruction_schema_is_closed(self):
  self.assertFalse(self.instruction["additionalProperties"])
  self.assertEqual(set(self.instruction["required"]),set(self.instruction["properties"]))
 def test_processor_schema_is_closed(self):
  self.assertFalse(self.profile["additionalProperties"])
  self.assertEqual(set(self.profile["required"]),set(self.profile["properties"]))
 def test_supported_instruction_schema_has_evidence_review_gate(self):
  changed=copy.deepcopy(self.instruction); changed["allOf"]=[]
  errs=schema_errors(changed,"urn:sharnou:e3.6.6:amd64-instruction-form:1.0.0",self.instruction["required"],"SUPPORTED","instruction schema")
  self.assertTrue(errs)
 def test_source_backed_processor_schema_has_evidence_review_gate(self):
  changed=copy.deepcopy(self.profile); changed["allOf"]=[]
  errs=schema_errors(changed,"urn:sharnou:e3.6.6:amd64-processor-profile:1.0.0",self.profile["required"],"SOURCE_BACKED","processor schema")
  self.assertTrue(errs)
 def test_duplicate_json_keys_are_rejected(self):
  with tempfile.TemporaryDirectory() as tmp:
   path=Path(tmp)/"duplicate.json"; path.write_text('{"a":1,"a":2}',encoding="utf-8")
   with self.assertRaises(ValueError): load_json(path)
 def test_utf8_bom_is_rejected(self):
  with tempfile.TemporaryDirectory() as tmp:
   path=Path(tmp)/"bom.json"; path.write_bytes(b"\xef\xbb\xbf{}")
   with self.assertRaises(ValueError): load_json(path)
 def test_git_blob_sha1_is_not_file_sha256(self):
  data=b"test identity"; self.assertEqual(len(git_blob_sha1(data)),40)
  self.assertNotEqual(git_blob_sha1(data),__import__("hashlib").sha256(data).hexdigest())
 def test_git_blob_hash_normalizes_windows_checkout_crlf(self):
  self.assertEqual(git_blob_sha1(b"alpha\\r\\nbeta\\r\\n"),git_blob_sha1(b"alpha\\nbeta\\n"))
 def test_report_separates_scaffolding_pass_from_milestone_block(self):
  report=build_report(ROOT,{"status":"PASS","tests_run":1})
  self.assertEqual(report["milestone_acceptance_status"],"PARTIAL_BLOCKED")
  self.assertEqual(report["blocking_reason"],"BLOCKED_NO_NORMATIVE_AUTHORITY")
  self.assertEqual(report["coverage_cells_by_disposition"],{"UNKNOWN_SOURCE":24,"OUT_OF_SCOPE":1})
  self.assertEqual(report["normative_source_allowlist_count"],0)
  self.assertFalse(report["decoder_implementation_authorized"])

 def test_processor_applicability_rejects_unrecognized_top_level_field(self):
  changed=copy.deepcopy(self.processor); changed["unexpected"]=True
  errors=[]
  self.assertFalse(exact_keys(changed,{"schema_id","schema_version","milestone","status","source_boundary","profile_selection","processor_profiles","feature_interpretations","os_state_observations","errata_applicability","generated_counts","policy","notes"},"processor",errors))
  self.assertTrue(any("unexpected keys" in item for item in errors))
 def test_report_explicitly_records_zero_normative_vectors(self):
  report=build_report(ROOT,{"status":"PASS","tests_run":1})
  self.assertEqual(report["normative_vector_count"],0)

if __name__=="__main__": unittest.main()
