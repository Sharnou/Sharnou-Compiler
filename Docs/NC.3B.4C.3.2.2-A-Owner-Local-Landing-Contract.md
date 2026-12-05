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

The Windows C3.1 observer is reused in a distinct -C322A fixture. While the real EHANDLER callback is suspended, the harness reads the live DispatcherContext and separately reads the AMD64 CONTEXT supplied in callback argument 3 (R8). The SDK DispatcherContext.ContextRecord is a second borrowed pointer and is validated and hashed independently; it is not substituted for callback argument R8. The frame/register contract is measured from the actual R8 ContextRecord. It requires:

- DispatcherContext.FunctionEntry identifies the exact owner runtime-function start.
- DispatcherContext.EstablisherFrame is 16-byte aligned.
- CONTEXT.Rsp is recorded from the callback R8 ContextRecord and checked against the exact emitted RaiseException call-site stack state.
- CONTEXT.Rbp - 240 equals the same EstablisherFrame, matching the raw UNWIND_INFO frame-register offset.
- The callback and dispatcher context snapshots remain unchanged.
- The selected C3.1 catch remains scope index 2 / CatchSiblingLow, and the callback still returns ExceptionContinueSearch.

This is a live target-frame relationship proof, not evidence that the OS has transferred control to the landing block.

## Independent verifier and adversarial cases

Tests/Validate-NC3B4C322A-LandingContract.py independently validates final raw PE bytes and closed schemas for the static contract and live-frame evidence. It checks actual .pdata membership, the owner-local RVA, unwind flags and frame layout, handler data, exact landing and branch bytes, both relative call targets, protected-scope exclusion, instruction layout, stack alignment, evidence SHA-256 binding, and exact source SHA.

Its mutation corpus rejects altered TargetIp, wrong catch entry, prologue/epilogue destinations, forged ownership, stale hashes, enabled API/cleanup flags, live frame/RSP substitutions, duplicate callback observations, changed landing opcodes, corrupt branch displacement, UHANDLER/CHAININFO flags, altered frame offsets, writable .text, cleanup overlap, and duplicate .pdata entries.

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
