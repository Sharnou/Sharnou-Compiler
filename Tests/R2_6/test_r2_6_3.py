"""R2.6.3.0/.1 semantic validation tests."""
from __future__ import annotations

import copy
import hashlib
import json
import unittest
from pathlib import Path

from Tools.R2_6.contract import ContractValidationError, load_schema, compute_record_digest, parse_strict_json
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


class QualificationEvidenceTests(unittest.TestCase):
    def make_pass_claim(self):
        value = draft()
        qualification = value["record"]["qualification"]
        qualification.update({
            "status": "PASS",
            "test_suite_id": "R2.6-CONTRACT",
            "test_suite_version": "1",
            "test_suite_sha256": "a" * 64,
            "source_repository": "Sharnou/Sharnou-Compiler",
            "source_commit": "b" * 40,
            "workflow_path": ".github/workflows/stage7a-control-flow.yml",
            "workflow_blob_sha": "c" * 40,
            "workflow_run_id": "1001",
            "run_attempt": 1,
            "job_id": "2002",
            "head_sha": "b" * 40,
            "runner_os": "Windows Server 2025",
            "runner_image": "windows-2025",
            "runner_architecture": "X64",
            "command": "python -I -S Tests/Test-R2.6.py",
            "step_conclusions": [{
                "step_name": "R2-6-CONTRACT",
                "conclusion": "SUCCESS",
                "expected_count": 110,
                "actual_count": 110,
            }],
            "result_artifacts": [],
        })
        return seal(value)

    def make_ci_context(self, value=None):
        if value is None:
            value = self.make_pass_claim()
        q = value["record"]["qualification"]
        evidence = {
            "repository": q["source_repository"],
            "source_commit": q["source_commit"],
            "workflow_path": q["workflow_path"],
            "workflow_blob_sha": q["workflow_blob_sha"],
            "run_id": q["workflow_run_id"],
            "run_attempt": q["run_attempt"],
            "job_id": q["job_id"],
            "head_sha": q["head_sha"],
            "runner_os": q["runner_os"],
            "runner_image": q["runner_image"],
            "runner_architecture": q["runner_architecture"],
            "command": q["command"],
            "test_suite_id": q["test_suite_id"],
            "test_suite_version": q["test_suite_version"],
            "test_suite_sha256": q["test_suite_sha256"],
            "run_conclusion": "SUCCESS",
            "step_conclusions": copy.deepcopy(q["step_conclusions"]),
            "result_artifacts": copy.deepcopy(q["result_artifacts"]),
            "evidence_sha256s": [q["test_suite_sha256"]],
        }
        return ValidationContext(ci_evidence={q["workflow_run_id"]: evidence})

    def test_pass_claim_without_ci_context_is_deferred_not_passed(self):
        report = validate_semantics(self.make_pass_claim())
        self.assertFalse(report.passed)
        self.assertIn("EVIDENCE.CONTEXT_MISSING", report.deferred_checks)

    def test_exact_ci_context_qualifies_pass_claim(self):
        value = self.make_pass_claim()
        report = validate_semantics(value, self.make_ci_context(value))
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())

    def test_ci_head_mismatch_rejected(self):
        value = self.make_pass_claim()
        context = self.make_ci_context(value)
        evidence = dict(context.ci_evidence["1001"])
        evidence["head_sha"] = "d" * 40
        context = ValidationContext(ci_evidence={"1001": evidence})
        expect_code(self, "EVIDENCE.EXACT_HEAD_MISMATCH", validate_semantics, value, context)

    def test_ci_workflow_blob_mismatch_rejected(self):
        value = self.make_pass_claim()
        context = self.make_ci_context(value)
        evidence = dict(context.ci_evidence["1001"])
        evidence["workflow_blob_sha"] = "d" * 40
        context = ValidationContext(ci_evidence={"1001": evidence})
        expect_code(self, "EVIDENCE.EXACT_HEAD_MISMATCH", validate_semantics, value, context)

    def test_ci_run_failure_rejected(self):
        value = self.make_pass_claim()
        context = self.make_ci_context(value)
        evidence = dict(context.ci_evidence["1001"])
        evidence["run_conclusion"] = "FAILURE"
        context = ValidationContext(ci_evidence={"1001": evidence})
        expect_code(self, "EVIDENCE.TEST_STEP_NOT_PASSED", validate_semantics, value, context)

    def test_ci_required_step_failure_or_count_mismatch_rejected(self):
        value = self.make_pass_claim()
        step = value["record"]["qualification"]["step_conclusions"][0]
        step["conclusion"] = "FAILURE"
        step["actual_count"] = 109
        seal(value)
        context = self.make_ci_context(value)
        expect_code(self, "EVIDENCE.TEST_STEP_NOT_PASSED", validate_semantics, value, context)

    def test_ci_result_artifact_mismatch_rejected(self):
        value = self.make_pass_claim()
        context = self.make_ci_context(value)
        evidence = dict(context.ci_evidence["1001"])
        evidence["result_artifacts"] = [{
            "artifact_id": "results",
            "artifact_role": "CI_RESULTS",
            "sha256": "d" * 64,
            "byte_length": 1,
            "media_type": "application/octet-stream",
        }]
        context = ValidationContext(ci_evidence={"1001": evidence})
        expect_code(self, "EVIDENCE.EXACT_HEAD_MISMATCH", validate_semantics, value, context)

    def make_owner_accepted(self):
        value = self.make_pass_claim()
        record = value["record"]
        record["record_revision"] = "r4"
        record["lifecycle_status"] = "OWNER_ACCEPTED"
        seal(value)
        current_digest = value["record_sha256"]
        context = self.make_ci_context(value)
        ci = context.ci_evidence["1001"]
        hashes = ci["evidence_sha256s"]
        states = [
            ("r1", "SUBMITTED", "DRAFT", "AUTHOR", "1" * 64),
            ("r2", "TECHNICALLY_REVIEWED", "SUBMITTED", "TECHNICAL_REVIEWER", "2" * 64),
            ("r3", "QUALIFIED", "TECHNICALLY_REVIEWED", "AUTOMATION", "3" * 64),
            ("r4", "OWNER_ACCEPTED", "QUALIFIED", "OWNER", current_digest),
        ]
        history = []
        for index, (revision, new_state, prior_state, role, digest) in enumerate(states):
            event = {
                "event_id": f"event-{index}",
                "record_id": record["record_id"],
                "record_revision": revision,
                "record_sha256": digest,
                "prior_state": prior_state,
                "new_state": new_state,
                "actor_identity": "owner.local",
                "actor_role": role,
                "timestamp": f"2026-12-02T00:00:0{index}.000Z",
                "rationale": "exact evidence lifecycle test",
                "evidence_sha256s": hashes if new_state == "OWNER_ACCEPTED" else [],
                "evidence_set_sha256": compute_evidence_set_digest(hashes if new_state == "OWNER_ACCEPTED" else []),
            }
            if history:
                event["previous_event_sha256"] = compute_lifecycle_event_digest(history[-1])
            history.append(event)
        value["lifecycle_history"] = history
        seal(value)
        catalog = {
            (record["record_id"], "r1"): "1" * 64,
            (record["record_id"], "r2"): "2" * 64,
            (record["record_id"], "r3"): "3" * 64,
        }
        return value, ValidationContext(
            record_catalog=catalog,
            ci_evidence=context.ci_evidence,
        )

    def test_owner_acceptance_binds_exact_ci_evidence_set(self):
        value, context = self.make_owner_accepted()
        report = validate_semantics(value, context)
        self.assertTrue(report.passed)

    def test_owner_acceptance_rejects_different_ci_evidence_set(self):
        value, context = self.make_owner_accepted()
        value["lifecycle_history"][-1]["evidence_sha256s"] = ["e" * 64]
        value["lifecycle_history"][-1]["evidence_set_sha256"] = compute_evidence_set_digest(["e" * 64])
        seal(value)
        expect_code(self, "LIFECYCLE.EVIDENCE_SCOPE_MISMATCH", validate_semantics, value, context)

    def test_mutated_event_chain_rejected_after_history_rehash(self):
        value, context = self.make_owner_accepted()
        value["lifecycle_history"][1]["rationale"] = "tampered historical event"
        seal(value)
        expect_code(self, "LIFECYCLE.HISTORY_MUTATED", validate_semantics, value, context)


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
        for artifact in record["provenance"]["artifacts"]:
            if artifact["artifact_role"] == "INPUT_BYTES":
                artifact["sha256"] = record["input"]["bytes_sha256"]
                artifact["byte_length"] = record["input"]["byte_length"]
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


