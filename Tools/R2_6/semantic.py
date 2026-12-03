"""R2.6.3 semantic validation core; standard-library only."""
from __future__ import annotations

import hashlib
from dataclasses import dataclass, field
from typing import Any, Mapping

from Tools.R2_6.contract import (
    ContractValidationError,
    canonicalize_jcs,
    compute_record_digest,
    parse_strict_json,
    validate_instance,
)

EVENT_DOMAIN = b"SHARNOU:E3.6.2:LIFECYCLE-EVENT:V1\x00"
HISTORY_DOMAIN = b"SHARNOU:E3.6.2:LIFECYCLE-HISTORY:V1\x00"
EVIDENCE_SET_DOMAIN = b"SHARNOU:E3.6.2:EVIDENCE-SET:V1\x00"
U32_MAX = (1 << 32) - 1
U64_MAX = (1 << 64) - 1

KNOWN_REASON_CODES = frozenset({
    "ADDRESS.U64_OVERFLOW", "ADDRESS.U64_UNDERFLOW",
    "ADDRESS.CANONICALITY_UNKNOWN", "ADDRESS.ARCHITECTURAL_RULE_PENDING",
    "PE.RVA_UNMAPPED", "PE.RVA_AMBIGUOUS", "PE.RVA_RANGE_OVERFLOW",
    "PE.FILE_RANGE_OUT_OF_BOUNDS", "PE.PREFERRED_VA_OVERFLOW",
    "PE.RVA_FILE_OFFSET_MISMATCH", "PE.PREFERRED_VA_MISMATCH",
    "BYTES.HEX_NON_CANONICAL", "BYTES.LENGTH_MISMATCH",
    "BYTES.EXAMINED_OUT_OF_RANGE",
    "RESULT.INSTRUCTION_LENGTH_MISMATCH", "RESULT.NEXT_ADDRESS_MISMATCH",
    "RESULT.NEXT_ADDRESS_NOT_ALLOWED",
    "FEATURE.PROFILE_EVIDENCE_INCOMPLETE",
    "FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION",
    "FEATURE.OS_STATE_EVIDENCE_MISSING", "FEATURE.INVALID_EXPRESSION",
    "FEATURE.INVALID_THRESHOLD", "FEATURE.PROFILE_SCOPE_MISMATCH",
    "FEATURE.VENDOR_ID_MISMATCH", "FEATURE.CPUID_SCOPE_MISMATCH",
    "PROVENANCE.ARTIFACT_HASH_MISMATCH", "PROVENANCE.SPAN_HASH_MISMATCH",
    "PROVENANCE.LINEAGE_CYCLE", "PROVENANCE.MISSING_PARENT",
    "PROVENANCE.IDENTITY_KIND_MISMATCH", "PROVENANCE.LINEAGE_MISMATCH",
    "EVIDENCE.EXACT_HEAD_MISMATCH", "EVIDENCE.CONTEXT_MISSING", "EVIDENCE.TEST_STEP_NOT_PASSED",
    "LIFECYCLE.OWNER_EVENT_MISSING", "LIFECYCLE.OWNER_EVENT_REVISION_MISMATCH",
    "LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", "LIFECYCLE.HISTORY_MUTATED",
    "LIFECYCLE.HISTORY_DIGEST_MISMATCH", "LIFECYCLE.EVENT_CHAIN_MISMATCH",
    "LIFECYCLE.HISTORY_ANCHOR_MISSING",
    "CANONICAL.INVALID_UTF8", "CANONICAL.DUPLICATE_PROPERTY",
    "CANONICAL.RECORD_DIGEST_MISMATCH", "CANONICAL.NON_CANONICAL_INTEGER",
    "CANONICAL.INVALID_HASH", "CANONICAL.UNKNOWN_CORE_FIELD",
    "CANONICAL.ARRAY_ORDER_MISMATCH", "CONTRACT.REASON_CODE_UNKNOWN",
})

@dataclass(frozen=True)
class ValidationContext:
    """Exact evidence supplied by the caller; no implicit I/O or network access."""
    artifact_bytes: Mapping[str, bytes] = field(default_factory=dict)
    record_catalog: Mapping[tuple[str, str], str] = field(default_factory=dict)
    ci_evidence: Mapping[str, Mapping[str, Any]] = field(default_factory=dict)
    history_anchor_sha256: str | None = None
    feature_mappings: Mapping[str, Mapping[str, Any]] = field(default_factory=dict)
    state_evidence: Mapping[str, Mapping[str, Any]] = field(default_factory=dict)
    runtime_image_bases: Mapping[str, str] = field(default_factory=dict)

@dataclass(frozen=True)
class ValidationReport:
    record_sha256: str
    lifecycle_history_sha256: str
    canonical_record: bytes
    deferred_checks: tuple[str, ...]

    @property
    def passed(self) -> bool:
        # Deferred evidence is not a qualified pass.
        return not self.deferred_checks

def _fail(code: str, message: str, path: str = "$") -> None:
    raise ContractValidationError(code, message, path)


def _validate_sha256_fields(value: Any, path: str = "$") -> None:
    """Reject malformed raw SHA-256 fields before comparing their digests."""
    if isinstance(value, dict):
        for key, item in value.items():
            item_path = f"{path}.{key}"
            if key == "sha256" or key.endswith("_sha256"):
                if not isinstance(item, str) or len(item) != 64 or any(char not in "0123456789abcdef" for char in item):
                    _fail("CANONICAL.INVALID_HASH", "SHA-256 must be exactly 64 lowercase hexadecimal digits", item_path)
            elif key.endswith("_sha256s") and isinstance(item, list):
                for index, digest in enumerate(item):
                    if not isinstance(digest, str) or len(digest) != 64 or any(char not in "0123456789abcdef" for char in digest):
                        _fail("CANONICAL.INVALID_HASH", "SHA-256 must be exactly 64 lowercase hexadecimal digits", f"{item_path}[{index}]")
            else:
                _validate_sha256_fields(item, item_path)
    elif isinstance(value, list):
        for index, item in enumerate(value):
            _validate_sha256_fields(item, f"{path}[{index}]")


def _domain_digest(domain: bytes, value: Any) -> str:
    return hashlib.sha256(domain + canonicalize_jcs(value)).hexdigest()

def compute_lifecycle_event_digest(event: dict[str, Any]) -> str:
    if not isinstance(event, dict):
        _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "event must be an object")
    return _domain_digest(EVENT_DOMAIN, event)

def compute_lifecycle_history_digest(history: list[dict[str, Any]]) -> str:
    if not isinstance(history, list):
        _fail("LIFECYCLE.HISTORY_DIGEST_MISMATCH", "history must be an array")
    return _domain_digest(HISTORY_DOMAIN, history)

def compute_evidence_set_digest(evidence_sha256s: list[str]) -> str:
    if not isinstance(evidence_sha256s, list):
        _fail("LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", "evidence hashes must be an array")
    for value in evidence_sha256s:
        if not isinstance(value, str) or len(value) != 64 or any(c not in "0123456789abcdef" for c in value):
            _fail("CANONICAL.INVALID_HASH", "evidence set contains a non-canonical SHA-256")
    if len(evidence_sha256s) != len(set(evidence_sha256s)):
        _fail("LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", "evidence set contains duplicates")
    if evidence_sha256s != sorted(evidence_sha256s):
        _fail("CANONICAL.ARRAY_ORDER_MISMATCH", "evidence hashes must be sorted lexically")
    return _domain_digest(EVIDENCE_SET_DOMAIN, evidence_sha256s)

def _parse_hex(value: str, width: int, path: str) -> int:
    if not isinstance(value, str) or len(value) != width or any(c not in "0123456789abcdef" for c in value):
        _fail("CANONICAL.NON_CANONICAL_INTEGER", f"expected {width} lowercase hexadecimal digits", path)
    return int(value, 16)

def _hex_width(value: int, width: int) -> str:
    return format(value, f"0{width}x")

def _validate_canonicality(address: dict[str, Any], path: str) -> None:
    state = address.get("canonicality_state")
    if state in ("CANONICAL", "NON_CANONICAL"):
        if not address.get("canonicality_profile_id") or not address.get("canonicality_evidence_ids"):
            _fail("ADDRESS.CANONICALITY_UNKNOWN", "canonicality decision lacks profile identity or evidence", path)
    elif state == "NOT_APPLICABLE":
        if address.get("canonicality_profile_id") or address.get("canonicality_evidence_ids"):
            _fail("ADDRESS.CANONICALITY_UNKNOWN", "NOT_APPLICABLE canonicality must not carry active evidence", path)

