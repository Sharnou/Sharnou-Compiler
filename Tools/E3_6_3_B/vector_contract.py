"""Closed E.3.6.3 AMD64 decoder-vector envelope and eligibility gate.

This module validates vector contracts and embedded R2.6 normalized records.
It does not decode instruction bytes, derive normative results, authorize source use,
or freeze the corpus.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
from typing import Any

from Tools.R2_6.contract import (
    ContractValidationError,
    canonicalize_jcs,
    compute_record_digest,
    load_schema,
    parse_strict_json,
    validate_instance,
)

VECTOR_DIGEST_DOMAIN = b"SHARNOU:E3.6.3:VECTOR:V1\x00"
VECTOR_SCHEMA_ID = "SHARNOU.E3.6.3.AMD64_DECODER_VECTOR"
VECTOR_SCHEMA_VERSION = "1.0.0"
VECTOR_DIGEST_PROFILE = "SHARNOU-JCS-1+VECTOR-V1"
VECTOR_KINDS = {"VALID", "INVALID", "TRUNCATED", "UNSUPPORTED", "INDETERMINATE", "BOUNDARY"}
EXPECTED_RECORD_SCHEMA_RELATIVE = Path("Schemas/E3.6.2/normalized-amd64-record.schema.json")
VECTOR_SCHEMA_RELATIVE = Path("Schemas/E3.6.3/amd64-decoder-vector.schema.json")


class VectorContractError(ValueError):
    """Stable closed-vector validation failure."""

    def __init__(self, code: str, message: str, path: str = "$") -> None:
        super().__init__(f"{code} at {path}: {message}")
        self.code = code
        self.message = message
        self.path = path


def _fail(code: str, message: str, path: str = "$") -> None:
    raise VectorContractError(code, message, path)


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def compute_vector_digest(vector: dict[str, Any]) -> str:
    if not isinstance(vector, dict):
        _fail("VECTOR.INVALID_SHAPE", "vector payload must be an object", "$.vector")
    return hashlib.sha256(VECTOR_DIGEST_DOMAIN + canonicalize_jcs(vector)).hexdigest()


def _require_equal(actual: Any, expected: Any, code: str, message: str, path: str) -> None:
    if actual != expected:
        _fail(code, message, path)


def _validate_expected_record(
    expected_record_json: str,
    record_schema: dict[str, Any],
    vector: dict[str, Any],
) -> dict[str, Any]:
    try:
        expected_raw = expected_record_json.encode("utf-8", "strict")
        envelope = parse_strict_json(expected_raw)
    except (UnicodeError, ContractValidationError) as exc:
        _fail("VECTOR.EXPECTED_RECORD_JSON", str(exc), "$.vector.expected_record_json")
    if not isinstance(envelope, dict) or canonicalize_jcs(envelope) != expected_raw:
        _fail("VECTOR.EXPECTED_RECORD_NONCANONICAL", "expected_record_json must be canonical SHARNOU-JCS-1 UTF-8", "$.vector.expected_record_json")
    record = envelope.get("record")
    if not isinstance(record, dict):
        _fail("VECTOR.EXPECTED_RECORD_SCHEMA", "record payload is missing", "$.vector.expected_record_json.record")
    vector_input = vector["input"]
    record_input = record.get("input")
    if not isinstance(record_input, dict):
        _fail("VECTOR.EXPECTED_RECORD_SCHEMA", "record input is missing", "$.vector.expected_record_json.record.input")

    # Bind the exact byte window before schema validation so a deliberately
    # corrupted bytes_examined value receives the vector-domain diagnostic.
    try:
        raw = bytes.fromhex(vector_input["bytes_hex"])
        record_raw = bytes.fromhex(record_input["bytes_hex"])
    except (KeyError, TypeError, ValueError):
        _fail("VECTOR.INPUT_BINDING_MISMATCH", "input byte encoding is invalid hexadecimal", "$.vector.input.bytes_hex")
    if len(record_raw) != record_input.get("byte_length"):
        _fail("VECTOR.INPUT_BINDING_MISMATCH", "embedded record byte count differs from bytes_hex", "$.vector.expected_record_json.record.input")
    if len(raw) != vector_input.get("byte_length"):
        _fail("VECTOR.INPUT_LENGTH_MISMATCH", "byte_length does not equal the exact input byte count", "$.vector.input.byte_length")
    if record_raw != raw:
        _fail("VECTOR.INPUT_BINDING_MISMATCH", "vector bytes differ from embedded normalized record bytes", "$.vector.expected_record_json.record.input.bytes_hex")

    result = record.get("decode_result", {})
    examined = result.get("bytes_examined")
    if not isinstance(examined, int) or isinstance(examined, bool) or examined < 0 or examined > min(len(raw), 15):
        _fail(
            "VECTOR.DECODE_WINDOW_EXCEEDED",
            "embedded bytes_examined exceeds min(request byte count, 15)",
            "$.vector.expected_record_json.record.decode_result.bytes_examined",
        )

    try:
        validate_instance(envelope, record_schema)
    except ContractValidationError as exc:
        _fail("VECTOR.EXPECTED_RECORD_SCHEMA", str(exc), "$.vector.expected_record_json")

    _require_equal(
        envelope.get("record_sha256"),
        compute_record_digest(record),
        "VECTOR.EXPECTED_RECORD_DIGEST",
        "embedded normalized record digest does not match its record payload",
        "$.vector.expected_record_json.record_sha256",
    )

    _require_equal(
        vector_input["bytes_sha256"],
        _sha256(raw),
        "VECTOR.INPUT_HASH_MISMATCH",
        "bytes_sha256 does not match the exact supplied bytes",
        "$.vector.input.bytes_sha256",
    )

    address = record_input.get("instruction_address", {})
    pairs = (
        ("bytes_hex", "bytes_hex"),
        ("byte_length", "byte_length"),
        ("bytes_sha256", "bytes_sha256"),
        ("instruction_address", "instruction_address"),
        ("execution_mode", "execution_mode"),
        ("architecture_profile_id", "architecture_profile_id"),
    )
    for vector_field, record_field in pairs:
        left = vector_input[vector_field]
        right = address.get("value") if vector_field == "instruction_address" else record_input[record_field]
        _require_equal(
            right,
            left,
            "VECTOR.INPUT_BINDING_MISMATCH",
            f"vector input {vector_field} differs from embedded normalized record",
            f"$.vector.expected_record_json.record.input.{record_field}",
        )

    if vector_input["execution_mode"] != "AMD64":
        _fail("VECTOR.MODE_UNSUPPORTED", "only AMD64 long mode is in this vector schema", "$.vector.input.execution_mode")

    completeness = result["input_completeness"]
    validity = result["architectural_validity"]
    support = result["decoder_support"]
    feature = result["feature_eligibility"]
    extent = result["candidate_extent"]
    instruction_length = result.get("instruction_length")
    instruction_bytes = result.get("instruction_bytes_hex")
    next_address = result.get("next_decode_address")

    if completeness == "TRUNCATED":
        if validity != "INDETERMINATE" or support != "NOT_EVALUATED" or feature != "NOT_EVALUATED":
            _fail("VECTOR.STATUS_CROSSWALK", "TRUNCATED requires INDETERMINATE + NOT_EVALUATED support and feature state", "$.vector.expected_record_json.record.decode_result")
        if extent["state"] != "INCOMPLETE" or instruction_length is not None or instruction_bytes is not None or next_address is not None:
            _fail("VECTOR.TRUNCATED_ADVANCEMENT", "truncated input cannot carry instruction length or next address", "$.vector.expected_record_json.record.decode_result")
    elif validity == "INVALID":
        if completeness != "COMPLETE" or support != "NOT_APPLICABLE" or feature != "NOT_APPLICABLE":
            _fail("VECTOR.STATUS_CROSSWALK", "INVALID requires COMPLETE + NOT_APPLICABLE support/feature eligibility", "$.vector.expected_record_json.record.decode_result")
        if instruction_length is not None or instruction_bytes is not None or next_address is not None:
            _fail("VECTOR.INVALID_ADVANCEMENT", "invalid encoding cannot carry architectural instruction length or next address", "$.vector.expected_record_json.record.decode_result")
    elif validity == "INDETERMINATE":
        if completeness != "COMPLETE" or support != "NOT_EVALUATED" or feature not in {"UNKNOWN", "NOT_EVALUATED"}:
            _fail("VECTOR.STATUS_CROSSWALK", "complete INDETERMINATE requires NOT_EVALUATED support and UNKNOWN/NOT_EVALUATED feature state", "$.vector.expected_record_json.record.decode_result")
        if instruction_length is not None or instruction_bytes is not None or next_address is not None:
            _fail("VECTOR.INDETERMINATE_ADVANCEMENT", "indeterminate encoding cannot carry automatic advancement", "$.vector.expected_record_json.record.decode_result")
    elif validity == "VALID":
        if completeness != "COMPLETE" or support not in {"SUPPORTED", "UNSUPPORTED"}:
            _fail("VECTOR.STATUS_CROSSWALK", "VALID requires COMPLETE and SUPPORTED or UNSUPPORTED", "$.vector.expected_record_json.record.decode_result")
        if feature not in {"NOT_REQUIRED", "AVAILABLE", "UNAVAILABLE", "UNKNOWN"}:
            _fail("VECTOR.FEATURE_STATE", "VALID requires an explicit feature-eligibility result", "$.vector.expected_record_json.record.decode_result.feature_eligibility")
        if extent["state"] != "DETERMINED" or instruction_length is None or not 1 <= instruction_length <= 15:
            _fail("VECTOR.VALID_LENGTH", "VALID requires a determined extent and instruction length 1..15", "$.vector.expected_record_json.record.decode_result")
        if extent["length"] != instruction_length or examined < instruction_length:
            _fail("VECTOR.VALID_EXTENT", "valid extent, instruction length and examined-byte count are inconsistent", "$.vector.expected_record_json.record.decode_result")
        expected_hex = raw[:instruction_length].hex()
        if instruction_bytes != expected_hex or extent["bytes_hex"] != expected_hex:
            _fail("VECTOR.VALID_BYTES", "expected instruction bytes must equal the input prefix of instruction_length", "$.vector.expected_record_json.record.decode_result")
    else:
        _fail("VECTOR.STATUS_UNKNOWN", "unknown architectural validity dimension", "$.vector.expected_record_json.record.decode_result.architectural_validity")

    expected_kind = {
        ("COMPLETE", "VALID", "SUPPORTED"): "VALID",
        ("COMPLETE", "VALID", "UNSUPPORTED"): "UNSUPPORTED",
        ("COMPLETE", "INVALID", "NOT_APPLICABLE"): "INVALID",
        ("TRUNCATED", "INDETERMINATE", "NOT_EVALUATED"): "TRUNCATED",
        ("COMPLETE", "INDETERMINATE", "NOT_EVALUATED"): "INDETERMINATE",
    }.get((completeness, validity, support))
    if vector["vector_kind"] != "BOUNDARY" and vector["vector_kind"] != expected_kind:
        _fail("VECTOR.KIND_DIMENSION_MISMATCH", "vector_kind does not match normalized decode dimensions", "$.vector.vector_kind")
    return record

def _validate_eligibility(vector: dict[str, Any]) -> None:
    provenance = vector["provenance"]
    derivation = vector["derivation"]
    eligibility = vector["eligibility"]
    sources = provenance["sources"]
    synthetic = derivation["derivation_kind"] == "SYNTHETIC_TEST_ONLY"

    if synthetic:
        if provenance["corpus_lineage"] != "SYNTHETIC_TEST_ONLY":
            _fail("VECTOR.SYNTHETIC_LINEAGE", "synthetic derivation requires SYNTHETIC_TEST_ONLY lineage", "$.vector.provenance.corpus_lineage")
        if sources:
            _fail("VECTOR.SYNTHETIC_SOURCE_LINK", "synthetic test vectors cannot claim normative source references", "$.vector.provenance.sources")
        if eligibility["corpus_disposition"] != "SYNTHETIC_TEST_ONLY":
            _fail("VECTOR.SYNTHETIC_PROMOTION", "synthetic vectors must remain SYNTHETIC_TEST_ONLY", "$.vector.eligibility.corpus_disposition")
        if any(eligibility[field] not in {"NOT_APPLICABLE", "NOT_ADJUDICATED"} for field in (
            "source_use_permission", "revision_status", "errata_status", "processor_applicability"
        )):
            _fail("VECTOR.SYNTHETIC_GATE_STATE", "synthetic vector cannot claim normative source eligibility", "$.vector.eligibility")
        if eligibility["independent_review"] != "NOT_APPLICABLE":
            _fail("VECTOR.SYNTHETIC_REVIEW", "synthetic-only vector cannot claim normative independent review", "$.vector.eligibility.independent_review")
        return

    if provenance["corpus_lineage"] == "SYNTHETIC_TEST_ONLY":
        _fail("VECTOR.SYNTHETIC_LINEAGE", "non-synthetic derivation cannot use synthetic lineage", "$.vector.provenance.corpus_lineage")
    if eligibility["corpus_disposition"] == "SYNTHETIC_TEST_ONLY":
        _fail("VECTOR.SYNTHETIC_PROMOTION", "non-synthetic derivation cannot be marked synthetic", "$.vector.eligibility.corpus_disposition")
    if eligibility["corpus_disposition"] != "CORPUS_CANDIDATE":
        return
    if derivation["derivation_kind"] not in {"SPECIFICATION_DERIVED", "ERRATUM_DERIVED"}:
        _fail("VECTOR.DERIVATION_NOT_NORMATIVE", "corpus candidates require specification- or erratum-derived expected results", "$.vector.derivation.derivation_kind")
    if not sources:
        _fail("VECTOR.SOURCE_REQUIRED", "corpus candidate requires at least one normative source", "$.vector.provenance.sources")
    if any(source["source_identity_status"] != "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED" for source in sources):
        _fail("VECTOR.SOURCE_NOT_BYTE_PINNED", "every corpus source must have independent exact-byte identity evidence", "$.vector.provenance.sources")
    gates = (
        ("source_use_permission", {"CLEARED_FOR_PROJECT_USE"}),
        ("revision_status", {"VERIFIED_CURRENT"}),
        ("errata_status", {"ADJUDICATED", "NOT_APPLICABLE"}),
        ("processor_applicability", {"CONFIRMED", "NOT_APPLICABLE"}),
        ("independent_review", {"ACCEPTED"}),
        ("conflict_status", {"NONE", "RESOLVED"}),
    )
    for field, allowed in gates:
        if eligibility[field] not in allowed:
            _fail("VECTOR.CORPUS_GATE_BLOCKED", f"corpus candidate gate {field} is not cleared", f"$.vector.eligibility.{field}")


def validate_vector_object(
    envelope: dict[str, Any],
    vector_schema: dict[str, Any],
    record_schema: dict[str, Any],
) -> dict[str, Any]:
    try:
        validate_instance(envelope, vector_schema)
    except ContractValidationError as exc:
        _fail("VECTOR.SCHEMA", str(exc))
    vector = envelope["vector"]
    vector_digest = compute_vector_digest(vector)
    _require_equal(
        envelope["vector_sha256"],
        vector_digest,
        "VECTOR.DIGEST_MISMATCH",
        "vector digest does not match canonical vector payload",
        "$.vector_sha256",
    )
    record = _validate_expected_record(vector["expected_record_json"], record_schema, vector)
    _validate_eligibility(vector)
    source_ids = [item["source_id"] for item in vector["provenance"]["sources"]]
    if len(source_ids) != len(set(source_ids)):
        _fail("VECTOR.DUPLICATE_SOURCE_ID", "source_id values must be unique", "$.vector.provenance.sources")
    if vector["provenance"]["sources"]:
        if len(vector["provenance"]["source_manifest_sha256"]) != 64:
            _fail("VECTOR.SOURCE_MANIFEST_IDENTITY", "source manifest digest must be SHA-256", "$.vector.provenance.source_manifest_sha256")
    for index, observation in enumerate(vector["reference_observations"]):
        status = observation["status"]
        observed_hash = observation["normalized_result_sha256"]
        if status == "NOT_RUN":
            if observed_hash:
                _fail("VECTOR.REFERENCE_NOT_RUN_HASH", "NOT_RUN observations cannot contain a normalized result hash", f"$.vector.reference_observations[{index}]")
        elif not observed_hash:
            _fail("VECTOR.REFERENCE_HASH_REQUIRED", "executed reference observations require a normalized result hash", f"$.vector.reference_observations[{index}]")
    return {
        "valid": True,
        "vector_id": vector["vector_id"],
        "vector_kind": vector["vector_kind"],
        "corpus_disposition": vector["eligibility"]["corpus_disposition"],
        "vector_sha256": vector_digest,
        "expected_record_sha256": compute_record_digest(record),
    }


def load_contract_schemas(repo_root: Path) -> tuple[dict[str, Any], dict[str, Any]]:
    vector_schema = load_schema((repo_root / VECTOR_SCHEMA_RELATIVE).read_bytes())
    record_schema = load_schema((repo_root / EXPECTED_RECORD_SCHEMA_RELATIVE).read_bytes())
    return vector_schema, record_schema


def validate_vector_bytes(raw: bytes, repo_root: Path) -> dict[str, Any]:
    envelope = parse_strict_json(raw)
    if not isinstance(envelope, dict):
        _fail("VECTOR.INVALID_SHAPE", "vector envelope must be a JSON object")
    vector_schema, record_schema = load_contract_schemas(repo_root)
    return validate_vector_object(envelope, vector_schema, record_schema)
