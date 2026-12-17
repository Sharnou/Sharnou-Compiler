#!/usr/bin/env python3
"""Independent, standard-library-only verifier for TRI-0.2B Win64 layouts."""
from __future__ import annotations
import argparse, json, pathlib, re, sys
from typing import Any

MAX = 2_147_483_647
EXPECTED_ROOTS = {
    "D3D11_BUFFER_DESC", "D3D11_SUBRESOURCE_DATA", "D3D11_TEXTURE2D_DESC",
    "D3D11_RENDER_TARGET_VIEW_DESC", "D3D11_INPUT_ELEMENT_DESC",
    "D3D11_VIEWPORT", "D3D11_MAPPED_SUBRESOURCE",
}
EXPECTED_NESTED = {
    "DXGI_SAMPLE_DESC", "D3D11_BUFFER_RTV", "D3D11_TEX1D_RTV",
    "D3D11_TEX1D_ARRAY_RTV", "D3D11_TEX2D_RTV", "D3D11_TEX2D_ARRAY_RTV",
    "D3D11_TEX2DMS_RTV", "D3D11_TEX2DMS_ARRAY_RTV", "D3D11_TEX3D_RTV",
}
EXPECTED_HEADER_BLOBS = {
    "generation/WinSDK/RecompiledIdlHeaders/um/d3d11.h": "073a230d38e7ddd0ac00603ffb9950ba672c527a",
    "generation/WinSDK/RecompiledIdlHeaders/um/dxgi.h": "ca732a2232a195ee837eec168320fcb32f031525",
    "generation/WinSDK/RecompiledIdlHeaders/shared/dxgicommon.h": "2b4da4e5165703d36aac2401cc6ece3cc0354cb6",
}
def fail(message: str) -> None:
    raise ValueError(message)
