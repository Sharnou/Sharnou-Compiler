#!/usr/bin/env python3
"""Validate exact-head NC.3B.4C.2B.1 RaiseException emitter evidence."""
from __future__ import annotations
import json
import re
import sys
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C2B1-RaiseException-Emitter-Evidence-v1.schema.json"
EVIDENCE = ROOT / "Build" / "NC3B" / "SEH4C2B1" / "c2b1-raiseexception-emitter-evidence.json"

def main() -> int:
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    Draft202012Validator.check_schema(schema)
    evidence = json.loads(EVIDENCE.read_text(encoding="utf-8"))
    errors = sorted(
        Draft202012Validator(schema).iter_errors(evidence),
        key=lambda item: (list(map(str, item.absolute_path)), item.message),
    )
    if errors:
        for error in errors[:12]:
            print(f"FAIL at {list(error.absolute_path)}: {error.message}", file=sys.stderr)
        return 1
    if evidence["passed"] != evidence["total"]:
        print("FAIL: passed must equal total when failed is zero", file=sys.stderr)
        return 1
    if evidence["source_commit"] != evidence["workflow_commit"]:
        print("FAIL: evidence source/workflow commit mismatch", file=sys.stderr)
        return 1
    print("NC.3B.4C.2B.1 evidence: 1 schema / 1 instance PASS")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