def _validate_decode_and_bytes(record: dict[str, Any]) -> None:
    source = record["input"]
    result = record["decode_result"]
    encoded_bytes = source.get("bytes_hex")
    if (
        not isinstance(encoded_bytes, str)
        or len(encoded_bytes) % 2 != 0
        or any(char not in "0123456789abcdef" for char in encoded_bytes)
    ):
        _fail("BYTES.HEX_NON_CANONICAL", "bytes_hex must be lowercase, even-length hexadecimal without prefixes or separators", "$.record.input.bytes_hex")
    raw = bytes.fromhex(encoded_bytes)
    if source["byte_length"] != len(raw):
        _fail("BYTES.LENGTH_MISMATCH", "byte_length does not equal bytes_hex length", "$.record.input.byte_length")
    if hashlib.sha256(raw).hexdigest() != source["bytes_sha256"]:
        _fail("PROVENANCE.SPAN_HASH_MISMATCH", "input bytes SHA-256 does not match exact bytes", "$.record.input.bytes_sha256")

    examined = result["bytes_examined"]
    if examined > 15 or examined > len(raw):
        _fail("BYTES.EXAMINED_OUT_OF_RANGE", "bytes_examined exceeds 15 or supplied byte count", "$.record.decode_result.bytes_examined")

    reasons = result["reason_codes"]
    if reasons != sorted(reasons) or len(reasons) != len(set(reasons)):
        _fail("CANONICAL.ARRAY_ORDER_MISMATCH", "reason_codes must be sorted and unique", "$.record.decode_result.reason_codes")
    for code in reasons:
        if code not in KNOWN_REASON_CODES:
            _fail("CONTRACT.REASON_CODE_UNKNOWN", f"unknown reason code {code!r}", "$.record.decode_result.reason_codes")

    completeness = result["input_completeness"]
    validity = result["architectural_validity"]
    support = result["decoder_support"]
    eligibility = result["feature_eligibility"]
    extent = result["candidate_extent"]
    extent_state = extent["state"]
    length = result.get("instruction_length")
    instruction_hex = result.get("instruction_bytes_hex")
    next_address = result.get("next_decode_address")

    if completeness == "TRUNCATED":
        if validity != "INDETERMINATE" or support != "NOT_EVALUATED" or eligibility != "NOT_EVALUATED" or extent_state != "INCOMPLETE":
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "TRUNCATED status dimensions are inconsistent", "$.record.decode_result")
        if length is not None or instruction_hex is not None or next_address is not None:
            _fail("RESULT.NEXT_ADDRESS_NOT_ALLOWED", "truncated input cannot carry instruction length/bytes or next address", "$.record.decode_result")
        if "length" in extent or "bytes_hex" in extent:
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "INCOMPLETE extent must not carry length or bytes", "$.record.decode_result.candidate_extent")
        return

    if extent_state == "DETERMINED":
        extent_length = extent.get("length")
        extent_hex = extent.get("bytes_hex")
        if not isinstance(extent_length, int) or not 1 <= extent_length <= 15 or not isinstance(extent_hex, str):
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "DETERMINED extent requires length 1..15 and bytes", "$.record.decode_result.candidate_extent")
        extent_bytes = bytes.fromhex(extent_hex)
        if len(extent_bytes) != extent_length or raw[:extent_length] != extent_bytes:
            _fail("BYTES.LENGTH_MISMATCH", "candidate extent differs from exact input prefix", "$.record.decode_result.candidate_extent")
    else:
        if "length" in extent or "bytes_hex" in extent:
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "non-determined extent must not carry length or bytes", "$.record.decode_result.candidate_extent")

    if validity == "VALID":
        if completeness != "COMPLETE" or extent_state != "DETERMINED":
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "VALID requires COMPLETE and DETERMINED candidate extent", "$.record.decode_result")
        extent_length = extent["length"]
        if length != extent_length or not 1 <= length <= 15:
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "instruction_length must equal candidate extent length", "$.record.decode_result.instruction_length")
        if instruction_hex != extent["bytes_hex"] or bytes.fromhex(instruction_hex) != raw[:length]:
            _fail("BYTES.LENGTH_MISMATCH", "instruction bytes must equal candidate and input prefix", "$.record.decode_result.instruction_bytes_hex")
        if examined < length:
            _fail("BYTES.EXAMINED_OUT_OF_RANGE", "valid decode must examine at least the complete instruction", "$.record.decode_result.bytes_examined")
        if support not in ("SUPPORTED", "UNSUPPORTED"):
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "COMPLETE+VALID requires SUPPORTED or UNSUPPORTED decoder support", "$.record.decode_result.decoder_support")
        if next_address is None:
            _fail("RESULT.NEXT_ADDRESS_MISMATCH", "COMPLETE+VALID requires a sequential next-address result", "$.record.decode_result.next_decode_address")
    elif validity == "INVALID":
        if completeness != "COMPLETE" or support != "NOT_APPLICABLE" or eligibility != "NOT_APPLICABLE":
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "COMPLETE+INVALID status dimensions are inconsistent", "$.record.decode_result")
        if length is not None or instruction_hex is not None or next_address is not None:
            _fail("RESULT.NEXT_ADDRESS_NOT_ALLOWED", "INVALID record cannot carry instruction length/bytes or next address", "$.record.decode_result")
        if extent_state == "INCOMPLETE":
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "COMPLETE+INVALID cannot have INCOMPLETE extent", "$.record.decode_result.candidate_extent")
    elif validity == "INDETERMINATE":
        if completeness != "COMPLETE" or support != "NOT_EVALUATED" or eligibility not in ("UNKNOWN", "NOT_EVALUATED"):
            _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "COMPLETE+INDETERMINATE status dimensions are inconsistent", "$.record.decode_result")
        if length is not None or instruction_hex is not None or next_address is not None:
            _fail("RESULT.NEXT_ADDRESS_NOT_ALLOWED", "INDETERMINATE record cannot carry instruction length/bytes or next address", "$.record.decode_result")
    else:
        _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "unknown architectural validity state", "$.record.decode_result.architectural_validity")

    expression = result.get("feature_requirement_expression")
    feature_result = result["feature_requirement_result"]
    if expression is None:
        if feature_result == "NOT_APPLICABLE" and eligibility not in ("NOT_REQUIRED", "NOT_APPLICABLE"):
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "no expression cannot claim a computed feature eligibility", "$.record.decode_result.feature_eligibility")
        if feature_result == "NOT_EVALUATED" and eligibility not in ("NOT_EVALUATED", "UNKNOWN"):
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "NOT_EVALUATED feature result conflicts with eligibility", "$.record.decode_result.feature_eligibility")
    else:
        expected = {"TRUE": "AVAILABLE", "FALSE": "UNAVAILABLE", "UNKNOWN": "UNKNOWN", "NOT_EVALUATED": "NOT_EVALUATED", "NOT_APPLICABLE": "NOT_APPLICABLE"}[feature_result]
        if eligibility != expected:
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "feature eligibility does not match declared expression result", "$.record.decode_result.feature_eligibility")

