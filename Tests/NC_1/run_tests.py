"""Isolated standard-library entry point for NC.1 audit tests."""
import sys, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools" / "NC_1"))
def main():
    suite = unittest.defaultTestLoader.discover(str(ROOT / "Tests" / "NC_1"), pattern="test_*.py")
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if result.wasSuccessful() else 1
if __name__ == "__main__": raise SystemExit(main())
