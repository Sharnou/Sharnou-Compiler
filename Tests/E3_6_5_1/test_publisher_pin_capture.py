"""Offline adversarial tests for the B.1 metadata-only publisher pin capture."""
from __future__ import annotations

import hashlib
import io
import json
import unittest
from email.message import Message
from urllib.error import HTTPError
from unittest.mock import patch

import Tools.E3_6_5_1.capture_publisher_notice_pins as capture_module
from Tools.E3_6_5_1.capture_publisher_notice_pins import (
    BINPREY_PINNED_COMMIT,
    ISA_X86_PUBLISHER_DECLARED_SHA256,
    LLVM_UPSTREAM_LICENSE_SHA256,
    CLANG_UPSTREAM_LICENSE_SHA256,
    MAX_TOTAL_BYTES,
    SOURCES,
    XED_UPSTREAM_LICENSE_SHA256,
    build_report,
    evaluate_capture,
    fetch_metadata,
    validate_report,
)


class FakeResponse:
    def __init__(self, body: bytes, url: str, status: int = 200):
        self._body = body
        self._url = url
        self.status = status
        self.headers = Message()
        self.headers["Content-Type"] = "text/plain; charset=utf-8"
        self.headers["Content-Length"] = str(len(body))

    def read(self, size: int = -1) -> bytes:
        if size < 0:
            size = len(self._body)
        result, self._body = self._body[:size], self._body[size:]
        return result

    def geturl(self) -> str:
        return self._url

    def getcode(self) -> int:
        return self.status

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


class FakeOpener:
    def __init__(self, mapping):
        self.mapping = mapping
        self.requested = []

    def open(self, request, timeout=0):
        self.requested.append(request.full_url)
        outcome = self.mapping[request.full_url]
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


def response_map(overrides=None):
    defaults = {
        "isa-database-license": b"CC0 1.0 Universal\n",
        "isa-database-notice": b"Third party notice: AMD; LLVM; RISC-V; Power ISA\n",
        "isa-database-manifest": json.dumps({
            "generated": "2026-11-25",
            "records": 6691,
            "architectures": {"x86": 957},
            "sha256": {"x86.json": ISA_X86_PUBLISHER_DECLARED_SHA256},
        }).encode(),
        "isa-database-data-page": b"x86.json NOTICE CC0 1.0",
        "x86-64-net-about": b"insn.json CC BY 4.0 Apache License 2.0 Clang",
        "x86-64-net-insn-notice": b"Intel XED Clang 23.1.2 Apache License",
        "x86-64-net-xed-license": b"X" * 10027,
        "x86-64-net-llvm-license": b"L" * 15140,
        "binprey-pinned-dataset-card": (
            f"---\nlicense: mit\n---\ncommit={BINPREY_PINNED_COMMIT}\n".encode()
        ),
        "binprey-pinned-license-file": b"MIT License\n",
        "binprey-pinned-notice-file": b"Dataset contributor notice\n",
    }
    if overrides:
        defaults.update(overrides)
    return defaults