def _validate_addresses(record: dict[str, Any]) -> None:
    source = record["input"]
    result = record["decode_result"]
    address = source["instruction_address"]
    kind = address["address_kind"]
    width = 8 if kind == "RVA" else 16
    base = _parse_hex(address["value"], width, "$.record.input.instruction_address.value")
    next_address = result.get("next_decode_address")

    if result["architectural_validity"] == "VALID":
        length = result["instruction_length"]
        maximum = U32_MAX if kind == "RVA" else U64_MAX
        total = base + length
        if total > maximum:
            if next_address["state"] != "OVERFLOW" or "value" in next_address:
                _fail("ADDRESS.U64_OVERFLOW", "sequential next address overflow must have OVERFLOW state and no value", "$.record.decode_result.next_decode_address")
            if "ADDRESS.U64_OVERFLOW" not in result["reason_codes"]:
                _fail("ADDRESS.U64_OVERFLOW", "overflow result is missing its stable reason code", "$.record.decode_result.reason_codes")
        else:
            expected = _hex_width(total, width)
            if next_address["state"] != "COMPUTED" or next_address.get("value") != expected:
                _fail("RESULT.NEXT_ADDRESS_MISMATCH", "next address is not instruction address plus instruction_length", "$.record.decode_result.next_decode_address")
        _validate_canonicality(next_address, "$.record.decode_result.next_decode_address")
        if kind in ("RVA", "FILE_OFFSET") and next_address["canonicality_state"] != "NOT_APPLICABLE":
            _fail("ADDRESS.CANONICALITY_UNKNOWN", "RVA/file offset is not a linear canonical address", "$.record.decode_result.next_decode_address.canonicality_state")
    elif next_address is not None:
        _fail("RESULT.NEXT_ADDRESS_NOT_ALLOWED", "non-valid record cannot carry next_decode_address", "$.record.decode_result.next_decode_address")

    for index, calculation in enumerate(result.get("address_calculations", [])):
        path = f"$.record.decode_result.address_calculations[{index}]"
        state = calculation["state"]
        operation = calculation.get("operation_kind")
        if operation == "SEQUENTIAL_NEXT":
            _fail("RESULT.NEXT_ADDRESS_NOT_ALLOWED", "sequential next address belongs only in next_decode_address", path)
        if state == "ARCHITECTURAL_RULE_PENDING" and "value" in calculation:
            _fail("ADDRESS.ARCHITECTURAL_RULE_PENDING", "pending architectural rule cannot carry a wrapped target", path)
        if state == "COMPUTED" and "value" not in calculation:
            _fail("ADDRESS.U64_OVERFLOW", "COMPUTED address requires a value", path)
        if state != "COMPUTED" and "value" in calculation:
            _fail("ADDRESS.U64_OVERFLOW", "non-COMPUTED address must not carry a value", path)
        _validate_canonicality(calculation, path)
        if operation in ("RELATIVE_BRANCH_TARGET", "RIP_RELATIVE_EFFECTIVE_ADDRESS"):
            required = ("base", "signed_displacement", "encoded_displacement_hex", "encoded_width_bits")
            if any(name not in calculation for name in required):
                _fail("RESULT.INSTRUCTION_LENGTH_MISMATCH", "relative calculation lacks encoded displacement evidence", path)
            encoded = bytes.fromhex(calculation["encoded_displacement_hex"])
            bits = calculation["encoded_width_bits"]
            if bits not in (8, 16, 32, 64) or len(encoded) * 8 != bits:
                _fail("CANONICAL.NON_CANONICAL_INTEGER", "encoded displacement width does not match exact bytes", path)
            raw_value = int.from_bytes(encoded, "little", signed=False)
            sign_bit = 1 << (bits - 1)
            signed = raw_value - (1 << bits) if raw_value & sign_bit else raw_value
            if str(signed) != calculation["signed_displacement"]:
                _fail("CANONICAL.NON_CANONICAL_INTEGER", "signed displacement differs from encoded two's-complement value", path)
            if state == "COMPUTED":
                base_value = _parse_hex(calculation["base"], 16, path + ".base")
                target = base_value + signed
                if target < 0:
                    _fail("ADDRESS.U64_UNDERFLOW", "relative target underflows the representable u64 range", path)
                if target > U64_MAX:
                    _fail("ADDRESS.U64_OVERFLOW", "relative target overflows the representable u64 range", path)
                if calculation["value"] != _hex_width(target, 16):
                    _fail("RESULT.NEXT_ADDRESS_MISMATCH", "relative target differs from checked base plus signed displacement", path)



def _validate_qualification(record: dict[str, Any], context: ValidationContext, deferred: list[str]) -> None:
    """Bind PASS qualification claims to caller-supplied exact CI evidence."""
    qualification = record["qualification"]
    if qualification["status"] != "PASS":
        return
    required_record_fields = (
        "test_suite_id", "test_suite_version", "test_suite_sha256",
        "source_repository", "source_commit", "workflow_path", "workflow_blob_sha",
        "workflow_run_id", "run_attempt", "job_id", "head_sha", "runner_os",
        "runner_image", "runner_architecture", "command", "step_conclusions",
        "result_artifacts",
    )
    if any(name not in qualification for name in required_record_fields):
        deferred.append("EVIDENCE.CONTEXT_MISSING")
        return
    if qualification["source_commit"] != qualification["head_sha"]:
        _fail("EVIDENCE.EXACT_HEAD_MISMATCH", "qualification source_commit and head_sha differ", "$.record.qualification")
    run_id = qualification["workflow_run_id"]
    evidence = context.ci_evidence.get(run_id)
    if evidence is None:
        deferred.append("EVIDENCE.CONTEXT_MISSING")
        return
    required_evidence_fields = (
        "repository", "source_commit", "workflow_path", "workflow_blob_sha",
        "run_id", "run_attempt", "job_id", "head_sha", "runner_os",
        "runner_image", "runner_architecture", "command", "test_suite_id",
        "test_suite_version", "test_suite_sha256", "run_conclusion",
        "step_conclusions", "result_artifacts", "evidence_sha256s",
    )
    if any(name not in evidence for name in required_evidence_fields):
        deferred.append("EVIDENCE.CONTEXT_MISSING")
        return
    bindings = (
        ("repository", "source_repository"), ("source_commit", "source_commit"),
        ("workflow_path", "workflow_path"), ("workflow_blob_sha", "workflow_blob_sha"),
        ("run_id", "workflow_run_id"), ("run_attempt", "run_attempt"),
        ("job_id", "job_id"), ("head_sha", "head_sha"),
        ("runner_os", "runner_os"), ("runner_image", "runner_image"),
        ("runner_architecture", "runner_architecture"), ("command", "command"),
        ("test_suite_id", "test_suite_id"), ("test_suite_version", "test_suite_version"),
        ("test_suite_sha256", "test_suite_sha256"),
    )
    for evidence_key, record_key in bindings:
        if evidence[evidence_key] != qualification[record_key]:
            _fail("EVIDENCE.EXACT_HEAD_MISMATCH", f"CI evidence {evidence_key} differs from qualification record", "$.record.qualification")
    if evidence["run_conclusion"] != "SUCCESS":
        _fail("EVIDENCE.TEST_STEP_NOT_PASSED", "workflow run conclusion is not SUCCESS", "$.record.qualification.workflow_run_id")
    record_steps = qualification["step_conclusions"]
    evidence_steps = evidence["step_conclusions"]
    _check_sorted([item["step_name"] for item in record_steps], "$.record.qualification.step_conclusions")
    _check_sorted([item["step_name"] for item in evidence_steps], "$.ci_evidence.step_conclusions")
    if canonicalize_jcs(record_steps) != canonicalize_jcs(evidence_steps):
        _fail("EVIDENCE.EXACT_HEAD_MISMATCH", "CI step evidence differs from qualification record", "$.record.qualification.step_conclusions")
    if not record_steps or any(
        item["conclusion"] != "SUCCESS"
        or ("expected_count" in item and item.get("actual_count") != item["expected_count"])
        for item in record_steps
    ):
        _fail("EVIDENCE.TEST_STEP_NOT_PASSED", "a required CI step failed or its expected count differs", "$.record.qualification.step_conclusions")
    record_artifacts = qualification["result_artifacts"]
    evidence_artifacts = evidence["result_artifacts"]
    _check_sorted([item["artifact_id"] for item in record_artifacts], "$.record.qualification.result_artifacts")
    _check_sorted([item["artifact_id"] for item in evidence_artifacts], "$.ci_evidence.result_artifacts")
    if canonicalize_jcs(record_artifacts) != canonicalize_jcs(evidence_artifacts):
        _fail("EVIDENCE.EXACT_HEAD_MISMATCH", "CI result artifact identities differ from qualification record", "$.record.qualification.result_artifacts")
    evidence_hashes = evidence["evidence_sha256s"]
    compute_evidence_set_digest(evidence_hashes)
    required_hashes = {qualification["test_suite_sha256"]}
    required_hashes.update(item["sha256"] for item in record_artifacts)
    if not required_hashes.issubset(set(evidence_hashes)):
        _fail("EVIDENCE.CONTEXT_MISSING", "evidence set omits test-suite or result-artifact digest", "$.ci_evidence.evidence_sha256s")

def _allowed_transition(prior: str | None, new: str) -> bool:
    if prior is None:
        return new in ("DRAFT", "SUBMITTED")
    allowed = {
        "DRAFT": {"SUBMITTED", "REJECTED", "SUPERSEDED"},
        "SUBMITTED": {"TECHNICALLY_REVIEWED", "REJECTED", "SUPERSEDED"},
        "TECHNICALLY_REVIEWED": {"QUALIFIED", "REJECTED", "SUPERSEDED"},
        "QUALIFIED": {"OWNER_ACCEPTED", "REJECTED", "SUPERSEDED", "REVOKED"},
        "OWNER_ACCEPTED": {"REVOKED", "SUPERSEDED"},
        "REJECTED": {"SUPERSEDED"},
        "SUPERSEDED": set(),
        "REVOKED": set(),
    }
    return new in allowed.get(prior, set())

