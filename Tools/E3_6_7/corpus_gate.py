#!/usr/bin/env python3
"""Fail-closed E.3.6.7 normative corpus release dependency gate.

This validates that the current blocked release state remains blocked. It never
creates vectors, package candidates, expected decode results, or freeze records.
"""
from __future__ import annotations
import argparse, csv, hashlib, io, json, os, platform, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from Tools.E3_6_3_C.derivation_package import CorpusReleaseError, validate_corpus_release_candidate

BRANCH = "audit/h4-e36-2-decoder-contract"
PINNED_BLOBS = {"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json":"1933229fc2c7e8896a47a41c833acbfdc0cde7c2","Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json":"db1937528a692b9f38decc9c41d8acb8f7bf9636","Docs/H4.0-E.3.6.6-Processor-Applicability.json":"2fa35544a4da615c5793a23ee53b789bec766b44","Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json":"8734ca5c18a3e0476b5ff47afd85ef7346c0a5a8","Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json":"f64e2094966e165d95ce6733c03b8b660f4459cd","Schemas/E3.6.3/amd64-decoder-vector.schema.json":"61fe7486176ae939c6e8485215bfb0e0202d66cd","Tools/E3_6_3_C/derivation_package.py":"fa881058c550ffa1a5b7440dc089dbd13925f0d3","Tools/E3_6_6/catalog_contract.py":"125c534ff2d0350e3826e8deba159be99a1ff7fd"}
TAXONOMY = [["MAP.LEGACY_ONE_BYTE","opcode_map","Legacy one-byte map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F","opcode_map","Legacy 0F-escaped map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F38","opcode_map","Legacy 0F 38 map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["MAP.LEGACY_0F3A","opcode_map","Legacy 0F 3A map","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PREFIX.LEGACY_GROUPS","prefix","Legacy prefix groups and ordering","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PREFIX.REX_INTERACTIONS","prefix","REX prefix interactions","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.MODRM","addressing","ModRM addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.SIB","addressing","SIB addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ADDRESS.VSIB","addressing","VSIB addressing forms and constraints","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LAYOUT.DISPLACEMENT","layout","Displacement widths and layouts","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LAYOUT.IMMEDIATE","layout","Immediate widths and layouts","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["CONTROL.RELATIVE","control_flow","Relative control-flow encodings and target calculation","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.VEX","encoding_family","VEX encoding family and map selection","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.EVEX","encoding_family","EVEX encoding family, vector length and decorator fields","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["ENCODING.XOP_OTHER_VENDOR","encoding_family","XOP and other vendor-specific encoding families","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["LEGALITY.RESERVED_UNDEFINED_INVALID","legality","Reserved, undefined, invalid and mode-restricted encodings","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["OPERANDS.REGISTER_CLASS_WIDTH","operand_model","Register classes and width variants","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["OPERANDS.TEMPLATES","operand_model","Operand templates and operand-order rules","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.EXECUTION_MODE","profile","Execution-mode predicates","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.OPERAND_SIZE","profile","Operand-size defaults and overrides","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.ADDRESS_SIZE","profile","Address-size defaults and overrides","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.CPU_FEATURES","processor_applicability","Architectural CPU-feature predicates","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.OS_STATE","processor_applicability","OS-enabled extended-state prerequisites","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["PROFILE.ERRATA_STEPPING","processor_applicability","Product, family/model/stepping and errata applicability","UNKNOWN_SOURCE","NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE"],["SOURCE.AMD_PPR_DERIVED_FIELDS","source_provenance","AMD PPR-derived third-party processor/feature fields","OUT_OF_SCOPE","AMD_PPR_DERIVED_FIELD_EXCLUSION"]]
ACTIVITIES = {
 "human_review","local_retention","automated_retrieval","parsing_text_mining",
 "independent_derivation","ci_processing","expected_result_publication","redistribution","commercial_use"
}
ARTIFACT_PATHS = [
 "Schemas/E3.6.7/amd64-corpus-release-gate.schema.json",
 "Docs/H4.0-E.3.6.7-Corpus-Release-Gate.md",
 "Docs/H4.0-E.3.6.7-Corpus-Readiness.json",
 "Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv",
 "Docs/H4.0-E.3.6.7-Discrepancy-Ledger.json",
 "Tools/E3_6_7/corpus_gate.py",
 "Tests/E3_6_7/test_corpus_gate.py",
 "Tests/E3_6_7/run_tests.py",
 ".github/workflows/e3-6-7-corpus-gate.yml",
 *PINNED_BLOBS.keys()
]
def git_blob_sha1(raw: bytes) -> str:
    # Windows checkout may expand text files to CRLF; Git stores canonical LF.
    normalized = raw.replace(b"\r\n", b"\n")
    return hashlib.sha1(b"blob " + str(len(normalized)).encode("ascii") + b"\0" + normalized).hexdigest()

def _pairs_no_duplicates(pairs):
    value = {}
    for key, item in pairs:
        if key in value:
            raise ValueError("duplicate JSON key: " + str(key))
        value[key] = item
    return value

def load_json(path: Path):
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise ValueError(str(path) + " contains a UTF-8 BOM")
    return json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=_pairs_no_duplicates)

def _object(value):
    return isinstance(value, dict)

def _exact_keys(value, expected, label, errors):
    if not _object(value):
        errors.append(label + " must be an object")
        return False
    missing = set(expected) - set(value)
    extra = set(value) - set(expected)
    if missing:
        errors.append(label + " missing keys: " + ", ".join(sorted(missing)))
    if extra:
        errors.append(label + " unexpected keys: " + ", ".join(sorted(extra)))
    return not missing and not extra

def _expected_taxonomy():
    return [
        {"coverage_id": i, "dimension": d, "category": c, "disposition": s,
         "source_id": "amd-ppr-derived-third-party-fields" if s == "OUT_OF_SCOPE" else None,
         "reason_code": reason}
        for i, d, c, s, reason in TAXONOMY
    ]

def coverage_projection(rows):
    out = io.StringIO(newline="")
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(["coverage_id","dimension","category","catalog_disposition","corpus_disposition","normative_vector_count","reason_code"])
    for item in sorted(rows, key=lambda x: x["coverage_id"]):
        corpus_disposition = "EXCLUDED" if item["disposition"] == "OUT_OF_SCOPE" else "BLOCKED_UNKNOWN_SOURCE"
        writer.writerow([item["coverage_id"],item["dimension"],item["category"],item["disposition"],corpus_disposition,0,item["reason_code"]])
    return out.getvalue()

def expected_coverage_rows():
    return [
        {
            "coverage_id": i, "dimension": d, "category": c,
            "catalog_disposition": s,
            "corpus_disposition": "EXCLUDED" if s == "OUT_OF_SCOPE" else "BLOCKED_UNKNOWN_SOURCE",
            "normative_vector_count": 0, "reason_code": reason
        }
        for i, d, c, s, reason in TAXONOMY
    ]

def validate_source_boundary(decision):
    errors = []
    if not _object(decision):
        return ["source boundary decision must be an object"]
    if decision.get("schema_id") != "SHARNOU-E3.6.5-CURRENT-RELEASE-SOURCE-BOUNDARY":
        errors.append("source boundary schema_id mismatch")
    if decision.get("branch") != BRANCH:
        errors.append("source boundary branch mismatch")
    if decision.get("disposition") != "NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE":
        errors.append("current-release boundary is not closed by exclusion")
    if decision.get("legal_conclusion") is not False:
        errors.append("source boundary must not claim a legal conclusion")
    rows = decision.get("sources")
    if not isinstance(rows, list) or len(rows) != 13:
        errors.append("source boundary must retain its 13 reviewed source classes")
        return errors
    ids = []
    for index, row in enumerate(rows):
        if not _object(row):
            errors.append("source boundary source row " + str(index) + " malformed")
            continue
        sid = row.get("id")
        if not isinstance(sid, str) or not sid:
            errors.append("source boundary source ID malformed")
        else:
            ids.append(sid)
        if row.get("normative_admission") is not False:
            errors.append("source boundary admits a normative source: " + str(sid))
        activities = row.get("activity_decisions")
        if not _object(activities) or set(activities) != ACTIVITIES:
            errors.append("source activity matrix malformed: " + str(sid))
        elif not all(isinstance(x, str) and x in {"LIMITED","EXCLUDED","NOT_ADJUDICATED"} for x in activities.values()):
            errors.append("source activity status invalid: " + str(sid))
    if len(ids) != len(set(ids)):
        errors.append("source boundary has duplicate source IDs")
    boundary = decision.get("current_release_boundary")
    if not _object(boundary):
        errors.append("current_release_boundary missing")
    else:
        expected = {
            "normative_corpus_allowlist": [],
            "normative_supported_instruction_forms": 0,
            "normative_vector_count": 0,
            "corpus_status": "NOT_FROZEN",
            "corpus_freeze_eligible": False,
            "decoder_implementation_authorized": False,
            "vendor_source_acquisition_enabled": False,
            "candidate_payload_acquisition_authorized": False,
            "normative_expected_result_publication_authorized": False,
            "support_claim": "NO_NORMATIVE_AMD64_INSTRUCTION_SEMANTICS_CLAIM"
        }
        for key, value in expected.items():
            if boundary.get(key) != value:
                errors.append("source boundary current_release_boundary." + key + " is not fail-closed")
    return errors

def validate_catalog(catalog):
    errors = []
    if not _object(catalog):
        return ["E.3.6.6 catalog must be an object"]
    if catalog.get("schema_id") != "SHARNOU.E3.6.6.AMD64_COVERAGE_CATALOG":
        errors.append("E.3.6.6 catalog schema ID mismatch")
    if catalog.get("milestone_status") != "PARTIAL_BLOCKED" or catalog.get("blocker") != "BLOCKED_NO_NORMATIVE_AUTHORITY":
        errors.append("E.3.6.6 catalog must remain PARTIAL_BLOCKED")
    if catalog.get("instruction_forms") != []:
        errors.append("E.3.6.6 instruction forms must remain empty")
    profile = catalog.get("profile")
    if not _object(profile) or profile.get("selection_status") != "UNSELECTED" or profile.get("architectural_baseline") is not None or profile.get("extension_profile") is not None:
        errors.append("E.3.6.6 profile must remain unselected")
    counts = catalog.get("generated_counts")
    if not _object(counts):
        errors.append("E.3.6.6 generated_counts must be an object")
        counts = {}
    if counts.get("instruction_forms") != 0 or counts.get("supported_instruction_forms") != 0:
        errors.append("E.3.6.6 instruction form counts must remain zero")
    if counts.get("coverage_cells") != 25 or counts.get("coverage_cells_by_disposition") != {"UNKNOWN_SOURCE":24,"OUT_OF_SCOPE":1}:
        errors.append("E.3.6.6 coverage counts mismatch")
    return errors

def validate_processor_applicability(record):
    errors = []
    if not _object(record) or record.get("status") != "BLOCKED_NO_NORMATIVE_AUTHORITY":
        return ["E.3.6.6 processor applicability must remain blocked"]
    if record.get("processor_profiles") != [] or record.get("feature_interpretations") != [] or record.get("os_state_observations") != [] or record.get("errata_applicability") != []:
        errors.append("processor applicability must contain no invented source-backed records")
    return errors

def validate_empty_corpus_manifest(manifest):
    errors = []
    if not _object(manifest):
        return ["corpus manifest must be an object"]
    required = {
        "schema_id","schema_version","status","vector_schema_id","vector_schema_version",
        "corpus_version","vector_count","vector_ids","corpus_sha256","source_scope_status",
        "source_use_status","freeze_eligible","decoder_implementation_authorized","note"
    }
    _exact_keys(manifest, required, "corpus manifest", errors)
    if manifest.get("schema_id") != "SHARNOU.E3.6.3.AMD64_DECODER_CORPUS_MANIFEST":
        errors.append("corpus manifest schema ID mismatch")
    expected = {
        "schema_version":"1.0.0","status":"NOT_FROZEN",
        "vector_schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_VECTOR","vector_schema_version":"1.0.0",
        "vector_count":0,"vector_ids":[],"corpus_sha256":None,
        "source_scope_status":"PARTIAL","source_use_status":"NOT_ADJUDICATED",
        "freeze_eligible":False,"decoder_implementation_authorized":False,
        "note":"Schema-only milestone. No specification-derived vectors exist in this manifest."
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            errors.append("corpus manifest " + key + " differs from the canonical blocked state")
    if not isinstance(manifest.get("corpus_version"), str) or not manifest["corpus_version"]:
        errors.append("corpus manifest draft version is missing")
    return errors

def release_gate_blockers(manifest):
    """Project the canonical manifest into the exact E.3.6.3-C release contract.

    The persisted schema-only manifest has one human-readable `note` field that
    the older closed release predicate does not consume. Validate that field
    exactly, omit only that known metadata key from the in-memory projection,
    and leave the canonical manifest untouched.
    """
    shape_errors = validate_empty_corpus_manifest(manifest)
    if shape_errors:
        return ["canonical manifest projection rejected: " + "; ".join(shape_errors)]
    release_keys = {
        "schema_id","schema_version","status","vector_schema_id","vector_schema_version",
        "corpus_version","vector_count","vector_ids","corpus_sha256","source_scope_status",
        "source_use_status","freeze_eligible","decoder_implementation_authorized"
    }
    projection = {key: manifest[key] for key in release_keys}
    try:
        validate_corpus_release_candidate(projection, [])
    except CorpusReleaseError as exc:
        if exc.code != "C.CORPUS_RELEASE_BLOCKED":
            return ["unexpected E.3.6.3-C rejection: " + str(exc)]
        return [part.strip() for part in exc.message.split(";")]
    return ["UNEXPECTED_RELEASE_ACCEPTANCE"]

def expected_readiness(root_data):
    source, catalog, processor, taxonomy, manifest = (
        root_data["source"], root_data["catalog"], root_data["processor"],
        root_data["taxonomy"], root_data["manifest"]
    )
    source_count = sum(1 for item in source["sources"] if item["normative_admission"] is True)
    unknown_count = sum(1 for item in taxonomy["entries"] if item["disposition"] == "UNKNOWN_SOURCE")
    excluded_count = sum(1 for item in taxonomy["entries"] if item["disposition"] == "OUT_OF_SCOPE")
    return {
      "schema_id":"SHARNOU.E3.6.7.AMD64_CORPUS_RELEASE_GATE","schema_version":"1.0.0","milestone":"E.3.6.7",
      "status":"BLOCKED_NO_NORMATIVE_AUTHORITY","repository":"Sharnou/Sharnou-Compiler","branch":BRANCH,
      "dependency_commits":{"e366_qualified_code_head":"3e05506d2029a68d638180d3cc6d96602d187833","e366_latest_docs_head":"8de230db5537c68086e018f466bfa29db3c8c205"},
      "source_boundary":{"path":"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json","git_blob_sha1":PINNED_BLOBS["Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json"],"disposition":source["disposition"],"normative_source_count":source_count,"normative_allowlist_count":len(source["current_release_boundary"]["normative_corpus_allowlist"]),"legal_conclusion":"NONE_RECORDED"},
      "catalog":{"path":"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json","git_blob_sha1":PINNED_BLOBS["Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json"],"status":catalog["milestone_status"],"profile_selection":catalog["profile"]["selection_status"],"instruction_form_count":len(catalog["instruction_forms"]),"supported_instruction_form_count":catalog["generated_counts"]["supported_instruction_forms"]},
      "processor_applicability":{"path":"Docs/H4.0-E.3.6.6-Processor-Applicability.json","git_blob_sha1":PINNED_BLOBS["Docs/H4.0-E.3.6.6-Processor-Applicability.json"],"status":processor["status"],"processor_profile_count":processor["generated_counts"]["processor_profiles"],"feature_interpretation_count":processor["generated_counts"]["feature_interpretations"],"errata_applicability_count":processor["generated_counts"]["errata_applicability"]},
      "coverage":{"taxonomy_path":"Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json","taxonomy_git_blob_sha1":PINNED_BLOBS["Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json"],"coverage_map_path":"Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv","coverage_cell_count":len(taxonomy["entries"]),"unknown_source_cell_count":unknown_count,"out_of_scope_cell_count":excluded_count,"normative_vector_count":0},
      "corpus_manifest":{"path":"Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json","git_blob_sha1":PINNED_BLOBS["Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json"],"status":manifest["status"],"vector_count":manifest["vector_count"],"vector_ids":manifest["vector_ids"],"corpus_sha256":manifest["corpus_sha256"],"source_scope_status":manifest["source_scope_status"],"source_use_status":manifest["source_use_status"],"freeze_eligible":manifest["freeze_eligible"],"decoder_implementation_authorized":manifest["decoder_implementation_authorized"]},
      "derivation_contract":{"path":"Tools/E3_6_3_C/derivation_package.py","git_blob_sha1":PINNED_BLOBS["Tools/E3_6_3_C/derivation_package.py"],"package_validation_available":True,"independent_derivation_requirement":2,"third_party_reviewer_requirement":1,"synthetic_packages_normative_eligible":False},
      "counts":{"normative_vectors":0,"corpus_candidate_packages":0,"independent_derivations":0,"qualified_third_party_reviews":0,"unresolved_discrepancies":None,"discrepancy_assessment":"NOT_PERFORMED_NO_NORMATIVE_DERIVATIONS"},
      "release_gates":[
       {"gate_id":"SOURCE_AUTHORITY","status":"BLOCKED","reason_code":"NO_NORMATIVE_SOURCE_ADMITTED","evidence_path":"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json"},
       {"gate_id":"CATALOG_PROFILE","status":"BLOCKED","reason_code":"NO_SOURCE_BACKED_INSTRUCTION_FORMS_OR_SELECTED_PROFILE","evidence_path":"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json"},
       {"gate_id":"COVERAGE_CLOSURE","status":"BLOCKED","reason_code":"UNKNOWN_SOURCE_COVERAGE_REMAINS","evidence_path":"Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv"},
       {"gate_id":"SOURCE_USE","status":"BLOCKED","reason_code":"NO_CURRENT_RELEASE_NORMATIVE_SOURCE_USE_ADMISSION","evidence_path":"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json"},
       {"gate_id":"VECTOR_SET","status":"BLOCKED","reason_code":"ZERO_NORMATIVE_VECTORS","evidence_path":"Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json"},
       {"gate_id":"INDEPENDENT_DERIVATIONS","status":"BLOCKED","reason_code":"NO_NORMATIVE_VECTOR_DERIVATIONS","evidence_path":"Docs/H4.0-E.3.6.3-C-Independent-Derivation-and-Corpus-Release-Gate.md"},
       {"gate_id":"THIRD_PARTY_REVIEW","status":"BLOCKED","reason_code":"NO_NORMATIVE_VECTOR_REVIEW_RECORDS","evidence_path":"Tools/E3_6_3_C/derivation_package.py"},
       {"gate_id":"ERRATA_AND_PROCESSOR_APPLICABILITY","status":"BLOCKED","reason_code":"NO_SOURCE_BACKED_ERRATA_OR_PROCESSOR_APPLICABILITY","evidence_path":"Docs/H4.0-E.3.6.6-Processor-Applicability.json"},
       {"gate_id":"IMMUTABLE_FREEZE","status":"BLOCKED","reason_code":"EMPTY_CORPUS_NOT_ELIGIBLE_FOR_FREEZE","evidence_path":"Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json"}
      ],
      "freeze":{"eligible":False,"performed":False,"corpus_digest":None,"immutable":False},
      "decoder_implementation":{"authorized":False,"reason_code":"CORPUS_NOT_FROZEN"},
      "execution_scope":{"vendor_payload_acquisition":"NOT_PERFORMED","candidate_dataset_ingestion":"NOT_PERFORMED","normative_vector_generation":"NOT_PERFORMED","independent_derivation":"NOT_PERFORMED","third_party_review":"NOT_PERFORMED","corpus_freeze":"NOT_PERFORMED","decoder_implementation":"NOT_AUTHORIZED"},
      "notes":[
       "This is a fail-closed dependency gate, not a normative corpus and not a freeze record.",
       "The existing E.3.6.3-C verifier is reused; no replacement derivation or package-validation logic is introduced.",
       "A synthetic package may exercise verifier tests only and can never become CORPUS_CANDIDATE or enter the normative corpus.",
       "The zero-discrepancy count is not asserted: no normative derivations were performed, so discrepancy assessment is NOT_PERFORMED.",
       "No source payload, dataset payload, expected decode result or instruction vector was created, retrieved, parsed, retained or published.",
       "E.3.6.7 may resume only after E.3.6.5 admits an exact activity-authorized source and E.3.6.6 supplies a source-backed selected profile and supported forms."
      ]
    }

def expected_discrepancy_ledger():
    return {
      "schema_id":"SHARNOU.E3.6.7.DISCREPANCY_LEDGER","schema_version":"1.0.0","milestone":"E.3.6.7",
      "status":"NO_NORMATIVE_DERIVATIONS_PERFORMED","assessment_performed":False,"entries":[],
      "note":"An empty ledger here means no derivation/disagreement exercise has occurred. It does not assert that the AMD64 specification contains no ambiguities or that two expected-result derivations agree."
    }

def validate_repository(root: Path):
    errors=[]; loaded={}
    for relative, expected_sha in PINNED_BLOBS.items():
        path=root/relative
        try:
            actual=git_blob_sha1(path.read_bytes())
            if actual != expected_sha: errors.append("pinned upstream object mismatch: "+relative)
        except OSError as exc:
            errors.append("missing pinned dependency "+relative+": "+str(exc))
    files={
      "source":root/"Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json",
      "catalog":root/"Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json",
      "processor":root/"Docs/H4.0-E.3.6.6-Processor-Applicability.json",
      "taxonomy":root/"Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json",
      "manifest":root/"Docs/H4.0-E.3.6.3-Decoder-Corpus-Manifest.json",
      "vector_schema":root/"Schemas/E3.6.3/amd64-decoder-vector.schema.json",
      "readiness":root/"Docs/H4.0-E.3.6.7-Corpus-Readiness.json",
      "coverage_csv":root/"Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv",
      "discrepancy":root/"Docs/H4.0-E.3.6.7-Discrepancy-Ledger.json",
      "schema":root/"Schemas/E3.6.7/amd64-corpus-release-gate.schema.json"
    }
    for name,path in files.items():
        try:
            if name=="coverage_csv":
                raw=path.read_bytes()
                if raw.startswith(b"\xef\xbb\xbf"): errors.append("E.3.6.7 coverage CSV contains UTF-8 BOM")
                loaded[name]=raw.replace(b"\r\n",b"\n").decode("utf-8",errors="strict")
            else: loaded[name]=load_json(path)
        except (OSError,UnicodeError,ValueError,json.JSONDecodeError) as exc:
            errors.append(name+" could not be loaded: "+str(exc))
    if errors: return errors,loaded
    errors.extend(validate_source_boundary(loaded["source"]))
    errors.extend(validate_catalog(loaded["catalog"]))
    errors.extend(validate_processor_applicability(loaded["processor"]))
    errors.extend(validate_empty_corpus_manifest(loaded["manifest"]))
    taxonomy=loaded["taxonomy"]
    if not _object(taxonomy) or taxonomy.get("schema_id")!="SHARNOU.E3.6.6.COVERAGE_TAXONOMY" or taxonomy.get("entries")!=_expected_taxonomy():
        errors.append("E.3.6.6 source-neutral taxonomy does not match its pinned inventory")
    rows=_expected_taxonomy()
    if loaded["coverage_csv"] != coverage_projection(rows):
        errors.append("catalog-to-corpus CSV does not match deterministic 25-cell projection")
    try:
        expected=expected_readiness(loaded)
    except (KeyError,TypeError,ValueError) as exc:
        errors.append("readiness dependency projection could not be recomputed: "+str(exc))
    else:
        if loaded["readiness"] != expected:
            errors.append("E.3.6.7 readiness record differs from recomputed dependency state")
    if loaded["discrepancy"] != expected_discrepancy_ledger():
        errors.append("discrepancy ledger must remain explicit NO_NORMATIVE_DERIVATIONS_PERFORMED")
    schema=loaded["schema"]
    if not _object(schema) or schema.get("$schema")!="https://json-schema.org/draft/2020-12/schema" or schema.get("$id")!="urn:sharnou:e3.6.7:amd64-corpus-release-gate:1.0.0":
        errors.append("E.3.6.7 readiness schema identity mismatch")
    required_schema=schema.get("required") if _object(schema) else None
    if not _object(schema) or schema.get("additionalProperties") is not False or not isinstance(required_schema,list) or set(required_schema)!=set(expected):
        errors.append("E.3.6.7 readiness schema must be closed and require every report property")
    blockers=release_gate_blockers(loaded["manifest"])
    required_blockers={"corpus_status_not_READY_FOR_REVIEW","source_scope_not_COMPLETE","source_use_not_CLEARED","freeze_eligible_not_true","no_qualified_vector_packages"}
    if not required_blockers.issubset(set(blockers)):
        errors.append("existing E.3.6.3-C final release gate did not preserve all expected blockers")
    if blockers == ["UNEXPECTED_RELEASE_ACCEPTANCE"]:
        errors.append("existing E.3.6.3-C final release gate unexpectedly accepted empty corpus")
    return errors,loaded

def build_report(root: Path, test_result=None):
    errors,loaded=validate_repository(root)
    sha={}
    for relative in ARTIFACT_PATHS:
        try: sha[relative]=hashlib.sha256((root/relative).read_bytes()).hexdigest()
        except OSError: sha[relative]=None
    readiness=loaded.get("readiness",{})
    rows=loaded.get("taxonomy",{}).get("entries",[]) if _object(loaded.get("taxonomy")) else []
    blockers=release_gate_blockers(loaded["manifest"]) if "manifest" in loaded else []
    test_ok=(test_result is not None and test_result.get("status")=="PASS")
    valid=not errors and test_ok
    on_windows=(os.name=="nt")
    report={
      "schema_id":"SHARNOU.E3.6.7.WINDOWS_GATE_REPORT","schema_version":"1.0.0","milestone":"E.3.6.7",
      "milestone_acceptance_status":"BLOCKED_NO_NORMATIVE_AUTHORITY",
      "qualification_status":("WINDOWS_CI_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY" if valid and on_windows else "LOCAL_VALIDATION_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY" if valid else "QUALIFICATION_FAILED"),
      "repository":"Sharnou/Sharnou-Compiler",
      "branch":os.environ.get("QUALIFIED_SOURCE_BRANCH",os.environ.get("GITHUB_REF_NAME",BRANCH)),
      "commit":os.environ.get("QUALIFIED_SOURCE_HEAD",os.environ.get("GITHUB_SHA","NOT_AVAILABLE")),
      "workflow_run_id":os.environ.get("GITHUB_RUN_ID","NOT_AVAILABLE"),
      "workflow_run_attempt":os.environ.get("GITHUB_RUN_ATTEMPT","NOT_AVAILABLE"),
      "runner_os":platform.platform(),"python_version":platform.python_version(),
      "current_release_normative_sources":0,"instruction_forms":0,"supported_instruction_forms":0,
      "coverage_cells":len(rows),
      "coverage_cells_by_disposition":{
        "UNKNOWN_SOURCE":sum(1 for row in rows if row.get("disposition")=="UNKNOWN_SOURCE"),
        "OUT_OF_SCOPE":sum(1 for row in rows if row.get("disposition")=="OUT_OF_SCOPE")
      },
      "normative_vectors":0,"corpus_candidate_packages":0,"independent_derivations":0,
      "qualified_third_party_reviews":0,"corpus_status":"NOT_FROZEN",
      "freeze_eligible":False,"freeze_performed":False,"decoder_implementation_authorized":False,
      "existing_corpus_release_gate_blockers":blockers,
      "validation_errors":errors,"file_sha256":sha,"test_result":test_result or {"status":"NOT_RUN"},
      "execution_scope":{
        "vendor_payload_acquisition":"NOT_PERFORMED","candidate_dataset_ingestion":"NOT_PERFORMED",
        "normative_vector_generation":"NOT_PERFORMED","independent_derivation":"NOT_PERFORMED",
        "third_party_review":"NOT_PERFORMED","corpus_freeze":"NOT_PERFORMED",
        "decoder_implementation":"NOT_AUTHORIZED"
      }
    }
    return report

def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=ROOT)
    parser.add_argument("--report",type=Path,default=None)
    parser.add_argument("--json",action="store_true")
    args=parser.parse_args(argv)
    report=build_report(args.root)
    if args.report:
        args.report.parent.mkdir(parents=True,exist_ok=True)
        args.report.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    if args.json:
        print(json.dumps(report,indent=2,sort_keys=True))
    else:
        print("E.3.6.7 corpus gate: "+("PASS (blocked release state correctly enforced)" if not report["validation_errors"] else "FAIL"))
        print("Normative sources: 0; instruction forms: 0; vectors: 0; corpus: NOT_FROZEN")
        print("Coverage: 24 UNKNOWN_SOURCE / 1 OUT_OF_SCOPE")
        for item in report["validation_errors"]: print("ERROR: "+item)
    return 0 if not report["validation_errors"] else 1

if __name__=="__main__":
    raise SystemExit(main())
