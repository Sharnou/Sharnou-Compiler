#!/usr/bin/env python3
"""Dependency-free, fail-closed NC.3A processor observation contract validator."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

SCHEMA_PATH = Path("Schemas/NC3/processor-observation.schema.json")
CONTRACT_PATH = Path("Docs/NC.3-Processor-Observation-Contract.json")
EXPECTED_REGISTERS = ("EAX", "EBX", "ECX", "EDX")


def _pairs_no_duplicates(pairs):
    value = {}
    for key, item in pairs:
        if key in value:
            raise ValueError("duplicate JSON key: " + str(key))
        value[key] = item
    return value


def load_json_strict(path: Path) -> Any:
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise ValueError(str(path) + ": UTF-8 BOM is prohibited")
    return json.loads(raw.decode("utf-8", errors="strict"),
                      object_pairs_hook=_pairs_no_duplicates)


def _resolve_ref(root_schema: dict, ref: str):
    if not isinstance(ref, str) or not ref.startswith("#/"):
        raise ValueError("only local JSON Schema references are permitted: " + str(ref))
    node = root_schema
    for part in ref[2:].split("/"):
        key = part.replace("~1", "/").replace("~0", "~")
        if not isinstance(node, dict) or key not in node:
            raise ValueError("unresolved schema reference: " + ref)
        node = node[key]
    return node


def _type_matches(expected, value):
    types = expected if isinstance(expected, list) else [expected]
    for item in types:
        if item == "object" and isinstance(value, dict):
            return True
        if item == "array" and isinstance(value, list):
            return True
        if item == "string" and isinstance(value, str):
            return True
        if item == "boolean" and isinstance(value, bool):
            return True
        if item == "integer" and type(value) is int:
            return True
        if item == "null" and value is None:
            return True
    return False


def _schema_errors(root_schema: dict, schema: dict, value: Any, path: str) -> list[str]:
    if not isinstance(schema, dict):
        return [path + ": schema node must be an object"]
    if "$ref" in schema:
        try:
            target = _resolve_ref(root_schema, schema["$ref"])
        except ValueError as exc:
            return [path + ": " + str(exc)]
        return _schema_errors(root_schema, target, value, path)

    errors = []
    if "oneOf" in schema:
        branch_errors = [_schema_errors(root_schema, branch, value, path)
                         for branch in schema["oneOf"]]
        matches = sum(1 for branch in branch_errors if not branch)
        if matches != 1:
            errors.append(path + ": expected exactly one matching schema branch; matched " + str(matches))
        return errors

    if "type" in schema and not _type_matches(schema["type"], value):
        return [path + ": wrong JSON type; expected " + str(schema["type"])]

    if "const" in schema and value != schema["const"]:
        errors.append(path + ": value must equal " + repr(schema["const"]))
    if "enum" in schema and value not in schema["enum"]:
        errors.append(path + ": value is not in the permitted enum")
    if type(value) is int:
        if "minimum" in schema and value < schema["minimum"]:
            errors.append(path + ": integer is below minimum")
        if "maximum" in schema and value > schema["maximum"]:
            errors.append(path + ": integer exceeds maximum")
    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            errors.append(path + ": string is shorter than minLength")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            errors.append(path + ": string exceeds maxLength")
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            errors.append(path + ": array has fewer than minItems")
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            errors.append(path + ": array exceeds maxItems")
        if schema.get("uniqueItems") and len(value) != len({json.dumps(x, sort_keys=True) for x in value}):
            errors.append(path + ": array items must be unique")
        if "items" in schema:
            for index, item in enumerate(value):
                errors.extend(_schema_errors(root_schema, schema["items"], item,
                                             path + "[" + str(index) + "]"))
    if isinstance(value, dict):
        for key in schema.get("required", []):
            if key not in value:
                errors.append(path + ": missing required property " + key)
        properties = schema.get("properties", {})
        for key, item in value.items():
            if key in properties:
                errors.extend(_schema_errors(root_schema, properties[key], item,
                                             path + "." + key))
            elif schema.get("additionalProperties") is False:
                errors.append(path + ": unexpected property " + key)
    return errors


def _processor_key(value):
    return (value["group"], value["number"])


def _topology_map(groups, label, errors):
    result = {}
    for index, item in enumerate(groups):
        group = item["group"]
        if group in result:
            errors.append(label + ": duplicate processor group " + str(group))
        result[group] = item["active_count"]
    return result


def _semantic_errors(record: dict) -> list[str]:
    errors = []
    kind = record.get("kind")

    if kind == "FEATURE_STATE":
        reported = record["cpuid_reported"]
        usable = record["os_usable"]
        if usable == "YES" and reported != "YES":
            errors.append("OS_USABLE YES requires CPUID_REPORTED YES")

    elif kind == "XGETBV_STATE":
        prerequisites_met = (
            record["cpuid1_status"] == "SUCCESS"
            and record["xsave"] is True
            and record["osxsave"] is True
        )
        if not prerequisites_met and record["status"] != "NOT_ATTEMPTED":
            errors.append("XGETBV must be NOT_ATTEMPTED unless CPUID.1 succeeded and XSAVE/OSXSAVE are both set")
        if prerequisites_met and record["status"] == "SUCCESS" and "xcr0_value" not in record:
            errors.append("successful XGETBV must include XCR0")

    elif kind == "AFFINITY_RECORD":
        requested = _processor_key(record["requested_processor"])
        before = record["current_processor_before"]
        after = record["current_processor_after"]
        set_status = record["affinity_set_status"]
        restore_status = record["affinity_restore_status"]
        query_count = record["observed_query_count"]
        attributed = record["target_attribution_valid"]

        before_matches = before is not None and _processor_key(before) == requested
        after_matches = after is not None and _processor_key(after) == requested

        if set_status != "SUCCESS":
            if query_count != 0:
                errors.append("queries cannot be attributed or counted after affinity setup failed")
            if restore_status != "NOT_ATTEMPTED":
                errors.append("affinity restoration must be NOT_ATTEMPTED when affinity setup failed")
            if attributed:
                errors.append("target attribution cannot be valid when affinity setup failed")
        else:
            if record["previous_affinity"] is None:
                errors.append("successful affinity setup requires saved previous affinity")
            if restore_status == "NOT_ATTEMPTED":
                errors.append("successful affinity setup requires an explicit restoration outcome")
            if not before_matches and query_count != 0:
                errors.append("CPUID queries must not run when the pre-query processor identity mismatches")
            expected_attribution = before_matches and after_matches and query_count > 0
            if attributed != expected_attribution:
                errors.append("target_attribution_valid disagrees with verified before/after identity and query count")

    elif kind == "PROCESSOR_SNAPSHOT":
        before = _topology_map(record["topology_before"], "topology_before", errors)
        after = _topology_map(record["topology_after"], "topology_after", errors)
        changed = before != after
        if record["topology_changed"] != changed:
            errors.append("topology_changed must exactly reflect the before/after topology snapshots")

        expected = {_processor_key(p) for p in record["expected_processors"]}
        records = {}
        for item in record["affinity_records"]:
            key = _processor_key(item["requested_processor"])
            if key in records:
                errors.append("duplicate affinity record for processor " + str(key))
            records[key] = item
            if key not in expected:
                errors.append("affinity record targets a processor outside expected_processors")

        expected_from_topology = set()
        for group, count in before.items():
            expected_from_topology.update((group, number) for number in range(count))
        if expected != expected_from_topology:
            errors.append("expected_processors must exactly cover topology_before")

        attributed = {key for key, item in records.items() if item["target_attribution_valid"]}
        missing = expected - attributed
        stated_missing = {_processor_key(p) for p in record["missing_targets"]}
        if stated_missing != missing:
            errors.append("missing_targets must equal expected processors without valid target attribution")

        restore_failures = sum(
            1 for item in records.values()
            if item["affinity_set_status"] == "SUCCESS"
            and item["affinity_restore_status"] != "SUCCESS"
        )
        if record["affinity_restore_failures"] != restore_failures:
            errors.append("affinity_restore_failures count does not match per-processor records")

        if changed:
            expected_status = "UNSTABLE"
        elif missing or restore_failures:
            expected_status = "PARTIAL"
        else:
            expected_status = "COMPLETE"
        if record["status"] != expected_status:
            errors.append("snapshot status must be " + expected_status + " for the recorded topology and processor outcomes")

    return errors


def validate_record(record: Any, schema: dict) -> list[str]:
    errors = _schema_errors(schema, schema, record, "$")
    if errors:
        return errors
    return _semantic_errors(record)


def validate_request_result_pair(request: Any, result: Any, schema: dict) -> list[str]:
    errors = validate_record(request, schema)
    errors.extend(validate_record(result, schema))
    if errors:
        return errors
    if request["kind"] != "CPUID_REQUEST" or result["kind"] != "CPUID_RESULT":
        return ["pair must contain CPUID_REQUEST followed by CPUID_RESULT"]
    for key in ("leaf_eax", "subleaf_ecx", "processor"):
        if request[key] != result[key]:
            errors.append("request/result mismatch for " + key + "; requested inputs must be preserved exactly")
    return errors


def validate_project_contract(root: Path) -> list[str]:
    errors = []
    try:
        contract = load_json_strict(root / CONTRACT_PATH)
        schema = load_json_strict(root / SCHEMA_PATH)
    except (OSError, UnicodeError, ValueError, json.JSONDecodeError) as exc:
        return ["cannot load NC.3 contract/schema: " + str(exc)]

    if contract.get("schema_id") != "sharnou.nc3.processor_observation_contract":
        errors.append("unexpected NC.3 contract schema_id")
    if contract.get("schema_version") != 1:
        errors.append("unsupported NC.3 contract schema_version")
    if contract.get("status") != "DESIGN_ONLY" or contract.get("implementation_authorized") is not False:
        errors.append("NC.3 must remain design-only and implementation-disabled in NC.3A")
    if contract.get("cpuid", {}).get("result_registers") != list(EXPECTED_REGISTERS):
        errors.append("NC.3 must require the exact EAX/EBX/ECX/EDX result tuple")
    if contract.get("cpuid", {}).get("atomic_tuple") is not True:
        errors.append("NC.3 must require atomic four-register results")
    if contract.get("feature_state", {}).get("single_boolean_collapse_prohibited") is not True:
        errors.append("CPUID_REPORTED and OS_USABLE must remain separate")
    if contract.get("provenance_policy", {}).get("rea_required") is not True:
        errors.append("REA must remain mandatory")
    policy = contract.get("user_pc_policy", {})
    if policy.get("only_allowed_download_install_program") != "Sharnou Engine.exe":
        errors.append("the sole permitted user-PC download/install program must be Sharnou Engine.exe")
    if policy.get("all_other_program_download_install") != "PROHIBITED":
        errors.append("all other user-PC program downloads/installations must remain prohibited")
    if policy.get("external_tools_on_user_pc") != "PROHIBITED":
        errors.append("external tools must not be installed or run on the user's PC")
    if "oneOf" not in schema or "$defs" not in schema:
        errors.append("processor observation JSON Schema must define oneOf record variants and $defs")
    else:
        required_defs = {"uint32", "uint64", "processor", "registers", "cpuidRequest",
                         "cpuidResult", "featureState", "xgetbvState", "affinityRecord",
                         "topologyGroup", "processorSnapshot"}
        missing = required_defs - set(schema["$defs"])
        if missing:
            errors.append("schema missing definitions: " + ", ".join(sorted(missing)))
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--report", type=Path, default=None)
    args = parser.parse_args()
    errors = validate_project_contract(args.root)
    summary = {
        "status": "PASS" if not errors else "FAIL",
        "contract_validation_errors": len(errors),
        "errors": errors,
        "execution_scope": "STATIC_SCHEMA_AND_POLICY_VALIDATION_ONLY",
        "native_cpuid_executed": False,
        "xgetbv_executed": False,
        "affinity_changed": False,
        "external_program_downloads_on_user_pc": 0,
        "user_pc_only_allowed_program": "Sharnou Engine.exe"
    }
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2, sort_keys=True))
    return 0 if not errors else 1


if __name__ == "__main__":
    raise SystemExit(main())
