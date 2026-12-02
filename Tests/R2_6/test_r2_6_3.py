"""R2.6.3.0/.1 semantic validation tests."""
from __future__ import annotations

import copy
import hashlib
import json
import unittest
from pathlib import Path

from Tools.R2_6.contract import ContractValidationError, load_schema, compute_record_digest
from Tools.R2_6.semantic import (
    ValidationContext,
    compute_evidence_set_digest,
    compute_lifecycle_event_digest,
    compute_lifecycle_history_digest,
    evaluate_feature_expression,
    validate_record_bytes,
    validate_semantics,
)
from test_r2_6_2 import minimal_valid_record, ZERO_SHA256

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = load_schema((ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json").read_bytes())

def seal(envelope):
    envelope["record_sha256"] = compute_record_digest(envelope["record"])
    envelope["lifecycle_history_sha256"] = compute_lifecycle_history_digest(envelope["lifecycle_history"])
    return envelope

def raw(envelope):
    return json.dumps(envelope, ensure_ascii=False, separators=(",", ":")).encode("utf-8")

def draft():
    return seal(minimal_valid_record())

def expect_code(test, code, callback, *args):
    with test.assertRaises(ContractValidationError) as caught:
        callback(*args)
    test.assertEqual(caught.exception.code, code)

class DigestScopeTests(unittest.TestCase):
    def test_minimal_draft_passes(self):
        report = validate_record_bytes(raw(draft()), SCHEMA)
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())

    def test_record_digest_mismatch_rejected(self):
        value = draft()
        value["record"]["record_id"] = "changed.after.seal"
        expect_code(self, "CANONICAL.RECORD_DIGEST_MISMATCH", validate_record_bytes, raw(value), SCHEMA)

    def test_history_digest_mismatch_rejected(self):
        value = draft()
        value["lifecycle_history_sha256"] = "0" * 64
        expect_code(self, "LIFECYCLE.HISTORY_DIGEST_MISMATCH", validate_record_bytes, raw(value), SCHEMA)

    def test_record_digest_scope_excludes_lifecycle_history(self):
        value = draft()
        value["lifecycle_history"] = []
        value["lifecycle_history_sha256"] = compute_lifecycle_history_digest([])
        self.assertEqual(value["record_sha256"], compute_record_digest(value["record"]))

    def test_history_digest_preserves_event_order(self):
        first = {"event_id": "a"}
        second = {"event_id": "b"}
        self.assertNotEqual(compute_lifecycle_history_digest([first, second]), compute_lifecycle_history_digest([second, first]))

    def test_event_digest_is_deterministic(self):
        event = {"event_id": "evt-1", "new_state": "SUBMITTED"}
        self.assertEqual(compute_lifecycle_event_digest(event), compute_lifecycle_event_digest(copy.deepcopy(event)))

    def test_evidence_set_requires_sorted_unique_hashes(self):
        values = ["a" * 64, "b" * 64]
        self.assertEqual(compute_evidence_set_digest(values), compute_evidence_set_digest(values[:]))
        expect_code(self, "CANONICAL.ARRAY_ORDER_MISMATCH", compute_evidence_set_digest, list(reversed(values)))

    def test_evidence_set_rejects_duplicate_hashes(self):
        values = ["a" * 64, "a" * 64]
        expect_code(self, "LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", compute_evidence_set_digest, values)

class DecodeSemanticTests(unittest.TestCase):
    def make_valid(self):
        value = draft()
        record = value["record"]
        record["input"]["bytes_hex"] = "90"
        record["input"]["byte_length"] = 1
        record["input"]["bytes_sha256"] = hashlib.sha256(b"\x90").hexdigest()
        result = record["decode_result"]
        result.update({
            "input_completeness": "COMPLETE",
            "architectural_validity": "VALID",
            "decoder_support": "SUPPORTED",
            "feature_eligibility": "NOT_REQUIRED",
            "feature_requirement_result": "NOT_APPLICABLE",
            "candidate_extent": {"state": "DETERMINED", "length": 1, "bytes_hex": "90"},
            "bytes_examined": 1,
            "instruction_length": 1,
            "instruction_bytes_hex": "90",
            "next_decode_address": {
                "state": "COMPUTED",
                "value": "0000000000000001",
                "canonicality_state": "NOT_EVALUATED",
            },
        })
        return seal(value)

    def test_valid_complete_instruction_passes(self):
        self.assertTrue(validate_semantics(self.make_valid()).passed)

    def test_input_byte_length_mismatch(self):
        value = self.make_valid()
        value["record"]["input"]["byte_length"] = 2
        seal(value)
        expect_code(self, "BYTES.LENGTH_MISMATCH", validate_semantics, value)

    def test_input_hash_mismatch(self):
        value = self.make_valid()
        value["record"]["input"]["bytes_sha256"] = "0" * 64
        seal(value)
        expect_code(self, "PROVENANCE.SPAN_HASH_MISMATCH", validate_semantics, value)

    def test_examined_prefix_cannot_exceed_supplied_bytes(self):
        value = self.make_valid()
        value["record"]["decode_result"]["bytes_examined"] = 2
        seal(value)
        expect_code(self, "BYTES.EXAMINED_OUT_OF_RANGE", validate_semantics, value)

    def test_valid_requires_instruction_length(self):
        value = self.make_valid()
        del value["record"]["decode_result"]["instruction_length"]
        seal(value)
        expect_code(self, "RESULT.INSTRUCTION_LENGTH_MISMATCH", validate_semantics, value)

    def test_valid_length_must_equal_extent(self):
        value = self.make_valid()
        value["record"]["decode_result"]["instruction_length"] = 2
        seal(value)
        expect_code(self, "RESULT.INSTRUCTION_LENGTH_MISMATCH", validate_semantics, value)

    def test_instruction_bytes_must_equal_input_prefix(self):
        value = self.make_valid()
        value["record"]["decode_result"]["instruction_bytes_hex"] = "cc"
        seal(value)
        expect_code(self, "BYTES.LENGTH_MISMATCH", validate_semantics, value)

    def test_valid_requires_next_address(self):
        value = self.make_valid()
        del value["record"]["decode_result"]["next_decode_address"]
        seal(value)
        expect_code(self, "RESULT.NEXT_ADDRESS_MISMATCH", validate_semantics, value)

    def test_next_address_exact_sum(self):
        value = self.make_valid()
        value["record"]["decode_result"]["next_decode_address"]["value"] = "0000000000000002"
        seal(value)
        expect_code(self, "RESULT.NEXT_ADDRESS_MISMATCH", validate_semantics, value)

    def test_next_address_overflow_has_no_wrapped_value(self):
        value = self.make_valid()
        value["record"]["input"]["instruction_address"]["value"] = "ffffffffffffffff"
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "OVERFLOW",
            "canonicality_state": "NOT_EVALUATED",
        }
        value["record"]["decode_result"]["reason_codes"] = ["ADDRESS.U64_OVERFLOW"]
        seal(value)
        self.assertTrue(validate_semantics(value).passed)

    def test_next_address_wrapped_value_rejected(self):
        value = self.make_valid()
        value["record"]["input"]["instruction_address"]["value"] = "ffffffffffffffff"
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "COMPUTED",
            "value": "0000000000000000",
            "canonicality_state": "NOT_EVALUATED",
        }
        seal(value)
        expect_code(self, "ADDRESS.U64_OVERFLOW", validate_semantics, value)

    def test_rva_sequential_address_uses_u32_width(self):
        value = self.make_valid()
        value["record"]["input"]["instruction_address"]["address_kind"] = "RVA"
        value["record"]["input"]["instruction_address"]["value"] = "fffffffe"
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "COMPUTED",
            "value": "ffffffff",
            "canonicality_state": "NOT_APPLICABLE",
        }
        seal(value)
        self.assertTrue(validate_semantics(value).passed)

    def test_rva_sequential_overflow_rejected(self):
        value = self.make_valid()
        value["record"]["input"]["instruction_address"]["address_kind"] = "RVA"
        value["record"]["input"]["instruction_address"]["value"] = "ffffffff"
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "OVERFLOW",
            "canonicality_state": "NOT_APPLICABLE",
        }
        value["record"]["decode_result"]["reason_codes"] = ["ADDRESS.U64_OVERFLOW"]
        seal(value)
        self.assertTrue(validate_semantics(value).passed)

    def test_invalid_record_cannot_emit_next_address(self):
        value = self.make_valid()
        result = value["record"]["decode_result"]
        result["architectural_validity"] = "INVALID"
        result["decoder_support"] = "NOT_APPLICABLE"
        result["feature_eligibility"] = "NOT_APPLICABLE"
        result.pop("instruction_length")
        result.pop("instruction_bytes_hex")
        result["next_decode_address"] = {"state": "NOT_EVALUATED", "canonicality_state": "NOT_EVALUATED"}
        seal(value)
        expect_code(self, "RESULT.NEXT_ADDRESS_NOT_ALLOWED", validate_semantics, value)

    def test_truncated_status_dimensions_are_enforced(self):
        value = draft()
        value["record"]["decode_result"]["decoder_support"] = "SUPPORTED"
        seal(value)
        expect_code(self, "RESULT.INSTRUCTION_LENGTH_MISMATCH", validate_semantics, value)

    def test_unknown_reason_code_rejected(self):
        value = self.make_valid()
        value["record"]["decode_result"]["reason_codes"] = ["MADE.UP.CODE"]
        seal(value)
        expect_code(self, "CONTRACT.REASON_CODE_UNKNOWN", validate_semantics, value)

    def test_reason_codes_must_be_sorted(self):
        value = self.make_valid()
        value["record"]["decode_result"]["reason_codes"] = ["BYTES.LENGTH_MISMATCH", "ADDRESS.U64_OVERFLOW"]
        seal(value)
        expect_code(self, "CANONICAL.ARRAY_ORDER_MISMATCH", validate_semantics, value)

    def test_canonicality_requires_profile_and_evidence(self):
        value = self.make_valid()
        value["record"]["decode_result"]["next_decode_address"]["canonicality_state"] = "CANONICAL"
        seal(value)
        expect_code(self, "ADDRESS.CANONICALITY_UNKNOWN", validate_semantics, value)

