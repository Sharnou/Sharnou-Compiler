"""E.3.6.3-B closed vector contract tests.

All positive vectors in this suite are synthetic test-only scaffolds. They are
not normative examples, instruction-oracle results, or corpus candidates.
"""
from __future__ import annotations

import copy
import hashlib
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "Tests" / "R2_6"))

import test_r2_6_3 as r263
import test_r2_6_4_fixtures as r264
from Tools.E3_6_3_B.vector_contract import (
    VECTOR_DIGEST_DOMAIN,
    VECTOR_DIGEST_PROFILE,
    VECTOR_SCHEMA_ID,
    VECTOR_SCHEMA_VERSION,
    VectorContractError,
    compute_vector_digest,
    load_contract_schemas,
    validate_vector_bytes,
    validate_vector_object,
)
from Tools.R2_6.contract import canonicalize_jcs


class VectorContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.vector_schema, cls.record_schema = load_contract_schemas(ROOT)

    @staticmethod
    def _seal_vector(envelope: dict) -> dict:
        envelope["vector_sha256"] = compute_vector_digest(envelope["vector"])
        return envelope

    @classmethod
    def _make_envelope(cls) -> dict:
        # This uses the existing R2.6 schema-valid record factory, then seals it
        # again after binding a one-byte synthetic test input.
        expected = r264._make_valid_instruction(b"\x90")
        record = expected["record"]
        record["input"]["architecture_profile_id"] = "SYNTHETIC_TEST_PROFILE_V1"
        expected = r263.seal(expected)

        raw = bytes.fromhex(record["input"]["bytes_hex"])
        vector = {
            "vector_id": "SYNTHETIC-TEST-NOP-001",
            "vector_revision": "1",
            "vector_kind": "VALID",
            "coverage": ["AMD64_LONG_MODE", "ONE_BYTE_OPCODE"],
            "input": {
                "bytes_hex": raw.hex(),
                "byte_length": len(raw),
                "bytes_sha256": hashlib.sha256(raw).hexdigest(),
                "instruction_address": record["input"]["instruction_address"]["value"],
                "execution_mode": "AMD64",
                "architecture_profile_id": record["input"]["architecture_profile_id"],
                "cpu_profile_identity": "SYNTHETIC_CPU_PROFILE_ONLY",
            },
            "expected_record_json": canonicalize_jcs(expected).decode("utf-8"),
            "provenance": {
                "sources": [],
                "source_manifest_sha256": "0" * 64,
                "corpus_lineage": "SYNTHETIC_TEST_ONLY",
            },
            "derivation": {
                "derivation_kind": "SYNTHETIC_TEST_ONLY",
                "steps": ["Synthetic scaffold used only to test the vector contract."],
                "independent_review_status": "NOT_APPLICABLE",
                "reviewer_evidence_id": "",
            },
            "eligibility": {
                "corpus_disposition": "SYNTHETIC_TEST_ONLY",
                "source_use_permission": "NOT_APPLICABLE",
                "revision_status": "NOT_APPLICABLE",
                "errata_status": "NOT_APPLICABLE",
                "processor_applicability": "NOT_APPLICABLE",
                "independent_review": "NOT_APPLICABLE",
                "conflict_status": "NONE",
            },
            "reference_observations": [],
        }
        return cls._seal_vector({
            "schema_id": VECTOR_SCHEMA_ID,
            "schema_version": VECTOR_SCHEMA_VERSION,
            "digest_profile": VECTOR_DIGEST_PROFILE,
            "vector_sha256": "0" * 64,
            "vector": vector,
        })

    @staticmethod
    def _record(envelope: dict) -> dict:
        return json.loads(envelope["vector"]["expected_record_json"])

    @staticmethod
    def _set_record(envelope: dict, record_envelope: dict) -> None:
        envelope["vector"]["expected_record_json"] = canonicalize_jcs(record_envelope).decode("utf-8")

    def _expect_code(self, code: str, envelope: dict):
        with self.assertRaises(VectorContractError) as caught:
            validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertEqual(caught.exception.code, code)

    def test_schema_is_closed_and_uses_supported_r2_6_keyword_subset(self):
        self.assertEqual(self.vector_schema["$id"], "urn:sharnou:e3.6.3:amd64-decoder-vector:1.0.0")
        self.assertFalse(self.vector_schema["additionalProperties"])
        self.assertEqual(
            set(self.vector_schema["required"]),
            {"schema_id", "schema_version", "digest_profile", "vector_sha256", "vector"},
        )

    def test_synthetic_valid_vector_passes_contract_only(self):
        envelope = self._make_envelope()
        report = validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertTrue(report["valid"])
        self.assertEqual(report["corpus_disposition"], "SYNTHETIC_TEST_ONLY")
        self.assertEqual(report["vector_kind"], "VALID")

    def test_strict_json_byte_entry_point_accepts_synthetic_vector(self):
        envelope = self._make_envelope()
        raw = json.dumps(envelope, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        report = validate_vector_bytes(raw, ROOT)
        self.assertTrue(report["valid"])

    def test_vector_digest_is_domain_separated_and_deterministic(self):
        envelope = self._make_envelope()
        expected = hashlib.sha256(
            VECTOR_DIGEST_DOMAIN + canonicalize_jcs(envelope["vector"])
        ).hexdigest()
        self.assertEqual(envelope["vector_sha256"], expected)
        self.assertEqual(compute_vector_digest(envelope["vector"]), expected)

    def test_vector_digest_tampering_is_rejected(self):
        envelope = self._make_envelope()
        envelope["vector_sha256"] = "a" * 64
        self._expect_code("VECTOR.DIGEST_MISMATCH", envelope)

    def test_duplicate_top_level_property_is_rejected_before_map_creation(self):
        raw = b'{"schema_id":"A","schema_id":"B"}'
        with self.assertRaises(Exception) as caught:
            validate_vector_bytes(raw, ROOT)
        self.assertIn("CANONICAL.DUPLICATE_PROPERTY", str(caught.exception))

    def test_invalid_utf8_is_rejected(self):
        with self.assertRaises(Exception) as caught:
            validate_vector_bytes(b"\xff", ROOT)
        self.assertIn("CANONICAL.INVALID_UTF8", str(caught.exception))

    def test_unknown_envelope_property_is_rejected(self):
        envelope = self._make_envelope()
        envelope["unversioned_extension"] = True
        self._expect_code("VECTOR.SCHEMA", envelope)

    def test_unknown_vector_property_is_rejected(self):
        envelope = self._make_envelope()
        envelope["vector"]["unversioned_extension"] = True
        self._expect_code("VECTOR.SCHEMA", envelope)

    def test_unknown_coverage_tag_is_rejected(self):
        envelope = self._make_envelope()
        envelope["vector"]["coverage"].append("FULL_ISA")
        self._expect_code("VECTOR.SCHEMA", envelope)

    def test_duplicate_coverage_tag_is_rejected(self):
        envelope = self._make_envelope()
        envelope["vector"]["coverage"].append("AMD64_LONG_MODE")
        self._expect_code("VECTOR.SCHEMA", envelope)

    def test_input_byte_length_must_match_hex_payload(self):
        envelope = self._make_envelope()
        envelope["vector"]["input"]["byte_length"] = 2
        self._seal_vector(envelope)
        self._expect_code("VECTOR.INPUT_LENGTH_MISMATCH", envelope)

    def test_input_sha256_must_match_exact_bytes(self):
        envelope = self._make_envelope()
        envelope["vector"]["input"]["bytes_sha256"] = "a" * 64
        self._seal_vector(envelope)
        self._expect_code("VECTOR.INPUT_HASH_MISMATCH", envelope)

    def test_expected_record_input_bytes_must_match_vector(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["input"]["bytes_hex"] = "cc"
        record["input"]["bytes_sha256"] = hashlib.sha256(b"\xcc").hexdigest()
        record["input"]["byte_length"] = 1
        self._set_record(envelope, r263.seal(expected))
        self._seal_vector(envelope)
        self._expect_code("VECTOR.INPUT_BINDING_MISMATCH", envelope)

    def test_expected_record_digest_tampering_is_rejected(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        expected["record_sha256"] = "b" * 64
        envelope["vector"]["expected_record_json"] = canonicalize_jcs(expected).decode("utf-8")
        self._seal_vector(envelope)
        self._expect_code("VECTOR.EXPECTED_RECORD_DIGEST", envelope)

    def test_wrong_expected_record_architecture_profile_is_rejected(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["input"]["architecture_profile_id"] = "OTHER_PROFILE"
        self._set_record(envelope, r263.seal(expected))
        self._seal_vector(envelope)
        self._expect_code("VECTOR.INPUT_BINDING_MISMATCH", envelope)

    def test_decoder_window_is_limited_to_fifteen_bytes(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["decode_result"]["bytes_examined"] = 16
        self._set_record(envelope, r263.seal(expected))
        envelope["vector"]["input"]["bytes_hex"] = "90" * 16
        envelope["vector"]["input"]["byte_length"] = 16
        envelope["vector"]["input"]["bytes_sha256"] = hashlib.sha256(bytes.fromhex("90" * 16)).hexdigest()
        expected = self._record(envelope)
        record = expected["record"]
        record["input"]["bytes_hex"] = "90" * 16
        record["input"]["byte_length"] = 16
        record["input"]["bytes_sha256"] = envelope["vector"]["input"]["bytes_sha256"]
        record["decode_result"]["candidate_extent"] = {"state": "DETERMINED", "length": 1, "bytes_hex": "90"}
        self._set_record(envelope, r263.seal(expected))
        self._seal_vector(envelope)
        self._expect_code("VECTOR.DECODE_WINDOW_EXCEEDED", envelope)

    def test_valid_record_requires_exact_instruction_prefix(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["decode_result"]["instruction_bytes_hex"] = "cc"
        record["decode_result"]["candidate_extent"]["bytes_hex"] = "cc"
        self._set_record(envelope, r263.seal(expected))
        self._seal_vector(envelope)
        self._expect_code("VECTOR.VALID_BYTES", envelope)

    def test_invalid_result_cannot_have_instruction_length(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        result = record["decode_result"]
        result["architectural_validity"] = "INVALID"
        result["decoder_support"] = "NOT_APPLICABLE"
        result["feature_eligibility"] = "NOT_APPLICABLE"
        result.pop("instruction_length", None)
        result.pop("instruction_bytes_hex", None)
        result["candidate_extent"] = {"state": "DETERMINED", "length": 1, "bytes_hex": "90"}
        result.pop("next_decode_address", None)
        self._set_record(envelope, r263.seal(expected))
        envelope["vector"]["vector_kind"] = "INVALID"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.INVALID_ADVANCEMENT", envelope)

    def test_truncated_input_cannot_claim_an_instruction_length(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        result = record["decode_result"]
        result["input_completeness"] = "TRUNCATED"
        result["architectural_validity"] = "INDETERMINATE"
        result["decoder_support"] = "NOT_EVALUATED"
        result["feature_eligibility"] = "NOT_EVALUATED"
        result.pop("instruction_length", None)
        result.pop("instruction_bytes_hex", None)
        result["candidate_extent"] = {"state": "INCOMPLETE"}
        result.pop("next_decode_address", None)
        self._set_record(envelope, r263.seal(expected))
        envelope["vector"]["vector_kind"] = "TRUNCATED"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.TRUNCATED_ADVANCEMENT", envelope)

    def test_unsupported_is_valid_only_when_byte_boundary_is_known(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["decode_result"]["decoder_support"] = "UNSUPPORTED"
        self._set_record(envelope, r263.seal(expected))
        envelope["vector"]["vector_kind"] = "UNSUPPORTED"
        self._seal_vector(envelope)
        report = validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertEqual(report["vector_kind"], "UNSUPPORTED")

    def test_valid_feature_unavailable_does_not_become_invalid(self):
        envelope = self._make_envelope()
        expected = self._record(envelope)
        record = expected["record"]
        record["decode_result"]["feature_eligibility"] = "UNAVAILABLE"
        self._set_record(envelope, r263.seal(expected))
        self._seal_vector(envelope)
        report = validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertEqual(report["vector_kind"], "VALID")

    def _make_candidate(self):
        envelope = self._make_envelope()
        vector = envelope["vector"]
        vector["provenance"]["sources"] = [{
            "source_id": "SYNTHETIC-SOURCE-001",
            "authority": "INTEL",
            "document_id": "SYNTHETIC-DOC",
            "revision": "TEST",
            "source_identity_status": "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED",
            "byte_length": 4096,
            "sha256": "c" * 64,
            "anchors": [{
                "page_number": 1,
                "section": "Synthetic test section",
                "anchor_kind": "TEXT",
                "anchor_id": "TEST-ANCHOR",
            }],
        }]
        vector["provenance"]["corpus_lineage"] = "CURRENT_H4"
        vector["derivation"]["derivation_kind"] = "SPECIFICATION_DERIVED"
        vector["derivation"]["independent_review_status"] = "ACCEPTED"
        vector["derivation"]["reviewer_evidence_id"] = "SYNTHETIC-REVIEW"
        vector["eligibility"].update({
            "corpus_disposition": "CORPUS_CANDIDATE",
            "source_use_permission": "CLEARED_FOR_PROJECT_USE",
            "revision_status": "VERIFIED_CURRENT",
            "errata_status": "ADJUDICATED",
            "processor_applicability": "CONFIRMED",
            "independent_review": "ACCEPTED",
            "conflict_status": "NONE",
        })
        self._seal_vector(envelope)
        return envelope

    def test_complete_corpus_candidate_gates_pass_structurally(self):
        envelope = self._make_candidate()
        report = validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertEqual(report["corpus_disposition"], "CORPUS_CANDIDATE")

    def test_unpinned_source_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["provenance"]["sources"][0]["source_identity_status"] = "OFFICIAL_METADATA_ONLY"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.SOURCE_NOT_BYTE_PINNED", envelope)

    def test_unadjudicated_source_use_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["source_use_permission"] = "NOT_ADJUDICATED"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_unverified_revision_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["revision_status"] = "NOT_ADJUDICATED"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_pending_errata_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["errata_status"] = "PENDING"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_unknown_processor_applicability_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["processor_applicability"] = "UNKNOWN"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_pending_independent_review_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["independent_review"] = "PENDING"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_open_conflict_blocks_candidate(self):
        envelope = self._make_candidate()
        envelope["vector"]["eligibility"]["conflict_status"] = "OPEN"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.CORPUS_GATE_BLOCKED", envelope)

    def test_synthetic_derivation_cannot_be_promoted(self):
        envelope = self._make_envelope()
        envelope["vector"]["eligibility"]["corpus_disposition"] = "CORPUS_CANDIDATE"
        self._seal_vector(envelope)
        self._expect_code("VECTOR.SYNTHETIC_PROMOTION", envelope)

    def test_reference_mismatch_is_preserved_as_observation_not_oracle(self):
        envelope = self._make_envelope()
        envelope["vector"]["reference_observations"] = [{
            "implementation": "ICED_X86",
            "version": "1.21.0",
            "commit": "c" * 64,
            "status": "MISMATCH",
            "normalized_result_sha256": "d" * 64,
        }]
        self._seal_vector(envelope)
        report = validate_vector_object(envelope, self.vector_schema, self.record_schema)
        self.assertTrue(report["valid"])
        self.assertEqual(envelope["vector"]["vector_kind"], "VALID")

    def test_not_run_reference_cannot_claim_result_digest(self):
        envelope = self._make_envelope()
        envelope["vector"]["reference_observations"] = [{
            "implementation": "ZYDIS",
            "version": "4.1.1",
            "commit": "c" * 64,
            "status": "NOT_RUN",
            "normalized_result_sha256": "d" * 64,
        }]
        self._seal_vector(envelope)
        self._expect_code("VECTOR.REFERENCE_NOT_RUN_HASH", envelope)

    def test_document_identity_requires_strict_shape(self):
        envelope = self._make_candidate()
        envelope["vector"]["provenance"]["sources"][0]["source_id"] = ""
        self._seal_vector(envelope)
        self._expect_code("VECTOR.SCHEMA", envelope)

    def test_corpus_manifest_remains_empty_and_not_frozen(self):
        manifest_path = ROOT / "Docs" / "H4.0-E.3.6.3-Decoder-Corpus-Manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["status"], "NOT_FROZEN")
        self.assertEqual(manifest["vector_count"], 0)
        self.assertEqual(manifest["vector_ids"], [])
        self.assertFalse(manifest["freeze_eligible"])
        self.assertFalse(manifest["decoder_implementation_authorized"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
