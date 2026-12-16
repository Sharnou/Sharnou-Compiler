# A4-C.4.1 — Deterministic NativeBuffer frame-layout planner

**Parent:** A4-C.4 issue #245  
**Child:** #248  
**A4-C parent:** #224  
**Accepted predecessor:** A4-C.3 issue #244, source SHA 639e56e90f2744ff189c80cd5087a1ca821140d0  
**Implementation branch:** a4/a4-c4-buffer-frame-layout-20261216

## Purpose

This child milestone generates the deterministic compiler-owned layout plan that the later C4 compiler integration will consume. It deliberately separates checked frame-layout arithmetic from the compiler's live frame allocator so that offset and ownership rules can be examined before code generation is changed.

## Closed v1 policy

- Target: AMD64 / Windows PE32+.
- Elements: U8 (1-byte width/alignment) and I32 (4-byte width/alignment) only.
- Byte capacity: compile-time input in the range 1–4096; I32 byte capacity must be divisible by four.
- Descriptor: one 16-byte local slot, with pointer at descriptor_offset and byte capacity at descriptor_offset + 8; never a by-value Win64 parameter.
- Storage per allocation: 16-byte leading guard, aligned payload, 16-byte trailing guard, then deterministic 16-byte alignment for the next allocation.
- Ownership: one function frame, unique symbol/name/descriptor identities and compiler-owned lexical scope ID.
- Maximum total frame extent: 1 MiB, consistent with the current compiler frame ceiling.
- Access: read_only, write_only or read_write metadata only; this child performs no data accesses.

## Generated components

Tools/SharnouNativeBufferLayout.psm1 contains a fail-closed request validator, checked 64-bit offset arithmetic, a deterministic source-order planner and a separate verifier that recalculates payload, guard, descriptor, padding and total frame offsets from the request records.

Tests/Test-A4C4BufferFrameLayout.ps1 exercises positive U8/I32 layouts, exact maximum capacity, descriptor/guard boundaries, deterministic output, zero-buffer frames, negative policy/ownership/overflow inputs and tampered allocation records.

The exact-head Windows workflow is .github/workflows/a4-c4-buffer-frame-layout.yml.

## Layout geometry

For each buffer, given current cursor C, element alignment A and byte capacity N:

1. P = AlignUp(C + 16, A) — payload start.
2. Gpre = P - 16 — 16-byte leading guard.
3. Gpost = P + N — trailing guard start.
4. E = Gpost + 16 — exclusive storage end.
5. Cnext = AlignUp(E, 16) — next buffer cursor.

All arithmetic is checked before narrowing to the compiler's signed frame offset. Descriptor slots must be 16-byte aligned, unique and wholly before the buffer area. Source-order allocation is stable.

## Explicit limitations

This child is planner-only. It does not add source-level NativeBuffer<T> constructors, local buffer declarations, actual frame allocation, PE emission, guard initialization/check instructions or native borrowing. There is no indexing, pointer arithmetic, dereference, general load/store, native import, heap allocation or ownership transfer. A passing child test does not qualify C4 overall.

## Acceptance

Accept only after the exact candidate SHA has a successful Windows x64 workflow, the evidence artifact and logs have been downloaded and independently hashed/inspected, and an independent audit recomputes the offsets and verifies adversarial mutations. Until then the issue remains NOT QUALIFIED.
