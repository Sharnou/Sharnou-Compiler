"""R2.7.8 source acquisition provenance and evidence-binding closure tests."""
from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

from Tools.R2_7 import write_evidence_binding

ROOT = Path(__file__).resolve().parents[2]
REGISTER = ROOT / "Docs/H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json"
SOURCE_TOOL_PATHS = {
    ".github/workflows/intel-sdm-source-pin.yml",
    "Tests/Test-IntelSdmSourceManifest.ps1",
    "Tools/E3_6_3/Acquire-IntelSdmManifest.ps1",
    "Tools/E3_6_3/IntelSourcePin.psm1",
    "Tools/E3_6_3/IndependentIntelDigest.psm1",
    "Tools/E3_6_3/Verify-IntelSdmManifest.ps1",
}


def load_register() -> dict:
    return json.loads(REGISTER.read_text(encoding="utf-8"))


class R278SourceAcquisitionEvidenceTests(unittest.TestCase):
    def test_all_source_pin_implementation_inputs_are_bound_by_exact_head_writer(self):
        selected = set(write_evidence_binding.tracked_input_paths())
        self.assertTrue(SOURCE_TOOL_PATHS.issubset(selected))
        a3_evidence_paths = {
            "Docs/H4.0-E.3.6.3-A3-Intel-CPUID-Stepping-Transcription.json",
            "Docs/H4.0-E.3.6.3-A3.2-CPUID-Stepping-Transcription-and-Verification.md",
            "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json",
            "Docs/H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json",
        }
        self.assertTrue(a3_evidence_paths.issubset(selected))
        for relative in sorted(a3_evidence_paths):
            with self.subTest(a3_evidence_path=relative):
                binding = write_evidence_binding.bind_source_file(relative)
                self.assertEqual(binding["path"], relative)
                self.assertRegex(binding["git_blob_sha1"], r"^[0-9a-f]{40}$")
                self.assertRegex(binding["canonical_blob_sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(binding["canonical_blob_bytes"], 0)
        for relative in sorted(SOURCE_TOOL_PATHS):
            with self.subTest(path=relative):
                binding = write_evidence_binding.bind_source_file(relative)
                self.assertEqual(binding["path"], relative)
                self.assertRegex(binding["git_blob_sha1"], r"^[0-9a-f]{40}$")
                self.assertRegex(binding["canonical_blob_sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(binding["canonical_blob_bytes"], 0)

    def test_all_official_intel_sdm_volumes_are_byte_pinned(self):
        register = load_register()
        documents = register["intel"]["volumes"]
        pinned = [item for item in documents if item.get("status") == "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED"]
        expected = [
            ("1", "253665-093US"),
            ("2A", "253666-093US"),
            ("2B", "253667-093US"),
            ("2C", "326018-093US"),
            ("2D", "334569-093US"),
            ("3A", "253668-093US"),
            ("3B", "253669-093US"),
            ("3C", "326019-093US"),
            ("3D", "332831-093US"),
            ("4", "335592-093US"),
        ]
        self.assertEqual([(item["volume"], item["document_id"]) for item in pinned], expected)
        for item in pinned:
            with self.subTest(document=item["document_id"]):
                self.assertRegex(item["sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(item["byte_length"], 131072)
                self.assertEqual(item["http_status"], 200)
                self.assertEqual(item["content_type"], "application/pdf")
                self.assertEqual(item["independent_reverification"]["status"], "PASS")
                self.assertTrue(item["independent_reverification"]["matched_byte_length_and_sha256"])
        changes = register["intel"]["documentation_changes"]
        self.assertEqual(changes["document_number"], "252046-085")
        self.assertEqual(changes["revision"], "085")
        self.assertEqual(changes["status"], "BYTE_PINNED_AND_IDENTITY_RESOLVED")
        self.assertRegex(changes["sha256"], r"^[0-9a-f]{64}$")
        self.assertGreater(changes["byte_length"], 131072)


    def test_source_pin_manifest_and_independent_transport_evidence_are_exactly_bound(self):
        register = load_register()
        acquisition = register["intel"]["acquisition_evidence"]
        self.assertEqual(acquisition["status"], "PASS")
        self.assertEqual(acquisition["workflow_run_id"], 47001957067)
        self.assertEqual(acquisition["source_pin_tool_commit"], "11f738f65aefc216297bf9f4c693992e838c925f")
        self.assertEqual(acquisition["artifact_id"], 15669963696)
        self.assertEqual(acquisition["artifact_zip_sha256"], "9686a59c873f61bb4b8c7ff3b5d39de83350cc90abf776103ec62edb59f71a0c")
        self.assertEqual(acquisition["manifest_file"]["sha256"], "ce6a63bf021155ce7bd0a64d700394f402bfa0ed0f01bd59e753acc0846f0285")
        self.assertEqual(acquisition["independent_verification_file"]["sha256"], "8f802975c5b63d797a35908b17966402ac0099ffad5dd2c3fd03399e386093cc")
        self.assertEqual(acquisition["acquisition_transport"], "System.Net.HttpClient")
        self.assertEqual(acquisition["independent_verification_transport"], "System.Net.HttpWebRequest")
        self.assertEqual(acquisition["downloaded_documents"], 4)
        self.assertEqual(acquisition["independently_reverified_documents"], 4)
        self.assertFalse(acquisition["raw_pdf_files_persisted_or_uploaded"])

        a2 = register["intel"]["a2_acquisition_evidence"]
        self.assertEqual(a2["status"], "PASS")
        self.assertEqual(a2["source_pin_tool_commit"], "88c538f78597a5c9f42a58bf596952c9664cd822")
        self.assertEqual(a2["workflow_run_id"], 47058584672)
        self.assertEqual(a2["artifact_id"], 15695639245)
        self.assertEqual(a2["artifact_zip_sha256"], "b479209c99cf61b30c231a6bab0ba5a829a2dfc449696c60f8c044f8ffe60477")
        self.assertEqual(a2["manifest_file"]["sha256"], "b67824995c89a8e3bb48fd8d5f7dea3b021c77fdb1ff545e5cdea3ceacf09b2c")
        self.assertEqual(a2["independent_verification_file"]["sha256"], "26f07b78df52f4dc12a0209ceb4f58e0009e4aeab575759c15e6f60b8e4a626d")
        self.assertEqual(a2["acquisition_transport"], "System.Net.HttpClient")
        self.assertEqual(a2["independent_verification_transport"], "System.Net.HttpWebRequest")
        self.assertEqual(a2["downloaded_documents"], 11)
        self.assertEqual(a2["independently_reverified_documents"], 11)
        self.assertEqual(a2["unit_tests"], "21/21 PASS")
        self.assertFalse(a2["raw_pdf_files_persisted_or_uploaded"])


    def test_manifest_hashes_and_lengths_match_repeated_byte_acquisition_records(self):
        register = load_register()
        acquisition = register["intel"]["a2_acquisition_evidence"]
        by_id = {item["document_id"]: item for item in register["intel"]["volumes"]}
        expected = {
            "253665-093US": (3656572, "f6ffc430dfa2dada4f791b1ecb462810e59827befe9a9c23f9160941eea642f9"),
            "253666-093US": (3404694, "87c5acb6f27e24d9d364841a0d2346c91a8482e36f403409954e2d2a8c817bac"),
            "253667-093US": (6915682, "a261998ace8e07f624bf3e2486bb6cfe950fb8be8d0dc9631bcecb4c5ec953e4"),
            "326018-093US": (3298721, "86651d693340a6fedb9851e459945eafbab83a877d4bbe2e4575fcfdb531bb68"),
            "334569-093US": (1814965, "17b632da847e4757448e8afc950487b5d489da6c238de4551dc8cf6f799d3dcd"),
            "253668-093US": (3365377, "310c6a64513e8095abfc32b6a158539560f499d53444050343022f7dda240211"),
            "253669-093US": (3152497, "a8335f8ccb8b2e82ac51a8ff31360699fc33f334e66133e822038702f52cd276"),
            "326019-093US": (2174145, "8272d3a4d89306060007a3fd26fab99e29b28ba2a5052c8383278991c205d394"),
            "332831-093US": (1659059, "3c85eb2ebdef9ecde252ec63c16615075b35c5dc843b544508d950de2876e11e"),
            "335592-093US": (3008109, "79f54b67b9bb3836856f04e0c45f50406c4d4b932c64800eb788b6b705a83dbd"),
        }
        self.assertEqual(acquisition["independently_reverified_documents"], 11)
        self.assertTrue(set(expected).issubset(by_id))
        for document_id, (byte_length, digest) in expected.items():
            with self.subTest(document_id=document_id):
                self.assertEqual(by_id[document_id]["byte_length"], byte_length)
                self.assertEqual(by_id[document_id]["sha256"], digest)
                self.assertEqual(by_id[document_id]["independent_reverification"]["status"], "PASS")
                self.assertTrue(by_id[document_id]["independent_reverification"]["matched_byte_length_and_sha256"])
        changes = register["intel"]["documentation_changes"]
        self.assertEqual(changes["byte_length"], 8377637)
        self.assertEqual(changes["sha256"], "74700796277bb34a5f7d6fb8021d8eec2f20cd5ed8c1cd544a49a15fc34bb8ec")
        self.assertEqual(changes["independent_reverification"]["status"], "PASS")


    def test_a3_cpu_profile_contract_separates_architectural_decode_from_sku_errata(self):
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        register = json.loads(path.read_text(encoding="utf-8"))
        contract = register["scope_contract"]
        self.assertEqual(contract["decoder_model"], "VENDOR_NEUTRAL_AMD64_ARCHITECTURAL_DECODER")
        self.assertEqual(contract["target_product_sku_scope"], "NOT_SELECTED")
        self.assertFalse(contract["product_sku_specific_execution_errata_are_universal_decoder_oracle"])
        self.assertIn("vendor_id", contract["architecture_decode_profile_dimensions"])
        self.assertIn("architectural_extension_feature_set", contract["architecture_decode_profile_dimensions"])
        self.assertEqual(register["status"], "A3_3_TARGETED_ITEM_ADJUDICATION_COMPLETE_A3_4_0_CENSUS_WINDOWS_QUALIFIED_FULL_CATALOG_CLOSURE_PENDING")
        self.assertEqual(register["a3_0_exit_status"]["source_byte_pin_count"], 0)
        self.assertEqual(register["a3_0_exit_status"]["item_level_errata_adjudicated"], 0)
        self.assertFalse(register["a3_0_exit_status"]["corpus_frozen"])

    def test_a3_specification_update_seed_documents_are_byte_pinned_and_independently_verified(self):
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        register = json.loads(path.read_text(encoding="utf-8"))
        candidates = register["source_discovery"]["candidates"]
        self.assertEqual(len(candidates), 3)
        expected = {
            ("682436", "041", "October 2026"): (1394316, "fd9a1a7765d25aef72bf5883b9524f8652e4af5d088b033a01b4d0fd598a02a7"),
            ("792254", "026", "November 2026"): (1276680, "281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a"),
            ("834774", "025", "November 2026"): (1373186, "1dda00ee76a3f8ac87e6127e31ec935c2ea90e9200f53b95d30599c3049758d7"),
        }
        actual = {(x["document_number"], x["revision"], x["publication_date"]) for x in candidates}
        self.assertEqual(actual, set(expected))
        for candidate in candidates:
            byte_length, digest = expected[(candidate["document_number"], candidate["revision"], candidate["publication_date"])]
            with self.subTest(document=candidate["document_number"]):
                self.assertEqual(candidate["status"], "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED")
                self.assertEqual(candidate["source_document_id"], candidate["document_number"] + "-" + candidate["revision"])
                self.assertEqual(candidate["byte_length"], byte_length)
                self.assertEqual(candidate["raw_pdf_sha256"], digest)
                self.assertEqual(candidate["http_status"], 200)
                self.assertEqual(candidate["content_type"], "application/pdf")
                self.assertEqual(candidate["independent_reverification"]["status"], "PASS")
                self.assertTrue(candidate["independent_reverification"]["matched_byte_length_and_sha256"])
                self.assertEqual(candidate["first_acquisition_transport"], "System.Net.HttpClient")
                self.assertEqual(candidate["independent_verification_transport"], "System.Net.HttpWebRequest")
                self.assertFalse(candidate["raw_pdf_retained_or_uploaded"])
                self.assertEqual(candidate["source_transcription_status"], "PENDING_INDEPENDENT_REVIEW")

    def test_a3_1_acquisition_artifact_binds_the_fourteen_document_run(self):
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        register = json.loads(path.read_text(encoding="utf-8"))
        evidence = register["a3_1_acquisition_evidence"]
        self.assertEqual(evidence["status"], "PASS")
        self.assertEqual(evidence["source_tool_commit"], "6b650951e5e295552e186ff030fc78200fe6f213")
        self.assertEqual(evidence["source_tree"], "38a34911b2d15b38417a2b6c57359b7bd673ef07")
        self.assertEqual(evidence["workflow_run_id"], 47061212933)
        self.assertEqual(evidence["job_id"], 144096897121)
        self.assertEqual(evidence["artifact_id"], 15696673899)
        self.assertEqual(evidence["artifact_zip_sha256"], "9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3")
        self.assertEqual(evidence["manifest_file"]["sha256"], "799ae80dd060ec3bb24ca7a0ce3fd0a915a57d73c1439ee0594a0a28c3af3936")
        self.assertEqual(evidence["independent_verification_file"]["sha256"], "85c4f5800327c3f2e7308984a6b20ae5367cd497687da22faef5e8c3fb77e6d8")
        self.assertEqual(evidence["manifest_document_count"], 14)
        self.assertEqual(evidence["independently_reverified_document_count"], 14)
        self.assertEqual(evidence["product_specification_updates_pinned"], 3)
        self.assertEqual(evidence["unit_tests"], "22/22 PASS")
        self.assertFalse(evidence["raw_pdf_files_persisted_or_uploaded"])

    def test_a3_2_cpuid_rows_bind_exact_pinned_sources_and_preserve_all_product_lines(self):
        from Tools.E3_6_3.cpuid_signature import decode_cpuid_signature
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-CPUID-Stepping-Transcription.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        source_path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        source_register = json.loads(source_path.read_text(encoding="utf-8"))
        source_by_doc = {x["document_number"]: x for x in source_register["source_discovery"]["candidates"]}
        rows = data["transcription_rows"]
        self.assertEqual(len(rows), 17)
        counts = {"682436": 7, "792254": 3, "834774": 7}
        for doc, expected_count in counts.items():
            self.assertEqual(sum(1 for row in rows if row["document_number"] == doc), expected_count)
        for row in rows:
            with self.subTest(row=row["record_id"]):
                source = source_by_doc[row["document_number"]]
                self.assertEqual(row["source_pdf_sha256"], source["raw_pdf_sha256"])
                self.assertEqual(row["source_pdf_byte_length"], source["byte_length"])
                self.assertGreater(row["source_printed_page"], 0)
                self.assertEqual(row["source_transcription_status"], "TRANSCRIBED_FROM_PINNED_OFFICIAL_PDF")
                self.assertEqual(decode_cpuid_signature(row["canonical_cpuid_signature"]), row["independently_recomputed_fields"])

    def test_a3_2_independent_bitstring_decoder_matches_primary_mask_shift_decoder(self):
        import re
        from Tools.E3_6_3.cpuid_signature import decode_cpuid_signature
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-CPUID-Stepping-Transcription.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        rows = data["transcription_rows"]

        def independent_bit_slice_decode(signature):
            if not isinstance(signature, str) or re.fullmatch(r"0[xX][0-9a-fA-F]{1,8}", signature) is None:
                raise ValueError("bad signature")
            bits = f"{int(signature, 16):032b}"
            base_family = int(bits[20:24], 2)
            extended_family = int(bits[4:12], 2)
            extended_model = int(bits[12:16], 2)
            base_model = int(bits[24:28], 2)
            return {
                "reserved_31_28": int(bits[0:4], 2),
                "extended_family_27_20": extended_family,
                "extended_model_19_16": extended_model,
                "reserved_15_14": int(bits[16:18], 2),
                "processor_type_13_12": int(bits[18:20], 2),
                "family_code_11_8": base_family,
                "model_number_7_4": base_model,
                "stepping_id_3_0": int(bits[28:32], 2),
                "normalized_family": base_family + extended_family if base_family == 0xF else base_family,
                "normalized_model": ((extended_model << 4) | base_model) if base_family in (0x6, 0xF) else base_model,
            }

        qualification = data["qualification"]
        self.assertEqual(qualification["status"], "EXACT_HEAD_WINDOWS_QUALIFIED")
        self.assertEqual(qualification["tests"]["a3_2_row_count"], 17)
        self.assertEqual(qualification["tests"]["a3_2_dual_algorithm_checks"], "17/17 PASS")
        for row in rows:
            with self.subTest(row=row["record_id"]):
                primary = decode_cpuid_signature(row["canonical_cpuid_signature"])
                independent = independent_bit_slice_decode(row["canonical_cpuid_signature"])
                self.assertEqual(primary, independent)
                self.assertEqual(primary, row["independently_recomputed_fields"])
                self.assertEqual(row["independent_check"]["status"], "PASS")
                self.assertEqual(row["independent_check"]["verified_in_workflow_run"], qualification["workflow_run_id"])
                self.assertEqual(row["independent_check"]["exact_head"], qualification["head_sha"])
                self.assertEqual(row["independent_check"]["second_human_reviewer"], "NOT_CLAIMED")

    def test_a3_2_cpuid_transcription_keeps_product_stepping_and_signature_distinct(self):
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-CPUID-Stepping-Transcription.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        rows = data["transcription_rows"]
        self.assertEqual(len({x["record_id"] for x in rows}), 17)
        self.assertGreater(len({x["canonical_cpuid_signature"] for x in rows}), 1)
        self.assertTrue(any(x["canonical_cpuid_signature"] == "0x00090672" for x in rows))
        self.assertTrue(any(x["canonical_cpuid_signature"] == "0x00090672" and x["product_line"] == "ADL-HX 8+8" for x in rows))
        self.assertTrue(any(x["source_stepping_label"] == "C0" and x["canonical_cpuid_signature"] == "0x000A06A4" for x in rows))
        self.assertTrue(any(x["source_stepping_label"] == "A1" and x["canonical_cpuid_signature"] == "0x000C0652" for x in rows))
        self.assertTrue(any(x["source_stepping_label"] == "A0" and x["canonical_cpuid_signature"] == "0x000B0650" for x in rows))
        self.assertTrue(all(x["target_profile_status"] == "NOT_SELECTED_BY_THIS_MILESTONE" for x in rows))

    def test_a3_2_rejects_malformed_cpuid_signature_literals(self):
        from Tools.E3_6_3.cpuid_signature import decode_cpuid_signature
        for value in ("90672", "0x", "0x100000000", "0xGGGG", None, 0x90672):
            with self.subTest(value=value):
                with self.assertRaises((TypeError, ValueError)):
                    decode_cpuid_signature(value)

    def test_a3_classification_contract_fails_closed_on_unresolved_decode_impact(self):
        path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        register = json.loads(path.read_text(encoding="utf-8"))
        classifications = {x["id"]: x for x in register["item_classifications"]}
        required = {
            "DECODE_RULE_CHANGE",
            "FEATURE_ENUMERATION_OR_GATING",
            "PRODUCT_EXECUTION_ERRATUM",
            "DOCUMENTATION_ONLY_CHANGE",
            "NO_DECODER_IMPACT",
            "UNRESOLVED_POTENTIAL_DECODER_IMPACT",
        }
        self.assertEqual(set(classifications), required)
        self.assertEqual(classifications["UNRESOLVED_POTENTIAL_DECODER_IMPACT"]["corpus_effect"].split(".")[0], "BLOCKS A3 closure for the affected family/feature scope and cannot enter a PASS denominator")
        self.assertIn("No owner signature", (ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Contract.md").read_text(encoding="utf-8"))

    def test_unpinned_sources_rights_issues_and_corpus_freeze_stay_fail_closed(self):
        register = load_register()
        self.assertFalse(register["global_byte_status"]["corpus_frozen"])
        self.assertEqual(register["global_byte_status"]["corpus_vectors_derived"], 0)
        self.assertEqual(register["amd"]["rights_review"]["status"], "REQUIRED_BEFORE_AMD_SOURCE_IS_USED_TO_DERIVE_OR_PUBLISH_CORPUS")
        self.assertEqual(register["status"], "INTEL_SDMS_PINNED_SPECIFICATION_UPDATE_SET_PARTIAL")
        self.assertEqual(register["intel"]["documentation_changes"]["status"], "BYTE_PINNED_AND_IDENTITY_RESOLVED")
        self.assertEqual(register["global_byte_status"]["raw_pdf_sha256_values_obtained"], 26)
        self.assertEqual(register["global_byte_status"]["independent_reverification_count"], 26)
        self.assertEqual(register["global_byte_status"]["source_page_count"], 0)
        self.assertEqual(register["global_byte_status"]["corpus_vectors_derived"], 0)
        self.assertFalse(register["global_byte_status"]["corpus_frozen"])
        a341 = register["intel"]["specification_update_discovery"]["current_result"]
        self.assertEqual(a341["expected_candidate_count"], 35)
        self.assertEqual(a341["candidate_pinned_total"], 15)
        self.assertEqual(a341["additional_candidates_pinned"], 12)
        self.assertEqual(a341["additional_candidates_blocked"], 20)
        self.assertEqual(a341["full_46_document_inventory_pinned"], 26)
        self.assertEqual(a341["full_46_document_inventory_blocked"], 20)
        self.assertFalse(a341["source_set_complete"])


    def test_a3_4_1_complete_per_document_ledger_is_partial_and_fail_closed(self):
        register = load_register()
        discovery = register["intel"]["specification_update_discovery"]
        result = discovery["current_result"]
        self.assertEqual(discovery["inventory_status"], "Every one of 35 numeric candidates has a row. The 20 unpinned candidates remain explicitly BLOCKED and are excluded from the byte-pin PASS count.")
        self.assertEqual(result["status"], "PARTIAL")
        self.assertTrue(result["manifest_ledger_complete"])
        self.assertEqual(result["expected_candidate_count"], 35)
        self.assertEqual(result["candidate_pinned_total"], 15)
        self.assertEqual(result["additional_candidates_pinned"], 12)
        self.assertEqual(result["additional_candidates_blocked"], 20)
        self.assertEqual(len(discovery["additional_successful_byte_pins"]), 12)
        self.assertEqual(len(discovery["blocked_candidates"]), 20)
        self.assertTrue(all(row["status"] == "BLOCKED_HTTP_403" and row["hashes_claimed"] is False for row in discovery["blocked_candidates"]))
        self.assertFalse(register["global_byte_status"]["corpus_frozen"])
        self.assertEqual(register["global_byte_status"]["corpus_vectors_derived"], 0)

    def test_a3_4_1_additional_candidate_hashes_are_exact_and_independently_verified(self):
        register = load_register()
        rows = {row["document_id"]: row for row in register["intel"]["specification_update_discovery"]["additional_successful_byte_pins"]}
        expected = {
            "336345": (609935, "849a1ed015ad40cffa3d2386f2d3d300ac28bf57a770b35efe2d0595b7a5a893"),
            "336562": (416464, "6157f50416039766277e98240ea0d4b73de6f2b3ba5e0a5d323f140b5ef943b9"),
            "337346": (927149, "454ba48aa5b74f63764e38f17c82bbc6ad2acb621304ba1b41655a1846d5e5f4"),
            "338848": (937133, "49ba22ce4851f6c44245ea94e7ee3273bb447f0ba34c0238c5d71eb6e39f1940"),
            "338854": (808550, "377d245e9d9be1cd053b2de3752f6063f2bde3f4e90e0a72a36e8496d3541a86"),
            "612204": (372146, "cec441aae8abfe46a546b2336293ab5b3e6de6440d653e0baade2cddfe02aea6"),
            "634542": (340382, "520cf9fc0ffb32d5d8019cbcbc7b002f1a1c8e1446a999790f7dad1623d12364"),
            "634808": (401051, "7e28cacfd053acaf1ec4e007702f09e1aa449d2bc6c945908160765d439c9c33"),
            "634897": (281166, "118eaed01bd0711a1e8a45b32759575e4aa147d2b680f925e68e409a027d4095"),
            "637780": (720987, "b7bdf798371941505dad79d190d90995cd20872437cddf74ef0e18591549f8d3"),
            "709192": (450259, "95d659150849ee3fae1a92cde94195305072aa926585abdc52e64e05dc9ed6b4"),
            "764616": (315112, "4e50a4974c47b0f11122524dfc60f87b535c2b74ce00211bc8375b4245ae8e54"),
        }
        self.assertEqual(set(rows), set(expected))
        for document_id, (byte_length, digest) in expected.items():
            with self.subTest(document_id=document_id):
                row = rows[document_id]
                self.assertEqual(row["status"], "BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED")
                self.assertEqual(row["byte_length"], byte_length)
                self.assertEqual(row["sha256"], digest)
                audit = row["cover_revision_audit"]
                self.assertEqual(row["revision"], audit["printed_revision"])
                self.assertEqual(row["publication_date"], audit["printed_publication_date"])
                self.assertEqual(audit["source_pin_byte_length"], byte_length)
                self.assertEqual(audit["source_pin_sha256"], digest)
                self.assertEqual(audit["cover_pdf_page_number"], 1)
                self.assertTrue(audit["revision_history_current_entry"])
                self.assertTrue(row["successful_url"].startswith("https://cdrdv2-public.intel.com/"))



if __name__ == "__main__":
    unittest.main(verbosity=2)


class R273IntelErrataImpactAdjudicationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ledger_path = ROOT / "Docs/H4.0-E.3.6.3-A3.3-Intel-Errata-Impact-Ledger.json"
        cls.register_path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Register.json"
        cls.contract_path = ROOT / "Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Contract.md"
        cls.ledger = json.loads(cls.ledger_path.read_text(encoding="utf-8"))
        cls.register = json.loads(cls.register_path.read_text(encoding="utf-8"))
        cls.items = {row["item_id"]: row for row in cls.ledger["items"]}

    def test_a3_3_all_candidates_bind_exact_pinned_document_hash_and_printed_pages(self):
        self.assertEqual(self.ledger["candidate_exit"]["candidate_count"], 16)
        self.assertEqual(self.ledger["candidate_exit"]["candidates_adjudicated"], 16)
        source_by_id = {row["document_id"]: row for row in self.ledger["source_set"]}
        self.assertEqual(len(self.items), 16)
        for item_id, row in self.items.items():
            with self.subTest(item=item_id):
                source = source_by_id[row["source_document_id"]]
                self.assertEqual(row["source_pdf_sha256"], source["sha256"])
                self.assertEqual(row["source_pdf_byte_length"], source["byte_length"])
                self.assertTrue(row["source_pdf_url"].startswith("https://edc.intel.com/"))
                self.assertTrue(row["source_anchors"]["detail_printed_pages"])
                self.assertTrue(row["source_anchors"]["summary_table_printed_pages"])
                self.assertEqual(row["technical_disposition"], "CANDIDATE_ADJUDICATED_WITHIN_TARGETED_SCREEN")

    def test_a3_3_non_enumerated_feature_ud_anomalies_do_not_change_architectural_feature_gate(self):
        for item_id in ("ADL004", "MTL084", "ARL079"):
            row = self.items[item_id]
            with self.subTest(item=item_id):
                self.assertEqual(row["technical_classification"], "PRODUCT_EXECUTION_ERRATUM")
                self.assertEqual(row["decoder_oracle_effect"], "NO_CHANGE_TO_ARCHITECTURAL_INSTRUCTION_RECOGNITION_OR_VALIDITY")
                self.assertIn("CPUID", row["feature_profile_treatment"])
                self.assertFalse(row["creates_decoder_vector"])

    def test_a3_3_overlength_exception_priority_does_not_relax_length_or_dprb(self):
        for item_id in ("ADL015", "ADL017", "ADL018", "ADL039"):
            row = self.items[item_id]
            with self.subTest(item=item_id):
                self.assertEqual(row["technical_classification"], "PRODUCT_EXECUTION_ERRATUM")
                self.assertEqual(row["architectural_max_instruction_length"], 15)
                self.assertFalse(row["changes_dprb_protocol"])
                self.assertFalse(row["permits_read_beyond_caller_span"])

    def test_a3_3_topology_and_pmu_candidates_are_outside_decoder_oracle(self):
        for item_id in ("ADL035", "MTL012", "MTL013", "MTL019", "ARL078"):
            row = self.items[item_id]
            with self.subTest(item=item_id):
                self.assertEqual(row["technical_classification"], "NO_DECODER_IMPACT")
                self.assertEqual(row["decoder_oracle_effect"], "NO_CHANGE")
                self.assertFalse(row["creates_decoder_vector"])

    def test_a3_3_classification_counts_and_candidate_fail_closed_state_are_exact(self):
        self.assertEqual(self.ledger["classification_counts"], {
            "PRODUCT_EXECUTION_ERRATUM": 11,
            "NO_DECODER_IMPACT": 5,
            "DECODE_RULE_CHANGE": 0,
            "FEATURE_ENUMERATION_OR_GATING": 0,
            "DOCUMENTATION_ONLY_CHANGE": 0,
            "UNRESOLVED_POTENTIAL_DECODER_IMPACT": 0,
        })
        self.assertEqual(self.ledger["candidate_exit"]["unresolved_within_candidate_set"], 0)
        self.assertEqual(self.ledger["governing_policy"]["second_human_reviewer"], "NOT_CLAIMED")
        self.assertFalse(self.ledger["governing_policy"]["technical_qualification_requires_personal_owner_approval"])

    def test_a3_3_does_not_claim_full_catalog_coverage_or_freeze_vectors(self):
        self.assertFalse(self.ledger["candidate_exit"]["full_document_item_inventory_complete"])
        self.assertFalse(self.ledger["candidate_exit"]["catalog_scope_exhaustive"])
        self.assertEqual(self.ledger["residual_gates"]["a3_4_full_catalog_item_reconciliation"], "PENDING")
        self.assertEqual(self.ledger["residual_gates"]["vectors_derived"], 0)
        self.assertFalse(self.ledger["residual_gates"]["corpus_frozen"])

    def test_a3_sequence_correction_is_machine_bound_and_has_no_owner_approval_gate(self):
        sequence = [row["id"] for row in self.register["next_milestones"]]
        self.assertEqual(sequence[:5], [
            "E.3.6.3-A3.1", "E.3.6.3-A3.2", "E.3.6.3-A3.3",
            "E.3.6.3-A3.4", "E.3.6.3-A4"
        ])
        self.assertEqual(self.register["a3_2_transcription_evidence"]["row_count"], 17)
        self.assertEqual(self.register["a3_2_transcription_evidence"]["second_human_reviewer"], "NOT_CLAIMED")
        self.assertEqual(self.register["a3_3_item_adjudication"]["candidates_adjudicated"], 16)
        self.assertEqual(self.register["a3_3_item_adjudication"]["owner_approval"], "NOT_REQUIRED_AND_NOT_CLAIMED")
        contract = self.contract_path.read_text(encoding="utf-8")
        self.assertIn("## 11. Governing A3 sequence correction", contract)
        self.assertIn("A3.4 — Full Intel Specification Update catalog coverage", contract)
