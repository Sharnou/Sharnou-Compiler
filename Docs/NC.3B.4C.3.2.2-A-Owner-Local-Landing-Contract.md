# NC.3B.4C.3.2.2-A — Owner-Local Landing Contract

**Parent:** accepted C3.2.1 source f13e39bbc45b272ff319cdba20853cae8811b5b2  
**Implementation branch:** nc/nc-3b-4c-3-2-2-os-mediated-transfer  
**Scope:** C3.2.2-A only. This document does not authorize callback-to-helper ABI implementation (B) or an OS-mediated transfer (C).

## Objective

Replace the C3.1 separate catch-function entry candidate with a compiler-emitted continuation block owned by the exact PersonalityHandlerOwner frame. The block is present in the final image as an opt-in static test profile, but normal execution branches around it. The address is recorded as the C3.2.2-A TargetIp candidate. No RtlUnwindEx call is enabled or executed.

## Emitted layout

At the end of the owner function's ordinary return-expression path, the compiler emits:

1. An unconditional E9 rel32 branch around the landing block to the common owner epilogue.
2. The owner-local landing instruction CC (INT3) at the recorded TargetIp offset.
3. sub rsp, 0x20 for the 32-byte Windows x64 shadow area.
4. A fixed 32-bit test value in ECX.
5. A direct E8 rel32 call to the exact selected CatchSiblingLow function entry.
6. add rsp, 0x20.
7. An unconditional E9 rel32 branch to the same owner epilogue used by normal execution.

The landing block is 24 bytes. The compiler rejects a block that intersects any serialized CATCH or CLEANUP protected interval. The separately-owned catch-function entry remains recorded separately and is never substituted for the continuation.

## Target-frame contract

The final static evidence binds the continuation to one compiler ownership-ledger record and exactly one final .pdata RUNTIME_FUNCTION entry for PersonalityHandlerOwner. Its raw .xdata record must be version 1 with EHANDLER-only flags, the approved personality RVA, and the recorded RBP frame register/offset. The independent verifier reparses the PE headers, sections, .pdata, .xdata, handler data, ownership ledger and link map.

The Windows C3.1 observer is reused in a distinct -C322A fixture. While the real EHANDLER callback is suspended, the harness captures the callback's live RDX EstablisherFrame and R9 DispatcherContext fields. It separately confirms that callback R8 is the PEXCEPTION_ROUTINE ContextRecord pointer and hashes that borrowed record without modifying it. DispatcherContext.ContextRecord is a second pointer; neither context-record register snapshot is equated with the current owner's EstablisherFrame. The PEXCEPTION_ROUTINE ContextRecord describes the original exception point, while DispatcherContext fields identify the function frame currently being processed. The live target-frame evidence requires:

- DispatcherContext.FunctionEntry equals the address of the exact owner .pdata RUNTIME_FUNCTION row (not the row's BeginAddress).
- DispatcherContext.EstablisherFrame equals the callback's live RDX argument and is 16-byte aligned.
- The final owner prologue is independently decoded: `push rbp`, `sub rsp, 0x1160` (4448 bytes), and `lea rbp, [rsp+0xF0]`. The matching UNWIND_INFO uses frame register RBP and offset 240, which means `RBP = RSP + 240` and the low fixed-allocation address is `RBP - 240`. Microsoft documents that, for an x64 function body with a frame pointer, `EstablisherFrame` is the value of that frame pointer; therefore the live `EstablisherFrame` is RBP, not `RBP - 240`.
- The original A design assumed landing-entry RSP would equal `EstablisherFrame` / RBP. The first Windows Server 2025 AMD64 C3.2.2-C live transfer disproved that assumption: at the exact owner-local TargetIp INT3, the observed RSP was exactly `EstablisherFrame - 0x20`, while RIP was TargetIp+1 and RAX held the requested return sentinel. The C3.2.2-C test had stopped at this mismatch before recording the full dispatcher counters; it did not yet pass the remainder of the landing/worker-exit protocol. The measured relation is now the candidate contract and must be requalified on fresh push and PR runs.
- With the measured continuation relation, the compiler-emitted landing block starts at RSP=`RBP-32`, then executes `sub rsp, 0x20` before calling `CatchSiblingLow`; that outgoing call area is `[RBP-64, RBP-32)`. The fixed allocation is `[RBP-240, RBP+4208)`. Therefore the 32-byte outgoing shadow area is wholly within the fixed allocation and 16-byte aligned. The owner frame pointer remains RBP; only the restored landing-entry RSP relation changes. The independent verifier binds the exact -32 byte bias and the -64/-32 shadow-area bounds. This is a Windows Server 2025 AMD64 observed runtime contract, not a claim of universal behavior across untested Windows builds or architectures.
- Both borrowed CONTEXT records are hashed before and after inspection and remain unchanged; their register contents are not misused as the owner-frame register state.

This is a live target-frame relationship proof, not evidence that the OS has transferred control to the landing block.

## Independent verifier and adversarial cases

Tests/Validate-NC3B4C322A-LandingContract.py independently validates final raw PE bytes and closed schemas for the static contract and live-frame evidence. It checks actual .pdata membership, the owner-local RVA, unwind flags and frame layout, handler data, exact landing and branch bytes, both relative call targets, protected-scope exclusion, instruction layout, stack alignment, evidence SHA-256 binding, and exact source SHA.

Its mutation corpus rejects altered TargetIp, wrong catch entry, prologue/epilogue destinations, forged ownership, stale hashes, enabled API/cleanup flags, live TargetFrame/EstablisherFrame substitutions, duplicate callback observations, changed landing opcodes, corrupt branch displacement, UHANDLER/CHAININFO flags, altered frame offsets, writable .text, cleanup overlap, and duplicate .pdata entries.

Tests/Test-NC3B4C322A-LandingContract.ps1 runs the Windows observer fixture and includes a compiler-level negative test: a mutated CLEANUP interval intersecting the landing block must fail before a candidate DLL is published.

## Qualification

.github/workflows/nc3b4c322a-windows-landing-contract.yml is the exact-head Windows Server 2025 AMD64 qualification path. It replays the inherited C2/C3.0/C3.1 prerequisite suite on the candidate SHA, runs the A-specific source and runtime-observer fixture, independently parses the final image, checks both evidence schemas and uploads the candidate PE and sidecars.

C3.2.2-A is not accepted until the push and pull-request runs pass on the same exact source SHA and the resulting artifacts are downloaded, inspected and hash-verified.

## Hard boundaries

- RtlUnwindEx import/marker may be inspected but its invocation remains disabled.
- No CONTEXT modification, SetThreadContext, RtlUnwindEx call, transfer, or catch landing execution.
- No cleanup, UHANDLER, exception-object lifecycle, CPUID or XGETBV implementation.
- C3.2.2-B cannot begin before A's exact-head Windows and independent-verifier acceptance.
- C3.2.2-C remains blocked until both A and B are accepted.

## Normative Windows references

- Microsoft Learn, [RtlVirtualUnwind2](https://learn.microsoft.com/en-us/windows/win32/devnotes/rtlvirtualunwind2): defines the x64 body `EstablisherFrame` as the frame-pointer value when the function has a frame pointer.
- Microsoft Learn, [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64?view=msvc-170): defines the frame-register offset as the scaled offset between RSP and the frame pointer, including that the frame pointer may point into the fixed stack allocation.
- Microsoft Learn, [RtlUnwind2](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwind2): describes `TargetFrame` as the unwind target call frame and `TargetIp` as the continuation address.
