"""Strict JSON parsing, schema-subset validation, and SHARNOU-JCS-1.

Python 3.12+ standard-library only. This module validates the pinned R2.6.1
schema subset; it is not a general JSON Schema Draft 2020-12 implementation.
"""
from __future__ import annotations

import hashlib
import json
import re
from typing import Any

MIN_PYTHON = (3, 12)
MAX_SAFE_INTEGER = (1 << 53) - 1
RECORD_DIGEST_DOMAIN = b"SHARNOU:E3.6.2:RECORD:V1\x00"
DRAFT_2020_12 = "https://json-schema.org/draft/2020-12/schema"

SUPPORTED_SCHEMA_KEYWORDS = frozenset({
    "$schema", "$id", "title", "description", "type", "properties",
    "required", "additionalProperties", "$defs", "$ref", "enum", "const",
    "pattern", "minLength", "maxLength", "minimum", "maximum", "minItems",
    "maxItems", "items", "uniqueItems",
})
ANNOTATION_KEYWORDS = frozenset({"$schema", "$id", "title", "description"})
ALLOWED_TYPES = frozenset({"object", "array", "string", "integer", "boolean"})


class ContractValidationError(Exception):
    """Deterministic machine-readable validation failure."""

    def __init__(self, code: str, message: str, path: str = "$") -> None:
        super().__init__(f"{code} at {path}: {message}")
        self.code = code
        self.message = message
        self.path = path


def _fail(code: str, message: str, path: str = "$") -> None:
    raise ContractValidationError(code, message, path)


def _utf16_sort_key(value: str) -> bytes:
    try:
        return value.encode("utf-16-be", "strict")
    except UnicodeEncodeError:
        _fail("CANONICAL.INVALID_UTF8", "unpaired surrogate in property name")


def _reject_surrogates(value: Any, path: str = "$") -> None:
    if isinstance(value, str):
        for char in value:
            if 0xD800 <= ord(char) <= 0xDFFF:
                _fail("CANONICAL.INVALID_UTF8", "unpaired surrogate code point", path)
        if "\x00" in value:
            _fail("CANONICAL.INVALID_UTF8", "NUL code point is prohibited", path)
    elif isinstance(value, list):
        for index, item in enumerate(value):
            _reject_surrogates(item, f"{path}[{index}]")
    elif isinstance(value, dict):
        for key, item in value.items():
            _reject_surrogates(key, path)
            _reject_surrogates(item, f"{path}.{key}")


def parse_strict_json(raw: bytes) -> Any:
    """Parse exact UTF-8 JSON, rejecting BOM/NUL/duplicates/non-I-JSON numbers."""
    if not isinstance(raw, bytes):
        _fail("CANONICAL.INVALID_UTF8", "input must be raw bytes")
    if raw.startswith(b"\xef\xbb\xbf"):
        _fail("CANONICAL.INVALID_UTF8", "UTF-8 BOM is prohibited")
    if b"\x00" in raw:
        _fail("CANONICAL.INVALID_UTF8", "raw NUL byte is prohibited")
    try:
        text = raw.decode("utf-8", "strict")
    except UnicodeDecodeError as exc:
        _fail("CANONICAL.INVALID_UTF8", f"malformed UTF-8 at byte {exc.start}")

    def parse_integer(token: str) -> int:
        if token == "-0":
            _fail("CANONICAL.NON_CANONICAL_INTEGER", "negative zero is prohibited")
        value = int(token, 10)
        if abs(value) > MAX_SAFE_INTEGER:
            _fail("CANONICAL.NON_CANONICAL_INTEGER", "integer exceeds the safe-integer range")
        return value

    def reject_fraction(token: str) -> None:
        _fail("CANONICAL.NON_CANONICAL_INTEGER", f"fraction/exponent numeric form is prohibited: {token}")

    def reject_constant(token: str) -> None:
        _fail("CANONICAL.NON_CANONICAL_INTEGER", f"non-finite numeric constant is prohibited: {token}")

    def unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        result: dict[str, Any] = {}
        for key, value in pairs:
            if key in result:
                _fail("CANONICAL.DUPLICATE_PROPERTY", f"duplicate property {key!r}")
            result[key] = value
        return result

    try:
        parsed = json.loads(
            text,
            strict=True,
            object_pairs_hook=unique_object,
            parse_int=parse_integer,
            parse_float=reject_fraction,
            parse_constant=reject_constant,
        )
    except ContractValidationError:
        raise
    except (json.JSONDecodeError, UnicodeError, ValueError, RecursionError) as exc:
        _fail("CANONICAL.INVALID_JSON", str(exc))
    _reject_surrogates(parsed)
    return parsed


