# A4-C — Native pointers and bounded buffers

**Parent issue:** #224  
**A4-B accepted parent:** 49f0ec1d2ba198829456f6009507d217bfcbcc44  
**Implementation branch:** a4/a4-c-native-pointers-buffers-20261214

## Architectural boundary

A4-C introduces compiler-owned memory-pointer and buffer semantics without broadening the native-import surface into arbitrary FFI. The existing HANDLE type remains an operating-system resource handle. It is not a memory pointer and must not share source-level assignability, constructors, ownership rules, or cleanup semantics with NativePointer<T>.

A NativePointer<T> is a single 64-bit ABI value. Its compiler descriptor binds the pointee type and width, pointee alignment, access mode, nullability, provenance, owner, lifetime and synchronous-borrow rule. The initial pointee set is intentionally limited to U8 and I32.

A NativeBuffer<T> is a compiler-local descriptor containing a pointer and byte capacity. It is not a Win64 aggregate argument and must not be passed by value. Its descriptor additionally binds element width/count, fixed capacity, a 16-byte guard extent, provenance, owner, lifetime and synchronous borrowing. Dynamic or unbounded capacity is not admitted in v1.

## A4-C decomposition

### A4-C.1 — Closed type descriptors and manifest contract
Tracking issue: #241. Implement the exact versioned descriptor contract and adversarial validator. This is metadata infrastructure only; it does not claim compiler syntax or runtime support.

### A4-C.2 — Compiler type identity and manifest binding
Add dedicated compiler identities for Handle, NativePointer<U8>, NativePointer<I32> and NativeBuffer<T>. Ensure scalar, HANDLE, code-pointer and data-pointer assignments are not interchangeable. Bind imported-call parameter descriptors to a compiler-owned, closed memory-signature manifest. Do not expose arbitrary import registration.

### A4-C.3 — Safe pointer construction and provenance
Add only compiler-controlled constructors: typed null where the signature permits it, address-of a compiler-owned local/data object, and typed pointer parameters with inherited borrow scope. Do not permit integer-to-pointer casts, arbitrary numeric addresses, pointer arithmetic, pointer subtraction, general dereferencing or pointer-to-integer round trips. Track owner scope and reject assignments that let an inner-scope pointer outlive its pointee.

### A4-C.4 — Fixed-capacity buffer layout and lifetime
Add bounded stack-backed NativeBuffer<T> construction with compile-time capacity, checked multiplication/alignment, byte capacity and element count. Reserve compiler-owned guard regions and emit an auditable descriptor. Reject zero, negative, overflowing, non-constant, excessive or element-misaligned capacities. A buffer is valid only in its owning lexical scope and only for synchronous calls.

### A4-C.5 — Native call borrowing and runtime boundary
Extend call planning only for explicit pointer/length parameter pairs registered in a closed manifest. Prove read-only, write-only and read/write behavior with Sharnou-generated caller/probe images. Verify pointer-bit preservation, exact length/capacity, stack alignment, guard bytes, output counts and no retained/asynchronous use. Do not pass a NativeBuffer<T> aggregate by value.

### A4-C.6 — Independent verifier and adversarial runtime qualification
Add independent PE/signature/source verifier checks and malformed descriptor/signature/lifetime/capacity mutations. Execute the exact Windows candidate, download and inspect raw artifacts, recompute hashes, and have an independent reviewer re-run the validator/reproduction. Keep every candidate PR open and unmerged until its own acceptance decision.

## Global hard stops

- No arbitrary pointer arithmetic, unchecked loads/stores, general memory dereference or integer-to-pointer casts.
- No user-authored absolute addresses, dynamic library loading, arbitrary API imports, callbacks, async native retention, COM pointers or vtable calls.
- No pointer/buffer escape beyond the owning lexical/function scope; no pointer return or global storage.
- No implicit buffer ownership transfer. Caller-frame buffers are borrowed only for one synchronous native call.
- A buffer descriptor is local metadata; it is never a by-value Win64 argument.
- Guard checks are not by themselves proof of complete memory isolation. The runtime suite must state exactly which overrun ranges are detected and what remains outside the qualified profile.

## Acceptance rule

Each submilestone receives its own output inspection and disposition. A contract test pass is not compiler support; compiler source presence is not emitted-code proof; a successful build is not runtime proof. A4-C as a whole remains unaccepted until A4-C.2 through A4-C.6 meet their own exact-head evidence requirements.


## A4-C.4.1 — deterministic layout planner child

