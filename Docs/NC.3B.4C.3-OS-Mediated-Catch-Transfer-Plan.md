# NC.3B.4C.3 — OS-mediated catch-target selection and unwind transfer

**Status:** C3.0 API/import admission candidate is implemented; latest SDK declaration-variant correction is under exact-head Windows requalification. No API invocation, catch selection, catch transfer, cleanup or production dispatch is authorized.  
**Exact qualified parent:** C2C `2035d416bc5997175ad9a6f126fd1832d0db5dd9`.  
**Branch:** `nc/nc-3b-4c-3-os-mediated-catch-unwind` (created directly from the C2C exact-head-qualified commit; contains the C3.0 test, schema, independent validator and Windows workflow).  
**Aggregate tracking:** [Issue #174](https://github.com/Sharnou/Sharnou-Compiler/issues/174).  
**Subgates:** [C3.0 API/import admission #190](https://github.com/Sharnou/Sharnou-Compiler/issues/190), [C3.1 scope selection #191](https://github.com/Sharnou/Sharnou-Compiler/issues/191), [C3.2 OS transfer #192](https://github.com/Sharnou/Sharnou-Compiler/issues/192), [C3.3 Windows qualification #193](https://github.com/Sharnou/Sharnou-Compiler/issues/193).

## 1. Qualified foundation

C2A, C2B.1, C2B.2 and C2C have independently passed exact-head Windows Server 2025 AMD64 qualification. C2C's identical-head push and pull-request runs each passed 36/36 steps with zero failures/skips, 15 PASS / 0 FAIL evidence and independently schema-validated artifacts. C2C proves the OS enters the actual Sharnou EHANDLER at `LoadedImageBase + independently parsed HandlerRVA`, executes the leaf's `MOV EAX,1` and `RET`, and returns to the saved Windows dispatcher continuation. The original `RaiseException` events are forwarded as `DBG_EXCEPTION_NOT_HANDLED`.

C3 begins only after that entry proof. It adds the next behavior: select a valid catch in the active frame and ask Windows to perform the nonlocal unwind/transfer. It must not emulate that behavior with manual `CONTEXT.Rip` rewriting, manual RSP adjustment, `longjmp`, a custom stack walker or skipped frames.

## 2. Normative API authority and import-table rule

### Candidate: `RtlUnwindEx`

Microsoft Learn documents `RtlUnwindEx` as initiating an unwind of procedure call frames. Its published signature is:

```c
NTSYSAPI VOID RtlUnwindEx(
    PVOID TargetFrame,
    PVOID TargetIp,
    PEXCEPTION_RECORD ExceptionRecord,
    PVOID ReturnValue,
    PCONTEXT ContextRecord,
    PUNWIND_HISTORY_TABLE HistoryTable
);
```

The documented parameters mean:

- `TargetFrame`: target call frame; NULL means exit unwind.
- `TargetIp`: continuation address after unwind; ignored for NULL TargetFrame.
- `ExceptionRecord`: exception record describing the reason for the unwind.
- `ReturnValue`: value installed in the integer function return register before continuation.
- `ContextRecord`: CONTEXT that stores machine context during the unwind operation.
- `HistoryTable`: optional processor-specific unwind history table.

The Microsoft Learn requirements table lists `winnt.h`, `Kernel32.lib`, and `Kernel32.dll`. The corresponding `RtlUnwind` reference lists the same library/DLL but exposes a smaller four-parameter interface. References:

- [Microsoft Learn — RtlUnwindEx](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwindex)
- [Microsoft Learn — RtlUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwind)
- [Microsoft Learn — x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64)
- [Microsoft Learn — API-set loader operation](https://learn.microsoft.com/en-us/windows/win32/apiindex/api-set-loader-operation)

**Important:** these pages establish a documented candidate API surface, not the binary's actual import. The actual final PE import directory, exact named thunk and live loader-resolved IAT target are the acceptance authority. The `NTSYSAPI` token or an apparent source declaration must not be used to infer the DLL to import. Do not import `ntdll.dll` directly. Do not silently accept an API-set contract, ordinal, forwarder name, alternate DLL or second import implementation unless a new reviewed decision explicitly authorizes it.

`RtlUnwindEx` is the preferred candidate because its documented `ContextRecord` parameter can be supplied from the callback's documented `PCONTEXT` argument without inventing or retaining a private dispatcher-context layout. C3.0 must still compare the exact Windows SDK declaration and `RtlUnwind` alternative. The choice is not frozen until the exact SDK/header and PE/runtime evidence pass.

## 2A. C3.0 implementation candidate

The candidate is specified in [NC.3B.4C.3.0 — Windows SDK and RtlUnwindEx import admission](NC.3B.4C.3.0-RtlUnwindEx-SDK-and-Import-Admission.md). It adds the opt-in compiler test intrinsic `sh_seh_unwind_import_test()`, a two-thunk test-only `KERNEL32.dll` import profile, exact raw PE / callsite inspection, a Windows-loader-backed `NativeLibrary.Load` + `NativeLibrary.GetExport` IAT comparison, C2B.1/default-profile preservation checks, an adversarial import-mutation corpus, and a closed JSON evidence contract.

The new exact-head workflow is `.github/workflows/nc3b4c3-windows-api-import-admission.yml`; it is based on the C2C Windows workflow, targets PR base `nc/nc-3b-4c-2c-windows-handler-entry-int3`, and pushes from this C3 branch. Its C3.0 stage does not execute `RtlUnwindEx`. C3.0 remains NOT QUALIFIED until the final push and pull-request workflows pass on the identical source SHA and both evidence artifacts are inspected and hash-bound.

## 3. Sequential implementation gates

### C3.0 — SDK declaration and PE import admission (#190)

Inspect the exact Windows SDK installed on the Windows Server 2025 AMD64 runner. Record SDK version, header include path, `winnt.h` SHA-256, every repeated declaration occurrence, the exact canonical declaration and only the two permitted sixth-parameter pointer spellings. Independently validate the normalized canonical signature hash. Extend the test-only DynamicLibrary emitter for a compiler-owned `RtlUnwindEx` import and callsite. Build the final image on Windows; independently parse Import Directory, descriptor, ILT, IAT, hint/name entries, null terminators, section bounds and permissions. Load the image, resolve `Kernel32!RtlUnwindEx` using the Windows loader and prove that the relocated IAT slot equals that export address. Reject all extra, malformed, ordinal, duplicate, wrong-DLL and direct-NTDLL imports. This stage does **not** call `RtlUnwindEx`.

The C3 test DLL keeps the already-qualified `KERNEL32.dll!RaiseException` transport and the actual EHANDLER/HandlerRVA registration. Its import profile is a distinct, closed two-symbol test profile; C2B.1's one-symbol verifier and baseline remain unchanged. The installed `winnt.h` contains repeated `RtlUnwindEx` declarations; C3.0's corrected parser captures each occurrence and permits only the documented `PUNWIND_HISTORY_TABLE HistoryTable` signature or the ABI-equivalent `PVOID HistoryTable` pointer spelling for the sixth argument. It requires the typed documented form to be present, pins the other five arguments exactly, records variant counts and validates the canonical typed signature hash independently. No other parameter/type variance is admitted.

### C3.1 — deterministic active-frame catch selection (#191)

Parse and validate only the current owner's `SHAR_EH_DATA_V1` map. Apply half-open protected ranges, lexical parent/depth and deterministic sibling ordering. For a catch in the current function, use the actual `EstablisherFrame` supplied to the current EHANDLER callback as the candidate `TargetFrame`. Do not invent an outer frame from stack scanning. If the current frame has no eligible catch, return `ExceptionContinueSearch`; Windows then calls the outer frame personality naturally.

### C3.2 — actual OS-mediated transfer (#192)

After C3.0 and C3.1 pass, invoke the admitted API from the personality path with a validated active-frame target, catch-entry RVA, borrowed `ExceptionRecord` and `ContextRecord`, and a fixed C3 test return sentinel. A test catch-entry stub records the transferred control address, stack pointer, return sentinel and nonvolatile state. The API is non-returning on a valid transfer; if it returns unexpectedly, fail closed. Do not modify the saved dispatcher context to imitate a transfer.

### C3.3 — end-to-end Windows qualification (#193)

Test a no-target unhandled case, same-frame catch, inner-no-match / outer-catch nested frame search, exact target frame/IP, register/stack ABI, child termination and parent survival. Include malformed-target and import-mutation negatives. Require push and pull-request Windows Server 2025 AMD64 workflows on the same exact head; all predecessor steps pass with no skips; both closed evidence artifacts are downloaded, schema-validated, independently inspected and SHA-256-bound.

## 4. C3 transfer contract

The selected catch must be in the same loaded image, in an executable/read-only code section, inside the compiler-owned target function range, and associated with the exact function/scope record that selected it. All RVA + image-base arithmetic is checked with 64-bit intermediates before narrowing. `TargetFrame` must be the current callback's actual active `EstablisherFrame`; `TargetIp` must be the exact validated catch entry. ExceptionRecord and ContextRecord are borrowed callback inputs: use synchronously, never persist them or dereference them after the callback lifetime. The history table remains NULL unless the exact SDK/runtime evidence establishes a requirement.

C3 uses only a fixed integer test sentinel for `ReturnValue`; it does not allocate or own production exception objects. The catch-entry fixture records the sentinel and returns normally to the harness. The selected target is the current active frame in the personality that selects it; outer fallback comes from native Windows search, not manual frame enumeration.

## 5. Explicit boundaries

C3 does not enable UHANDLER records or execute cleanup. C4 owns cleanup exactly-once ordering. 4D owns exception-object allocation, reference counting, catch lifetime, rethrow and release. 4E owns typed catches and nested scope semantics. 4F owns cross-module propagation. 4G owns security/adversarial/stress acceptance and integration of the frozen 83-case baseline.

No C3 stage may enable CPUID/XGETBV, merge a PR, promote the default branch, or release a compiler/runtime. Every subgate independently passes exact-head Windows push and PR qualification before its successor is accepted.

## Current engineering status — 2026-12-05 — C3.0 accepted; C3.1 authorized

C3.0 (#190) is COMPLETE / EXACT-HEAD WINDOWS-QUALIFIED on source/workflow SHA `db0732c287f7739007eaa447ae27bef44b52fe9`, directly based on qualified C2C parent `2035d416bc5997175ad9a6f126fd1832d0db5dd9`.

Exact-head Windows Server 2025 AMD64 push run [47527833733](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527833733) and pull_request run [47527838882](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527838882) both completed SUCCESS with 40/40 successful steps, zero failures and zero skips. Both downloaded evidence archives were independently inspected; each closed-schema report validates, binds the same exact head, and records 47 PASS / 0 FAIL plus 27 malformed-import rejection cases.

- Push artifact #15935991779: ZIP SHA-256 `15709394754a0ff5eeb1c43bfd60e09957353fc82d9c87062759b45d47251408`; embedded evidence SHA-256 `df528d2e7c2b5fbf39bf6b8a0fb90ad6c5ea1298e84d0d0a7de0cc11498a2aaa`.
- PR artifact #15935802235: ZIP SHA-256 `527af3dc46e2420e4807531e57568ba381e46cfeb1273f7e26a8900582ca98cb`; embedded evidence SHA-256 `75fa8fad2a44fe15ac869d822879ee33888e7e916477f3165a60b764a490a19c`.
- Final PE SHA-256: `bca9d8cab297d22261854c9e0f34627003a4571b900beefe33d55d200c23298c`.
- Windows SDK: `10.0.26100.0`; winnt.h SHA-256: `797b974b2c95697bcb28a4c1d7ca33d9b0be602b4e0b28118fb1edf770d82d21`.
- Raw PE: exactly one `KERNEL32.dll` descriptor and exactly the named imports `RaiseException` and `RtlUnwindEx`; import directory 40 bytes; IAT directory 24 bytes; matching ILT/IAT entries and terminators; writable/non-executable `.idata`. Live loaded IAT slots equal the corresponding Kernel32 `GetProcAddress` exports. The C2B.1 one-import profile and default no-opt-in import-free deterministic DLL remain preserved.

C3.0 did **not** invoke `RtlUnwindEx`, select a catch, mutate `CONTEXT`, transfer control, execute cleanup, or enable CPUID/XGETBV. This is API/import admission only.

**Next executable target: C3.1 (#191)**, authorized on the implementation branch `nc/nc-3b-4c-3-1-catch-scope-selection`, whose base is the exact qualified C3.0 head above. C3.1 may implement only deterministic, side-effect-free `SHAR_EH_DATA_V1` catch-scope selection/validation for the current personality frame using the callback's actual `EstablisherFrame`. It must not invoke `RtlUnwindEx`, mutate `CONTEXT`, execute catch code, transfer control, run cleanup, own an exception object, or execute CPUID/XGETBV. No local match returns `ExceptionContinueSearch`; Windows, not a Sharnou stack scan, searches outer frames.

C3.2 (#192) remains blocked until C3.1 independently passes same-final-SHA Windows push/PR qualification with no required skips and inspected/hash-bound artifacts. C3.3 (#193), C4 and 4D–4G remain sequentially gated. C3.0 PR #190 remains OPEN / DRAFT / UNMERGED; no merge/default-branch promotion/release occurred.