def _validate_lifecycle(envelope: dict[str, Any], context: ValidationContext, deferred: list[str]) -> None:
    record = envelope["record"]
    history = envelope["lifecycle_history"]
    current_state = record["lifecycle_status"]
    current_id = record["record_id"]
    current_revision = record["record_revision"]
    current_digest = envelope["record_sha256"]

    if not history:
        if current_state == "OWNER_ACCEPTED":
            _fail("LIFECYCLE.OWNER_EVENT_MISSING", "OWNER_ACCEPTED requires an explicit owner event", "$.lifecycle_history")
        if current_state != "DRAFT":
            _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "non-DRAFT record requires lifecycle history", "$.lifecycle_history")
        return

    previous_state = None
    for index, event in enumerate(history):
        path = f"$.lifecycle_history[{index}]"
        if event["record_id"] != current_id:
            _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "event record_id differs from current record", path)
        if not _allowed_transition(previous_state, event["new_state"]):
            _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "lifecycle transition is not permitted", path)
        if index == 0:
            prior_hash = event.get("previous_event_sha256")
            if prior_hash:
                if context.history_anchor_sha256 is None:
                    deferred.append("LIFECYCLE.HISTORY_ANCHOR_MISSING")
                elif prior_hash != context.history_anchor_sha256:
                    _fail("LIFECYCLE.HISTORY_ANCHOR_MISSING", "first event does not match trusted history anchor", path)
            if event.get("prior_state") not in (None, "DRAFT"):
                _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "genesis event prior_state must be absent or DRAFT", path)
        else:
            expected_previous = compute_lifecycle_event_digest(history[index - 1])
            if event.get("previous_event_sha256") != expected_previous:
                _fail("LIFECYCLE.HISTORY_MUTATED", "a historical event no longer matches the retained successor hash link", path)
            if event.get("prior_state") != previous_state:
                _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "prior_state does not equal previous event new_state", path)

        event_key = (event["record_id"], event["record_revision"])
        if event_key == (current_id, current_revision):
            if event["record_sha256"] != current_digest:
                _fail("LIFECYCLE.OWNER_EVENT_REVISION_MISMATCH", "event record digest differs from current record revision", path)
        elif event_key in context.record_catalog:
            if event["record_sha256"] != context.record_catalog[event_key]:
                _fail("LIFECYCLE.OWNER_EVENT_REVISION_MISMATCH", "event digest differs from record catalog", path)
        else:
            deferred.append("LIFECYCLE.PRIOR_REVISION_NOT_RESOLVED")

        computed_evidence = compute_evidence_set_digest(event["evidence_sha256s"])
        if computed_evidence != event["evidence_set_sha256"]:
            _fail("LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", "evidence_set_sha256 does not match ordered evidence set", path)
        if event["new_state"] == "SUPERSEDED" and not event.get("successor_record_id"):
            _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "SUPERSEDED requires successor_record_id", path)
        if event["new_state"] == "REVOKED" and not event.get("revocation_reason"):
            _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "REVOKED requires revocation_reason", path)
        previous_state = event["new_state"]

    if history[-1]["new_state"] != current_state:
        _fail("LIFECYCLE.EVENT_CHAIN_MISMATCH", "latest lifecycle event does not match record.lifecycle_status", "$.lifecycle_history[-1]")
    if history[-1]["record_revision"] != current_revision:
        _fail("LIFECYCLE.OWNER_EVENT_REVISION_MISMATCH", "latest lifecycle event must target current record revision", "$.lifecycle_history[-1]")
    if current_state == "OWNER_ACCEPTED":
        latest = history[-1]
        if latest["actor_role"] != "OWNER" or latest.get("prior_state") != "QUALIFIED":
            _fail("LIFECYCLE.OWNER_EVENT_MISSING", "OWNER_ACCEPTED requires an OWNER event from QUALIFIED", "$.lifecycle_history[-1]")
        if record["qualification"]["status"] != "PASS":
            _fail("EVIDENCE.CONTEXT_MISSING", "OWNER_ACCEPTED requires PASS qualification", "$.record.qualification")
        run_id = record["qualification"].get("workflow_run_id")
        evidence = context.ci_evidence.get(run_id) if run_id else None
        if evidence is None or "evidence_sha256s" not in evidence:
            deferred.append("EVIDENCE.CONTEXT_MISSING")
        elif latest["evidence_sha256s"] != evidence["evidence_sha256s"]:
            _fail("LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", "OWNER_ACCEPTED event evidence set differs from exact CI evidence set", "$.lifecycle_history[-1].evidence_sha256s")


def _version_tuple(value: str) -> tuple[int, ...]:
    return tuple(int(part) for part in value.split("."))

def evaluate_feature_expression(expression: dict[str, Any], facts: Mapping[str, dict[str, Any]], depth: int = 0) -> str:
    if depth > 128:
        _fail("FEATURE.INVALID_EXPRESSION", "feature expression exceeds recursion limit")
    if not isinstance(expression, dict):
        _fail("FEATURE.INVALID_EXPRESSION", "feature expression node must be an object")
    operator = expression.get("operator")
    if operator in ("FEATURE", "VERSION_AT_LEAST"):
        feature_id = expression.get("feature_id")
        if not feature_id or feature_id not in facts:
            return "UNKNOWN"
        fact = facts[feature_id]
        state = fact["state"]
        if operator == "FEATURE":
            return {"PRESENT": "TRUE", "ABSENT": "FALSE", "UNKNOWN": "UNKNOWN", "NOT_APPLICABLE": "NOT_APPLICABLE"}[state]
        if state == "ABSENT":
            return "FALSE"
        if state == "UNKNOWN":
            return "UNKNOWN"
        if state == "NOT_APPLICABLE":
            return "NOT_APPLICABLE"
        version = fact.get("feature_version")
        if version is None:
            return "UNKNOWN"
        minimum = expression.get("minimum_version")
        if not minimum:
            _fail("FEATURE.INVALID_EXPRESSION", "VERSION_AT_LEAST requires minimum_version")
        left, right = _version_tuple(version), _version_tuple(minimum)
        width = max(len(left), len(right))
        left += (0,) * (width - len(left))
        right += (0,) * (width - len(right))
        return "TRUE" if left >= right else "FALSE"

    children = expression.get("children")
    if not isinstance(children, list) or not children:
        _fail("FEATURE.INVALID_EXPRESSION", f"{operator} requires non-empty children")
    try:
        child_encodings = [canonicalize_jcs(child) for child in children]
    except ContractValidationError:
        _fail("FEATURE.INVALID_EXPRESSION", "feature-expression operands must be canonical JSON values")
    if len(child_encodings) != len(set(child_encodings)):
        _fail("FEATURE.INVALID_EXPRESSION", "duplicate operands are prohibited unless explicit multiplicity is defined")
    if operator == "AT_LEAST":
        threshold = expression.get("threshold")
        if not isinstance(threshold, int) or isinstance(threshold, bool) or not 1 <= threshold <= len(children):
            _fail("FEATURE.INVALID_THRESHOLD", "AT_LEAST threshold must be within 1..child_count")
    elif operator not in ("ALL_OF", "ANY_OF"):
        _fail("FEATURE.INVALID_EXPRESSION", f"unsupported feature expression operator {operator!r}")

    results = [evaluate_feature_expression(child, facts, depth + 1) for child in children]
    if all(item == "NOT_APPLICABLE" for item in results):
        return "NOT_APPLICABLE"
    values = ["UNKNOWN" if item == "NOT_APPLICABLE" else item for item in results]
    true_count = values.count("TRUE")
    false_count = values.count("FALSE")
    unknown_count = values.count("UNKNOWN")
    if operator == "ALL_OF":
        if false_count:
            return "FALSE"
        return "TRUE" if true_count == len(values) else "UNKNOWN"
    if operator == "ANY_OF":
        if true_count:
            return "TRUE"
        return "FALSE" if false_count == len(values) else "UNKNOWN"
    if true_count >= threshold:
        return "TRUE"
    if true_count + unknown_count < threshold:
        return "FALSE"
    return "UNKNOWN"

def _check_sorted(values: list[str], path: str) -> None:
    if values != sorted(values) or len(values) != len(set(values)):
        _fail("CANONICAL.ARRAY_ORDER_MISMATCH", "set-like array must be sorted and unique", path)