def _quote_jcs(value: str) -> str:
    _reject_surrogates(value)
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def canonicalize_jcs(value: Any, depth: int = 0) -> bytes:
    """Serialize the R2.5 SHARNOU-JCS-1 data domain to canonical UTF-8 bytes."""
    if depth > 128:
        _fail("CANONICAL.INVALID_JSON", "maximum canonicalization depth exceeded")
    if value is None:
        return b"null"
    if value is True:
        return b"true"
    if value is False:
        return b"false"
    if isinstance(value, int):
        if abs(value) > MAX_SAFE_INTEGER:
            _fail("CANONICAL.NON_CANONICAL_INTEGER", "integer exceeds the safe-integer range")
        return str(value).encode("ascii")
    if isinstance(value, float):
        _fail("CANONICAL.NON_CANONICAL_INTEGER", "floating-point values are prohibited")
    if isinstance(value, str):
        return _quote_jcs(value).encode("utf-8", "strict")
    if isinstance(value, list):
        return b"[" + b",".join(canonicalize_jcs(item, depth + 1) for item in value) + b"]"
    if isinstance(value, dict):
        for key in value:
            if not isinstance(key, str):
                _fail("CANONICAL.INVALID_JSON", "object property names must be strings")
            _reject_surrogates(key)
        keys = sorted(value, key=_utf16_sort_key)
        members = []
        for key in keys:
            members.append(_quote_jcs(key).encode("utf-8") + b":" + canonicalize_jcs(value[key], depth + 1))
        return b"{" + b",".join(members) + b"}"
    _fail("CANONICAL.INVALID_JSON", f"unsupported value type: {type(value).__name__}")


def compute_record_digest(record_payload: dict[str, Any]) -> str:
    """Return the R2.5 domain-separated digest of the semantic record payload."""
    if not isinstance(record_payload, dict):
        _fail("CANONICAL.INVALID_JSON", "record payload must be an object", "$.record")
    digest = hashlib.sha256(RECORD_DIGEST_DOMAIN + canonicalize_jcs(record_payload)).hexdigest()
    return digest


def _schema_error(message: str, path: str = "$") -> None:
    _fail("SCHEMA.INVALID_DEFINITION", message, path)


