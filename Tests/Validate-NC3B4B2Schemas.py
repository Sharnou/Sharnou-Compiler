#!/usr/bin/env python3
"""Validate the closed NC.3B.4B.2 JSON Schemas and their exact Windows build instances.

This is an independent evidence/package verifier. It does not implement the PE parser
or Windows exception dispatch; those are separately tested by the PowerShell gates.
"""
from __future__ import annotations

import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator


def fail(message: str) -> None:
    raise SystemExit(f"FAIL: {message}")


def load_json(path: Path) -> Any:
    if not path.is_file():
        fail(f"required JSON file is missing: {path}")
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        fail(f"cannot parse JSON {path}: {exc}")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def check_schema(path: Path) -> dict[str, Any]:
    schema = load_json(path)
    if schema.get("$schema") != "https://json-schema.org/draft/2020-12/schema":
        fail(f"{path.name}: missing Draft 2020-12 dialect declaration")
    try:
        Draft202012Validator.check_schema(schema)
    except Exception as exc:
        fail(f"{path.name}: invalid JSON Schema meta-schema: {exc}")
    print(f"PASS: JSON Schema meta-validation: {path.name}")
    return schema


def validate_instance(
    name: str, schema: dict[str, Any], instance_path: Path
) -> dict[str, Any]:
    instance = load_json(instance_path)
    validator = Draft202012Validator(schema)
    errors = sorted(
        validator.iter_errors(instance),
        key=lambda item: (list(map(str, item.absolute_path)), item.message),
    )
    if errors:
        rendered = "\n".join(
            f"  at {list(error.absolute_path)}: {error.message}" for error in errors[:12]
        )
        fail(f"{name}: {len(errors)} schema validation error(s):\n{rendered}")
    print(f"PASS: JSON instance: {name}")
    return instance


