"""Isolated Python 3.12+ entry point for R2.7.1 through R2.7.10 audits."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MIN_PYTHON = (3, 12)
if sys.version_info < MIN_PYTHON:
    print(
        f"BLOCKED: R2.7 requires Python {MIN_PYTHON[0]}.{MIN_PYTHON[1]} or newer; "
        f"found {sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}.",
        file=sys.stderr,
    )
    raise SystemExit(3)

sys.path.insert(0, str(ROOT))
try:
    from Tests.R2_7 import test_r2_7_1, test_r2_7_2, test_r2_7_3, test_r2_7_4, test_r2_7_5, test_r2_7_6, test_r2_7_7, test_r2_7_8, test_r2_7_9
except Exception as exc:
    print(f"BLOCKED: R2.7 audit module import failed: {type(exc).__name__}: {exc}", file=sys.stderr)
    raise SystemExit(4)

suite = unittest.TestSuite()
loader = unittest.defaultTestLoader
suite.addTests(loader.loadTestsFromModule(test_r2_7_1))
suite.addTests(loader.loadTestsFromModule(test_r2_7_2))
suite.addTests(loader.loadTestsFromModule(test_r2_7_3))
suite.addTests(loader.loadTestsFromModule(test_r2_7_4))
suite.addTests(loader.loadTestsFromModule(test_r2_7_5))
suite.addTests(loader.loadTestsFromModule(test_r2_7_6))
suite.addTests(loader.loadTestsFromModule(test_r2_7_7))
suite.addTests(loader.loadTestsFromModule(test_r2_7_8))
suite.addTests(loader.loadTestsFromModule(test_r2_7_9))
result = unittest.TextTestRunner(verbosity=2).run(suite)
raise SystemExit(0 if result.wasSuccessful() else 4)
