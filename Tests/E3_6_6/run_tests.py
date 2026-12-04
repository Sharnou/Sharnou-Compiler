#!/usr/bin/env python3
"""Run E.3.6.5 dependency tests and E.3.6.6 adversarial tests."""
from __future__ import annotations
import argparse, json, os, sys, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
# The combined legacy source-eligibility tests import Tools.* as a namespace
# package; -I removes the working directory from sys.path, so restore the exact
# repository root explicitly before unittest discovery.
sys.path.insert(0,str(ROOT))
sys.path.insert(0,str(ROOT/"Tools"/"E3_6_6"))
from catalog_contract import build_report, validate_repository
def main():
 parser=argparse.ArgumentParser()
 parser.add_argument("--report",type=Path,default=ROOT/"Build/E3_6_6/qualification-report.json")
 args=parser.parse_args()
 suite=unittest.TestSuite(); loader=unittest.defaultTestLoader
 for folder in ("E3_6_5_1","E3_6_6"):
  suite.addTests(loader.discover(str(ROOT/"Tests"/folder),pattern="test_*.py"))
 result=unittest.TextTestRunner(stream=sys.stdout,verbosity=2).run(suite)
 errors,_=validate_repository(ROOT)
 status="PASS" if result.wasSuccessful() and not errors else "FAIL"
 summary={"status":status,"tests_run":result.testsRun,"failures":len(result.failures),"errors":len(result.errors),"skipped":len(result.skipped),"expected_failures":len(result.expectedFailures),"unexpected_successes":len(result.unexpectedSuccesses),"exit_code":0 if status=="PASS" else 1,"source_neutral_validation_errors":errors}
 report=build_report(ROOT,summary)
 report["qualification_status"]=("WINDOWS_CI_PASS_SOURCE_NEUTRAL_SCAFFOLDING_ONLY" if status=="PASS" and os.name=="nt" else "LOCAL_VALIDATION_PASS_SOURCE_NEUTRAL_SCAFFOLDING_ONLY" if status=="PASS" else "QUALIFICATION_FAILED")
 args.report.parent.mkdir(parents=True,exist_ok=True)
 args.report.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
 print("\nE.3.6.6 qualification summary:\n"+json.dumps(summary,indent=2,sort_keys=True))
 print("Evidence report: "+str(args.report))
 return summary["exit_code"]
if __name__=="__main__": raise SystemExit(main())
