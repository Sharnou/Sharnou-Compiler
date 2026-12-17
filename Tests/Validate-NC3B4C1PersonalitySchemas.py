#!/usr/bin/env python3
"""Independent JSON Schema meta-schema and instance validation for NC.3B.4C.1."""
from __future__ import annotations
import json
from pathlib import Path
import sys
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
SCHEMAS = ROOT / "Schemas" / "NC3B"
BUILD = ROOT / "Build" / "NC3B" / "SEH4C1"
PAIRS = [
    (SCHEMAS / "Sharnou-SEH-Personality-ABI-v1.schema.json", SCHEMAS / "Sharnou-SEH-Personality-ABI-v1.json"),
    (SCHEMAS / "Native-SEH-Personality-Manifest-v1.schema.json", BUILD / "SEHPersonalityProbe.dll.native-seh-personality.json"),
    (SCHEMAS / "Native-SEH-Personality-Evidence-v1.schema.json", BUILD / "nc3b4c1-native-seh-personality-evidence.json"),
]
def read_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))
def main() -> int:
    for schema_path, _ in PAIRS:
        Draft202012Validator.check_schema(read_json(schema_path))
    for schema_path, instance_path in PAIRS:
        if not instance_path.is_file():
            raise FileNotFoundError(instance_path)
        errors = sorted(Draft202012Validator(read_json(schema_path)).iter_errors(read_json(instance_path)),
                        key=lambda error: list(error.absolute_path))
        if errors:
            message = "; ".join(f"{list(error.absolute_path)}: {error.message}" for error in errors[:8])
            raise ValueError(f"{instance_path.name} failed {schema_path.name}: {message}")
        print(f"PASS: {schema_path.name} and {instance_path.name}")
    print("NC.3B.4C.1 schema validation: 3 schemas / 3 instances PASS")
    return 0
if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        raise SystemExit(1)
