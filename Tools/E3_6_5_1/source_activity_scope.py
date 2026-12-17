"""Fail-closed source/field/activity-scope validator for E.3.6.5.1 P2.3."""
from __future__ import annotations
import argparse,hashlib,json,re,sys
from pathlib import Path
from typing import Any
SCHEMA_ID="SHARNOU-E3.6.5.1-ACTIVITY-SCOPE-MATRIX"
SHA256_RE=re.compile(r"^[0-9a-f]{64}$")
DECISIONS={"ELIGIBLE","LIMITED","EXCLUDED","NOT_ADJUDICATED"}
IDENTITY_STATES={"NOT_CAPTURED","CAPTURED_SHA256","VERIFIED","IDENTITY_ONLY","NOT_FOUND"}
EVIDENCE_STATES={"NOT_CAPTURED","CAPTURED_SHA256","VERIFIED","NOT_FOUND"}
REVIEW_STATES={"NOT_RECORDED","PENDING","ACCEPTED","REJECTED"}
RIGHTS_STATES={"VERIFIED","PARTIAL","EXCLUDED","NOT_ADJUDICATED"}
PROVENANCE_STATES={"VERIFIED","PARTIAL","IDENTITY_ONLY","EXCLUDED","NOT_ADJUDICATED"}
SCOPE_TYPES={"DATASET_ALL_FIELDS","XED_DERIVED_FIELDS","CLANG_INTRINSIC_FIELDS","SITE_AUTHORED_SUMMARIES","AMD_PPR_DERIVED","HARDWARE_OBSERVATIONS","REFERENCE_IMPLEMENTATION","VENDOR_SPECIFICATION_INPUT","AMD_APM_DERIVED"}
PURPOSES={"CORROBORATIVE_REFERENCE","EXCLUDED_FROM_DECODER_SEMANTICS","EMPIRICAL_OBSERVATION","NORMATIVE_CANDIDATE_BLOCKED","EXCLUDED"}
TOP_KEYS={"schema_id","schema_version","as_of_date","repository","branch","basis_commit","disposition","required_activities","scope_records","governance"}
SCOPE_KEYS={"scope_id","source_id","scope_type","artifact","upstream_revision","purpose","field_groups","permanent_exclusion","target_identity","rights_status","provenance_status","evidence","independent_review","activity_decisions","rationale"}
ACTIVITIES={"human_review","local_retention","automated_retrieval","parsing_text_mining","independent_derivation","ci_processing","expected_result_publication","redistribution","commercial_use"}
def _sha(v:Any)->bool: return isinstance(v,str) and SHA256_RE.fullmatch(v) is not None
def _member(v:Any,allowed:set[str])->bool: return isinstance(v,str) and v in allowed
def scope_binding_sha256(scope:dict[str,Any])->str:
    bound={k:v for k,v in scope.items() if k!="independent_review"}
    return hashlib.sha256(json.dumps(bound,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode("utf-8")).hexdigest()
def _validate_review(scope:dict[str,Any],errors:list[str],p:str)->None:
    r=scope.get("independent_review")
    if not isinstance(r,dict): errors.append(f"{p}.independent_review must be an object"); return
    keys={"status","reviewer_identity","reviewer_qualifications","independent_of_preparer","reviewed_scope_sha256","review_digest_sha256","content_reviewed"}
    if set(r)!=keys: errors.append(f"{p}.independent_review must contain the exact review keys"); return
    if not _member(r.get("status"),REVIEW_STATES): errors.append(f"{p}.independent_review.status is invalid")
    if r.get("status")!="ACCEPTED":
        if any(r.get(k) is not None for k in ("reviewer_identity","reviewer_qualifications","reviewed_scope_sha256","review_digest_sha256")): errors.append(f"{p}.pending review must not fabricate reviewer or digest fields")
        if r.get("independent_of_preparer") is not None: errors.append(f"{p}.pending review independence must remain null")
    else:
        if not isinstance(r.get("reviewer_identity"),str) or not r["reviewer_identity"].strip(): errors.append(f"{p}.accepted review requires reviewer_identity")
        if not isinstance(r.get("reviewer_qualifications"),str) or not r["reviewer_qualifications"].strip(): errors.append(f"{p}.accepted review requires reviewer_qualifications")
        if r.get("independent_of_preparer") is not True: errors.append(f"{p}.accepted reviewer must be independent of the data preparer")
        if not _sha(r.get("review_digest_sha256")): errors.append(f"{p}.accepted review_digest_sha256 must be a SHA-256")
        if r.get("reviewed_scope_sha256")!=scope_binding_sha256(scope): errors.append(f"{p}.reviewed_scope_sha256 does not bind the exact current scope")
        if r.get("content_reviewed") is not True: errors.append(f"{p}.accepted review must record exact content review")
        # A JSON field cannot authenticate a reviewer or their qualifications. Keep every ACCEPTED
        # record non-authoritative until a separately trusted attestation verifier is implemented.
        errors.append(f"{p}.accepted review is non-authoritative: authenticated review attestation has not been verified")
def validate_scope_matrix(audit:Any,matrix:Any)->list[str]:
    errors=[]
    if not isinstance(audit,dict): return ["audit must be an object"]
    if not isinstance(matrix,dict): return ["activity-scope matrix must be an object"]
    missing=TOP_KEYS-set(matrix); extra=set(matrix)-TOP_KEYS
    if missing: errors.append("matrix missing top-level keys: "+", ".join(sorted(missing)))
    if extra: errors.append("matrix has unexpected top-level keys: "+", ".join(sorted(extra)))
    if matrix.get("schema_id")!=SCHEMA_ID or matrix.get("schema_version")!=1: errors.append("unsupported activity-scope schema")
    if matrix.get("repository")!=audit.get("repository") or matrix.get("branch")!=audit.get("branch"): errors.append("matrix repository/branch does not match source audit")
    required_activities=matrix.get("required_activities")
    if not isinstance(required_activities,list) or not all(isinstance(x,str) for x in required_activities) or required_activities!=audit.get("required_activities") or len(required_activities)!=len(ACTIVITIES) or any(x not in ACTIVITIES for x in required_activities): errors.append("matrix required_activities does not match the closed activity set")
    if not _member(matrix.get("disposition"),{"PENDING_EXTERNAL_EVIDENCE_AND_INDEPENDENT_REVIEW","ADJUDICATED_WITH_EXCLUSIONS"}): errors.append("matrix disposition is invalid")
    sources=audit.get("sources",[]); by_id={s.get("id"):s for s in sources if isinstance(s,dict) and isinstance(s.get("id"),str)}
    records=matrix.get("scope_records")
    if not isinstance(records,list): errors.append("scope_records must be an array"); records=[]
    seen=set(); covered=set()
    for i,s in enumerate(records):
        p=f"scope_records[{i}]"
        if not isinstance(s,dict): errors.append(f"{p} must be an object"); continue
        missing=SCOPE_KEYS-set(s); extra=set(s)-SCOPE_KEYS
        if missing: errors.append(f"{p} missing keys: "+", ".join(sorted(missing)))
        if extra: errors.append(f"{p} has unexpected keys: "+", ".join(sorted(extra)))
        sid=s.get("scope_id")
        if not isinstance(sid,str) or not sid.strip(): errors.append(f"{p}.scope_id must be a non-empty string")
        elif sid in seen: errors.append(f"duplicate scope_id: {sid}")
        else: seen.add(sid)
        source_id=s.get("source_id")
        src=by_id.get(source_id) if isinstance(source_id,str) else None
        if src is None: errors.append(f"{p} references unknown source_id: {s.get('source_id')}")
        else: covered.add(s["source_id"])
        if not _member(s.get("scope_type"),SCOPE_TYPES): errors.append(f"{p}.scope_type is invalid")
        if not _member(s.get("purpose"),PURPOSES): errors.append(f"{p}.purpose is invalid")
        for key in ("artifact","upstream_revision","rationale"):
            if not isinstance(s.get(key),str) or not s[key].strip(): errors.append(f"{p}.{key} must be a non-empty string")
        if not isinstance(s.get("field_groups"),list) or not s["field_groups"] or not all(isinstance(x,str) and x.strip() for x in s["field_groups"]): errors.append(f"{p}.field_groups must be a non-empty string array")
        if not isinstance(s.get("permanent_exclusion"),bool): errors.append(f"{p}.permanent_exclusion must be boolean")
        ident=s.get("target_identity")
        if not isinstance(ident,dict) or set(ident)!={"status","sha256","revision_pinned"}: errors.append(f"{p}.target_identity has an invalid shape"); ident={}
        if not _member(ident.get("status"),IDENTITY_STATES): errors.append(f"{p}.target_identity.status is invalid")
        if not isinstance(ident.get("revision_pinned"),bool): errors.append(f"{p}.target_identity.revision_pinned must be boolean")
        if _member(ident.get("status"),{"CAPTURED_SHA256","VERIFIED"}) and not _sha(ident.get("sha256")): errors.append(f"{p}.target_identity requires a valid SHA-256 for its status")
        if _member(ident.get("status"),{"NOT_CAPTURED","IDENTITY_ONLY","NOT_FOUND"}) and ident.get("sha256") is not None: errors.append(f"{p}.target_identity must not carry a data digest for its status")
        if not _member(s.get("rights_status"),RIGHTS_STATES): errors.append(f"{p}.rights_status is invalid")
        if not _member(s.get("provenance_status"),PROVENANCE_STATES): errors.append(f"{p}.provenance_status is invalid")
        evs=s.get("evidence")
        if not isinstance(evs,list): errors.append(f"{p}.evidence must be an array"); evs=[]
        ev_ids=set()
        for j,e in enumerate(evs):
            ep=f"{p}.evidence[{j}]"; ek={"evidence_id","path","sha256","digest_status","bytes","body_retained","verified_copy_available","content_reviewed","purpose"}
            if not isinstance(e,dict) or set(e)!=ek: errors.append(f"{ep} has an invalid shape"); continue
            eid=e.get("evidence_id")
            if not isinstance(eid,str) or not eid.strip() or eid in ev_ids: errors.append(f"{ep}.evidence_id is missing or duplicated")
            else: ev_ids.add(eid)
            if not isinstance(e.get("path"),str) or not e["path"].strip(): errors.append(f"{ep}.path must be a non-empty string")
            if not _member(e.get("digest_status"),EVIDENCE_STATES): errors.append(f"{ep}.digest_status is invalid")
            if _member(e.get("digest_status"),{"CAPTURED_SHA256","VERIFIED"}) and not _sha(e.get("sha256")): errors.append(f"{ep} requires a valid SHA-256 for its digest status")
            if _member(e.get("digest_status"),{"NOT_CAPTURED","NOT_FOUND"}) and e.get("sha256") is not None: errors.append(f"{ep} must not carry a SHA-256 when bytes were not captured")
            for flag in ("body_retained","verified_copy_available","content_reviewed"):
                if not isinstance(e.get(flag),bool): errors.append(f"{ep}.{flag} must be boolean")
            if e.get("content_reviewed") and (not e.get("verified_copy_available") or e.get("digest_status")!="VERIFIED"): errors.append(f"{ep} content_reviewed requires verified copy and VERIFIED bytes")
            if not isinstance(e.get("purpose"),str) or not e["purpose"].strip(): errors.append(f"{ep}.purpose must be a non-empty string")
        ds=s.get("activity_decisions")
        if not isinstance(ds,dict) or set(ds)!=ACTIVITIES: errors.append(f"{p}.activity_decisions must contain the closed activity set"); ds={}
        else:
            for activity,value in ds.items():
                if not _member(value,DECISIONS): errors.append(f"{p}.activity_decisions.{activity} is invalid"); continue
                if value!="ELIGIBLE" or src is None: continue
                if src.get("status")=="EXCLUDED": errors.append(f"{p}: excluded source cannot yield an ELIGIBLE scope")
                source_decisions=src.get("activity_decisions")
                if not isinstance(source_decisions,dict) or source_decisions.get(activity)!="ELIGIBLE": errors.append(f"{p}: scope {activity} cannot exceed its source-level decision")
                if s.get("permanent_exclusion") is True: errors.append(f"{p}: permanently excluded scope cannot be ELIGIBLE")
                if ident.get("status")!="VERIFIED" or not _sha(ident.get("sha256")): errors.append(f"{p}: ELIGIBLE activity requires VERIFIED target artifact bytes")
                if s.get("rights_status")!="VERIFIED": errors.append(f"{p}: ELIGIBLE activity requires VERIFIED rights status")
                if s.get("provenance_status")!="VERIFIED": errors.append(f"{p}: ELIGIBLE activity requires VERIFIED provenance")
                if not isinstance(s.get("independent_review"),dict) or s["independent_review"].get("status")!="ACCEPTED": errors.append(f"{p}: ELIGIBLE activity requires ACCEPTED independent review")
                if not evs or any(not isinstance(e,dict) or e.get("digest_status")!="VERIFIED" or e.get("content_reviewed") is not True or e.get("verified_copy_available") is not True for e in evs): errors.append(f"{p}: ELIGIBLE activity requires hash-verified, content-reviewed evidence")
        _validate_review(s,errors,p)
        if _member(s.get("scope_type"),{"AMD_PPR_DERIVED","AMD_APM_DERIVED"}):
            if s.get("permanent_exclusion") is not True: errors.append(f"{p}: AMD-derived source scope must remain permanently excluded")
            if any(v!="EXCLUDED" for v in ds.values()): errors.append(f"{p}: AMD-derived source scope activities must all remain EXCLUDED")
    if set(by_id)-covered: errors.append("scope matrix omits source IDs: "+", ".join(sorted(set(by_id)-covered)))
    g=matrix.get("governance"); gkeys={"vendor_source_acquisition_enabled","b2_payload_acquisition_authorized","normative_corpus_frozen","normative_vector_count","decoder_implementation_authorized","independent_review_required","no_personal_attestation_required","note"}
    if not isinstance(g,dict) or set(g)!=gkeys: errors.append("matrix governance has an invalid shape")
    else:
        for k in ("vendor_source_acquisition_enabled","b2_payload_acquisition_authorized","normative_corpus_frozen","decoder_implementation_authorized"):
            if g.get(k) is not False: errors.append(f"matrix governance {k} must remain false")
        if g.get("normative_vector_count")!=0: errors.append("matrix governance normative_vector_count must remain zero")
        if g.get("independent_review_required") is not True: errors.append("matrix governance must require independent review")
        if g.get("no_personal_attestation_required") is not True: errors.append("matrix governance must not require personal attestation")
        if not isinstance(g.get("note"),str) or not g["note"].strip(): errors.append("matrix governance note is required")
    if not seen: errors.append("scope matrix must contain at least one scope")
    return errors
def main()->int:
    p=argparse.ArgumentParser(); p.add_argument("--audit",required=True); p.add_argument("--matrix",required=True); a=p.parse_args()
    try:
        audit=json.loads(Path(a.audit).read_text(encoding="utf-8")); matrix=json.loads(Path(a.matrix).read_text(encoding="utf-8"))
    except (OSError,UnicodeError,json.JSONDecodeError) as exc:
        print(f"ACTIVITY SCOPE LOAD FAIL: {exc}",file=sys.stderr); return 2
    errors=validate_scope_matrix(audit,matrix)
    if errors:
        for error in errors: print("FAIL: "+error,file=sys.stderr)
        return 1
    print("ACTIVITY SCOPE STRUCTURE PASS"); print(f"SCOPES: {len(matrix['scope_records'])}"); print(f"SOURCES COVERED: {len({s['source_id'] for s in matrix['scope_records']})}")
    print("ELIGIBLE ACTIVITY DECISIONS: "+str(sum(v=="ELIGIBLE" for s in matrix["scope_records"] for v in s["activity_decisions"].values())))
    print("Rights, provenance and semantic correctness remain subject to independent substantive review.")
    print("Independent-review authenticity is NOT verified here; ACCEPTED records are blocked pending an external attestation verifier.")
    return 0
if __name__=="__main__": raise SystemExit(main())