def validate_schema_definition(schema: dict[str, Any]) -> None:
    """Fail closed unless the schema uses only the pinned, implemented subset."""
    if not isinstance(schema, dict):
        _schema_error("schema root must be an object")
    if schema.get("$schema") != DRAFT_2020_12:
        _schema_error("unexpected or missing JSON Schema dialect")
    if not isinstance(schema.get("$id"), str) or not schema["$id"]:
        _schema_error("schema $id must be a non-empty string")

    definitions = schema.get("$defs")
    if not isinstance(definitions, dict):
        _schema_error("$defs must be an object")

    def walk(node: Any, path: str) -> None:
        if not isinstance(node, dict):
            _schema_error("schema node must be an object", path)
        unsupported = sorted(set(node) - SUPPORTED_SCHEMA_KEYWORDS)
        if unsupported:
            _fail("SCHEMA.UNSUPPORTED_KEYWORD", f"unsupported schema keyword(s): {', '.join(unsupported)}", path)

        for annotation in ANNOTATION_KEYWORDS.intersection(node):
            if not isinstance(node[annotation], str):
                _schema_error(f"{annotation} must be a string", path)

        if "$defs" in node and path != "$":
            _schema_error("$defs is permitted only at the schema root", path)

        if "$ref" in node:
            if set(node) != {"$ref"}:
                _schema_error("$ref cannot be combined with sibling keywords in this subset", path)
            ref = node["$ref"]
            if not isinstance(ref, str) or not ref.startswith("#/$defs/"):
                _schema_error("only local #/$defs references are supported", path)
            name = ref[len("#/$defs/"):]
            if not name or "/" in name or name not in definitions:
                _schema_error(f"unresolved or unsupported local reference {ref!r}", path)

        if "type" in node and (not isinstance(node["type"], str) or node["type"] not in ALLOWED_TYPES):
            _schema_error(f"unsupported type {node['type']!r}", path)

        if "properties" in node:
            if node.get("type") != "object":
                _schema_error("properties is supported only on object schemas", path)
            props = node["properties"]
            if not isinstance(props, dict):
                _schema_error("properties must be an object", path)
            for name, child in props.items():
                if not isinstance(name, str):
                    _schema_error("property names must be strings", path)
                walk(child, f"{path}.properties.{name}")

        if node.get("type") == "object":
            if node.get("additionalProperties") is not False:
                _schema_error("every object must set additionalProperties=false", path)
            if not isinstance(node.get("properties"), dict):
                _schema_error("object requires a properties map", path)
            required = node.get("required")
            if not isinstance(required, list) or any(not isinstance(x, str) for x in required):
                _schema_error("object requires a string-array required list", path)
            if len(required) != len(set(required)):
                _schema_error("required list contains duplicates", path)
            missing = sorted(set(required) - set(node["properties"]))
            if missing:
                _schema_error(f"required properties are undeclared: {', '.join(missing)}", path)

        if node.get("type") == "array" and "items" not in node:
            _schema_error("array requires an items schema", path)
        if "items" in node and node.get("type") != "array":
            _schema_error("items is supported only on array schemas", path)
        if any(k in node for k in ("minLength", "maxLength", "pattern")) and node.get("type") != "string":
            _schema_error("string constraints require type=string", path)
        if any(k in node for k in ("minimum", "maximum")) and node.get("type") != "integer":
            _schema_error("numeric constraints require type=integer", path)
        if any(k in node for k in ("minItems", "maxItems", "uniqueItems")) and node.get("type") != "array":
            _schema_error("array constraints require type=array", path)
        if "items" in node:
            walk(node["items"], path + ".items")

        if "enum" in node and (not isinstance(node["enum"], list) or not node["enum"]):
            _schema_error("enum must be a non-empty array", path)
        if "pattern" in node:
            pattern = node["pattern"]
            if not isinstance(pattern, str) or not pattern.startswith("^") or not pattern.endswith("$"):
                _schema_error("only anchored patterns are supported", path)
            if re.search(r"\(\?(?!:)", pattern) or re.search(r"\\[1-9]", pattern):
                _schema_error("pattern uses a non-portable regex feature", path)
            try:
                re.compile(pattern, re.ASCII)
            except re.error as exc:
                _schema_error(f"invalid pattern: {exc}", path)

        for key in ("minLength", "maxLength", "minimum", "maximum", "minItems", "maxItems"):
            if key in node:
                value = node[key]
                if type(value) is not int or abs(value) > MAX_SAFE_INTEGER:
                    _schema_error(f"{key} must be a safe integer", path)
                if key in ("minLength", "maxLength", "minItems", "maxItems") and value < 0:
                    _schema_error(f"{key} must be non-negative", path)
        if "uniqueItems" in node and type(node["uniqueItems"]) is not bool:
            _schema_error("uniqueItems must be Boolean", path)

        if "minLength" in node and "maxLength" in node and node["minLength"] > node["maxLength"]:
            _schema_error("minLength exceeds maxLength", path)
        if "minItems" in node and "maxItems" in node and node["minItems"] > node["maxItems"]:
            _schema_error("minItems exceeds maxItems", path)
        if "minimum" in node and "maximum" in node and node["minimum"] > node["maximum"]:
            _schema_error("minimum exceeds maximum", path)

    walk(schema, "$")
    for name in sorted(definitions):
        if not isinstance(name, str):
            _schema_error("$defs names must be strings")
        walk(definitions[name], f"$.$defs.{name}")


