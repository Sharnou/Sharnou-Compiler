#!/usr/bin/env python3
"""Independent, fail-closed A4-C.6 aggregate evidence verifier.

The verifier consumes only the packaged aggregate, plus an exact-head Git
checkout for independent Git-blob replay.  It does not trust producer-side
summary booleans in place of recomputing hashes, PE identities, report
cardinalities, pointer-width checks, canaries, or the rejection-category map.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath
from typing import Any, Iterable

FOUR_GIB = 0x1_0000_0000
EXPECTED_EXPORTS = [
    "SharnouProbeReadU8Span",
    "SharnouProbeWriteU8Span",
    "SharnouProbeTransformI32Span",
    "SharnouProbeCopyU8Pair",
    "SharnouProbeMergeThreeBuffers",
    "SharnouProbeReadU8Single",
    "SharnouProbeReadWriteI32Single",
]
EXPECTED_ARITY_NESTED_TOTALS = [15007, 51936, 164637, 156853]
EXPECTED_SENTINEL_DWORDS = [324508639, 610839776, 1437217740, 979140241]
EXPECTED_C4_IMAGES = [
    "GuardLifecyclePositive.exe",
    "GuardLeadingCorruption.exe",
    "GuardTrailingCorruption.exe",
    "StackProbe_0FF8.exe",
    "StackProbe_1000.exe",
    "StackProbe_1008.exe",
    "StackProbe_3000.exe",
    "StackProbe_4008.exe",
    "StackProbe_FFFF8.exe",
    "StackProbe_100000.exe",
]
REQUIRED_REJECTION_CATEGORIES = [
    "duplicate_field",
    "missing_field",
    "unknown_enum",
    "null_pointer",
    "wrong_type",
    "capacity_overflow",
    "expired_lifetime",
    "cross_function_owner",
    "unauthorized_access",
    "alignment_failure",
    "return_count_mismatch",
]

class QualificationError(RuntimeError):
    pass


def need(condition: bool, message: str) -> None:
    if not condition:
        raise QualificationError(message)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def git_blob_sha1(data: bytes) -> str:
    header = b"blob " + str(len(data)).encode("ascii") + b"\0"
    return hashlib.sha1(header + data).hexdigest()


def normalize_windows_checkout_source(data: bytes, where: str) -> bytes:
    """Normalize Git checkout CRLF without accepting other byte changes."""
    normalized = data.replace(b"\r\n", b"\n")
    need(b"\r" not in normalized, f"{where}: contains a bare carriage return")
    return normalized


def load_json(path: Path) -> Any:
    def unique(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        result: dict[str, Any] = {}
        for key, value in pairs:
            need(key not in result, f"{path}: duplicate JSON property {key!r}")
            result[key] = value
        return result
    try:
        value = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise QualificationError(f"{path}: invalid UTF-8/JSON: {exc}") from exc
    return value


def require_object(value: Any, where: str) -> dict[str, Any]:
    need(isinstance(value, dict), f"{where}: expected JSON object")
    return value


def require_candidate(document: Any, expected: str, where: str) -> None:
    obj = require_object(document, where)
    candidate_keys = {
        "candidate_sha", "candidate_commit", "candidate_source_commit",
        "source_commit", "source_head_sha", "expected_source_sha",
    }
    found = []
    def visit(value: Any, trail: str) -> None:
        if isinstance(value, dict):
            for key, child in value.items():
                if key in candidate_keys and isinstance(child, str) and re.fullmatch(r"[0-9a-fA-F]{40}", child):
                    found.append((trail + "." + key, child.lower()))
                visit(child, trail + "." + key)
        elif isinstance(value, list):
            for index, child in enumerate(value):
                visit(child, f"{trail}[{index}]")
    visit(obj, where)
    need(found, f"{where}: no exact-head candidate identity field was found")
    for key, actual in found:
        need(actual == expected, f"{where}: {key}={actual} differs from expected head {expected}")


def exact_keys(obj: dict[str, Any], required: set[str], where: str, *, allow_extra: bool = False) -> None:
    missing = required - set(obj)
    extra = set(obj) - required
    need(not missing, f"{where}: missing required fields {sorted(missing)}")
    if not allow_extra:
        need(not extra, f"{where}: unexpected fields {sorted(extra)}")


SCRATCH_EMITTER_BASE_KEYS = {
    "builtin", "dispatch", "source_line", "scratch_byte_extent",
    "aligned_extent_bytes", "regions", "reason",
}
SCRATCH_EMITTER_AVAILABILITY = {
    "NativeBufferGuardCorruptLeading": "EnableNativeBufferGuardTestIntrinsics",
    "NativeBufferGuardCorruptTrailing": "EnableNativeBufferGuardTestIntrinsics",
    "AbiTestRbxClobber": "EnableInternalAbiTestIntrinsics",
}
SCRATCH_EMITTER_CASE_METADATA = {
    "ThreadSyncProbe": {
        "address_taken": True,
        "callee": "__sharnou_worker",
        "callee_source_lines": [2872, 2876],
        "callee_behavior": "xor eax,eax; ret; no parameter dereference",
    },
}


def validate_scratch_emitter_case(row: Any, where: str) -> None:
    """Validate a closed emitter record with only exact, builtin-specific metadata."""
    item = require_object(row, where)
    builtin = item.get("builtin")
    need(isinstance(builtin, str) and bool(builtin), f"{where}: builtin must be a non-empty string")
    keys = set(SCRATCH_EMITTER_BASE_KEYS)

    expected_metadata = SCRATCH_EMITTER_CASE_METADATA.get(builtin)
    if expected_metadata is not None:
        for key, expected_value in expected_metadata.items():
            need(item.get(key) == expected_value,
                 f"{where}: {builtin}.{key} differs from its pinned metadata contract")
        keys.update(expected_metadata)

    if "availability" in item:
        need(builtin in SCRATCH_EMITTER_AVAILABILITY,
             f"{where}: availability is forbidden for non-test-only builtin {builtin}")
        need(item["availability"] == SCRATCH_EMITTER_AVAILABILITY[builtin],
             f"{where}: unapproved availability value for {builtin}: {item['availability']!r}")
        keys.add("availability")

    exact_keys(item, keys, where)
    need(isinstance(item["regions"], list), f"{where}: regions must be an array")


def validate_scratch_emitter_case_self_tests() -> None:
    """Exercise allowlisted annotations and the ThreadSyncProbe metadata contract."""
    base = {
        "dispatch": "Emit-BuiltinCall",
        "source_line": 1,
        "scratch_byte_extent": 0,
        "aligned_extent_bytes": 0,
        "regions": [],
        "reason": "self-test",
    }
    positives = {
        "NativeBufferGuardCorruptLeading": "EnableNativeBufferGuardTestIntrinsics",
        "NativeBufferGuardCorruptTrailing": "EnableNativeBufferGuardTestIntrinsics",
        "AbiTestRbxClobber": "EnableInternalAbiTestIntrinsics",
    }
    for builtin, availability in positives.items():
        validate_scratch_emitter_case(
            {**base, "builtin": builtin, "availability": availability},
            f"emitter metadata self-test positive {builtin}",
        )

    thread_sync = {
        **base,
        "builtin": "ThreadSyncProbe",
        **SCRATCH_EMITTER_CASE_METADATA["ThreadSyncProbe"],
    }
    validate_scratch_emitter_case(thread_sync, "emitter metadata self-test positive ThreadSyncProbe")

    def must_reject(row: dict[str, Any], label: str) -> None:
        try:
            validate_scratch_emitter_case(row, f"emitter metadata self-test negative {label}")
        except QualificationError:
            return
        raise QualificationError(f"emitter metadata self-test failed to reject {label}")

    must_reject(
        {**base, "builtin": "StringLength", "availability": "EnableNativeBufferGuardTestIntrinsics"},
        "availability on ordinary builtin",
    )
    must_reject(
        {**base, "builtin": "NativeBufferGuardCorruptLeading", "availability": "internal_guard_test_only"},
        "unapproved guard availability enum",
    )
    must_reject(
        {**base, "builtin": "AbiTestRbxClobber", "availability": "EnableNativeBufferGuardTestIntrinsics"},
        "mismatched test-only availability enum",
    )
    must_reject(
        {**thread_sync, "callee": "__unapproved_worker"},
        "ThreadSyncProbe callee mutation",
    )
    must_reject(
        {**thread_sync, "unapproved_metadata": True},
        "unknown ThreadSyncProbe metadata field",
    )


NATIVE_TEMP_BASE_KEYS = {
    "builtin", "evaluation_mode", "fixed_high_water_slots",
    "a4b_probe_extra_slot", "reason", "source_names",
}
NATIVE_BUFFER_CREATE_SOURCE_VARIANTS = [
    {"source_name": "sh_native_buffer_u8_read_only", "element_type": "U8", "access": "read_only"},
    {"source_name": "sh_native_buffer_u8_write_only", "element_type": "U8", "access": "write_only"},
    {"source_name": "sh_native_buffer_i32_read_write", "element_type": "I32", "access": "read_write"},
]


def validate_native_temp_entry(row: Any, where: str) -> None:
    """Validate native temporary entries and pin NativeBufferCreate source variants."""
    item = require_object(row, where)
    builtin = item.get("builtin")
    need(isinstance(builtin, str) and bool(builtin), f"{where}: builtin must be a non-empty string")
    keys = set(NATIVE_TEMP_BASE_KEYS)
    if builtin == "NativeBufferCreate":
        need(item.get("source_variants") == NATIVE_BUFFER_CREATE_SOURCE_VARIANTS,
             f"{where}: NativeBufferCreate source_variants differ from the pinned three-variant contract")
        keys.add("source_variants")
    exact_keys(item, keys, where)


def validate_native_temp_entry_self_tests() -> None:
    """Exercise the NativeBufferCreate exception and fail-closed mutations."""
    base = {
        "evaluation_mode": "compile_time_intrinsic",
        "fixed_high_water_slots": 0,
        "a4b_probe_extra_slot": 0,
        "reason": "self-test",
        "source_names": [],
    }
    validate_native_temp_entry(
        {**base, "builtin": "NativeBufferCreate", "source_variants": NATIVE_BUFFER_CREATE_SOURCE_VARIANTS},
        "native temp self-test positive NativeBufferCreate",
    )
    validate_native_temp_entry(
        {**base, "builtin": "MemoryFill"},
        "native temp self-test positive ordinary entry",
    )

    def must_reject(row: dict[str, Any], label: str) -> None:
        try:
            validate_native_temp_entry(row, f"native temp self-test negative {label}")
        except QualificationError:
            return
        raise QualificationError(f"native temp self-test failed to reject {label}")

    must_reject(
        {**base, "builtin": "MemoryFill", "source_variants": NATIVE_BUFFER_CREATE_SOURCE_VARIANTS},
        "source_variants on ordinary builtin",
    )
    must_reject(
        {**base, "builtin": "NativeBufferCreate", "source_variants": [
            {**NATIVE_BUFFER_CREATE_SOURCE_VARIANTS[0], "access": "execute"},
            *NATIVE_BUFFER_CREATE_SOURCE_VARIANTS[1:],
        ]},
        "mutated NativeBufferCreate source variant",
    )
    must_reject(
        {**base, "builtin": "NativeBufferCreate", "source_variants": NATIVE_BUFFER_CREATE_SOURCE_VARIANTS,
         "unapproved_metadata": True},
        "unknown NativeBufferCreate metadata field",
    )


def read_required_json(root: Path, rel: str) -> Any:
    path = root / rel
    need(path.is_file(), f"required evidence missing: {rel}")
    return load_json(path)


def resolve_package_path(root: Path, rel: str) -> Path:
    p = PurePosixPath(rel.replace("\\", "/"))
    need(not p.is_absolute() and all(part not in ("", ".", "..") for part in p.parts),
         f"unsafe package-relative path: {rel!r}")
    result = root.joinpath(*p.parts)
    need(result.is_file(), f"package member missing: {rel}")
    return result


def resolve_build_reference(root: Path, repo_relative: str) -> Path:
    """Resolve a repository-relative Build/... reference inside Runtime/Build."""
    normalized = repo_relative.replace("\\", "/")
    need(normalized.startswith("Build/"), f"expected repository-relative Build path, got {repo_relative!r}")
    return resolve_package_path(root, "Runtime/" + normalized)


def validate_schema_object_closure(schema: dict[str, Any], where: str) -> None:
    """Ensure fully-declared object property definitions are closed recursively.

    Conditional fragments (allOf/oneOf/if/then) may intentionally describe only
    a partial property subset; recurse through properties and $defs, which are
    the complete data-shape declarations used by these versioned schemas.
    """
    def walk(node: Any, trail: str) -> None:
        if not isinstance(node, dict):
            return
        if node.get("type") == "object":
            need(node.get("additionalProperties") is False,
                 f"{trail}: object schema is not closed against additional properties")
            required = node.get("required", [])
            properties = node.get("properties", {})
            need(isinstance(required, list) and isinstance(properties, dict)
                 and set(required) <= set(properties),
                 f"{trail}: required object fields are not all declared")
        for key in ("properties", "$defs"):
            children = node.get(key, {})
            if isinstance(children, dict):
                for child_name, child in children.items():
                    walk(child, f"{trail}.{key}.{child_name}")
    walk(schema, where)


def validate_manifest_and_schemas(source: Path) -> dict[str, Any]:
    """Validate the exact C1-C5 source contracts and their closed schema roots."""
    def j(rel: str) -> dict[str, Any]:
        return require_object(load_json(source / rel), rel)

    memory = j("Manifests/Win64NativeMemory.v1.json")
    exact_keys(memory, {"schema", "contractVersion", "target", "limits", "types"}, "C1 memory manifest")
    need(memory["schema"] == "sharnou.native.win64-memory.v1" and memory["contractVersion"] == 1,
         "C1 memory manifest schema/version mismatch")
    need(memory["target"] == {"architecture": "AMD64", "format": "PE32+", "pointerSize": 8},
         "C1 target is not AMD64 PE32+ / 8-byte pointers")
    limits = memory["limits"]
    need(limits == {"maximumBufferBytes": 4096, "guardBytes": 16,
                    "allowedElementTypes": ["U8", "I32"],
                    "allowedAccessModes": ["read_only", "write_only", "read_write"]},
         "C1 memory limits or closed element/access enumerations changed")
    expected_types = {
        "NativePointerU8ReadOnly", "NativePointerI32ReadWrite",
        "NativeBufferU8ReadOnly16", "NativeBufferU8WriteOnly16",
        "NativeBufferI32ReadWrite4",
    }
    need(set(memory["types"]) == expected_types, "C1 native-memory type registry widened or narrowed")
    pointer_fields = {"kind", "size", "alignment", "pointeeType", "pointeeWidthBytes",
                      "pointeeAlignment", "access", "nullable", "provenance", "owner",
                      "lifetime", "borrow"}
    buffer_fields = {"kind", "descriptorSize", "alignment", "elementType", "elementWidthBytes",
                     "access", "nullable", "extent", "capacityBytes", "elementCount",
                     "provenance", "owner", "lifetime", "borrow", "guardBytes"}
    for name, spec in memory["types"].items():
        expected_fields = pointer_fields if name.startswith("NativePointer") else buffer_fields
        exact_keys(spec, expected_fields, f"C1 descriptor {name}")
        need(spec.get("nullable") is False and spec.get("lifetime") == "lexical_scope"
             and spec.get("borrow") == "synchronous_call" and spec.get("owner") == "caller_frame"
             and spec.get("provenance") == "compiler_local",
             f"C1 descriptor {name} violates pointer lifetime/owner/provenance contract")
    expected_descriptor_contracts = {
        "NativePointerU8ReadOnly": ("native_pointer", 8, 8, "U8", 1, 1, "read_only"),
        "NativePointerI32ReadWrite": ("native_pointer", 8, 8, "I32", 4, 4, "read_write"),
        "NativeBufferU8ReadOnly16": ("native_buffer", 16, 8, "U8", 1, 16, "read_only"),
        "NativeBufferU8WriteOnly16": ("native_buffer", 16, 8, "U8", 1, 16, "write_only"),
        "NativeBufferI32ReadWrite4": ("native_buffer", 16, 8, "I32", 4, 16, "read_write"),
    }
    for name, contract in expected_descriptor_contracts.items():
        spec = memory["types"][name]
        actual = (spec.get("kind"), spec.get("size", spec.get("descriptorSize")),
                  spec.get("alignment"), spec.get("pointeeType", spec.get("elementType")),
                  spec.get("pointeeWidthBytes", spec.get("elementWidthBytes")),
                  spec.get("capacityBytes", spec.get("size", spec.get("descriptorSize"))),
                  spec.get("access"))
        # Pointer descriptors encode their capacity through pointee width; they
        # are checked explicitly below rather than as NativeBuffer capacities.
        if name.startswith("NativePointer"):
            need(actual[:5] == contract[:5] and actual[6] == contract[6],
                 f"C1 NativePointer descriptor ABI/type/access changed: {name}")
        else:
            need(actual == contract, f"C1 NativeBuffer descriptor ABI/capacity/access changed: {name}")
            need(spec.get("elementCount") == (16 if contract[3] == "U8" else 4)
                 and spec.get("extent") == "fixed" and spec.get("guardBytes") == 16,
                 f"C1 NativeBuffer extent/count/guard contract changed: {name}")

    imports = j("Manifests/Win64NativeImports.v1.json")
    exact_keys(imports, {"schema", "contractVersion", "target", "callingConvention", "allowedModules", "types", "imports"}, "C1 native imports")
    need(imports["schema"] == "sharnou.native.win64-imports.v1" and imports["contractVersion"] == 1,
         "C1 imports manifest schema/version mismatch")
    need(imports["target"] == memory["target"] and imports["allowedModules"] == ["KERNEL32.dll"],
         "C1 native import module/target closure changed")
    need([row.get("name") for row in imports["imports"]] == [
        "GetCurrentProcess", "GetProcessId", "GetCurrentProcessId", "IsProcessorFeaturePresent"],
        "C1 exact native import symbol set/order changed")
    need([row.get("iatOffset") for row in imports["imports"]] == [376, 384, 392, 400],
         "C1 import IAT offsets changed")
    exact_keys(imports["callingConvention"], {"name"}, "C1 calling convention")
    exact_keys(imports["types"], {"HANDLE", "DWORD", "BOOL"}, "C1 scalar type registry")
    exact_keys(imports["types"]["HANDLE"], {"kind", "size", "alignment"}, "C1 HANDLE")
    exact_keys(imports["types"]["DWORD"], {"kind", "size", "alignment", "signed"}, "C1 DWORD")
    exact_keys(imports["types"]["BOOL"], {"kind", "size", "alignment", "signed"}, "C1 BOOL")
    expected_import_contracts = [
        ("GetCurrentProcess", "native_GetCurrentProcess", 0, [], "HANDLE", 376),
        ("GetProcessId", "native_GetProcessId", 1, ["HANDLE"], "DWORD", 384),
        ("GetCurrentProcessId", "native_GetCurrentProcessId", 0, [], "DWORD", 392),
        ("IsProcessorFeaturePresent", "native_IsProcessorFeaturePresent", 1, ["DWORD"], "BOOL", 400),
    ]
    for row, contract in zip(imports["imports"], expected_import_contracts):
        exact_keys(row, {"module", "name", "alias", "argumentCount", "arguments", "returnType", "iatOffset"},
                   f"C1 import {row.get('name')}")
        actual = (row["name"], row["alias"], row["argumentCount"],
                  [arg.get("type") for arg in row["arguments"]], row["returnType"], row["iatOffset"])
        need(actual == contract and row["module"] == "KERNEL32.dll",
             f"C1 import signature changed: {row.get('name')}")
        for arg in row["arguments"]:
            exact_keys(arg, {"type"}, f"C1 import argument {row.get('name')}")

    c2 = j("Manifests/Win64NativeMemorySignatures.v1.json")
    exact_keys(c2, {"schema", "contractVersion", "target", "callingConvention", "allowedModules", "signatures"}, "C2 memory signatures")
    need(c2["schema"] == "sharnou.native.win64-memory-signatures.v1" and c2["contractVersion"] == 1
         and len(c2["signatures"]) == 4 and c2["allowedModules"] == ["SharnouNativeMemoryProbe.dll"],
         "C2 descriptor-only signature registry changed")
    c2_symbols = ["SharnouProbeReadU8", "SharnouProbeReadI32", "SharnouProbeReadU8Span", "SharnouProbeWriteI32Span"]
    need([row.get("symbol") for row in c2["signatures"]] == c2_symbols,
         "C2 descriptor-only signature symbol order changed")
    for row in c2["signatures"]:
        exact_keys(row, {"module", "symbol", "alias", "parameters", "returnType", "executionStatus"},
                   f"C2 signature {row.get('symbol')}")
        need(row.get("module") == "SharnouNativeMemoryProbe.dll"
             and row.get("executionStatus") == "DESCRIPTOR_ONLY"
             and isinstance(row.get("parameters"), list) and 1 <= len(row["parameters"]) <= 2
             and row.get("returnType") == "DWORD",
             f"C2 descriptor-only signature malformed or unexpectedly executable: {row.get('symbol')}")
        for parameter in row["parameters"]:
            need(isinstance(parameter, dict), f"C2 signature has a non-object parameter: {row.get('symbol')}")
            if parameter.get("type") in ("NativePointer<U8>", "NativePointer<I32>"):
                exact_keys(parameter, {"type", "descriptor", "access", "nullable", "borrow"},
                           f"C2 pointer parameter {row.get('symbol')}")
                need(parameter.get("nullable") is False and parameter.get("borrow") == "synchronous_call"
                     and parameter.get("access") in ("read_only", "read_write"),
                     f"C2 pointer descriptor/access/lifetime changed: {row.get('symbol')}")
            elif parameter.get("type") == "U64":
                exact_keys(parameter, {"type", "widthBits", "signed"}, f"C2 length parameter {row.get('symbol')}")
                need(parameter.get("widthBits") == 64 and parameter.get("signed") is False,
                     f"C2 expanded length is not unsigned U64: {row.get('symbol')}")
            else:
                raise QualificationError(f"C2 signature has an unsupported parameter descriptor: {row.get('symbol')}")

    c5 = j("Manifests/Win64NativeMemoryBorrowSignatures.v1.json")
    exact_keys(c5, {"schema", "contractVersion", "target", "callingConvention", "allowedModules", "executionStatus", "signatures"}, "C5 borrow manifest")
    need(c5["schema"] == "sharnou.native.win64-memory-borrow-signatures.v1"
         and c5["contractVersion"] == 1 and c5["target"] == memory["target"]
         and c5["callingConvention"] == "MICROSOFT_X64_UNIFIED"
         and c5["allowedModules"] == ["SharnouNativeMemoryProbe.dll"]
         and c5["executionStatus"] == "C5_BORROW_CONTRACT"
         and len(c5["signatures"]) == 7,
         "C5 borrow manifest identity/activation/7-signature closure changed")
    need([row.get("symbol") for row in c5["signatures"]] == EXPECTED_EXPORTS,
         "C5 borrow manifest symbol order differs from the seven-export ABI")
    signature_fields = {"module", "symbol", "alias", "sourceParameters", "returnContract"}
    parameter_fields = {"name", "kind", "type", "descriptor", "elementType", "elementWidthBytes",
                        "access", "nullable", "borrow", "lifetime", "minimumAlignment", "abiExpansion"}
    abi_slot_fields = {"ordinal", "role", "type", "value"}
    return_fields = {"type", "meaning", "unit", "maximum", "elementWidthBytes", "divisibleBy"}
    expected_returns = {
        "SharnouProbeReadU8Span": ("bytes_read", "bytes", "buffer.capacity_bytes", 1, 1),
        "SharnouProbeWriteU8Span": ("bytes_written", "bytes", "buffer.capacity_bytes", 1, 1),
        "SharnouProbeTransformI32Span": ("bytes_processed", "bytes", "buffer.capacity_bytes", 4, 4),
        "SharnouProbeCopyU8Pair": ("bytes_copied", "bytes", "min(source.capacity_bytes,destination.capacity_bytes)", 1, 1),
        "SharnouProbeMergeThreeBuffers": ("bytes_written", "bytes", "min(sourceA.capacity_bytes,sourceB.capacity_bytes,destination.capacity_bytes)", 1, 1),
        "SharnouProbeReadU8Single": ("element_value", "value", "not_applicable", None, None),
        "SharnouProbeReadWriteI32Single": ("status_code", "status", "not_applicable", None, None),
    }
    for signature in c5["signatures"]:
        exact_keys(signature, signature_fields, f"C5 signature {signature.get('symbol')}")
        need(signature.get("module") == "SharnouNativeMemoryProbe.dll", "C5 signature module escaped approved module")
        parameters = signature.get("sourceParameters")
        need(isinstance(parameters, list) and len(parameters) in (1, 2, 3),
             f"C5 {signature.get('symbol')}: source parameter count is invalid")
        next_ordinal = 0
        for parameter in parameters:
            exact_keys(parameter, parameter_fields, f"C5 parameter {signature.get('symbol')}")
            descriptor_name = str(parameter.get("descriptor", ""))
            need(descriptor_name in memory["types"],
                 f"C5 {signature.get('symbol')} references an unregistered C1 descriptor: {descriptor_name}")
            c1_descriptor = memory["types"][descriptor_name]
            c1_type = c1_descriptor.get("pointeeType", c1_descriptor.get("elementType"))
            c1_width = c1_descriptor.get("pointeeWidthBytes", c1_descriptor.get("elementWidthBytes"))
            c1_alignment = c1_descriptor.get("pointeeAlignment", c1_descriptor.get("elementWidthBytes"))
            need(parameter.get("kind") == c1_descriptor.get("kind")
                 and parameter.get("elementType") == c1_type
                 and parameter.get("elementWidthBytes") == c1_width
                 and parameter.get("access") == c1_descriptor.get("access")
                 and parameter.get("minimumAlignment") == c1_alignment,
                 f"C5 {signature.get('symbol')} descriptor does not reconcile to C1 type/access/alignment")
            need(parameter.get("nullable") is False and parameter.get("borrow") == "synchronous_call"
                 and parameter.get("lifetime") == "lexical_scope", "C5 parameter permits null/async/escaping borrow")
            need(parameter.get("access") in limits["allowedAccessModes"], "C5 parameter has unknown access enum")
            need(parameter.get("minimumAlignment") in (1, 4), "C5 parameter alignment is not 1 or 4")
            expansion = parameter.get("abiExpansion")
            need(isinstance(expansion, list), "C5 ABI expansion must be an array")
            need(len(expansion) == (2 if parameter.get("kind") == "native_buffer" else 1),
                 f"C5 {signature.get('symbol')} ABI expansion arity does not match descriptor kind")
            for slot_index, slot in enumerate(expansion):
                exact_keys(slot, abi_slot_fields, f"C5 ABI slot {signature.get('symbol')}")
                need(slot.get("ordinal") == next_ordinal, f"C5 {signature.get('symbol')} ABI ordinals are not contiguous")
                if parameter.get("kind") == "native_buffer":
                    expected_role = "data_pointer" if slot_index == 0 else "length_bytes"
                    expected_value = f"{parameter['name']}.data_pointer" if slot_index == 0 else f"{parameter['name']}.capacity_bytes"
                    expected_type = parameter["type"].replace("NativeBuffer", "NativePointer") if slot_index == 0 else "U64"
                else:
                    expected_role = "data_pointer"
                    expected_value = f"{parameter['name']}.address"
                    expected_type = parameter["type"]
                need(slot.get("role") == expected_role and slot.get("value") == expected_value
                     and slot.get("type") == expected_type,
                     f"C5 {signature.get('symbol')} ABI expansion value/type/role changed")
                next_ordinal += 1
        contract = signature.get("returnContract")
        exact_keys(contract, return_fields, f"C5 return contract {signature.get('symbol')}")
        expected_return = expected_returns[signature["symbol"]]
        actual_return = (contract.get("meaning"), contract.get("unit"), contract.get("maximum"),
                         contract.get("elementWidthBytes"), contract.get("divisibleBy"))
        need(contract.get("type") == "DWORD" and actual_return == expected_return,
             f"C5 {signature.get('symbol')} return semantics differ from the locked manifest contract")

    scratch = j("Manifests/NativeScratchContract.v1.json")
    exact_keys(scratch, {"schema", "contract_version", "purpose", "audit", "stack_probe_contract",
                         "emitter_cases", "special_dispatch", "emitter_case_ids",
                         "builtin_registry_identities", "maximum_intrinsic_scratch_bytes",
                         "maximum_aligned_intrinsic_reservation_bytes", "global_notes"},
               "C4 native scratch contract")
    need(scratch.get("schema") == "sharnou.compiler.native-scratch-contract.v1"
         and scratch.get("contract_version") == 1 and scratch.get("stack_probe_contract", {}).get("threshold_bytes") == 4096,
         "C4 native scratch contract identity or 4-KiB stack-probe threshold changed")
    need(len(scratch.get("emitter_cases", [])) == 20
         and len(scratch.get("emitter_case_ids", [])) == 20
         and len(scratch.get("special_dispatch", [])) == 2
         and len(scratch.get("builtin_registry_identities", [])) == 22,
         "C4 native scratch emitter/special-dispatch inventory cardinality changed")
    validate_scratch_emitter_case_self_tests()
    for row in scratch["emitter_cases"]:
        validate_scratch_emitter_case(row, f"C4 scratch emitter case {row.get('builtin')}")
        for region in row["regions"]:
            exact_keys(region, {"name", "start_offset_bytes", "end_offset_exclusive_bytes", "operation", "alignment_bytes"},
                       f"C4 scratch region {row.get('builtin')}")
    temp = j("Manifests/NativeTempContract.v1.json")
    exact_keys(temp, {"schema", "contract_version", "purpose", "source_audit", "policy", "entries"},
               "C4 native temp contract")
    need(temp.get("schema") == "sharnou.compiler.native-temp-contract.v1" and temp.get("contract_version") == 1
         and len(temp.get("entries", [])) == 22,
         "C4 native temp contract identity/version/entry inventory mismatch")
    validate_native_temp_entry_self_tests()
    for row in temp["entries"]:
        validate_native_temp_entry(row, f"C4 native temp entry {row.get('builtin')}")

    schema_specs = {
        "Schemas/Native/Win64NativeImports.v1.schema.json": (7, 4),
        "Schemas/Native/Win64NativeMemorySignatures.v1.schema.json": (6, 4),
        "Schemas/Native/Win64NativeMemoryBorrowSignatures.v1.schema.json": (7, 7),
        "Schemas/Native/NativeScratchContract.v1.schema.json": (12, None),
    }
    schema_reports: dict[str, Any] = {}
    for rel, (required_count, item_count) in schema_specs.items():
        schema = j(rel)
        validate_schema_object_closure(schema, rel)
        need(schema.get("type") == "object" and schema.get("additionalProperties") is False,
             f"{rel}: root object must be closed")
        need(isinstance(schema.get("required"), list) and len(schema["required"]) == required_count
             and len(set(schema["required"])) == required_count,
             f"{rel}: required-field inventory changed")
        need(set(schema["required"]) <= set(schema.get("properties", {})),
             f"{rel}: required field missing from properties")
        if item_count is not None:
            items = schema["properties"].get("imports", schema["properties"].get("signatures", {}))
            need(items.get("minItems") == item_count and items.get("maxItems") == item_count,
                 f"{rel}: fixed item count changed")
        schema_reports[rel] = {"required_count": required_count, "closed": True}

    local_schema = j("Schemas/Native/NativeBufferLocalObject.v1.schema.json")
    validate_schema_object_closure(local_schema, "Schemas/Native/NativeBufferLocalObject.v1.schema.json")
    need(local_schema.get("additionalProperties") is False and len(local_schema.get("required", [])) == 49
         and set(local_schema["required"]) == set(local_schema.get("properties", {}))
         and len(local_schema.get("oneOf", [])) == 3,
         "C4 NativeBuffer local-object schema must be closed, 49-field and exactly three variants")
    need(local_schema["properties"]["capacity_bytes"].get("maximum") == 4096
         and local_schema["properties"]["lifetime"].get("const") == "lexical_scope"
         and local_schema["properties"]["owner"].get("const") == "caller_frame"
         and local_schema["properties"]["nullable"].get("const") is False,
         "C4 local-object schema capacity/lifetime/owner/nullability constraints changed")
    schema_reports["Schemas/Native/NativeBufferLocalObject.v1.schema.json"] = {
        "required_count": 49, "closed": True, "one_of_count": 3,
    }

    guard = j("Schemas/Native/NativeBufferGuardProfile.v1.json")
    validate_schema_object_closure(guard, "Schemas/Native/NativeBufferGuardProfile.v1.json")
    need(guard.get("additionalProperties") is False
         and len(guard.get("required", [])) == 10
         and guard.get("properties", {}).get("guard_bytes", {}).get("const") == 16
         and guard.get("properties", {}).get("leading_failure_exit_code", {}).get("const") == 196
         and guard.get("properties", {}).get("trailing_failure_exit_code", {}).get("const") == 197,
         "C4 guard profile schema must be closed and preserve 16-byte guards / exit codes 196 and 197")

    return {
        "c1_native_memory_types": len(memory["types"]),
        "c1_native_imports": len(imports["imports"]),
        "c2_descriptor_signatures": len(c2["signatures"]),
        "c5_borrow_signatures": len(c5["signatures"]),
        "schemas": schema_reports,
        "scratch_emitter_cases": len(scratch.get("emitter_cases", [])),
        "native_temp_entries": len(temp.get("entries", [])),
    }


def validate_borrow_contract_mutation(document: dict[str, Any]) -> None:
    """Small independent validator for the exact C5 closed-root/parameter invariants."""
    exact_keys(document, {"schema", "contractVersion", "target", "callingConvention", "allowedModules", "executionStatus", "signatures"}, "borrow mutation")
    need(document["schema"] == "sharnou.native.win64-memory-borrow-signatures.v1", "schema enum mismatch")
    need(document["executionStatus"] == "C5_BORROW_CONTRACT", "executionStatus unknown enum")
    need(len(document["signatures"]) == 7, "signature count mismatch")
    first = document["signatures"][0]["sourceParameters"][0]
    need(first["nullable"] is False, "null/nullable pointer rejected")
    need(isinstance(first["elementWidthBytes"], int) and not isinstance(first["elementWidthBytes"], bool), "elementWidthBytes has wrong type")
    need(first["elementWidthBytes"] in (1, 4), "element width enum rejected")
    need(first["access"] in ("read_only", "write_only", "read_write"), "access enum rejected")
    need(first["lifetime"] == "lexical_scope", "lifetime escape rejected")
    need(first["borrow"] == "synchronous_call", "asynchronous borrow rejected")
    need(first["minimumAlignment"] in (1, 4), "alignment enum rejected")


def self_test_missing_field(source: Path) -> dict[str, Any]:
    contract = load_json(source / "Manifests/Win64NativeMemoryBorrowSignatures.v1.json")
    del contract["executionStatus"]
    try:
        validate_borrow_contract_mutation(contract)
    except (QualificationError, KeyError) as exc:
        return {"category": "missing_field", "result": "PASS_REJECTED", "observed_diagnostic": str(exc)}
    raise QualificationError("missing_field adversarial mutation was accepted")


def verify_rejection_category_map(c51: dict[str, Any], c52: dict[str, Any], c55: dict[str, Any], source: Path) -> list[dict[str, Any]]:
    names = [str(item) for item in c51.get("rejected_mutations", [])]
    negative_rows = c52.get("negatives", [])
    category_names = {str(row.get("category")): row for row in negative_rows if isinstance(row, dict)}
    c55_rows = c55.get("caller_adversarial_mutations", [])
    c55_by_mutation = {str(row.get("mutation")): row for row in c55_rows if isinstance(row, dict)}
    need(len(names) == int(c51.get("negative_assertions", -1)) and len(names) > 0,
         "C5.1 negative assertion inventory does not match its evidence names")

    def find_name(*needles: str) -> str:
        for name in names:
            low = name.lower()
            if all(n.lower() in low for n in needles):
                return name
        raise QualificationError(f"C5.1 rejected_mutations lacks required observed rejection: {needles}")

    def verify_c52_fixture(category: str, fixture_fragment: str) -> str:
        row = category_names.get(category)
        need(isinstance(row, dict), f"C5.2 negative category is missing: {category}")
        fixtures = row.get("fixtures", [])
        matches = [item for item in fixtures if fixture_fragment in str(item.get("fixture", ""))]
        need(len(matches) == 1 and int(matches[0].get("exit_code", 0)) != 0
             and matches[0].get("source_sha256"),
             f"C5.2 negative fixture is not an observed source-bound rejection: {category}/{fixture_fragment}")
        return str(matches[0]["fixture"])

    rows: dict[str, dict[str, Any]] = {}
    rows["duplicate_field"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("duplicate", "json", "key"),
        "result": "PASS_REJECTED",
    }
    missing = self_test_missing_field(source)
    need(missing.get("result") == "PASS_REJECTED", "independent missing-field mutation was not rejected")
    rows["missing_field"] = missing
    rows["unknown_enum"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("manifest activation"),
        "result": "PASS_REJECTED",
        "mutated_field": "executionStatus",
        "mutated_value": "ACTIVE_IMPORT",
        "expected_contract_value": "C5_BORROW_CONTRACT",
    }
    rows["null_pointer"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("nullable", "pointer"),
        "result": "PASS_REJECTED",
    }
    wrong_fixture = verify_c52_fixture("wrong_element_type", "negative_wrong_element_type")
    rows["wrong_type"] = {
        "source_report": "Runtime/Build/A4C5.2-AstBorrowBinding/c5-2-ast-borrow-evidence.json",
        "observed_case": wrong_fixture,
        "result": "PASS_REJECTED",
    }
    rows["capacity_overflow"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("capacity", "4096"),
        "result": "PASS_REJECTED",
    }
    rows["expired_lifetime"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("lifetime"),
        "result": "PASS_REJECTED",
    }
    rows["cross_function_owner"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("cross-function"),
        "result": "PASS_REJECTED",
    }
    rows["unauthorized_access"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("descriptor access"),
        "result": "PASS_REJECTED",
    }
    rows["alignment_failure"] = {
        "source_report": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "observed_case": find_name("divisible by element width"),
        "result": "PASS_REJECTED",
    }
    return_count = c55_by_mutation.get("return_count_over_capacity")
    need(isinstance(return_count, dict), "C5.5 return_count_over_capacity caller mutation is missing")
    need(return_count.get("result") == "PASS_REJECTED_BY_RAW_PE_SEMANTIC_DECODER"
         and return_count.get("expected_rejection") and return_count.get("observed_rejection"),
         "C5.5 return-count mutation lacks an observed raw-PE semantic rejection record")
    rows["return_count_mismatch"] = {
        "source_report": "Runtime/Build/A4C5.5/adversarial-evidence.json",
        "observed_case": "return_count_over_capacity",
        "expected_rejection": return_count["expected_rejection"],
        "observed_rejection": return_count["observed_rejection"],
        "result": "PASS_REJECTED_BY_RAW_PE_SEMANTIC_DECODER",
    }
    need(set(rows) == set(REQUIRED_REJECTION_CATEGORIES), "rejection-category map is not exact")
    return [{"category": key, **rows[key]} for key in REQUIRED_REJECTION_CATEGORIES]


def verify_source_closures(root: Path, repo: Path, expected_head: str) -> dict[str, Any]:
    package = require_object(load_json(root / "package-info.json"), "package-info.json")
    need(package.get("schema") == "sharnou.a4c6-independent-aggregate.package.v1",
         "package-info schema mismatch")
    need(package.get("candidate_sha", "").lower() == expected_head,
         "package-info candidate SHA mismatch")
    need(package.get("runner_os") == "Windows" and package.get("runner_image") == "win22"
         and "Windows Server 2022" in str(package.get("windows_caption", ""))
         and str(package.get("windows_build")) == "20348"
         and package.get("process_architecture") in ("X64", "AMD64"),
         "package was not produced by Windows Server 2022 x64")
    expected_predecessors = {
        "C4_1": "6f695dd96341911c2572d3dcbb50bc589d5cc951",
        "C4_2": "d412e0d8fefc8915310fec8b2e3edacbb5a86f11",
        "C4_3": "fc2464a7b4a15c3b5a72ed1ce0c2dcddf02b33d0",
        "C4_4": "59c2d654f81ce5ee3046bf5ae6e53ec622ac7781",
        "R1_3": "3825fd2a226716bc062f13c96435c9a47327c618",
        "R2_BASE": "5b5eda9c4c6661a7072f65c3b96995cb801140da",
        "C5_1": "a96d11d62ede18d326d9e504ac139ebca8e3c17c",
        "C5_2": "462e46d5aa5d3877ad3982fc90e3bf246f852ed6",
        "C5_3": "a31dac9b469e292c8e55bf911495f9b7cc49b9de",
        "C5_4": "34f845250356394da721751b3bc2b8dbc4aaa8c9",
        "R2_1": "a58a2bb4b0d7b673a1f28e3d5df891172afa14fc",
        "R2_2": "8fef59c8a87ecef1042827f03af9b030e5b56766",
    }
    need(package.get("accepted_predecessors") == expected_predecessors,
         "package-info accepted predecessor identities differ from the locked A4-C lineage")

    source_manifest = require_object(load_json(root / "source-manifest.json"), "source-manifest.json")
    need(source_manifest.get("schema") == "sharnou.a4c6-independent-aggregate.source-closure.v1",
         "source-manifest schema mismatch")
    need(source_manifest.get("candidate_sha", "").lower() == expected_head,
         "source-manifest candidate SHA mismatch")
    source_rows = source_manifest.get("files")
    need(isinstance(source_rows, list) and source_rows and source_manifest.get("file_count") == len(source_rows),
         "source-manifest count is empty or inconsistent")
    source_root = root / "Source/Repository"
    need(source_root.is_dir(), "Source/Repository is missing")
    manifest_paths: set[str] = set()
    source_verified = 0
    for row in source_rows:
        need(isinstance(row, dict), "source-manifest contains a non-object row")
        rel = str(row.get("path", ""))
        need(rel not in manifest_paths, f"source-manifest duplicate path: {rel}")
        manifest_paths.add(rel)
        path = resolve_package_path(source_root, rel)
        data = path.read_bytes()
        need(len(data) == int(row.get("size_bytes", -1)), f"Source/Repository size mismatch: {rel}")
        need(sha256_bytes(data) == row.get("sha256"), f"Source/Repository SHA-256 mismatch: {rel}")
        computed_blob = git_blob_sha1(data)
        need(computed_blob == row.get("git_blob_sha1"), f"Source/Repository Git blob SHA-1 mismatch: {rel}")
        # Replay the actual object bytes from the exact checkout as a second source.
        git_path = subprocess.run(
            ["git", "-C", str(repo), "cat-file", "blob", f"HEAD:{rel}"],
            check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        ).stdout
        need(git_path == data, f"git cat-file blob bytes differ from packaged source: {rel}")
        revision = subprocess.run(
            ["git", "-C", str(repo), "rev-parse", f"HEAD:{rel}"],
            check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        ).stdout.strip().lower()
        need(revision == row.get("git_blob_sha1"), f"Git object identity differs from source manifest: {rel}")
        source_verified += 1
    source_actual = {
        path.relative_to(source_root).as_posix()
        for path in source_root.rglob("*") if path.is_file()
    }
    need(source_actual == manifest_paths,
         f"Source/Repository member closure mismatch; extra={sorted(source_actual-manifest_paths)}, missing={sorted(manifest_paths-source_actual)}")
    tracked_bytes = subprocess.run(
        ["git", "-C", str(repo), "ls-files", "-z"], check=True,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ).stdout
    tracked_paths = {item.decode("utf-8", "strict").replace("\\", "/")
                     for item in tracked_bytes.split(b"\0") if item}
    need(manifest_paths == tracked_paths,
         f"source closure is not the exact tracked Git path set; omitted={sorted(tracked_paths-manifest_paths)[:10]}, extra={sorted(manifest_paths-tracked_paths)[:10]}")

    runtime_manifest = require_object(load_json(root / "runtime-source-manifest.json"), "runtime-source-manifest.json")
    need(runtime_manifest.get("schema") == "sharnou.a4c6-independent-aggregate.runtime-source-snapshot.v1",
         "runtime-source-manifest schema mismatch")
    need(runtime_manifest.get("candidate_sha", "").lower() == expected_head,
         "runtime-source-manifest candidate SHA mismatch")
    runtime_rows = runtime_manifest.get("files")
    need(isinstance(runtime_rows, list) and runtime_rows and runtime_manifest.get("file_count") == len(runtime_rows),
         "runtime-source-manifest count is empty or inconsistent")
    runtime_root = root / "RuntimeSource/Repository"
    need(runtime_root.is_dir(), "RuntimeSource/Repository is missing")
    runtime_paths: set[str] = set()
    runtime_verified = 0
    for row in runtime_rows:
        need(isinstance(row, dict), "runtime-source-manifest contains a non-object row")
        rel = str(row.get("path", ""))
        need(rel not in runtime_paths, f"runtime-source-manifest duplicate path: {rel}")
        runtime_paths.add(rel)
        path = resolve_package_path(runtime_root, rel)
        data = path.read_bytes()
        need(len(data) == int(row.get("size_bytes", -1)), f"RuntimeSource/Repository size mismatch: {rel}")
        need(sha256_bytes(data) == row.get("sha256"), f"RuntimeSource/Repository checkout SHA-256 mismatch: {rel}")
        # The runtime snapshot is expected to be the exact Windows checkout bytes.
        checkout = repo.joinpath(*PurePosixPath(rel).parts)
        need(checkout.is_file() and checkout.read_bytes() == data,
             f"RuntimeSource/Repository does not match exact Windows checkout bytes: {rel}")
        runtime_verified += 1
    runtime_actual = {
        path.relative_to(runtime_root).as_posix()
        for path in runtime_root.rglob("*") if path.is_file()
    }
    need(runtime_actual == runtime_paths,
         f"RuntimeSource/Repository member closure mismatch; extra={sorted(runtime_actual-runtime_paths)}, missing={sorted(runtime_paths-runtime_actual)}")
    need(runtime_paths == manifest_paths,
         "Git source closure and Windows runtime-source snapshot do not contain the same tracked paths")

    sums_path = root / "SHA256SUMS.txt"
    need(sums_path.is_file(), "SHA256SUMS.txt is missing")
    expected_sums: dict[str, str] = {}
    for number, line in enumerate(sums_path.read_text(encoding="ascii").splitlines(), 1):
        match = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
        need(match is not None, f"SHA256SUMS.txt line {number} is malformed")
        digest, rel = match.groups()
        need(rel not in expected_sums, f"SHA256SUMS.txt duplicates member {rel}")
        expected_sums[rel] = digest
    actual_members = {
        path.relative_to(root).as_posix()
        for path in root.rglob("*") if path.is_file() and path != sums_path
    }
    need(set(expected_sums) == actual_members,
         f"SHA256SUMS closure mismatch; unlisted={sorted(actual_members-set(expected_sums))}, absent={sorted(set(expected_sums)-actual_members)}")
    for rel, expected in expected_sums.items():
        actual = sha256_file(resolve_package_path(root, rel))
        need(actual == expected, f"SHA256SUMS mismatch for {rel}")

    return {
        "source_manifest_files": source_verified,
        "runtime_source_files": runtime_verified,
        "git_cat_file_blob_replays": source_verified,
        "sha256sum_members": len(expected_sums),
        "sha256sum_closure_exact": True,
    }


def candidate_report(root: Path, expected: str, rel: str, schema: str | None = None) -> dict[str, Any]:
    data = require_object(read_required_json(root, rel), rel)
    require_candidate(data, expected, rel)
    if schema is not None:
        need(data.get("schema") == schema, f"{rel}: schema mismatch")
    return data


def verify_c4(root: Path, expected: str, source: Path) -> dict[str, Any]:
    build = root / "Runtime/Build"
    reports: dict[str, dict[str, Any]] = {}
    spec = [
        ("layout", "A4C4-BufferLayout/a4c4-layout-planner-evidence.json", "sharnou.a4c4-layout-planner-evidence.v1"),
        ("frame_integration", "A4C4-NativeBufferFrameIntegration/a4c4-native-buffer-frame-integration-evidence.json", "sharnou.a4c4-native-buffer-frame-integration-evidence.v1"),
        ("guard_lifecycle", "A4C4-NativeBufferGuardLifecycle/a4c4-native-buffer-guard-lifecycle-evidence.json", "sharnou.a4c4-native-buffer-guard-lifecycle-evidence.v1"),
        ("object_model", "A4C4-NativeBufferObjectModel/a4c4-native-buffer-object-model-evidence.json", "sharnou.a4c4-native-buffer-object-model-evidence.v1"),
        ("r1_2", "A4C4-R1.2-AstScratchPlanner/r1.2-test-report.json", "sharnou.a4c4-r1.2-ast-scratch-planner-tests.v1"),
        ("r2_1", "A4C4-NativeBufferGuardLifecycle/r2-1-independent-unwind-replay.json", "sharnou.r2-1-independent-pe-unwind-evidence.v2"),
        ("r2_1_coverage", "A4C4-NativeBufferGuardLifecycle/r2-1-raw-pe-coverage.json", "sharnou.r2-1-raw-pe-coverage.v1"),
        ("r2_2", "A4C4-NativeBufferGuardLifecycle/r2-2-independent-prologue-unwind-replay.json", "sharnou.r2-2-prologue-unwind-evidence.v1"),
        ("inherited", "A4C4-Cumulative/inherited-regression-matrix.json", "sharnou.a4c4.cumulative-inherited-regression-matrix.v1"),
        ("sections", "A4C4-Cumulative-RawSections/pe-sections-manifest.json", "sharnou.a4c4.raw-pe-section-bytes.v1"),
        ("section_summary", "A4C4-Cumulative-RawSections/section-summary.json", "sharnou.a4c4.cumulative-raw-pe-section-summary.v1"),
        ("lineage", "A4C4-NativeBufferGuardLifecycle/r2-compatible-lineage-identity.json", "sharnou.a4c4-r2-compatible-lineage.v1"),
    ]
    for name, rel, schema in spec:
        reports[name] = candidate_report(root, expected, f"Runtime/Build/{rel}", schema)

    expected_results = {
        "layout": "PASS_LAYOUT_PLANNER_ONLY",
        "frame_integration": "PASS_NATIVE_BUFFER_FRAME_AND_DESCRIPTOR_EMISSION",
        "guard_lifecycle": "PASS_NATIVE_BUFFER_GUARD_LIFECYCLE_AND_FAULT_INJECTION",
        "object_model": "PASS_COMPILER_OWNED_BUFFER_LOCAL_OBJECT_MODEL_ONLY",
        "inherited": "PASS",
    }
    for key, value in expected_results.items():
        need(reports[key].get("result") == value, f"C4 {key} report did not report {value}")
    for key in ("frame_integration", "guard_lifecycle", "object_model"):
        need(int(reports[key].get("failures", -1)) == 0, f"C4 {key} report contains failures")
    need(int(reports["inherited"].get("suite_count", -1)) == 19
         and int(reports["inherited"].get("failures", -1)) == 0
         and len(reports["inherited"].get("suites", [])) == 19,
         "C4 inherited regression matrix is not 19/19")
    need(reports["r1_2"].get("failures") == 0 and int(reports["r1_2"].get("check_count", 0)) > 0,
         "C4 R1.2 AST-derived planner report is incomplete")

    for label in ("powershell51", "powershell7"):
        rel = f"Runtime/Build/A4C4-Cumulative/r1-1-contract-{label}.json"
        report = candidate_report(root, expected, rel)
        need(int(report.get("negative_fixture_count", -1)) == 6
             and report.get("ast_per_function_planner_qualified") is False
             and report.get("stack_probe_boundary_qualified") is False,
             f"C4 R1.1 {label}: source-only contract report incomplete/overclaims")
        positive = candidate_report(root, expected, rel + ".positive.json")
        expected_source_audit_relation = (
            "R1.1_EMITTER_CLOSURE_RECONCILED_WITH_ACCEPTED_R1.2_C5_3_AND_TRI02B_B5"
        )
        need(
            positive.get("source_audit_relation") == expected_source_audit_relation,
            f"C4 R1.1 {label}: source audit lineage relation mismatch: "
            f"{positive.get('source_audit_relation')!r}",
        )
        need(
            positive.get("tri_02b_b5_native_struct_source_reconciliation")
            == "PASS_EXACT_NATIVE_STRUCT_POINTER_LOWERING_NO_SCRATCH_DELTA"
            and positive.get("tri_02b_b5_scratch_temp_slot_helper_count") == 6
            and positive.get("tri_02b_b5_scratch_delta_bytes") == 0
            and positive.get("tri_02b_b5_native_struct_predicate_checked") is True
            and positive.get("tri_02b_b5_local_object_lookup_checked") is True,
            f"C4 R1.1 {label}: TRI-0.2B B.5 source/scratch reconciliation is incomplete",
        )
        need(
            positive.get("accepted_c5_3_source_commit")
            == "a31dac9b469e292c8e55bf911495f9b7cc49b9de",
            f"C4 R1.1 {label}: accepted C5.3 source commit mismatch",
        )
        need(
            positive.get("accepted_c5_3_source_git_blob_sha1")
            == "cca19caad57bd04a2d822331e350949bde9643d2",
            f"C4 R1.1 {label}: accepted C5.3 Stage0 Git blob mismatch",
        )
        need(
            positive.get("c5_3_emit_builtin_call_reconciliation")
            == "PASS_EXACT_C5_3_SINGLE_BORROW_DISPATCH",
            f"C4 R1.1 {label}: C5.3 Emit-BuiltinCall reconciliation missing",
        )
        need(
            positive.get("c5_3_emit_win64_place_native_call_reconciliation")
            == "PASS_EXACT_C5_3_CALLSITE_INSTRUMENTATION",
            f"C4 R1.1 {label}: C5.3 Emit-Win64PlaceNativeCall reconciliation missing",
        )
        candidate_stage0_blob = git_blob_sha1((source / "Stage0/SharnouCompiler.ps1").read_bytes())
        helpers = {str(row.get("function")) for row in positive.get("audited_emitter_helpers", [])}
        need(positive.get("recomputed_source_git_blob_sha1") == "f481752b79b37406369a868fa2be23422661d2b8"
             and positive.get("recomputed_candidate_source_git_blob_sha1") == candidate_stage0_blob
             and positive.get("accepted_r1_2_source_commit") == "2ca73ae9eca76057f8aecae050057c61954a30c3"
             and positive.get("accepted_r1_2_source_git_blob_sha1") == "a49673174fb8f4e8552f5e5bac9698dcdabe3d8e"
             and positive.get("audited_emitter_helper_count") == len(positive.get("audited_emitter_helpers", []))
             and {"Emit-BuiltinCall", "Emit-WindowPumpCore", "Get-TempSlotPosition"} <= helpers,
             f"C4 R1.1 {label}: emitter source Git-blob/accepted-R1.2 provenance failed independent reconciliation")

    r13_manifest_path = build / "A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/R1.3-fixture-manifest.json"
    r13 = require_object(load_json(r13_manifest_path), "R1.3-fixture-manifest.json")
    require_candidate(r13, expected, "R1.3-fixture-manifest.json")
    positive_fixtures = [row for row in r13.get("fixtures", []) if not row.get("reject_before_pe_emission")]
    need(len(positive_fixtures) == 7, "C4 R1.3 must contain seven positive source-boundary fixtures")
    runtime_names = []
    for fixture in positive_fixtures:
        name = str(fixture.get("name", ""))
        runtime_rel = f"Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/{name}.exe.runtime.json"
        runtime = candidate_report(root, expected, runtime_rel, "sharnou.a4c4.r2.probe-runtime.v1")
        need(runtime.get("exit_code") == 0 and runtime.get("actual_stdout") == runtime.get("expected_stdout"),
             f"C4 R1.3 runtime fixture did not match expected output: {name}")
        exe_rel = f"Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/{name}.exe"
        exe = resolve_package_path(root, exe_rel)
        need(runtime.get("exe_sha256") == sha256_file(exe), f"C4 R1.3 PE hash mismatch: {name}")
        probe = candidate_report(root, expected,
            f"Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/{name}.stack-probe.json",
            "sharnou.a4c4.r1.3.stack-probe-verification.v1")
        need(probe.get("symbol") == "probe_target"
             and int(probe.get("stack_reserve", 0)) == 0x400000
             and int(probe.get("stack_commit", 0)) == 0x1000
             and probe.get("exe_sha256") == sha256_file(exe)
             and int(probe.get("adversarial_count", len(probe.get("adversarial", [])))) > 0
             and len(probe.get("adversarial", [])) == int(probe.get("adversarial_count", -1)),
             f"C4 R1.3 independent stack-probe report is not exact-image/contract bound: {name}")
        runtime_names.append(name)
    reject = candidate_report(root, expected,
        "Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/StackProbe_100010_REJECT.runtime.json",
        "sharnou.a4c4.r1.3.oversize-rejection.v1")
    need(reject.get("pe_emitted") is False and int(reject.get("compiler_exit_code", 0)) != 0,
         "C4 R1.3 over-1-MiB negative source unexpectedly emitted a PE")

    r21 = reports["r2_1"]
    r21_images = r21.get("images", [])
    need(len(r21_images) == 10, "R2.1 must decode exactly ten raw PE images")
    r21_by_name = {row.get("image"): row for row in r21_images}
    need(set(r21_by_name) == set(EXPECTED_C4_IMAGES), "R2.1 raw PE image inventory differs from the ten C4 gate images")
    raw_function_count = 0
    for name, row in r21_by_name.items():
        rel = ("Runtime/Build/A4C4-NativeBufferGuardLifecycle/" + name) if name.startswith("Guard") else (
            "Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/" + name)
        image = resolve_package_path(root, rel)
        need(row.get("image_sha256") == sha256_file(image), f"R2.1 decoded image hash mismatch: {name}")
        count = int(row.get("exception_directory", {}).get("record_count", 0))
        need(count > 0, f"R2.1 image has no runtime functions: {name}")
        raw_function_count += count
    need(raw_function_count == 18, f"R2.1 expected 18 runtime functions, observed {raw_function_count}")
    need(int(r21.get("mutation_count", 0)) > 0
         and len(r21.get("mutation_rejections", [])) == int(r21.get("mutation_count", -1))
         and all(row.get("rejected") is True for row in r21.get("mutation_rejections", [])),
         "R2.1 contains missing or unrejected raw-PE mutation cases")
    need(reports["r2_1_coverage"].get("result") == "PASS"
         and reports["r2_1_coverage"].get("mutation_count") == r21.get("mutation_count")
         and reports["r2_1_coverage"].get("expected_mutation_count") == r21.get("mutation_count"),
         "R2.1 independent mutation coverage report does not reconcile")

    r22 = reports["r2_2"]
    need(len(r22.get("images", [])) == 10 and int(r22.get("raw_mutation_count", -1)) == 172
         and len(r22.get("raw_mutation_rejections", [])) == 172,
         "R2.2 must contain ten images and 172 function-scoped raw mutations")
    r22_by_name = {row.get("image"): row for row in r22.get("images", [])}
    need(set(r22_by_name) == set(EXPECTED_C4_IMAGES), "R2.2 raw-prologue image inventory differs from the ten C4 gate images")
    for name, row in r22_by_name.items():
        rel = ("Runtime/Build/A4C4-NativeBufferGuardLifecycle/" + name) if name.startswith("Guard") else (
            "Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/" + name)
        image = resolve_package_path(root, rel)
        need(row.get("image_sha256") == sha256_file(image), f"R2.2 decoded raw-prologue image hash mismatch: {name}")
    need(all(row.get("all_operations_match") is True for row in r22["images"]),
         "R2.2 raw prologue instructions do not match decoded unwind operations")
    need(all(row.get("rejected") is True for row in r22.get("raw_mutation_rejections", [])),
         "R2.2 contains a mutation that was not rejected")
    need(isinstance(r22.get("sidecar_co_mutation"), dict)
         and r22["sidecar_co_mutation"].get("raw_report_unchanged") is True,
         "R2.2 compiler-sidecar co-mutation control did not pass")
    coverage_log = resolve_package_path(root,
        "Runtime/Build/A4C4-NativeBufferGuardLifecycle/r2-2-raw-prologue-coverage.log")
    need("R2.2 function-scoped raw prologue coverage: PASS" in coverage_log.read_text(encoding="utf-8"),
         "R2.2 per-function mutation coverage script did not report PASS")

    sections = reports["sections"]
    need(int(sections.get("failed_image_count", -1)) == 0 and int(sections.get("image_count", 0)) >= 10,
         "C4 raw PE section package is incomplete or has failures")
    section_rows = {row.get("image"): row for row in sections.get("images", [])}
    need(len(section_rows) == len(sections.get("images", [])), "C4 raw section manifest duplicates image paths")
    for name in EXPECTED_C4_IMAGES:
        suffix = ("A4C4-NativeBufferGuardLifecycle/" + name) if name.startswith("Guard") else (
            "A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/" + name)
        match = [row for path, row in section_rows.items() if path == suffix or str(path).endswith("/" + suffix)]
        need(len(match) == 1, f"C4 raw PE byte package missing/duplicating {name}")
        for sec in ("text", "pdata", "xdata"):
            section = match[0].get("sections", {}).get(sec, {})
            need(section.get("present") is True, f"C4 raw section package lacks .{sec}: {name}")
            payload_path = resolve_package_path(root,
                "Runtime/Build/A4C4-Cumulative-RawSections/" + str(section.get("package_path", "")))
            payload = payload_path.read_bytes()
            need(sha256_bytes(payload) == section.get("sha256")
                 and len(payload) == int(section.get("raw_size", -1)),
                 f"C4 raw section bytes/hash/size do not match manifest: {name}:{sec}")
        exception = match[0].get("exception_directory", {})
        need(int(exception.get("record_count", 0)) > 0, f"C4 raw section image lacks exception records: {name}")
        exception_path = resolve_package_path(root,
            "Runtime/Build/A4C4-Cumulative-RawSections/" + str(exception.get("package_path", "")))
        need(sha256_file(exception_path) == exception.get("sha256")
             and exception_path.stat().st_size == int(exception.get("size", -1)),
             f"C4 raw exception-directory bytes do not reconcile: {name}")

    summary = reports["section_summary"]
    need(summary.get("authority") == "RAW_PE_FILE_BYTES"
         and summary.get("failed_image_count") == 0
         and summary.get("image_count") == sections.get("image_count"),
         "C4 raw-section summary does not reconcile with the extracted image manifest")

    lineage = reports["lineage"]
    expected_lineage = {
        "C4_1": "6f695dd96341911c2572d3dcbb50bc589d5cc951",
        "C4_2": "d412e0d8fefc8915310fec8b2e3edacbb5a86f11",
        "C4_3": "fc2464a7b4a15c3b5a72ed1ce0c2dcddf02b33d0",
        "C4_4": "59c2d654f81ce5ee3046bf5ae6e53ec622ac7781",
        "R1_3": "3825fd2a226716bc062f13c96435c9a47327c618",
        "R2_BASE": "5b5eda9c4c6661a7072f65c3b96995cb801140da",
    }
    need(lineage.get("accepted_predecessor_heads") == expected_lineage
         and lineage.get("candidate_descends_from_r1_3") is True
         and lineage.get("r2_1_accepted_sha") == "a58a2bb4b0d7b673a1f28e3d5df891172afa14fc"
         and lineage.get("r2_2_accepted_sha") == "8fef59c8a87ecef1042827f03af9b030e5b56766"
         and lineage.get("status") == "SOURCE_IDENTITY_RECONCILED",
         "C4 accepted predecessor/R1.3/R2.1/R2.2 lineage evidence differs from the locked graph")

    # Re-run both independent decoders from immutable packaged source against
    # the actual packaged image bytes. The workflow's earlier reports are
    # evidence inputs, never substitutes for this downloaded-package replay.
    image_paths = []
    for name in EXPECTED_C4_IMAGES:
        rel = ("Runtime/Build/A4C4-NativeBufferGuardLifecycle/" + name) if name.startswith("Guard") else (
            "Runtime/Build/A4C4-NativeBufferGuardLifecycle/R1.3-Boundary/" + name)
        image_paths.append(resolve_package_path(root, rel))
    positive_exe = resolve_package_path(root,
        "Runtime/Build/A4C4-NativeBufferGuardLifecycle/GuardLifecyclePositive.exe")
    unwind_sidecar = resolve_package_path(root,
        "Runtime/Build/A4C4-NativeBufferGuardLifecycle/GuardLifecyclePositive.exe.unwindinfo.json")
    linkmap_sidecar = resolve_package_path(root,
        "Runtime/Build/A4C4-NativeBufferGuardLifecycle/GuardLifecyclePositive.exe.unwind-linkmap.json")
    with tempfile.TemporaryDirectory(prefix="sharnou-a4c6-c4-raw-replay-") as temporary:
        temp = Path(temporary)
        raw_pe_replay_path = temp / "r2-1-independent-replay.json"
        raw_pe_command = [sys.executable, str(source / "Tools/Verify-A4C4RawPeUnwind.py")]
        for image in image_paths:
            raw_pe_command.extend(("--image", str(image)))
        raw_pe_command.extend(("--self-test", "--expected-source-sha", expected,
                               "--out", str(raw_pe_replay_path)))
        raw_pe_proc = subprocess.run(raw_pe_command, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, text=True)
        need(raw_pe_proc.returncode == 0 and raw_pe_replay_path.is_file(),
             "C4 R2.1 raw PE decoder failed on downloaded package bytes: " + raw_pe_proc.stdout[-6000:])
        raw_pe_replay = require_object(load_json(raw_pe_replay_path), "independent R2.1 replay")
        need(raw_pe_replay.get("schema") == "sharnou.r2-1-independent-pe-unwind-evidence.v2"
             and raw_pe_replay.get("expected_source_sha", "").lower() == expected
             and int(raw_pe_replay.get("mutation_count", -1)) == int(r21.get("mutation_count", -2))
             and len(raw_pe_replay.get("images", [])) == 10
             and all(row.get("rejected") is True for row in raw_pe_replay.get("mutation_rejections", [])),
             "C4 R2.1 independent raw-PE replay differs from the packaged exact-head matrix")
        replay_by_name = {row.get("image"): row for row in raw_pe_replay["images"]}
        for name, original in r21_by_name.items():
            replayed = replay_by_name.get(name)
            need(isinstance(replayed, dict)
                 and replayed.get("image_sha256") == original.get("image_sha256")
                 and replayed.get("runtime_functions") == original.get("runtime_functions"),
                 f"C4 R2.1 replay raw function decode changed: {name}")
        raw_pe_coverage_path = temp / "r2-1-coverage.json"
        coverage_command = [sys.executable, str(source / "Tests/Test-A4C4RawPeCoverage.py"),
                            "--report", str(raw_pe_replay_path), "--expected-source-sha", expected,
                            "--expected-images", "10", "--expected-functions", "18",
                            "--out", str(raw_pe_coverage_path)]
        coverage_proc = subprocess.run(coverage_command, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, text=True)
        need(coverage_proc.returncode == 0 and raw_pe_coverage_path.is_file(),
             "C4 R2.1 per-function raw-byte mutation coverage replay failed: " + coverage_proc.stdout[-6000:])
        raw_pe_coverage = require_object(load_json(raw_pe_coverage_path), "independent R2.1 coverage replay")
        need(raw_pe_coverage.get("result") == "PASS"
             and int(raw_pe_coverage.get("mutation_count", -1)) == int(raw_pe_replay["mutation_count"])
             and int(raw_pe_coverage.get("expected_mutation_count", -1)) == int(raw_pe_replay["mutation_count"]),
             "C4 R2.1 independent function-coverage matrix did not reconcile")

        raw_prologue_replay_path = temp / "r2-2-independent-replay.json"
        raw_prologue_command = [sys.executable, str(source / "Tools/Verify-A4C4RawPrologueUnwind.py")]
        for image in image_paths:
            raw_prologue_command.extend(("--image", str(image)))
        raw_prologue_command.extend((
            "--self-test", "--expected-source-sha", expected,
            "--unwind-sidecar", str(unwind_sidecar),
            "--linkmap-sidecar", str(linkmap_sidecar),
            "--out", str(raw_prologue_replay_path),
        ))
        raw_prologue_proc = subprocess.run(raw_prologue_command, stdout=subprocess.PIPE,
                                           stderr=subprocess.STDOUT, text=True)
        need(raw_prologue_proc.returncode == 0 and raw_prologue_replay_path.is_file(),
             "C4 R2.2 raw prologue/unwind replay failed on downloaded package bytes: " + raw_prologue_proc.stdout[-6000:])
        raw_prologue_replay = require_object(load_json(raw_prologue_replay_path), "independent R2.2 replay")
        need(raw_prologue_replay.get("schema") == "sharnou.r2-2-prologue-unwind-evidence.v1"
             and raw_prologue_replay.get("expected_source_sha", "").lower() == expected
             and int(raw_prologue_replay.get("raw_mutation_count", -1)) == 172
             and len(raw_prologue_replay.get("raw_mutation_rejections", [])) == 172
             and all(row.get("rejected") is True for row in raw_prologue_replay.get("raw_mutation_rejections", []))
             and raw_prologue_replay.get("sidecar_co_mutation", {}).get("raw_report_unchanged") is True,
             "C4 R2.2 independent raw-prologue replay differs from the 172-mutation accepted matrix")
        replay_prologue_by_name = {row.get("image"): row for row in raw_prologue_replay.get("images", [])}
        for name, original in r22_by_name.items():
            replayed = replay_prologue_by_name.get(name)
            need(isinstance(replayed, dict)
                 and replayed.get("image_sha256") == original.get("image_sha256")
                 and replayed.get("all_operations_match") is True,
                 f"C4 R2.2 raw instruction/unwind correspondence replay changed: {name}")
        raw_prologue_coverage_path = temp / "r2-2-coverage.json"
        raw_prologue_coverage_log = temp / "r2-2-coverage.log"
        coverage_command = [sys.executable, str(source / "Tests/Test-A4C4RawPrologueCoverage.py"),
                            "--report", str(raw_prologue_replay_path), "--expected-source-sha", expected]
        coverage_proc = subprocess.run(coverage_command, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, text=True)
        raw_prologue_coverage_log.write_text(coverage_proc.stdout, encoding="utf-8")
        need(coverage_proc.returncode == 0
             and "R2.2 function-scoped raw prologue coverage: PASS" in coverage_proc.stdout,
             "C4 R2.2 per-function mutation coverage replay failed: " + coverage_proc.stdout[-6000:])

    return {
        "evidence_reports_checked": len(spec) + 2 + 7 + 1,
        "r1_1_hosts": 2,
        "r1_3_positive_images": 7,
        "r2_1_images": 10,
        "r2_1_runtime_functions": raw_function_count,
        "r2_2_images": 10,
        "r2_2_mutations": 172,
        "inherited_regressions": 19,
        "raw_section_images": sections["image_count"],
        "r2_1_independent_downloaded_byte_replay": True,
        "r2_2_independent_downloaded_byte_replay": True,
    }


def load_python_module(path: Path, module_name: str) -> Any:
    spec = importlib.util.spec_from_file_location(module_name, path)
    need(spec is not None and spec.loader is not None, f"cannot load independent verifier module: {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    spec.loader.exec_module(module)
    return module


def verify_c54_independently(root: Path, expected: str) -> dict[str, Any]:
    source = root / "Source/Repository"
    runtime_source = root / "RuntimeSource/Repository"
    build = root / "Runtime/Build/A4C5.4"
    dll = resolve_package_path(root, "Runtime/Build/A4C5.4/SharnouNativeMemoryProbe.dll")
    evidence = resolve_package_path(root, "Runtime/Build/A4C5.4/c5-4-runtime-evidence.json")
    runtime = load_json(evidence)
    need(runtime.get("candidate_sha", "").lower() == expected, "C5.4 runtime evidence candidate SHA mismatch")
    module = load_python_module(source / "Tools/Verify-A4C5ProbeDllAndRuntime.py", "a4c6_c54_independent_verifier")
    pe_report = module.verify_probe_dll(dll)
    runtime_report = module.verify_runtime(evidence, dll, runtime_source)
    need(pe_report.get("dll_sha256") == sha256_file(dll) and pe_report.get("export_count") == 7,
         "independent C5.4 DLL parser did not confirm the exact seven-export image")
    need(runtime_report.get("candidate_sha", "").lower() == expected
         and runtime_report.get("direct_export_call_count") == 7
         and runtime_report.get("caller_execution_count") == 7,
         "independent C5.4 runtime replay did not confirm seven exports and seven generated callers")
    return {"dll_sha256": pe_report["dll_sha256"], "export_count": pe_report["export_count"],
            "direct_export_calls": runtime_report["direct_export_call_count"],
            "generated_caller_executions": runtime_report["caller_execution_count"],
            "independent_verifier": "Tools/Verify-A4C5ProbeDllAndRuntime.py"}


def replay_c55_adversarial(root: Path, expected: str, packaged: dict[str, Any]) -> dict[str, Any]:
    source = root / "Source/Repository"
    runtime_source = root / "RuntimeSource/Repository"
    build = root / "Runtime/Build"
    dll = resolve_package_path(root, "Runtime/Build/A4C5.4/SharnouNativeMemoryProbe.dll")
    runtime_evidence = resolve_package_path(root, "Runtime/Build/A4C5.4/c5-4-runtime-evidence.json")
    callers = resolve_package_path(root, "Runtime/Build/A4C5.4/callers/positive_read_u8_span.exe") .parent
    manifest = resolve_package_path(root, "RuntimeSource/Repository/Manifests/Win64NativeMemoryBorrowSignatures.v1.json")
    verifier = source / "Tools/Verify-A4C5AdversarialBorrowBoundary.py"
    c54_verifier = source / "Tools/Verify-A4C5ProbeDllAndRuntime.py"
    c53_verifier = source / "Tools/Verify-A4C5BorrowCallLowering.py"
    with tempfile.TemporaryDirectory(prefix="sharnou-a4c6-c55-replay-") as temporary:
        temp = Path(temporary)
        report_path = temp / "c5-5-independent-replay.json"
        mutation_root = temp / "Mutants"
        command = [
            sys.executable, str(verifier),
            "--dll", str(dll),
            "--runtime-evidence", str(runtime_evidence),
            "--source-root", str(source),
            "--runtime-source-root", str(runtime_source),
            "--callers-root", str(callers),
            "--manifest", str(manifest),
            "--c54-verifier", str(c54_verifier),
            "--c53-verifier", str(c53_verifier),
            "--expected-head", expected,
            "--mutation-root", str(mutation_root),
            "--report", str(report_path),
        ]
        proc = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        need(proc.returncode == 0 and report_path.is_file(),
             "independent C5.5 downloaded-package replay failed: " + proc.stdout[-8000:])
        replay = require_object(load_json(report_path), "independent C5.5 replay report")
        need(replay.get("candidate_sha", "").lower() == expected
             and replay.get("disposition") == "PASS_A4C5_5_ADVERSARIAL_AND_AGGREGATE_REPLAY"
             and int(replay.get("mutation_count", -1)) == 10
             and len(replay.get("dll_adversarial_mutations", [])) == 8
             and len(replay.get("caller_adversarial_mutations", [])) == 2
             and replay.get("all_mutations_rejected_for_expected_semantic_reason") is True,
             "independent C5.5 replay did not produce the full ten-case rejection matrix")
        packaged_names = {
            row.get("mutation") for row in packaged.get("dll_adversarial_mutations", [])
        } | {row.get("mutation") for row in packaged.get("caller_adversarial_mutations", [])}
        replay_names = {
            row.get("mutation") for row in replay.get("dll_adversarial_mutations", [])
        } | {row.get("mutation") for row in replay.get("caller_adversarial_mutations", [])}
        need(packaged_names == replay_names and len(replay_names) == 10,
             "C5.5 packaged and independent replay mutation identities differ")
        need(all(row.get("result") == "PASS_REJECTED" and row.get("observed_rejection")
                 for row in replay.get("dll_adversarial_mutations", [])),
             "C5.5 replay has a DLL mutation without an observed semantic rejection")
        need(all(row.get("result") == "PASS_REJECTED_BY_RAW_PE_SEMANTIC_DECODER"
                 and row.get("observed_rejection") for row in replay.get("caller_adversarial_mutations", [])),
             "C5.5 replay has a caller mutation without a raw-PE semantic rejection")
        return {"disposition": replay["disposition"], "mutation_count": replay["mutation_count"],
                "dll_mutations": 8, "caller_mutations": 2, "independent_replay": True}


def verify_c5(root: Path, expected: str) -> tuple[dict[str, Any], dict[str, Any], dict[str, Any], dict[str, Any], dict[str, Any], dict[str, Any], dict[str, Any], dict[str, Any]]:
    paths = {
        "c51": "Runtime/Build/A4C5.1-BorrowContract/c5-1-contract-evidence.json",
        "c52": "Runtime/Build/A4C5.2-AstBorrowBinding/c5-2-ast-borrow-evidence.json",
        "c53": "Runtime/Build/A4C5.3-BorrowCallLowering/c5-3-borrow-call-lowering-evidence.json",
        "c54": "Runtime/Build/A4C5.4/c5-4-runtime-evidence.json",
        "c55": "Runtime/Build/A4C5.5/adversarial-evidence.json",
    }
    schemas = {
        "c51": "sharnou.a4c5-1.borrow-contract-evidence.v1",
        "c52": "sharnou.a4c5-2.ast-borrow-binding-evidence.v1",
        "c53": "sharnou.a4c5-3.win64-borrow-call-lowering-evidence.v1",
        "c54": "sharnou.a4-c5-4.probe-dll-runtime-evidence.v1",
        "c55": "sharnou.a4-c5-5.adversarial-borrow-boundary.v1",
    }
    reports = {name: candidate_report(root, expected, path, schemas[name]) for name, path in paths.items()}
    c51,c52,c53,c54,c55 = (reports[k] for k in ("c51","c52","c53","c54","c55"))
    need(c51.get("result") == "PASS_CONTRACT_ONLY" and c51.get("execution_status") == "C5_BORROW_CONTRACT"
         and c51.get("executable_import_activation") is False and int(c51.get("generated_pe_images", -1)) == 0
         and int(c51.get("failed_assertions", -1)) == 0,
         "C5.1 contract-only evidence failed or overclaims runtime qualification")
    need(c52.get("result") == "PASS_AST_PRE_EMISSION" and int(c52.get("positive_count", -1)) == 7
         and int(c52.get("negative_category_count", -1)) == 8
         and int(c52.get("rejected_fixture_count", -1)) == 9
         and int(c52.get("generated_pe_image_count", -1)) == 0,
         "C5.2 AST-only evidence failed or emitted a PE")
    need(c53.get("result") == "PASS_WIN64_BORROW_CALL_LOWERING_STATIC"
         and int(c53.get("signature_count", -1)) == 7
         and int(c53.get("positive_source_image_count", -1)) == 7
         and int(c53.get("independently_verified_callsite_count", -1)) == 7
         and int(c53.get("total_import_count", -1)) == 36
         and c53.get("native_probe_runtime_executed") is False
         and c53.get("probe_dll_pe_emitted") is False,
         "C5.3 static-lowering-only boundary changed")
    c53_rows = c53.get("source_images", [])
    expected_c53_symbols = set(EXPECTED_EXPORTS)
    need(len(c53_rows) == 7 and {row.get("symbol") for row in c53_rows} == expected_c53_symbols,
         "C5.3 aggregate does not bind all seven distinct source-image callsites")
    c53_build = root / "Runtime/Build/A4C5.3-BorrowCallLowering"
    for row in c53_rows:
        fixture = str(row.get("fixture", ""))
        need(fixture.startswith("positive_") and fixture.endswith(".sharnou"),
             f"C5.3 unexpected positive fixture identity: {fixture}")
        stem = Path(fixture).stem
        exe = resolve_package_path(root, f"Runtime/Build/A4C5.3-BorrowCallLowering/{stem}.exe")
        sidecar = resolve_package_path(root, f"Runtime/Build/A4C5.3-BorrowCallLowering/{stem}.exe.c5-borrow-calls.json")
        independent = resolve_package_path(root, f"Runtime/Build/A4C5.3-BorrowCallLowering/{stem}.independent-lowering-report.json")
        need(sha256_file(exe) == row.get("executable_sha256")
             and sha256_file(sidecar) == row.get("callsite_sidecar_sha256")
             and sha256_file(independent) == row.get("independent_report_sha256"),
             f"C5.3 source-image PE/sidecar/independent-report hash mismatch: {fixture}")
        fixture_source = resolve_package_path(root, f"Source/Repository/Tests/A4C5.2/{fixture}")
        need(fixture_source.is_file(), f"C5.3 source fixture is not present in immutable source closure: {fixture}")
        sidecar_doc = require_object(load_json(sidecar), f"C5.3 sidecar {fixture}")
        need(sidecar_doc.get("source_commit", "").lower() == expected
             and len(sidecar_doc.get("calls", [])) == 1
             and sidecar_doc["calls"][0].get("symbol") == row.get("symbol"),
             f"C5.3 sidecar candidate/call binding mismatch: {fixture}")
        independent_doc = require_object(load_json(independent), f"C5.3 independent report {fixture}")
        need(independent_doc.get("candidate_sha", "").lower() == expected
             and independent_doc.get("result") == "PASS_A4C5_BORROW_LOWERING"
             and independent_doc.get("symbol") == row.get("symbol"),
             f"C5.3 independent raw-PE report mismatch: {fixture}")
    need(c54.get("disposition") == "PASS_C5_4_PROBE_DLL_AND_SYNCHRONOUS_RUNTIME"
         and int(c54.get("checks_failed", -1)) == 0 and int(c54.get("dll_bytes", -1)) == 5120
         and len(c54.get("direct_export_calls", [])) == 7
         and len(c54.get("caller_executions", [])) == 7
         and len(c54.get("guard_mutations", [])) == 2,
         "C5.4 generated DLL/runtime evidence incomplete")
    need(c55.get("disposition") == "PASS_A4C5_5_ADVERSARIAL_AND_AGGREGATE_REPLAY"
         and int(c55.get("mutation_count", -1)) == 10
         and len(c55.get("dll_adversarial_mutations", [])) == 8
         and len(c55.get("caller_adversarial_mutations", [])) == 2
         and c55.get("all_mutations_rejected_for_expected_semantic_reason") is True,
         "C5.5 ten-case adversarial suite did not pass")
    inherited = candidate_report(root, expected,
        "Runtime/Build/A4C5.5/Inherited/inherited-regression-matrix.json",
        "sharnou.a4c5-5.inherited-regression-matrix.v1")
    need(int(inherited.get("suite_count", -1)) == 19 and int(inherited.get("failed_count", -1)) == 0
         and inherited.get("result") == "PASS_19_OF_19"
         and len(inherited.get("suites", [])) == 19, "C5.5 inherited regression matrix is not 19/19")
    c54_replay = verify_c54_independently(root, expected)
    c55_replay = replay_c55_adversarial(root, expected, c55)
    for row in c55.get("dll_adversarial_mutations", []):
        need(row.get("result") == "PASS_REJECTED" and row.get("expected_rejection") and row.get("observed_rejection"),
             f"C5.5 DLL mutation lacks a matched observed rejection: {row.get('mutation')}")
        mutant_name = str(row.get("mutation", "")) + ".dll"
        mutant = resolve_package_path(root, f"Runtime/Build/A4C5.5/Mutants/DLL/{mutant_name}")
        need(str(row.get("mutant_path", "")).replace("\\", "/").endswith("/" + mutant_name)
             and sha256_file(mutant) == row.get("mutant_sha256"),
             f"C5.5 DLL mutant path/hash mismatch: {row.get('mutation')}")
    for row in c55.get("caller_adversarial_mutations", []):
        need(row.get("result") == "PASS_REJECTED_BY_RAW_PE_SEMANTIC_DECODER"
             and row.get("expected_rejection") and row.get("observed_rejection"),
             f"C5.5 caller mutation lacks a matched raw-PE semantic rejection: {row.get('mutation')}")
        mutant_name = str(row.get("mutation", "")) + ".exe"
        mutant = resolve_package_path(root, f"Runtime/Build/A4C5.5/Mutants/{mutant_name}")
        need(str(row.get("mutant_path", "")).replace("\\", "/").endswith("/" + mutant_name)
             and sha256_file(mutant) == row.get("mutant_sha256"),
             f"C5.5 caller mutant path/hash mismatch: {row.get('mutation')}")
        sidecar = Path(str(mutant) + ".c5-borrow-calls.json")
        need(sidecar.is_file() and sha256_file(sidecar) == row.get("mutant_sidecar_sha256"),
             f"C5.5 caller mutant sidecar hash mismatch: {row.get('mutation')}")
    return c51,c52,c53,c54,c55,inherited,c54_replay,c55_replay


def verify_a4b(root: Path, expected: str) -> dict[str, Any]:
    rel = "Runtime/Build/A4B-AlternativeExecution/c6-a4b-alternative-runtime.json"
    report = candidate_report(root, expected, rel, "sharnou.a4-c6.a4b-alternative-execution.v1")
    need(report.get("disposition") == "PASS_A4B_ALTERNATIVE_INPUT_EXECUTION"
         and int(report.get("exit_code", -1)) == 0 and int(report.get("stdout_line_count", -1)) == 22
         and int(report.get("total_results", -1)) == 22,
         "A4-B alternative caller did not execute all 22 output assertions successfully")
    exe = resolve_build_reference(root, str(report.get("exe_path", "")))
    stdout = resolve_build_reference(root, str(report.get("stdout_path", "")))
    dll = resolve_build_reference(root, str(report.get("probe_dll_path", "")))
    need(sha256_file(exe) == report.get("exe_sha256"), "A4-B alternative caller executable SHA-256 mismatch")
    need(sha256_file(stdout) == report.get("stdout_sha256"), "A4-B alternative caller stdout SHA-256 mismatch")
    need(sha256_file(dll) == report.get("probe_dll_sha256"), "A4-B probe DLL SHA-256 mismatch")
    stdout_lines = [line.strip() for line in stdout.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
    need(len(stdout_lines) == 22 and int(report.get("stdout_line_count", -1)) == len(stdout_lines),
         "A4-B captured stdout does not contain exactly 22 nonempty runtime results")
    try:
        observed_stdout_values = [int(line, 10) for line in stdout_lines]
    except ValueError as exc:
        raise QualificationError("A4-B stdout contains a non-decimal runtime result") from exc
    need(observed_stdout_values[-1] == 1, "A4-B stdout mixed HANDLE/DWORD result is not one")
    generated_source = resolve_build_reference(root, "Build/A4B-AlternativeExecution/A4BAlternativeCalls.sharnou")
    source_fixture = resolve_package_path(root, "Source/Repository/Tests/A4/A4BProbeExports.sharnou")
    source_probe_definition = resolve_package_path(
        root, "Source/Repository/Stage0/A4BWin64CallBoundaryProbe.ps1"
    )
    # The A4-B runner hashes its inputs from the Windows checkout.  That
    # checkout snapshot is packaged separately because Git's canonical blobs
    # may use LF while the Windows worktree uses CRLF.
    runtime_source_fixture = resolve_package_path(
        root, "RuntimeSource/Repository/Tests/A4/A4BProbeExports.sharnou"
    )
    runtime_probe_definition = resolve_package_path(
        root, "RuntimeSource/Repository/Stage0/A4BWin64CallBoundaryProbe.ps1"
    )
    need(
        normalize_windows_checkout_source(runtime_source_fixture.read_bytes(), "A4-B runtime fixture")
        == normalize_windows_checkout_source(source_fixture.read_bytes(), "A4-B Git fixture"),
        "A4-B runtime fixture differs from its Git source beyond CRLF checkout normalization",
    )
    need(
        normalize_windows_checkout_source(runtime_probe_definition.read_bytes(), "A4-B runtime probe definition")
        == normalize_windows_checkout_source(source_probe_definition.read_bytes(), "A4-B Git probe definition"),
        "A4-B runtime probe definition differs from its Git source beyond CRLF checkout normalization",
    )
    need(
        sha256_file(generated_source) == report.get("generated_source_sha256")
        and sha256_file(runtime_source_fixture) == report.get("dll_fixture_sha256")
        and sha256_file(runtime_probe_definition) == report.get("probe_definition_sha256"),
        "A4-B generated source/Windows-checkout fixture/probe-definition hashes do not reconcile with packaged bytes",
    )
    need(report.get("runner_os") == "Windows" and report.get("runner_image") == "win22"
         and str(report.get("windows_build")) == "20348"
         and report.get("process_architecture") == "X64",
         "A4-B alternative caller was not executed on Windows Server 2022 x64")
    arities = report.get("arities")
    nested = report.get("nested_calls")
    need(isinstance(arities, list) and len(arities) == 17, "A4-B alternative report must contain arities 0..16")
    need(isinstance(nested, list) and len(nested) == 4, "A4-B alternative report must contain four nested call patterns")
    scalar_inputs: list[int] = []
    for arity, row in enumerate(arities):
        need(int(row.get("arity", -1)) == arity and row.get("passed") is True,
             f"A4-B alternative arity row {arity} is not a PASS")
        arguments = row.get("arguments")
        need(isinstance(arguments, list) and len(arguments) == arity,
             f"A4-B alternative arity {arity} argument count mismatch")
        expected_args = [1001 + arity * 100 + ordinal * 3 for ordinal in range(arity)]
        need(arguments == expected_args, f"A4-B alternative arity {arity} vector is not the locked disjoint vector")
        scalar_inputs.extend(arguments)
        weighted = sum((index + 1) * value for index, value in enumerate(arguments))
        need(int(row.get("expected", -1)) == weighted == int(row.get("actual", -2))
             and observed_stdout_values[arity] == weighted,
             f"A4-B alternative arity {arity} expected/observed total mismatch")
    for index, row in enumerate(nested):
        need(int(row.get("case", -1)) == index and row.get("passed") is True,
             f"A4-B nested call row {index} is not a PASS")
        need(int(row.get("expected", -1)) == EXPECTED_ARITY_NESTED_TOTALS[index]
             and int(row.get("actual", -2)) == EXPECTED_ARITY_NESTED_TOTALS[index]
             and observed_stdout_values[17 + index] == EXPECTED_ARITY_NESTED_TOTALS[index],
             f"A4-B nested call {index} total differs from locked expected value/stdout")
        need(isinstance(row.get("inputs"), list), f"A4-B nested call {index} has no leaf inputs")
        scalar_inputs.extend(int(value) for value in row["inputs"])
    need(len(scalar_inputs) == 156 and len(set(scalar_inputs)) == 156,
         "A4-B alternative scalar vector must contain exactly 156 unique inputs")
    need(report.get("alternative_scalar_inputs") == scalar_inputs
         and report.get("alternative_scalar_input_count") == 156
         and report.get("alternative_scalar_inputs_unique") is True,
         "A4-B flat alternative input inventory does not reconcile with per-call vectors")
    mixed = report.get("mixed_handle_dword", {})
    need(mixed.get("passed") is True and int(mixed.get("result", 0)) == 1
         and mixed.get("handle_value") == "0xFFFFFFFFFFFFFFFF"
         and mixed.get("preserved_sentinel_dwords") == EXPECTED_SENTINEL_DWORDS,
         "A4-B mixed HANDLE/DWORD sentinel assertions are incomplete")
    need(mixed.get("handle_argument_positions") == ["RCX", "entry RSP+0x28"]
         and mixed.get("dword_argument_positions") == ["RDX", "R8", "R9", "entry RSP+0x30"],
         "A4-B mixed Win64 register/stack positions changed")

    pe = report.get("pe_verification", {})
    need(pe.get("sharnou_pe_verifier_passed") is True
         and pe.get("raw_pe_image_count") == 2 and pe.get("raw_prologue_image_count") == 2
         and pe.get("all_prologue_operations_match") is True,
         "A4-B independent PE/unwind verification evidence incomplete")
    for kind, list_key, report_key in (
        ("r2_1", "raw_pe_images", "raw_pe_unwind_report_path"),
        ("r2_2", "raw_prologue_images", "raw_prologue_unwind_report_path"),
    ):
        raw_report_path = resolve_build_reference(root, str(pe.get(report_key, "")))
        expected_digest_key = "raw_pe_unwind_report_sha256" if kind == "r2_1" else "raw_prologue_unwind_report_sha256"
        need(sha256_file(raw_report_path) == pe.get(expected_digest_key), f"A4-B {kind} report hash mismatch")
        raw = require_object(load_json(raw_report_path), f"A4-B {kind} raw report")
        expected_raw_schema = "sharnou.r2-1-independent-pe-unwind-evidence.v2" if kind == "r2_1" else "sharnou.r2-2-prologue-unwind-evidence.v1"
        need(raw.get("schema") == expected_raw_schema and raw.get("expected_source_sha", "").lower() == expected,
             f"A4-B {kind} raw report schema/source pin mismatch")
        raw_images = raw.get("images", [])
        rows = pe.get(list_key, [])
        need(len(rows) == 2 and len(raw_images) == 2, f"A4-B {kind} must reconcile two PE images")
        by_name = {row.get("image"): row for row in raw_images}
        for image_name in ("Sharnou.dll", "A4BAlternativeExecution.exe"):
            outer = [row for row in rows if row.get("image") == image_name]
            need(len(outer) == 1 and image_name in by_name, f"A4-B {kind} image missing/duplicated: {image_name}")
            actual_image = dll if image_name == "Sharnou.dll" else exe
            raw_image = by_name[image_name]
            digest = sha256_file(actual_image)
            need(outer[0].get("image_sha256") == digest == raw_image.get("image_sha256"),
                 f"A4-B {kind} raw image SHA-256 mismatch: {image_name}")
            count = int(raw_image.get("exception_directory", {}).get("record_count", 0))
            need(count > 0 and int(outer[0].get("runtime_function_count", -1)) == count,
                 f"A4-B {kind} runtime-function count mismatch: {image_name}")
            if kind == "r2_2":
                need(outer[0].get("all_operations_match") is True and raw_image.get("all_operations_match") is True,
                     f"A4-B R2.2 prologue/unwind operations mismatch: {image_name}")
    return {
        "candidate_sha": expected,
        "exe_sha256": report["exe_sha256"],
        "stdout_sha256": report["stdout_sha256"],
        "arity_count": 17,
        "nested_call_count": 4,
        "unique_scalar_input_count": 156,
        "nested_totals": EXPECTED_ARITY_NESTED_TOTALS,
        "mixed_handle_dword": "PASS",
        "raw_pe_images": 2,
        "raw_unwind_and_prologue_images": 2,
    }


def verify_c5_alternative(root: Path, expected: str) -> dict[str, Any]:
    rel = "Runtime/Build/A4C5-AlternativeRuntime/c6-c5-alternative-runtime.json"
    report = candidate_report(root, expected, rel, "sharnou.a4-c6.c5-alternative-runtime.v1")
    dll = resolve_package_path(root, "Runtime/Build/A4C5.4/SharnouNativeMemoryProbe.dll")
    runtime_evidence = resolve_package_path(root, "Runtime/Build/A4C5.4/c5-4-runtime-evidence.json")
    need(report.get("disposition") == "PASS_C5_ALTERNATIVE_INPUT_RUNTIME"
         and report.get("dll_path_name") == "SharnouNativeMemoryProbe.dll"
         and report.get("dll_sha256") == sha256_file(dll)
         and report.get("dll_sha256") == load_json(runtime_evidence).get("dll_sha256")
         and int(report.get("dll_size_bytes", -1)) == 5120,
         "C5 alternative report DLL identity does not reconcile to the packaged C5.4 DLL")
    need(sha256_file(runtime_evidence) == report.get("runtime_evidence_sha256"),
         "C5 alternative report is bound to a different C5.4 runtime evidence file")
    need(int(report.get("pointer_size_bytes", -1)) == 8 and report.get("load_library") == "PASS"
         and report.get("dll_base_above_4_gib") is True,
         "C5 alternative runtime did not prove a 64-bit loaded module above 4 GiB")
    dll_base = int(report.get("dll_base_address", 0))
    need(dll_base > FOUR_GIB and report.get("dll_base_address_hex") == f"0x{dll_base:016X}",
         "C5 alternative loaded DLL base is not strictly above 4 GiB or its numeric/hex address disagrees")
    exports = report.get("resolved_export_addresses", {})
    need(set(exports) == set(EXPECTED_EXPORTS) and int(report.get("get_proc_address_count", -1)) == 7,
         "C5 alternative report does not resolve exactly seven required exports")
    export_addresses = []
    for symbol, row in exports.items():
        address = int(row.get("address", 0))
        export_addresses.append(address)
        need(address > FOUR_GIB and row.get("above_4_gib") is True
             and row.get("address_hex") == f"0x{address:016X}",
             f"C5 alternative export address is not >4 GiB or numeric/hex address disagrees: {symbol}")
    need(len(set(export_addresses)) == 7, "C5 alternative GetProcAddress resolved aliased export addresses")
    need(report.get("raw_pe_export_module_name") == "SharnouNativeMemoryProbe.dll"
         and report.get("raw_pe_export_names") == sorted(EXPECTED_EXPORTS),
         "C5 alternative independently parsed raw PE export identity differs from contract")

    calls = report.get("calls")
    need(isinstance(calls, list) and len(calls) == 7 and [row.get("symbol") for row in calls] == EXPECTED_EXPORTS,
         "C5 alternative report must contain exactly seven ordered export invocations")
    need(int(report.get("call_count", -1)) == 7 and int(report.get("count_return_call_count", -1)) == 5
         and int(report.get("native_invocation_count", -1)) == 8,
         "C5 alternative invocation cardinality must be seven exports plus one negative invocation")
    count_rows = [row for row in calls if row.get("return_kind") == "DWORD_BYTE_COUNT"]
    need(len(count_rows) == 5, "C5 alternative must classify exactly five bounded DWORD byte-count returns")
    for row in calls:
        need(isinstance(row.get("inputs"), dict) and isinstance(row.get("outputs"), dict),
             f"C5 export call omits its explicit input/output vectors: {row.get('symbol')}")
        need(row.get("all_pre_call_canaries_intact") is True and row.get("all_post_call_canaries_intact") is True,
             f"C5 export call has a damaged/missing pre-/post-call guard: {row.get('symbol')}")
        before = row.get("canaries_before", {})
        after = row.get("canaries_after", {})
        need(before and set(before) == set(after), f"C5 export call has unmatched canary snapshot members: {row.get('symbol')}")
        for name in before:
            b, a = before[name], after[name]
            need(b.get("intact") is True and a.get("intact") is True
                 and b.get("leading_expected_hex") == a.get("leading_expected_hex")
                 == b.get("leading_observed_hex") == a.get("leading_observed_hex")
                 and b.get("trailing_expected_hex") == a.get("trailing_expected_hex")
                 == b.get("trailing_observed_hex") == a.get("trailing_observed_hex"),
                 f"C5 export call canary changed byte-for-byte across {row.get('symbol')} for {name}")
        if row.get("return_kind") == "DWORD_BYTE_COUNT":
            capacity = int(row.get("capacity_bytes", -1))
            result = int(row.get("return_value", -1))
            need(row.get("return_within_capacity") is True and 0 <= result <= capacity,
                 f"C5 byte-count return escaped capacity: {row.get('symbol')}")
    need(calls[0].get("return_value") == 37 and calls[1].get("return_value") == 29
         and calls[2].get("return_value") == 32 and calls[3].get("return_value") == 17
         and calls[4].get("return_value") == 16,
         "C5 direct export byte-count values differ from alternative vectors")
    need(calls[5].get("return_value") == 0x6D and calls[5].get("outputs", {}).get("matches_input") is True,
         "C5 ReadU8Single scalar output mismatch")
    need(calls[6].get("return_value") == 1 and calls[6].get("outputs", {}).get("value_i32") == -123456782,
         "C5 ReadWriteI32Single status/output mismatch")

    negatives = report.get("negative_tests", [])
    need(len(negatives) == 1, "C5 alternative runtime must contain one invalid-length negative test")
    negative = negatives[0]
    need(negative.get("symbol") == "SharnouProbeTransformI32Span"
         and negative.get("test") == "reject_non_divisible_i32_byte_length"
         and int(negative.get("passed_length_bytes", -1)) == 7
         and int(negative.get("return_value", -1)) == 0
         and negative.get("payload_unchanged") is True
         and negative.get("payload_before_hex") == negative.get("payload_after_hex")
         and negative.get("all_pre_call_canaries_intact") is True
         and negative.get("all_post_call_canaries_intact") is True,
         "C5 alternative seven-byte I32 rejection did not return zero with unchanged payload/guards")
    before, after = negative.get("canaries_before", {}), negative.get("canaries_after", {})
    need(before and set(before) == set(after), "C5 negative test canary snapshots are incomplete")
    for name in before:
        b, a = before[name], after[name]
        need(b.get("intact") is True and a.get("intact") is True
             and b.get("leading_expected_hex") == a.get("leading_expected_hex") == b.get("leading_observed_hex") == a.get("leading_observed_hex")
             and b.get("trailing_expected_hex") == a.get("trailing_expected_hex") == b.get("trailing_observed_hex") == a.get("trailing_observed_hex"),
             f"C5 negative test changed canaries byte-for-byte for {name}")

    pointers = report.get("pointer_observations", [])
    need(len(pointers) == int(report.get("buffer_count", -1)) and len(pointers) == 11,
         "C5 alternative pointer observation inventory must contain all eleven fresh allocations")
    names = set()
    data_addresses = []
    allocation_addresses = []
    for row in pointers:
        name = str(row.get("name", ""))
        need(name and name not in names, f"C5 alternative pointer observation name duplicate/empty: {name}")
        names.add(name)
        data_pointer = int(row.get("data_pointer", 0))
        allocation_base = int(row.get("allocation_base_address", 0))
        data_addresses.append(data_pointer)
        allocation_addresses.append(allocation_base)
        need(data_pointer > FOUR_GIB and allocation_base > FOUR_GIB
             and row.get("pointer_above_4_gib") is True
             and row.get("data_pointer_hex") == f"0x{data_pointer:016X}"
             and row.get("allocation_base_address_hex") == f"0x{allocation_base:016X}"
             and int(row.get("required_alignment", 0)) in (1, 4)
             and int(row.get("actual_alignment_remainder", -1)) == 0,
             f"C5 allocated native pointer is not >4 GiB/aligned or numeric/hex pointer disagrees: {name}")
        canary = row.get("canaries", {})
        need(canary.get("intact") is True and canary.get("leading_expected_hex") == canary.get("leading_observed_hex")
             and canary.get("trailing_expected_hex") == canary.get("trailing_observed_hex"),
             f"C5 final pointer canary failure: {name}")
    need(len(set(data_addresses)) == 11 and len(set(allocation_addresses)) == 11,
         "C5 alternative buffer allocation/data pointers alias across the eleven fresh buffers")
    need(report.get("all_pointers_above_4_gib") is True and report.get("all_canaries_intact") is True,
         "C5 alternative aggregate pointer/canary assertion did not pass")
    negative_name = str(negative.get("buffer", ""))
    def find_input_buffer_names(value: Any) -> set[str]:
        found: set[str] = set()
        if isinstance(value, dict):
            item = value.get("buffer")
            if isinstance(item, str):
                found.add(item)
            for child in value.values():
                found.update(find_input_buffer_names(child))
        elif isinstance(value, list):
            for child in value:
                found.update(find_input_buffer_names(child))
        return found
    normal_input_buffers = find_input_buffer_names([row.get("inputs", {}) for row in calls])
    need(negative_name and negative_name in names and negative_name not in normal_input_buffers,
         "C5 seven-byte I32 rejection does not identify a fresh allocation independent of all seven normal export inputs")
    return {
        "candidate_sha": expected,
        "dll_sha256": sha256_file(dll),
        "dll_base_address": report["dll_base_address_hex"],
        "resolved_exports": len(exports),
        "pointer_observations": len(pointers),
        "contract_export_calls": len(calls),
        "negative_invocations": 1,
        "native_invocations": 8,
        "count_return_calls": 5,
        "canaries_verified": True,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package-root", type=Path, required=True)
    parser.add_argument("--repo-root", type=Path, required=True)
    parser.add_argument("--expected-head", required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    try:
        expected = args.expected_head.lower()
        need(re.fullmatch(r"[0-9a-f]{40}", expected) is not None, "expected head must be a full lowercase Git SHA-1")
        root = args.package_root.resolve()
        repo = args.repo_root.resolve()
        need(root.is_dir() and repo.is_dir(), "package-root and repo-root must be existing directories")
        head = subprocess.run(["git", "-C", str(repo), "rev-parse", "HEAD"], check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True).stdout.strip().lower()
        need(head == expected, f"repo checkout HEAD {head} differs from expected head {expected}")
        package = verify_source_closures(root, repo, expected)
        source = root / "Source/Repository"
        schemas = validate_manifest_and_schemas(source)

        c4 = verify_c4(root, expected, source)
        c51,c52,c53,c54,c55,c5inherited,c54_replay,c55_replay = verify_c5(root, expected)
        c6b = verify_a4b(root, expected)
        c6c5 = verify_c5_alternative(root, expected)
        rejection_map = verify_rejection_category_map(c51, c52, c55, source)

        report = {
            "schema": "sharnou.a4-c6.independent-aggregate-verification.v1",
            "candidate_sha": expected,
            "disposition": "PASS_A4C6_INDEPENDENT_AGGREGATE",
            "package_closure": package,
            "c1_c5_manifest_schema_validation": schemas,
            "c4_cumulative": c4,
            "c5_cumulative": {
                "c5_1_rejections": int(c51.get("negative_assertions", -1)),
                "c5_2_positive": int(c52.get("positive_count", -1)),
                "c5_2_negative_categories": int(c52.get("negative_category_count", -1)),
                "c5_3_callsites": int(c53.get("independently_verified_callsite_count", -1)),
                "c5_4_direct_exports": len(c54.get("direct_export_calls", [])),
                "c5_4_independent_replay": c54_replay,
                "c5_5_mutations": int(c55.get("mutation_count", -1)),
                "c5_5_independent_replay": c55_replay,
                "c5_5_inherited_regressions": int(c5inherited.get("suite_count", -1)),
            },
            "a4b_alternative": c6b,
            "c5_alternative": c6c5,
            "rejection_category_count": len(rejection_map),
            "rejection_category_evidence": rejection_map,
            "unqualified_capabilities_implied": [],
        }
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print("A4-C.6 independent aggregate verifier: PASS")
        print(f"Exact candidate: {expected}")
        print(f"C4: {c4['r1_3_positive_images']} R1.3 images; R2.1={c4['r2_1_runtime_functions']} functions; R2.2={c4['r2_2_mutations']} mutations; inherited={c4['inherited_regressions']}")
        print(f"A4-B alternative: 17 arities + 4 nested calls + {c6b['unique_scalar_input_count']} unique inputs")
        print(f"C5 alternative: 7 exports + 1 negative call; {c6c5['pointer_observations']} pointers above 4 GiB")
        print(f"Rejection categories: {len(rejection_map)}/{len(REQUIRED_REJECTION_CATEGORIES)}")
        print(f"Report: {args.report}")
        return 0
    except (QualificationError, OSError, subprocess.CalledProcessError, KeyError, TypeError, ValueError, zipfile.BadZipFile) as exc:
        print(f"A4-C.6 independent aggregate verifier: FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
