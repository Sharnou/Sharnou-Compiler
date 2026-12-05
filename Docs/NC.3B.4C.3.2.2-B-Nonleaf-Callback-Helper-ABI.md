# NC.3B.4C.3.2.2-B — Native callback-to-helper ABI

**Status:** B.1 pointer ABI implementation candidate present; full B implementation incomplete; exact-head final qualification pending  
**A prerequisite:** C3.2.2-A qualified candidate `b832901842269240d193aaad69817c164109a597`. Its implementation PR #201 remains open/draft/unmerged.  
**Branch:** `nc/nc-3b-4c-3-2-2b-nonleaf-callback-helper-abi`  
**Scope:** B only. The repository's frozen C3.2.2 readiness audit and A contract are normative for this milestone. This specification supersedes the earlier draft interpretation that described a generic helper returning ContinueSearch.

## B.1 implementation progress

The distinct Pointer parameter type is implemented as a candidate in `Stage0/SharnouCompiler.ps1`. The source type `pointer` maps to a 64-bit `Pointer` distinct from 32-bit `Integer` and the existing two-slot `String` type. Pointer parameters home full qwords, pointer locals retain qwords, and calls marshal one full-width value into one GP argument slot. The bounded pointer producer/equality intrinsics and an explicit test-only high-half probe are described in [B.1 Pointer Parameter ABI](NC.3B.4C.3.2.2-B.1-Pointer-Parameter-ABI.md).

The initial B.1 fixture is `Tests/Test-NC3B4C322B1PointerAbi.ps1`; the qualification workflow is `.github/workflows/nc3b4c322b1-pointer-abi.yml`. Existing String ABI (11/11) and Stage 7A Integer/control-flow (23/23) regressions are run by the same workflow. B.1 is a submilestone only: it does not satisfy or waive any callback/helper, independent raw-PE verifier, unwind, observer-dispatch or aggregate B acceptance requirement. Treat B.1 as accepted only after the complete 13-case report and both Windows runs on the same final SHA are inspected and hash-bound.

## 1. Objective and architecture

Implement a distinct, compiler-owned **nonleaf PEXCEPTION_ROUTINE callback** and callback-to-helper path. The callback must be entered by the real Windows exception dispatcher in the existing disposable observer fixture. It must home and preserve all four live callback arguments, then call a compiler-owned helper that constructs and records the six-argument `RtlUnwindEx` call ABI.

**The RtlUnwindEx callsite remains quarantined and non-executed in B.** This milestone proves the real callback/helper ABI and the callsite's final machine-code/stack/import correctness. It does not execute the call.

The existing C1/C2/C3.1 observer personality leaf and default personality must remain byte-for-byte unchanged. Do not bolt a stack-adjusting CALL onto the six-byte C1 leaf. The new callback is a separate normal Sharnou-owned nonleaf function with its own `.pdata` / `.xdata`.

## 2. Callback ABI

Exact Windows x64 callback signature:

```c
EXCEPTION_DISPOSITION SharnouSehPersonalityNonleaf(
    PEXCEPTION_RECORD ExceptionRecord,   // RCX
    ULONG64 EstablisherFrame,             // RDX
    PCONTEXT ContextRecord,               // R8
    PDISPATCHER_CONTEXT DispatcherContext // R9
);
```

Requirements:
- Introduce/use a compiler-supported pointer-width parameter representation that is distinct from signed/unsigned 32-bit Integer and from the existing two-register string ABI. Reject truncation, sign extension, pointer/integer aliasing and unsupported conversions.
- Home the four incoming 64-bit values without permutation. The helper must receive the original callback values, including the original R8 ContextRecord pointer, not a DispatcherContext.ContextRecord substitution.
- Callback and helper must use legal Windows x64 prologues/epilogues, 16-byte pre-CALL alignment, the complete 32-byte shadow area, and preserve nonvolatile registers.
- Every nonleaf function must have exactly one correct ownership-ledger record and one matching `.pdata` / `.xdata` runtime-function record. Independently decode UNWIND_INFO and verify prologue code offsets, frame register, allocation, epilogue and function range.

## 3. Helper callsite contract — inspection only

The compiler-owned helper stages the following exact six arguments for the quarantined `RtlUnwindEx` call:

| Location | Value |
|---|---|
| RCX | callback argument 2: EstablisherFrame (TargetFrame) |
| RDX | RIP-relative address of C3.2.2-A owner-local landing label (TargetIp) |
| R8 | callback argument 1: ExceptionRecord |
| R9 | fixed 64-bit test ReturnValue |
| [RSP+0x20] | callback argument 3: original ContextRecord |
| [RSP+0x28] | NULL HistoryTable |

The helper call frame must reserve 32 bytes of shadow space plus 16 bytes of stack arguments (48 bytes total), with pre-CALL RSP mod 16 = 0. This alignment must be derived from the actual callback/helper prologues and decoded final instructions, not inferred from source declarations or a hard-coded Boolean.