def validate_instance(instance: Any, schema: dict[str, Any], max_depth: int = 128) -> None:
    """Validate one parsed value against the supported schema subset."""
    validate_schema_definition(schema)
    definitions = schema["$defs"]

    def instance_fail(code: str, message: str, path: str) -> None:
        """Normalize known contract-field failures to stable domain reason codes."""
        leaf = path.rsplit(".", 1)[-1].split("[", 1)[0]
        if code == "SCHEMA.PATTERN":
            if leaf == "bytes_hex":
                code = "BYTES.HEX_NON_CANONICAL"
            elif leaf == "sha256" or leaf.endswith("_sha256"):
                code = "CANONICAL.INVALID_HASH"
            elif leaf == "signed_displacement" or (
                leaf == "value" and ".instruction_address." in path
            ) or (
                leaf == "base" and ".address_calculations[" in path
            ):
                code = "CANONICAL.NON_CANONICAL_INTEGER"
        elif code == "SCHEMA.TYPE" and path.endswith(".instruction_address.value"):
            code = "CANONICAL.NON_CANONICAL_INTEGER"
        elif code == "SCHEMA.BOUNDS" and path.endswith(".instruction_address.value"):
            code = "CANONICAL.NON_CANONICAL_INTEGER"
        elif code == "SCHEMA.BOUNDS" and (
            path.endswith(".instruction_length")
            or ".candidate_extent.length" in path
        ):
            code = "RESULT.INSTRUCTION_LENGTH_MISMATCH"
        elif code == "SCHEMA.UNIQUE_ITEMS" and ".feature_requirement_expression.children" in path:
            code = "FEATURE.INVALID_EXPRESSION"
        _fail(code, message, path)

    def visit(value: Any, node: dict[str, Any], path: str, depth: int) -> None:
        if depth > max_depth:
            _fail("SCHEMA.DEPTH_LIMIT", "maximum instance/schema depth exceeded", path)

        if "$ref" in node:
            name = node["$ref"][len("#/$defs/"):]
            visit(value, definitions[name], path, depth + 1)
            return

        expected = node.get("type")
        if expected == "object" and not isinstance(value, dict):
            instance_fail("SCHEMA.TYPE", "expected object", path)
        if expected == "array" and not isinstance(value, list):
            instance_fail("SCHEMA.TYPE", "expected array", path)
        if expected == "string" and not isinstance(value, str):
            instance_fail("SCHEMA.TYPE", "expected string", path)
        if expected == "integer" and type(value) is not int:
            instance_fail("SCHEMA.TYPE", "expected integer (Boolean is not an integer)", path)
        if expected == "boolean" and type(value) is not bool:
            instance_fail("SCHEMA.TYPE", "expected Boolean", path)

        if "const" in node and canonicalize_jcs(value) != canonicalize_jcs(node["const"]):
            _fail("SCHEMA.CONST", f"value must equal {node['const']!r}", path)
        if "enum" in node:
            encoded = canonicalize_jcs(value)
            if all(encoded != canonicalize_jcs(candidate) for candidate in node["enum"]):
                _fail("SCHEMA.ENUM", f"value is not in the allowed enum {node['enum']!r}", path)

        if isinstance(value, str):
            if "minLength" in node and len(value) < node["minLength"]:
                instance_fail("SCHEMA.BOUNDS", "string is shorter than minLength", path)
            if "maxLength" in node and len(value) > node["maxLength"]:
                instance_fail("SCHEMA.BOUNDS", "string is longer than maxLength", path)
            if "pattern" in node and re.fullmatch(node["pattern"], value, re.ASCII) is None:
                instance_fail("SCHEMA.PATTERN", f"string does not match {node['pattern']!r}", path)

        if type(value) is int:
            if abs(value) > MAX_SAFE_INTEGER:
                _fail("CANONICAL.NON_CANONICAL_INTEGER", "integer exceeds safe-integer range", path)
            if "minimum" in node and value < node["minimum"]:
                instance_fail("SCHEMA.BOUNDS", "integer is below minimum", path)
            if "maximum" in node and value > node["maximum"]:
                instance_fail("SCHEMA.BOUNDS", "integer is above maximum", path)

        if isinstance(value, dict):
            properties = node.get("properties", {})
            required = node.get("required", [])
            for name in required:
                if name not in value:
                    _fail("SCHEMA.REQUIRED", f"missing required property {name!r}", path)
            if node.get("additionalProperties") is False:
                for name in sorted(value, key=_utf16_sort_key):
                    if name not in properties:
                        _fail("CANONICAL.UNKNOWN_CORE_FIELD", f"unknown property {name!r}", path)
            for name in sorted(value, key=_utf16_sort_key):
                if name in properties:
                    visit(value[name], properties[name], f"{path}.{name}", depth + 1)

        if isinstance(value, list):
            if "minItems" in node and len(value) < node["minItems"]:
                _fail("SCHEMA.BOUNDS", "array has fewer than minItems", path)
            if "maxItems" in node and len(value) > node["maxItems"]:
                _fail("SCHEMA.BOUNDS", "array has more than maxItems", path)
            if node.get("uniqueItems") is True:
                seen: set[bytes] = set()
                for index, item in enumerate(value):
                    encoded = canonicalize_jcs(item)
                    if encoded in seen:
                        instance_fail("SCHEMA.UNIQUE_ITEMS", "array items must be unique", f"{path}[{index}]")
                    seen.add(encoded)
            if "items" in node:
                for index, item in enumerate(value):
                    visit(item, node["items"], f"{path}[{index}]", depth + 1)

    visit(instance, schema, "$", 0)


def load_schema(raw: bytes) -> dict[str, Any]:
    parsed = parse_strict_json(raw)
    if not isinstance(parsed, dict):
        _fail("SCHEMA.INVALID_DEFINITION", "schema root must be an object")
    validate_schema_definition(parsed)
    return parsed