def _validate_cpu_profile(record: dict[str, Any], context: ValidationContext, deferred: list[str]) -> None:
    cpu = record["cpu_profile"]
    arch = record["architecture_context"]
    source = record["input"]
    result = record["decode_result"]
    scope = cpu["capture_scope"]
    kind = cpu["profile_kind"]
    scope_kind = scope["scope_kind"]
    expected_scope = {
        "REFERENCE_ARCHITECTURE": "REFERENCE_ONLY",
        "OBSERVED_LOGICAL_PROCESSOR": "LOGICAL_PROCESSOR",
        "VM_GUEST_VIEW": "VM_GUEST",
        "PROCESSOR_SET": "PROCESSOR_SET",
        "FLEET_TARGET": "FLEET",
    }[kind]
    if scope_kind != expected_scope:
        _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "profile_kind and capture_scope.scope_kind disagree", "$.record.cpu_profile.capture_scope")
    if cpu["architecture_profile_id"] != arch["architecture_profile_id"] or source["architecture_profile_id"] != arch["architecture_profile_id"]:
        _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "input, architecture context and CPU profile architecture IDs must match", "$.record.cpu_profile.architecture_profile_id")
    if cpu["vendor_class"] != arch["vendor_class"]:
        _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "CPU profile and architecture context vendor classes disagree", "$.record.cpu_profile.vendor_class")
    if "vendor_applicability" in result and result["vendor_applicability"] != arch["vendor_applicability"]:
        _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "decode vendor_applicability differs from architecture context", "$.record.decode_result.vendor_applicability")

    _check_sorted(arch["source_manifest_ids"], "$.record.architecture_context.source_manifest_ids")
    _check_sorted(cpu["source_manifest"], "$.record.cpu_profile.source_manifest")
    _check_sorted(scope.get("member_scope_ids", []), "$.record.cpu_profile.capture_scope.member_scope_ids")

    queries = cpu["cpuid_evidence"]
    query_by_id: dict[str, dict[str, Any]] = {}
    for index, query in enumerate(queries):
        qid = query["query_id"]
        if qid in query_by_id:
            _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "duplicate CPUID query_id", f"$.record.cpu_profile.cpuid_evidence[{index}]")
        query_by_id[qid] = query

    vendor_raw = cpu.get("vendor_id_raw")
    if cpu["cpuid_capture_status"] == "CAPTURED":
        if not queries or vendor_raw is None:
            _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "CAPTURED profile requires CPUID evidence and raw vendor identity", "$.record.cpu_profile")
        leaf0 = next((q for q in queries if q["input_eax_leaf"] == "00000000" and q["input_ecx_subleaf"] == "00000000"), None)
        if leaf0 is None or leaf0["query_status"] != "VALID":
            _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "captured profile requires valid CPUID leaf 0 evidence", "$.record.cpu_profile.cpuid_evidence")
        if any(vendor_raw[key] != leaf0[out] for key, out in (
            ("leaf0_output_eax", "output_eax"), ("output_ebx", "output_ebx"),
            ("output_edx", "output_edx"), ("output_ecx", "output_ecx")
        )):
            _fail("FEATURE.VENDOR_ID_MISMATCH", "raw vendor register evidence differs from leaf 0 query", "$.record.cpu_profile.vendor_id_raw")
        vendor_bytes = (
            int(vendor_raw["output_ebx"], 16).to_bytes(4, "little")
            + int(vendor_raw["output_edx"], 16).to_bytes(4, "little")
            + int(vendor_raw["output_ecx"], 16).to_bytes(4, "little")
        )
        try:
            vendor_string = vendor_bytes.decode("ascii")
        except UnicodeDecodeError:
            _fail("FEATURE.VENDOR_ID_MISMATCH", "CPUID vendor identity is not ASCII", "$.record.cpu_profile.vendor_id_raw")
        if vendor_string != vendor_raw["vendor_string"]:
            _fail("FEATURE.VENDOR_ID_MISMATCH", "vendor_string differs from EBX/EDX/ECX bytes", "$.record.cpu_profile.vendor_id_raw.vendor_string")
        detected = {"GenuineIntel": "INTEL", "AuthenticAMD": "AMD"}.get(vendor_string, "OTHER")
        if cpu["vendor_class"] != detected:
            _fail("FEATURE.VENDOR_ID_MISMATCH", "vendor_class differs from documented raw vendor identity", "$.record.cpu_profile.vendor_class")
    elif queries:
        _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "uncaptured profile must not carry CPUID query evidence", "$.record.cpu_profile.cpuid_evidence")

    member_ids = scope.get("member_scope_ids", [])
    if kind == "PROCESSOR_SET" and not member_ids:
        _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "PROCESSOR_SET requires explicit member_scope_ids", "$.record.cpu_profile.capture_scope.member_scope_ids")
    if kind in ("OBSERVED_LOGICAL_PROCESSOR", "VM_GUEST_VIEW"):
        for index, query in enumerate(queries):
            if query["processor_scope_id"] != scope["scope_id"]:
                _fail("FEATURE.CPUID_SCOPE_MISMATCH", "CPUID query scope differs from profile capture scope", f"$.record.cpu_profile.cpuid_evidence[{index}].processor_scope_id")
    if kind == "PROCESSOR_SET":
        for index, query in enumerate(queries):
            if query["processor_scope_id"] not in member_ids:
                _fail("FEATURE.CPUID_SCOPE_MISMATCH", "CPUID query is outside declared processor set", f"$.record.cpu_profile.cpuid_evidence[{index}].processor_scope_id")

    feature_facts = cpu["feature_facts"]
    feature_ids = [fact["feature_id"] for fact in feature_facts]
    _check_sorted(feature_ids, "$.record.cpu_profile.feature_facts")
    facts: dict[str, dict[str, Any]] = {}
    for index, fact in enumerate(feature_facts):
        path = f"$.record.cpu_profile.feature_facts[{index}]"
        feature_id = fact["feature_id"]
        facts[feature_id] = fact
        if fact["architecture_profile_id"] != cpu["architecture_profile_id"]:
            _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "feature fact architecture profile differs from CPU profile", path)
        _check_sorted(fact["evidence_record_ids"], path + ".evidence_record_ids")
        if kind == "REFERENCE_ARCHITECTURE" and fact["state"] in ("PRESENT", "ABSENT"):
            _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "reference architecture cannot assert observed PRESENT/ABSENT facts", path)
        if fact["vendor_scope"] not in ("X86", cpu["vendor_class"]):
            if fact["state"] != "NOT_APPLICABLE":
                _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "vendor-scoped fact does not match selected vendor", path)
        if fact["state"] in ("PRESENT", "ABSENT"):
            if not fact["evidence_record_ids"]:
                _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "PRESENT/ABSENT fact requires CPUID evidence IDs", path)
            evidence = []
            for evidence_id in fact["evidence_record_ids"]:
                query = query_by_id.get(evidence_id)
                if query is None or query["query_status"] != "VALID":
                    _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "feature fact evidence does not resolve to a VALID CPUID query", path)
                evidence.append(query)
            if kind == "PROCESSOR_SET":
                scopes = {q["processor_scope_id"] for q in evidence}
                if fact["state"] == "PRESENT" and scopes != set(member_ids):
                    _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "PROCESSOR_SET PRESENT requires evidence for every member", path)
                if fact["state"] == "ABSENT" and not scopes.intersection(member_ids):
                    _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "PROCESSOR_SET ABSENT requires evidence from an in-scope member", path)
            elif any(q["processor_scope_id"] != scope["scope_id"] for q in evidence):
                _fail("FEATURE.CPUID_SCOPE_MISMATCH", "feature evidence is outside profile scope", path)

            mapping = context.feature_mappings.get(fact["mapping_rule_id"])
            if mapping is None:
                deferred.append("FEATURE.MAPPING_RULES_NOT_RESOLVED")
            else:
                expected = {
                    "mapping_revision": fact["mapping_revision"],
                    "vendor_scope": fact["vendor_scope"],
                    "architecture_profile_id": fact["architecture_profile_id"],
                    "documentation_reference_id": fact["documentation_reference_id"],
                }
                if any(mapping.get(key) != value for key, value in expected.items()):
                    _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "feature mapping registry identity differs from fact", path)
                leaf, subleaf = mapping.get("leaf"), mapping.get("subleaf")
                register, mask = mapping.get("register"), mapping.get("mask")
                if register not in ("eax", "ebx", "ecx", "edx") or not isinstance(mask, str) or len(mask) != 8:
                    _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "mapping registry lacks a supported register/mask rule", path)
                matching = [q for q in evidence if q["input_eax_leaf"] == leaf and q["input_ecx_subleaf"] == subleaf]
                if not matching:
                    _fail("FEATURE.PROFILE_EVIDENCE_INCOMPLETE", "no evidence query matches mapping leaf/subleaf", path)
                bits = [bool(int(q["output_" + register], 16) & int(mask, 16)) == bool(mapping.get("present_when_set", True)) for q in matching]
                if kind == "PROCESSOR_SET":
                    expected_state = "PRESENT" if len(bits) == len(member_ids) and all(bits) else "ABSENT" if any(not bit for bit in bits) else "UNKNOWN"
                else:
                    expected_state = "PRESENT" if bits[-1] else "ABSENT"
                if expected_state != fact["state"]:
                    _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "feature fact state disagrees with source-backed CPUID mapping", path)
        elif fact["state"] == "NOT_APPLICABLE":
            mapping = context.feature_mappings.get(fact["mapping_rule_id"])
            if mapping is None or not mapping.get("explicit_not_applicable", False):
                deferred.append("FEATURE.NOT_APPLICABLE_MAPPING_NOT_RESOLVED")

    state_context = cpu["state_context"]
    state_facts = state_context["facts"]
    state_ids = [fact["state_fact_id"] for fact in state_facts]
    _check_sorted(state_ids, "$.record.cpu_profile.state_context.facts")
    for index, fact in enumerate(state_facts):
        path = f"$.record.cpu_profile.state_context.facts[{index}]"
        _check_sorted(fact["evidence_record_ids"], path + ".evidence_record_ids")
        for evidence_id in fact["evidence_record_ids"]:
            evidence = context.state_evidence.get(evidence_id)
            if evidence is None:
                deferred.append("FEATURE.OS_STATE_EVIDENCE_MISSING")
            elif evidence.get("processor_scope_id") not in (None, scope["scope_id"]):
                _fail("FEATURE.CPUID_SCOPE_MISMATCH", "OS-state evidence is outside CPU profile scope", path)

    state_eligibility = state_context["state_context_eligibility"]
    states = [fact["state"] for fact in state_facts]
    if state_context.get("capture_scope_id") not in (None, scope["scope_id"]):
        _fail("FEATURE.PROFILE_SCOPE_MISMATCH", "OS-state capture scope differs from CPU profile", "$.record.cpu_profile.state_context.capture_scope_id")
    if state_eligibility == "NOT_REQUIRED" and state_facts:
        _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "NOT_REQUIRED state context cannot contain required state facts", "$.record.cpu_profile.state_context")
    if state_eligibility == "READY" and (not states or any(item != "PRESENT" for item in states)):
        _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "READY requires every captured state prerequisite PRESENT", "$.record.cpu_profile.state_context")
    if state_eligibility == "NOT_ENABLED" and "ABSENT" not in states:
        _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "NOT_ENABLED requires an explicit absent state prerequisite", "$.record.cpu_profile.state_context")
    if state_eligibility == "NOT_APPLICABLE" and any(item != "NOT_APPLICABLE" for item in states):
        _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "NOT_APPLICABLE state context contains applicable facts", "$.record.cpu_profile.state_context")
    if "state_context_eligibility" in result and result["state_context_eligibility"] != state_eligibility:
        _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "decode and CPU profile state-context eligibility disagree", "$.record.decode_result.state_context_eligibility")

    expression = result.get("feature_requirement_expression")
    if expression is not None:
        if arch["vendor_applicability"] == "UNKNOWN":
            evaluated = "UNKNOWN"
        elif arch["vendor_applicability"] == "NOT_APPLICABLE":
            evaluated = "NOT_APPLICABLE"
        elif arch["vendor_applicability"] == "NOT_EVALUATED":
            evaluated = "NOT_EVALUATED"
        else:
            evaluated = evaluate_feature_expression(expression, facts)
        if result["feature_requirement_result"] != evaluated:
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", f"declared feature result {result['feature_requirement_result']} differs from evaluated {evaluated}", "$.record.decode_result.feature_requirement_result")
        expected_eligibility = {
            "TRUE": "AVAILABLE", "FALSE": "UNAVAILABLE", "UNKNOWN": "UNKNOWN",
            "NOT_EVALUATED": "NOT_EVALUATED", "NOT_APPLICABLE": "NOT_APPLICABLE",
        }[evaluated]
        if result["feature_eligibility"] != expected_eligibility:
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "feature_eligibility does not map from three-valued expression result", "$.record.decode_result.feature_eligibility")
    else:
        if result["feature_requirement_result"] == "NOT_APPLICABLE" and result["feature_eligibility"] not in ("NOT_REQUIRED", "NOT_APPLICABLE"):
            _fail("FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION", "absent expression requires NOT_REQUIRED/NOT_APPLICABLE eligibility", "$.record.decode_result.feature_eligibility")