class FeatureSemanticTests(unittest.TestCase):
    def make_intel_profile(self, feature_state="PRESENT", feature_expression=None, state_eligibility="NOT_REQUIRED"):
        value = DecodeSemanticTests().make_valid()
        record = value["record"]
        architecture_id = "x86.amd64.intel"
        record["input"]["architecture_profile_id"] = architecture_id
        record["architecture_context"].update({
            "architecture_profile_id": architecture_id,
            "architecture_profile_revision": "1",
            "vendor_class": "INTEL",
            "vendor_applicability": "APPLICABLE",
            "source_manifest_ids": ["intel.sdm"],
        })
        cpu = record["cpu_profile"]
        cpu.update({
            "profile_id": "cpu0.profile",
            "profile_revision": "1",
            "profile_kind": "OBSERVED_LOGICAL_PROCESSOR",
            "architecture_profile_id": architecture_id,
            "vendor_class": "INTEL",
            "vendor_id_raw": {
                "vendor_string": "GenuineIntel",
                "leaf0_output_eax": "0000000d",
                "output_ebx": "756e6547",
                "output_edx": "49656e69",
                "output_ecx": "6c65746e",
            },
            "capture_scope": {
                "scope_kind": "LOGICAL_PROCESSOR",
                "scope_id": "cpu0",
                "member_scope_ids": [],
                "capture_source_id": "capture.cpuid",
            },
            "cpuid_capture_status": "CAPTURED",
            "cpuid_evidence": [
                {
                    "query_id": "q.leaf0", "processor_scope_id": "cpu0",
                    "input_eax_leaf": "00000000", "input_ecx_subleaf": "00000000",
                    "output_eax": "0000000d", "output_ebx": "756e6547",
                    "output_edx": "49656e69", "output_ecx": "6c65746e",
                    "query_status": "VALID", "validity_rule_id": "CPUID.LEAF0",
                    "capture_source_id": "capture.cpuid", "capture_timestamp": "2026-12-02T00:00:00.000Z",
                },
                {
                    "query_id": "q.avx", "processor_scope_id": "cpu0",
                    "input_eax_leaf": "00000001", "input_ecx_subleaf": "00000000",
                    "output_eax": "00000000", "output_ebx": "00000000",
                    "output_edx": "00000000", "output_ecx": "00000001" if feature_state == "PRESENT" else "00000000",
                    "query_status": "VALID", "validity_rule_id": "CPUID.LEAF1",
                    "capture_source_id": "capture.cpuid", "capture_timestamp": "2026-12-02T00:00:00.000Z",
                },
            ],
            "feature_facts": [{
                "feature_id": "intel.avx", "vendor_scope": "INTEL",
                "architecture_profile_id": architecture_id,
                "mapping_rule_id": "intel.avx.leaf1.ecx0", "mapping_revision": "1",
                "state": feature_state, "evidence_record_ids": ["q.avx"],
                "reason_code": "FEATURE.FACT_CAPTURED",
                "documentation_reference_id": "intel.sdm",
            }],
            "state_context": {
                "state_context_id": "state.cpu0",
                "state_context_eligibility": state_eligibility,
                "facts": [{
                    "state_fact_id": "xcr0.avx",
                    "state": "ABSENT",
                    "evidence_record_ids": ["state.capture"],
                    "reason_code": "STATE.XCR0_DISABLED",
                }] if state_eligibility == "NOT_ENABLED" else [],
                "capture_scope_id": "cpu0",
            },
            "source_manifest": ["intel.sdm"],
        })
        record["decode_result"].update({
            "vendor_applicability": "APPLICABLE",
            "feature_requirement_expression": feature_expression or {"operator": "FEATURE", "feature_id": "intel.avx"},
            "feature_requirement_result": "TRUE" if feature_state == "PRESENT" else "FALSE" if feature_state == "ABSENT" else "UNKNOWN",
            "feature_eligibility": "AVAILABLE" if feature_state == "PRESENT" else "UNAVAILABLE" if feature_state == "ABSENT" else "UNKNOWN",
            "state_context_eligibility": state_eligibility,
        })
        return seal(value)

    def mapping(self):
        return {
            "intel.avx.leaf1.ecx0": {
                "mapping_revision": "1", "vendor_scope": "INTEL",
                "architecture_profile_id": "x86.amd64.intel",
                "documentation_reference_id": "intel.sdm",
                "leaf": "00000001", "subleaf": "00000000",
                "register": "ecx", "mask": "00000001",
                "present_when_set": True,
            }
        }

    def test_reference_profile_cannot_claim_present(self):
        value = draft()
        cpu = value["record"]["cpu_profile"]
        cpu["feature_facts"] = [{
            "feature_id": "intel.avx", "vendor_scope": "INTEL",
            "architecture_profile_id": cpu["architecture_profile_id"],
            "mapping_rule_id": "intel.avx", "mapping_revision": "1",
            "state": "PRESENT", "evidence_record_ids": ["q"],
            "reason_code": "FEATURE.PRESENT", "documentation_reference_id": "intel.sdm",
        }]
        seal(value)
        expect_code(self, "FEATURE.PROFILE_EVIDENCE_INCOMPLETE", validate_semantics, value)

    def test_profile_architecture_identity_must_match(self):
        value = self.make_intel_profile()
        value["record"]["cpu_profile"]["architecture_profile_id"] = "x86.amd64.other"
        seal(value)
        expect_code(self, "FEATURE.PROFILE_SCOPE_MISMATCH", validate_semantics, value, ValidationContext(feature_mappings=self.mapping()))

    def test_vendor_string_is_reconstructed_from_registers(self):
        value = self.make_intel_profile()
        value["record"]["cpu_profile"]["vendor_id_raw"]["vendor_string"] = "AuthenticAMD"
        seal(value)
        expect_code(self, "FEATURE.VENDOR_ID_MISMATCH", validate_semantics, value, ValidationContext(feature_mappings=self.mapping()))

    def test_cpuid_mapping_confirms_present_feature(self):
        value = self.make_intel_profile()
        report = validate_semantics(value, ValidationContext(feature_mappings=self.mapping()))
        self.assertTrue(report.passed)

    def test_cpuid_mapping_confirms_absent_feature(self):
        value = self.make_intel_profile("ABSENT")
        report = validate_semantics(value, ValidationContext(feature_mappings=self.mapping()))
        self.assertTrue(report.passed)

    def test_present_fact_requires_resolved_mapping_for_full_validation(self):
        value = self.make_intel_profile()
        report = validate_semantics(value)
        self.assertIn("FEATURE.MAPPING_RULES_NOT_RESOLVED", report.deferred_checks)

    def test_vm_guest_cannot_use_host_scoped_cpuid(self):
        value = self.make_intel_profile()
        cpu = value["record"]["cpu_profile"]
        cpu["profile_kind"] = "VM_GUEST_VIEW"
        cpu["capture_scope"] = {"scope_kind": "VM_GUEST", "scope_id": "guest0", "capture_source_id": "capture.guest"}
        seal(value)
        expect_code(self, "FEATURE.CPUID_SCOPE_MISMATCH", validate_semantics, value, ValidationContext(feature_mappings=self.mapping()))

    def test_processor_set_present_requires_every_member(self):
        value = self.make_intel_profile()
        cpu = value["record"]["cpu_profile"]
        cpu["profile_kind"] = "PROCESSOR_SET"
        cpu["capture_scope"] = {"scope_kind": "PROCESSOR_SET", "scope_id": "set0", "member_scope_ids": ["cpu0", "cpu1"]}
        seal(value)
        expect_code(self, "FEATURE.PROFILE_EVIDENCE_INCOMPLETE", validate_semantics, value, ValidationContext(feature_mappings=self.mapping()))

    def test_feature_expression_all_of_three_valued(self):
        facts = {"a": {"state": "PRESENT"}, "b": {"state": "UNKNOWN"}}
        self.assertEqual(evaluate_feature_expression({"operator": "ALL_OF", "children": [
            {"operator": "FEATURE", "feature_id": "a"}, {"operator": "FEATURE", "feature_id": "b"},
        ]}, facts), "UNKNOWN")

    def test_feature_expression_any_of_short_circuits_true(self):
        facts = {"a": {"state": "PRESENT"}, "b": {"state": "UNKNOWN"}}
        self.assertEqual(evaluate_feature_expression({"operator": "ANY_OF", "children": [
            {"operator": "FEATURE", "feature_id": "a"}, {"operator": "FEATURE", "feature_id": "b"},
        ]}, facts), "TRUE")

    def test_feature_expression_at_least_threshold(self):
        facts = {"a": {"state": "PRESENT"}, "b": {"state": "UNKNOWN"}, "c": {"state": "ABSENT"}}
        expression = {"operator": "AT_LEAST", "threshold": 2, "children": [
            {"operator": "FEATURE", "feature_id": "a"},
            {"operator": "FEATURE", "feature_id": "b"},
            {"operator": "FEATURE", "feature_id": "c"},
        ]}
        self.assertEqual(evaluate_feature_expression(expression, facts), "UNKNOWN")

    def test_feature_expression_invalid_threshold_rejected(self):
        expression = {"operator": "AT_LEAST", "threshold": 4, "children": [{"operator": "FEATURE", "feature_id": "a"}]}
        expect_code(self, "FEATURE.INVALID_THRESHOLD", evaluate_feature_expression, expression, {"a": {"state": "PRESENT"}})

    def test_version_at_least_compares_numeric_components(self):
        facts = {"intel.avx10": {"state": "PRESENT", "feature_version": "2.1"}}
        expression = {"operator": "VERSION_AT_LEAST", "feature_id": "intel.avx10", "minimum_version": "2.0"}
        self.assertEqual(evaluate_feature_expression(expression, facts), "TRUE")

    def test_hardware_available_does_not_imply_os_state_ready(self):
        value = self.make_intel_profile("PRESENT", state_eligibility="NOT_ENABLED")
        context = ValidationContext(feature_mappings=self.mapping(), state_evidence={"state.capture": {"processor_scope_id": "cpu0"}})
        report = validate_semantics(value, context)
        self.assertTrue(report.passed)
        self.assertEqual(value["record"]["decode_result"]["feature_eligibility"], "AVAILABLE")
        self.assertEqual(value["record"]["decode_result"]["state_context_eligibility"], "NOT_ENABLED")

    def test_state_context_scope_must_match_cpu_scope(self):
        value = self.make_intel_profile()
        value["record"]["cpu_profile"]["state_context"]["capture_scope_id"] = "cpu1"
        seal(value)
        expect_code(self, "FEATURE.PROFILE_SCOPE_MISMATCH", validate_semantics, value, ValidationContext(feature_mappings=self.mapping()))


