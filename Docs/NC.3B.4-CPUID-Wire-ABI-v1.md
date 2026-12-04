# NC.3B.4 — CPUID Request/Result Wire ABI v1 and Buffer Ownership

**Status:** ABI CONTRACT PROPOSAL / NOT FROZEN / NOT IMPLEMENTED  
**Qualified native-unwind prerequisite:** NC.3B.3F exact-head Windows acceptance candidate `9b974bbe898031cd0c0fe0cc6e05faa986233b10` (docs-bearing qualification run in progress when this proposal was based).  
**Dependency:** ABI implementation may begin only after the NC.3B.3F exact-head Windows workflow completes successfully. The wire-format proposal may be reviewed earlier.  
**Execution:** CPUID/XGETBV MUST REMAIN DISABLED in this milestone.

## 1. Purpose

Define a bounded binary interface for one future Sharnou CPUID request without expanding the compiler's source-language integer model. The existing DynamicLibrary boundary accepts exactly two Sharnou `String` arguments; each String is represented as a 64-bit pointer plus a 32-bit byte length and occupies two Windows x64 integer argument slots.

Proposed export symbol: `Sharnou_CPUID_QueryV1`.

Proposed signature in the current source subset:

```text
export fn Sharnou_CPUID_QueryV1(string request, string response) {
    // implementation is intentionally absent in NC.3B.4
}
```

The first String is a caller-owned read-only request span. The second is a caller-owned writable response span. The function returns an Integer status in EAX. No raw uint32 register value is returned through signed Integer.

## 2. Wire layout

### 2.1 Request — exactly 8 bytes

| Offset | Width | Field | Encoding |
|---:|---:|---|---|
| 0 | 4 | `leaf_eax` | unsigned 32-bit, little-endian |
| 4 | 4 | `subleaf_ecx` | unsigned 32-bit, little-endian |

There is no implicit padding, version field, terminator, or trailing data. ABI versioning is carried by the exported symbol name.

### 2.2 Response — exactly 16 bytes

| Offset | Width | Field | Encoding |
|---:|---:|---|---|
| 0 | 4 | `eax` | unsigned 32-bit, little-endian |
| 4 | 4 | `ebx` | unsigned 32-bit, little-endian |
| 8 | 4 | `ecx` | unsigned 32-bit, little-endian |
| 12 | 4 | `edx` | unsigned 32-bit, little-endian |

All 32-bit patterns are valid bit patterns. Values such as `0x80000000` and `0xFFFFFFFF` must round-trip unchanged. No signed conversion, sign extension, normalization, or capability filtering is allowed in the raw record.

## 3. Status return

The function returns a signed 32-bit status separately from the response record.

| Value | Symbol | Meaning |
|---:|---|---|
| 0 | `SH_CPUID_STATUS_OK` | Complete 16-byte result was written |
| 1 | `SH_CPUID_STATUS_NULL_REQUEST` | Request pointer is null |
| 2 | `SH_CPUID_STATUS_NULL_RESPONSE` | Response pointer is null |
| 3 | `SH_CPUID_STATUS_REQUEST_LENGTH` | Request length is not exactly 8 |
| 4 | `SH_CPUID_STATUS_RESPONSE_LENGTH` | Response length is not exactly 16 |
| 5 | `SH_CPUID_STATUS_ADDRESS_OVERFLOW` | Pointer-plus-required-length arithmetic overflows |
| 6 | `SH_CPUID_STATUS_BUFFER_OVERLAP` | Request and response ranges overlap |
| 7 | `SH_CPUID_STATUS_UNAVAILABLE` | A later implementation cannot perform this query under its declared execution policy |
| 255 | `SH_CPUID_STATUS_INTERNAL` | Unexpected internal failure; response must remain unchanged |

Status 7 is reserved for a later implementation; NC.3B.4 does not call CPUID and does not infer unsupported leaves.

## 4. Buffer contract

- Both buffers are caller-owned. The callee does not allocate, retain, free, or asynchronously access either buffer.
- The request range is readable for the full duration of the synchronous call.
- The response range is writable for the full duration of the synchronous call.
- Exact lengths are mandatory: 8 and 16 bytes. Longer buffers are not accepted as implicit extension space in v1.
- Both pointers must be non-null. Pointer-plus-length arithmetic must not wrap the 64-bit address space.
- Request and response ranges must be disjoint in v1. The implementation must reject overlap before any response write.
- No alignment requirement is imposed. The implementation must use x86-64-safe unaligned scalar memory operations and exact byte offsets.
- The caller guarantees that the complete ranges refer to mapped, committed, readable/writable process memory as appropriate. Pointer arithmetic checks cannot prove that a page is mapped or writable; NC.3B.4 must not claim that simple canonical-address checks provide memory-safety validation.
- The callee must not retain pointers after return. The caller may reuse or release the buffers after return.
- The caller must not concurrently modify the request during the call or read/modify the response until the call returns.
- No shared-memory or cross-thread publication guarantee is provided.

