"""Capture publisher license/notice/manifest identities without fetching datasets.

This is a metadata-only evidence tool for E.3.6.5.1-B.1. It deliberately does
not retrieve instruction JSON, Parquet, archives, source repositories, or any
other candidate data payload. A successful capture is not a legal opinion,
activity-scope approval, source admission, or permission to parse/use a dataset.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from datetime import datetime, timezone
from http.client import HTTPException
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import HTTPRedirectHandler, Request, build_opener

SCHEMA_ID = "SHARNOU-E3.6.5.1-PUBLISHER-PIN-CAPTURE"
SCHEMA_VERSION = 1
MAX_TOTAL_BYTES = 512 * 1024
USER_AGENT = "Sharnou-E3-6-5-1-Publisher-Metadata-Audit/1.0"

# The allowlist is intentionally metadata-only. Do not add x86.json, insn.json,
# Parquet/LFS objects, archives, APIs returning instruction records, or mirrors.
SOURCES: tuple[dict[str, Any], ...] = (
    {
        "id": "isa-database-license",
        "role": "publisher_license_text",
        "url": "https://instructionsets.com/data/LICENSE",
        "max_bytes": 32 * 1024,
        "required": True,
    },
    {
        "id": "isa-database-notice",
        "role": "publisher_third_party_notice",
        "url": "https://instructionsets.com/data/NOTICE",
        "max_bytes": 64 * 1024,
        "required": True,
    },
    {
        "id": "isa-database-manifest",
        "role": "publisher_manifest_metadata_only",
        "url": "https://instructionsets.com/data/manifest.json",
        "max_bytes": 32 * 1024,
        "required": True,
    },
    {
        "id": "isa-database-data-page",
        "role": "publisher_license_and_scope_page",
        "url": "https://instructionsets.com/data/",
        "max_bytes": 32 * 1024,
        "required": True,
    },
    {
        "id": "x86-64-net-about",
        "role": "publisher_provenance_and_license_scope_page",
        "url": "https://x86-64.net/about/",
        "max_bytes": 64 * 1024,
        "required": True,
    },
    {
        "id": "x86-64-net-insn-notice",
        "role": "publisher_dataset_notice_only",
        "url": "https://x86-64.net/data/insn-NOTICE.txt",
        "max_bytes": 16 * 1024,
        "required": True,
    },
    {
        "id": "x86-64-net-xed-license",
        "role": "publisher_served_upstream_license_copy",
        "url": "https://x86-64.net/licenses/intel-xed-LICENSE.txt",
        "max_bytes": 32 * 1024,
        "required": True,
    },
    {
        "id": "x86-64-net-llvm-license",
        "role": "publisher_served_upstream_license_copy",
        "url": "https://x86-64.net/licenses/llvm-LICENSE.txt",
        "max_bytes": 32 * 1024,
        "required": True,
    },
    {
        "id": "binprey-pinned-dataset-card",
        "role": "pinned_dataset_card_metadata_only",
        "url": "https://huggingface.co/datasets/BinPrey/x86-instruction-test-vectors/raw/486580e3b535be5180a3b71b81a13136cf827d96/README.md",
        "max_bytes": 128 * 1024,
        "required": True,
    },
    {
        "id": "binprey-pinned-license-file",
        "role": "dataset_license_file_if_present",
        "url": "https://huggingface.co/datasets/BinPrey/x86-instruction-test-vectors/raw/486580e3b535be5180a3b71b81a13136cf827d96/LICENSE",
        "max_bytes": 32 * 1024,
        "required": False,
    },
    {
        "id": "binprey-pinned-notice-file",
        "role": "dataset_notice_file_if_present",
        "url": "https://huggingface.co/datasets/BinPrey/x86-instruction-test-vectors/raw/486580e3b535be5180a3b71b81a13136cf827d96/NOTICE",
        "max_bytes": 32 * 1024,
        "required": False,
    },
)

# The upstream raw-file digests were captured in B.0. These constants allow a
# publisher-served copy comparison; Git blob IDs are deliberately not used.
XED_UPSTREAM_LICENSE_SHA256 = "7330526e510d83ee5da23f9653b67024fefab6d0a56bfa76dfdf2497aef647c6"
LLVM_UPSTREAM_LICENSE_SHA256 = "8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee"
CLANG_UPSTREAM_LICENSE_SHA256 = "ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47"
ISA_X86_PUBLISHER_DECLARED_SHA256 = "57b377d379cb6b4c7a2500a4c6aceaf923dbb3e9d712b3ec558f1da7e9fb4e8a"
BINPREY_PINNED_COMMIT = "486580e3b535be5180a3b71b81a13136cf827d96"
REQUIRED_CONTENT_CHECKS = (
    "isa_license_mentions_cc0_1_0",
    "isa_notice_present_and_nonempty",
    "isa_manifest_json_valid",
    "isa_manifest_is_expected_snapshot",
    "isa_data_page_mentions_notice_and_x86_subset",
    "x86_about_mentions_mixed_license_and_dataset",
    "x86_notice_identifies_pinned_xed_and_clang",
    "x86_site_xed_license_matches_b0_upstream_sha256",
    "x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256",
    "binprey_card_revision_is_immutable",
    "binprey_card_declares_mit_metadata",
)


class NoRedirectHandler(HTTPRedirectHandler):
    """Reject redirects so the fixed allowlist cannot silently change hosts."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: ANN001
        return None


