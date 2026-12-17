import copy
import json
import unittest
from pathlib import Path

from contract_validator import (
    EXPECTED_REGISTERS,
    load_json_strict,
    validate_project_contract,
    validate_record,
    validate_request_result_pair,
)

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = load_json_strict(ROOT / "Schemas/NC3/processor-observation.schema.json")
PROC = {"group": 0, "number": 1}
REGS = {"EAX": 0, "EBX": 0, "ECX": 0, "EDX": 0}


def request():
    return {"kind": "CPUID_REQUEST", "leaf_eax": 7, "subleaf_ecx": 3,
            "processor": copy.deepcopy(PROC)}


def result():
    return {"kind": "CPUID_RESULT", "leaf_eax": 7, "subleaf_ecx": 3,
            "processor": copy.deepcopy(PROC), "status": "SUCCESS",
            "sequence_id": 1, "registers": copy.deepcopy(REGS)}


def feature():
    return {"kind": "FEATURE_STATE", "feature_id": "AVX",
            "cpuid_reported": "YES", "os_usable": "YES",
            "prerequisite_expression": "CPUID+XCR0+OS policy",
            "evidence_ids": ["cpuid:1:ecx:28", "xcr0:0"]}


def xgetbv():
    return {"kind": "XGETBV_STATE", "processor": copy.deepcopy(PROC),
            "cpuid1_status": "SUCCESS", "xsave": True, "osxsave": True,
            "status": "SUCCESS", "sequence_id": 2, "xcr0_value": 6}


def affinity():
    return {"kind": "AFFINITY_RECORD", "requested_processor": copy.deepcopy(PROC),
            "previous_affinity": {"group": 0, "mask": 3},
            "affinity_set_status": "SUCCESS",
            "current_processor_before": copy.deepcopy(PROC),
            "observed_query_count": 2,
            "current_processor_after": copy.deepcopy(PROC),
            "affinity_restore_status": "SUCCESS",
            "target_attribution_valid": True}


def snapshot():
    return {"kind": "PROCESSOR_SNAPSHOT", "status": "COMPLETE",
            "topology_before": [{"group": 0, "active_count": 2}],
            "topology_after": [{"group": 0, "active_count": 2}],
            "topology_changed": False,
            "expected_processors": [{"group": 0, "number": 0}, {"group": 0, "number": 1}],
            "affinity_records": [
                {"kind": "AFFINITY_RECORD", "requested_processor": {"group": 0, "number": 0},
                 "previous_affinity": {"group": 0, "mask": 3}, "affinity_set_status": "SUCCESS",
                 "current_processor_before": {"group": 0, "number": 0}, "observed_query_count": 2,
                 "current_processor_after": {"group": 0, "number": 0},
                 "affinity_restore_status": "SUCCESS", "target_attribution_valid": True},
                affinity()
            ],
            "missing_targets": [], "affinity_restore_failures": 0}


