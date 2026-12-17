"""E.3.6.3-C independent derivation package and corpus-release gate tests."""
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
sys.path.insert(0, str(ROOT / "Tests" / "E3_6_3_B"))

import test_vector_contract as btests
from Tools.R2_6.contract import canonicalize_jcs
from Tools.E3_6_3_B.vector_contract import compute_vector_digest
from Tools.E3_6_3_C.derivation_package import (
    PACKAGE_DOMAIN, SOURCE_DOMAIN, DERIVATION_DOMAIN, REVIEW_DOMAIN,
    DerivationPackageError, CorpusReleaseError,
    validate_derivation_package, validate_corpus_release_candidate,
)


def seal(domain: bytes, value: dict) -> str:
    return hashlib.sha256(domain + canonicalize_jcs(value)).hexdigest()


class DerivationPackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        btests.VectorContractTests.setUpClass()
        cls.vector_schema = btests.VectorContractTests.vector_schema
        cls.record_schema = btests.VectorContractTests.record_schema

    @staticmethod
    def _sample_package():
        envelope = btests.VectorContractTests._make_envelope()
        vector = envelope["vector"]
        source_manifest_body = {
            "manifest_id": "SYNTHETIC-SOURCE-MANIFEST",
            "sources": [],
        }
        source_manifest = dict(source_manifest_body)
        source_manifest["manifest_sha256"] = seal(SOURCE_DOMAIN, source_manifest_body)
        vector["provenance"]["source_manifest_sha256"] = source_manifest["manifest_sha256"]
        envelope["vector_sha256"] = compute_vector_digest(vector)
        expected_record = json.loads(vector["expected_record_json"])
        record_sha = expected_record["record_sha256"]
        derivations = []
        for index, (deriver, method) in enumerate((
            ("synthetic-deriver-A", "SYNTHETIC_RULE_PATH_A"),
            ("synthetic-deriver-B", "SYNTHETIC_RULE_PATH_B"),
        )):
            body = {
                "derivation_id": f"SYNTHETIC-DERIVATION-{index+1}",
                "deriver_id": deriver,
                "method_id": method,
                "input_sha256": vector["input"]["bytes_sha256"],
                "expected_record_sha256": record_sha,
                "source_anchor_refs": [],
            }
            derivations.append({**body, "derivation_sha256": seal(DERIVATION_DOMAIN, body)})
        review_body = {
            "status": "NOT_APPLICABLE",
            "reviewer_id": "",
            "evidence_id": "",
            "reviewed_vector_sha256": envelope["vector_sha256"],
            "reviewed_derivation_sha256s": [item["derivation_sha256"] for item in derivations],
        }
        review = {**review_body, "review_sha256": seal(REVIEW_DOMAIN, review_body)}
        package_body = {
            "schema_id": "SHARNOU.E3.6.3.INDEPENDENT_DERIVATION_PACKAGE",
            "schema_version": "1.0.0",
            "package_id": "SYNTHETIC-PACKAGE-001",
            "disposition": "SYNTHETIC_TEST_ONLY",
            "vector_envelope": envelope,
            "source_manifest": source_manifest,
            "derivations": derivations,
            "review": review,
        }
        return {**package_body, "package_sha256": seal(PACKAGE_DOMAIN, package_body)}

    def _validate(self, package):
        raw = canonicalize_jcs(package)
        return validate_derivation_package(raw, ROOT)

    def test_synthetic_package_passes_contract_but_is_not_corpus_eligible(self):
        report = self._validate(self._sample_package())
        self.assertTrue(report["valid"])
        self.assertEqual(report["disposition"], "SYNTHETIC_TEST_ONLY")
        self.assertFalse(report["corpus_eligible"])
        self.assertEqual(report["normative_source_count"], 0)
        self.assertEqual(report["derivation_count"], 2)

    def test_noncanonical_package_bytes_are_rejected(self):
        package = self._sample_package()
        raw = json.dumps(package, indent=2).encode("utf-8")
        with self.assertRaises(DerivationPackageError) as caught:
            validate_derivation_package(raw, ROOT)
        self.assertEqual(caught.exception.code, "C.NONCANONICAL_JSON")

    def test_unknown_top_level_property_is_rejected(self):
        package = self._sample_package()
        package["unversioned"] = True
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.PACKAGE_SHAPE")

    def test_package_digest_tampering_is_rejected(self):
        package = self._sample_package()
        package["package_sha256"] = "f" * 64
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.PACKAGE_DIGEST")

    def test_duplicate_deriver_identity_is_rejected(self):
        package = self._sample_package()
        package["derivations"][1]["deriver_id"] = package["derivations"][0]["deriver_id"]
        package["derivations"][1]["derivation_sha256"] = seal(
            DERIVATION_DOMAIN,
            {k:v for k,v in package["derivations"][1].items() if k != "derivation_sha256"},
        )
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.DERIVATION_INDEPENDENCE")

    def test_derivation_result_disagreement_is_rejected(self):
        package = self._sample_package()
        package["derivations"][1]["expected_record_sha256"] = "f" * 64
        package["derivations"][1]["derivation_sha256"] = seal(
            DERIVATION_DOMAIN,
            {k:v for k,v in package["derivations"][1].items() if k != "derivation_sha256"},
        )
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.DERIVATION_RESULT_DISAGREEMENT")

    def test_derivation_evidence_digest_is_verified(self):
        package = self._sample_package()
        package["derivations"][0]["derivation_sha256"] = "0" * 64
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.DERIVATION_DIGEST")

    def test_source_manifest_digest_is_verified(self):
        package = self._sample_package()
        package["source_manifest"]["manifest_sha256"] = "0" * 64
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.SOURCE_MANIFEST_DIGEST")

    def test_synthetic_package_cannot_claim_normative_sources(self):
        package = self._sample_package()
        package["source_manifest"]["sources"] = [{"source_id":"FAKE"}]
        package["source_manifest"]["manifest_sha256"] = seal(
            SOURCE_DOMAIN,
            {k:v for k,v in package["source_manifest"].items() if k != "manifest_sha256"},
        )
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.SOURCE_SHAPE")

    def test_synthetic_review_cannot_claim_reviewer(self):
        package = self._sample_package()
        package["review"]["reviewer_id"] = "not-applicable-reviewer"
        package["review"]["review_sha256"] = seal(
            REVIEW_DOMAIN,
            {k:v for k,v in package["review"].items() if k != "review_sha256"},
        )
        package["package_sha256"] = seal(PACKAGE_DOMAIN, {k:v for k,v in package.items() if k != "package_sha256"})
        with self.assertRaises(DerivationPackageError) as caught:
            self._validate(package)
        self.assertEqual(caught.exception.code, "C.SYNTHETIC_REVIEW")

    def test_corpus_release_fails_closed_on_current_partial_manifest(self):
        current_manifest = {
            "schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_CORPUS_MANIFEST",
            "schema_version":"1.0.0",
            "status":"NOT_FROZEN",
            "vector_schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_VECTOR",
            "vector_schema_version":"1.0.0",
            "corpus_version":"0.1.0-draft",
            "vector_count":0,
            "vector_ids":[],
            "corpus_sha256":None,
            "source_scope_status":"PARTIAL",
            "source_use_status":"NOT_ADJUDICATED",
            "freeze_eligible":False,
            "decoder_implementation_authorized":False,
        }
        with self.assertRaises(CorpusReleaseError) as caught:
            validate_corpus_release_candidate(current_manifest, [self._validate(self._sample_package())])
        self.assertEqual(caught.exception.code, "C.CORPUS_RELEASE_BLOCKED")
        self.assertIn("source_scope_not_COMPLETE", str(caught.exception))
        self.assertIn("source_use_not_CLEARED", str(caught.exception))

    def test_corpus_release_cannot_be_empty(self):
        manifest = {
            "schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_CORPUS_MANIFEST",
            "schema_version":"1.0.0",
            "status":"READY_FOR_REVIEW",
            "vector_schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_VECTOR",
            "vector_schema_version":"1.0.0",
            "corpus_version":"1.0.0",
            "vector_count":0,
            "vector_ids":[],
            "corpus_sha256":None,
            "source_scope_status":"COMPLETE",
            "source_use_status":"CLEARED",
            "freeze_eligible":True,
            "decoder_implementation_authorized":False,
        }
        with self.assertRaises(CorpusReleaseError) as caught:
            validate_corpus_release_candidate(manifest, [])
        self.assertEqual(caught.exception.code, "C.CORPUS_RELEASE_BLOCKED")

    def test_duplicate_vector_identity_blocks_corpus_candidate(self):
        manifest = {
            "schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_CORPUS_MANIFEST",
            "schema_version":"1.0.0",
            "status":"READY_FOR_REVIEW",
            "vector_schema_id":"SHARNOU.E3.6.3.AMD64_DECODER_VECTOR",
            "vector_schema_version":"1.0.0",
            "corpus_version":"1.0.0",
            "vector_count":2,
            "vector_ids":["VEC-1","VEC-1"],
            "corpus_sha256":"a"*64,
            "source_scope_status":"COMPLETE",
            "source_use_status":"CLEARED",
            "freeze_eligible":True,
            "decoder_implementation_authorized":False,
        }
        valid_report = {"valid":True,"disposition":"CORPUS_CANDIDATE","corpus_eligible":True,"package_id":"P1","vector_id":"VEC-1"}
        duplicate_report = {"valid":True,"disposition":"CORPUS_CANDIDATE","corpus_eligible":True,"package_id":"P2","vector_id":"VEC-1"}
        with self.assertRaises(CorpusReleaseError) as caught:
            validate_corpus_release_candidate(manifest, [valid_report, duplicate_report])
        self.assertEqual(caught.exception.code, "C.CORPUS_RELEASE_BLOCKED")


if __name__ == "__main__":
    unittest.main(verbosity=2)