def _response_headers(headers: Any) -> dict[str, str]:
    names = ("Content-Type", "Content-Length", "ETag", "Last-Modified", "Date")
    return {name.lower().replace("-", "_"): str(headers.get(name, "")) for name in names}


def fetch_metadata(source: dict[str, Any], opener: Any | None = None) -> dict[str, Any]:
    """Fetch one fixed allowlisted metadata file and hash exact response bytes."""
    approved = next((item for item in SOURCES if item["id"] == source.get("id")), None)
    if approved is None or any(
        source.get(field) != approved[field]
        for field in ("id", "role", "url", "required")
    ):
        raise ValueError("publisher source does not exactly match the fixed metadata allowlist")
    requested_limit = source.get("max_bytes")
    if not isinstance(requested_limit, int) or isinstance(requested_limit, bool):
        raise ValueError("publisher metadata byte limit must be an integer")
    if requested_limit < 1 or requested_limit > int(approved["max_bytes"]):
        raise ValueError("publisher metadata byte limit exceeds the fixed per-file bound")

    parsed = urlparse(str(source["url"]))
    if parsed.scheme != "https" or not parsed.hostname:
        raise ValueError("publisher source must be an absolute HTTPS URL")

    request = Request(
        source["url"],
        headers={"User-Agent": USER_AGENT, "Accept": "*/*", "Accept-Encoding": "identity"},
        method="GET",
    )
    client = opener or build_opener(NoRedirectHandler())
    result: dict[str, Any] = {
        "id": source["id"],
        "role": source["role"],
        "url": source["url"],
        "final_url": None,
        "required": bool(source["required"]),
        "status": "NOT_CAPTURED",
        "http_status": None,
        "byte_count": None,
        "sha256": None,
        "headers": {},
        "body_retained": False,
    }
    try:
        with client.open(request, timeout=25) as response:
            status_value = getattr(response, "status", None)
            if status_value is None:
                status_value = response.getcode()
            status = int(status_value)
            final_url = response.geturl()
            result["final_url"] = final_url
            if final_url != source["url"]:
                raise ValueError("redirect/final URL differs from the fixed publisher URL")
            body = response.read(int(source["max_bytes"]) + 1)
            if len(body) > int(source["max_bytes"]):
                raise ValueError("metadata response exceeded its per-file byte bound")
            result.update(
                status="CAPTURED" if status == 200 else "HTTP_ERROR",
                http_status=status,
                byte_count=len(body),
                sha256=hashlib.sha256(body).hexdigest() if status == 200 else None,
                headers=_response_headers(response.headers),
            )
            if status == 200:
                result["_body_for_validation"] = body
    except HTTPError as exc:
        result.update(status="HTTP_ERROR", http_status=int(exc.code), error="HTTP response rejected")
    except ValueError as exc:
        result.update(status="REJECTED", error=str(exc))
    except URLError as exc:
        result.update(status="NETWORK_ERROR", error=type(exc.reason).__name__)
    except (TimeoutError, OSError, HTTPException, EOFError) as exc:
        result.update(status="NETWORK_ERROR", error=type(exc).__name__)
    return result


def _decode_utf8(data: bytes | None) -> str | None:
    """Decode metadata text strictly; malformed bytes are never normalized."""
    if data is None:
        return None
    try:
        return data.decode("utf-8", errors="strict")
    except UnicodeDecodeError:
        return None


def _contains(data: bytes | None, *needles: str) -> bool:
    text = _decode_utf8(data)
    if text is None:
        return False
    folded = text.casefold()
    return all(needle.casefold() in folded for needle in needles)


def _reject_duplicate_json_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    """Reject duplicate object keys instead of silently accepting last-wins JSON."""
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key}")
        result[key] = value
    return result


def _expected_isa_manifest(data: bytes | None) -> dict[str, Any] | None:
    text = _decode_utf8(data)
    if text is None:
        return None
    try:
        value = json.loads(text, object_pairs_hook=_reject_duplicate_json_keys)
    except (ValueError, json.JSONDecodeError):
        return None
    if not isinstance(value, dict):
        return None
    architectures = value.get("architectures")
    hashes = value.get("sha256")
    if not isinstance(architectures, dict) or not isinstance(hashes, dict):
        return None
    return value


