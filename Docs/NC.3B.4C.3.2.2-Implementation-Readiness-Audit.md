# NC.3B.4C.3.2.2 — Implementation Readiness and Stop-Gate Audit

**Branch:** `nc/nc-3b-4c-3-2-2-os-mediated-transfer`
**Parent:** accepted C3.2.1 SHA `f13e39bbc45b272ff319cdba20853cae8811b5b2`.
**Disposition:** C3.2.2 implementation is authorized, but actual API invocation is STOPPED at the pre-invocation safety gate. This audit records concrete gaps in the inherited implementation; it does not claim C3.2.2 implementation or qualification.

## 1. Confirmed inherited facts

At the accepted C3.2.1 parent:

- `SharnouSehPersonality` is a native leaf returning `ExceptionContinueSearch` (`MOV EAX,1; RET`). The C3.1 observer profile changes it to `MOV EAX,1; INT3; RET`; neither version invokes `RtlUnwindEx`.
- `sh_seh_unwind_import_test()` is a compiler-emitted ABI/import probe. In the C3.2.1 profile it writes synthetic marker values into registers/stack slots, then emits the indirect IAT callsite for inspection only.
- The generated callsite sidecar explicitly sets `api_invocation_enabled=false` and `api_executed=false`.
- C3.2.1 proves the six-argument mapping for a compiler-owned function body whose stack delta is independently checked. Its call area is 48 bytes: 32-byte shadow space plus 16 bytes for stack arguments; the owner body RSP is proven 0 mod 16 before this reservation.
- C3.1 deterministically selects `CatchSiblingLow` as a scope handler. The EHANDLER owner is `PersonalityHandlerOwner`; the selector verifies `CatchSiblingLow` as a separately owned executable function and `.pdata` range.

These facts are consistent with C3.2.1's accepted scope: ABI and import evidence only. They do not establish an executable transfer.

## 2. Stop gate A — TargetIp continuation contract is not yet proven

Microsoft documents `RtlUnwindEx.TargetIp` as the continuation address of the unwind, and `TargetFrame` as the call frame that is the target of the unwind. The existing C3.2.1 evidence verifies that the selected `TargetIp` equals `ImageBase + HandlerBeginRva` and that this RVA belongs to one executable compiler-owned function. It does not independently prove the post-unwind stack/register state is a valid entry contract for that different function when the unwind target frame is the `PersonalityHandlerOwner` frame.

Required repair before invocation:

1. Define a compiler-owned, explicit transfer landing contract for the target frame. It must identify the exact continuation instruction (not merely an arbitrary executable function entry), owner function, expected RSP state, live volatile/nonvolatile register state, return/termination behavior, and all stack locations consumed by the landing code.
2. Bind the continuation to the exact target frame and same source/PE identity. Reject any target whose relationship to `TargetFrame` is only same-image or executable-range membership.
3. Prove the landing instruction is an instruction boundary in the final PE, outside its prologue/epilogue unless the relevant unwind semantics are explicitly modeled, and cannot enter UHANDLER/cleanup code.
4. Execute only the isolated child fixture after these properties are independently verified. A static marker export or a separately owned function record is not a substitute.

Until this contract is proven, `TargetIp` must be treated as a candidate, not as an authorized continuation. Do not call `RtlUnwindEx` with the C3.2.1 candidate solely because it passes the existing ownership check.

## 3. Stop gate B — C3.2.1's 48-byte call area cannot be transplanted into a raw callback leaf

C3.2.1 proves its 48-byte reservation from a compiler-owned function body with `RSP mod 16 = 0`. A Windows x64 function is entered with a return address on the stack; a raw callback leaf that makes a nested call cannot assume the compiler-owned helper body's alignment. Reusing a 0x30 reservation at callback entry without independently proving its prologue/alignment would leave the callsite misaligned.

Required repair before invocation:

- Choose exactly one architecture and prove it from final machine code: (a) a proper nonleaf compiler-owned helper reached via a controlled tail-transfer from the handler, with a legal prologue/epilogue and `.pdata`/`.xdata`; or (b) a direct callback routine whose own stack allocation, padding, argument placement, and unwindability are independently correct.
- In either design, prove live RCX/RDX/R8/R9 callback argument preservation before the shuffle; save callback R8 as argument 5 before overwriting R8; use `[RSP+0x20]` for `ContextRecord` and `[RSP+0x28]` for NULL `HistoryTable`; verify the actual callsite alignment from raw code and unwind metadata.
- Do not copy the synthetic C3.2.1 marker sequence into the live callback and do not mark it executable merely by toggling a Boolean flag.

Microsoft's x64 ABI documentation requires 16-byte stack alignment outside function prologs/epilogs (with the leaf-function exception) and requires unwind metadata for nonleaf functions that call or allocate stack. The C3.2.2 callback/helper must satisfy those requirements independently.