Tracking issue: #248. The first C4 child builds a fail-closed planner and independent record verifier for descriptor/payload/guard offsets. It is based on accepted C3 source SHA 639e56e90f2744ff189c80cd5087a1ca821140d0. Its generated paths are:

- Tools/SharnouNativeBufferLayout.psm1
- Tests/Test-A4C4BufferFrameLayout.ps1
- .github/workflows/a4-c4-buffer-frame-layout.yml
- Docs/A4-C.4.1-NativeBuffer-Frame-Layout-Planner.md

C4.1 is deliberately planner-only. It does not enable NativeBuffer source declarations, change the actual compiler frame allocator, emit descriptors/guards, expose pointer arithmetic or dereference, register native imports, or execute borrowing. The next C4 implementation must integrate the validated layout into real function frame plans and emitted machine code while preserving existing stack-probe and unwind evidence.


## A4-C.4.2 — compiler-owned NativeBuffer local object model

Tracking issue: #249. The C4.2 child adds `Tools/SharnouNativeBufferObjectModel.psm1` and the closed schema `Schemas/Native/NativeBufferLocalObject.v1.schema.json`. It consumes C1/C2 canonical identity variants and the C4.1 layout output; it binds symbol/function/scope, descriptor fields, actual capacity/count, guard offsets, provenance and lifetime. Stage0 imports the object-model subsystem, while the pointer-expression predicate continues to exclude NativeBuffer.

The C1 manifest currently contains exactly three buffer descriptor variants: U8/read_only, U8/write_only and I32/read_write. The 16-byte capacity values in those manifest records are descriptor-template examples. Each concrete local instance's capacity is independently taken from the C4.1 planner and validated in the closed 1–4096 byte range. Both template and concrete capacity are retained separately in the object record.

C4.2 is object-model only. It does not add local source declaration syntax, allocate payload/guards in the live compiler frame, emit descriptor/guard instructions, modify unwind metadata, or enable memory access or native borrowing. Actual frame/unwind and guard lifecycle work remains later C4 work.


## A4-C.4.3 — live frame integration child

Tracking issue: #251. This child integrates the accepted #248 deterministic layout planner and #249 local object model into Stage0's actual function/main stack-frame reservation. It adds only three closed local constructors (U8/read_only, U8/write_only, I32/read_write), validates compile-time capacities, reserves payload and guard extents through the real frame allocator and emits the 16-byte pointer/capacity descriptor. The ownership ledger carries the extended frame extent into the existing NC.3B.3A/3B/3C path, and a separate verifier inspects descriptor instructions, .pdata/.xdata and final PE bytes.

C4.3 does not initialize or verify guards, nor expose data access, indexing, dereference, pointer arithmetic or native borrowing. The guard lifecycle and caller/probe corruption experiment remain separate downstream C4 work. A4-C.4 #245 remains OPEN / NOT QUALIFIED until the full parent acceptance matrix passes.


## A4-C.4.4 — guard lifecycle implementation candidate

Child #252 is OPEN / NOT QUALIFIED on branch `a4/a4-c4-buffer-guard-lifecycle-20261216`, based on the accepted C4.3 source SHA `fc2464a7b4a15c3b5a72ed1ce0c2dcddf02b33d0`.

The candidate defines fixed v1 leading/trailing 16-byte guard patterns; initializes each pair after the accepted 16-byte descriptor is materialized; verifies both words at supported lexical exits and generic runtime-failure fallbacks; clears descriptors when their lexical lifetime completes; and routes leading/trailing mismatches to distinct non-returning `KERNEL32!ExitProcess` paths (196 / 197). A compiler-only corruption option is disabled by default and addresses only the selected local object's compiler-known guard offset.

`<image>.native-buffer-guards.json` records the profile, stable ownership/scope links, initialization/check/cleanup/fallback/corruption instruction ranges, failure-label offsets and source-input hashes. `Tools/Verify-A4C4NativeBufferGuardLifecycle.ps1` verifies those ranges against the final AMD64 PE .text/import table and the inherited C4.3 frame/unwind verification.

No payload read/write or initialization is enabled. The verifier confirms the descriptor LEA points to the exact planner payload start and that no payload load/store is emitted; it does not claim a payload access experiment. These software canaries do not provide memory isolation or universal overrun protection.

Parent C4 #245 remains OPEN / NOT QUALIFIED. C4.4 source presence and workflow success alone will not alter its disposition; exact-head Windows execution, actual fault-injection results, independent downloaded-artifact hashes, PE/machine-code inspection and aggregate C4 acceptance are required.