def evaluate_capture(captured: list[dict[str, Any]]) -> dict[str, Any]:
    by_id = {item["id"]: item for item in captured}
    bodies = {key: value.get("_body_for_validation") for key, value in by_id.items()}

    checks: dict[str, bool] = {}
    isa_manifest = _expected_isa_manifest(bodies.get("isa-database-manifest"))
    architectures = isa_manifest.get("architectures") if isa_manifest else None
    manifest_hashes = isa_manifest.get("sha256") if isa_manifest else None

    checks["isa_license_mentions_cc0_1_0"] = _contains(bodies.get("isa-database-license"), "CC0 1.0")
    isa_notice_text = _decode_utf8(bodies.get("isa-database-notice"))
    checks["isa_notice_present_and_nonempty"] = bool(isa_notice_text and isa_notice_text.strip())
    checks["isa_manifest_json_valid"] = isa_manifest is not None
    checks["isa_manifest_is_expected_snapshot"] = bool(
        isa_manifest
        and isa_manifest.get("generated") == "2026-11-25"
        and type(isa_manifest.get("records")) is int
        and isa_manifest.get("records") == 6691
        and type(architectures.get("x86")) is int
        and architectures.get("x86") == 957
        and isinstance(manifest_hashes.get("x86.json"), str)
        and manifest_hashes.get("x86.json") == ISA_X86_PUBLISHER_DECLARED_SHA256
    )
    checks["isa_data_page_mentions_notice_and_x86_subset"] = _contains(
        bodies.get("isa-database-data-page"), "NOTICE", "x86.json", "CC0 1.0"
    )

    checks["x86_about_mentions_mixed_license_and_dataset"] = _contains(
        bodies.get("x86-64-net-about"), "insn.json", "CC BY 4.0", "Apache License 2.0", "Clang"
    )
    checks["x86_notice_identifies_pinned_xed_and_clang"] = _contains(
        bodies.get("x86-64-net-insn-notice"), "Intel XED", "Clang 23.1.2", "Apache License"
    )
    xed_copy = by_id.get("x86-64-net-xed-license", {})
    checks["x86_site_xed_license_matches_b0_upstream_sha256"] = (
        xed_copy.get("sha256") == XED_UPSTREAM_LICENSE_SHA256
    )
    llvm_copy_hash = by_id.get("x86-64-net-llvm-license", {}).get("sha256")
    # The publisher states that its intrinsic data comes from Clang's x86
    # headers, not from the LLVM monorepo root as a whole. At the pinned
    # LLVM Project revision, the applicable source-subtree license is
    # clang/LICENSE.TXT. The site's legacy "llvm-LICENSE.txt" filename is
    # therefore checked against that exact source-path pin.
    checks["x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256"] = (
        llvm_copy_hash == CLANG_UPSTREAM_LICENSE_SHA256
    )

    card_bytes = bodies.get("binprey-pinned-dataset-card")
    card_text = _decode_utf8(card_bytes) or ""
    checks["binprey_card_revision_is_immutable"] = BINPREY_PINNED_COMMIT in by_id.get(
        "binprey-pinned-dataset-card", {}
    ).get("url", "")
    checks["binprey_card_declares_mit_metadata"] = "license: mit" in card_text.casefold()
    checks["binprey_dataset_license_file_present"] = by_id.get("binprey-pinned-license-file", {}).get("status") == "CAPTURED"
    checks["binprey_dataset_notice_file_present"] = by_id.get("binprey-pinned-notice-file", {}).get("status") == "CAPTURED"

    # A rights decision is deliberately not inferred from file presence or license labels.
    # Contributor rights and subset-to-generator lineage remain independently unverified.
    binprey_rights_chain_verified = False
    mandatory_ids = [item["id"] for item in SOURCES if item["required"]]
    all_required_files_captured = all(by_id.get(item, {}).get("status") == "CAPTURED" for item in mandatory_ids)
    core_checks = all(checks.get(name, False) for name in REQUIRED_CONTENT_CHECKS)
    b1_gate_met = bool(all_required_files_captured and core_checks and binprey_rights_chain_verified)

    # Even if the publisher metadata is byte-pinned, dataset bytes remain inaccessible
    # to this tool until the independent activity and provenance gates are separately met.
    b2_authorized = False
    blockers = [
        "BinPrey dataset LICENSE/NOTICE bytes and contributor rights chain are not independently verified.",
        "No independent activity-scope review has cleared automated retrieval, local retention, parsing or CI processing.",
        "ISA Database NOTICE must be reviewed record/field-wise; its publisher-declared x86.json digest is not a raw-byte verification.",
        "x86-64.net is mixed-license and AMD PPR-derived CPU/feature mappings must remain excluded.",
    ]
    return {
        "checks": checks,
        "isa_manifest_facts": {
            "generated": isa_manifest.get("generated") if isa_manifest else None,
            "records": isa_manifest.get("records") if isa_manifest else None,
            "x86_records": isa_manifest.get("architectures", {}).get("x86") if isa_manifest else None,
            "publisher_declared_x86_json_sha256": isa_manifest.get("sha256", {}).get("x86.json") if isa_manifest else None,
            "publisher_declared_digest_independently_verified": False,
        },
        "binprey_rights_chain_verified": binprey_rights_chain_verified,
        "all_required_metadata_files_captured": all_required_files_captured,
        "required_metadata_capture_complete": all_required_files_captured,
        "required_metadata_content_checks_pass": core_checks,
        "capture_operational_status": (
            "REQUIRED_METADATA_CAPTURE_INCOMPLETE" if not all_required_files_captured
            else "REQUIRED_METADATA_CAPTURE_AND_CONTENT_PASS" if core_checks
            else "REQUIRED_METADATA_CONTENT_CHECKS_FAILED"
        ),
        "b1_gate_met": b1_gate_met,
        "b1_status": "COMPLETE" if b1_gate_met else "PARTIAL_BLOCKED",
        "b2_authorized": b2_authorized,
        "b2_status": "BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED",
        "dataset_files_requested": [],
        "dataset_files_or_payload_retained": False,
        "dataset_parsing_performed": False,
        "corpus_admission": "NONE",
        "normative_corpus_vector_count": 0,
        "normative_corpus_status": "NOT_FROZEN",
        "blockers": blockers,
    }