The helper must record/capture all six staged values through a test-only observation path while the observer breakpoint is active. The actual indirect `FF 15 disp32` instruction to the RtlUnwindEx IAT slot must be present, bound to the exact owner and import table, but unreachable/quarantined during B. Evidence must state `api_invocation_enabled=false` and `api_executed=false`.

## 4. Compiler implementation

- Add a dedicated B-only opt-in profile, restricted to DynamicLibrary, requiring the accepted C3.2.2-A fixture prerequisites. Reject incompatible C3.2.1 static-probe mode and all ambiguous profile combinations.
- Implement pointer-width parameter typing, argument homing, stack-slot loads/stores and call argument staging using existing Sharnou compiler/backend paths. Do not use a host compiler, assembler, handwritten PE patch, or external linker.
- Emit a separate nonleaf callback and helper as compiler-owned functions. Preserve the C1 leaf bytes and default/no-opt-in image.
- Extend the function ownership ledger, code-range/link map, relocation/callsite records and UNWIND_INFO encoder/serializer for the new functions.
- Emit the helper's exact six-argument RtlUnwindEx callsite as a quarantined probe. The generated control flow must prove the call is not reachable in B; no runtime invocation flag may enable it.
- Generate a closed versioned B manifest and evidence report binding source SHA, final PE SHA, callback/helper function IDs, RVAs, instruction bytes, stack derivation, unwind records, IAT target, staged argument values, and disabled safety flags.

## 5. Independent verification

Build an independent verifier that does not import or reuse the compiler emitter's instruction/UNWIND_INFO construction logic. It must parse the final raw PE32+ image, exports, section permissions, relocations, `.pdata`, `.xdata`, ownership ledger, callsite manifest and evidence.

It must decode the callback/helper instructions and prove:
- all four incoming pointer values are preserved at the callback/helper boundary;
- no pointer is truncated or substituted;
- exact helper target and call instruction;
- pre-CALL alignment and all 48 bytes of caller call area;
- stack arguments at +0x20 and +0x28;
- balanced stack restoration and nonvolatile preservation;
- correct UNWIND_INFO coverage and code offsets for every nonleaf;
- the RtlUnwindEx IAT resolution and quarantined/unreachable callsite;
- unchanged C1/default-profile bytes and inherited A static/live-frame binding.

Adversarial tests must reject wrong argument registers, 32-bit pointer stores, swapped/substituted ContextRecord, bad stack offsets, missing shadow/argument space, misalignment, stack imbalance, invalid call displacement/IAT slot, duplicate or missing .pdata rows, malformed unwind operations, stale hashes, reachable RtlUnwindEx call, altered C1 bytes, and any enabled transfer/cleanup/exception-object/CPUID/XGETBV flag.

## 6. Windows runtime qualification

On Windows Server 2025 AMD64, execute the actual RaiseException observer fixture in a disposable child. Windows must enter the new nonleaf callback. While the observer breakpoint is active:
- capture and verify the four live callback arguments;
- prove helper argument homing and all six RtlUnwindEx argument values;
- verify callback/helper stack alignment and stack-space boundaries;
- prove the callback returns ContinueSearch as required by the observer fixture;
- prove the quarantined RtlUnwindEx call instruction was not executed;
- prove borrowed EXCEPTION_RECORD, CONTEXT and DISPATCHER_CONTEXT data were not modified.

Parent supervision must classify unexpected child exit, timeout and missing/duplicate callback observation. This is ABI observation only, not transfer qualification.

## 7. Exact-head acceptance

Both Windows Server 2025 AMD64 push and pull-request workflows must pass on the same exact source SHA with zero failed or skipped required steps. The qualification run must preserve and replay all accepted C3.2.1 and C3.2.2-A predecessor checks.

Download both evidence archives. Inspect every report and final PE; independently rerun the raw-PE verifier; recompute archive and relevant member SHA-256 values; confirm source SHA, workflow SHA, final PE SHA and artifact inventory agree. A green badge alone is insufficient.

B remains unaccepted until all implementation, independent verification, Windows callback/helper runtime, same-head push/PR qualification and artifact inspection requirements pass.

## 8. Hard safety boundary

Throughout B, the following remain **DISABLED / NOT RUN**:
- `RtlUnwindEx` invocation;
- modification of either borrowed `CONTEXT`;
- OS-mediated control transfer or catch landing execution;
- catch handler execution as a transfer target, cleanup or UHANDLER execution;
- exception-object lifecycle, rethrow or nested/collided unwind;
- `RaiseException` is used only for the already-qualified observer fixture and is not expanded into new production dispatch behavior;
- CPUID and XGETBV.

C3.2.2-C remains blocked until B is accepted. No source, workflow or test in B may invoke `RtlUnwindEx` or enable its callsite.

## 9. Successor

Only after B is independently accepted may C3.2.2-C be separately authorized to implement one isolated OS-mediated transfer in a disposable child. This document does not authorize C.
