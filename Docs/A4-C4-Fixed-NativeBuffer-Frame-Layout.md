# A4-C.4 — Fixed-capacity NativeBuffer frame layout

**Parent:** #224  
**C3 base:** `639e56e90f2744ff189c80cd5087a1ca821140d0`  
**Implementation branch:** `a4/a4-c4-native-buffer-frame-layout-20261216`

## Source contract

A buffer is introduced only through:

```sharnou
let pixel_bytes = NativeBuffer<U8, read_only>(256);
let vertices = NativeBuffer<I32, read_write>(64);
```

The supported elements are U8 and I32. The access mode must be present in the compiler-owned NativeBuffer identity's manifest variants. Capacity must be a compile-time integer constant in the inclusive range 1..4096 bytes and divisible by the element width. Dynamic sizing, zero, negative, overflow, excessive capacity and unsupported identities are rejected.

## Frame layout

Each local descriptor is exactly two 64-bit fields: data pointer and byte capacity. It is not a Win64 by-value parameter or function return value.

For each buffer the compiler reserves, in its owning function/entry frame:

- a 16-byte-aligned descriptor;
- a 16-byte prefix guard;
- the exact payload capacity;
- a 16-byte suffix guard;
- deterministic 16-byte alignment padding after the suffix guard when required.

The payload begins 16 bytes after the prefix guard. The suffix guard begins exactly at payload + capacity. The total backing extent is rounded up to 16 bytes. Frame sizing includes both descriptor and backing storage before stack-probe and unwind generation; the ownership ledger reports every region and the final frame arithmetic.

## Initialization and guard semantics

Generated code stores the descriptor pointer/capacity, writes distinct fixed canary words to both 16-byte guard regions, then zero-initializes exactly the payload capacity using volatile registers. No external memset dependency or extra native import is introduced.

The generated caller checks all four qwords (two per guard) after call expressions/statements and before normal return. A mismatch branches to the current frame's compiler-owned failure label. This verifies only the exact 32 guard bytes. It is not isolation, a general memory-safety proof, or a guarantee that every possible overwrite is caught.

The compiler preinitializes all statically reserved buffers after the owning prologue. The physical bytes remain reserved until the owning function frame exits; lexical block exit only removes source-name visibility and does not return/reuse frame storage. The ownership ledger therefore distinguishes `source_visibility=lexical_scope` from `storage_lifetime=function_frame`. A stale-scope negative fixture proves that a name declared inside a block cannot be referenced after that block closes. Descriptors cannot be copied, aliased, reassigned, printed, returned, or passed by value. Borrowing is intentionally disabled in C4 and is implemented/qualified by C5. No general buffer indexing or dereference is enabled in C4.

## Qualification evidence

The Windows exact-head workflow must independently recompute the descriptor/storage slot sequence from source, recompute frame size and stack alignment, inspect emitted LEA/descriptor initialization/zeroing/canary instructions, verify PE and unwind metadata, run the emitted executable, reject stale-scope/escape fixtures, and replay the C1-C3/A4-B regressions. The positive Sharnou source fixture is included in the raw artifact. The output image, .text bytes, ownership ledger, raw logs and fixture hashes must be downloaded and inspected before #245 can receive ACCEPT.

C5 remains separately gated: it must bind buffer borrows to closed pointer/length signatures and demonstrate a Sharnou-generated caller/probe pair, exact Win64 call boundaries, successful in-range input/output/inout behavior, deliberate before/at/after-boundary corruption, post-call guard detection, returned-count limits and no retained/asynchronous use. These probe-pair cases are intentionally owned by C5 because they require the borrow ABI that depends on C4. C4 alone does not qualify any NativeBuffer native-call ABI.