def _map_pe_rva(pe: dict[str, Any], rva: int, length: int, file_length: int, path: str) -> int:
    if length <= 0:
        _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "zero-length PE source spans are not valid", path)
    if rva < 0 or rva > U32_MAX or rva + length > U32_MAX + 1:
        _fail("PE.RVA_RANGE_OVERFLOW", "RVA span exceeds u32 address space", path)
    size_headers = _parse_hex(pe["size_of_headers"], 8, path + ".size_of_headers")
    size_image = _parse_hex(pe["size_of_image"], 8, path + ".size_of_image")
    if rva + length > size_image:
        _fail("PE.RVA_UNMAPPED", "RVA span exceeds SizeOfImage", path)

    candidates: list[int] = []
    zero_fill_or_partial = False
    if rva < size_headers:
        if rva + length <= size_headers:
            if rva + length > file_length:
                _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "header-backed span exceeds source file", path)
            candidates.append(rva)
        else:
            zero_fill_or_partial = True

    previous_index = -1
    for index, section in enumerate(pe.get("sections", [])):
        header_index = section["section_header_index"]
        if header_index <= previous_index:
            _fail("CANONICAL.ARRAY_ORDER_MISMATCH", "PE sections must retain ascending section-header order", path + ".sections")
        previous_index = header_index
        virtual_address = _parse_hex(section["virtual_address"], 8, path + f".sections[{index}].virtual_address")
        virtual_size = _parse_hex(section["virtual_size"], 8, path + f".sections[{index}].virtual_size")
        raw_pointer = _parse_hex(section["pointer_to_raw_data"], 8, path + f".sections[{index}].pointer_to_raw_data")
        raw_size = _parse_hex(section["size_of_raw_data"], 8, path + f".sections[{index}].size_of_raw_data")
        extent = max(virtual_size, raw_size)
        if virtual_address + extent > U32_MAX + 1:
            _fail("PE.RVA_RANGE_OVERFLOW", "section virtual extent exceeds u32 address space", path + f".sections[{index}]")
        if raw_pointer + raw_size > file_length:
            _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "section raw-data range exceeds source file", path + f".sections[{index}]")
        if len(section["name_raw_hex"]) != 16:
            _fail("PE.RVA_UNMAPPED", "section raw name must be exactly eight bytes", path + f".sections[{index}].name_raw_hex")
        raw_name = bytes.fromhex(section["name_raw_hex"]).rstrip(b"\x00")
        display = section.get("name_display")
        if display is not None:
            try:
                decoded_name = raw_name.decode("ascii")
            except UnicodeDecodeError:
                decoded_name = None
            if decoded_name is not None and display != decoded_name:
                _fail("PE.RVA_UNMAPPED", "section display name differs from raw eight-byte name", path + f".sections[{index}].name_display")

        if rva < virtual_address:
            continue
        delta = rva - virtual_address
        if delta >= extent:
            continue
        if delta >= raw_size:
            zero_fill_or_partial = True
            continue
        if delta + length > raw_size:
            zero_fill_or_partial = True
            continue
        offset = raw_pointer + delta
        if offset + length > file_length:
            _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "mapped section span exceeds source file", path)
        candidates.append(offset)

    if len(candidates) > 1:
        _fail("PE.RVA_AMBIGUOUS", "RVA span has more than one header/section file mapping", path)
    if not candidates:
        _fail("PE.RVA_UNMAPPED", "RVA span is not wholly backed by one unique raw-file range", path)
    return candidates[0]

