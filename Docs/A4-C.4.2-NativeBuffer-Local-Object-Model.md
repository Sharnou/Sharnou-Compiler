# A4-C.4.2 — Compiler-owned NativeBuffer descriptor and local object model

**Parent milestone:** A4-C.4 / issue #245  
**Child issue:** #249  
**Accepted predecessor:** C4.1 planner child #248, exact re-executed Windows head `6f695dd96341911c2572d3dcbb50bc589d5cc951`  
**Implementation branch:** `a4/a4-c4-native-buffer-object-model-20261216`

## Purpose and boundary

This child adds the compiler-owned semantic object record for a local fixed-capacity NativeBuffer. It consumes the existing C1/C2 identity registry and the C4.1 deterministic frame-layout record. It does not add source-language constructors, function parameters, return values, native-call borrowing, memory access or live frame reservation.

The runtime descriptor is a 16-byte local stack object: one 64-bit data pointer field followed by one 64-bit byte-capacity field. Compiler-only metadata is not stored in the runtime descriptor. A NativeBuffer identity has ABI class Aggregate and width 128 bits for semantic bookkeeping, but `PassByValue=false` and `LocalOnly=true`; it is not an ABI argument.

## Exact admitted C1 descriptor variants

The current closed C1 manifest contains exactly these element/access variants:

| Canonical type | Access | C1 descriptor variant | Template capacity |
|---|---|---|---:|
| `NativeBuffer<U8>` | `read_only` | `NativeBufferU8ReadOnly16` | 16 bytes |
| `NativeBuffer<U8>` | `write_only` | `NativeBufferU8WriteOnly16` | 16 bytes |
| `NativeBuffer<I32>` | `read_write` | `NativeBufferI32ReadWrite4` | 16 bytes |

No other element/access combinations are silently inferred from the broader access-mode allow-list. A missing or ambiguous registry variant fails closed.

The 16-byte capacity values in those C1 entries identify the reviewed descriptor-template examples. A concrete local object's actual fixed capacity comes from its C4.1 planner request/allocation and remains 1–4096 bytes, divisible by its element width. The object record preserves both values explicitly as `capacity_bytes` (instance extent) and `memory_descriptor_template_capacity_bytes` (manifest variant metadata). It never copies the template's element count into the local object.

## Compiler object model

`Tools/SharnouNativeBufferObjectModel.psm1` exports:

- `New-SharnouNativeBufferLocalObject` — constructs one strict v1 local object by stable compiler symbol ID from a validated C4.1 layout record and the C1/C2 identity registry.
- `Test-SharnouNativeBufferLocalObject` — independently rebinds the object from its input registry/layout and compares every field; unknown/missing properties and altered fields are rejected.

`Schemas/Native/NativeBufferLocalObject.v1.schema.json` is a closed JSON Schema with 49 required fields, `additionalProperties=false`, and an exact three-way `oneOf` for the currently admitted descriptor variants.

Each object record binds symbol ID/name, canonical type, ABI class, descriptor width/alignment, field widths, template descriptor variant, element width/alignment, access, actual byte capacity and derived count, nullability, stack-local storage kind, provenance, caller-frame owner, lexical scope, synchronous borrow policy, planner function/frame identity, allocation ordinal, descriptor offsets, payload offset and leading/trailing guard ranges.

The constructor first calls `Test-SharnouNativeBufferFrameLayout`; it refuses to consume unverified layout offsets. The verifier repeats this planner validation and recomputes the expected object fields from the registry and request/allocation records. No object-record-supplied type, owner, access, capacity, count or offset is trusted as source input.

## Stage0 integration

`Stage0/SharnouCompiler.ps1` imports the object-model module as a compiler-owned subsystem. The existing pointer-expression predicate continues to admit only `Handle`, `NativePointer<U8>` and `NativePointer<I32>`; `NativeBuffer<T>` is not reclassified as a pointer. The module is not yet invoked by source-level buffer declarations because that grammar and live-frame integration belong to later C4 work.

## Test and evidence outputs

`Tests/Test-A4C4NativeBufferObjectModel.ps1` tests all three current variants, capacities from 1 byte through the 4096-byte maximum, a non-template capacity, exact count derivation, descriptor fields, lexical/function ownership, no raw address materialization, strict schema binding, unsupported element/access pairs, unknown symbol linkage, registry variant ambiguity/missing data, altered identity flags, and tampering of descriptor size/type/capacity/count/slot/owner/scope/provenance/lifetime/borrow/nullability/ABI class/pass-by-value flags.

The exact-head Windows workflow is `.github/workflows/a4-c4-native-buffer-object-model.yml`. Its artifact preserves source inputs, the C4.1 layout input/output, the local-object record set, evidence JSON, and inherited C1–C3/A4/A4-B regression artifacts.

## Explicit non-goals

This child does not add `NativeBuffer<T>(capacity)` syntax, allocate payload/guard bytes in `Stage0`'s live frame allocator, change stack probing or unwind tables, emit descriptor stores, initialize/check guard bytes, emit a PE caller/probe pair, register imports, or execute a native borrow. It does not enable indexing, dereference, pointer arithmetic, address conversion, heap ownership, callbacks, async retention, or NativeBuffer function parameters/returns/by-value arguments.

## Acceptance

Require exact-head Windows x64 execution, all positive/negative fixtures, successful artifact upload, independent artifact download and ZIP/member/source hash recomputation, independent object-to-layout reconstruction, and adversarial record audit. A passing C4.2 child does not qualify A4-C.4/#245 overall or aggregate A4-C/#224.
