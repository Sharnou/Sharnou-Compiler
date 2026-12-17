# A4-C.4.3 — Live NativeBuffer frame reservation and descriptor emission

**Parent:** A4-C.4 #245
**Child:** A4-C.4.3 #251
**Accepted predecessors:** C4.1 planner #248 and C4.2 local-object model #249
**Implementation branch:** a4/a4-c4-live-buffer-frame-integration-20261216

## Scope

This child consumes the accepted C4.1 frame-layout planner and C4.2 compiler-owned object model from Stage0. It supports only the three C1 v1 descriptor variants: U8/read_only, U8/write_only and I32/read_write. Each local is declared directly from one closed constructor and exactly one compile-time integer byte capacity.

Constructors:

- `sh_native_buffer_u8_read_only(capacity_bytes)`
- `sh_native_buffer_u8_write_only(capacity_bytes)`
- `sh_native_buffer_i32_read_write(capacity_bytes)`

The compiler rejects non-constant, zero, negative, above-4096 and element-width-incompatible capacity values. NativeBuffer is local-only, cannot be copied/reassigned, passed as a parameter, returned, printed, converted to NativePointer, or passed by value.

## Actual frame integration

For each active function/main context, the C4.1 planner starts at `ScratchPosition + 0x1010`, after source local descriptor slots, temporary slots and the existing compiler scratch reservation. The validated planner end is used to extend `RequiredLocalBytes`; existing stack allocation alignment and stack probing then reserve the buffer payload, leading/trailing guard extents and alignment padding in the real frame.

The compiler materializes only the 16-byte local descriptor:

- pointer field: `LEA` of the exact planner payload offset, then store to the descriptor pointer field;
- capacity field: 64-bit immediate byte capacity, then store to the descriptor capacity field.

Payload and guard bytes are not initialized, read, written or checked in this child. No buffer indexing, dereference, pointer arithmetic or native borrowing is enabled.

## Ownership and emitted PE evidence

The existing NC.3B.3A ownership ledger now records source slot count, temporary slot count, scratch position, C4.1 frame layout, C4.2 object records, extended required local bytes and actual SUB RSP allocation. The existing NC.3B.3B encoder consumes the extended reservation; NC.3B.3C integrates the resulting `.pdata` and `.xdata` tables into the final PE without replacing the existing unwind architecture.

`<image>.native-buffers.json` binds the exact source commit, final image SHA-256, `.text` digest, ownership ledger digest, raw UNWIND_INFO binary, manifest and final link map. It includes the complete planner layout and object records plus source-input hashes.

`Tools/Verify-A4C4NativeBufferFrameIntegration.ps1` independently recomputes the planner offsets, guard boundaries, descriptor slots, ownership/scope fields, frame size, Win64 stack delta, final `.pdata` runtime-function intervals, `.xdata` unwind records, stack-allocation unwind operation and exact `.text` instruction sequences for descriptor stores.

## Explicit exclusions

This child does not initialize guard values or verify post-call guard state; no overrun detection or memory isolation is claimed. Guard initialization/checking semantics and a deliberate corruption experiment are a later C4 child. C5 remains blocked until parent C4 is fully accepted.

## Qualification

Source presence, compilation and a green workflow are candidate evidence only. Accept only after exact-head Windows x64 runs, full inherited regressions, raw artifact download, member/source/PE SHA-256 recomputation, independent planner reconstruction, machine-code inspection and `.pdata`/`.xdata` reconciliation. Until then #251 is NOT QUALIFIED.