def _validate_unwind_evidence(pe: dict[str, Any], image: bytes, file_length: int) -> None:
    for index, item in enumerate(pe.get("unwind_evidence", [])):
        path = f"$.record.provenance.pe_location.unwind_evidence[{index}]"
        entry = bytes.fromhex(item["runtime_function_entry_hex"])
        if len(entry) != 12:
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", "RUNTIME_FUNCTION entry must be exactly 12 bytes", path)
        begin_rva = int.from_bytes(entry[0:4], "little")
        end_rva = int.from_bytes(entry[4:8], "little")
        unwind_rva = int.from_bytes(entry[8:12], "little")
        if item["validation_status"] != "VALID":
            continue
        required = ("pdata_rva", "pdata_file_offset", "xdata_rva", "xdata_file_offset", "xdata_sha256", "xdata_bytes_hex")
        if any(key not in item for key in required):
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", "VALID unwind evidence requires exact .pdata and .xdata spans", path)
        pdata_rva = _parse_hex(item["pdata_rva"], 8, path + ".pdata_rva")
        pdata_offset = _map_pe_rva(pe, pdata_rva, 12, file_length, path + ".pdata_rva")
        if pdata_offset != _parse_hex(item["pdata_file_offset"], 16, path + ".pdata_file_offset"):
            _fail("PE.RVA_FILE_OFFSET_MISMATCH", ".pdata file offset differs from unique RVA mapping", path)
        if image[pdata_offset:pdata_offset + 12] != entry:
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", "RUNTIME_FUNCTION bytes differ from source image", path)
        xdata = bytes.fromhex(item["xdata_bytes_hex"])
        if len(xdata) < 4 or hashlib.sha256(xdata).hexdigest() != item["xdata_sha256"]:
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", ".xdata bytes/hash are incomplete or inconsistent", path)
        xdata_rva = _parse_hex(item["xdata_rva"], 8, path + ".xdata_rva")
        if xdata_rva != unwind_rva:
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", ".xdata RVA differs from RUNTIME_FUNCTION UnwindInfoAddress", path)
        xdata_offset = _map_pe_rva(pe, xdata_rva, len(xdata), file_length, path + ".xdata_rva")
        if xdata_offset != _parse_hex(item["xdata_file_offset"], 16, path + ".xdata_file_offset"):
            _fail("PE.RVA_FILE_OFFSET_MISMATCH", ".xdata file offset differs from unique RVA mapping", path)
        if image[xdata_offset:xdata_offset + len(xdata)] != xdata:
            _fail("PROVENANCE.SPAN_HASH_MISMATCH", ".xdata bytes differ from source image", path)
        function_range = pe.get("function_range")
        if function_range is not None:
            if begin_rva != _parse_hex(function_range["start_rva"], 8, path + ".function_range.start_rva") or end_rva != _parse_hex(function_range["end_rva"], 8, path + ".function_range.end_rva"):
                _fail("PROVENANCE.SPAN_HASH_MISMATCH", "RUNTIME_FUNCTION bounds differ from function_range", path)

def _validate_pe_location(record: dict[str, Any], context: ValidationContext, deferred: list[str]) -> None:
    provenance = record["provenance"]
    origin = provenance["origin_kind"]
    pe = provenance["pe_location"]
    applicability = pe["applicability"]
    if origin == "BINARY_EXTRACTED" and applicability == "NOT_APPLICABLE":
        _fail("PE.RVA_UNMAPPED", "BINARY_EXTRACTED origin requires applicable PE provenance", "$.record.provenance.pe_location")
    if applicability == "NOT_APPLICABLE":
        return
    if applicability == "UNKNOWN":
        deferred.append("PE.MAPPING_SEMANTICS_NOT_DETERMINED")
        return

    required_pe_fields = ("source_image_sha256", "source_file_length", "machine", "optional_header_magic", "file_alignment", "section_alignment", "image_base", "size_of_headers", "size_of_image", "rva", "file_offset")
    missing_pe_fields = [name for name in required_pe_fields if name not in pe]
    if missing_pe_fields:
        _fail("PE.RVA_UNMAPPED", "applicable PE location is missing required fields: " + ", ".join(missing_pe_fields), "$.record.provenance.pe_location")
    source_sha = pe.get("source_image_sha256")
    if not source_sha:
        _fail("PROVENANCE.MISSING_PARENT", "applicable PE location requires source_image_sha256", "$.record.provenance.pe_location")
    artifacts = {item["sha256"]: item for item in provenance["artifacts"]}
    if source_sha not in artifacts:
        _fail("PROVENANCE.MISSING_PARENT", "PE source image is absent from artifact inventory", "$.record.provenance.pe_location.source_image_sha256")
    image = context.artifact_bytes.get(source_sha)
    if image is None:
        deferred.append("PROVENANCE.ARTIFACT_BYTES_NOT_SUPPLIED")
        return
    if hashlib.sha256(image).hexdigest() != source_sha:
        _fail("PROVENANCE.ARTIFACT_HASH_MISMATCH", "source image bytes do not match source_image_sha256", "$.record.provenance.pe_location.source_image_sha256")
    file_length = len(image)
    if pe["source_file_length"] != file_length:
        _fail("PROVENANCE.ARTIFACT_HASH_MISMATCH", "source_file_length differs from exact source image length", "$.record.provenance.pe_location.source_file_length")
    if pe["machine"] != "IMAGE_FILE_MACHINE_AMD64" or pe["optional_header_magic"] != "PE32_PLUS":
        _fail("PE.RVA_UNMAPPED", "PE provenance is not AMD64 PE32+", "$.record.provenance.pe_location")
    if file_length == 0:
        _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "source image is empty", "$.record.provenance.pe_location")
    size_headers = _parse_hex(pe["size_of_headers"], 8, "$.record.provenance.pe_location.size_of_headers")
    if size_headers > file_length:
        _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "SizeOfHeaders exceeds source file", "$.record.provenance.pe_location.size_of_headers")
    section_alignment = _parse_hex(pe["section_alignment"], 8, "$.record.provenance.pe_location.section_alignment")
    file_alignment = _parse_hex(pe["file_alignment"], 8, "$.record.provenance.pe_location.file_alignment")
    if section_alignment == 0 or file_alignment == 0:
        _fail("PE.RVA_UNMAPPED", "PE alignments must be nonzero", "$.record.provenance.pe_location")
    image_base = _parse_hex(pe["image_base"], 16, "$.record.provenance.pe_location.image_base")
    rva = _parse_hex(pe["rva"], 8, "$.record.provenance.pe_location.rva")
    file_offset = _parse_hex(pe["file_offset"], 16, "$.record.provenance.pe_location.file_offset")
    span_length = record["input"]["byte_length"]
    expected_offset = _map_pe_rva(pe, rva, span_length, file_length, "$.record.provenance.pe_location.rva")
    if file_offset != expected_offset:
        _fail("PE.RVA_FILE_OFFSET_MISMATCH", "stored file_offset differs from unique RVA mapping", "$.record.provenance.pe_location.file_offset")
    if file_offset + span_length > file_length:
        _fail("PE.FILE_RANGE_OUT_OF_BOUNDS", "extracted span exceeds source image", "$.record.provenance.pe_location.file_offset")
    input_bytes = bytes.fromhex(record["input"]["bytes_hex"])
    if image[file_offset:file_offset + span_length] != input_bytes:
        _fail("PROVENANCE.SPAN_HASH_MISMATCH", "input bytes differ from exact source image span", "$.record.input.bytes_hex")

    if image_base + rva > U64_MAX:
        _fail("PE.PREFERRED_VA_OVERFLOW", "ImageBase + RVA exceeds u64", "$.record.provenance.pe_location")
    preferred_va = image_base + rva
    address = record["input"]["instruction_address"]
    address_kind = address["address_kind"]
    if address_kind == "RVA" and _parse_hex(address["value"], 8, "$.record.input.instruction_address.value") != rva:
        _fail("PE.RVA_UNMAPPED", "input RVA differs from PE extraction RVA", "$.record.input.instruction_address")
    if address_kind == "FILE_OFFSET" and _parse_hex(address["value"], 16, "$.record.input.instruction_address.value") != file_offset:
        _fail("PE.RVA_FILE_OFFSET_MISMATCH", "input file offset differs from PE extraction offset", "$.record.input.instruction_address")
    if address_kind == "PREFERRED_VA":
        if "va" not in pe or _parse_hex(pe["va"], 16, "$.record.provenance.pe_location.va") != preferred_va or _parse_hex(address["value"], 16, "$.record.input.instruction_address.value") != preferred_va:
            _fail("PE.PREFERRED_VA_MISMATCH", "preferred VA must equal preferred ImageBase + RVA", "$.record.provenance.pe_location.va")
    elif address_kind in ("RUNTIME_VA", "INSTRUCTION"):
        runtime_base_hex = context.runtime_image_bases.get(source_sha)
        if runtime_base_hex is None:
            deferred.append("PE.RUNTIME_LOAD_BASE_NOT_SUPPLIED")
        else:
            runtime_base = _parse_hex(runtime_base_hex, 16, "$.context.runtime_image_bases")
            if runtime_base + rva > U64_MAX:
                _fail("PE.PREFERRED_VA_OVERFLOW", "runtime load base + RVA exceeds u64", "$.record.provenance.pe_location")
            runtime_va = runtime_base + rva
            if "va" not in pe or _parse_hex(pe["va"], 16, "$.record.provenance.pe_location.va") != runtime_va or _parse_hex(address["value"], 16, "$.record.input.instruction_address.value") != runtime_va:
                _fail("PE.PREFERRED_VA_MISMATCH", "runtime VA differs from actual load base + RVA", "$.record.provenance.pe_location.va")
    elif "va" in pe and _parse_hex(pe["va"], 16, "$.record.provenance.pe_location.va") != preferred_va:
        _fail("PE.PREFERRED_VA_MISMATCH", "stored preferred VA differs from ImageBase + RVA", "$.record.provenance.pe_location.va")

    function_range = pe.get("function_range")
    if function_range is not None:
        start = _parse_hex(function_range["start_rva"], 8, "$.record.provenance.pe_location.function_range.start_rva")
        end = _parse_hex(function_range["end_rva"], 8, "$.record.provenance.pe_location.function_range.end_rva")
        if start >= end or end > _parse_hex(pe["size_of_image"], 8, "$.record.provenance.pe_location.size_of_image") or not start <= rva < end:
            _fail("PE.RVA_UNMAPPED", "function range must be half-open, in-image and contain the sample RVA", "$.record.provenance.pe_location.function_range")
    _validate_unwind_evidence(pe, image, file_length)