### Failure write policy

All structural validation must complete before the first response write. On a returned nonzero validation/status failure, the response bytes remain unchanged. The implementation reads both request dwords into private temporaries before any result write and stages all four output registers in private storage before serializing the response.

The four 32-bit stores are a logical single-query record, not a guaranteed hardware-atomic 128-bit memory transaction. A concurrent reader must wait for successful function return. A process access violation caused by violating the caller's mapped-memory precondition is not a returned status and cannot be promised to leave the response unchanged.

## 5. Win64 argument mapping

The existing two-String export convention uses all four integer argument registers:

- RCX = request pointer
- RDX = request byte length
- R8 = response pointer
- R9 = response byte length

The return status is in EAX. Preserve all Windows x64 nonvolatile registers. For the future CPUID adapter specifically, the generated sequence must capture CPUID's EBX output before restoring the caller's RBX value.

## 6. Required tests before ABI freeze

NC.3B.4 must be tested using a deterministic test-only implementation that returns fixed register patterns. It must not emit or execute the CPUID opcode.

Minimum tests:
1. Exact 8-byte request accepted.
2. Exact 16-byte response accepted.
3. Request lengths 0, 7, 9 rejected.
4. Response lengths 0, 15, 17 rejected.
5. Null request and null response rejected independently.
6. Pointer arithmetic overflow rejected.
7. Partial overlap and exact overlap rejected.
8. Disjoint buffers accepted.
9. Unaligned buffers accepted.
10. Response remains byte-identical for every returned validation error.
11. Request is not modified.
12. High-bit values (including 0x80000000 and 0xFFFFFFFF) preserved bit-for-bit.
13. The output field order is EAX, EBX, ECX, EDX.
14. No writes occur before the four staged values are complete.
15. Repeated calls do not retain or reuse previous caller pointers.
16. Two concurrent callers using separate buffers do not cross-contaminate records.

Each case must have a stable ID, input bytes, pre/post buffers, returned status, and exact source/test/workflow head.

## 7. Engine-owned buffer ownership boundary

This wire ABI does not yet prescribe a public Engine allocation function. A later Sharnou Engine integration must provide an owned buffer abstraction with:
- allocation capacity and logical byte length separated;
- checked resize and release;
- unique owner/lifetime identity;
- explicit read-only vs writable view;
- no implicit ownership transfer through String;
- safe lifetime across synchronous FFI;
- no retention after export return;
- deterministic failure on capacity/length mismatch.

Do not publish an unimplemented allocator name or expose arbitrary process pointers as a stable public API.

## 8. Imports, PE and REA

The future direct CPUID instruction needs no DLL import. NC.3B.4 itself adds no PE imports, no new DLL descriptor, and no Windows DLL payload. The generated test DLL remains in its existing no-import EXPORTED-1 profile.

REA is required for any external code/data/documentation copied, adapted, or redistributed. This milestone uses a wire format designed from the Sharnou ABI contract; do not copy or redistribute third-party implementation code.

## 9. Hard gates

- CPUID/XGETBV emission and execution remain disabled.
- NC.3B.3 must pass first for a production adapter using a nonleaf stack frame.
- No signed-Integer transport of raw CPUID register values.
- No response partial writes on returned validation failures.
- No undocumented GetProcAddress fallback or OS imports.
- No user-PC installation beyond the existing Sharnou Engine.exe policy.
- Keep the ABI marked PROPOSED until the deterministic host-buffer suite passes and the schema/report is independently reviewed.

**Disposition:** wire ABI proposal generated. It is not yet frozen, implemented, or qualified.


## 10. Updated predecessor gate and implementation entry criteria

The original proposal was drafted against the earlier NC.3B.2 readiness head. Its implementation dependency has now moved to the complete NC.3B.3 chain. NC.3B.3A–3F qualifies static AMD64 PE unwind metadata and Windows virtual-unwind behavior only for the admitted flags-zero/full-function-push profile; it does not authorize CPUID/XGETBV.

Before NC.3B.4 implementation begins, the NC.3B.3F exact-head acceptance workflow must be green on the exact target commit, and its aggregate decision must be `PASS_UNWIND_QUALIFIED`. The implementation target for this milestone remains a deterministic fake/test backend. It must:
- exercise actual two-String Win64 argument lowering and status return;
- validate all pointer/length/overlap/overflow rules before the first response write;
- stage all four raw 32-bit output values and serialize in EAX/EBX/ECX/EDX order;
- prove high-bit patterns round-trip without signed conversion;
- leave the response unchanged on all returned validation failures;
- preserve the no-new-import/no-new-DLL profile and frozen regression matrix;
- include native DLL host tests and caller sentinel tests.

**Hard stop:** no CPUID or XGETBV instruction may be emitted, linked into a callable function, or executed by NC.3B.4. This stage proves the wire ABI and buffer contract only. It does not authorize the instruction emitter or hardware experiment.
