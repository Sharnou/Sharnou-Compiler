"""Isolated Python 3.12+ entry point for the R2.6 contract test suite."""
from __future__ import annotations

import importlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MIN_PYTHON = (3, 12)
if sys.version_info < MIN_PYTHON:
    print(
        f"BLOCKED: R2.6 requires Python {MIN_PYTHON[0]}.{MIN_PYTHON[1]} or newer; "
        f"found {sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}.",
        file=sys.stderr,
    )
    raise SystemExit(3)

sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "Tests" / "R2_6"))

try:
    from Tools.R2_6.contract import ContractValidationError, load_schema
except Exception as exc:
    print(f"BLOCKED: R2.6 validator import failed: {exc}", file=sys.stderr)
    raise SystemExit(3)

schema_path = ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json"
try:
    load_schema(schema_path.read_bytes())
except ContractValidationError as exc:
    print(str(exc), file=sys.stderr)
    if exc.code == "SCHEMA.UNSUPPORTED_KEYWORD":
        raise SystemExit(3)
    raise SystemExit(4)
except OSError as exc:
    print(f"R2.6 schema read failed: {exc}", file=sys.stderr)
    raise SystemExit(4)

suite = unittest.TestSuite()
for module_name in ("test_r2_6_2", "test_r2_6_3", "test_r2_6_3_5_coverage", "test_r2_6_4_fixtures"):
    try:
        module = importlib.import_module(module_name)
    except Exception as exc:
        print(f"R2.6 test module {module_name} import failed: {exc}", file=sys.stderr)
        raise SystemExit(4)
    suite.addTests(unittest.defaultTestLoader.loadTestsFromModule(module))

result = unittest.TextTestRunner(verbosity=2).run(suite)
raise SystemExit(0 if result.wasSuccessful() else 4)