## 4. Stop gate C — Runtime invocation path is not implemented

The accepted compiler currently has no C3.2.2-specific invocation mode, no handler-to-transfer-helper dispatch, no transfer landing sentinel, and no parent supervisor that classifies an actual OS-mediated transfer. The only RtlUnwindEx path inherited from C3.0/C3.2.1 is import/ABI-probe generation and inspection.

Required source-level work:

1. Add a separately named opt-in C3.2.2 test profile. It must be impossible to enable through ordinary builds or the legacy C3.0/C3.2.1 modes.
2. Add a distinct native transfer handler path; preserve the accepted default personality and C3.1 observer bytes exactly.
3. Implement the compiler-owned callback/trampoline or helper and the live six-argument call using only the accepted Sharnou backend/linker.
4. Implement a dedicated, verified transfer landing marker and a disposable child-process supervisor.
5. Extend the raw-PE and evidence verifiers independently; reject invalid preconditions before the API call.

## 5. Required negative properties

Every failure below must be rejected before the API call: missing/stale callback, callback-ID mismatch, non-current frame, invalid/non-owned continuation, image arithmetic overflow, bad instruction boundary, target outside the target frame's continuation contract, stale/dereferenced callback pointer, wrong ContextRecord source, non-null HistoryTable, register/stack permutation, misaligned callsite, malformed IAT/callsite, duplicate invocation, cleanup/UHANDLER metadata, or any forbidden-feature flag.

Production dispatch, cleanup, exception-object lifecycle, CPUID and XGETBV stay disabled. No C3.3 or broader runtime claim follows from C3.2.2.

## 6. Acceptance sequencing

1. Close stop gates A and B in source, machine code, independent PE verifier, and schema-bound evidence.
2. Implement the single actual invocation in the isolated child test profile.
3. Demonstrate exact landing entry exactly once and correct supervisor classification on Windows Server 2025 AMD64.
4. Run the C3.2.1 inherited suites unchanged on the exact C3.2.2 candidate.
5. Pass push and PR workflows at the same exact source SHA, download/inspect both artifacts, and recompute ZIP/member SHA-256 hashes.
6. Only then accept C3.2.2 and authorize a separate C3.2.3 implementation.

## 7. Normative references checked

- Microsoft Learn — [RtlUnwindEx](https://learn.microsoft.com/windows/win32/api/winnt/nf-winnt-rtlunwindex): TargetFrame is the target call frame; TargetIp is the continuation address; the function does not return a value.
- Microsoft Learn — [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64?view=msvc-170): a language-specific handler can initiate an unwind; documents the PEXCEPTION_ROUTINE arguments and DISPATCHER_CONTEXT fields.
- Microsoft Learn — [x64 calling convention](https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention?view=msvc-170): stack alignment and nonleaf unwindability requirements.
- Microsoft Learn — [x64 stack usage](https://learn.microsoft.com/en-us/cpp/build/stack-usage?view=msvc-170): stack alignment, function-entry/stack-frame rules and frame-function requirements.

## 8. Status

- C3.2.1: ACCEPTED; preserve its exact source and evidence.
- C3.2.2: AUTHORIZED, IMPLEMENTATION INCOMPLETE, PRE-INVOCATION GATES OPEN.
- Actual `RtlUnwindEx` invocation: NOT IMPLEMENTED / NOT RUN.
- Production dispatch, cleanup, exception-object lifecycle, CPUID, XGETBV: DISABLED / OUT OF SCOPE.
- Default branch: MUST REMAIN UNCHANGED.
## 9. C3.2.2 internal execution gates (not separate authorized successors)

These work packages are strictly serial gates inside the already-authorized C3.2.2 scope. They do not create permission to implement a successor milestone.

### C3.2.2-A — Target-frame continuation and landing ABI
Freeze the continuation contract; add an independent verifier for instruction boundary, frame ownership, expected RSP/register state, return/termination behavior and absence of cleanup. No API invocation.

### C3.2.2-B — Native callback-to-helper ABI
Implement the distinct opt-in handler path and compiler-owned helper/trampoline. Prove preservation of the callback's live arguments, correct stack alignment, shadow/stack slots, import target, and legal unwind metadata from raw emitted bytes. No general dispatch.

### C3.2.2-C — One isolated OS-mediated transfer
Run one controlled RtlUnwindEx invocation in a disposable child, landing exactly once at the verified continuation sentinel. Parent supervision must classify success, crash, timeout, unexpected return, missing landing and duplicate landing. No cleanup or exception-object behavior.

### C3.2.2-D — Independent verification and exact-head qualification
Independently reparse the final PE, imports/IAT/callsite, landing contract and evidence. Preserve all C3.2.1 gates. Qualify push and pull-request on the same exact head, then download and hash-check both artifacts.

**Only after A–D are accepted is C3.2.2 complete.** C3.2.3 and C3.2.4 remain planning-only until then.