from __future__ import annotations
import copy, json, sys, tempfile, unittest
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT))
sys.path.insert(0,str(ROOT/"Tools"/"E3_6_7"))
from Tools.E3_6_7.corpus_gate import (
 ACTIVITIES, PINNED_BLOBS, build_report, coverage_projection,
 expected_coverage_rows, expected_discrepancy_ledger, expected_readiness,
 git_blob_sha1, load_json, release_gate_blockers, validate_catalog,
 validate_empty_corpus_manifest, validate_processor_applicability,
 validate_repository, validate_source_boundary
)

class E367CorpusReleaseGateTests(unittest.TestCase):
 @classmethod
 def setUpClass(cls):
  cls.source=load_json(ROOT/"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json")
  cls.catalog=load_json(ROOT/"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json")
  cls.processor=load_json(ROOT/"Docs/H4.0-E.3.6.6-Processor-Applicability.json")
  cls.taxonomy=load_json(ROOT/"Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json")
  cls.manifest=load_json(ROOT/"Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json")
  cls.readiness=load_json(ROOT/"Docs/H4.0-E.3.6.7-Corpus-Readiness.json")
  cls.discrepancy=load_json(ROOT/"Docs/H4.0-E.3.6.7-Discrepancy-Ledger.json")
 def test_repository_dependency_pins_and_blocked_gate_pass(self):
  errors,_=validate_repository(ROOT)
  self.assertEqual(errors,[])
 def test_exact_e365_boundary_remains_closed_by_exclusion(self):
  self.assertEqual(validate_source_boundary(self.source),[])
  self.assertEqual(self.source["current_release_boundary"]["normative_corpus_allowlist"],[])
 def test_source_matrix_requires_all_nine_activity_dimensions(self):
  changed=copy.deepcopy(self.source)
  changed["sources"][0]["activity_decisions"].pop("expected_result_publication")
  self.assertTrue(validate_source_boundary(changed))
 def test_source_normative_admission_cannot_be_fabricated(self):
  changed=copy.deepcopy(self.source)
  changed["sources"][0]["normative_admission"]=True
  self.assertTrue(any("admits a normative source" in x for x in validate_source_boundary(changed)))
 def test_catalog_must_have_zero_instruction_forms(self):
  self.assertEqual(validate_catalog(self.catalog),[])
  changed=copy.deepcopy(self.catalog)
  changed["instruction_forms"]=[{"form_id":"SYNTHETIC-ADD"}]
  self.assertTrue(any("forms must remain empty" in x for x in validate_catalog(changed)))
 def test_catalog_candidate_profile_must_remain_unselected(self):
  changed=copy.deepcopy(self.catalog)
  changed["profile"]["selection_status"]="SELECTED"
  self.assertTrue(any("profile must remain unselected" in x for x in validate_catalog(changed)))
 def test_processor_applicability_stays_empty(self):
  self.assertEqual(validate_processor_applicability(self.processor),[])
  changed=copy.deepcopy(self.processor)
  changed["feature_interpretations"]=[{"feature":"invented"}]
  self.assertTrue(validate_processor_applicability(changed))
 def test_taxonomy_has_25_cells_with_24_unknown_and_one_excluded(self):
  rows=self.taxonomy["entries"]
  self.assertEqual(len(rows),25)
  self.assertEqual(sum(r["disposition"]=="UNKNOWN_SOURCE" for r in rows),24)
  self.assertEqual(sum(r["disposition"]=="OUT_OF_SCOPE" for r in rows),1)
 def test_every_catalog_cell_maps_to_zero_normative_vectors(self):
  rows=expected_coverage_rows()
  self.assertEqual(len(rows),25)
  self.assertTrue(all(r["normative_vector_count"]==0 for r in rows))
 def test_unknown_source_cells_are_blocked_not_supported(self):
  rows=expected_coverage_rows()
  self.assertTrue(all(r["corpus_disposition"]=="BLOCKED_UNKNOWN_SOURCE" for r in rows if r["catalog_disposition"]=="UNKNOWN_SOURCE"))
 def test_excluded_amd_ppr_field_is_never_a_corpus_candidate(self):
  row=next(r for r in expected_coverage_rows() if r["coverage_id"]=="SOURCE.AMD_PPR_DERIVED_FIELDS")
  self.assertEqual(row["corpus_disposition"],"EXCLUDED")
  self.assertEqual(row["reason_code"],"AMD_PPR_DERIVED_FIELD_EXCLUSION")
 def test_existing_corpus_manifest_is_exactly_empty_and_not_frozen(self):
  self.assertEqual(validate_empty_corpus_manifest(self.manifest),[])
  self.assertEqual(self.manifest["vector_count"],0)
  self.assertEqual(self.manifest["vector_ids"],[])
  self.assertFalse(self.manifest["freeze_eligible"])
 def test_positive_vector_count_is_rejected(self):
  changed=copy.deepcopy(self.manifest)
  changed["vector_count"]=1
  self.assertTrue(validate_empty_corpus_manifest(changed))
 def test_nonempty_vector_ids_are_rejected(self):
  changed=copy.deepcopy(self.manifest)
  changed["vector_ids"]=["FAKE-VECTOR"]
  self.assertTrue(validate_empty_corpus_manifest(changed))
 def test_ready_for_review_state_is_rejected(self):
  changed=copy.deepcopy(self.manifest)
  changed["status"]="READY_FOR_REVIEW"
  self.assertTrue(validate_empty_corpus_manifest(changed))

 def test_release_gate_adapter_validates_and_omits_only_canonical_note(self):
  original=copy.deepcopy(self.manifest)
  blockers=release_gate_blockers(self.manifest)
  self.assertIn("no_qualified_vector_packages",blockers)
  self.assertEqual(self.manifest,original)
 def test_unknown_canonical_manifest_field_is_rejected_by_adapter(self):
  changed=copy.deepcopy(self.manifest)
  changed["unknown"]=True
  blockers=release_gate_blockers(changed)
  self.assertTrue(any("canonical manifest projection rejected" in x for x in blockers))

 def test_freeze_eligibility_cannot_be_promoted(self):
  changed=copy.deepcopy(self.manifest)
  changed["freeze_eligible"]=True
  self.assertTrue(validate_empty_corpus_manifest(changed))
 def test_existing_derivation_release_function_blocks_empty_package_set(self):
  blockers=release_gate_blockers(self.manifest)
  self.assertIn("corpus_status_not_READY_FOR_REVIEW",blockers)
  self.assertIn("source_scope_not_COMPLETE",blockers)
  self.assertIn("source_use_not_CLEARED",blockers)
  self.assertIn("freeze_eligible_not_true",blockers)
  self.assertIn("no_qualified_vector_packages",blockers)
 def test_discrepancy_ledger_does_not_claim_agreement(self):
  ledger=expected_discrepancy_ledger()
  self.assertEqual(ledger["status"],"NO_NORMATIVE_DERIVATIONS_PERFORMED")
  self.assertFalse(ledger["assessment_performed"])
  self.assertEqual(ledger["entries"],[])
  self.assertIn("does not assert",ledger["note"])
  self.assertIsNone(self.readiness["counts"]["unresolved_discrepancies"])
 def test_readiness_is_explicitly_blocked(self):
  self.assertEqual(self.readiness["status"],"BLOCKED_NO_NORMATIVE_AUTHORITY")
  self.assertEqual(len(self.readiness["release_gates"]),9)
  self.assertTrue(all(x["status"]=="BLOCKED" for x in self.readiness["release_gates"]))
 def test_readiness_never_claims_freeze_or_decoder_authority(self):
  self.assertEqual(self.readiness["counts"]["normative_vectors"],0)
  self.assertFalse(self.readiness["freeze"]["eligible"])
  self.assertFalse(self.readiness["freeze"]["performed"])
  self.assertFalse(self.readiness["decoder_implementation"]["authorized"])
 def test_readiness_and_coverage_projection_are_deterministic(self):
  self.assertEqual(self.readiness,expected_readiness({"source":self.source,"catalog":self.catalog,"processor":self.processor,"taxonomy":self.taxonomy,"manifest":self.manifest}))
  actual=(ROOT/"Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv").read_text(encoding="utf-8")
  self.assertEqual(actual,coverage_projection(self.taxonomy["entries"]))
 def test_git_blob_pin_is_stable_across_windows_line_endings(self):
  self.assertEqual(git_blob_sha1(b"alpha\r\nbeta\r\n"),git_blob_sha1(b"alpha\nbeta\n"))
 def test_duplicate_json_keys_are_rejected(self):
  with tempfile.TemporaryDirectory() as tmp:
   p=Path(tmp)/"dup.json"
   p.write_text('{"x":1,"x":2}',encoding="utf-8")
   with self.assertRaises(ValueError): load_json(p)
 def test_utf8_bom_is_rejected(self):
  with tempfile.TemporaryDirectory() as tmp:
   p=Path(tmp)/"bom.json"
   p.write_bytes(b"\xef\xbb\xbf{}")
   with self.assertRaises(ValueError): load_json(p)
 def test_report_separates_gate_success_from_corpus_acceptance(self):
  report=build_report(ROOT,{"status":"PASS","tests_run":1})
  self.assertEqual(report["qualification_status"],"LOCAL_VALIDATION_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY" if sys.platform!="win32" else "WINDOWS_CI_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY")
  self.assertEqual(report["milestone_acceptance_status"],"BLOCKED_NO_NORMATIVE_AUTHORITY")
  self.assertEqual(report["normative_vectors"],0)
  self.assertFalse(report["decoder_implementation_authorized"])

if __name__=="__main__":
 unittest.main()
