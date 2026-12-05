# NC.3B.4B.2 — SHAR_EH_DATA_V1 HandlerData Serialization

**Status:** implementation candidate; exact-head Windows qualification required  
**Parent:** qualified NC.3B.4B.1 `907611cc262c7d1ff8313c3e8e7848d9cf76ca16`  
**Target:** Windows AMD64 / PE32+ / Version-1 `UNWIND_INFO` with opt-in EH/UH HandlerData  
**PR policy:** OPEN / DRAFT / UNMERGED until independent exact-head gates pass

## 1. Scope and non-goals

B2 extends the already-qualified EHANDLER/UHANDLER encoding with a deterministic, bounded `SHAR_EH_DATA_V1` payload. It serializes compiler-owned protected-scope metadata and appends it immediately after the four-byte HandlerRVA in the corresponding `UNWIND_INFO` record. The PE linker validates the serialized payload against the ownership ledger and scope-map provenance. The sidecar verifier and PE verifier independently parse the fixed-width structure and reject malformed extents and scope graphs.

B2 does **not** implement or qualify a Windows personality routine, catch dispatch, filter invocation, cleanup execution, exception-object lifetime, rethrow, or native exception dispatch. Handler/filter symbols in the tests resolve to ordinary owned code entries for metadata-address verification. They are not callable `PEXCEPTION_ROUTINE`, filter, or cleanup implementations. The v3 profile therefore retains `native_dispatch_enabled=false`.

## 2. Placement in the x64 unwind record

The preceding B1 header and HandlerRVA encoding are unchanged:

`HandlerRvaOffset = 4 + 2 * (CountOfCodes + (CountOfCodes mod 2))`

For EHANDLER/UHANDLER records the bytes are:

| Region | Relative offset | Size |
|---|---:|---:|
| Version-1 UNWIND_INFO header | 0 | 4 |
| Even-slot-padded UNWIND_CODE array | 4 | `2 * padded CountOfCodes` |
| HandlerRVA | `HandlerRvaOffset` | 4 |
| `SHAR_EH_DATA_V1` | `HandlerRvaOffset + 4` | `TotalSize` |

HandlerRVA remains a nonzero, little-endian, image-relative RVA to the same-image executable handler target. HandlerData is not part of the unwind-code slot count and does not alter the HandlerRVA offset formula. The complete sidecar record and final `.xdata` record length include the appended HandlerData bytes.

The record remains DWORD-aligned. The HandlerData header is 32 bytes and every scope entry is exactly 32 bytes, so every valid payload size is also DWORD-aligned.

## 3. SHAR_EH_DATA_V1 wire format

All integers are unsigned, little-endian, fixed-width fields. No pointers, native structure layouts, implicit padding, host-sized integers, or file offsets are serialized.

### 3.1 Fixed 32-byte header

| Offset | Width | Field | Required value / meaning |
|---:|---:|---|---|
| 0 | 4 | Magic | ASCII `SHEH`, little-endian u32 `0x48454853` |
| 4 | 2 | Version | `1` |
| 6 | 2 | HeaderSize | `32` |
| 8 | 4 | TotalSize | `32 + ScopeCount * 32` |
| 12 | 4 | ScopeCount | `0..4096` |
| 16 | 2 | ScopeEntrySize | `32` |
| 18 | 2 | Flags | `0` |
| 20 | 4 | FunctionBeginRva | Exact owning `RUNTIME_FUNCTION.BeginAddress` |
| 24 | 4 | FunctionEndRva | Exact owning `RUNTIME_FUNCTION.EndAddress` |
| 28 | 4 | Reserved | `0` |

The declared payload is limited to 1 MiB. With the 4096-scope ceiling and fixed 32-byte entry width, the largest valid payload is 131,104 bytes.

### 3.2 Fixed 32-byte scope entry

For entry `i`, its byte offset from the HandlerData start is `32 + i * 32`.

| Entry offset | Width | Field | Contract |
|---:|---:|---|---|
| 0 | 4 | ProtectedBeginRva | Inclusive start of protected range |
| 4 | 4 | ProtectedEndRva | Exclusive end of protected range |
| 8 | 4 | HandlerBeginRva | Inclusive same-image executable target range |
| 12 | 4 | HandlerEndRva | Exclusive same-image executable target range |
| 16 | 4 | FilterRva | Zero for no filter / catch-all |
| 20 | 4 | ParentScopeIndex | Earlier entry index, or `0xFFFFFFFF` for root |
| 24 | 2 | Kind | `1=CATCH`, `2=CLEANUP` |
| 26 | 2 | Flags | `0` in v1 |
| 28 | 2 | LexicalDepth | Root 0; child is parent depth + 1 |
| 30 | 2 | Order | Unique among entries with the same parent |

### 3.3 Range and graph invariants