def _clean_capture(item: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in item.items() if key != "_body_for_validation"}


def build_report(captured: list[dict[str, Any]], *, commit: str = "", ref: str = "") -> dict[str, Any]:
    total = sum(int(item.get("byte_count") or 0) for item in captured)
    if total > MAX_TOTAL_BYTES:
        raise ValueError("total publisher metadata capture exceeded global byte bound")
    evaluation = evaluate_capture(captured)
    return {
        "schema_id": SCHEMA_ID,
        "schema_version": SCHEMA_VERSION,
        "captured_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "repository": "Sharnou/Sharnou-Compiler",
        "branch_or_ref": ref,
        "capture_commit": commit,
        "capture_scope": "LICENSE_NOTICE_AND_PUBLISHER_METADATA_ONLY",
        "network_allowlist": [item["url"] for item in SOURCES],
        "network_denylist_patterns": ["/x86.json", "/insn.json", ".parquet", ".jsonl", ".zip", ".tar"],
        "total_metadata_bytes": total,
        "files": [_clean_capture(item) for item in captured],
        "evaluation": evaluation,
        "non_claims": [
            "This report is not a legal opinion or rights adjudication.",
            "A publisher license label does not independently verify contributor rights or every retained field.",
            "No instruction dataset or Parquet payload was requested, downloaded, parsed, retained, or ingested.",
            "No normative source, vector, decoder behavior, ABI behavior, or physical-read property is qualified by this report.",
        ],
    }