def _validate_provenance(record: dict[str, Any], context: ValidationContext, deferred: list[str]) -> None:
    provenance = record["provenance"]
    artifacts = provenance["artifacts"]
    artifact_ids = [item["artifact_id"] for item in artifacts]
    _check_sorted(artifact_ids, "$.record.provenance.artifacts")
    artifact_by_sha: dict[str, dict[str, Any]] = {}
    for index, artifact in enumerate(artifacts):
        path = f"$.record.provenance.artifacts[{index}]"
        artifact_by_sha[artifact["sha256"]] = artifact
        git = artifact.get("git_identity")
        if git is not None:
            expected_width = 40 if git["object_format"] == "SHA1" else 64
            if any(len(git[key]) != expected_width for key in ("commit_id", "tree_id", "blob_id")):
                _fail("PROVENANCE.IDENTITY_KIND_MISMATCH", "Git object ID length conflicts with object_format", path + ".git_identity")
        supplied = context.artifact_bytes.get(artifact["sha256"])
        if artifact["artifact_role"] == "INPUT_BYTES":
            input_bytes = bytes.fromhex(record["input"]["bytes_hex"])
            if artifact["sha256"] != record["input"]["bytes_sha256"] or artifact["byte_length"] != len(input_bytes):
                _fail("PROVENANCE.ARTIFACT_HASH_MISMATCH", "INPUT_BYTES artifact identity differs from normalized input", path)
            if supplied is not None and supplied != input_bytes:
                _fail("PROVENANCE.ARTIFACT_HASH_MISMATCH", "supplied INPUT_BYTES differ from record input", path)
        elif supplied is not None:
            if hashlib.sha256(supplied).hexdigest() != artifact["sha256"] or len(supplied) != artifact["byte_length"]:
                _fail("PROVENANCE.ARTIFACT_HASH_MISMATCH", "supplied artifact bytes/hash/length mismatch", path)
        else:
            deferred.append("PROVENANCE.ARTIFACT_BYTES_NOT_SUPPLIED")

    normative = record["normative_sources"]
    source_ids = [item["source_id"] for item in normative]
    _check_sorted(source_ids, "$.record.normative_sources")
    for item in normative:
        if item["document_sha256"] not in artifact_by_sha and item["document_sha256"] not in context.artifact_bytes:
            deferred.append("PROVENANCE.NORMATIVE_SOURCE_BYTES_NOT_SUPPLIED")

    origin = provenance["origin_kind"]
    if origin == "SPECIFICATION_DERIVED" and not normative:
        _fail("PROVENANCE.LINEAGE_MISMATCH", "SPECIFICATION_DERIVED origin requires normative source identities", "$.record.normative_sources")
    if origin == "TRANSFORMED" and not provenance["transformations"]:
        _fail("PROVENANCE.LINEAGE_MISMATCH", "TRANSFORMED origin requires at least one transformation", "$.record.provenance.transformations")

    transforms = provenance["transformations"]
    child_owner: dict[str, int] = {}
    for index, transform in enumerate(transforms):
        child = transform["child_artifact_sha256"]
        if child in child_owner:
            _fail("PROVENANCE.LINEAGE_MISMATCH", "transformation child output is reused", f"$.record.provenance.transformations[{index}]")
        child_owner[child] = index
    known = set(artifact_by_sha)
    for index, transform in enumerate(transforms):
        path = f"$.record.provenance.transformations[{index}]"
        child = transform["child_artifact_sha256"]
        child_artifact = artifact_by_sha.get(child)
        if child_artifact is None:
            _fail("PROVENANCE.LINEAGE_MISMATCH", "transformation child output is absent from artifact inventory", path)
        if transform["child_byte_length"] != child_artifact["byte_length"]:
            _fail("PROVENANCE.LINEAGE_MISMATCH", "transformation child length differs from artifact inventory", path)
        parents = transform["parent_artifact_sha256s"]
        if len(parents) != len(set(parents)):
            _fail("PROVENANCE.MISSING_PARENT", "transformation parent list contains duplicates", path)
        for parent in parents:
            if parent not in known:
                _fail("PROVENANCE.MISSING_PARENT", "transformation parent artifact does not resolve", path)
            if parent in child_owner and child_owner[parent] >= index:
                _fail("PROVENANCE.LINEAGE_CYCLE", "transformation references a future/self child output", path)
        environment_names = [item["name"] for item in transform["environment"]]
        _check_sorted(environment_names, path + ".environment")
        if transform["deterministic"] and transform.get("reproducibility_result") == "MISMATCH":
            _fail("PROVENANCE.LINEAGE_MISMATCH", "deterministic transformation has a MISMATCH reproducibility result", path)
        if transform.get("executable_sha256") and transform["executable_sha256"] not in artifact_by_sha:
            deferred.append("PROVENANCE.TRANSFORM_TOOL_BYTES_NOT_SUPPLIED")
        known.add(child)

    graph = {t["child_artifact_sha256"]: list(t["parent_artifact_sha256s"]) for t in transforms}
    visiting: set[str] = set()
    visited: set[str] = set()
    def visit(node: str) -> None:
        if node in visiting:
            _fail("PROVENANCE.LINEAGE_CYCLE", "transformation artifact graph contains a cycle", "$.record.provenance.transformations")
        if node in visited:
            return
        visiting.add(node)
        for parent in graph.get(node, []):
            if parent in graph:
                visit(parent)
        visiting.remove(node)
        visited.add(node)
    for node in graph:
        visit(node)

    for parent_record_id in provenance["parent_record_ids"]:
        if not any(key[0] == parent_record_id for key in context.record_catalog):
            deferred.append("PROVENANCE.PARENT_RECORD_NOT_RESOLVED")

    _validate_pe_location(record, context, deferred)

def validate_semantics(envelope: dict[str, Any], context: ValidationContext | None = None) -> ValidationReport:
    """Validate digest scopes and implemented R2.6.3.0/.1 semantics."""
    if context is None:
        context = ValidationContext()
    if not isinstance(envelope, dict) or not isinstance(envelope.get("record"), dict):
        _fail("SCHEMA.TYPE", "validation envelope and record must be objects")
    _validate_sha256_fields(envelope)
    record = envelope["record"]
    actual_record_digest = compute_record_digest(record)
    if envelope.get("record_sha256") != actual_record_digest:
        _fail("CANONICAL.RECORD_DIGEST_MISMATCH", "record_sha256 does not match canonical record payload", "$.record_sha256")
    actual_history_digest = compute_lifecycle_history_digest(envelope.get("lifecycle_history"))
    if envelope.get("lifecycle_history_sha256") != actual_history_digest:
        _fail("LIFECYCLE.HISTORY_DIGEST_MISMATCH", "lifecycle_history_sha256 does not match ordered history", "$.lifecycle_history_sha256")

    deferred: list[str] = []
    _validate_decode_and_bytes(record)
    _validate_addresses(record)
    _validate_lifecycle(envelope, context, deferred)

    result = record["decode_result"]
    _validate_cpu_profile(record, context, deferred)
    _validate_provenance(record, context, deferred)
    _validate_qualification(record, context, deferred)

    if record["lifecycle_status"] != "DRAFT" and deferred:
        deferred_codes = ", ".join(sorted(set(deferred)))
        _fail(
            "SEMANTIC.DEFERRED_CHECKS",
            f"non-DRAFT record is blocked by unresolved checks: {deferred_codes}",
            "$.record.lifecycle_status",
        )
    return ValidationReport(
        record_sha256=actual_record_digest,
        lifecycle_history_sha256=actual_history_digest,
        canonical_record=canonicalize_jcs(record),
        deferred_checks=tuple(sorted(set(deferred))),
    )

def validate_record_bytes(raw: bytes, schema: dict[str, Any], context: ValidationContext | None = None) -> ValidationReport:
    """Strictly parse, schema-validate, then semantically validate one envelope."""
    envelope = parse_strict_json(raw)
    validate_instance(envelope, schema)
    return validate_semantics(envelope, context)