Protected intervals are half-open, nonempty, and wholly contained within their owning runtime function. Handler and nonzero Filter RVAs must resolve inside the same image's executable `.text` range. Handler and filter symbols in the scope map must resolve to uniquely owned code functions in the image. The exact code entry and exclusive end are serialized, not a guessed RVA or PE file offset.

A root uses parent sentinel `0xFFFFFFFF` and lexical depth zero. A non-root parent index must be strictly less than the child's array index, and the parent's protected interval must strictly contain the child's. The child's lexical depth must be exactly one greater than its parent's. Each sibling `Order` value must be unique under its parent. Scope `Flags` are reserved and must remain zero. A CLEANUP entry must have FilterRva zero. Unknown kinds, unknown flags, invalid ownership, out-of-range intervals, overlapping/invalid parent relationships, duplicate sibling order, integer overflow, and truncated or trailing payload bytes are rejected.

The serializer preserves authored `Kind`, `LexicalDepth`, and `Order`; it does not execute, search, dispatch, reorder, or invoke those scopes. B2 does not define runtime selection precedence beyond preserving this deterministic metadata. Native semantics and ordering execution remain for 4C and subsequent milestones.

## 4. Scope-map v1 source format

The opt-in compiler input is a closed JSON object matching `Schemas/NC3B/SHAR-EH-Scope-Map-v1.schema.json`:

```json
{
  "schema_version": 1,
  "functions": [
    {
      "function_symbol": "FunctionWithEH",
      "scopes": [
        {
          "protected_begin_offset": 0,
          "protected_end_offset": 64,
          "handler_symbol": "OwnedHandlerEntry",
          "filter_symbol": null,
          "parent_scope_index": 4294967295,
          "kind": "CATCH",
          "flags": 0,
          "lexical_depth": 0,
          "order": 0
        }
      ]
    }
  ]
}
```

Offsets are relative to the owning function's `.text` code start. The serializer converts them to image-relative RVAs after validating the owning function length. The scope-map function set must exactly equal the set of functions carrying B1 EH/UH HandlerRVA entries; a missing, extra, duplicate, or unowned owner is rejected. Each entry and the root use closed property sets, and the source file is capped at 1 MiB.

The compiler invocation adds `-UnwindScopeMapPath <file>` alongside the already-qualified `-UnwindHandlerMapPath <file>`. Without a scope map, B1 manifest v2 and its HandlerRVA-only records remain the unchanged compatibility path. Without either map, the original B1 Flags-0 manifest v1 path remains unchanged.

## 5. Determinism, hashing, and PE integration

The encoder appends the exact serialized byte sequence immediately after HandlerRVA, and recalculates the sidecar record size, hex, and SHA-256 over the entire extended record. Manifest schema v3 records:

- `handler_data_profile=SHAR_EH_DATA_V1`
- `native_dispatch_enabled=false`
- per-record HandlerData offset, size, SHA-256, exact hex, scope count, and owner Begin/End RVAs
- raw scope-map SHA-256 and byte size, plus the image's `.text` RVA

The linker validates each raw record's HandlerRVA and HandlerData against the manifest and owning function range. It requires HandlerData to consume the exact remaining record extent. It emits PE link-map schema v3 with per-function HandlerData offset/size/digest/scope-count and scope-map provenance. It keeps the existing PE `.pdata` RuntimeFunction entries and appends HandlerData bytes to `.xdata`; `.xdata` remains readable, initialized, non-writable, and non-executable.

The independent sidecar verifier validates the v3 metadata against raw sidecar bytes. The PE verifier parses HandlerData from the linked image, cross-checks its owner against the corresponding `.pdata` entry, validates scope bounds and graph structure, and includes the expanded HandlerData extent in `.xdata` overlap/bounds checks.

## 6. Compatibility and acceptance gates

- Existing B1 no-scope HandlerRVA-only profile v2 remains valid and byte-compatible.
- Existing B1 no-map Flags-0 profile v1 remains valid and byte-compatible.
- Existing frozen 3B.3B golden vectors and predecessor/NC.3B.3F qualification gates remain required.
- A deterministic known 96-byte, two-entry HandlerData vector is frozen by this milestone's independent unit tests.
- Zero-scope and 4096-scope boundary vectors, 4097-scope rejection, parent/sibling/order/range mutations, invalid symbols, truncated records, wrong owner RVAs, and malformed header/entry fields are tested.
- A real Sharnou compiler build emits v3 sidecar + PE + v3 link map, and a separate no-map baseline proves an unaffected Flags-0 record remains byte-identical.
- Exact-head Windows evidence binds both source and workflow SHA; zero failures and zero skipped tests are required before B2 is qualified.

B2 acceptance authorizes only deterministic HandlerData serialization and metadata validation. It does not authorize invocation of a Windows handler, native dispatcher enablement, 4B.3 acceptance, 4B.4 acceptance, merge, release, default-branch promotion, CPUID, or XGETBV.
