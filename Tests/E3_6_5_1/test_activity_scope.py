import copy,json,sys,unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"Tools"/"E3_6_5_1"))
from source_activity_scope import scope_binding_sha256,validate_scope_matrix
class ActivityScopeMatrixTests(unittest.TestCase):
 @classmethod
 def setUpClass(cls):
  cls.audit=json.loads((ROOT/"Docs"/"H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json").read_text(encoding="utf-8"))
  cls.matrix=json.loads((ROOT/"Docs"/"H4.0-E.3.6.5.1-Activity-Scope-Matrix.json").read_text(encoding="utf-8"))
 def test_current_matrix_valid_and_fail_closed(self):
  self.assertEqual(validate_scope_matrix(self.audit,self.matrix),[])
  self.assertEqual(self.matrix["governance"]["normative_vector_count"],0)
  self.assertFalse(self.matrix["governance"]["b2_payload_acquisition_authorized"])
  self.assertEqual(sum(v=="ELIGIBLE" for s in self.matrix["scope_records"] for v in s["activity_decisions"].values()),0)
 def test_all_audit_sources_covered(self):
  self.assertEqual({s["source_id"] for s in self.matrix["scope_records"]},{s["id"] for s in self.audit["sources"]})
 def test_capture_hash_not_verified_content(self):
  s=self.matrix["scope_records"][0]; e=next(x for x in s["evidence"] if x["evidence_id"]=="isa-notice")
  self.assertEqual(e["digest_status"],"CAPTURED_SHA256"); self.assertFalse(e["body_retained"]); self.assertFalse(e["content_reviewed"])
  changed=copy.deepcopy(self.matrix); changed["scope_records"][0]["activity_decisions"]["parsing_text_mining"]="ELIGIBLE"
  self.assertTrue(validate_scope_matrix(self.audit,changed))
 def test_duplicate_scope_rejected(self):
  m=copy.deepcopy(self.matrix); m["scope_records"].append(copy.deepcopy(m["scope_records"][0]))
  self.assertTrue(any("duplicate scope_id" in x for x in validate_scope_matrix(self.audit,m)))
 def test_unknown_source_rejected(self):
  m=copy.deepcopy(self.matrix); m["scope_records"][0]["source_id"]="not-a-source"
  self.assertTrue(any("unknown source_id" in x for x in validate_scope_matrix(self.audit,m)))
 def test_closed_activity_set_required(self):
  m=copy.deepcopy(self.matrix); del m["scope_records"][0]["activity_decisions"]["commercial_use"]
  self.assertTrue(any("closed activity set" in x for x in validate_scope_matrix(self.audit,m)))
 def test_bad_evidence_hash_rejected(self):
  m=copy.deepcopy(self.matrix); m["scope_records"][0]["evidence"][0]["sha256"]="not-a-sha256"
  self.assertTrue(any("valid SHA-256" in x for x in validate_scope_matrix(self.audit,m)))
 def test_uncaptured_payload_cannot_be_verified(self):
  m=copy.deepcopy(self.matrix); s=m["scope_records"][0]; s["target_identity"]["status"]="VERIFIED"; s["activity_decisions"]["automated_retrieval"]="ELIGIBLE"
  self.assertTrue(any("requires a valid SHA-256" in x or "VERIFIED target artifact bytes" in x for x in validate_scope_matrix(self.audit,m)))
 def test_amd_ppr_is_hard_excluded(self):
  m=copy.deepcopy(self.matrix); s=next(x for x in m["scope_records"] if x["scope_type"]=="AMD_PPR_DERIVED")
  s["permanent_exclusion"]=False; s["activity_decisions"]["human_review"]="LIMITED"
  self.assertTrue(any("AMD-derived source scope" in x for x in validate_scope_matrix(self.audit,m)))
 def test_amd_apm_is_hard_excluded(self):
  m=copy.deepcopy(self.matrix); s=next(x for x in m["scope_records"] if x["scope_type"]=="AMD_APM_DERIVED")
  s["activity_decisions"]["commercial_use"]="ELIGIBLE"
  self.assertTrue(any("permanently excluded" in x or "must all remain EXCLUDED" in x for x in validate_scope_matrix(self.audit,m)))
 def test_parent_exclusion_cannot_be_bypassed(self):
  m=copy.deepcopy(self.matrix); s=next(x for x in m["scope_records"] if x["source_id"]=="intel-sdm-normative-input")
  s["activity_decisions"]["parsing_text_mining"]="ELIGIBLE"
  self.assertTrue(any("cannot exceed its source-level decision" in x or "excluded source" in x for x in validate_scope_matrix(self.audit,m)))
 def test_pending_review_cannot_invent_reviewer(self):
  m=copy.deepcopy(self.matrix); m["scope_records"][0]["independent_review"]["reviewer_identity"]="invented"
  self.assertTrue(any("must not fabricate reviewer" in x for x in validate_scope_matrix(self.audit,m)))
 def test_accepted_review_requires_independence_and_scope_binding(self):
  m=copy.deepcopy(self.matrix); s=m["scope_records"][0]
  s["independent_review"]={"status":"ACCEPTED","reviewer_identity":"Reviewer","reviewer_qualifications":"Qualified","independent_of_preparer":False,"reviewed_scope_sha256":"0"*64,"review_digest_sha256":"1"*64,"content_reviewed":True}
  err=validate_scope_matrix(self.audit,m)
  self.assertTrue(any("must be independent" in x or "does not bind the exact current scope" in x for x in err))
 def test_null_and_non_string_activity_values_fail_closed_without_exception(self):
  m=copy.deepcopy(self.matrix); m["required_activities"]=None
  self.assertTrue(validate_scope_matrix(self.audit,m))
  m=copy.deepcopy(self.matrix); m["scope_records"][0]["activity_decisions"]["human_review"]=[]
  self.assertTrue(validate_scope_matrix(self.audit,m))
 def test_unhashable_and_malformed_json_values_fail_closed_without_exception(self):
  mutations=[
   lambda m:m.update({"required_activities":[[]]}),
   lambda m:m["scope_records"][0].update({"source_id":[]}),
   lambda m:m["scope_records"][0].update({"scope_type":[]}),
   lambda m:m["scope_records"][0]["target_identity"].update({"status":[]}),
   lambda m:m["scope_records"][0]["evidence"][0].update({"digest_status":[]}),
  ]
  for mutate in mutations:
   m=copy.deepcopy(self.matrix); mutate(m)
   self.assertTrue(validate_scope_matrix(self.audit,m))
 def test_binding_changes_when_scope_changes(self):
  s=copy.deepcopy(self.matrix["scope_records"][0]); old=scope_binding_sha256(s); s["activity_decisions"]["commercial_use"]="EXCLUDED"
  self.assertNotEqual(old,scope_binding_sha256(s))
 def test_structurally_valid_review_fixture_cannot_authorize_without_authentication(self):
  a=copy.deepcopy(self.audit); m=copy.deepcopy(self.matrix); src=next(x for x in a["sources"] if x["id"]=="isa-database-x86")
  src["activity_decisions"]["human_review"]="ELIGIBLE"; s=m["scope_records"][0]
  s["target_identity"]={"status":"VERIFIED","sha256":"a"*64,"revision_pinned":True}; s["rights_status"]="VERIFIED"; s["provenance_status"]="VERIFIED"
  for e in s["evidence"]: e["digest_status"]="VERIFIED"; e["verified_copy_available"]=True; e["content_reviewed"]=True
  s["activity_decisions"]["human_review"]="ELIGIBLE"
  s["independent_review"]={"status":"ACCEPTED","reviewer_identity":"independent-reviewer-id","reviewer_qualifications":"documented qualifications","independent_of_preparer":True,"reviewed_scope_sha256":None,"review_digest_sha256":"b"*64,"content_reviewed":True}
  s["independent_review"]["reviewed_scope_sha256"]=scope_binding_sha256(s)
  errors=validate_scope_matrix(a,m)
  self.assertTrue(any("authenticated review attestation has not been verified" in x for x in errors))
if __name__=="__main__": unittest.main(verbosity=2)