def pairs_no_duplicates(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            fail(f"duplicate JSON property: {key}")
        result[key] = value
    return result
def load_json(path: pathlib.Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=pairs_no_duplicates,
                          parse_constant=lambda x: fail(f"invalid JSON constant: {x}"))
    except (UnicodeError, json.JSONDecodeError) as exc:
        fail(f"invalid JSON in {path}: {exc}")
def keys_exact(obj: Any, expected: set[str], context: str) -> None:
    if not isinstance(obj, dict) or set(obj) != expected:
        fail(f"{context}: expected exact keys {sorted(expected)}")
def integer(value: Any, context: str, minimum: int = 0) -> int:
    if isinstance(value, bool) or not isinstance(value, int) or value < minimum or value > MAX:
        fail(f"{context}: integer outside supported range")
    return value
def power2(value: int) -> bool:
    return value > 0 and (value & (value - 1)) == 0
def align_up(value: int, alignment: int, context: str) -> int:
    if value < 0 or not power2(alignment) or alignment > 8:
        fail(f"{context}: invalid alignment")
    rem = value % alignment
    result = value if rem == 0 else value + alignment - rem
    if result > MAX:
        fail(f"{context}: arithmetic overflow")
    return result
def audit_schema(schema: Any) -> None:
    if not isinstance(schema, dict) or schema.get("$schema") != "https://json-schema.org/draft/2020-12/schema":
        fail("schema: missing JSON Schema 2020-12 declaration")
    if schema.get("$id") != "https://sharnou.dev/schemas/native/win64-d3d11-struct-layouts.v1.schema.json":
        fail("schema: incorrect canonical $id")
    def walk(node: Any, path: str) -> None:
        if isinstance(node, dict):
            if node.get("type") == "object" and node.get("additionalProperties") is not False:
                fail(f"schema is not closed at {path}")
            for key, value in node.items():
                walk(value, f"{path}/{key}")
        elif isinstance(node, list):
            for index, value in enumerate(node):
                walk(value, f"{path}/{index}")
    walk(schema, "$")
    if schema.get("additionalProperties") is not False:
        fail("schema root must reject unknown properties")
    defs = schema.get("$defs")
    if not isinstance(defs, dict) or not {"layout", "scalarType", "unionArm", "field"} <= set(defs):
        fail("schema is missing closed layout definitions")
    props = schema.get("properties", {})
    target = props.get("target", {}).get("properties", {})
    if target.get("pointerSizeBytes", {}).get("const") != 8:
        fail("schema does not pin Win64 pointer width")
    if props.get("layouts", {}).get("maxItems") != 16:
        fail("schema does not close the 16-record universe")
def verify(manifest_path: pathlib.Path, schema_path: pathlib.Path) -> dict:
    doc = load_json(manifest_path)
    schema = load_json(schema_path)
    audit_schema(schema)
    keys_exact(doc, {"schema","contractVersion","target","sourceBaseline","scalarTypes","rootTypes","nestedTypes",
                     "layouts","paddingPolicy","qualificationBoundary","exclusions"}, "manifest")
    if doc["schema"] != "sharnou.native.win64-d3d11-struct-layouts.v1" or doc["contractVersion"] != 1:
        fail("manifest identity/version mismatch")
    keys_exact(doc["target"], {"architecture","format","pointerSizeBytes","endianness"}, "target")
    if doc["target"] != {"architecture":"AMD64","format":"PE32+","pointerSizeBytes":8,"endianness":"little"}:
        fail("target is not AMD64 Win64 PE32+ little-endian")
    src = doc["sourceBaseline"]
    keys_exact(src, {"repository","commit","headers"}, "sourceBaseline")
    if src["repository"] != "microsoft/win32metadata" or src["commit"] != "91b85c95305645db8495f88c016dde0a1f324aab":
        fail("SDK source baseline changed")
    headers = {}
    for entry in src["headers"]:
        keys_exact(entry, {"path","blob"}, "source header")
        if entry["path"] in headers:
            fail("duplicate SDK header path")
        headers[entry["path"]] = entry["blob"]
    if headers != EXPECTED_HEADER_BLOBS:
        fail("SDK source header blob/path set mismatch")
    if doc["rootTypes"] != sorted(doc["rootTypes"]) and set(doc["rootTypes"]) != EXPECTED_ROOTS:
        fail("root type order/set mismatch")
    if set(doc["rootTypes"]) != EXPECTED_ROOTS or len(doc["rootTypes"]) != 7:
        fail("root type universe mismatch")
    if set(doc["nestedTypes"]) != EXPECTED_NESTED or len(doc["nestedTypes"]) != 9:
        fail("nested type universe mismatch")
    keys_exact(doc["paddingPolicy"], {"mode","implicitPaddingAllowed","emptyPaddingMeansNoInteriorOrTailPadding"}, "paddingPolicy")
    if doc["paddingPolicy"] != {"mode":"explicit_only","implicitPaddingAllowed":False,"emptyPaddingMeansNoInteriorOrTailPadding":True}:
        fail("padding policy must prohibit implicit padding")
    boundary = doc["qualificationBoundary"]
    keys_exact(boundary, {"layoutMetadata","compilerLayoutResolution","nativeStructAllocationAndFieldAccess",
                          "externalStructPassing","comDispatch","nativeD3D11Invocation","gpuReadbackAndGeometryDraw"}, "qualificationBoundary")
    if boundary != {"layoutMetadata":"B1_B2_B3_CANDIDATE_ONLY","compilerLayoutResolution":"DEFERRED_TO_B4",
                    "nativeStructAllocationAndFieldAccess":"DEFERRED_TO_B5_B6","externalStructPassing":"POINTER_ONLY",
                    "comDispatch":"NOT_AUTHORIZED","nativeD3D11Invocation":"NOT_AUTHORIZED",
                    "gpuReadbackAndGeometryDraw":"NOT_AUTHORIZED"}:
        fail("qualification boundary overclaims deferred capabilities")
    type_map = {}
    for t in doc["scalarTypes"]:
        keys_exact(t, {"name","kind","representation","widthBytes","alignmentBytes","signed","aliasOf"}, "scalar type")
        name = t["name"]
        if name in type_map:
            fail(f"duplicate scalar type {name}")
        w = integer(t["widthBytes"], f"{name}.widthBytes", 1)
        a = integer(t["alignmentBytes"], f"{name}.alignmentBytes", 1)
        if not power2(a) or a > 8 or w % a:
            fail(f"{name}: invalid width/alignment")
        if t["kind"] not in {"scalar","enum","pointer","alias"}:
            fail(f"{name}: unknown scalar kind")
        type_map[name] = t
    expected_type_names = {"UINT","INT","FLOAT","D3D11_USAGE","DXGI_FORMAT","D3D11_RTV_DIMENSION",
                           "D3D11_INPUT_CLASSIFICATION","NativePointer","LPCSTR"}
    if set(type_map) != expected_type_names:
        fail("scalar identity universe mismatch")
    for t in type_map.values():
        if t["kind"] == "alias":
            target = type_map.get(t["aliasOf"])
            if target is None or (t["widthBytes"],t["alignmentBytes"]) != (target["widthBytes"],target["alignmentBytes"]):
                fail(f"invalid scalar alias {t['name']}")
    for name in ("D3D11_USAGE","DXGI_FORMAT","D3D11_RTV_DIMENSION","D3D11_INPUT_CLASSIFICATION"):
        t=type_map[name]
        if (t["kind"],t["representation"],t["widthBytes"],t["alignmentBytes"],t["signed"]) != ("enum","i32",4,4,True):
            fail(f"{name} must be a signed 32-bit enum")
    if (type_map["NativePointer"]["kind"],type_map["NativePointer"]["widthBytes"],type_map["NativePointer"]["alignmentBytes"]) != ("pointer",8,8):
        fail("NativePointer must be an eight-byte Win64 pointer")
    if type_map["LPCSTR"]["aliasOf"] != "NativePointer" or type_map["LPCSTR"]["widthBytes"] != 8:
        fail("LPCSTR must alias the eight-byte NativePointer identity")
    layout_map={}
    for rec in doc["layouts"]:
        keys_exact(rec, {"name","kind","sizeBytes","alignmentBytes","fields","padding","abi"}, "layout")
        if rec["name"] in layout_map:
            fail(f"duplicate layout identity {rec['name']}")
        layout_map[rec["name"]]=rec
    expected_names=EXPECTED_ROOTS|EXPECTED_NESTED
    if set(layout_map) != expected_names or len(layout_map) != 16:
        fail("closed layout universe is not exactly 16 records")
    computed={}
    field_count=0
    union_count=0
    union_arm_count=0
    pointer_field_count=0
    # Layout order is dependency order; forward and recursive references are rejected.
    for name, rec in layout_map.items():
        if rec["kind"] != "struct":
            fail(f"{name}: only closed struct records are admitted")
        size=integer(rec["sizeBytes"],f"{name}.sizeBytes",1)
        record_align=integer(rec["alignmentBytes"],f"{name}.alignmentBytes",1)
        if not power2(record_align) or record_align>8:
            fail(f"{name}: invalid record alignment")
        keys_exact(rec["abi"],{"externalCallPassing","byValueAllowed"},f"{name}.abi")
        if rec["abi"] != {"externalCallPassing":"pointer_only","byValueAllowed":False}:
            fail(f"{name}: by-value ABI passing is forbidden")
        cursor=0
        max_align=1
        seen_fields=set()
        expected_padding=[]
        for field in rec["fields"]:
            if not isinstance(field,dict):
                fail(f"{name}: malformed field")
            field_name=field.get("name")
            if not isinstance(field_name,str) or field_name in seen_fields:
                fail(f"{name}: duplicate/invalid field identity")
            seen_fields.add(field_name)
            kind=field.get("kind")
            if kind=="union":
                keys_exact(field,{"name","kind","offsetBytes","sizeBytes","alignmentBytes","arms"},f"{name}.{field_name}")
                arms=field["arms"]
                if not isinstance(arms,list) or not arms:
                    fail(f"{name}.{field_name}: empty union")
                names=set(); max_size=0; max_arm_align=1
                for arm in arms:
                    keys_exact(arm,{"name","type","sizeBytes","alignmentBytes"},f"{name}.{field_name} arm")
                    if arm["name"] in names:
                        fail(f"{name}.{field_name}: duplicate union arm")
                    names.add(arm["name"])
                    target=arm["type"]
                    if target in type_map:
                        arm_size=type_map[target]["widthBytes"]; arm_align=type_map[target]["alignmentBytes"]
                    elif target in computed:
                        arm_size=computed[target]["sizeBytes"]; arm_align=computed[target]["alignmentBytes"]
                    else:
                        fail(f"{name}.{field_name}: unknown or forward union arm type {target}")
                    if (integer(arm["sizeBytes"],"union arm size",1),integer(arm["alignmentBytes"],"union arm alignment",1)) != (arm_size,arm_align):
                        fail(f"{name}.{field_name}: union arm descriptor width/alignment mismatch")
                    max_size=max(max_size,arm_size); max_arm_align=max(max_arm_align,arm_align)
                    union_arm_count+=1
                width=max_size; align=max_arm_align; union_count+=1
                if (integer(field["sizeBytes"],"union storage size",1),integer(field["alignmentBytes"],"union alignment",1)) != (width,align):
                    fail(f"{name}.{field_name}: union storage must use max(arm sizes), not sum")
            elif kind in {"scalar","nested"}:
                keys_exact(field,{"name","kind","type","offsetBytes","sizeBytes","alignmentBytes"},f"{name}.{field_name}")
                target=field["type"]
                if kind=="scalar":
                    t=type_map.get(target)
                    if t is None: fail(f"{name}.{field_name}: unknown scalar type {target}")
                    width=t["widthBytes"]; align=t["alignmentBytes"]
                    if t["kind"]=="pointer": pointer_field_count+=1
                else:
                    t=computed.get(target)
                    if t is None: fail(f"{name}.{field_name}: unknown or forward nested layout {target}")
                    width=t["sizeBytes"]; align=t["alignmentBytes"]
                if (integer(field["sizeBytes"],"field size",1),integer(field["alignmentBytes"],"field alignment",1)) != (width,align):
                    fail(f"{name}.{field_name}: declared width/alignment differs from referenced type")
            else:
                fail(f"{name}.{field_name}: invalid field kind {kind}")
            offset=integer(field["offsetBytes"],f"{name}.{field_name}.offsetBytes")
            expected=align_up(cursor,align,f"{name}.{field_name}")
            if offset != expected:
                fail(f"{name}.{field_name}: expected offset {expected}, got {offset}")
            if expected>cursor:
                expected_padding.append({"offsetBytes":cursor,"sizeBytes":expected-cursor,"kind":"interior"})
            cursor=expected+width
            if cursor>MAX: fail(f"{name}: field extent overflow")
            max_align=max(max_align,align)
            field_count+=1
        if record_align != max_align:
            fail(f"{name}: record alignment must equal maximum field alignment")
        final_size=align_up(cursor,record_align,f"{name}.tail")
        if final_size>cursor:
            expected_padding.append({"offsetBytes":cursor,"sizeBytes":final_size-cursor,"kind":"tail"})
        if rec["padding"] != expected_padding:
            fail(f"{name}: explicit padding entries do not exactly describe computed padding")
        if final_size != size:
            fail(f"{name}: totalSize mismatch; independently computed {final_size}, declared {size}")
        computed[name]={"sizeBytes":final_size,"alignmentBytes":record_align}
    rtv=layout_map["D3D11_RENDER_TARGET_VIEW_DESC"]
    unions=[f for f in rtv["fields"] if f["kind"]=="union"]
    if len(unions)!=1 or unions[0]["name"]!="$anonymous0" or unions[0]["offsetBytes"]!=8 or unions[0]["sizeBytes"]!=12:
        fail("RTV must contain one 12-byte union at offset 8")
    expected_arms={"Buffer","Texture1D","Texture1DArray","Texture2D","Texture2DArray","Texture2DMS","Texture2DMSArray","Texture3D"}
    if {a["name"] for a in unions[0]["arms"]} != expected_arms or len(unions[0]["arms"])!=8:
        fail("RTV union arm set mismatch")
    expected_sizes={"D3D11_BUFFER_DESC":24,"D3D11_SUBRESOURCE_DATA":16,"D3D11_TEXTURE2D_DESC":44,
                    "D3D11_RENDER_TARGET_VIEW_DESC":20,"D3D11_INPUT_ELEMENT_DESC":32,
                    "D3D11_VIEWPORT":24,"D3D11_MAPPED_SUBRESOURCE":16,"DXGI_SAMPLE_DESC":8,
                    "D3D11_BUFFER_RTV":8,"D3D11_TEX1D_RTV":4,"D3D11_TEX1D_ARRAY_RTV":12,
                    "D3D11_TEX2D_RTV":4,"D3D11_TEX2D_ARRAY_RTV":12,"D3D11_TEX2DMS_RTV":4,
                    "D3D11_TEX2DMS_ARRAY_RTV":8,"D3D11_TEX3D_RTV":12}
    for name, expected in expected_sizes.items():
        if computed[name]["sizeBytes"] != expected:
            fail(f"{name}: fixed SDK size mismatch")
    return {"result":"PASS_TRI_0_2B_INDEPENDENT_LAYOUT_RECOMPUTATION","layout_count":len(computed),
            "root_count":len(EXPECTED_ROOTS),"nested_count":len(EXPECTED_NESTED),"scalar_type_count":len(type_map),
            "field_count":field_count,"union_count":union_count,"union_arm_count":union_arm_count,
            "pointer_field_count":pointer_field_count,"padding_bytes":sum(x["sizeBytes"] for r in layout_map.values() for x in r["padding"]),
            "algorithm":"independent_align_up_and_max_union_recomputation"}
def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--manifest",required=True,type=pathlib.Path)
    parser.add_argument("--schema",required=True,type=pathlib.Path)
    parser.add_argument("--verify",action="store_true")
    args=parser.parse_args()
    report=verify(args.manifest,args.schema)
    print(json.dumps(report,sort_keys=True))
if __name__=="__main__":
    try: main()
    except Exception as exc:
        print(f"TRI-0.2B VERIFY FAIL: {exc}",file=sys.stderr)
        sys.exit(1)