def validate_report(report: Any) -> list[str]:
    """Validate report shape and internal consistency without network access.

    This is deliberately not a cryptographic authenticity check: a detached
    report cannot prove which bytes a remote server returned. It verifies that
    the report does not contradict the fixed capture contract.
    """
    errors: list[str] = []
    if not isinstance(report, dict) or report.get("schema_id") != SCHEMA_ID:
        return ["publisher pin report schema_id is invalid"]

    expected_report_keys = {
        "schema_id", "schema_version", "captured_at_utc", "repository",
        "branch_or_ref", "capture_commit", "capture_scope", "network_allowlist",
        "network_denylist_patterns", "total_metadata_bytes", "files",
        "evaluation", "non_claims",
    }
    if set(report) != expected_report_keys:
        errors.append("publisher pin report has missing or unexpected top-level keys")
    if type(report.get("schema_version")) is not int or report.get("schema_version") != SCHEMA_VERSION:
        errors.append("publisher pin report schema_version is unsupported")
    if report.get("repository") != "Sharnou/Sharnou-Compiler":
        errors.append("publisher pin report repository identity is invalid")
    if not isinstance(report.get("branch_or_ref"), str):
        errors.append("branch_or_ref must be a string")
    commit = report.get("capture_commit")
    if not isinstance(commit, str) or (commit and (len(commit) != 40 or any(c not in "0123456789abcdef" for c in commit.lower()))):
        errors.append("capture_commit must be empty or a 40-character hexadecimal commit")
    timestamp = report.get("captured_at_utc")
    if not isinstance(timestamp, str):
        errors.append("captured_at_utc must be an ISO-8601 string")
    else:
        try:
            parsed_timestamp = datetime.fromisoformat(timestamp.replace("Z", "+00:00"))
            if parsed_timestamp.tzinfo is None or parsed_timestamp.utcoffset() is None:
                errors.append("captured_at_utc must include a UTC offset")
            elif parsed_timestamp.utcoffset().total_seconds() != 0:
                errors.append("captured_at_utc must be UTC")
        except ValueError:
            errors.append("captured_at_utc must be a valid ISO-8601 timestamp")

    allowed_by_id = {item["id"]: item for item in SOURCES}
    allowed_urls = {item["url"] for item in SOURCES}
    urls = report.get("network_allowlist")
    if (
        not isinstance(urls, list)
        or not all(isinstance(url, str) for url in urls)
        or len(urls) != len(allowed_urls)
        or set(urls) != allowed_urls
    ):
        errors.append("network_allowlist does not equal the fixed metadata-only source set")
    expected_denylist = ["/x86.json", "/insn.json", ".parquet", ".jsonl", ".zip", ".tar"]
    if report.get("network_denylist_patterns") != expected_denylist:
        errors.append("network_denylist_patterns does not match the fixed dataset-payload exclusions")
    if report.get("dataset_files_requested"):
        errors.append("dataset artifact requests are forbidden in B.1 capture")
    if report.get("capture_scope") != "LICENSE_NOTICE_AND_PUBLISHER_METADATA_ONLY":
        errors.append("capture scope is not restricted to license/notice/metadata")
    expected_non_claims = [
        "This report is not a legal opinion or rights adjudication.",
        "A publisher license label does not independently verify contributor rights or every retained field.",
        "No instruction dataset or Parquet payload was requested, downloaded, parsed, retained, or ingested.",
        "No normative source, vector, decoder behavior, ABI behavior, or physical-read property is qualified by this report.",
    ]
    if report.get("non_claims") != expected_non_claims:
        errors.append("non_claims does not match the fixed evidence-boundary statements")

    evaluation = report.get("evaluation")
    expected_evaluation_keys = {
        "checks", "isa_manifest_facts", "binprey_rights_chain_verified",
        "all_required_metadata_files_captured", "required_metadata_capture_complete",
        "required_metadata_content_checks_pass", "capture_operational_status",
        "b1_gate_met", "b1_status", "b2_authorized",
        "b2_status", "dataset_files_requested", "dataset_files_or_payload_retained",
        "dataset_parsing_performed", "corpus_admission", "normative_corpus_vector_count",
        "normative_corpus_status", "blockers",
    }
    check_names = {
        "isa_license_mentions_cc0_1_0",
        "isa_notice_present_and_nonempty",
        "isa_manifest_json_valid",
        "isa_manifest_is_expected_snapshot",
        "isa_data_page_mentions_notice_and_x86_subset",
        "x86_about_mentions_mixed_license_and_dataset",
        "x86_notice_identifies_pinned_xed_and_clang",
        "x86_site_xed_license_matches_b0_upstream_sha256",
        "x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256",
        "binprey_card_revision_is_immutable",
        "binprey_card_declares_mit_metadata",
        "binprey_dataset_license_file_present",
        "binprey_dataset_notice_file_present",
    }
    if not isinstance(evaluation, dict):
        errors.append("evaluation object is missing")
    else:
        if set(evaluation) != expected_evaluation_keys:
            errors.append("evaluation has missing or unexpected keys")
        checks = evaluation.get("checks")
        if not isinstance(checks, dict) or set(checks) != check_names or any(type(v) is not bool for v in checks.values()):
            errors.append("evaluation checks must contain the closed boolean check set")
        else:
            content_checks_pass = all(checks.get(name) is True for name in REQUIRED_CONTENT_CHECKS)
            if evaluation.get("required_metadata_content_checks_pass") is not content_checks_pass:
                errors.append("required_metadata_content_checks_pass does not match the fixed content checks")
        facts = evaluation.get("isa_manifest_facts")
        if not isinstance(facts, dict) or set(facts) != {
            "generated", "records", "x86_records", "publisher_declared_x86_json_sha256",
            "publisher_declared_digest_independently_verified",
        }:
            errors.append("isa_manifest_facts has an invalid shape")
        elif facts.get("publisher_declared_digest_independently_verified") is not False:
            errors.append("publisher-declared x86.json digest cannot be marked independently verified in B.1")
        if evaluation.get("b2_authorized") is not False:
            errors.append("B.1 capture must never authorize B.2 data acquisition")
        if evaluation.get("b1_gate_met") is not False or evaluation.get("b1_status") != "PARTIAL_BLOCKED":
            errors.append("B.1 capture cannot self-adjudicate the independent rights/provenance gate")
        if evaluation.get("binprey_rights_chain_verified") is not False:
            errors.append("B.1 capture cannot assert BinPrey contributor-rights verification")
        if evaluation.get("dataset_files_requested") != []:
            errors.append("B.1 capture must have an empty dataset request list")
        if evaluation.get("dataset_files_or_payload_retained") is not False:
            errors.append("dataset payload must not be retained")
        if evaluation.get("dataset_parsing_performed") is not False:
            errors.append("dataset parsing must not occur in B.1 capture")
        if evaluation.get("corpus_admission") != "NONE":
            errors.append("candidate data cannot be admitted to corpus by B.1 capture")
        if type(evaluation.get("normative_corpus_vector_count")) is not int or evaluation.get("normative_corpus_vector_count") != 0:
            errors.append("normative vector count must remain zero")
        if evaluation.get("normative_corpus_status") != "NOT_FROZEN":
            errors.append("normative corpus must remain NOT_FROZEN")
        if evaluation.get("b2_status") != "BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED":
            errors.append("B.2 must remain blocked with no data fetch/hash attempt")
        blockers = evaluation.get("blockers")
        if not isinstance(blockers, list) or not blockers or any(not isinstance(x, str) or not x for x in blockers):
            errors.append("evaluation blockers must be a non-empty string array")

    files = report.get("files")
    by_id: dict[str, dict[str, Any]] = {}
    expected_file_keys = {
        "id", "role", "url", "final_url", "required", "status", "http_status",
        "byte_count", "sha256", "headers", "body_retained",
    }
    if not isinstance(files, list) or len(files) != len(SOURCES):
        errors.append("file pin list does not match the closed source list")
    else:
        ordered_ids: list[str] = []
        for row in files:
            if not isinstance(row, dict):
                errors.append("file pin row is not an object")
                continue
            source_id = row.get("id")
            if not isinstance(source_id, str) or source_id not in allowed_by_id:
                errors.append("file pin contains an unknown source identifier")
                continue
            if source_id in by_id:
                errors.append("file pin list contains a duplicate source identifier")
                continue
            by_id[source_id] = row
            ordered_ids.append(source_id)

            source_spec = allowed_by_id[source_id]
            allowed_row_keys = expected_file_keys | {"error"}
            if set(row) - allowed_row_keys or not expected_file_keys.issubset(row):
                errors.append(f"file pin row has missing or unexpected keys: {source_id}")
            if row.get("url") != source_spec["url"]:
                errors.append(f"file pin URL does not match fixed source: {source_id}")
            final_url = row.get("final_url")
            if final_url is not None and not isinstance(final_url, str):
                errors.append(f"file pin final_url must be a string or null: {source_id}")
            if row.get("status") == "CAPTURED" and final_url != source_spec["url"]:
                errors.append(f"captured file final URL must equal the exact requested URL: {source_id}")
            if row.get("role") != source_spec["role"]:
                errors.append(f"file pin role does not match fixed source: {source_id}")
            if row.get("required") is not source_spec["required"]:
                errors.append(f"file pin required flag does not match fixed source: {source_id}")
            headers = row.get("headers")
            allowed_header_names = {"content_type", "content_length", "etag", "last_modified", "date"}
            if not isinstance(headers, dict) or set(headers) - allowed_header_names or any(not isinstance(v, str) for v in headers.values()):
                errors.append(f"file pin headers must contain only bounded string metadata: {source_id}")
            if row.get("body_retained") is not False:
                errors.append("publisher license/notice body must not be retained in report")
            if "error" in row and (not isinstance(row["error"], str) or not row["error"]):
                errors.append(f"file pin error must be a non-empty string when present: {source_id}")

            status = row.get("status")
            allowed_statuses = {
                "CAPTURED", "HTTP_ERROR", "NETWORK_ERROR", "REJECTED",
                "SKIPPED_TOTAL_LIMIT", "NOT_CAPTURED",
            }
            if not isinstance(status, str) or status not in allowed_statuses:
                errors.append(f"file pin has an invalid status: {source_id}")
                continue
            byte_count = row.get("byte_count")
            digest = row.get("sha256")
            http_status = row.get("http_status")
            if status == "CAPTURED":
                if type(http_status) is not int or http_status != 200:
                    errors.append(f"captured file must have HTTP 200: {source_id}")
                if type(byte_count) is not int or byte_count < 0 or byte_count > source_spec["max_bytes"]:
                    errors.append(f"captured file byte count is invalid or out of bounds: {source_id}")
                if not isinstance(digest, str) or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
                    errors.append(f"captured file SHA-256 is invalid: {source_id}")
                if "error" in row:
                    errors.append(f"captured file must not contain an error: {source_id}")
            else:
                if digest is not None:
                    errors.append(f"uncaptured file must not claim a SHA-256: {source_id}")
                if byte_count is not None and (type(byte_count) is not int or byte_count < 0 or byte_count > source_spec["max_bytes"]):
                    errors.append(f"uncaptured file byte count is invalid: {source_id}")
                if status == "HTTP_ERROR":
                    if type(http_status) is not int or not (100 <= http_status <= 599) or http_status == 200:
                        errors.append(f"HTTP_ERROR must contain a non-200 HTTP status: {source_id}")
                elif http_status is not None:
                    errors.append(f"non-HTTP failure must not claim an HTTP status: {source_id}")
                if status in {"NETWORK_ERROR", "REJECTED"} and (byte_count is not None or "error" not in row):
                    errors.append(f"network/rejection failure must include an error and no byte count: {source_id}")
                if status == "SKIPPED_TOTAL_LIMIT" and (byte_count != 0 or "error" in row):
                    errors.append(f"total-limit skipped file must record zero bytes and no error: {source_id}")
                if status == "NOT_CAPTURED" and (byte_count not in (None, 0) or "error" not in row):
                    errors.append(f"not-captured file must include an error or zero-byte marker: {source_id}")

        expected_order = [item["id"] for item in SOURCES]
        if ordered_ids != expected_order:
            errors.append("file pin rows are not in canonical allowlist order")

    if set(by_id) != set(allowed_by_id):
        errors.append("file pin identifiers do not match the closed source list")

    if isinstance(files, list):
        counts: list[int] = []
        for row in files:
            if isinstance(row, dict) and row.get("byte_count") is not None:
                count = row.get("byte_count")
                if type(count) is int and count >= 0:
                    counts.append(count)
        calculated_total = sum(counts)
        if type(report.get("total_metadata_bytes")) is not int or report.get("total_metadata_bytes") != calculated_total or calculated_total > MAX_TOTAL_BYTES:
            errors.append("total_metadata_bytes does not match bounded captured metadata byte counts")

        required_ids = {item["id"] for item in SOURCES if item["required"]}
        all_required_captured = all(by_id.get(source_id, {}).get("status") == "CAPTURED" for source_id in required_ids)
        if isinstance(evaluation, dict):
            if evaluation.get("all_required_metadata_files_captured") is not all_required_captured:
                errors.append("all_required_metadata_files_captured does not match required publisher file results")
            if evaluation.get("required_metadata_capture_complete") is not all_required_captured:
                errors.append("required_metadata_capture_complete does not match required publisher file results")
            checks = evaluation.get("checks")
            content_checks_pass = isinstance(checks, dict) and all(
                checks.get(name) is True for name in REQUIRED_CONTENT_CHECKS
            )
            expected_status = (
                "REQUIRED_METADATA_CAPTURE_INCOMPLETE" if not all_required_captured
                else "REQUIRED_METADATA_CAPTURE_AND_CONTENT_PASS" if content_checks_pass
                else "REQUIRED_METADATA_CONTENT_CHECKS_FAILED"
            )
            if evaluation.get("capture_operational_status") != expected_status:
                errors.append("capture_operational_status does not match capture/content results")

            expected_presence = {
                "binprey_dataset_license_file_present": by_id.get("binprey-pinned-license-file", {}).get("status") == "CAPTURED",
                "binprey_dataset_notice_file_present": by_id.get("binprey-pinned-notice-file", {}).get("status") == "CAPTURED",
            }
            checks = evaluation.get("checks")
            if isinstance(checks, dict):
                for name, value in expected_presence.items():
                    if checks.get(name) is not value:
                        errors.append(f"evaluation check {name} does not match exact optional-file result")
                for name, source_id in {
                    "isa_license_mentions_cc0_1_0": "isa-database-license",
                    "isa_notice_present_and_nonempty": "isa-database-notice",
                    "isa_manifest_json_valid": "isa-database-manifest",
                    "isa_manifest_is_expected_snapshot": "isa-database-manifest",
                    "isa_data_page_mentions_notice_and_x86_subset": "isa-database-data-page",
                    "x86_about_mentions_mixed_license_and_dataset": "x86-64-net-about",
                    "x86_notice_identifies_pinned_xed_and_clang": "x86-64-net-insn-notice",
                    "binprey_card_declares_mit_metadata": "binprey-pinned-dataset-card",
                }.items():
                    if checks.get(name) is True and by_id.get(source_id, {}).get("status") != "CAPTURED":
                        errors.append(f"evaluation check {name} cannot pass without a captured source row")
                if checks.get("x86_site_xed_license_matches_b0_upstream_sha256") is not (
                    by_id.get("x86-64-net-xed-license", {}).get("sha256") == XED_UPSTREAM_LICENSE_SHA256
                ):
                    errors.append("x86 site XED license comparison does not match the captured digest")
                if checks.get("x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256") is not (
                    by_id.get("x86-64-net-llvm-license", {}).get("sha256") == CLANG_UPSTREAM_LICENSE_SHA256
                ):
                    errors.append("x86 site LLVM-labelled license copy does not match the pinned Clang header-subtree license digest")
            facts = evaluation.get("isa_manifest_facts")
            if isinstance(facts, dict):
                declared_digest = facts.get("publisher_declared_x86_json_sha256")
                if declared_digest is not None and declared_digest != ISA_X86_PUBLISHER_DECLARED_SHA256:
                    errors.append("ISA manifest fact contains an unexpected publisher-declared x86.json digest")
                if facts.get("generated") is not None and not isinstance(facts.get("generated"), str):
                    errors.append("ISA manifest generated fact must be a string or null")
                for key in ("records", "x86_records"):
                    if facts.get(key) is not None and type(facts.get(key)) is not int:
                        errors.append(f"ISA manifest fact {key} must be an integer or null")

    return errors


