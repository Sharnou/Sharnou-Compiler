#!/usr/bin/env python3
"""Independent, stdlib-only reconstruction of the A4-C.4.2 object/layout records.
This verifier does not import or execute any Sharnou PowerShell module.
"""
import argparse
import hashlib
import json
import pathlib
import re
import sys

def check(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def load_json(path):
    def unique(pairs):
        out = {}
        for key, value in pairs:
            check(key not in out, f"{path}: duplicate JSON property {key}")
            out[key] = value
        return out
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)

def align(value, boundary=16):
    return (value + boundary - 1) & ~(boundary - 1)

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--root", required=True)
    p.add_argument("--expected-source-sha", required=True)
    p.add_argument("--out", required=True)
    args = p.parse_args()
    head = args.expected_source_sha.lower()
    check(re.fullmatch(r"[0-9a-f]{40}", head) is not None, "invalid exact source SHA")
    root = pathlib.Path(args.root).resolve()
    read = lambda rel: (root / rel).read_bytes()
    j = lambda rel: load_json(root / rel)
    report = j("a4c4-native-buffer-object-model-evidence.json")
    layout = j("native-buffer-frame-layout.json")
    object_set = j("native-buffer-local-objects.json")
    manifest = j("SourceInputs/Win64NativeMemory.v1.json")
    schema = j("SourceInputs/NativeBufferLocalObject.v1.schema.json")

    check(report["source_commit"] == head, "C4.2 evidence source pin mismatch")
    check(report["schema"] == "sharnou.a4c4-native-buffer-object-model-evidence.v1", "C4.2 report schema mismatch")
    check(report["result"] == "PASS_COMPILER_OWNED_BUFFER_LOCAL_OBJECT_MODEL_ONLY", "unexpected C4.2 disposition")
    check((report["positive_assertions"], report["negative_rejections"], report["total_assertions"], report["failures"]) == (60, 46, 106, 0), "C4.2 assertion totals mismatch")
    check(report["object_count"] == 4, "expected four local objects")

    source_map = {
        "memory_manifest_sha256": "Win64NativeMemory.v1.json",
        "local_object_schema_sha256": "NativeBufferLocalObject.v1.schema.json",
        "identity_module_sha256": "SharnouNativeTypeIdentity.psm1",
        "layout_module_sha256": "SharnouNativeBufferLayout.psm1",
        "object_model_module_sha256": "SharnouNativeBufferObjectModel.psm1",
        "compiler_sha256": "SharnouCompiler.ps1",
        "test_sha256": "Test-A4C4NativeBufferObjectModel.ps1",
    }
    for field, filename in source_map.items():
        actual = digest(read("SourceInputs/" + filename))
        check(report["hashes"][field] == actual, f"source input hash mismatch: {filename}")

    check(manifest["schema"] == "sharnou.native.win64-memory.v1" and manifest["contractVersion"] == 1, "C1 manifest schema/version")
    check(manifest["target"] == {"architecture":"AMD64","format":"PE32+","pointerSize":8}, "C1 target mismatch")
    limits = manifest["limits"]
    check(limits["maximumBufferBytes"] == 4096 and limits["guardBytes"] == 16, "C1 capacity/guard policy mismatch")
    check(limits["allowedElementTypes"] == ["U8","I32"], "C1 element allowlist mismatch")
    check(limits["allowedAccessModes"] == ["read_only","write_only","read_write"], "C1 access allowlist mismatch")
    c1 = {
        ("U8","read_only"): ("NativeBufferU8ReadOnly16",16,16),
        ("U8","write_only"): ("NativeBufferU8WriteOnly16",16,16),
        ("I32","read_write"): ("NativeBufferI32ReadWrite4",16,4),
    }
    for (element, access), (name, cap, count) in c1.items():
        d = manifest["types"][name]
        check(d["kind"] == "native_buffer" and d["descriptorSize"] == 16 and d["alignment"] == 8, f"C1 descriptor layout {name}")
        check((d["elementType"],d["access"],d["capacityBytes"],d["elementCount"]) == (element,access,cap,count), f"C1 descriptor identity {name}")
        check(d["nullable"] is False and d["extent"] == "fixed" and d["guardBytes"] == 16, f"C1 descriptor safety {name}")
        check(d["provenance"] == "compiler_local" and d["owner"] == "caller_frame" and d["lifetime"] == "lexical_scope" and d["borrow"] == "synchronous_call", f"C1 descriptor ownership {name}")
    check({k for k in manifest["types"] if k.startswith("NativeBuffer")} == {x[0] for x in c1.values()}, "C1 NativeBuffer registry widened")

    required = schema["required"]
    check(len(required) == 49 and len(set(required)) == 49 and set(required) == set(schema["properties"]), "JSON schema 49-field closure")
    check(schema["additionalProperties"] is False and len(schema["oneOf"]) == 3, "JSON schema closed three-variant contract")

    check(layout["schema"] == "sharnou.native-buffer-frame-layout.v1" and layout["contract_version"] == 1, "C4.1 layout schema")
    check(layout["alignment"] == 16 and layout["guard_bytes"] == 16 and layout["maximum_buffer_bytes"] == 4096 and layout["maximum_frame_bytes"] == 1048576, "C4.1 planner limits")
    base, end, function_id = layout["frame_base_offset"], layout["frame_end_offset"], layout["function_id"]
    check(type(base) is int and base >= 0x100 and base % 16 == 0 and type(end) is int and base <= end <= 1048576, "C4.1 frame bounds")
    requests, recorded = layout["requested_buffers"], layout["allocations"]
    check(len(requests) == len(recorded) == 4, "C4.1 request/allocation cardinality")
    cursor = base
    descriptor_slots = set()
    allocs = []
    widths = {"U8":(1,1),"I32":(4,4)}
    for n,(r,a) in enumerate(zip(requests,recorded)):
        element, access = r["element_type"], r["access"]
        check(element in widths and (element,access) in c1, f"unregistered C4.1 type/access {element}/{access}")
        width, element_alignment = widths[element]
        cap = r["capacity_bytes"]
        check(type(cap) is int and 1 <= cap <= 4096 and cap % width == 0, f"invalid buffer capacity {r['name']}")
        check(r["owner_function_id"] == function_id and type(r["owner_scope_id"]) is int, f"owner binding {r['name']}")
        slot = r["descriptor_offset"]
        check(type(slot) is int and slot >= 0x80 and slot % 16 == 0 and slot not in descriptor_slots, f"descriptor slot {r['name']}")
        descriptor_slots.add(slot)
        expected = {
            "ordinal":n,"symbol_id":r["symbol_id"],"name":r["name"],"element_type":element,
            "element_width_bytes":width,"element_alignment":element_alignment,"access":access,
            "capacity_bytes":cap,"element_count":cap//width,"descriptor_offset":slot,
            "descriptor_pointer_offset":slot,"descriptor_capacity_offset":slot+8,
            "leading_guard_offset":cursor,"payload_offset":cursor+16,
            "trailing_guard_offset":cursor+16+cap,"storage_end_offset":cursor+32+cap,
            "next_allocation_offset":align(cursor+32+cap),"owner_scope_id":r["owner_scope_id"],
            "owner_function_id":function_id
        }
        check(r["element_width_bytes"] == width and r["element_alignment"] == element_alignment and r["element_count"] == cap//width, f"request geometry {r['name']}")
        for key,value in expected.items():
            check(a.get(key) == value, f"independent layout mismatch {r['name']}.{key}")
        allocs.append(expected)
        cursor = expected["next_allocation_offset"]
    check(end == cursor and layout["buffer_storage_bytes"] == end-base, "C4.1 frame end/storage totals")
    layout_hash, objects_hash = digest(read("native-buffer-frame-layout.json")), digest(read("native-buffer-local-objects.json"))
    check(report["hashes"]["layout_record_sha256"] == layout_hash, "layout record digest mismatch")
    check(report["hashes"]["object_record_set_sha256"] == objects_hash, "object set digest mismatch")

    check(object_set["schema"] == "sharnou.compiler.native-buffer-local-object-set.v1" and object_set["source_commit"] == head, "object set identity")
    check(object_set["planner_schema"] == layout["schema"] and object_set["planner_function_id"] == function_id, "object set planner identity")
    check(object_set["planner_frame_base_offset"] == base and object_set["planner_frame_end_offset"] == end and object_set["layout_sha256"] == layout_hash, "object set planner extents/digest")
    objects = object_set["objects"]
    check(len(objects) == 4, "local object count")
    variants = {("U8","read_only"):"NativeBufferU8ReadOnly16",("U8","write_only"):"NativeBufferU8WriteOnly16",("I32","read_write"):"NativeBufferI32ReadWrite4"}
    for i,(r,a,o) in enumerate(zip(requests,allocs,objects)):
        variant = variants[(r["element_type"],r["access"])]
        d = manifest["types"][variant]
        e = {
            "schema":"sharnou.compiler.native-buffer-local-object.v1","contract_version":1,
            "object_id":f"{function_id}:native-buffer-local:{r['symbol_id']}",
            "source_symbol_id":r["symbol_id"],"source_name":r["name"],
            "canonical_type":f"NativeBuffer<{r['element_type']}>","type_kind":"NativeBuffer",
            "abi_class":"Aggregate","width_bits":128,"descriptor_size_bytes":16,"descriptor_alignment":8,
            "data_pointer_field_width_bytes":8,"byte_capacity_field_width_bytes":8,
            "pass_by_value":False,"local_only":True,"is_os_handle":False,"storage_kind":"StackLocal",
            "memory_descriptor_variant_name":variant,"memory_descriptor_template_capacity_bytes":d["capacityBytes"],
            "memory_descriptor_template_element_count":d["elementCount"],"element_type":r["element_type"],
            "element_width_bytes":a["element_width_bytes"],"element_alignment":a["element_alignment"],
            "access":r["access"],"nullable":False,"extent":"fixed","capacity_bytes":a["capacity_bytes"],
            "element_count":a["element_count"],"guard_bytes":16,"provenance":"compiler_local",
            "owner":"caller_frame","lifetime":"lexical_scope","borrow":"synchronous_call",
            "owner_scope_id":a["owner_scope_id"],"owner_function_id":function_id,"frame_id":function_id,
            "planner_schema":layout["schema"],"planner_contract_version":layout["contract_version"],
            "planner_frame_base_offset":base,"planner_frame_end_offset":end,"planner_allocation_ordinal":i,
            "descriptor_offset":a["descriptor_offset"],"descriptor_pointer_offset":a["descriptor_pointer_offset"],
            "descriptor_capacity_offset":a["descriptor_capacity_offset"],"leading_guard_offset":a["leading_guard_offset"],
            "payload_offset":a["payload_offset"],"trailing_guard_offset":a["trailing_guard_offset"],
            "storage_end_offset":a["storage_end_offset"],"next_allocation_offset":a["next_allocation_offset"]
        }
        check(set(o) == set(required) == set(e), f"object {i} schema field closure")
        for key,value in e.items():
            check(type(o[key]) is type(value) and o[key] == value, f"independent object mismatch [{i}].{key}")
        check(any(all(o[k] == v["const"] for k,v in alt["properties"].items()) for alt in schema["oneOf"]), f"object {i} schema variant")
    check(len({o["source_symbol_id"] for o in objects}) == 4 and len({o["source_name"] for o in objects}) == 4, "duplicate object identities")

    verifier_path = pathlib.Path(__file__).resolve()
    verifier_sha = digest(verifier_path.read_bytes())
    result = {
        "schema":"sharnou.a4c4-native-buffer-independent-replay.v1",
        "verifier_path":verifier_path.name,
        "verifier_sha256":verifier_sha,
        "source_commit":head,
        "evidence_json_sha256":digest(read("a4c4-native-buffer-object-model-evidence.json")),
        "layout_sha256":layout_hash,"object_set_sha256":objects_hash,
        "source_input_hashes_verified":len(source_map),
        "planner_allocations_recomputed":len(allocs),"objects_reconstructed":len(objects),
        "schema_fields":len(required),"C1_variants":len(c1),
        "C4_2_assertions":report["total_assertions"],"C4_2_failures":report["failures"],
        "result":"PASS_INDEPENDENT_C4_2_OBJECT_AND_LAYOUT_REPLAY"
    }
    output = json.dumps(result,sort_keys=True,indent=2)+"\n"
    pathlib.Path(args.out).parent.mkdir(parents=True,exist_ok=True)
    pathlib.Path(args.out).write_text(output,encoding="utf-8",newline="\n")
    print(output,end="")
    return 0

if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"A4-C.4.2 independent replay FAILED: {exc}",file=sys.stderr)
        sys.exit(1)
