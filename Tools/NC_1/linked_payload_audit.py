"""Fail-closed offline validation for the NC.1 linked-payload audit."""
from __future__ import annotations
import json, re, sys
from pathlib import Path

SHA = re.compile(r"^[0-9a-f]{40}$")
ROOT = Path(__file__).resolve().parents[2]
LEDGER = ROOT / "Docs" / "H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.json"

def load():
    raw = LEDGER.read_bytes()
    if raw.startswith(b"\\xef\\xbb\\xbf"):
        raise ValueError("UTF-8 BOM is forbidden")
    return json.loads(raw.decode("utf-8", errors="strict"))

def validate(doc):
    errors = []
    if doc.get("schema_id") != "sharnou.nc1.linked_payload_repository_audit" or doc.get("schema_version") != 1:
        errors.append("schema identity/version mismatch")
    if doc.get("audit_date") != "2026-12-04":
        errors.append("audit date mismatch")
    policy = doc.get("policy", {})
    for key, value in {
        "vendor_contact": "PROHIBITED_BY_USER_DIRECTIVE",
        "normative_admission": "NONE",
        "payload_acquisition": "NOT_PERFORMED",
        "payload_execution": "NOT_PERFORMED",
        "source_import": "NOT_PERFORMED"
    }.items():
        if policy.get(key) != value:
            errors.append("policy." + key + " must remain " + value)
    records = doc.get("records")
    if not isinstance(records, list) or not records:
        return errors + ["records must be a non-empty list"]
    ids, repos = set(), set()
    for i, r in enumerate(records):
        p = "records[%d]" % i
        if r.get("id") in ids: errors.append(p + ": duplicate id")
        ids.add(r.get("id"))
        if r.get("normative") is not False: errors.append(p + ": normative must be false")
        if r.get("acquired") is not False or r.get("executed") is not False: errors.append(p + ": payload action is prohibited")
        if r.get("type") == "TOPIC":
            if r.get("class") != "DISCOVERY_INDEX_ONLY": errors.append(p + ": topic must remain discovery-only")
            if "repository" in r: errors.append(p + ": topic cannot masquerade as repository")
            continue
        name = r.get("repository", "")
        if not isinstance(name, str) or "/" not in name: errors.append(p + ": owner/name missing")
        elif name in repos: errors.append(p + ": duplicate repository " + name)
        repos.add(name)
        for key in ("commit", "tree"):
            if not SHA.fullmatch(str(r.get(key, ""))): errors.append(p + ": invalid " + key + " SHA")
        license_blob = r.get("license_blob")
        if license_blob is not None and not SHA.fullmatch(str(license_blob)): errors.append(p + ": invalid license blob SHA")
        if r.get("imported") is not False: errors.append(p + ": source import must remain false")
        for path, blob in r.get("files", {}).items():
            if not path or not SHA.fullmatch(str(blob)): errors.append(p + ": invalid file blob " + path)
    by_id = {r.get("id"): r for r in records}
    if by_id.get("NC1-AMD-OPENCL-MISCOMPILE", {}).get("license") != "NO_LICENSE_FILE_FOUND":
        errors.append("unlicensed OpenCL reproducer must remain do-not-copy")
    if by_id.get("NC1-AMD-SP-GLITCH", {}).get("disposition") != "EXCLUDED_FROM_COMPILER_AND_ENGINE_INTEGRATION":
        errors.append("AMD-SP research must remain excluded")
    if by_id.get("NC1-AMD-AOCL-UTILS", {}).get("quarantined_paths") != ["Library/Tests/Cpuid/Mock/simnowdata/"]:
        errors.append("AOCL SimNow profiles must remain quarantined")
    if by_id.get("NC1-ROCM-AMDGPU-ISA-SPEC", {}).get("class") != "AMDGPU_GFX_ISA_REFERENCE":
        errors.append("AMDGPU GFX ISA must not become AMD64 ISA")
    state = doc.get("milestone_state", {})
    for key, expected in {
        "NC1_FULL_SOURCE_LICENSE_LEDGER": "PARTIAL_OPEN",
        "E367_CORPUS": "NOT_FROZEN",
        "DECODER_A": "NOT_AUTHORIZED",
        "DECODER_B": "NOT_AUTHORIZED",
        "DPRB": "NOT_RUN"
    }.items():
        if state.get(key) != expected: errors.append("milestone_state." + key + " must remain " + expected)
    for key in ("E365_NORMATIVE_ALLOWLIST", "E366_INSTRUCTION_FORMS", "E367_NORMATIVE_VECTORS"):
        if state.get(key) != 0: errors.append("milestone_state." + key + " must remain zero")
    return errors

def main():
    try: doc = load()
    except Exception as exc:
        print("NC.1 payload audit: FAIL:", type(exc).__name__, str(exc)); return 1
    errors = validate(doc)
    for error in errors: print("FAIL:", error)
    if errors:
        print("NC.1 payload audit: FAIL (%d errors)" % len(errors)); return 1
    print("NC.1 payload audit: PASS (%d records; allowlist=0; payload acquisition/execution=0)" % len(doc["records"]))
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
