"""Isolated standard-library runner for NC.2 offline tests."""
import sys,unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"Tools"/"NC_2"))
if __name__=="__main__":
    suite=unittest.defaultTestLoader.discover(str(ROOT/"Tests"/"NC_2"),pattern="test_*.py")
    result=unittest.TextTestRunner(verbosity=2).run(suite)
    raise SystemExit(0 if result.wasSuccessful() else 1)