class NC3AContractTests(unittest.TestCase):
    def assertValid(self, value):
        self.assertEqual([], validate_record(value, SCHEMA))

    def assertInvalid(self, value):
        self.assertTrue(validate_record(value, SCHEMA), msg=repr(value))

    def test_contract_policy_is_fail_closed(self):
        self.assertEqual([], validate_project_contract(ROOT))

    def test_schema_requires_exact_register_order(self):
        self.assertEqual(list(EXPECTED_REGISTERS), ["EAX", "EBX", "ECX", "EDX"])

    def test_valid_request_preserves_nonzero_subleaf(self):
        item = request()
        self.assertValid(item)
        self.assertEqual(item["subleaf_ecx"], 3)

    def test_request_accepts_uint32_upper_bound(self):
        item = request()
        item["leaf_eax"] = 4294967295
        item["subleaf_ecx"] = 4294967295
        self.assertValid(item)

    def test_request_rejects_negative_leaf(self):
        item = request()
        item["leaf_eax"] = -1
        self.assertInvalid(item)

    def test_request_rejects_leaf_over_uint32(self):
        item = request()
        item["leaf_eax"] = 4294967296
        self.assertInvalid(item)

    def test_request_rejects_boolean_as_integer(self):
        item = request()
        item["subleaf_ecx"] = True
        self.assertInvalid(item)

    def test_request_rejects_missing_subleaf(self):
        item = request()
        del item["subleaf_ecx"]
        self.assertInvalid(item)

    def test_request_rejects_unknown_property(self):
        item = request()
        item["mask_subleaf"] = True
        self.assertInvalid(item)

    def test_success_result_has_four_registers(self):
        self.assertValid(result())

    def test_success_result_allows_actual_zero_tuple(self):
        self.assertValid(result())

    def test_success_result_rejects_missing_register(self):
        item = result()
        del item["registers"]["EDX"]
        self.assertInvalid(item)

    def test_success_result_rejects_partial_register_object(self):
        item = result()
        del item["registers"]["ECX"]
        self.assertInvalid(item)

    def test_success_result_rejects_register_value_over_uint32(self):
        item = result()
        item["registers"]["EAX"] = 4294967296
        self.assertInvalid(item)

    def test_failure_result_must_not_contain_registers(self):
        item = result()
        item["status"] = "FAILED"
        self.assertInvalid(item)

    def test_unsupported_leaf_must_not_contain_zero_registers(self):
        item = result()
        item["status"] = "UNSUPPORTED_LEAF"
        self.assertInvalid(item)

    def test_non_success_result_without_registers_is_valid(self):
        item = result()
        item["status"] = "UNAVAILABLE"
        del item["registers"]
        self.assertValid(item)

    def test_pair_preserves_leaf_subleaf_and_processor(self):
        self.assertEqual([], validate_request_result_pair(request(), result(), SCHEMA))

    def test_pair_rejects_lost_subleaf(self):
        response = result()
        response["subleaf_ecx"] = 0
        self.assertTrue(validate_request_result_pair(request(), response, SCHEMA))

    def test_pair_rejects_changed_leaf(self):
        response = result()
        response["leaf_eax"] = 1
        self.assertTrue(validate_request_result_pair(request(), response, SCHEMA))

    def test_pair_rejects_changed_processor_identity(self):
        response = result()
        response["processor"]["number"] = 0
        self.assertTrue(validate_request_result_pair(request(), response, SCHEMA))

    def test_valid_separate_feature_states(self):
        self.assertValid(feature())

    def test_feature_cannot_be_os_usable_when_cpuid_says_no(self):
        item = feature()
        item["cpuid_reported"] = "NO"
        self.assertInvalid(item)

    def test_feature_cannot_be_os_usable_when_cpuid_unknown(self):
        item = feature()
        item["cpuid_reported"] = "UNKNOWN"
        self.assertInvalid(item)

    def test_feature_unknown_state_is_representable(self):
        item = feature()
        item["cpuid_reported"] = "UNKNOWN"
        item["os_usable"] = "UNKNOWN"
        self.assertValid(item)

    def test_feature_cpuid_absent_os_not_usable_is_valid(self):
        item = feature()
        item["cpuid_reported"] = "NO"
        item["os_usable"] = "NO"
        self.assertValid(item)

    def test_xgetbv_success_requires_both_prerequisites(self):
        self.assertValid(xgetbv())

    def test_xgetbv_must_not_run_when_xsave_is_clear(self):
        item = xgetbv()
        item["xsave"] = False
        item["status"] = "NOT_ATTEMPTED"
        del item["xcr0_value"]
        self.assertValid(item)

    def test_xgetbv_must_not_run_when_osxsave_is_clear(self):
        item = xgetbv()
        item["osxsave"] = False
        item["status"] = "NOT_ATTEMPTED"
        del item["xcr0_value"]
        self.assertValid(item)

    def test_xgetbv_must_not_run_when_cpuid1_failed(self):
        item = xgetbv()
        item["cpuid1_status"] = "FAILED"
        item["xsave"] = None
        item["osxsave"] = None
        item["status"] = "NOT_ATTEMPTED"
        del item["xcr0_value"]
        self.assertValid(item)

    def test_xgetbv_rejects_success_without_xsave(self):
        item = xgetbv()
        item["xsave"] = False
        self.assertInvalid(item)

    def test_xgetbv_rejects_success_without_osxsave(self):
        item = xgetbv()
        item["osxsave"] = False
        self.assertInvalid(item)

    def test_xgetbv_rejects_success_after_failed_cpuid1(self):
        item = xgetbv()
        item["cpuid1_status"] = "FAILED"
        item["xsave"] = None
        item["osxsave"] = None
        self.assertInvalid(item)

    def test_xgetbv_rejects_attempt_when_prerequisite_missing(self):
        item = xgetbv()
        item["xsave"] = False
        item["status"] = "FAILED"
        del item["xcr0_value"]
        self.assertInvalid(item)

    def test_xgetbv_accepts_max_uint64(self):
        item = xgetbv()
        item["xcr0_value"] = 18446744073709551615
        self.assertValid(item)

    def test_xgetbv_rejects_xcr0_over_uint64(self):
        item = xgetbv()
        item["xcr0_value"] = 18446744073709551616
        self.assertInvalid(item)

    def test_valid_affinity_record(self):
        self.assertValid(affinity())

    def test_failed_affinity_cannot_claim_observations(self):
        item = affinity()
        item["affinity_set_status"] = "FAILED"
        item["observed_query_count"] = 0
        item["affinity_restore_status"] = "NOT_ATTEMPTED"
        item["target_attribution_valid"] = False
        self.assertValid(item)

    def test_failed_affinity_rejects_query_count(self):
        item = affinity()
        item["affinity_set_status"] = "FAILED"
        item["affinity_restore_status"] = "NOT_ATTEMPTED"
        item["target_attribution_valid"] = False
        self.assertInvalid(item)

    def test_failed_affinity_rejects_restore_attempt(self):
        item = affinity()
        item["affinity_set_status"] = "UNAVAILABLE"
        item["observed_query_count"] = 0
        item["affinity_restore_status"] = "FAILED"
        item["target_attribution_valid"] = False
        self.assertInvalid(item)

    def test_successful_affinity_requires_restore_outcome(self):
        item = affinity()
        item["affinity_restore_status"] = "NOT_ATTEMPTED"
        self.assertInvalid(item)

    def test_affinity_allows_no_attribution_before_identity_mismatch(self):
        item = affinity()
        item["current_processor_before"] = {"group": 0, "number": 0}
        item["observed_query_count"] = 0
        item["target_attribution_valid"] = False
        self.assertValid(item)

    def test_affinity_rejects_queries_before_identity_match(self):
        item = affinity()
        item["current_processor_before"] = {"group": 0, "number": 0}
        item["target_attribution_valid"] = False
        self.assertInvalid(item)

    def test_affinity_rejects_attribution_after_identity_mismatch(self):
        item = affinity()
        item["current_processor_after"] = {"group": 0, "number": 0}
        item["target_attribution_valid"] = True
        self.assertInvalid(item)

    def test_affinity_restore_failure_is_explicit(self):
        item = affinity()
        item["affinity_restore_status"] = "FAILED"
        self.assertValid(item)

    def test_valid_complete_snapshot(self):
        self.assertValid(snapshot())

    def test_snapshot_marks_missing_cpu_as_partial(self):
        item = snapshot()
        item["affinity_records"] = item["affinity_records"][:1]
        item["missing_targets"] = [{"group": 0, "number": 1}]
        item["status"] = "PARTIAL"
        self.assertValid(item)

    def test_snapshot_rejects_false_topology_change_flag(self):
        item = snapshot()
        item["topology_after"][0]["active_count"] = 3
        self.assertInvalid(item)

    def test_snapshot_requires_unstable_when_topology_changes(self):
        item = snapshot()
        item["topology_after"][0]["active_count"] = 3
        item["topology_changed"] = True
        item["status"] = "PARTIAL"
        self.assertInvalid(item)

    def test_snapshot_accepts_unstable_topology_change(self):
        item = snapshot()
        item["topology_after"][0]["active_count"] = 3
        item["topology_changed"] = True
        item["status"] = "UNSTABLE"
        self.assertValid(item)

    def test_snapshot_rejects_complete_with_missing_target(self):
        item = snapshot()
        item["affinity_records"] = item["affinity_records"][:1]
        item["missing_targets"] = [{"group": 0, "number": 1}]
        self.assertInvalid(item)

    def test_snapshot_rejects_restore_failure_count_mismatch(self):
        item = snapshot()
        item["affinity_records"][1]["affinity_restore_status"] = "FAILED"
        item["affinity_restore_failures"] = 0
        self.assertInvalid(item)

    def test_snapshot_accepts_partial_restore_failure(self):
        item = snapshot()
        item["affinity_records"][1]["affinity_restore_status"] = "FAILED"
        item["affinity_restore_failures"] = 1
        item["status"] = "PARTIAL"
        self.assertValid(item)

    def test_snapshot_rejects_duplicate_affinity_record(self):
        item = snapshot()
        item["affinity_records"].append(copy.deepcopy(item["affinity_records"][0]))
        self.assertInvalid(item)

    def test_snapshot_rejects_duplicate_topology_group(self):
        item = snapshot()
        item["topology_before"].append({"group": 0, "active_count": 2})
        self.assertInvalid(item)

    def test_snapshot_rejects_duplicate_expected_processor(self):
        item = snapshot()
        item["expected_processors"].append({"group": 0, "number": 1})
        self.assertInvalid(item)

    def test_snapshot_rejects_processor_outside_topology_range(self):
        item = snapshot()
        item["expected_processors"][1]["number"] = 64
        self.assertInvalid(item)

    def test_snapshot_rejects_missing_targets_mismatch(self):
        item = snapshot()
        item["missing_targets"] = [{"group": 0, "number": 0}]
        self.assertInvalid(item)

    def test_processor_number_is_limited_to_group_range(self):
        item = request()
        item["processor"]["number"] = 64
        self.assertInvalid(item)

    def test_processor_group_upper_bound_is_valid(self):
        item = request()
        item["processor"]["group"] = 65535
        self.assertValid(item)

    def test_strict_json_loader_rejects_duplicate_properties(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "duplicate.json"
            path.write_text('{"kind":"A","kind":"B"}', encoding="utf-8")
            with self.assertRaises(ValueError):
                load_json_strict(path)

    def test_strict_json_loader_rejects_utf8_bom(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "bom.json"
            path.write_bytes(b"\\xef\\xbb\\xbf{}")
            with self.assertRaises(ValueError):
                load_json_strict(path)


if __name__ == "__main__":
    unittest.main(verbosity=2)