class LifecycleSemanticTests(unittest.TestCase):
    def make_event_record(self, state="SUBMITTED", actor_role="AUTHOR"):
        value = draft()
        record = value["record"]
        event = {
            "event_id": "event-1",
            "record_id": record["record_id"],
            "record_revision": record["record_revision"],
            "record_sha256": "0" * 64,
            "new_state": state,
            "actor_identity": "owner.local",
            "actor_role": actor_role,
            "timestamp": "2026-12-02T00:00:00.000Z",
            "rationale": "test lifecycle transition",
            "evidence_sha256s": [],
            "evidence_set_sha256": compute_evidence_set_digest([]),
        }
        record["lifecycle_status"] = state
        value["lifecycle_history"] = [event]
        seal(value)
        event["record_sha256"] = value["record_sha256"]
        seal(value)
        return value

    def test_owner_accepted_without_event_rejected(self):
        value = draft()
        value["record"]["lifecycle_status"] = "OWNER_ACCEPTED"
        seal(value)
        expect_code(self, "LIFECYCLE.OWNER_EVENT_MISSING", validate_semantics, value)

    def test_latest_event_must_match_record_state(self):
        value = self.make_event_record("SUBMITTED")
        value["record"]["lifecycle_status"] = "DRAFT"
        seal(value)
        value["lifecycle_history"][0]["record_sha256"] = value["record_sha256"]
        seal(value)
        expect_code(self, "LIFECYCLE.EVENT_CHAIN_MISMATCH", validate_semantics, value)

    def test_current_event_must_bind_record_digest(self):
        value = self.make_event_record("SUBMITTED")
        value["lifecycle_history"][0]["record_sha256"] = "0" * 64
        seal(value)
        expect_code(self, "LIFECYCLE.OWNER_EVENT_REVISION_MISMATCH", validate_semantics, value)

    def test_owner_acceptance_requires_owner_actor_and_qualified_state(self):
        value = draft()
        record = value["record"]
        record["lifecycle_status"] = "OWNER_ACCEPTED"
        record["qualification"]["status"] = "PASS"
        record_digest = compute_record_digest(record)
        states = [
            ("SUBMITTED", "AUTHOR"),
            ("TECHNICALLY_REVIEWED", "TECHNICAL_REVIEWER"),
            ("QUALIFIED", "AUTOMATION"),
            ("OWNER_ACCEPTED", "AUTHOR"),
        ]
        history = []
        prior_state = None
        for index, (new_state, actor_role) in enumerate(states):
            event = {
                "event_id": f"event-{index}",
                "record_id": record["record_id"],
                "record_revision": record["record_revision"],
                "record_sha256": record_digest,
                "new_state": new_state,
                "actor_identity": "owner.local",
                "actor_role": actor_role,
                "timestamp": f"2026-12-02T00:00:0{index}.000Z",
                "rationale": "test lifecycle transition",
                "evidence_sha256s": [],
                "evidence_set_sha256": compute_evidence_set_digest([]),
            }
            event["prior_state"] = "DRAFT" if prior_state is None else prior_state
            if history:
                event["previous_event_sha256"] = compute_lifecycle_event_digest(history[-1])
            history.append(event)
            prior_state = new_state
        value["lifecycle_history"] = history
        seal(value)
        expect_code(self, "LIFECYCLE.OWNER_EVENT_MISSING", validate_semantics, value)

    def test_history_hash_is_independent_of_record_hash(self):
        value = draft()
        value["lifecycle_history"] = [{"event_id": "genesis"}]
        value["lifecycle_history_sha256"] = compute_lifecycle_history_digest(value["lifecycle_history"])
        self.assertEqual(value["record_sha256"], compute_record_digest(value["record"]))
