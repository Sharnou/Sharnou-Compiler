"""R2.6.2 parser, canonicalizer, and schema-subset regression tests."""
from __future__ import annotations

import copy
import hashlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from Tools.R2_6.contract import (
    ContractValidationError,
    canonicalize_jcs,
    compute_record_digest,
    load_schema,
    parse_strict_json,
    validate_instance,
    validate_schema_definition,
)

SCHEMA_PATH = ROOT / "Schemas" / "E3.6.2" / "normalized-amd64-record.schema.json"
EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()
ZERO_SHA256 = "0" * 64


def minimal_valid_record() -> dict:
    return {
        "schema_id": "SHARNOU.E3.6.2.NORMALIZED_AMD64_RECORD",
        "schema_version": "1.3.0",
        "digest_profile": "SHARNOU-JCS-1",
        "record_sha256": ZERO_SHA256,
        "record": {
            "record_id": "vector.synthetic.empty",
            "record_revision": "1",
            "contract_revision": "R2.1-R2.5-draft-1",
            "created_at": "2026-12-02T00:00:00.000Z",
            "lifecycle_status": "DRAFT",
            "input": {
                "bytes_hex": "",
                "bytes_sha256": EMPTY_SHA256,
                "byte_length": 0,
                "instruction_address": {
                    "address_kind": "INSTRUCTION",
                    "value": "0000000000000000",
                    "space_profile_id": "amd64.flat.reference",
                },
                "execution_mode": "AMD64",
                "architecture_profile_id": "x86.amd64.reference",
            },
            "decode_result": {
                "input_completeness": "TRUNCATED",
                "architectural_validity": "INDETERMINATE",
                "decoder_support": "NOT_EVALUATED",
                "feature_eligibility": "NOT_EVALUATED",
                "feature_requirement_result": "NOT_EVALUATED",
                "address_calculations": [],
                "candidate_extent": {"state": "INCOMPLETE"},
                "bytes_examined": 0,
                "reason_codes": [],
            },
            "architecture_context": {
                "architecture_profile_id": "x86.amd64.reference",
                "architecture_profile_revision": "reference-v1",
                "vendor_class": "UNKNOWN",
                "vendor_applicability": "UNKNOWN",
                "mode": "AMD64",
                "source_manifest_ids": [],
            },
            "cpu_profile": {
                "profile_id": "profile.reference",
                "profile_revision": "1",
                "profile_kind": "REFERENCE_ARCHITECTURE",
                "architecture_profile_id": "x86.amd64.reference",
                "vendor_class": "UNKNOWN",
                "capture_scope": {
                    "scope_kind": "REFERENCE_ONLY",
                    "scope_id": "reference-only",
                },
                "cpuid_capture_status": "NOT_CAPTURED",
                "cpuid_evidence": [],
                "feature_facts": [],
                "state_context": {
                    "state_context_id": "state.reference",
                    "state_context_eligibility": "UNKNOWN",
                    "facts": [],
                },
                "source_manifest": [],
            },
            "provenance": {
                "origin_kind": "SYNTHETIC_AUTHORED",
                "origin_description": "Minimal structural schema fixture.",
                "producer_identity": "test.generator",
                "rationale": "Exercise schema shape only.",
                "creation_method": "UNIT_TEST",
                "artifacts": [{
                    "artifact_id": "input.bytes",
                    "artifact_role": "INPUT_BYTES",
                    "sha256": EMPTY_SHA256,
                    "byte_length": 0,
                    "media_type": "application/octet-stream",
                }],
                "pe_location": {"applicability": "NOT_APPLICABLE"},
                "transformations": [],
                "parent_record_ids": [],
            },
            "normative_sources": [],
            "decoder_observation": {"status": "NOT_RUN"},
            "qualification": {"status": "NOT_RUN"},
        },
        "lifecycle_history": [],
        "lifecycle_history_sha256": ZERO_SHA256,
    }