def validate_scope_payloads(
    root: Path,
    manifest: dict[str, Any],
    link_map: dict[str, Any],
    scope_map_path: Path,
    handler_map_path: Path,
) -> None:
    scope_bytes = scope_map_path.read_bytes()
    handler_bytes = handler_map_path.read_bytes()
    if sha256(scope_bytes) != manifest["scope_map_sha256"]:
        fail("scope-map source SHA-256 differs from manifest v3")
    if len(scope_bytes) != manifest["scope_map_size_bytes"]:
        fail("scope-map source byte length differs from manifest v3")
    if sha256(handler_bytes) != manifest["handler_map_sha256"]:
        fail("handler-map source SHA-256 differs from manifest v3")
    if link_map["scope_map_sha256"] != manifest["scope_map_sha256"]:
        fail("link-map v3 scope-map SHA-256 differs from manifest v3")
    if link_map["scope_map_size_bytes"] != len(scope_bytes):
        fail("link-map v3 scope-map byte length differs from source file")
    if manifest["native_dispatch_enabled"] is not False:
        fail("manifest v3 unexpectedly enables native dispatch")
    if link_map["native_dispatch_enabled"] is not False:
        fail("link-map v3 unexpectedly enables native dispatch")

    scope_obj = load_json(scope_map_path)
    handler_obj = load_json(handler_map_path)
    scope_owners = {entry["function_symbol"] for entry in scope_obj["functions"]}
    handler_owners = {entry["function_symbol"] for entry in handler_obj["handlers"]}
    if scope_owners != handler_owners:
        fail("scope-map function set differs from EH/UH handler-map function set")

    sidecar_path = root / "SEHHandlerDataProbe.dll.unwindinfo.bin"
    sidecar = sidecar_path.read_bytes()
    link_functions = {entry["function_id"]: entry for entry in link_map["functions"]}
    for record in manifest["records"]:
        offset = record["sidecar_offset"]
        size = record["record_size_bytes"]
        raw_record = sidecar[offset : offset + size]
        if len(raw_record) != size:
            fail(f"{record['symbol']}: sidecar record is truncated")
        if sha256(raw_record) != record["unwind_info_sha256"]:
            fail(f"{record['symbol']}: record SHA-256 mismatch")
        if raw_record.hex() != record["unwind_info_hex"]:
            fail(f"{record['symbol']}: record hex differs from sidecar bytes")
        if len(raw_record) < 4:
            fail(f"{record['symbol']}: UNWIND_INFO record is shorter than the header")
        flags = raw_record[0] >> 3
        if flags != record["handler_flags"]:
            fail(f"{record['symbol']}: EH/UH flags differ between record and manifest")
        if flags == 0:
            if any(
                record.get(field) is not None
                for field in (
                    "handler_data_offset",
                    "handler_data_size_bytes",
                    "handler_data_sha256",
                    "handler_data_hex",
                    "handler_scope_count",
                )
            ):
                fail(f"{record['symbol']}: Flags-0 record unexpectedly carries HandlerData")
            continue
        count_of_codes = raw_record[2]
        handler_rva_offset = 4 + 2 * (count_of_codes + (count_of_codes % 2))
        data_offset = handler_rva_offset + 4
        expected_handler_offset = handler_rva_offset
        data_size = record["handler_data_size_bytes"]
        data = raw_record[data_offset : data_offset + data_size]
        if record["handler_rva_offset"] != expected_handler_offset:
            fail(f"{record['symbol']}: manifest HandlerRVA offset is incorrect")
        if record["handler_data_offset"] != data_offset:
            fail(f"{record['symbol']}: manifest HandlerData offset is incorrect")
        if len(data) != data_size or data.hex() != record["handler_data_hex"]:
            fail(f"{record['symbol']}: HandlerData extent/hex mismatch")
        if sha256(data) != record["handler_data_sha256"]:
            fail(f"{record['symbol']}: HandlerData SHA-256 mismatch")
        if len(data) < 32:
            fail(f"{record['symbol']}: HandlerData shorter than its header")
        magic, version, header_size, total_size, scope_count, entry_size = struct.unpack_from(
            "<IHHIIH", data, 0
        )
        if (
            magic != 0x48454853
            or version != 1
            or header_size != 32
            or total_size != len(data)
            or entry_size != 32
            or scope_count != record["handler_scope_count"]
            or total_size != 32 + 32 * scope_count
        ):
            fail(f"{record['symbol']}: raw SHAR_EH_DATA_V1 header does not match manifest")
        if len(data) > 1_048_576:
            fail(f"{record['symbol']}: HandlerData exceeds 1 MiB")
        linked = link_functions.get(record["function_id"])
        if linked is None:
            fail(f"{record['symbol']}: function missing from PE link-map v3")
        for field in (
            "handler_data_offset",
            "handler_data_size_bytes",
            "handler_data_sha256",
            "handler_scope_count",
        ):
            if linked.get(field) != record.get(field):
                fail(f"{record['symbol']}: link-map v3 {field} mismatch")
    print("PASS: raw sidecar HandlerData extents, header fields, digests and link-map bindings")
    print("PASS: handler/scope-map provenance digests and owner sets")


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    build = repo / "Build" / "NC3B" / "SEH4B2"
    b1_build = repo / "Build" / "NC3B" / "SEH4B1"
    schema_root = repo / "Schemas" / "NC3B"

    schemas = {
        "scope": check_schema(schema_root / "SHAR-EH-Scope-Map-v1.schema.json"),
        "handler": check_schema(schema_root / "UNWIND-Handler-Map-v1.schema.json"),
        "manifest_v1": check_schema(schema_root / "UNWIND-INFO-Encoding-Manifest-v1.schema.json"),
        "link_map_v1": check_schema(schema_root / "PE-Runtime-Function-Link-Map-v1.schema.json"),
        "manifest_v2": check_schema(schema_root / "UNWIND-INFO-Encoding-Manifest-v2.schema.json"),
        "link_map_v2": check_schema(schema_root / "PE-Runtime-Function-Link-Map-v2.schema.json"),
        "manifest_v3": check_schema(schema_root / "UNWIND-INFO-Encoding-Manifest-v3.schema.json"),
        "link_map_v3": check_schema(schema_root / "PE-Runtime-Function-Link-Map-v3.schema.json"),
    }

    scope_map_path = build / "scope-map.json"
    handler_map_path = build / "handler-map.json"
    validate_instance("SHAR-EH scope-map v1", schemas["scope"], scope_map_path)
    validate_instance("B2 Handler map v1", schemas["handler"], handler_map_path)
    validate_instance("B1 Handler map v1", schemas["handler"], b1_build / "handler-map.json")

    baseline_manifest = validate_instance(
        "B2 no-map manifest v1",
        schemas["manifest_v1"],
        build / "SEHHandlerDataBaseline.dll.unwindinfo.json",
    )
    validate_instance(
        "B2 no-map link-map v1",
        schemas["link_map_v1"],
        build / "SEHHandlerDataBaseline.dll.unwind-linkmap.json",
    )
    validate_instance(
        "B1 EH/UH manifest v2",
        schemas["manifest_v2"],
        b1_build / "SEHHandlerProbe.dll.unwindinfo.json",
    )
    validate_instance(
        "B1 EH/UH link-map v2",
        schemas["link_map_v2"],
        b1_build / "SEHHandlerProbe.dll.unwind-linkmap.json",
    )
    b2_manifest = validate_instance(
        "B2 SHAR_EH_DATA_V1 manifest v3",
        schemas["manifest_v3"],
        build / "SEHHandlerDataProbe.dll.unwindinfo.json",
    )
    b2_link_map = validate_instance(
        "B2 SHAR_EH_DATA_V1 PE link-map v3",
        schemas["link_map_v3"],
        build / "SEHHandlerDataProbe.dll.unwind-linkmap.json",
    )
    if baseline_manifest["schema_version"] != 1:
        fail("no-map baseline has unexpectedly changed schema version")
    validate_scope_payloads(
        build,
        b2_manifest,
        b2_link_map,
        scope_map_path,
        handler_map_path,
    )
    print("NC.3B.4B.2 schemas and generated instances: PASS")


if __name__ == "__main__":
    main()
