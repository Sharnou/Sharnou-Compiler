# NC.3B.4C.3.2.1 — Transfer Preconditions and Windows x64 ABI Contract

**Status:** AUTHORIZED TO IMPLEMENT. The source changes in this milestone are an ABI-precondition probe and evidence harness only. Windows qualification and acceptance are separate gates.

## Parent and source boundary

- C3.1 accepted source/workflow head: \`5a7bf45c601f0f3895942fa6adc0bb8d671fb774\`.
- C3.0 accepted head: \`db0732c287f7739007eaa447ae27bef44b52fe9f\`.
- C2C qualified ancestor: \`2035d416bc5997175ad9a6f126fd1832d0db5dd9\`.
- Implement on \`nc/nc-3b-4c-3-2-os-mediated-catch-transfer\`; do not alter qualified C3.0/C3.1 heads or default branch.

## ABI contract decision: callback ContextRecord is R8

The Win64 \`PEXCEPTION_ROUTINE\` prototype is:

\`\`\`cpp
EXCEPTION_DISPOSITION PEXCEPTION_ROUTINE(
    PEXCEPTION_RECORD ExceptionRecord,
    ULONG64 EstablisherFrame,
    PCONTEXT ContextRecord,
    PDISPATCHER_CONTEXT DispatcherContext
);
\`\`\`

The third handler argument is the formal \`ContextRecord\` parameter and arrives in R8. \`DISPATCHER_CONTEXT.ContextRecord\` is a separate dispatcher-owned field. C3.1 observed and validated the two pointers independently; pointer equality is not a contract. Therefore the fifth \`RtlUnwindEx\` argument for the future C3.2.2 call is the exact current callback R8 \`PCONTEXT ContextRecord\`, not a substituted dispatcher field. C3.2.1 records and hashes both without equating them.

Normative references:
- Microsoft Learn, [x64 exception handling — Language-specific handler and DISPATCHER_CONTEXT](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64?view=msvc-170).
- Microsoft Learn, [RtlUnwindEx](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwindex).

## Required proof

1. Rerun the C3.1 real Windows EHANDLER callback on this exact source SHA. Capture the actual callback arguments while the callback is suspended at the existing INT3 observation point.
2. Bind the selected C3.1 candidate to the same callback invocation. Prove \`TargetFrame == EstablisherFrame\` and \`TargetIp == ImageBase + HandlerBeginRva\`, with checked 64-bit arithmetic and C3.1's unique executable function ownership proof.
3. Snapshot the current borrowed \`EXCEPTION_RECORD\` prefix while suspended and hash it. Record R8 \`ContextRecord\` and \`DispatcherContext.ContextRecord\` independently; verify both context snapshots remain unchanged. No OS-owned pointer may be dereferenced after the callback resumes.
4. Add an opt-in compiler mode that emits a separate static marker DLL. Its actual machine code must place arguments 1–4 in RCX/RDX/R8/R9; arguments 5 and 6 at \`[RSP+0x20]\` and \`[RSP+0x28]\`; reserve 32-byte shadow space plus 16 bytes of stack arguments (48 bytes total, with no extra padding because the compiler-owned function body is already 16-byte aligned); and use a fixed 64-bit \`ReturnValue\` marker with null \`HistoryTable\`.
5. Parse the marker PE's actual import directory, ILT/IAT, callsite displacement and instruction bytes. The final image must contain only \`KERNEL32.dll!RaiseException\` and \`KERNEL32.dll!RtlUnwindEx\` and the indirect call must target the parsed final IAT slot.
6. Load the marker DLL without invoking its owner export. Verify the relocated IAT slot equals the live Kernel32 \`RtlUnwindEx\` export in PowerShell and again in the independent Python verifier.
7. Reject at least 25 separately identified adversarial mutations: missing/stale candidate, callback-ID mismatch, frame/IP errors, arithmetic/image/ownership failures, borrowed pointer lifetime/provenance failures, sentinel/HistoryTable errors, import/IAT/callsite errors, ABI permutation/stack-offset errors, and any attempt to enable forbidden operations.
8. Emit a closed schema-bound report containing exact source/workflow and ancestor SHAs, PE/report/sidecar hashes, callback values/provenance, argument mapping, mutation dispositions and disabled-feature flags. The independent validator must recompute raw PE and evidence bindings.

## Fixed argument map for the future C3.2.2 call

| Parameter | Windows x64 location | Source/value |
|---|---|---|
| TargetFrame | RCX | Current callback's validated EstablisherFrame |
| TargetIp | RDX | Exact validated owned handler function entry |
| ExceptionRecord | R8 | Current callback's borrowed ExceptionRecord |
| ReturnValue | R9 | Fixed opaque 64-bit test sentinel |
| ContextRecord | [RSP+0x20] | Current callback's third argument, R8 / PCONTEXT |
| HistoryTable | [RSP+0x28] | NULL |

The marker DLL's values are static disjoint sentinels used only to prove emitted instruction/slot mapping. They are not live runtime pointers and must never be executed.


## ABI register-shuffle proof

The static marker image models the actual Win64 `PEXCEPTION_ROUTINE` inbound register values and proves the argument shuffle in raw machine code, not by trusting a descriptive sidecar:

- Inbound `RCX` is the callback's `ExceptionRecord` pointer.
- Inbound `RDX` is `EstablisherFrame`, the source for `TargetFrame`.
- Inbound `R8` is the callback's `ContextRecord`, which must be saved to `[RSP+0x20]` before R8 is overwritten.
- The staging code copies inbound R8 to argument 5, copies inbound RCX to outgoing R8 (argument 3), and copies inbound RDX to outgoing RCX (argument 1).
- Only then does it load the target-IP marker into outgoing RDX, the fixed ReturnValue sentinel into R9, and NULL into `[RSP+0x28]`.

The independent verifier hashes the marker function's raw prologue bytes and recomputes the owner stack delta: Win64 function entry RSP is 8 mod 16; the compiler prologue delta is 8 mod 16; therefore function-body RSP is 0 mod 16. The 48-byte (0x30) shadow-space and stack-argument reservation is a multiple of 16, so the indirect call is made with RSP still 0 mod 16. The marker image has zero additional alignment padding. The independent verifier checks the emitted bytes for `mov [rsp+20h],r8`, `mov r8,rcx`, and `mov rcx,rdx` and checks the surrounding incoming/outgoing markers. This demonstrates preservation of callback-supplied arguments before the API argument shuffle. The marker image is loaded only for IAT inspection; its owner export/callsite is never executed.

## Hard stop

C3.2.1 does **not** invoke \`RtlUnwindEx\` or another unwind API; mutate \`CONTEXT\`; set RIP/RSP; call \`SetThreadContext\`; transfer to catch code; run UHANDLER cleanup; allocate/manage/rethrow exception objects; enable production dispatch; or execute CPUID/XGETBV. The C3.1 callback still returns \`ExceptionContinueSearch\`.

C3.2.2 is blocked until C3.2.1 independently passes Windows Server 2025 AMD64 push and pull_request qualification on the same final source SHA, both artifacts are downloaded/inspected/SHA-256-verified, and explicit acceptance is recorded. C3.3 remains blocked until the entire C3.2 sequence passes.


## CI ancestry verification

The Windows qualification workflow checks the accepted C3.1 SHA as an ancestor of the candidate. Its checkout uses `fetch-depth: 0`; a depth-one checkout cannot resolve the predecessor object and must fail rather than silently skip the ancestry check.
