"""Create a run-bound, self-contained R2.7 evidence attestation on Windows CI.

This script runs only after the R2.6, R2.7 and Stage 7A suites have passed.
It binds the exact checkout commit/tree, relevant tracked inputs, runner/job
context, test counts and captured logs. It does not download/build dependencies.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]

def git(*arguments: str) -> bytes:
    result = subprocess.run(
        ["git", *arguments],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode:
        raise RuntimeError(
            f"git {' '.join(arguments)} failed ({result.returncode}): "
            f"{result.stderr.decode('utf-8', errors='replace')}"
        )
    return result.stdout

def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def require_single(pattern: str, text: str, label: str) -> re.Match[str]:
    matches = list(re.finditer(pattern, text, re.MULTILINE))
    if len(matches) != 1:
        raise RuntimeError(f"{label}: expected exactly one match, found {len(matches)}")
    return matches[0]

def decode_log_bytes(raw: bytes, name: str) -> str:
    """Decode CI logs written by Python and Windows PowerShell 5.1.

    PowerShell 5.1 Out-File/Tee-Object commonly emits UTF-16LE with a BOM,
    while the Python test-log merger writes UTF-8 without a BOM. Preserve and
    hash the exact raw bytes separately; decode only for semantic inspection.
    """
    try:
        if raw.startswith(b"\xef\xbb\xbf"):
            return raw.decode("utf-8-sig", errors="strict")
        if raw.startswith(b"\xff\xfe"):
            return raw.decode("utf-16", errors="strict")
        if raw.startswith(b"\xfe\xff"):
            return raw.decode("utf-16", errors="strict")
        return raw.decode("utf-8", errors="strict")
    except UnicodeDecodeError as exc:
        raise RuntimeError(f"{name} has an unsupported or malformed text encoding: {exc}") from exc

def read_log(temp: Path, name: str) -> tuple[str, dict[str, Any]]:
    path = temp / name
    if not path.is_file():
        raise RuntimeError(f"required CI log is missing: {path}")
    raw = path.read_bytes()
    text = decode_log_bytes(raw, name)
    if "FAILED (" in text or "Traceback (most recent call last)" in text:
        raise RuntimeError(f"failure marker found in {name}")
    ok = re.search(r"(?m)^OK\s*$", text) is not None
    if not ok:
        raise RuntimeError(f"{name} has no unittest OK summary")
    count = int(require_single(r"(?m)^Ran (\d+) tests in ", text, name).group(1))
    return text, {"file": name, "bytes": len(raw), "sha256": sha256(raw), "tests": count, "status": "PASS"}

def tracked_input_paths() -> list[str]:
    raw = git("ls-files", "-z")
    paths = [item.decode("utf-8", errors="strict") for item in raw.split(b"\0") if item]
    exact = {
        "Test.ps1",
        ".gitattributes",
        ".github/workflows/stage7a-control-flow.yml",
        ".github/workflows/intel-sdm-source-pin.yml",
        ".github/workflows/intel-edc-route-resolution.yml",
        "Tests/Test-R2.6.py",
        "Tests/Test-R2.7.py",
        "Tests/Test-SourceEncoding.ps1",
        "Tests/Test-IntelSdmSourceManifest.ps1",
        "Tests/Test-Stage7A.ps1",
    }
    prefixes = (
        "Tests/R2_6/",
        "Tests/R2_7/",
        "Tools/R2_6/",
        "Tools/R2_7/",
        "Schemas/E3.6.2/",
        "Evidence/H4.0/E3.6.1/",
        "Tools/E3_6_3/",
    )
    docs_prefix = "Docs/H4.0-E.3.6.2-"
    a3_prefixes = (
        "Docs/H4.0-E.3.6.3-A3",
    )
    selected = [
        path for path in paths
        if path in exact or path.startswith(prefixes) or
        path.startswith(docs_prefix) or path.startswith(a3_prefixes)
    ]
    return sorted(set(selected))

def bind_source_file(relative: str) -> dict[str, Any]:
    path = ROOT / Path(relative)
    if not path.is_file():
        raise RuntimeError(f"tracked source input missing from worktree: {relative}")
    blob_sha = git("rev-parse", f"HEAD:{relative}").decode("ascii").strip()
    canonical = git("cat-file", "blob", f"HEAD:{relative}")
    clean_blob = git("hash-object", f"--path={relative}", relative).decode("ascii").strip()
    if clean_blob != blob_sha:
        raise RuntimeError(
            f"worktree clean-filter identity differs from HEAD for {relative}: "
            f"{clean_blob} != {blob_sha}"
        )
    return {
        "path": relative,
        "git_blob_sha1": blob_sha,
        "canonical_blob_bytes": len(canonical),
        "canonical_blob_sha256": sha256(canonical),
    }

def main() -> int:
    if len(sys.argv) != 2:
        raise RuntimeError("usage: write_evidence_binding.py <output-json>")
    temp = Path(os.environ["RUNNER_TEMP"])
    output = Path(sys.argv[1])
    if not output.is_absolute():
        output = (ROOT / output).resolve()

    head = git("rev-parse", "HEAD").decode("ascii").strip()
    tree = git("rev-parse", "HEAD^{tree}").decode("ascii").strip()
    env_head = os.environ.get("GITHUB_SHA", "").strip()
    if not env_head or env_head.lower() != head.lower():
        raise RuntimeError(f"GITHUB_SHA does not bind the checked-out HEAD: {env_head} != {head}")
    dirty = git("status", "--porcelain", "--untracked-files=no").decode("utf-8", errors="strict")
    if dirty.strip():
        raise RuntimeError("tracked worktree is dirty after qualification:\n" + dirty)

    r26_text, r26 = read_log(temp, "r26-tests.log")
    r27_text, r27 = read_log(temp, "r27-tests.log")
    encoding_raw = (temp / "encoding.log").read_bytes()
    encoding_text = decode_log_bytes(encoding_raw, "encoding.log")
    encoding_count = int(require_single(
        r"(?m)^PASS: (\d+) repository files are valid UTF-8 without BOM\.\r?$",
        encoding_text,
        "source encoding scan",
    ).group(1))
    encoding_cases = len(re.findall(r"(?m)^PASS: (?:ASCII text without BOM|empty UTF-8 input|valid UTF-8 non-ASCII text|malformed UTF-8 rejected|UTF-8 BOM rejected)\r?$", encoding_text))
    if encoding_cases != 5 or "Source encoding result: PASS" not in encoding_text:
        raise RuntimeError(f"source encoding regression inventory is incomplete: {encoding_cases}/5")

    stage_raw = (temp / "stage7a.log").read_bytes()
    stage_text = decode_log_bytes(stage_raw, "stage7a.log")
    stage_match = require_single(
        r"(?m)^Stage 7A tests: (\d+) passed, (\d+) failed, (\d+) total\.\r?$",
        stage_text,
        "Stage 7A test summary",
    )
    stage_passed, stage_failed, stage_total = map(int, stage_match.groups())
    if stage_failed != 0 or stage_passed != stage_total or "Stage 7A test result: PASS" not in stage_text or "Combined result: PASS" not in stage_text:
        raise RuntimeError("Stage 7A final test result is not a clean PASS")

    if r26["tests"] != 170:
        raise RuntimeError(f"R2.6 expected frozen 170-test baseline, got {r26['tests']}")
    if r27["tests"] < 100:
        raise RuntimeError(f"R2.7 combined regression count (R2.7.1-R2.7.8) unexpectedly low: {r27['tests']}")
    if stage_total != 23:
        raise RuntimeError(f"Stage 7A frozen baseline expected 23, got {stage_total}")

    source_files = [bind_source_file(path) for path in tracked_input_paths()]
    log_files = {}
    for name in ("r26-tests.log", "r27-tests.log", "encoding.log", "stage7a.log"):
        raw = (temp / name).read_bytes()
        log_files[name] = {"bytes": len(raw), "sha256": sha256(raw)}

    run_id = os.environ.get("GITHUB_RUN_ID", "")
    run_number = os.environ.get("GITHUB_RUN_NUMBER", "")
    run_attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "")
    workflow = os.environ.get("GITHUB_WORKFLOW", "")
    job_name = os.environ.get("GITHUB_JOB", "")
    if not all((run_id, run_number, run_attempt, workflow, job_name)):
        raise RuntimeError("GitHub Actions run/job identity environment is incomplete")

    result = {
        "schema": "SHARNOU_E3_6_2_R2_7_10_EVIDENCE_BINDING_V1",
        "status": "PASS",
        "repository": os.environ.get("GITHUB_REPOSITORY", ""),
        "branch": os.environ.get("GITHUB_REF_NAME", ""),
        "workflow": workflow,
        "workflow_ref": os.environ.get("GITHUB_WORKFLOW_REF", ""),
        "workflow_sha": os.environ.get("GITHUB_WORKFLOW_SHA", ""),
        "workflow_run": {
            "id": run_id,
            "number": int(run_number),
            "attempt": int(run_attempt),
            "event": os.environ.get("GITHUB_EVENT_NAME", ""),
            "head_sha": head,
            "head_tree_sha": tree,
            "url": f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{os.environ.get('GITHUB_REPOSITORY', '')}/actions/runs/{run_id}",
        },
        "job": {
            "name": job_name,
            "numeric_job_id": "RESOLVED_FROM_GITHUB_ACTIONS_RUN_JOBS_API_AFTER_COMPLETION",
            "runner_os": os.environ.get("RUNNER_OS", ""),
            "runner_arch": os.environ.get("RUNNER_ARCH", ""),
            "runner_name": os.environ.get("RUNNER_NAME", ""),
            "image_os": os.environ.get("ImageOS", ""),
            "image_version": os.environ.get("ImageVersion", ""),
        },
        "test_results": {
            "R2.6": r26,
            "R2.7.1_through_R2.7.10": r27,
            "source_encoding": {
                "status": "PASS",
                "regression_cases_passed": encoding_cases,
                "regression_cases_total": 5,
                "repository_files_valid_utf8_without_bom": encoding_count,
            },
            "Stage_7A": {
                "status": "PASS",
                "passed": stage_passed,
                "failed": stage_failed,
                "total": stage_total,
            },
        },
        "captured_logs": log_files,
        "source_binding": {
            "method": "For every path, bind HEAD:path Git blob SHA-1 to git hash-object --path clean-filter result, and SHA-256 the exact git cat-file blob HEAD:path bytes.",
            "file_count": len(source_files),
            "files": source_files,
        },
        "clean_checkout": True,
        "scope_nonclaims": [
            "This CI evidence does not execute Decoder A or Decoder B.",
            "It does not qualify physical memory-read boundaries, golden-corpus completeness or differential decoding.",
            "It does not authorize PE verifier promotion, RE-5, compiler promotion, PR merge or default-branch update.",
            "Raw upstream source archive SHA-256 values are not established by Git-tree inventory manifests.",
        ],
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")
    print(f"R2.7.10 evidence binding: PASS ({len(source_files)} tracked source/evidence files)")
    print(f"R2.6 tests: {r26['tests']}; R2.7.1-R2.7.10 tests: {r27['tests']}; Stage 7A: {stage_total}/{stage_total}")
    print(f"Evidence binding file: {output}")
    return 0

if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"R2.7.10 evidence binding BLOCKED: {type(exc).__name__}: {exc}", file=sys.stderr)
        raise SystemExit(4)
