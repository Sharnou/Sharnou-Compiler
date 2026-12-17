"""Evidence-bound independent derivation and corpus-release gates for E.3.6.3-C.

The verifier does not create normative expected results. It validates independently
prepared evidence packages and refuses corpus release while any source/rights,
revision, errata, applicability, review, or scope gate remains open.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
from typing import Any

from Tools.R2_6.contract import canonicalize_jcs, parse_strict_json, ContractValidationError
from Tools.E3_6_3_B.vector_contract import (
    VectorContractError,
    compute_vector_digest,
    load_contract_schemas,
    validate_vector_object,
)

PACKAGE_SCHEMA_ID = "SHARNOU.E3.6.3.INDEPENDENT_DERIVATION_PACKAGE"
PACKAGE_SCHEMA_VERSION = "1.0.0"
PACKAGE_DOMAIN = b"SHARNOU:E3.6.3:C:PACKAGE:V1\x00"
SOURCE_DOMAIN = b"SHARNOU:E3.6.3:C:SOURCE-MANIFEST:V1\x00"
DERIVATION_DOMAIN = b"SHARNOU:E3.6.3:C:DERIVATION:V1\x00"
REVIEW_DOMAIN = b"SHARNOU:E3.6.3:C:INDEPENDENT-REVIEW:V1\x00"

PACKAGE_KEYS = {
    "schema_id", "schema_version", "package_id", "disposition",
    "vector_envelope", "source_manifest", "derivations", "review",
    "package_sha256",
}
SOURCE_MANIFEST_KEYS = {"manifest_id", "sources", "manifest_sha256"}
SOURCE_KEYS = {
    "source_id", "authority", "document_id", "revision",
    "source_identity_status", "byte_length", "sha256", "anchors",
    "independent_retrieval_status", "source_use_permission",
    "source_use_decision_id", "revision_status", "revision_evidence_id",
    "errata_status", "errata_evidence_id", "processor_applicability",
    "processor_applicability_evidence_id", "conflict_status",
}
DERIVATION_KEYS = {
    "derivation_id", "deriver_id", "method_id", "input_sha256",
    "expected_record_sha256", "source_anchor_refs", "derivation_sha256",
}
REVIEW_KEYS = {
    "status", "reviewer_id", "evidence_id", "reviewed_vector_sha256",
    "reviewed_derivation_sha256s", "review_sha256",
}
ANCHOR_REF_KEYS = {"source_id", "page_number", "section", "anchor_kind", "anchor_id"}
ELIGIBLE_SOURCE_STATES = {
    "source_identity_status": {"BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED"},
    "independent_retrieval_status": {"MATCHED_TWO_TRANSPORTS"},
    "source_use_permission": {"CLEARED_FOR_PROJECT_USE"},
    "revision_status": {"VERIFIED_CURRENT"},
    "errata_status": {"ADJUDICATED", "NOT_APPLICABLE"},
    "processor_applicability": {"CONFIRMED", "NOT_APPLICABLE"},
    "conflict_status": {"NONE", "RESOLVED"},
}


class DerivationPackageError(ValueError):
    """Stable derivation-package rejection."""

    def __init__(self, code: str, message: str, path: str = "$") -> None:
        super().__init__(f"{code} at {path}: {message}")
        self.code = code
        self.message = message
        self.path = path


class CorpusReleaseError(ValueError):
    """Stable corpus-release rejection."""

    def __init__(self, code: str, message: str, path: str = "$") -> None:
        super().__init__(f"{code} at {path}: {message}")
        self.code = code
        self.message = message
        self.path = path


def _fail(code: str, message: str, path: str = "$") -> None:
    raise DerivationPackageError(code, message, path)


def _sha256(domain: bytes, value: Any) -> str:
    return hashlib.sha256(domain + canonicalize_jcs(value)).hexdigest()


def _keys(value: Any, expected: set[str], code: str, path: str) -> None:
    if not isinstance(value, dict):
        _fail(code, "value must be an object", path)
    actual = set(value)
    if actual != expected:
        missing = sorted(expected - actual)
        unknown = sorted(actual - expected)
        _fail(code, f"closed-object mismatch; missing={missing}, unknown={unknown}", path)


def _nonempty(value: Any, path: str) -> None:
    if not isinstance(value, str) or not value.strip():
        _fail("C.REQUIRED_TEXT", "value must be a non-empty string", path)


def _sha_text(value: Any, path: str) -> None:
    if not isinstance(value, str) or len(value) != 64:
        _fail("C.SHA256_FORMAT", "SHA-256 must contain exactly 64 lowercase hexadecimal characters", path)
    if any(ch not in "0123456789abcdef" for ch in value):
        _fail("C.SHA256_FORMAT", "SHA-256 must contain exactly 64 lowercase hexadecimal characters", path)


def _source_projection(source: dict[str, Any]) -> dict[str, Any]:
    return {
        "source_id": source["source_id"],
        "authority": source["authority"],
        "document_id": source["document_id"],
        "revision": source["revision"],
        "source_identity_status": source["source_identity_status"],
        "byte_length": source["byte_length"],
        "sha256": source["sha256"],
        "anchors": source["anchors"],
    }


def _validate_source_manifest(manifest: Any, vector: dict[str, Any], disposition: str) -> tuple[str, list[dict[str, Any]], list[str]]:
    _keys(manifest, SOURCE_MANIFEST_KEYS, "C.SOURCE_MANIFEST_SHAPE", "$.source_manifest")
    _nonempty(manifest["manifest_id"], "$.source_manifest.manifest_id")
    sources = manifest["sources"]
    if not isinstance(sources, list) or len(sources) > 16:
        _fail("C.SOURCE_MANIFEST_COUNT", "source manifest must be an array of at most 16 sources", "$.source_manifest.sources")
    expected_hash = _sha256(SOURCE_DOMAIN, {"manifest_id": manifest["manifest_id"], "sources": sources})
    _sha_text(manifest["manifest_sha256"], "$.source_manifest.manifest_sha256")
    if manifest["manifest_sha256"] != expected_hash:
        _fail("C.SOURCE_MANIFEST_DIGEST", "source manifest digest does not match its canonical contents", "$.source_manifest.manifest_sha256")

    source_ids: list[str] = []
    blockers: list[str] = []
    for index, source in enumerate(sources):
        path = f"$.source_manifest.sources[{index}]"
        _keys(source, SOURCE_KEYS, "C.SOURCE_SHAPE", path)
        for field in ("source_id", "authority", "document_id", "revision"):
            _nonempty(source[field], f"{path}.{field}")
        if source["authority"] not in {"INTEL", "AMD", "MICROSOFT", "SHARNOU", "OTHER_ARCHITECTURAL"}:
            _fail("C.SOURCE_AUTHORITY", "unknown source authority", f"{path}.authority")
        if not isinstance(source["byte_length"], int) or isinstance(source["byte_length"], bool) or source["byte_length"] <= 0:
            _fail("C.SOURCE_BYTE_LENGTH", "byte_length must be a positive integer", f"{path}.byte_length")
        _sha_text(source["sha256"], f"{path}.sha256")
        if not isinstance(source["anchors"], list) or not source["anchors"]:
            _fail("C.SOURCE_ANCHORS", "each normative source requires at least one exact anchor", f"{path}.anchors")
        for anchor_index, anchor in enumerate(source["anchors"]):
            _keys(anchor, {"page_number", "section", "anchor_kind", "anchor_id"}, "C.SOURCE_ANCHOR_SHAPE", f"{path}.anchors[{anchor_index}]")
            if not isinstance(anchor["page_number"], int) or isinstance(anchor["page_number"], bool) or anchor["page_number"] < 1:
                _fail("C.SOURCE_ANCHOR_PAGE", "page_number must be a positive printed/PDF page number", f"{path}.anchors[{anchor_index}].page_number")
            for field in ("section", "anchor_kind", "anchor_id"):
                _nonempty(anchor[field], f"{path}.anchors[{anchor_index}].{field}")
        source_ids.append(source["source_id"])
        for field, allowed in ELIGIBLE_SOURCE_STATES.items():
            if not isinstance(source[field], str):
                _fail("C.SOURCE_GATE_STATE", "source gate states must be strings", f"{path}.{field}")
            if source[field] not in allowed:
                blockers.append(f"{source['document_id']}:{field}={source[field]}")
        for field in ("source_use_decision_id", "revision_evidence_id", "errata_evidence_id", "processor_applicability_evidence_id"):
            if not isinstance(source[field], str):
                _fail("C.SOURCE_EVIDENCE_ID", "evidence identity fields must be strings", f"{path}.{field}")
        if source["source_use_permission"] == "CLEARED_FOR_PROJECT_USE" and not source["source_use_decision_id"]:
            blockers.append(f"{source['document_id']}:missing_source_use_decision_id")
        if source["revision_status"] == "VERIFIED_CURRENT" and not source["revision_evidence_id"]:
            blockers.append(f"{source['document_id']}:missing_revision_evidence_id")
        if source["errata_status"] == "ADJUDICATED" and not source["errata_evidence_id"]:
            blockers.append(f"{source['document_id']}:missing_errata_evidence_id")
        if source["processor_applicability"] == "CONFIRMED" and not source["processor_applicability_evidence_id"]:
            blockers.append(f"{source['document_id']}:missing_processor_applicability_evidence_id")

    if len(source_ids) != len(set(source_ids)):
        _fail("C.SOURCE_ID_DUPLICATE", "source_id values must be unique", "$.source_manifest.sources")
    vector_sources = vector["provenance"]["sources"]
    if len(vector_sources) != len(sources):
        _fail("C.SOURCE_VECTOR_COUNT", "vector source references do not match the exact source-manifest rows", "$.vector_envelope.vector.provenance.sources")
    projected = [_source_projection(source) for source in sources]
    if projected != vector_sources:
        _fail("C.SOURCE_VECTOR_BINDING", "vector source references differ from the source-manifest projection", "$.vector_envelope.vector.provenance.sources")
    if vector["provenance"]["source_manifest_sha256"] != manifest["manifest_sha256"]:
        _fail("C.SOURCE_VECTOR_MANIFEST_HASH", "vector does not bind the exact source-manifest digest", "$.vector_envelope.vector.provenance.source_manifest_sha256")
    if disposition == "SYNTHETIC_TEST_ONLY" and sources:
        _fail("C.SYNTHETIC_SOURCES", "synthetic test packages cannot claim normative sources", "$.source_manifest.sources")
    if disposition != "SYNTHETIC_TEST_ONLY" and not sources:
        blockers.append("no_normative_sources")
    return manifest["manifest_sha256"], sources, blockers


def _validate_derivations(
    derivations: Any,
    record_sha256: str,
    input_sha256: str,
    sources: list[dict[str, Any]],
    disposition: str,
) -> list[str]:
    if not isinstance(derivations, list) or len(derivations) != 2:
        _fail("C.DERIVATION_COUNT", "exactly two independent derivation records are required", "$.derivations")
    ids: list[str] = []
    derivers: list[str] = []
    methods: list[str] = []
    blockers: list[str] = []
    available_anchors = set()
    for source in sources:
        for anchor in source["anchors"]:
            available_anchors.add((source["source_id"], anchor["page_number"], anchor["section"], anchor["anchor_kind"], anchor["anchor_id"]))

    for index, item in enumerate(derivations):
        path = f"$.derivations[{index}]"
        _keys(item, DERIVATION_KEYS, "C.DERIVATION_SHAPE", path)
        for field in ("derivation_id", "deriver_id", "method_id"):
            _nonempty(item[field], f"{path}.{field}")
        _sha_text(item["input_sha256"], f"{path}.input_sha256")
        _sha_text(item["expected_record_sha256"], f"{path}.expected_record_sha256")
        _sha_text(item["derivation_sha256"], f"{path}.derivation_sha256")
        body = {key: value for key, value in item.items() if key != "derivation_sha256"}
        if item["derivation_sha256"] != _sha256(DERIVATION_DOMAIN, body):
            _fail("C.DERIVATION_DIGEST", "derivation evidence digest is invalid", f"{path}.derivation_sha256")
        if item["input_sha256"] != input_sha256:
            _fail("C.DERIVATION_INPUT_BINDING", "derivation input digest differs from vector input", f"{path}.input_sha256")
        if item["expected_record_sha256"] != record_sha256:
            _fail("C.DERIVATION_RESULT_DISAGREEMENT", "independent derivations do not agree with the embedded normalized expected record", f"{path}.expected_record_sha256")
        anchors = item["source_anchor_refs"]
        if not isinstance(anchors, list):
            _fail("C.DERIVATION_ANCHORS", "source_anchor_refs must be an array", f"{path}.source_anchor_refs")
        for anchor_index, anchor in enumerate(anchors):
            anchor_path = f"{path}.source_anchor_refs[{anchor_index}]"
            _keys(anchor, ANCHOR_REF_KEYS, "C.DERIVATION_ANCHOR_SHAPE", anchor_path)
            key = (anchor["source_id"], anchor["page_number"], anchor["section"], anchor["anchor_kind"], anchor["anchor_id"])
            if key not in available_anchors:
                _fail("C.DERIVATION_ANCHOR_UNBOUND", "derivation cites an anchor absent from the bound source manifest", anchor_path)
        if disposition != "SYNTHETIC_TEST_ONLY" and not anchors:
            blockers.append(f"{item['derivation_id']}:no_source_anchors")
        ids.append(item["derivation_id"])
        derivers.append(item["deriver_id"])
        methods.append(item["method_id"])

    if len(ids) != len(set(ids)) or len(derivers) != len(set(derivers)) or len(methods) != len(set(methods)):
        _fail("C.DERIVATION_INDEPENDENCE", "the two derivations must have distinct IDs, deriver identities and method IDs", "$.derivations")
    return blockers


def validate_derivation_package(
    raw: bytes,
    repo_root: Path,
) -> dict[str, Any]:
    """Validate one canonical C package. A valid synthetic package is never corpus eligible."""
    try:
        package = parse_strict_json(raw)
    except ContractValidationError as exc:
        _fail("C.JSON", str(exc))
    if not isinstance(package, dict) or canonicalize_jcs(package) != raw:
        _fail("C.NONCANONICAL_JSON", "package must be canonical SHARNOU-JCS-1 UTF-8")
    _keys(package, PACKAGE_KEYS, "C.PACKAGE_SHAPE", "$")
    if package["schema_id"] != PACKAGE_SCHEMA_ID or package["schema_version"] != PACKAGE_SCHEMA_VERSION:
        _fail("C.SCHEMA_ID", "unsupported derivation package schema or version")
    _nonempty(package["package_id"], "$.package_id")
    disposition = package["disposition"]
    if not isinstance(disposition, str) or disposition not in {"SYNTHETIC_TEST_ONLY", "CORPUS_CANDIDATE"}:
        _fail("C.DISPOSITION", "only SYNTHETIC_TEST_ONLY or CORPUS_CANDIDATE packages are accepted", "$.disposition")

    vector_envelope = package["vector_envelope"]
    vector_schema, record_schema = load_contract_schemas(repo_root)
    try:
        vector_report = validate_vector_object(vector_envelope, vector_schema, record_schema)
    except VectorContractError as exc:
        _fail("C.VECTOR_CONTRACT", str(exc), "$.vector_envelope")
    vector = vector_envelope["vector"]
    if vector["eligibility"]["corpus_disposition"] != disposition:
        _fail("C.DISPOSITION_CROSSWALK", "package disposition and vector eligibility disposition differ", "$.disposition")
    source_manifest_hash, sources, source_blockers = _validate_source_manifest(
        package["source_manifest"], vector, disposition
    )
    expected_record_sha = vector_report["expected_record_sha256"]
    input_sha = vector["input"]["bytes_sha256"]
    derivation_blockers = _validate_derivations(
        package["derivations"], expected_record_sha, input_sha, sources, disposition
    )

    review = package["review"]
    _keys(review, REVIEW_KEYS, "C.REVIEW_SHAPE", "$.review")
    if disposition == "SYNTHETIC_TEST_ONLY":
        if review["status"] != "NOT_APPLICABLE" or review["reviewer_id"] or review["evidence_id"]:
            _fail("C.SYNTHETIC_REVIEW", "synthetic package cannot claim normative review", "$.review")
        if review["reviewed_vector_sha256"] != vector_envelope["vector_sha256"]:
            _fail("C.REVIEW_VECTOR_BINDING", "review envelope must still bind the synthetic vector digest", "$.review.reviewed_vector_sha256")
        if review["reviewed_derivation_sha256s"] != [x["derivation_sha256"] for x in package["derivations"]]:
            _fail("C.REVIEW_DERIVATION_BINDING", "review digest list must bind both derivation records", "$.review.reviewed_derivation_sha256s")
    else:
        for field in ("reviewer_id", "evidence_id"):
            _nonempty(review[field], f"$.review.{field}")
        if review["status"] != "ACCEPTED":
            _fail("C.INDEPENDENT_REVIEW_PENDING", "corpus candidate requires accepted independent review", "$.review.status")
        if review["reviewer_id"] in {x["deriver_id"] for x in package["derivations"]}:
            _fail("C.REVIEW_NOT_INDEPENDENT", "reviewer must be distinct from both derivation authors", "$.review.reviewer_id")
        if review["reviewed_vector_sha256"] != vector_envelope["vector_sha256"]:
            _fail("C.REVIEW_VECTOR_BINDING", "review must bind the exact vector digest", "$.review.reviewed_vector_sha256")
        if review["reviewed_derivation_sha256s"] != [x["derivation_sha256"] for x in package["derivations"]]:
            _fail("C.REVIEW_DERIVATION_BINDING", "review must bind both exact derivation digests", "$.review.reviewed_derivation_sha256s")

    _sha_text(review["review_sha256"], "$.review.review_sha256")
    review_body = {key: value for key, value in review.items() if key != "review_sha256"}
    if review["review_sha256"] != _sha256(REVIEW_DOMAIN, review_body):
        _fail("C.REVIEW_DIGEST", "review evidence digest is invalid", "$.review.review_sha256")

    package_body = {key: value for key, value in package.items() if key != "package_sha256"}
    _sha_text(package["package_sha256"], "$.package_sha256")
    if package["package_sha256"] != _sha256(PACKAGE_DOMAIN, package_body):
        _fail("C.PACKAGE_DIGEST", "package digest is invalid", "$.package_sha256")

    blockers = source_blockers + derivation_blockers
    if disposition == "CORPUS_CANDIDATE" and blockers:
        _fail("C.CORPUS_GATES_BLOCKED", "candidate source/derivation blockers: " + "; ".join(blockers), "$")
    return {
        "valid": True,
        "package_id": package["package_id"],
        "disposition": disposition,
        "vector_id": vector_report["vector_id"],
        "vector_sha256": vector_report["vector_sha256"],
        "source_manifest_sha256": source_manifest_hash,
        "derivation_count": 2,
        "normative_source_count": len(sources),
        "corpus_eligible": disposition == "CORPUS_CANDIDATE" and not blockers,
        "blockers": blockers,
    }


def validate_corpus_release_candidate(
    manifest: dict[str, Any],
    packages: list[dict[str, Any]],
) -> dict[str, Any]:
    """Fail-closed final freeze gate. Does not mutate or freeze a manifest."""
    if not isinstance(manifest, dict):
        raise CorpusReleaseError("C.MANIFEST_SHAPE", "corpus manifest must be an object")
    if not isinstance(packages, list):
        raise CorpusReleaseError("C.PACKAGE_SET_SHAPE", "qualified package set must be an array")
    required = {
        "schema_id", "schema_version", "status", "vector_schema_id",
        "vector_schema_version", "corpus_version", "vector_count",
        "vector_ids", "corpus_sha256", "source_scope_status",
        "source_use_status", "freeze_eligible", "decoder_implementation_authorized",
    }
    if set(manifest) != required:
        raise CorpusReleaseError("C.MANIFEST_SHAPE", "corpus manifest has missing or unknown properties")
    blockers = []
    if manifest["status"] != "READY_FOR_REVIEW":
        blockers.append("corpus_status_not_READY_FOR_REVIEW")
    if manifest["source_scope_status"] != "COMPLETE":
        blockers.append("source_scope_not_COMPLETE")
    if manifest["source_use_status"] != "CLEARED":
        blockers.append("source_use_not_CLEARED")
    if manifest["freeze_eligible"] is not True:
        blockers.append("freeze_eligible_not_true")
    if manifest["decoder_implementation_authorized"] is not False:
        blockers.append("decoder_authorization_must_remain_separate")
    if not packages:
        blockers.append("no_qualified_vector_packages")
    if any(not isinstance(p, dict) for p in packages):
        raise CorpusReleaseError("C.PACKAGE_SET_SHAPE", "each validated package report must be an object")
    package_ids = [p.get("package_id") for p in packages]
    vector_ids = [p.get("vector_id") for p in packages]
    if any(not isinstance(x, str) or not x for x in package_ids + vector_ids):
        raise CorpusReleaseError("C.PACKAGE_IDENTITY", "package and vector identities must be non-empty strings")
    if len(package_ids) != len(set(package_ids)) or len(vector_ids) != len(set(vector_ids)):
        blockers.append("duplicate_package_or_vector_identity")
    if any(not p.get("valid") or p.get("disposition") != "CORPUS_CANDIDATE" or not p.get("corpus_eligible") for p in packages):
        blockers.append("one_or_more_packages_not_corpus_eligible")
    if blockers:
        raise CorpusReleaseError("C.CORPUS_RELEASE_BLOCKED", "; ".join(blockers))
    if manifest["vector_count"] != len(packages) or manifest["vector_ids"] != vector_ids:
        raise CorpusReleaseError("C.CORPUS_MANIFEST_MISMATCH", "manifest count/IDs do not match the exact qualified package set")
    return {
        "ready_for_freeze_review": True,
        "vector_count": len(packages),
        "vector_ids": vector_ids,
        "mutation_performed": False,
        "decoder_implementation_authorized": False,
    }