class StrictParserTests(unittest.TestCase):
    def assert_code(self, code: str, callback, *args) -> None:
        with self.assertRaises(ContractValidationError) as caught:
            callback(*args)
        self.assertEqual(caught.exception.code, code)

    def test_valid_utf8_non_ascii(self):
        self.assertEqual(parse_strict_json('{"name":"Sharnou-مصر"}'.encode())["name"], "Sharnou-مصر")

    def test_duplicate_top_level_property(self):
        self.assert_code("CANONICAL.DUPLICATE_PROPERTY", parse_strict_json, b'{"x":1,"x":2}')

    def test_duplicate_nested_property(self):
        self.assert_code("CANONICAL.DUPLICATE_PROPERTY", parse_strict_json, b'{"outer":{"x":1,"x":2}}')

    def test_invalid_utf8(self):
        self.assert_code("CANONICAL.INVALID_UTF8", parse_strict_json, b'{"x":"\xff"}')

    def test_utf8_bom(self):
        self.assert_code("CANONICAL.INVALID_UTF8", parse_strict_json, b'\xef\xbb\xbf{}')

    def test_raw_nul(self):
        self.assert_code("CANONICAL.INVALID_UTF8", parse_strict_json, b'{"x":\x00}')

    def test_escaped_nul(self):
        self.assert_code("CANONICAL.INVALID_UTF8", parse_strict_json, b'{"x":"\\u0000"}')

    def test_lone_surrogate(self):
        self.assert_code("CANONICAL.INVALID_UTF8", parse_strict_json, b'{"x":"\\ud800"}')

    def test_fraction_rejected(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", parse_strict_json, b'{"x":1.5}')

    def test_exponent_rejected(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", parse_strict_json, b'{"x":1e2}')

    def test_negative_zero_rejected(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", parse_strict_json, b'{"x":-0}')

    def test_unsafe_integer_rejected(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", parse_strict_json, b'{"x":9007199254740992}')

    def test_non_finite_constant_rejected(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", parse_strict_json, b'{"x":NaN}')

    def test_trailing_garbage_rejected(self):
        self.assert_code("CANONICAL.INVALID_JSON", parse_strict_json, b'{} trailing')


class CanonicalizationTests(unittest.TestCase):
    def assert_code(self, code: str, callback, *args) -> None:
        with self.assertRaises(ContractValidationError) as caught:
            callback(*args)
        self.assertEqual(caught.exception.code, code)

    def test_recursive_property_sort_is_stable(self):
        first = {"z": 1, "a": {"y": 2, "b": 3}}
        second = {"a": {"b": 3, "y": 2}, "z": 1}
        self.assertEqual(canonicalize_jcs(first), canonicalize_jcs(second))
        self.assertEqual(canonicalize_jcs(first), b'{"a":{"b":3,"y":2},"z":1}')

    def test_utf16_code_unit_order(self):
        value = {"\ue000": 1, "\U00010000": 2, "a": 3}
        self.assertEqual(canonicalize_jcs(value), '{"a":3,"\U00010000":2,"\ue000":1}'.encode("utf-8"))

    def test_array_order_is_preserved(self):
        self.assertEqual(canonicalize_jcs({"parents": ["first", "second"]}), b'{"parents":["first","second"]}')
        self.assertNotEqual(canonicalize_jcs(["first", "second"]), canonicalize_jcs(["second", "first"]))

    def test_string_escaping_and_unicode(self):
        self.assertEqual(canonicalize_jcs({"s": "line\nquote\" slash/ مصر"}), '{"s":"line\\nquote\\" slash/ مصر"}'.encode("utf-8"))

    def test_float_rejected_by_canonicalizer(self):
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", canonicalize_jcs, {"x": 1.0})

    def test_record_digest_uses_domain_separator(self):
        record = {"record_id": "r1", "n": 7}
        expected = hashlib.sha256(b"SHARNOU:E3.6.2:RECORD:V1\x00" + canonicalize_jcs(record)).hexdigest()
        self.assertEqual(compute_record_digest(record), expected)

    def test_digest_rejects_non_object(self):
        self.assert_code("CANONICAL.INVALID_JSON", compute_record_digest, [])


class SchemaSubsetTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.schema = load_schema(SCHEMA_PATH.read_bytes())

    def assert_code(self, code: str, callback, *args) -> None:
        with self.assertRaises(ContractValidationError) as caught:
            callback(*args)
        self.assertEqual(caught.exception.code, code)

    def test_pinned_schema_definition_loads(self):
        validate_schema_definition(self.schema)

    def test_minimal_draft_record_is_structurally_valid(self):
        self.assertIsNone(validate_instance(minimal_valid_record(), self.schema))

    def test_unknown_root_property_rejected(self):
        value = minimal_valid_record()
        value["unversioned"] = True
        self.assert_code("CANONICAL.UNKNOWN_CORE_FIELD", validate_instance, value, self.schema)

    def test_unknown_nested_property_rejected(self):
        value = minimal_valid_record()
        value["record"]["input"]["extra"] = "not allowed"
        self.assert_code("CANONICAL.UNKNOWN_CORE_FIELD", validate_instance, value, self.schema)

    def test_missing_required_property_rejected(self):
        value = minimal_valid_record()
        del value["schema_version"]
        self.assert_code("SCHEMA.REQUIRED", validate_instance, value, self.schema)

    def test_invalid_enum_rejected(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["architectural_validity"] = "MAYBE"
        self.assert_code("SCHEMA.ENUM", validate_instance, value, self.schema)

    def test_wrong_primitive_type_rejected(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["bytes_examined"] = "0"
        self.assert_code("SCHEMA.TYPE", validate_instance, value, self.schema)

    def test_boolean_is_not_integer(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["bytes_examined"] = True
        self.assert_code("SCHEMA.TYPE", validate_instance, value, self.schema)

    def test_numeric_bound_rejected(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["bytes_examined"] = 16
        self.assert_code("SCHEMA.BOUNDS", validate_instance, value, self.schema)

    def test_invalid_fixed_width_hash_rejected(self):
        value = minimal_valid_record()
        value["record"]["input"]["bytes_sha256"] = "A" * 64
        self.assert_code("CANONICAL.INVALID_HASH", validate_instance, value, self.schema)

    def test_unsupported_keyword_fails_closed(self):
        schema = copy.deepcopy(self.schema)
        schema["properties"]["record"]["properties"]["input"]["properties"]["bytes_hex"]["format"] = "hex"
        self.assert_code("SCHEMA.UNSUPPORTED_KEYWORD", validate_schema_definition, schema)

    def test_open_object_fails_closed(self):
        schema = copy.deepcopy(self.schema)
        schema["properties"]["record"]["additionalProperties"] = True
        self.assert_code("SCHEMA.INVALID_DEFINITION", validate_schema_definition, schema)

    def test_unresolved_reference_fails_closed(self):
        schema = copy.deepcopy(self.schema)
        schema["properties"]["record"]["properties"]["cpu_profile"]["$ref"] = "#/$defs/missing"
        self.assert_code("SCHEMA.INVALID_DEFINITION", validate_schema_definition, schema)

    def test_schema_ref_sibling_fails_closed(self):
        schema = copy.deepcopy(self.schema)
        schema["properties"]["record"]["properties"]["cpu_profile"]["type"] = "object"
        self.assert_code("SCHEMA.INVALID_DEFINITION", validate_schema_definition, schema)


    def test_rva_address_accepts_u32_width(self):
        value = minimal_valid_record()
        address = value["record"]["input"]["instruction_address"]
        address["address_kind"] = "RVA"
        address["value"] = "00001000"
        self.assertIsNone(validate_instance(value, self.schema))

    def test_address_rejects_noncanonical_width(self):
        value = minimal_valid_record()
        value["record"]["input"]["instruction_address"]["value"] = "000000001000"
        self.assert_code("CANONICAL.NON_CANONICAL_INTEGER", validate_instance, value, self.schema)

    def test_feature_requirement_result_is_required(self):
        value = minimal_valid_record()
        del value["record"]["decode_result"]["feature_requirement_result"]
        self.assert_code("SCHEMA.REQUIRED", validate_instance, value, self.schema)

    def test_feature_requirement_result_enum(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["feature_requirement_result"] = "MAYBE"
        self.assert_code("SCHEMA.ENUM", validate_instance, value, self.schema)

    def test_next_decode_address_is_sequential_only(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "NOT_EVALUATED",
            "canonicality_state": "NOT_EVALUATED",
            "operation_kind": "RELATIVE_BRANCH_TARGET",
        }
        self.assert_code("CANONICAL.UNKNOWN_CORE_FIELD", validate_instance, value, self.schema)

    def test_relative_target_uses_separate_address_calculations(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["address_calculations"] = [{
            "state": "ARCHITECTURAL_RULE_PENDING",
            "operation_kind": "RELATIVE_BRANCH_TARGET",
            "canonicality_state": "NOT_EVALUATED",
        }]
        validate_instance(value, self.schema)

    def test_computed_address_requires_canonicality_state(self):
        value = minimal_valid_record()
        value["record"]["decode_result"]["address_calculations"] = [{
            "state": "COMPUTED",
            "operation_kind": "RIP_RELATIVE_EFFECTIVE_ADDRESS",
            "value": "0000000000001000",
        }]
        self.assert_code("SCHEMA.REQUIRED", validate_instance, value, self.schema)

    def test_duplicate_feature_expression_operands_rejected(self):
        value = minimal_valid_record()
        child = {"operator": "FEATURE", "feature_id": "intel.avx"}
        value["record"]["decode_result"]["feature_requirement_expression"] = {
            "operator": "ALL_OF",
            "children": [child, copy.deepcopy(child)],
        }
        self.assert_code("FEATURE.INVALID_EXPRESSION", validate_instance, value, self.schema)

    def test_unwind_xdata_bytes_are_preserved(self):
        value = minimal_valid_record()
        pe = value["record"]["provenance"]["pe_location"]
        pe["unwind_evidence"] = [{
            "runtime_function_entry_hex": "00" * 12,
            "validation_status": "VALID",
            "xdata_bytes_hex": "01020304",
        }]
        validate_instance(value, self.schema)
        pe["unwind_evidence"][0]["xdata_bytes_hex"] = "0102030"
        self.assert_code("SCHEMA.PATTERN", validate_instance, value, self.schema)

    def test_section_alignment_uses_pe_header_name(self):
        value = minimal_valid_record()
        pe = value["record"]["provenance"]["pe_location"]
        pe["section_alignment"] = "00001000"
        pe["file_alignment"] = "00000200"
        validate_instance(value, self.schema)
        pe["section_file_alignment"] = "00001000"
        self.assert_code("CANONICAL.UNKNOWN_CORE_FIELD", validate_instance, value, self.schema)


    def test_schema_v1_3_0_is_pinned(self):
        self.assertEqual(self.schema["properties"]["schema_version"]["const"], "1.3.0")

    def test_lifecycle_history_is_outside_record_digest_scope(self):
        value = minimal_valid_record()
        value["record"]["lifecycle_history"] = []
        self.assert_code("CANONICAL.UNKNOWN_CORE_FIELD", validate_instance, value, self.schema)

    def test_lifecycle_history_digest_is_required(self):
        value = minimal_valid_record()
        del value["lifecycle_history_sha256"]
        self.assert_code("SCHEMA.REQUIRED", validate_instance, value, self.schema)

    def test_lifecycle_history_digest_format(self):
        value = minimal_valid_record()
        value["lifecycle_history_sha256"] = "g" * 64
        self.assert_code("CANONICAL.INVALID_HASH", validate_instance, value, self.schema)


    def test_sequential_address_preserves_rva_width(self):
        value = minimal_valid_record()
        value["record"]["input"]["instruction_address"]["address_kind"] = "RVA"
        value["record"]["input"]["instruction_address"]["value"] = "00001000"
        value["record"]["decode_result"]["next_decode_address"] = {
            "state": "COMPUTED",
            "value": "00001002",
            "canonicality_state": "NOT_APPLICABLE",
        }
        validate_instance(value, self.schema)


if __name__ == "__main__":
    unittest.main(verbosity=2)