class ProvenanceSemanticTests(unittest.TestCase):
    def make_pe_record(self):
        value = DecodeSemanticTests().make_valid()
        record = value["record"]
        image = bytearray(0x400)
        image[0x200] = 0x90
        image = bytes(image)
        image_sha = hashlib.sha256(image).hexdigest()
        input_bytes = b"\x90"
        record["input"]["instruction_address"]["address_kind"] = "RVA"
        record["input"]["instruction_address"]["value"] = "00001000"
        record["decode_result"]["next_decode_address"] = {"state": "COMPUTED", "value": "00001001", "canonicality_state": "NOT_APPLICABLE"}
        record["input"]["bytes_hex"] = "90"
        record["input"]["byte_length"] = 1
        record["input"]["bytes_sha256"] = hashlib.sha256(input_bytes).hexdigest()
        record["provenance"]["origin_kind"] = "BINARY_EXTRACTED"
        record["provenance"]["artifacts"] = [
            {"artifact_id": "input.bytes", "artifact_role": "INPUT_BYTES", "sha256": hashlib.sha256(input_bytes).hexdigest(), "byte_length": 1, "media_type": "application/octet-stream"},
            {"artifact_id": "source.image", "artifact_role": "SOURCE_IMAGE", "sha256": image_sha, "byte_length": len(image), "media_type": "application/octet-stream", "immutable_locator": "sha256:" + image_sha},
        ]
        record["provenance"]["pe_location"] = {
            "applicability": "APPLICABLE",
            "source_image_sha256": image_sha,
            "source_file_length": len(image),
            "machine": "IMAGE_FILE_MACHINE_AMD64",
            "optional_header_magic": "PE32_PLUS",
            "file_alignment": "00000200",
            "section_alignment": "00001000",
            "image_base": "0000000140000000",
            "size_of_headers": "00000200",
            "size_of_image": "00002000",
            "sections": [{
                "section_header_index": 0,
                "name_raw_hex": "2e74657874000000",
                "name_display": ".text",
                "virtual_address": "00001000",
                "virtual_size": "00000100",
                "pointer_to_raw_data": "00000200",
                "size_of_raw_data": "00000200",
                "characteristics": "60000020",
            }],
            "rva": "00001000",
            "file_offset": "0000000000000200",
            "va": "0000000140001000",
            "unwind_evidence": [],
        }
        return seal(value), image_sha, image

    def test_unique_section_mapping_and_exact_span_pass(self):
        value, image_sha, image = self.make_pe_record()
        report = validate_semantics(value, ValidationContext(artifact_bytes={image_sha: image}))
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())

    def test_header_rva_mapping_passes(self):
        value, image_sha, image = self.make_pe_record()
        image = bytearray(image)
        image[0x100] = 0x90
        image = bytes(image)
        image_sha = hashlib.sha256(image).hexdigest()
        record = value["record"]
        record["input"]["instruction_address"]["value"] = "00000100"
        record["decode_result"]["next_decode_address"]["value"] = "00000101"
        record["provenance"]["artifacts"][1]["sha256"] = image_sha
        record["provenance"]["artifacts"][1]["byte_length"] = len(image)
        record["provenance"]["artifacts"][1]["immutable_locator"] = "sha256:" + image_sha
        pe = record["provenance"]["pe_location"]
        pe.update({"source_image_sha256": image_sha, "rva": "00000100", "file_offset": "0000000000000100", "va": "0000000140000100"})
        record["input"]["bytes_hex"] = "90"
        seal(value)
        self.assertTrue(validate_semantics(value, ValidationContext(artifact_bytes={image_sha: image})).passed)

    def test_virtual_zero_fill_is_not_file_backed(self):
        value, image_sha, image = self.make_pe_record()
        pe = value["record"]["provenance"]["pe_location"]
        pe["sections"][0]["virtual_size"] = "00000300"
        pe["rva"] = "00001200"
        pe["file_offset"] = "0000000000000400"
        value["record"]["input"]["instruction_address"]["value"] = "00001200"
        value["record"]["decode_result"]["next_decode_address"]["value"] = "00001201"
        seal(value)
        expect_code(self, "PE.RVA_UNMAPPED", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image}))

    def test_overlapping_sections_are_ambiguous(self):
        value, image_sha, image = self.make_pe_record()
        section = copy.deepcopy(value["record"]["provenance"]["pe_location"]["sections"][0])
        section["section_header_index"] = 1
        section["pointer_to_raw_data"] = "00000200"
        value["record"]["provenance"]["pe_location"]["sections"].append(section)
        seal(value)
        expect_code(self, "PE.RVA_AMBIGUOUS", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image}))

    def test_source_span_bytes_must_match(self):
        value, image_sha, image = self.make_pe_record()
        changed = bytearray(image)
        changed[0x200] = 0xCC
        changed = bytes(changed)
        changed_sha = hashlib.sha256(changed).hexdigest()
        value["record"]["provenance"]["pe_location"]["source_image_sha256"] = changed_sha
        value["record"]["provenance"]["artifacts"][1]["sha256"] = changed_sha
        value["record"]["provenance"]["artifacts"][1]["immutable_locator"] = "sha256:" + changed_sha
        seal(value)
        expect_code(self, "PROVENANCE.SPAN_HASH_MISMATCH", validate_semantics, value, ValidationContext(artifact_bytes={changed_sha: changed}))

    def test_stored_file_offset_must_match_mapping(self):
        value, image_sha, image = self.make_pe_record()
        value["record"]["provenance"]["pe_location"]["file_offset"] = "0000000000000201"
        seal(value)
        expect_code(self, "PE.RVA_FILE_OFFSET_MISMATCH", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image}))

    def test_section_raw_range_must_fit_file(self):
        value, image_sha, image = self.make_pe_record()
        value["record"]["provenance"]["pe_location"]["sections"][0]["pointer_to_raw_data"] = "00000300"
        value["record"]["provenance"]["pe_location"]["sections"][0]["size_of_raw_data"] = "00000200"
        seal(value)
        expect_code(self, "PE.FILE_RANGE_OUT_OF_BOUNDS", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image}))

    def test_preferred_va_addition_overflow_rejected(self):
        value, image_sha, image = self.make_pe_record()
        value["record"]["provenance"]["pe_location"]["image_base"] = "fffffffffffff800"
        seal(value)
        expect_code(self, "PE.PREFERRED_VA_OVERFLOW", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image}))

    def test_missing_source_image_bytes_are_deferred_for_draft(self):
        value, image_sha, image = self.make_pe_record()
        report = validate_semantics(value)
        self.assertIn("PROVENANCE.ARTIFACT_BYTES_NOT_SUPPLIED", report.deferred_checks)

    def test_supplied_source_image_hash_is_recomputed(self):
        value, image_sha, image = self.make_pe_record()
        expect_code(self, "PROVENANCE.ARTIFACT_HASH_MISMATCH", validate_semantics, value, ValidationContext(artifact_bytes={image_sha: image + b"x"}))

    def test_git_object_format_length_is_enforced(self):
        value = draft()
        value["record"]["provenance"]["artifacts"][0]["git_identity"] = {
            "repository": "Sharnou/Sharnou-Compiler",
            "commit_id": "a" * 64, "tree_id": "b" * 40, "path": "src.c",
            "blob_id": "c" * 40, "object_format": "SHA1",
        }
        seal(value)
        expect_code(self, "PROVENANCE.IDENTITY_KIND_MISMATCH", validate_semantics, value)

    def test_transformation_missing_parent_rejected(self):
        value = draft()
        provenance = value["record"]["provenance"]
        child = {"artifact_id": "child", "artifact_role": "DERIVED", "sha256": "b" * 64, "byte_length": 1, "media_type": "application/octet-stream"}
        provenance["artifacts"].append(child)
        provenance["artifacts"].sort(key=lambda item: item["artifact_id"])
        provenance["transformations"] = [{
            "transformation_id": "t1", "version": "1", "parent_artifact_sha256s": ["a" * 64],
            "arguments": [], "environment": [], "child_artifact_sha256": "b" * 64,
            "child_byte_length": 1, "deterministic": True,
        }]
        seal(value)
        expect_code(self, "PROVENANCE.MISSING_PARENT", validate_semantics, value)

    def test_transformation_cycle_rejected(self):
        value = draft()
        provenance = value["record"]["provenance"]
        provenance["artifacts"].extend([
            {"artifact_id": "a", "artifact_role": "DERIVED", "sha256": "a" * 64, "byte_length": 1, "media_type": "application/octet-stream"},
            {"artifact_id": "b", "artifact_role": "DERIVED", "sha256": "b" * 64, "byte_length": 1, "media_type": "application/octet-stream"},
        ])
        provenance["artifacts"].sort(key=lambda item: item["artifact_id"])
        provenance["transformations"] = [
            {"transformation_id": "t1", "version": "1", "parent_artifact_sha256s": ["b" * 64], "arguments": [], "environment": [], "child_artifact_sha256": "a" * 64, "child_byte_length": 1, "deterministic": True},
            {"transformation_id": "t2", "version": "1", "parent_artifact_sha256s": ["a" * 64], "arguments": [], "environment": [], "child_artifact_sha256": "b" * 64, "child_byte_length": 1, "deterministic": True},
        ]
        seal(value)
        expect_code(self, "PROVENANCE.LINEAGE_CYCLE", validate_semantics, value)

    def test_transformed_origin_requires_transformation_record(self):
        value = draft()
        value["record"]["provenance"]["origin_kind"] = "TRANSFORMED"
        seal(value)
        expect_code(self, "PROVENANCE.LINEAGE_MISMATCH", validate_semantics, value)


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



