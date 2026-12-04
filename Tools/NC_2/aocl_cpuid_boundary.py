"""Offline fail-closed validator for the AOCL-Utils CPUID source boundary."""
from __future__ import annotations
import json, re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
LEDGER=ROOT/"Docs"/"H4.0-E.3.6.5.6.2-AOCL-Utils-CPUID-Source-Boundary.json"
SHA1=re.compile(r"^[0-9a-f]{40}$")
MINIMAL_CORE={"SDK/Include/Capi/au/cpuid/cpuid_core.h","SDK/Include/Capi/au/cpuid/cpuid_flags.h","SDK/Include/Capi/au/cpuid/au_platform.h"}
def load():
    raw=LEDGER.read_bytes()
    if raw.startswith(bytes((239,187,191))): raise ValueError("UTF-8 BOM is forbidden")
    return json.loads(raw.decode("utf-8",errors="strict"))
def validate(doc):
    e=[]
    if doc.get("schema_id")!="sharnou.nc2.aocl_utils_cpuid_source_boundary": e.append("schema_id mismatch")
    if doc.get("schema_version")!=1: e.append("schema_version mismatch")
    u=doc.get("upstream",{})
    for k,v in {"repository":"amd/aocl-utils","release":"AOCL-Utils 6.0.0","commit":"059f9a41719c6586507ad6f0bd9095565a1bbbf1","tree_sha1":"cf53c91406151ad2be61a92738980430a85d9f4b"}.items():
        if u.get(k)!=v: e.append("upstream."+k+" mismatch")
    for k in ("license_file","notices_file"):
        if not SHA1.fullmatch(str(u.get(k,{}).get("git_blob_sha1",""))): e.append(k+" Git blob identity invalid")
    if u.get("license_file",{}).get("model")!="FILE_BY_FILE" or "BSD-3-Clause" not in u.get("license_file",{}).get("licenses",[]): e.append("root file-by-file license model mismatch")
    rows=doc.get("files",[]); by={}
    for row in rows:
        p=row.get("path","")
        if not p or p in by: e.append("empty/duplicate file path: "+str(p)); continue
        by[p]=row
        if not SHA1.fullmatch(str(row.get("git_blob_sha1",""))): e.append(p+": invalid Git blob SHA-1")
        if not isinstance(row.get("tree_size_bytes"),int) or row["tree_size_bytes"]<0: e.append(p+": invalid tree size")
    c=doc.get("minimal_c_core_candidate",{})
    if c.get("status")!="LICENSE_REUSE_CANDIDATE_NOT_IMPORTED": e.append("minimal C core must remain a non-imported candidate")
    if set(c.get("files",[]))!=MINIMAL_CORE: e.append("minimal core must be the exact three-file set")
    for p in MINIMAL_CORE:
        r=by.get(p)
        if not r: e.append("candidate file missing: "+p)
        elif r.get("file_header_license")!="BSD-3-Clause" or r.get("disposition")!="LICENSE_REUSE_CANDIDATE_NOT_IMPORTED": e.append("candidate BSD3 disposition invalid: "+p)
    q=next((x for x in doc.get("quarantines",[]) if x.get("path")=="Library/Tests/Cpuid/Mock/simnowdata/"),None)
    if not q: e.append("SimNow quarantine missing")
    else:
        if q.get("tree_sha1")!="029f318279c18a10696c922d0486595d4ac1c098": e.append("SimNow tree identity mismatch")
        if (q.get("blob_file_count"),q.get("directory_count"))!=(255,85): e.append("SimNow counts mismatch")
        if q.get("contents_inspected") is not False or q.get("acquired_or_parsed") is not False or q.get("disposition")!="QUARANTINED_NOT_ADMITTED": e.append("SimNow must remain unread and quarantined")
    required={
      "NC2-F001":"DO_NOT_REUSE_RAW_CPUID_WINDOWS_PATH_UNCHANGED",
      "NC2-F002":"OBSERVED_CPUID_FLAGS_ONLY; DO_NOT_TRUST_USABLE_OR_X86_LEVEL_RESULTS",
      "NC2-F003":"EXCLUDE_ZEN_GENERATION_TABLE_FROM_SHARNOU_PROFILE",
      "NC2-F004":"AMD_FAMILY_SCOPE_ONLY_NOT_GENERIC_X86_FAMILY_ORACLE",
      "NC2-F005":"NON_NORMATIVE_IMPLEMENTATION_OBSERVATION_ONLY"}
    fs={x.get("id"):x for x in doc.get("static_findings",[])}
    for k,v in required.items():
        if k not in fs or fs[k].get("disposition")!=v: e.append("required static finding invalid: "+k)
    gen=by.get("scripts/tools/unify_cpuid.py")
    if not gen or gen.get("disposition")!="EXCLUDED_NO_FILE_LEVEL_LICENSE_HEADER": e.append("unknown-license generator must remain excluded")
    ex=doc.get("execution_record",{})
    for k in ("source_files_copied_into_sharnou","simnow_profiles_read","simnow_profiles_parsed","aocl_compiles_or_tests_run","native_cpuid_execution","external_toolchain_invocations","vendor_contacts"):
        if ex.get(k)!=0: e.append(k+" must remain zero")
    s=doc.get("milestone_state",{})
    want={"NC1_AOCL_FILE_LICENSE_LEDGER":"COMPLETE_FOR_DECLARED_CPUID_CLOSURE","NC1_FULL_REPOSITORY_WIDE_LICENSE_CENSUS":"PARTIAL_OPEN","NC2_AOCL_CPUID_SOURCE_BOUNDARY":"COMPLETE_STATIC_AUDIT_PENDING_WINDOWS_LEDGER_CI","SIMNOW_PROFILE_DATA":"QUARANTINED_NOT_ADMITTED","E367_CORPUS":"NOT_FROZEN","DECODER_A":"NOT_AUTHORIZED","DECODER_B":"NOT_AUTHORIZED","DPRB":"NOT_RUN","E3611":"NOT_COMPLETE"}
    for k,v in want.items():
        if s.get(k)!=v: e.append("milestone_state."+k+" mismatch")
    for k in ("E365_NORMATIVE_ALLOWLIST","E366_INSTRUCTION_FORMS","E367_NORMATIVE_VECTORS"):
        if s.get(k)!=0: e.append("milestone_state."+k+" must be zero")
    if s.get("LICENSE_REUSE_CANDIDATE_FILES")!=3: e.append("candidate file count must remain three")
    if c.get("direct_sharnou_build_compatibility")!="NOT_ESTABLISHED": e.append("direct Sharnou build compatibility must not be presumed")
    return e
def main():
    try: d=load(); errors=validate(d)
    except Exception as ex: print("NC.2 AOCL CPUID boundary: FAIL:",type(ex).__name__,str(ex)); return 1
    for x in errors: print("FAIL:",x)
    if errors: print("NC.2 AOCL CPUID boundary: FAIL (%d errors)"%len(errors)); return 1
    print("NC.2 AOCL CPUID boundary: PASS (%d file rows; 3 BSD-3-Clause candidate files; SimNow quarantined)"%len(d["files"]))
    return 0
if __name__=="__main__": raise SystemExit(main())
