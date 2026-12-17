"""Fail-closed validator for the E.3.6.5.1 source-eligibility dossier.

This program validates audit structure and admission prerequisites. It is not a
license parser, legal opinion, or independent rights determination. It performs
no network access and never downloads or ingests source material.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

SCHEMA_ID = "SHARNOU-E3.6.5.1-SOURCE-ELIGIBILITY-AUDIT"
STATUSES = {"ELIGIBLE", "LIMITED", "EXCLUDED", "NOT_ADJUDICATED"}
SOURCE_CLASSES = {
    "normative_specification",
    "curated_instruction_reference",
    "hardware_observation_dataset",
    "reference_implementation",
    "vendor_specification_identity_only",
}
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
REQUIRED_ACTIVITIES = {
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
REQUIRED_SOURCE_KEYS = {
    "id", "name", "source_class", "source_url", "upstream_revision",
    "revision_kind", "identity", "claimed_license", "provenance",
    "quality", "activity_decisions", "status", "current_decision",
}
REQUIRED_IDENTITY_KEYS = {
    "raw_content_sha256", "raw_content_sha256_status"
}
REQUIRED_GOVERNANCE_KEYS = {
    "review_status", "reviewer_identity", "review_digest_sha256",
    "no_personal_attestation_required", "vendor_source_acquisition_enabled",
    "normative_corpus_frozen", "normative_vector_count",
    "decoder_implementation_authorized", "decoder_a_implemented",
    "decoder_b_implemented", "dprb_actual_exports_run", "hard_rule",
}


def _is_sha256(value: Any) -> bool:
    return isinstance(value, str) and SHA256_RE.fullmatch(value) is not None


def _normative_admission_errors(source: dict[str, Any]) -> list[str]:
    errors: list[str] = []
    ident = source.get("identity", {})
    provenance = source.get("provenance", {})
    license_info = source.get("claimed_license", {})
    decisions = source.get("activity_decisions", {})
    review = source.get("independent_review", {})

    if source.get("source_class") != "normative_specification":
        errors.append("source class is not normative_specification")
    if source.get("status") != "ELIGIBLE":
        errors.append("source status is not ELIGIBLE")
    if not source.get("upstream_revision") or "unpinned" in str(source.get("upstream_revision")).lower():
        errors.append("exact upstream revision is not pinned")
    for field in ("raw_content_sha256", "license_file_sha256", "notice_file_sha256"):
        if not _is_sha256(ident.get(field)):
            errors.append(f"identity.{field} is not a verified SHA-256")
    if ident.get("raw_content_sha256_status") != "VERIFIED":
        errors.append("raw content digest is not VERIFIED")
    if ident.get("license_hash_status") != "VERIFIED":
        errors.append("license file digest is not VERIFIED")
    if ident.get("notice_hash_status") != "VERIFIED":
        errors.append("notice file digest is not VERIFIED")
    if provenance.get("status") != "VERIFIED":
        errors.append("source provenance is not VERIFIED")
    if license_info.get("exact_activity_scope_cleared") is not True:
        errors.append("exact activity scope is not independently cleared")
    required_for_corpus = {
        "local_retention", "parsing_text_mining", "independent_derivation",
        "ci_processing", "expected_result_publication", "redistribution",
        "commercial_use",
    }
    for activity in required_for_corpus:
        if decisions.get(activity) != "ELIGIBLE":
            errors.append(f"activity {activity} is not ELIGIBLE")
    if review.get("status") != "ACCEPTED":
        errors.append("independent review is not ACCEPTED")
    if not review.get("reviewer_identity"):
        errors.append("independent reviewer identity is missing")
    if not _is_sha256(review.get("review_digest_sha256")):
        errors.append("independent review digest is not a SHA-256")
    return errors


def validate_audit(audit: Any) -> list[str]:
    errors: list[str] = []
    if not isinstance(audit, dict):
        return ["top-level audit must be an object"]

    required_top = {
        "schema_id", "schema_version", "audit_date", "repository", "branch",
        "based_on_commit", "disposition", "normative_corpus_allowlist",
        "required_activities", "sources", "governance",
    }
    missing = required_top - set(audit)
    extra = set(audit) - required_top
    if missing:
        errors.append("missing top-level keys: " + ", ".join(sorted(missing)))
    if extra:
        errors.append("unexpected top-level keys: " + ", ".join(sorted(extra)))
    if audit.get("schema_id") != SCHEMA_ID:
        errors.append("unexpected schema_id")
    if audit.get("schema_version") != 1:
        errors.append("unsupported schema_version")

    activities = audit.get("required_activities")
    if not isinstance(activities, list) or set(activities) != REQUIRED_ACTIVITIES:
        errors.append("required_activities must equal the closed required activity set")

    sources = audit.get("sources")
    if not isinstance(sources, list):
        errors.append("sources must be an array")
        sources = []
    by_id: dict[str, dict[str, Any]] = {}
    for index, source in enumerate(sources):
        prefix = f"sources[{index}]"
        if not isinstance(source, dict):
            errors.append(f"{prefix} must be an object")
            continue
        missing_source = REQUIRED_SOURCE_KEYS - set(source)
        if missing_source:
            errors.append(f"{prefix} missing keys: " + ", ".join(sorted(missing_source)))
        if set(source) - (REQUIRED_SOURCE_KEYS | {"independent_review"}):
            errors.append(f"{prefix} has unexpected keys")
        source_id = source.get("id")
        if not isinstance(source_id, str) or not source_id:
            errors.append(f"{prefix}.id must be a non-empty string")
        elif source_id in by_id:
            errors.append(f"duplicate source id: {source_id}")
        else:
            by_id[source_id] = source
        if source.get("status") not in STATUSES:
            errors.append(f"{prefix}.status is invalid")
        if source.get("source_class") not in SOURCE_CLASSES:
            errors.append(f"{prefix}.source_class is invalid")
        decisions = source.get("activity_decisions")
        if not isinstance(decisions, dict) or set(decisions) != REQUIRED_ACTIVITIES:
            errors.append(f"{prefix}.activity_decisions must contain the closed activity set")
        else:
            for activity, decision in decisions.items():
                if decision not in STATUSES:
                    errors.append(f"{prefix}.activity_decisions.{activity} is invalid")
        if not isinstance(source.get("identity"), dict):
            errors.append(f"{prefix}.identity must be an object")
        if not isinstance(source.get("claimed_license"), dict):
            errors.append(f"{prefix}.claimed_license must be an object")
        if not isinstance(source.get("provenance"), dict):
            errors.append(f"{prefix}.provenance must be an object")
        if not isinstance(source.get("quality"), dict):
            errors.append(f"{prefix}.quality must be an object")

    allowlist = audit.get("normative_corpus_allowlist")
    if not isinstance(allowlist, list):
        errors.append("normative_corpus_allowlist must be an array")
        allowlist = []
    if len(allowlist) != len(set(allowlist)) if all(isinstance(x, str) for x in allowlist) else True:
        errors.append("normative_corpus_allowlist contains invalid or duplicate ids")
    allowlist_ids = set(x for x in allowlist if isinstance(x, str))
    for source_id in allowlist:
        source = by_id.get(source_id) if isinstance(source_id, str) else None
        if source is None:
            errors.append(f"allowlist references unknown source: {source_id}")
            continue
        for item in _normative_admission_errors(source):
            errors.append(f"source {source_id} cannot enter normative corpus: {item}")

    for source_id, source in by_id.items():
        if source.get("status") == "ELIGIBLE" and source_id not in allowlist_ids:
            errors.append(f"source {source_id} is marked ELIGIBLE but is absent from normative_corpus_allowlist")
        if source.get("status") == "ELIGIBLE" and source.get("source_class") != "normative_specification":
            errors.append(f"non-normative source {source_id} cannot be marked generally ELIGIBLE")

    governance = audit.get("governance")
    if not isinstance(governance, dict):
        errors.append("governance must be an object")
    else:
        missing_governance = REQUIRED_GOVERNANCE_KEYS - set(governance)
        if missing_governance:
            errors.append("governance missing keys: " + ", ".join(sorted(missing_governance)))
        if governance.get("vendor_source_acquisition_enabled") is not False:
            errors.append("vendor source acquisition must remain disabled")
        if governance.get("no_personal_attestation_required") is not True:
            errors.append("technical gate must not introduce a personal-attestation prerequisite")
        if governance.get("normative_corpus_frozen") is not False and not allowlist:
            errors.append("empty normative allowlist cannot be marked frozen")
        if governance.get("normative_vector_count") != 0 and not allowlist:
            errors.append("zero-source allowlist must retain zero normative vectors")
        if governance.get("decoder_implementation_authorized") is not False and not allowlist:
            errors.append("decoder implementation cannot be authorized before corpus source admission")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--audit", required=True, help="Path to the source-eligibility JSON audit")
    args = parser.parse_args()
    path = Path(args.audit)
    try:
        audit = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        print(f"AUDIT LOAD FAIL: {exc}", file=sys.stderr)
        return 2
    errors = validate_audit(audit)
    if errors:
        for error in errors:
            print("FAIL: " + error, file=sys.stderr)
        return 1
    print("AUDIT STRUCTURE PASS")
    print(f"SOURCES: {len(audit['sources'])}")
    print(f"NORMATIVE ALLOWLIST: {len(audit['normative_corpus_allowlist'])}")
    print(f"DISPOSITION: {audit['disposition']}")
    print("RIGHTS, provenance, and semantic correctness remain subject to independent substantive review.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
