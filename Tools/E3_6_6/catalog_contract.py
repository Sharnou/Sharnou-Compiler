#!/usr/bin/env python3
"""Fail-closed, source-neutral E.3.6.6 catalog and applicability validator."""
from __future__ import annotations
import argparse, csv, hashlib, io, json, os, platform
from pathlib import Path

BRANCH = "audit/h4-e36-2-decoder-contract"
BASE_COMMIT = "0ad615cbfcc049f9f4c55c2fc2ae3ec5777bd4ac"
SOURCE_BLOB = "1933229fc2c7e8896a47a41c833acbfdc0cde7c2"
VECTOR_BLOB = "61fe7486176ae939c6e8485215bfb0e0202d66cd"
SOURCE_PATH = "Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json"
VECTOR_PATH = "Schemas/E3.6.3/amd64-decoder-vector.schema.json"
ACTIVITIES = {"human_review","local_retention","automated_retrieval","parsing_text_mining","independent_derivation","ci_processing","expected_result_publication","redistribution","commercial_use"}
VENDOR_BLOCKED = {"intel-sdm-revision-093","amd-apm-rev-boundary","amd-ppr-derived-third-party-fields"}
TAXONOMY = [["MAP.LEGACY_ONE_BYTE","opcode_map","Legacy one-byte map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F","opcode_map","Legacy 0F-escaped map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F38","opcode_map","Legacy 0F 38 map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F3A","opcode_map","Legacy 0F 3A map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PREFIX.LEGACY_GROUPS","prefix","Legacy prefix groups and ordering","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PREFIX.REX_INTERACTIONS","prefix","REX prefix interactions","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.MODRM","addressing","ModRM addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.SIB","addressing","SIB addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.VSIB","addressing","VSIB addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LAYOUT.DISPLACEMENT","layout","Displacement widths and layouts","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LAYOUT.IMMEDIATE","layout","Immediate widths and layouts","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["CONTROL.RELATIVE","control_flow","Relative control-flow encodings and target calculation","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.VEX","encoding_family","VEX encoding family and map selection","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.EVEX","encoding_family","EVEX encoding family, vector length and decorator fields","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.XOP_OTHER_VENDOR","encoding_family","XOP and other vendor-specific encoding families","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LEGALITY.RESERVED_UNDEFINED_INVALID","legality","Reserved, undefined, invalid and mode-restricted encodings","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["OPERANDS.REGISTER_CLASS_WIDTH","operand_model","Register classes and width variants","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["OPERANDS.TEMPLATES","operand_model","Operand templates and operand-order rules","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.EXECUTION_MODE","profile","Execution-mode predicates","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.OPERAND_SIZE","profile","Operand-size defaults and overrides","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.ADDRESS_SIZE","profile","Address-size defaults and overrides","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.CPU_FEATURES","processor_applicability","Architectural CPU-feature predicates","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.OS_STATE","processor_applicability","OS-enabled extended-state prerequisites","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.ERRATA_STEPPING","processor_applicability","Product, family/model/stepping and errata applicability","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["SOURCE.AMD_PPR_DERIVED_FIELDS","source_provenance","AMD PPR-derived third-party processor/feature fields","OUT_OF_SCOPE","AMD_PPR_DERIVED_FIELD_EXCLUSION"]]
CSV_HEADER = ["coverage_id","dimension","category","disposition","source_id","reason_code"]
ARTIFACT_PATHS = [
 "Schemas/E3.6.6/amd64-instruction-form.schema.json",
 "Schemas/E3.6.6/amd64-processor-profile.schema.json",
 "Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json",
 "Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json",
 "Docs/H4.0-E.3.6.6-Processor-Applicability.json",
 "Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv",
 "Docs/H4.0-E.3.6.6-AMD64-Catalog-and-Applicability.md",
 "Tools/E3_6_6/catalog_contract.py",
 "Tests/E3_6_6/test_catalog_contract.py",
 "Tests/E3_6_6/run_tests.py",
 ".github/workflows/e3-6-6-catalog-contract.yml",
 SOURCE_PATH,VECTOR_PATH
]
def git_blob_sha1(data):
 # Windows checkout may materialize repository LF text as CRLF. Normalize
 # that checkout-only transformation before computing the canonical Git blob ID.
 normalized=data.replace(b"\r\n",b"\n")
 return hashlib.sha1(b"blob "+str(len(normalized)).encode("ascii")+b"\0"+normalized).hexdigest()
def pairs_no_duplicates(pairs):
 result={}
 for key,value in pairs:
  if key in result: raise ValueError("duplicate JSON key: "+str(key))
  result[key]=value
 return result
def load_json(path):
 raw=path.read_bytes()
 if raw.startswith(b"\xef\xbb\xbf"): raise ValueError(str(path)+" has UTF-8 BOM")
 return json.loads(raw.decode("utf-8",errors="strict"),object_pairs_hook=pairs_no_duplicates)
def is_object(value): return isinstance(value,dict)
def exact_keys(value,expected,label,errors):
 if not is_object(value):
  errors.append(label+" must be an object")
  return False
 missing=set(expected)-set(value)
 extra=set(value)-set(expected)
 if missing: errors.append(label+" missing keys: "+", ".join(sorted(missing)))
 if extra: errors.append(label+" unexpected keys: "+", ".join(sorted(extra)))
 return not missing and not extra
def source_boundary_errors(decision):
 errors=[]
 if not is_object(decision): return ["source boundary must be an object"]
 boundary=decision.get("current_release_boundary")
 if not is_object(boundary): return ["source boundary current_release_boundary must be an object"]
 expected={
  "normative_corpus_allowlist":[],"normative_supported_instruction_forms":0,"normative_vector_count":0,
  "corpus_status":"NOT_FROZEN","corpus_freeze_eligible":False,"decoder_implementation_authorized":False,
  "vendor_source_acquisition_enabled":False,"candidate_payload_acquisition_authorized":False,
  "normative_expected_result_publication_authorized":False,
  "support_claim":"NO_NORMATIVE_AMD64_INSTRUCTION_SEMANTICS_CLAIM"
 }
 for key,value in expected.items():
  if boundary.get(key)!=value: errors.append("source boundary "+key+" must remain "+repr(value))
 if decision.get("schema_id")!="SHARNOU-E3.6.5-CURRENT-RELEASE-SOURCE-BOUNDARY": errors.append("source boundary schema_id mismatch")
 if decision.get("branch")!=BRANCH: errors.append("source boundary branch mismatch")
 if decision.get("disposition")!="NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE": errors.append("source boundary must remain closed by exclusion")
 if decision.get("legal_conclusion") is not False: errors.append("source boundary must not claim a legal conclusion")
 rows=decision.get("sources")
 if not isinstance(rows,list) or not rows: return errors+["source boundary sources must be a non-empty array"]
 seen=set()
 for index,row in enumerate(rows):
  label="source boundary sources["+str(index)+"]"
  if not is_object(row):
   errors.append(label+" must be an object")
   continue
  source_id=row.get("id")
  if not isinstance(source_id,str) or not source_id: errors.append(label+" id must be a non-empty string")
  elif source_id in seen: errors.append("duplicate source ID "+source_id)
  else: seen.add(source_id)
  if row.get("normative_admission") is not False: errors.append(label+" normative_admission must be false")
  activities=row.get("activity_decisions")
  if not is_object(activities) or set(activities)!=ACTIVITIES:
   errors.append(label+" activity matrix must use exact nine activities")
  else:
   for activity,status in activities.items():
    if not isinstance(status,str) or status not in {"LIMITED","EXCLUDED","NOT_ADJUDICATED"}:
     errors.append(label+" has forbidden activity status for "+str(activity))
    if isinstance(source_id,str) and source_id in VENDOR_BLOCKED and activity in {
     "automated_retrieval","parsing_text_mining","independent_derivation","ci_processing",
     "expected_result_publication","redistribution","commercial_use"
    } and status!="EXCLUDED":
     errors.append(label+" re-enables excluded vendor activity "+str(activity))
  if source_id=="amd-ppr-derived-third-party-fields" and is_object(activities) and any(x!="EXCLUDED" for x in activities.values()):
   errors.append("AMD PPR-derived third-party fields must remain excluded for every activity")
 return errors
def expected_taxonomy():
 return [
  {"coverage_id":i,"dimension":d,"category":c,"disposition":status,
   "source_id":"amd-ppr-derived-third-party-fields" if status=="OUT_OF_SCOPE" else None,
   "reason_code":reason}
  for i,d,c,status,reason in TAXONOMY
 ]
def csv_projection(rows):
 out=io.StringIO(newline="")
 writer=csv.writer(out,lineterminator="\n")
 writer.writerow(CSV_HEADER)
 for row in sorted(rows,key=lambda item:item["coverage_id"]):
  writer.writerow([row["coverage_id"],row["dimension"],row["category"],row["disposition"],row["source_id"] or "",row["reason_code"]])
 return out.getvalue()
def schema_errors(schema,expected_id,required,conditional,label):
 errors=[]
 if not is_object(schema): return [label+" must be an object"]
 if schema.get("$schema")!="https://json-schema.org/draft/2020-12/schema": errors.append(label+" must declare JSON Schema 2020-12")
 if schema.get("$id")!=expected_id: errors.append(label+" $id mismatch")
 if schema.get("type")!="object" or schema.get("additionalProperties") is not False: errors.append(label+" must be a closed object")
 properties=schema.get("properties")
 required_list=schema.get("required")
 if not is_object(properties) or not isinstance(required_list,list) or not all(isinstance(x,str) for x in required_list):
  errors.append(label+" required/properties contract malformed")
 elif set(properties)!=set(required) or set(required_list)!=set(required):
  errors.append(label+" required/properties contract mismatch")
 all_of=schema.get("allOf")
 if not isinstance(all_of,list) or not all_of:
  errors.append(label+" source-backed admission condition missing")
 else:
  expected_marker="SUPPORTED" if conditional=="SUPPORTED" else "SOURCE_BACKED"
  serialized=json.dumps(all_of,sort_keys=True)
  if expected_marker not in serialized or "INDEPENDENTLY_REVIEWED" not in serialized:
   errors.append(label+" source evidence and independent review guard missing")
 return errors
def validate_repository(root):
 errors=[]
 paths={
  "source":root/SOURCE_PATH,"vector":root/VECTOR_PATH,
  "taxonomy":root/"Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json",
  "catalog":root/"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json",
  "processor":root/"Docs/H4.0-E.3.6.6-Processor-Applicability.json",
  "csv":root/"Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv",
  "instruction_schema":root/"Schemas/E3.6.6/amd64-instruction-form.schema.json",
  "processor_schema":root/"Schemas/E3.6.6/amd64-processor-profile.schema.json"
 }
 data={}
 for name,path in paths.items():
  try:
   if name=="csv":
    raw=path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"): errors.append("coverage CSV must not contain UTF-8 BOM")
    data[name]=raw.replace(b"\r\n",b"\n").decode("utf-8",errors="strict")
   else: data[name]=load_json(path)
  except (OSError,UnicodeError,ValueError,json.JSONDecodeError) as exc:
   errors.append(name+" cannot be loaded: "+str(exc))
 if errors: return errors,data
 if git_blob_sha1(paths["source"].read_bytes())!=SOURCE_BLOB: errors.append("E.3.6.5 source-boundary Git blob pin mismatch")
 if git_blob_sha1(paths["vector"].read_bytes())!=VECTOR_BLOB: errors.append("E.3.6.3 vector-contract Git blob pin mismatch")
 errors.extend(source_boundary_errors(data["source"]))
 rows=expected_taxonomy()
 taxonomy=data["taxonomy"]
 if not exact_keys(taxonomy,{"schema_id","schema_version","milestone","status","description","provenance","entries"},"taxonomy",errors): taxonomy={}
 if taxonomy.get("schema_id")!="SHARNOU.E3.6.6.COVERAGE_TAXONOMY" or taxonomy.get("schema_version")!="1.0.0" or taxonomy.get("milestone")!="E.3.6.6" or taxonomy.get("status")!="SOURCE_NEUTRAL_INDEX_ONLY":
  errors.append("taxonomy identity/status mismatch")
 if taxonomy.get("entries")!=rows: errors.append("taxonomy rows differ from the exact source-neutral inventory")
 provenance=taxonomy.get("provenance")
 if not exact_keys(provenance,{"source_boundary_path","source_boundary_git_blob_sha1","existing_vector_contract_path","existing_vector_contract_git_blob_sha1","note"},"taxonomy provenance",errors): provenance={}
 if provenance.get("source_boundary_path")!=SOURCE_PATH or provenance.get("source_boundary_git_blob_sha1")!=SOURCE_BLOB or provenance.get("existing_vector_contract_path")!=VECTOR_PATH or provenance.get("existing_vector_contract_git_blob_sha1")!=VECTOR_BLOB:
  errors.append("taxonomy provenance pins mismatch")
 catalog=data["catalog"]
 ckeys={"schema_id","schema_version","milestone","repository","branch","basis_commit","milestone_status","blocker","source_boundary","profile","instruction_forms","coverage_taxonomy_path","coverage_csv_path","generated_counts","generation","hard_stops"}
 if not exact_keys(catalog,ckeys,"catalog",errors): catalog={}
 if catalog.get("schema_id")!="SHARNOU.E3.6.6.AMD64_COVERAGE_CATALOG" or catalog.get("schema_version")!="1.0.0" or catalog.get("milestone")!="E.3.6.6" or catalog.get("repository")!="Sharnou/Sharnou-Compiler" or catalog.get("branch")!=BRANCH or catalog.get("basis_commit")!=BASE_COMMIT:
  errors.append("catalog identity/basis mismatch")
 if catalog.get("milestone_status")!="PARTIAL_BLOCKED" or catalog.get("blocker")!="BLOCKED_NO_NORMATIVE_AUTHORITY":
  errors.append("catalog must remain PARTIAL_BLOCKED / BLOCKED_NO_NORMATIVE_AUTHORITY")
 expected_source={
  "decision_path":SOURCE_PATH,"decision_git_blob_sha1":SOURCE_BLOB,"disposition":"NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE",
  "normative_allowlist_count":0,"normative_supported_instruction_forms":0,"normative_vector_count":0,
  "corpus_status":"NOT_FROZEN","decoder_implementation_authorized":False,"legal_conclusion":"NONE_RECORDED"
 }
 if catalog.get("source_boundary")!=expected_source: errors.append("catalog source-boundary evidence mismatch")
 expected_profile={
  "profile_id":"SHARNOU.AMD64.CANDIDATE.UNSELECTED","selection_status":"UNSELECTED",
  "candidate_execution_mode":"AMD64_LONG_MODE","profile_scope_status":"BLOCKED_NO_NORMATIVE_AUTHORITY",
  "architectural_baseline":None,"extension_profile":None,"operand_size_policy":None,"address_size_policy":None,
  "vendor_policy":None,"processor_applicability_status":"UNKNOWN_SOURCE"
 }
 profile=catalog.get("profile")
 if not is_object(profile) or any(profile.get(k)!=v for k,v in expected_profile.items()) or not isinstance(profile.get("note"),str):
  errors.append("catalog profile must remain unselected and source-unknown")
 if catalog.get("instruction_forms")!=[]: errors.append("instruction forms must remain empty without normative authority")
 unknown=sum(1 for row in rows if row["disposition"]=="UNKNOWN_SOURCE")
 out_scope=sum(1 for row in rows if row["disposition"]=="OUT_OF_SCOPE")
 expected_counts={"instruction_forms":0,"supported_instruction_forms":0,"unknown_source_instruction_forms":0,"out_of_scope_instruction_forms":0,"coverage_cells":len(rows),"coverage_cells_by_disposition":{"UNKNOWN_SOURCE":unknown,"OUT_OF_SCOPE":out_scope}}
 if catalog.get("generated_counts")!=expected_counts: errors.append("catalog counts do not reconcile with enumerated coverage")
 if catalog.get("coverage_taxonomy_path")!="Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json" or catalog.get("coverage_csv_path")!="Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv":
  errors.append("catalog coverage path mismatch")
 if catalog.get("generation")!={"algorithm_id":"SHARNOU-E3.6.6-COVERAGE-ENUMERATOR-1","deterministic":True,"count_origin":"RECOMPUTED_FROM_INSTRUCTION_FORMS_AND_TAXONOMY","supported_form_claims_authorized":False}:
  errors.append("catalog generation metadata mismatch")
 stops=catalog.get("hard_stops")
 if not isinstance(stops,list) or len(stops)<5 or not all(isinstance(x,str) and x for x in stops): errors.append("catalog hard-stop list incomplete")
 processor=data["processor"]
 exact_keys(processor,{"schema_id","schema_version","milestone","status","source_boundary","profile_selection","processor_profiles","feature_interpretations","os_state_observations","errata_applicability","generated_counts","policy","notes"},"processor applicability",errors)
 if processor.get("schema_id")!="SHARNOU.E3.6.6.AMD64_PROCESSOR_APPLICABILITY" or processor.get("schema_version")!="1.0.0" or processor.get("milestone")!="E.3.6.6" or processor.get("status")!="BLOCKED_NO_NORMATIVE_AUTHORITY":
  errors.append("processor applicability identity/status mismatch")
 if processor.get("source_boundary")!=expected_source: errors.append("processor source-boundary evidence mismatch")
 if processor.get("profile_selection")!={"profile_id":"SHARNOU.AMD64.CANDIDATE.UNSELECTED","selection_status":"UNSELECTED"}: errors.append("processor profile must remain unselected")
 for key in ("processor_profiles","feature_interpretations","os_state_observations","errata_applicability"):
  if processor.get(key)!=[]: errors.append("processor "+key+" must remain empty")
 expected_processor_counts={"processor_profiles":0,"feature_interpretations":0,"os_state_observations":0,"errata_applicability":0,"source_backed_applicability_claims":0,"observed_only_claims":0}
 if processor.get("generated_counts")!=expected_processor_counts: errors.append("processor applicability counts must remain zero")
 policy={"raw_cpuid_is_observation_only":True,"cpuid_bit_alone_authorizes_instruction":False,"family_name_inference_allowed":False,"cross_vendor_feature_inference_allowed":False,"os_state_required_when_architecture_requires_it":True,"microcode_and_stepping_are_unknown_unless_measured_and_sourced":True,"amd_ppr_derived_third_party_fields_allowed":False}
 if processor.get("policy")!=policy: errors.append("processor no-inference or AMD PPR exclusion policy mismatch")
 if not isinstance(processor.get("notes"),list) or not processor["notes"] or not all(isinstance(x,str) and x for x in processor["notes"]): errors.append("processor notes missing")
 errors.extend(schema_errors(data["instruction_schema"],"urn:sharnou:e3.6.6:amd64-instruction-form:1.0.0",["schema_id","schema_version","form_id","profile_id","encoding_family","opcode_map_id","opcode_selector","prefix_constraints","modrm_constraints","sib_constraints","operand_templates","displacement_layout","immediate_layout","execution_mode","feature_requirements","os_state_requirements","errata_references","provenance","review_status","support_disposition","reason_code"],"SUPPORTED","instruction schema"))
 errors.extend(schema_errors(data["processor_schema"],"urn:sharnou:e3.6.6:amd64-processor-profile:1.0.0",["schema_id","schema_version","profile_id","vendor_identity","processor_identity","cpuid_observations","feature_interpretations","os_state_observations","errata_applicability","source_evidence","applicability_disposition","review_status","reason_code"],"SOURCE_BACKED","processor schema"))
 if data["csv"]!=csv_projection(rows): errors.append("coverage CSV differs from deterministic taxonomy projection")
 return errors,data
def build_report(root,test_result=None):
 errors,data=validate_repository(root)
 hashes={}
 for relative in ARTIFACT_PATHS:
  try: hashes[relative]=hashlib.sha256((root/relative).read_bytes()).hexdigest()
  except OSError: hashes[relative]=None
 rows=data.get("taxonomy",{}).get("entries",[]) if is_object(data.get("taxonomy")) else []
 report={
  "schema_id":"SHARNOU.E3.6.6.WINDOWS_QUALIFICATION_REPORT","schema_version":"1.0.0",
  "milestone":"E.3.6.6","milestone_acceptance_status":"PARTIAL_BLOCKED","blocking_reason":"BLOCKED_NO_NORMATIVE_AUTHORITY",
  "qualification_status":"BLOCKED_NO_NORMATIVE_AUTHORITY" if errors or (test_result and test_result.get("status")!="PASS") else "SOURCE_NEUTRAL_SCAFFOLDING_VALIDATION_PASS",
  "repository":"Sharnou/Sharnou-Compiler",
  "branch":os.environ.get("QUALIFIED_SOURCE_BRANCH",os.environ.get("GITHUB_REF_NAME",BRANCH)),
  "commit":os.environ.get("QUALIFIED_SOURCE_HEAD",os.environ.get("GITHUB_SHA","NOT_AVAILABLE")),
  "workflow_run_id":os.environ.get("GITHUB_RUN_ID","NOT_AVAILABLE"),"workflow_run_attempt":os.environ.get("GITHUB_RUN_ATTEMPT","NOT_AVAILABLE"),
  "runner_os":platform.platform(),"python_version":platform.python_version(),
  "source_boundary_git_blob_sha1":SOURCE_BLOB,"vector_contract_git_blob_sha1":VECTOR_BLOB,
  "normative_source_allowlist_count":0,"instruction_form_count":0,"supported_instruction_form_count":0,"normative_vector_count":0,
  "coverage_cell_count":len(rows),
  "coverage_cells_by_disposition":{"UNKNOWN_SOURCE":sum(1 for row in rows if row.get("disposition")=="UNKNOWN_SOURCE"),"OUT_OF_SCOPE":sum(1 for row in rows if row.get("disposition")=="OUT_OF_SCOPE")},
  "processor_profile_count":0,"feature_interpretation_count":0,"os_state_observation_count":0,"errata_applicability_count":0,
  "corpus_status":"NOT_FROZEN","decoder_implementation_authorized":False,
  "validation_errors":errors,"file_sha256":hashes,"test_result":test_result or {"status":"NOT_RUN"},
  "execution_scope":{"vendor_payload_acquisition":"NOT_PERFORMED","instruction_decode":"NOT_PERFORMED","normative_vector_generation":"NOT_PERFORMED","corpus_freeze":"NOT_PERFORMED","decoder_implementation":"NOT_PERFORMED","processor_hardware_probing":"NOT_PERFORMED"}
 }
 return report
def main(argv=None):
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument("--root",type=Path,default=Path(__file__).resolve().parents[2])
 parser.add_argument("--report",type=Path,default=None)
 parser.add_argument("--json",action="store_true")
 args=parser.parse_args(argv)
 report=build_report(args.root)
 if args.report:
  args.report.parent.mkdir(parents=True,exist_ok=True)
  args.report.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
 if args.json: print(json.dumps(report,indent=2,sort_keys=True))
 else:
  print("E.3.6.6 source-neutral validator: "+("PASS" if not report["validation_errors"] else "FAIL"))
  print("Coverage cells: 25 (24 UNKNOWN_SOURCE / 1 OUT_OF_SCOPE); forms: 0; processor profiles: 0")
  print("Corpus: NOT_FROZEN; Decoder A/B authorized: false")
  for error in report["validation_errors"]: print("ERROR: "+error)
 return 0 if not report["validation_errors"] else 1
if __name__=="__main__": raise SystemExit(main())