class PublisherPinCaptureTests(unittest.TestCase):
    def _capture(self, overrides=None):
        payloads = response_map(overrides)
        captured = []
        for source in SOURCES:
            body = payloads[source["id"]]
            captured.append({
                "id": source["id"], "role": source["role"], "url": source["url"],
                "final_url": source["url"], "required": source["required"], "status": "CAPTURED", "http_status": 200,
                "byte_count": len(body), "sha256": hashlib.sha256(body).hexdigest(),
                "headers": {}, "body_retained": False, "_body_for_validation": body,
            })
        return captured

    def test_source_allowlist_is_metadata_only(self):
        forbidden = ("/x86.json", "/insn.json", ".parquet", ".jsonl", ".zip", ".tar")
        for source in SOURCES:
            self.assertTrue(source["url"].startswith("https://"))
            self.assertFalse(any(token in source["url"].lower() for token in forbidden))


    def test_huggingface_metadata_urls_use_pinned_raw_route_not_redirecting_resolve(self):
        hf_sources = [item for item in SOURCES if item["id"].startswith("binprey-")]
        self.assertEqual(len(hf_sources), 3)
        for item in hf_sources:
            self.assertIn("/raw/" + BINPREY_PINNED_COMMIT + "/", item["url"])
            self.assertNotIn("/resolve/", item["url"])

    def test_fixed_per_file_limits_fit_within_aggregate_cap(self):
        self.assertLessEqual(sum(item["max_bytes"] for item in SOURCES), MAX_TOTAL_BYTES)

    def test_license_text_checks_fail_closed_on_invalid_utf8(self):
        self.assertFalse(capture_module._contains(b"\xffCC0 1.0", "CC0 1.0"))

    def test_site_llvm_license_copy_matches_clang_headers_subtree_pin(self):
        captured = self._capture()
        site_copy = next(x for x in captured if x["id"] == "x86-64-net-llvm-license")
        clang_subtree_digest = "e" * 64
        site_copy["sha256"] = clang_subtree_digest
        with patch.object(capture_module, "LLVM_UPSTREAM_LICENSE_SHA256", "f" * 64), \
             patch.object(capture_module, "CLANG_UPSTREAM_LICENSE_SHA256", clang_subtree_digest):
            evaluation = evaluate_capture(captured)
        self.assertTrue(
            evaluation["checks"]["x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256"]
        )

    def test_site_llvm_license_copy_rejects_root_llvm_digest_when_clang_subtree_is_expected(self):
        captured = self._capture()
        site_copy = next(x for x in captured if x["id"] == "x86-64-net-llvm-license")
        site_copy["sha256"] = "f" * 64
        with patch.object(capture_module, "LLVM_UPSTREAM_LICENSE_SHA256", "f" * 64), \
             patch.object(capture_module, "CLANG_UPSTREAM_LICENSE_SHA256", "e" * 64):
            evaluation = evaluate_capture(captured)
        self.assertFalse(
            evaluation["checks"]["x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256"]
        )

    def test_llvm_root_and_clang_subtree_license_pins_are_distinct_and_exact(self):
        self.assertEqual(
            LLVM_UPSTREAM_LICENSE_SHA256,
            "8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee",
        )
        self.assertEqual(
            CLANG_UPSTREAM_LICENSE_SHA256,
            "ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47",
        )
        self.assertRegex(LLVM_UPSTREAM_LICENSE_SHA256, r"^[0-9a-f]{64}$")
        self.assertRegex(CLANG_UPSTREAM_LICENSE_SHA256, r"^[0-9a-f]{64}$")
        self.assertNotEqual(LLVM_UPSTREAM_LICENSE_SHA256, CLANG_UPSTREAM_LICENSE_SHA256)

    def test_fixed_xed_upstream_digest_is_sha256_not_git_blob_id(self):
        self.assertEqual(len(XED_UPSTREAM_LICENSE_SHA256), 64)
        self.assertRegex(XED_UPSTREAM_LICENSE_SHA256, r"^[0-9a-f]{64}$")

    def test_fetch_hashes_exact_response_bytes(self):
        source = SOURCES[0]
        body = b"raw license\r\n"
        fake = FakeOpener({source["url"]: FakeResponse(body, source["url"])})
        result = fetch_metadata(source, fake)
        self.assertEqual(result["status"], "CAPTURED")
        self.assertEqual(result["byte_count"], len(body))
        self.assertEqual(result["sha256"], hashlib.sha256(body).hexdigest())
        self.assertFalse(result["body_retained"])

    def test_fetch_rejects_redirect(self):
        source = SOURCES[0]
        redirect = HTTPError(source["url"], 302, "Redirect", {}, io.BytesIO())
        fake = FakeOpener({source["url"]: redirect})
        result = fetch_metadata(source, fake)
        self.assertEqual(result["status"], "HTTP_ERROR")
        self.assertEqual(result["http_status"], 302)
        self.assertIsNone(result["sha256"])

    def test_fetch_rejects_unallowlisted_source_even_when_https(self):
        source = dict(SOURCES[0], url="https://example.invalid/private-data.json")
        with self.assertRaisesRegex(ValueError, "fixed metadata allowlist"):
            fetch_metadata(source, FakeOpener({}))

    def test_fetch_rejects_per_file_limit_expansion(self):
        source = dict(SOURCES[0], max_bytes=SOURCES[0]["max_bytes"] + 1)
        with self.assertRaisesRegex(ValueError, "fixed per-file bound"):
            fetch_metadata(source, FakeOpener({}))

    def test_fetch_rejects_metadata_over_per_file_limit(self):
        source = dict(SOURCES[0], max_bytes=3)
        fake = FakeOpener({source["url"]: FakeResponse(b"more", source["url"])})
        result = fetch_metadata(source, fake)
        self.assertEqual(result["status"], "REJECTED")
        self.assertIsNone(result["sha256"])

    def test_evidence_evaluator_records_declared_hash_as_unverified(self):
        captured = self._capture()
        evaluation = evaluate_capture(captured)
        self.assertEqual(
            evaluation["isa_manifest_facts"]["publisher_declared_x86_json_sha256"],
            ISA_X86_PUBLISHER_DECLARED_SHA256,
        )
        self.assertFalse(evaluation["isa_manifest_facts"]["publisher_declared_digest_independently_verified"])

    def test_binprey_generator_license_does_not_imply_dataset_rights(self):
        captured = self._capture()
        evaluation = evaluate_capture(captured)
        self.assertFalse(evaluation["binprey_rights_chain_verified"])
        self.assertFalse(evaluation["b1_gate_met"])
        self.assertEqual(evaluation["b1_status"], "PARTIAL_BLOCKED")

    def test_b2_is_never_authorized_by_b1_capture(self):
        captured = self._capture()
        evaluation = evaluate_capture(captured)
        self.assertFalse(evaluation["b2_authorized"])
        self.assertEqual(evaluation["b2_status"], "BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED")

    def test_rights_gate_stays_blocked_even_when_metadata_identity_checks_pass(self):
        captured = self._capture()
        xed_body = next(x["_body_for_validation"] for x in captured if x["id"] == "x86-64-net-xed-license")
        llvm_body = next(x["_body_for_validation"] for x in captured if x["id"] == "x86-64-net-llvm-license")
        with patch.object(capture_module, "XED_UPSTREAM_LICENSE_SHA256", hashlib.sha256(xed_body).hexdigest()), \
             patch.object(capture_module, "LLVM_UPSTREAM_LICENSE_SHA256", "f" * 64), \
             patch.object(capture_module, "CLANG_UPSTREAM_LICENSE_SHA256", hashlib.sha256(llvm_body).hexdigest()):
            evaluation = evaluate_capture(captured)
        self.assertTrue(evaluation["checks"]["x86_site_xed_license_matches_b0_upstream_sha256"])
        self.assertTrue(evaluation["checks"]["x86_site_llvm_license_copy_matches_clang_headers_subtree_b0_sha256"])
        self.assertFalse(evaluation["binprey_rights_chain_verified"])
        self.assertFalse(evaluation["b1_gate_met"])
        self.assertFalse(evaluation["b2_authorized"])

    def test_report_has_no_data_requests_or_retained_payloads(self):
        captured = self._capture()
        report = build_report(captured, commit="abc", ref="refs/heads/audit/test")
        self.assertEqual(report["evaluation"]["dataset_files_requested"], [])
        self.assertFalse(report["evaluation"]["dataset_files_or_payload_retained"])
        self.assertFalse(report["evaluation"]["dataset_parsing_performed"])
        self.assertTrue(all(not item["body_retained"] for item in report["files"]))

    def test_report_validator_accepts_blocked_b1_without_promoting_it(self):
        captured = self._capture()
        report = build_report(captured)
        self.assertEqual(validate_report(report), [])
        self.assertEqual(report["evaluation"]["b1_status"], "PARTIAL_BLOCKED")

    def test_required_capture_status_is_incomplete_when_required_endpoint_fails(self):
        captured = self._capture()
        failed = next(x for x in captured if x["id"] == "isa-database-license")
        failed.update(status="NETWORK_ERROR", http_status=None, byte_count=None, sha256=None, error="gaierror")
        failed.pop("_body_for_validation", None)
        report = build_report(captured)
        self.assertFalse(report["evaluation"]["required_metadata_capture_complete"])
        self.assertEqual(report["evaluation"]["capture_operational_status"], "REQUIRED_METADATA_CAPTURE_INCOMPLETE")
        self.assertEqual(validate_report(report), [])

    def test_required_content_checks_fail_capture_even_when_required_http_200(self):
        captured = self._capture()
        notice = next(x for x in captured if x["id"] == "isa-database-notice")
        notice_body = b""
        notice.update(
            status="CAPTURED", http_status=200, byte_count=0,
            sha256=hashlib.sha256(notice_body).hexdigest(),
            _body_for_validation=notice_body,
        )
        report = build_report(captured)
        evaluation = report["evaluation"]
        self.assertTrue(evaluation["required_metadata_capture_complete"])
        self.assertFalse(evaluation["required_metadata_content_checks_pass"])
        self.assertEqual(evaluation["capture_operational_status"], "REQUIRED_METADATA_CONTENT_CHECKS_FAILED")
        self.assertEqual(validate_report(report), [])

    def test_report_validator_rejects_spoofed_required_capture_pass(self):
        captured = self._capture()
        failed = next(x for x in captured if x["id"] == "isa-database-license")
        failed.update(status="NETWORK_ERROR", http_status=None, byte_count=None, sha256=None, error="gaierror")
        failed.pop("_body_for_validation", None)
        report = build_report(captured)
        report["evaluation"]["required_metadata_capture_complete"] = True
        report["evaluation"]["capture_operational_status"] = "REQUIRED_METADATA_CAPTURE_PASS"
        self.assertTrue(any("required_metadata_capture_complete" in e for e in validate_report(report)))

    def test_report_validator_rejects_spoofed_content_check_pass(self):
        report = build_report(self._capture())
        report["evaluation"]["required_metadata_content_checks_pass"] = True
        report["evaluation"]["capture_operational_status"] = "REQUIRED_METADATA_CAPTURE_AND_CONTENT_PASS"
        self.assertTrue(any("required_metadata_content_checks_pass" in e for e in validate_report(report)))

    def test_report_validator_rejects_noncanonical_denylist(self):
        report = build_report(self._capture())
        report["network_denylist_patterns"].remove("/insn.json")
        self.assertTrue(any("denylist_patterns" in e for e in validate_report(report)))

    def test_report_validator_rejects_non_utc_timestamp(self):
        report = build_report(self._capture())
        report["captured_at_utc"] = "2026-12-03T12:00:00+02:00"
        self.assertTrue(any("must be UTC" in e for e in validate_report(report)))

    def test_report_validator_rejects_dataset_url_in_allowlist(self):
        captured = self._capture()
        report = build_report(captured)
        report["network_allowlist"].append("https://x86-64.net/data/insn.json")
        self.assertTrue(any("fixed metadata-only" in e for e in validate_report(report)))

    def test_report_validator_rejects_b2_authorization(self):
        captured = self._capture()
        report = build_report(captured)
        report["evaluation"]["b2_authorized"] = True
        self.assertTrue(any("never authorize B.2" in e for e in validate_report(report)))

    def test_report_validator_rejects_b1_self_adjudication(self):
        captured = self._capture()
        report = build_report(captured)
        report["evaluation"]["b1_gate_met"] = True
        report["evaluation"]["b1_status"] = "COMPLETE"
        self.assertTrue(any("cannot self-adjudicate" in e for e in validate_report(report)))

    def test_report_validator_rejects_retained_body(self):
        captured = self._capture()
        report = build_report(captured)
        report["files"][0]["body_retained"] = True
        self.assertTrue(any("must not be retained" in e for e in validate_report(report)))

    def test_manifest_nested_wrong_types_fail_closed_without_crashing(self):
        malformed = json.dumps({
            "generated": "2026-11-25",
            "records": 6691,
            "architectures": None,
            "sha256": [],
        }).encode("utf-8")
        evaluation = evaluate_capture(self._capture({"isa-database-manifest": malformed}))
        self.assertFalse(evaluation["checks"]["isa_manifest_json_valid"])
        self.assertFalse(evaluation["checks"]["isa_manifest_is_expected_snapshot"])
        self.assertFalse(evaluation["b1_gate_met"])

    def test_manifest_duplicate_json_keys_fail_closed(self):
        duplicate = (
            b'{"generated":"2026-11-25","records":6691,'
            b'"architectures":{"x86":957},"architectures":{"x86":1},'
            b'"sha256":{"x86.json":"' + ISA_X86_PUBLISHER_DECLARED_SHA256.encode("ascii") + b'"}'
        )
        evaluation = evaluate_capture(self._capture({"isa-database-manifest": duplicate}))
        self.assertFalse(evaluation["checks"]["isa_manifest_json_valid"])
        self.assertFalse(evaluation["checks"]["isa_manifest_is_expected_snapshot"])

    def test_isa_notice_invalid_utf8_fails_closed(self):
        evaluation = evaluate_capture(self._capture({"isa-database-notice": bytes([0xff]) + b"third-party notice"}))
        self.assertFalse(evaluation["checks"]["isa_notice_present_and_nonempty"])
        self.assertFalse(evaluation["required_metadata_content_checks_pass"])

    def test_binprey_card_invalid_utf8_fails_closed(self):
        evaluation = evaluate_capture(self._capture({
            "binprey-pinned-dataset-card": b"license: mit\xff"
        }))
        self.assertFalse(evaluation["checks"]["binprey_card_declares_mit_metadata"])

    def test_report_validator_binds_each_identifier_to_its_exact_url_and_role(self):
        report = build_report(self._capture())
        report["files"][0]["url"] = report["files"][1]["url"]
        report["files"][0]["role"] = "substituted_role"
        errors = validate_report(report)
        self.assertTrue(any("URL does not match fixed source" in e for e in errors))
        self.assertTrue(any("role does not match fixed source" in e for e in errors))

    def test_report_validator_rejects_captured_final_url_mismatch(self):
        report = build_report(self._capture())
        report["files"][0]["final_url"] = "https://redirect.invalid/target"
        self.assertTrue(any("final URL must equal" in e for e in validate_report(report)))

    def test_report_validator_rejects_captured_non_200_status(self):
        report = build_report(self._capture())
        report["files"][0]["http_status"] = 206
        self.assertTrue(any("must have HTTP 200" in e for e in validate_report(report)))

    def test_report_validator_rejects_boolean_as_byte_count(self):
        report = build_report(self._capture())
        report["files"][0]["byte_count"] = True
        self.assertTrue(any("byte count is invalid" in e for e in validate_report(report)))

    def test_report_validator_rejects_duplicate_source_identifiers(self):
        report = build_report(self._capture())
        report["files"][1]["id"] = report["files"][0]["id"]
        self.assertTrue(any("duplicate source identifier" in e for e in validate_report(report)))

    def test_report_validator_handles_non_string_allowlist_entries(self):
        report = build_report(self._capture())
        report["network_allowlist"][0] = {"url": report["network_allowlist"][0]}
        self.assertTrue(any("network_allowlist" in e for e in validate_report(report)))


if __name__ == "__main__":
    unittest.main(verbosity=2)
