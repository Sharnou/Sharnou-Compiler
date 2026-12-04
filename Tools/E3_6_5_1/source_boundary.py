#!/usr/bin/env python3
"""Fail-closed validator for the E.3.6.5 current-release source boundary."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

SCHEMA_ID = "SHARNOU-E3.6.5-CURRENT-RELEASE-SOURCE-BOUNDARY"
ACTIVITIES = {
    "human_review",
    "local_retention",
    "automated_retrieval",
    "parsing_text_mining",
    "independent_derivation",
    "ci_processing",
    "expected_result_publication",
    "redistribution",
    "commercial_use",
}
ALLOWED_ACTIVITY_STATUSES = {"LIMITED", "EXCLUDED", "NOT_ADJUDICATED"}
SHA_RE = re.compile(r"^[0-9a-f]{40}$")

TOP_KEYS = {
    "schema_id", "schema_version", "decision_date", "repository", "branch",
    "basis_commit", "disposition", "legal_conclusion", "required_activities",
    "allowed_activity_statuses", "sources", "current_release_boundary",
    "governance", "hard_stops",
}
SOURCE_KEYS = {
    "id", "name", "source_class", "role", "rights_status", "provenance_status",
    "normative_admission", "activity_decisions", "evidence", "reason_codes", "notes",
}
OPTIONAL_SOURCE_KEYS = {"upstream_revision"}
BOUNDARY_KEYS = {
    "normative_corpus_allowlist", "normative_supported_instruction_forms",
    "normative_vector_count", "corpus_status", "corpus_freeze_eligible",
    "decoder_implementation_authorized", "vendor_source_acquisition_enabled",
    "candidate_payload_acquisition_authorized",
    "normative_expected_result_publication_authorized", "support_claim", "reason",
}
GOVERNANCE_KEYS = {
    "decision_kind", "legal_opinion", "independent_substantive_review_status",
    "independent_review_required_before_any_positive_admission",
    "no_personal_attestation_required", "admission_rule", "permitted_next_work",
    "blocked_next_work",
}
VENDOR_BLOCKED_ACTIVITIES = {
    "automated_retrieval", "parsing_text_mining", "independent_derivation",
    "ci_processing", "expected_result_publication", "redistribution",
    "commercial_use",
}


def validate_decision(decision: Any) -> list[str]:
    errors: list[str] = []
    if not isinstance(decision, dict):
        return ["decision must be a JSON object"]

    missing = TOP_KEYS - set(decision)
    extra = set(decision) - TOP_KEYS
    if missing:
        errors.append("missing top-level keys: " + ", ".join(sorted(missing)))
    if extra:
        errors.append("unexpected top-level keys: " + ", ".join(sorted(extra)))
    if decision.get("schema_id") != SCHEMA_ID:
        errors.append("unexpected schema_id")
    if decision.get("schema_version") != 1:
        errors.append("schema_version must be 1")
    if decision.get("repository") != "Sharnou/Sharnou-Compiler":
        errors.append("repository must be Sharnou/Sharnou-Compiler")
    if decision.get("branch") != "audit/h4-e36-2-decoder-contract":
        errors.append("decision must target the audited feature branch")
    if not isinstance(decision.get("basis_commit"), str) or not SHA_RE.fullmatch(
        decision.get("basis_commit", "")
    ):
        errors.append("basis_commit must be a full 40-character commit SHA")
    if decision.get("disposition") != "NO_NORMATIVE_SOURCE_ADMITTED_CURRENT_RELEASE":
        errors.append("current-release disposition must deny normative admission")
    if decision.get("legal_conclusion") is not False:
        errors.append("decision must explicitly state that it is not a legal conclusion")

    activities = decision.get("required_activities")
    if not isinstance(activities, list) or set(activities) != ACTIVITIES or len(activities) != len(ACTIVITIES):
        errors.append("required_activities must equal the closed nine-activity set")
    statuses = decision.get("allowed_activity_statuses")
    if not isinstance(statuses, list) or set(statuses) != ALLOWED_ACTIVITY_STATUSES:
        errors.append("allowed_activity_statuses must be LIMITED, EXCLUDED and NOT_ADJUDICATED only")

    source_rows = decision.get("sources")
    if not isinstance(source_rows, list) or not source_rows:
        errors.append("sources must be a non-empty array")
        source_rows = []

    by_id: dict[str, dict[str, Any]] = {}
    for index, source in enumerate(source_rows):
        prefix = f"sources[{index}]"
        if not isinstance(source, dict):
            errors.append(f"{prefix} must be an object")
            continue
        missing_source = SOURCE_KEYS - set(source)
        extra_source = set(source) - SOURCE_KEYS - OPTIONAL_SOURCE_KEYS
        if missing_source:
            errors.append(f"{prefix} missing keys: " + ", ".join(sorted(missing_source)))
        if extra_source:
            errors.append(f"{prefix} unexpected keys: " + ", ".join(sorted(extra_source)))

        source_id = source.get("id")
        if not isinstance(source_id, str) or not source_id:
            errors.append(f"{prefix}.id must be a non-empty string")
        elif source_id in by_id:
            errors.append(f"duplicate source id: {source_id}")
        else:
            by_id[source_id] = source

        for key in ("name", "source_class", "role", "rights_status", "provenance_status"):
            if not isinstance(source.get(key), str) or not source.get(key):
                errors.append(f"{prefix}.{key} must be a non-empty string")
        if source.get("normative_admission") is not False:
            errors.append(f"{prefix}.normative_admission must be false")

        decisions = source.get("activity_decisions")
        if not isinstance(decisions, dict) or set(decisions) != ACTIVITIES:
            errors.append(f"{prefix}.activity_decisions must contain exactly the nine required activities")
        else:
            for activity, status in decisions.items():
                if status not in ALLOWED_ACTIVITY_STATUSES:
                    errors.append(f"{prefix}.activity_decisions.{activity} has forbidden status {status!r}")
                if status == "ELIGIBLE":
                    errors.append(f"{prefix}.activity_decisions.{activity} cannot be ELIGIBLE in current-release boundary")

        evidence = source.get("evidence")
        if not isinstance(evidence, list) or not all(
            isinstance(url, str) and url.startswith("https://") for url in evidence
        ):
            errors.append(f"{prefix}.evidence must be an array of HTTPS references")
        for field in ("reason_codes", "notes"):
            value = source.get(field)
            if not isinstance(value, list) or not all(isinstance(item, str) and item for item in value):
                errors.append(f"{prefix}.{field} must be an array of non-empty strings")

        if isinstance(decisions, dict):
            is_vendor_block = source_id in {
                "intel-sdm-revision-093",
                "amd-apm-rev-boundary",
                "amd-ppr-derived-third-party-fields",
            }
            if is_vendor_block:
                for activity in VENDOR_BLOCKED_ACTIVITIES:
                    if decisions.get(activity) != "EXCLUDED":
                        errors.append(
                            f"{prefix}.{activity} must remain EXCLUDED under vendor-source hard stop"
                        )
            if source_id == "amd-ppr-derived-third-party-fields" and any(
                value != "EXCLUDED" for value in decisions.values()
            ):
                errors.append("AMD PPR-derived field group must be EXCLUDED for every activity")

    boundary = decision.get("current_release_boundary")
    if not isinstance(boundary, dict):
        errors.append("current_release_boundary must be an object")
    else:
        missing_boundary = BOUNDARY_KEYS - set(boundary)
        extra_boundary = set(boundary) - BOUNDARY_KEYS
        if missing_boundary:
            errors.append("current_release_boundary missing keys: " + ", ".join(sorted(missing_boundary)))
        if extra_boundary:
            errors.append("current_release_boundary unexpected keys: " + ", ".join(sorted(extra_boundary)))
        required_values = {
            "normative_corpus_allowlist": [],
            "normative_supported_instruction_forms": 0,
            "normative_vector_count": 0,
            "corpus_status": "NOT_FROZEN",
            "corpus_freeze_eligible": False,
            "decoder_implementation_authorized": False,
            "vendor_source_acquisition_enabled": False,
            "candidate_payload_acquisition_authorized": False,
            "normative_expected_result_publication_authorized": False,
            "support_claim": "NO_NORMATIVE_AMD64_INSTRUCTION_SEMANTICS_CLAIM",
        }
        for key, expected in required_values.items():
            if boundary.get(key) != expected:
                errors.append(f"current_release_boundary.{key} must equal {expected!r}")
        if not isinstance(boundary.get("reason"), str) or not boundary.get("reason"):
            errors.append("current_release_boundary.reason must explain the admission boundary")

    governance = decision.get("governance")
    if not isinstance(governance, dict):
        errors.append("governance must be an object")
    else:
        missing_governance = GOVERNANCE_KEYS - set(governance)
        extra_governance = set(governance) - GOVERNANCE_KEYS
        if missing_governance:
            errors.append("governance missing keys: " + ", ".join(sorted(missing_governance)))
        if extra_governance:
            errors.append("governance unexpected keys: " + ", ".join(sorted(extra_governance)))
        if governance.get("legal_opinion") is not False:
            errors.append("governance.legal_opinion must be false")
        if governance.get("independent_substantive_review_status") != "NOT_RECORDED":
            errors.append("independent substantive review must remain NOT_RECORDED until authenticated evidence exists")
        if governance.get("independent_review_required_before_any_positive_admission") is not True:
            errors.append("positive source admission must require independent review")
        if governance.get("no_personal_attestation_required") is not True:
            errors.append("personal attestation must not become an engineering gate")
        for key in ("decision_kind", "admission_rule", "permitted_next_work", "blocked_next_work"):
            if not isinstance(governance.get(key), str) or not governance.get(key):
                errors.append(f"governance.{key} must be a non-empty string")

    hard_stops = decision.get("hard_stops")
    if not isinstance(hard_stops, list) or not hard_stops or not all(
        isinstance(item, str) and item for item in hard_stops
    ):
        errors.append("hard_stops must be a non-empty array of explicit restrictions")

    # The only accepted release outcome is a closed-by-exclusion boundary.
    if isinstance(source_rows, list) and any(
        isinstance(source, dict) and source.get("normative_admission") is True
        for source in source_rows
    ):
        errors.append("no source may be admitted as normative in this decision")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--decision", required=True, help="Current-release source-boundary JSON")
    args = parser.parse_args()
    try:
        decision = json.loads(Path(args.decision).read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        print(f"DECISION LOAD FAIL: {exc}", file=sys.stderr)
        return 2

    errors = validate_decision(decision)
    if errors:
        for error in errors:
            print("FAIL: " + error, file=sys.stderr)
        return 1

    print("E.3.6.5 CURRENT-RELEASE SOURCE BOUNDARY: PASS")
    print(f"SOURCES REVIEWED: {len(decision['sources'])}")
    print("NORMATIVE SOURCE ALLOWLIST: 0")
    print("NORMATIVE VECTORS: 0")
    print("CORPUS: NOT_FROZEN")
    print("LEGAL CONCLUSION: NONE")
    print("INDEPENDENT SUBSTANTIVE REVIEW: NOT_RECORDED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