class R2635InvariantGapRepairTests(unittest.TestCase):
    """Focused regression repairs identified by the CAN-001..CAN-045 audit."""

    def _relative_calculation(
        self,
        *,
        state="COMPUTED",
        base="0000000000000000",
        signed_displacement="32",
        encoded_displacement_hex="20",
        value=None,
    ):
        calculation = {
            "operation_kind": "RELATIVE_BRANCH_TARGET",
            "state": state,
            "base": base,
            "signed_displacement": signed_displacement,
            "encoded_displacement_hex": encoded_displacement_hex,
            "encoded_width_bits": 8,
            "canonicality_state": "NOT_EVALUATED",
        }
        if value is not None:
            calculation["value"] = value
        return calculation

    def _make_transformation_record(self):
        value = draft()
        provenance = value["record"]["provenance"]
        artifacts = []
        raw_by_hash = {}
        for artifact_id, role, raw_bytes in (
            ("source-a", "SOURCE", b"source-A"),
            ("source-b", "SOURCE", b"source-B"),
            ("child-c", "DERIVED", b"derived-C"),
        ):
            digest = hashlib.sha256(raw_bytes).hexdigest()
            raw_by_hash[digest] = raw_bytes
            artifacts.append({
                "artifact_id": artifact_id,
                "artifact_role": role,
                "sha256": digest,
                "byte_length": len(raw_bytes),
                "media_type": "application/octet-stream",
            })
        artifacts.sort(key=lambda item: item["artifact_id"])
        provenance["artifacts"].extend(artifacts)
        provenance["artifacts"].sort(key=lambda item: item["artifact_id"])
        parent_a = next(item["sha256"] for item in artifacts if item["artifact_id"] == "source-a")
        parent_b = next(item["sha256"] for item in artifacts if item["artifact_id"] == "source-b")
        child = next(item["sha256"] for item in artifacts if item["artifact_id"] == "child-c")
        provenance["origin_kind"] = "TRANSFORMED"
        provenance["transformations"] = [{
            "transformation_id": "transform-1",
            "version": "1",
            "parent_artifact_sha256s": [parent_a, parent_b],
            "arguments": [],
            "environment": [],
            "child_artifact_sha256": child,
            "child_byte_length": len(raw_by_hash[child]),
            "deterministic": True,
        }]
        seal(value)
        return value, ValidationContext(artifact_bytes=raw_by_hash), parent_a, parent_b, child

    def test_bytes_hex_rejects_prefix_or_uppercase(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["input"]["bytes_hex"] = "0X90"
        seal(value)
        expect_code(self, "BYTES.HEX_NON_CANONICAL", validate_record_bytes, raw(value), SCHEMA)

    def test_u64_hex_width_is_exact(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["input"]["instruction_address"]["value"] = "000000000000000"
        seal(value)
        expect_code(self, "CANONICAL.NON_CANONICAL_INTEGER", validate_record_bytes, raw(value), SCHEMA)

    def test_u32_hex_width_is_exact(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["input"]["instruction_address"]["address_kind"] = "RVA"
        value["record"]["input"]["instruction_address"]["value"] = "0000100"
        seal(value)
        expect_code(self, "CANONICAL.NON_CANONICAL_INTEGER", validate_record_bytes, raw(value), SCHEMA)

    def test_input_sha256_must_be_canonical_lowercase(self):
        value = DecodeSemanticTests().make_valid()
        digest = value["record"]["input"]["bytes_sha256"]
        value["record"]["input"]["bytes_sha256"] = "A" + digest[1:]
        seal(value)
        expect_code(self, "CANONICAL.INVALID_HASH", validate_record_bytes, raw(value), SCHEMA)

    def test_record_sha256_must_be_canonical_lowercase(self):
        value = draft()
        value["record_sha256"] = "A" * 64
        expect_code(self, "CANONICAL.INVALID_HASH", validate_record_bytes, raw(value), SCHEMA)

    def test_u64_address_json_number_rejected_before_schema(self):
        value = minimal_valid_record()
        value["record"]["input"]["instruction_address"]["value"] = 4096
        encoded = json.dumps(value, separators=(",", ":")).encode("utf-8")
        expect_code(self, "CANONICAL.NON_CANONICAL_INTEGER", validate_record_bytes, encoded, SCHEMA)

    def test_next_address_cannot_use_bytes_examined(self):
        value = DecodeSemanticTests().make_valid()
        source = value["record"]["input"]
        source["bytes_hex"] = "909090"
        source["byte_length"] = 3
        source["bytes_sha256"] = hashlib.sha256(bytes.fromhex("909090")).hexdigest()
        for artifact in value["record"]["provenance"]["artifacts"]:
            if artifact["artifact_role"] == "INPUT_BYTES":
                artifact["sha256"] = source["bytes_sha256"]
                artifact["byte_length"] = 3
        result = value["record"]["decode_result"]
        result["bytes_examined"] = 3
        result["next_decode_address"]["value"] = "0000000000000003"
        seal(value)
        expect_code(self, "RESULT.NEXT_ADDRESS_MISMATCH", validate_semantics, value)

    def test_relative_target_underflow_rejected(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["decode_result"]["address_calculations"] = [
            self._relative_calculation(
                base="0000000000000000",
                signed_displacement="-1",
                encoded_displacement_hex="ff",
                value="0000000000000000",
            )
        ]
        seal(value)
        expect_code(self, "ADDRESS.U64_UNDERFLOW", validate_semantics, value)

    def test_signed_displacement_decimal_is_canonical(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["decode_result"]["address_calculations"] = [
            self._relative_calculation(
                base="0000000000000001",
                signed_displacement="0007",
                encoded_displacement_hex="07",
                value="0000000000000008",
            )
        ]
        seal(value)
        expect_code(self, "CANONICAL.NON_CANONICAL_INTEGER", validate_semantics, value)

    def test_pending_relative_target_cannot_carry_wrapped_value(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["decode_result"]["address_calculations"] = [
            self._relative_calculation(
                state="ARCHITECTURAL_RULE_PENDING",
                value="0000000000000010",
            )
        ]
        seal(value)
        expect_code(self, "ADDRESS.ARCHITECTURAL_RULE_PENDING", validate_semantics, value)

    def test_relative_target_pending_without_value_is_preserved(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["decode_result"]["address_calculations"] = [
            self._relative_calculation(state="ARCHITECTURAL_RULE_PENDING")
        ]
        seal(value)
        self.assertTrue(validate_semantics(value).passed)

    def test_unknown_processor_member_cannot_be_promoted_available(self):
        value = FeatureSemanticTests().make_intel_profile()
        record = value["record"]
        cpu = record["cpu_profile"]
        cpu["profile_kind"] = "PROCESSOR_SET"
        cpu["capture_scope"] = {
            "scope_kind": "PROCESSOR_SET",
            "scope_id": "set0",
            "member_scope_ids": ["cpu0", "cpu1"],
            "capture_source_id": "capture.cpuid",
        }
        cpu["feature_facts"][0]["state"] = "UNKNOWN"
        cpu["state_context"]["capture_scope_id"] = "set0"
        # The original TRUE/AVAILABLE claim must not survive UNKNOWN set evidence.
        seal(value)
        expect_code(
            self,
            "FEATURE.REQUIREMENT_EVALUATION_CONTRADICTION",
            validate_semantics,
            value,
        )

    def test_missing_os_state_evidence_blocks_pass(self):
        helper = FeatureSemanticTests()
        value = helper.make_intel_profile("PRESENT", state_eligibility="NOT_ENABLED")
        context = ValidationContext(feature_mappings=helper.mapping())
        report = validate_semantics(value, context)
        self.assertFalse(report.passed)
        self.assertIn("FEATURE.OS_STATE_EVIDENCE_MISSING", report.deferred_checks)
        self.assertEqual(value["record"]["decode_result"]["feature_eligibility"], "AVAILABLE")
        self.assertEqual(value["record"]["decode_result"]["state_context_eligibility"], "NOT_ENABLED")

    def test_empty_all_of_expression_rejected(self):
        expect_code(
            self,
            "FEATURE.INVALID_EXPRESSION",
            evaluate_feature_expression,
            {"operator": "ALL_OF", "children": []},
            {},
        )

    def test_empty_any_of_expression_rejected(self):
        expect_code(
            self,
            "FEATURE.INVALID_EXPRESSION",
            evaluate_feature_expression,
            {"operator": "ANY_OF", "children": []},
            {},
        )

    def test_duplicate_feature_operands_rejected_by_semantic_evaluator(self):
        operand = {"operator": "FEATURE", "feature_id": "intel.avx"}
        expression = {
            "operator": "ALL_OF",
            "children": [operand, copy.deepcopy(operand)],
        }
        expect_code(
            self,
            "FEATURE.INVALID_EXPRESSION",
            evaluate_feature_expression,
            expression,
            {"intel.avx": {"state": "PRESENT"}},
        )

    def test_transformation_parent_order_mutation_rejected(self):
        value, context, _, _, _ = self._make_transformation_record()
        parents = value["record"]["provenance"]["transformations"][0]["parent_artifact_sha256s"]
        parents.reverse()
        # The old record digest must bind the original semantic parent ordering.
        expect_code(self, "CANONICAL.RECORD_DIGEST_MISMATCH", validate_record_bytes, raw(value), SCHEMA)

    def test_transformation_graph_with_resolved_parents_passes(self):
        value, context, _, _, _ = self._make_transformation_record()
        report = validate_semantics(value, context)
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())

    def test_duplicate_transformation_child_output_rejected(self):
        value, context, _, parent_b, _ = self._make_transformation_record()
        provenance = value["record"]["provenance"]
        duplicate = copy.deepcopy(provenance["transformations"][0])
        duplicate["transformation_id"] = "transform-2"
        duplicate["parent_artifact_sha256s"] = [parent_b]
        provenance["transformations"].append(duplicate)
        seal(value)
        expect_code(self, "PROVENANCE.LINEAGE_MISMATCH", validate_semantics, value, context)


    def test_vm_guest_with_guest_scoped_cpuid_is_accepted(self):
        helper = FeatureSemanticTests()
        value = helper.make_intel_profile()
        cpu = value["record"]["cpu_profile"]
        cpu["profile_kind"] = "VM_GUEST_VIEW"
        cpu["capture_scope"] = {
            "scope_kind": "VM_GUEST",
            "scope_id": "guest0",
            "capture_source_id": "capture.guest",
        }
        for query in cpu["cpuid_evidence"]:
            query["processor_scope_id"] = "guest0"
        cpu["state_context"]["capture_scope_id"] = "guest0"
        seal(value)
        report = validate_semantics(
            value,
            ValidationContext(feature_mappings=helper.mapping()),
        )
        self.assertTrue(report.passed)
        self.assertEqual(report.deferred_checks, ())


    def test_relative_branch_target_with_canonical_signed_displacement_passes(self):
        value = DecodeSemanticTests().make_valid()
        value["record"]["decode_result"]["address_calculations"] = [
            self._relative_calculation(
                base="0000000000000001",
                signed_displacement="7",
                encoded_displacement_hex="07",
                value="0000000000000008",
            )
        ]
        seal(value)
        self.assertTrue(validate_semantics(value).passed)

    def test_processor_set_all_members_present_is_available(self):
        helper = FeatureSemanticTests()
        value = helper.make_intel_profile()
        cpu = value["record"]["cpu_profile"]
        cpu["profile_kind"] = "PROCESSOR_SET"
        cpu["capture_scope"] = {
            "scope_kind": "PROCESSOR_SET",
            "scope_id": "set0",
            "member_scope_ids": ["cpu0", "cpu1"],
            "capture_source_id": "capture.cpuid",
        }
        cpu["state_context"]["capture_scope_id"] = "set0"
        second_member = copy.deepcopy(cpu["cpuid_evidence"])
        for query in second_member:
            query["query_id"] += ".cpu1"
            query["processor_scope_id"] = "cpu1"
        cpu["cpuid_evidence"].extend(second_member)
        cpu["feature_facts"][0]["evidence_record_ids"] = ["q.avx", "q.avx.cpu1"]
        seal(value)
        report = validate_semantics(
            value,
            ValidationContext(feature_mappings=helper.mapping()),
        )
        self.assertTrue(report.passed)
        self.assertEqual(value["record"]["decode_result"]["feature_requirement_result"], "TRUE")
        self.assertEqual(value["record"]["decode_result"]["feature_eligibility"], "AVAILABLE")
