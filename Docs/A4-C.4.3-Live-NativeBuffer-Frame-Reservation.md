# A4-C.4.3 — Live NativeBuffer frame allocation and Win64 unwind integration

**Exact base:** d412e0d8fefc8915310fec8b2e3edacbb5a86f11 (accepted C4.2 #249)  
**Accepted planner:** C4.1 #248  
**Issue:** #250

## Canonical source form
The only admitted declaration form is:
- let pixels = NativeBuffer<U8, read_only>(256);
- let upload = NativeBuffer<U8, write_only>(512);
- let vertices = NativeBuffer<I32, read_write>(128);

The element/access pairs are limited to the exact three registered C1 variants: U8/read_only, U8/write_only, and I32/read_write. Capacity is a compile-time integer constant from 1 through 4096, divisible by the element width.

## Live compilation path
Stage0 resolves each source declaration through the existing native-type registry, creates a source-symbol-bound request, invokes the already accepted C4.1 planner during the actual function/entry Set-FrameSize pass, then creates and re-verifies the C4.2 local object from that exact planner layout.

The planner frame_end_offset becomes the frame's required-local extent before stack allocation is calculated. Descriptor slots remain pre-existing local slots; payload and guards extend the same owning frame. No cross-scope storage reuse occurs. Function/frame identity, symbol, scope, access, descriptor, guard and payload offsets must agree across request, planner and object.

Generated code writes only the descriptor's two qword fields: a frame-relative payload address and the fixed byte capacity. Descriptors are initialized immediately after the frame prologue and before user statements. Payload and guard bytes are not initialized or read in C4.3.

## Stack and unwind
The enlarged RequiredLocalBytes is fed into the existing checked Win64 alignment calculation. Existing stack-probe emission runs from final SubAllocationBytes; the ownership ledger feeds the existing NC.3B.3A verifier, NC.3B.3B unwind encoder and NC.3B.3C PE exception integrator. Final .pdata ranges and .xdata unwind codes must match emitted frame ranges and allocation sizes.

The current Stage0 policy reserves a mandatory 0x1010-byte scratch/probe region for every function before NativeBuffer storage. Thus all generated frames already exceed the 4-KiB threshold. A below-threshold live frame cannot be generated without changing this existing frame policy. C4.3 tests the minimum current frame and enlarged variants, and records the constraint rather than claiming a nonexistent below-threshold run.

## Evidence
The compiler writes a versioned native-buffers.json sidecar after PE/unwind integration. It binds source commit, final PE hash, .text hash, NC.3B.3A ledger hash, unwind sidecars, accepted C4.1/C4.2 module hashes and object schema hash. Each function record contains planner layout, C4.2 objects, frame sizes, stack delta and emitted descriptor instruction ranges/hashes.

The exact-head Windows test independently recomputes planner offsets, parses the raw PE and .pdata/.xdata, checks descriptor LEA/stores/immediates directly in .text, and executes the generated executable. A workflow success alone is not ACCEPT.

## Exclusions
Guard/payload initialization and verification, general buffer reads/writes, indexing, pointer arithmetic, NativeBuffer-to-NativePointer conversion, native borrowing, async retention and by-value parameters/returns remain disabled. Guard lifecycle is a separate successor. C4.3 alone does not accept parent #245.
