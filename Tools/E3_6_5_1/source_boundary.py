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


def validate_existing_records(audit: Any, matrix: Any) -> list[str]:
    """Cross-check the new boundary against the previously committed B.1 records."""
    errors: list[str] = []
    if not isinstance(audit, dict):
        return ["existing source audit must be a JSON object"]
    if not isinstance(matrix, dict):
        return ["existing activity matrix must be a JSON object"]

    if audit.get("normative_corpus_allowlist") != []:
        errors.append("existing audit normative_corpus_allowlist must remain empty")
    governance = audit.get("governance", {})
    expected_audit_flags = {
        "vendor_source_acquisition_enabled": False,
        "normative_corpus_frozen": False,
        "normative_vector_count": 0,
        "decoder_implementation_authorized": False,
    }
    for key, expected in expected_audit_flags.items():
        if governance.get(key) != expected:
            errors.append(f"existing audit governance.{key} must remain {expected!r}")
    p22 = governance.get("p2_2_reconciliation", {})
    if p22 and p22.get("b2_payload_acquisition_authorized") is not False:
        errors.append("existing audit B.2 payload acquisition must remain unauthorized")

    audit_sources = audit.get("sources")
    if not isinstance(audit_sources, list):
        errors.append("existing audit sources must be an array")
        audit_sources = []
    required_audit_ids = {"intel-sdm-normative-input", "amd-apm-derived-input"}
    found_audit_ids: set[str] = set()
    for index, source in enumerate(audit_sources):
        if not isinstance(source, dict):
            errors.append(f"existing audit sources[{index}] must be an object")
            continue
        source_id = source.get("id")
        decisions = source.get("activity_decisions", {})
        if source_id in required_audit_ids:
            found_audit_ids.add(source_id)
            if source.get("status") != "EXCLUDED":
                errors.append(f"existing audit source {source_id} must remain EXCLUDED")
        if isinstance(decisions, dict):
            for activity, status in decisions.items():
                if status == "ELIGIBLE":
                    errors.append(f"existing audit source {source_id} activity {activity} cannot be ELIGIBLE")
    for missing_id in sorted(required_audit_ids - found_audit_ids):
        errors.append(f"existing audit is missing required vendor boundary {missing_id}")

    if matrix.get("normative_allowlist") not in (None, []):
        errors.append("existing matrix normative_allowlist must remain empty")
    matrix_governance = matrix.get("governance", {})
    for key, expected in {
        "vendor_source_acquisition_enabled": False,
        "b2_payload_acquisition_authorized": False,
        "normative_corpus_frozen": False,
        "decoder_implementation_authorized": False,
    }.items():
        if key in matrix_governance and matrix_governance.get(key) != expected:
            errors.append(f"existing matrix governance.{key} must remain {expected!r}")

    scopes = matrix.get("scope_records")
    if not isinstance(scopes, list):
        errors.append("existing activity matrix scope_records must be an array")
        scopes = []
    required_scope_ids = {"intel-sdm-revision-093-source", "amd-apm-derived-source"}
    permanent_amd_id = "x86-net-amd-ppr-cpu-fields"
    found_scope_ids: set[str] = set()
    found_permanent_amd = False
    for index, scope in enumerate(scopes):
        if not isinstance(scope, dict):
            errors.append(f"existing matrix scope_records[{index}] must be an object")
            continue
        scope_id = scope.get("scope_id")
        decisions = scope.get("activity_decisions", {})
        if scope_id in required_scope_ids:
            found_scope_ids.add(scope_id)
        if scope_id == permanent_amd_id:
            found_permanent_amd = True
            if scope.get("permanent_exclusion") is not True:
                errors.append("AMD PPR-derived child scope must retain permanent_exclusion=true")
        if isinstance(decisions, dict):
            for activity, status in decisions.items():
                if status == "ELIGIBLE":
                    errors.append(f"existing matrix scope {scope_id} activity {activity} cannot be ELIGIBLE")
    for missing_id in sorted(required_scope_ids - found_scope_ids):
        errors.append(f"existing matrix is missing required vendor scope {missing_id}")
    if not found_permanent_amd:
        errors.append("existing matrix is missing permanent AMD PPR-derived field exclusion")
    return errors

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--decision", required=True, help="Current-release source-boundary JSON")
    parser.add_argument("--audit", required=True, help="Previously committed source eligibility audit JSON")
    parser.add_argument("--matrix", required=True, help="Previously committed source/activity matrix JSON")
    args = parser.parse_args()
    try:
        decision = json.loads(Path(args.decision).read_text(encoding="utf-8"))
        audit = json.loads(Path(args.audit).read_text(encoding="utf-8"))
        matrix = json.loads(Path(args.matrix).read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        print(f"DECISION OR EXISTING RECORD LOAD FAIL: {exc}", file=sys.stderr)
        return 2

    errors = validate_decision(decision)
    errors.extend(validate_existing_records(audit, matrix))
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
    print("EXISTING AUDIT / ACTIVITY MATRIX RECONCILIATION: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