def capture_all() -> list[dict[str, Any]]:
    """Capture metadata under a cumulative cap, never candidate data payloads."""
    opener = build_opener(NoRedirectHandler())
    captured: list[dict[str, Any]] = []
    total = 0
    for source in SOURCES:
        remaining = MAX_TOTAL_BYTES - total
        if remaining <= 0:
            captured.append({
                "id": source["id"], "role": source["role"], "url": source["url"],
                "final_url": None, "required": bool(source["required"]), "status": "SKIPPED_TOTAL_LIMIT",
                "http_status": None, "byte_count": 0, "sha256": None,
                "headers": {}, "body_retained": False,
            })
            continue
        bounded_source = dict(source, max_bytes=min(int(source["max_bytes"]), remaining))
        item = fetch_metadata(bounded_source, opener)
        total += int(item.get("byte_count") or 0)
        captured.append(item)
    return captured


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", help="write metadata-only evidence JSON")
    parser.add_argument("--summary-path", help="append a concise summary to a GitHub Actions step summary")
    parser.add_argument("--validate-report", help="validate an existing evidence JSON file without network access")
    args = parser.parse_args()

    if args.validate_report:
        try:
            report = json.loads(
                Path(args.validate_report).read_text(encoding="utf-8"),
                object_pairs_hook=_reject_duplicate_json_keys,
            )
        except (OSError, ValueError, json.JSONDecodeError) as exc:
            print(f"REPORT_READ_ERROR: {type(exc).__name__}", file=sys.stderr)
            return 2
        errors = validate_report(report)
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        if errors:
            return 1
        print("PUBLISHER PIN REPORT STRUCTURE PASS")
        print(f"B1_STATUS: {report['evaluation']['b1_status']}")
        print(f"B2_STATUS: {report['evaluation']['b2_status']}")
        return 0

    if not args.output:
        parser.error("--output is required unless --validate-report is used")

    captured = capture_all()
    report = build_report(
        captured,
        commit=os.environ.get("GITHUB_SHA", ""),
        ref=os.environ.get("GITHUB_REF", os.environ.get("GITHUB_REF_NAME", "")),
    )
    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")

    evaluation = report["evaluation"]
    lines = [
        "## E.3.6.5.1-B.1 publisher metadata pin capture",
        f"- Capture files: {len(captured)}; metadata bytes: {report['total_metadata_bytes']}",
        f"- B.1 gate: **{evaluation['b1_status']}**",
        f"- B.2 gate: **{evaluation['b2_status']}**",
        f"- Normative corpus: **0 / NOT_FROZEN**",
        "- Data payload retrieval/parsing/retention: **NOT PERFORMED**",
    ]
    for item in captured:
        lines.append(
            f"- `{item['id']}`: {item['status']} / HTTP {item.get('http_status')} / "
            f"{item.get('byte_count')} bytes / SHA-256 `{item.get('sha256')}`"
        )
    if args.summary_path:
        with Path(args.summary_path).open("a", encoding="utf-8", newline="\n") as stream:
            stream.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    errors = validate_report(report)
    if errors:
        for error in errors:
            print(f"REPORT_ERROR: {error}", file=sys.stderr)
        return 2
    print(f"REPORT_PATH: {output_path}")
    print(f"B1_STATUS: {evaluation['b1_status']}")
    print(f"B2_STATUS: {evaluation['b2_status']}")
    print(f"CAPTURE_OPERATIONAL_STATUS: {evaluation['capture_operational_status']}")
    if not evaluation["required_metadata_capture_complete"]:
        print("CAPTURE_INCOMPLETE: one or more required publisher metadata endpoints were not captured; inspect the report artifact.", file=sys.stderr)
        return 3
    if not evaluation["required_metadata_content_checks_pass"]:
        print("METADATA_CONTENT_CHECKS_FAILED: captured responses do not satisfy the fixed metadata contract; inspect the report artifact.", file=sys.stderr)
        return 4
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
