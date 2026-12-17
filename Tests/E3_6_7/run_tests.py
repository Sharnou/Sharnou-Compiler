#!/usr/bin/env python3
"""Run the current source, catalog, vector, derivation and E.3.6.7 gate suites."""
from __future__ import annotations
import argparse, json, os, sys, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT))
sys.path.insert(0,str(ROOT/"Tools"/"E3_6_7"))
from Tools.E3_6_7.corpus_gate import build_report, validate_repository
def main():
 parser=argparse.ArgumentParser()
 parser.add_argument("--report",type=Path,default=ROOT/"Build/E3_6_7/qualification-report.json")
 args=parser.parse_args()
 suite=unittest.TestSuite()
 loader=unittest.defaultTestLoader
 for folder in ("E3_6_5_1","E3_6_6","E3_6_3_B","E3_6_3_C","E3_6_7"):
  suite.addTests(loader.discover(str(ROOT/"Tests"/folder),pattern="test_*.py"))
 result=unittest.TextTestRunner(stream=sys.stdout,verbosity=2).run(suite)
 errors,_=validate_repository(ROOT)
 status="PASS" if result.wasSuccessful() and not errors else "FAIL"
 summary={
  "status":status,"tests_run":result.testsRun,"failures":len(result.failures),
  "errors":len(result.errors),"skipped":len(result.skipped),
  "expected_failures":len(result.expectedFailures),"unexpected_successes":len(result.unexpectedSuccesses),
  "exit_code":0 if status=="PASS" else 1,"validation_errors":errors
 }
 report=build_report(ROOT,summary)
 report["qualification_status"]=(
  "WINDOWS_CI_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY" if status=="PASS" and os.name=="nt"
  else "LOCAL_VALIDATION_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY" if status=="PASS"
  else "QUALIFICATION_FAILED"
 )
 args.report.parent.mkdir(parents=True,exist_ok=True)
 args.report.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
 print("\nE.3.6.7 gate qualification summary:\n"+json.dumps(summary,indent=2,sort_keys=True))
 print("Evidence report: "+str(args.report))
 return summary["exit_code"]
if __name__=="__main__":
 raise SystemExit(main())
