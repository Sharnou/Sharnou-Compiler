# NC.3B.4C.2B.2 — Windows RaiseException execution and debugger observation

**Status:** implementation candidate; exact-head Windows qualification required.  
**Parent:** C2B.1 exact-head-qualified head `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`.  
**Successor:** C2C [issue #173], only after both C2B.1 and C2B.2 independently pass their push and pull-request Windows workflows.

## Objective

Execute the actual C2B.1-generated DLL on native Windows AMD64. The test must prove that the Windows loader resolves the generated `KERNEL32.dll!RaiseException` IAT slot, call the exported two-String `PersonalityHandlerOwner` function that contains the inline Sharnou intrinsic, observe the original first-chance `EXCEPTION_DEBUG_EVENT`, and forward that exact event to Windows. The parent harness must survive the expected noncontinuable exception and child termination.

This gate deliberately stops before claiming that Windows entered Sharnou's EHANDLER personality. That requires the distinct C2C HandlerRVA + test-only INT3 qualification.

## Exact image and source binding

The workflow first executes the C2B.1 generator and raw-PE verifier on the current exact source/workflow head. C2B.2 consumes only:

- `Build/NC3B/SEH4C2B1/RaiseExceptionOwner.dll`;
- the matching `c2b1-raiseexception-emitter-evidence.json`;
- the final image SHA-256 recorded by that C2B.1 evidence;
- the single raw PE import descriptor for `KERNEL32.dll!RaiseException`;
- the exact IAT RVA obtained from the raw import descriptor and IAT data directory.

The test rejects a C2B.1 report whose source or workflow commit differs from the current checkout, whose image hash differs, or whose import identity/layout is not the C2B.1 single-import profile. It independently checks the fixed `.idata` section profile, one descriptor, ILT/IAT mirror, zero-hint `RaiseException` import-by-name record, and the corresponding data-directory RVAs. It does not synthesize a substitute RaiseException call in the host process.

## Windows execution and debugger protocol

The parent records its own PID and creates two isolated child PowerShell processes with `CreateProcessW` and `DEBUG_ONLY_THIS_PROCESS`. The child marker records the `PersonalityHandlerOwner` export address and the harness independently proves that this address lies inside the loaded image's `SizeOfImage` range:

1. A loader-only control loads the exact DLL, resolves `PersonalityHandlerOwner`, compares the live IAT slot against `GetProcAddress(GetModuleHandleW("kernel32.dll"), "RaiseException")`, writes a marker, and exits normally without calling the owner.
2. The execution child performs the same load and IAT checks, writes its child PID/module/IAT marker, then invokes the actual exported `PersonalityHandlerOwner` using the repository's four-slot ABI (`pointer, length, pointer, length`). Its in-frame compiler intrinsic calls the imported RaiseException thunk.

The parent receives events only for that new child process. It uses `WaitForDebugEvent`, `ContinueDebugEvent`, and `ReadProcessMemory`; it does not attach to unrelated processes, launch an external debugger, invoke a VEH, or call RaiseException from the parent.

The raising child does not call the export through a managed .NET delegate. It creates a suspended native worker thread with `CreateThread` and a fixed, test-only 24-byte x64 leaf tail-call adapter. The adapter reads the four argument slots and owner function pointer from a child-local call specification, then tail-jumps directly to the loaded `PersonalityHandlerOwner` export. It preserves `RSP`, does not allocate a frame, and does not modify nonvolatile registers; consequently there is no synthetic adapter frame without `.pdata`/UNWIND_INFO for Windows to traverse. The target owner's real compiler-emitted unwind metadata remains the frame record used by Windows. The small adapter is allocated RW, populated, changed to RX, and instruction-cache-flushed before the worker is resumed. Its exact bytes are SHA-256-pinned in the evidence schema (`f656696842c9f5b88394e1b0c2e49cb7f753e04baf6a7d81fdc4f813fd6b7251`). The worker thread ID must match the first- and last-chance event thread IDs. The adapter exists only in the test child; it is not emitted into the compiler or DLL.

The test reads the public Windows SDK x64 `DEBUG_EVENT`, `EXCEPTION_DEBUG_INFO`, and `EXCEPTION_RECORD64` layout. The 64-bit `DEBUG_EVENT` buffer is 176 bytes; its aligned union begins at offset 16; the 152-byte `EXCEPTION_RECORD64` is followed by `dwFirstChance` at offset 168. The code reads only the documented fields: event code/process/thread IDs; exception code, flags, address, parameter count and ULONG_PTR information; first/last-chance indicator; DLL image base; and child exit code. No undocumented dispatcher-context or runtime-private layout is read.

The compiler-emitted `RaiseException` callsite supplies `dwExceptionFlags=0x00000001` (`EXCEPTION_NONCONTINUABLE`). In the Windows Server 2025 debugger event, the observed `EXCEPTION_RECORD.ExceptionFlags` is `0x00000081`: bit `0x1` remains the noncontinuable flag, while Windows also sets `EXCEPTION_SOFTWARE_ORIGINATE` (`0x80`), which Microsoft documents as reserved for system use. The test deliberately distinguishes the API input flags from the flags observed after Windows has formed the exception record; it does not incorrectly require the debugger record to equal the raw API argument.

The expected application event is checked while the child is stopped:

| Field | Required value |
|---|---|
| Exception code | `0xE0530001` |
| RaiseException API input flags | `EXCEPTION_NONCONTINUABLE` (`0x1`) |
| Observed Windows EXCEPTION_RECORD flags | `0x81` (`EXCEPTION_NONCONTINUABLE` plus system-reserved `EXCEPTION_SOFTWARE_ORIGINATE`) |
| Parameter count | `3` |
| Parameter 0 | Sharnou ABI tag `0x534841524E4F5531` |
| Parameter 1 | Nonzero, ULONG_PTR-aligned pointer to the child-local SENV envelope |
| Parameter 2 | Generation cookie `0xC2B1000000000001` |

The parent reads the 24-byte envelope from the paused child using `ReadProcessMemory`. It verifies SENV magic `0x564E4553`, version/header word `0x00180001`, total size 24, flags zero, and the same generation cookie. This confirms that argument[1] refers to readable memory in the child address space; it does not dereference a pointer in the parent.

The debugger forwards the original first-chance application event with `DBG_EXCEPTION_NOT_HANDLED`. It does not consume, replace, re-raise or edit it. The later last-chance notification for the same exception and thread must also be forwarded with `DBG_EXCEPTION_NOT_HANDLED`; the child must then exit nonzero while the parent remains alive (its PID is recorded and the final evidence is written only after child exit). The no-raise control must exit zero and produce no Sharnou application exception.

The startup loader breakpoint is filtered separately and consumed once with `DBG_CONTINUE`; the application exception is never consumed. Every received event is continued successfully. DLL file handles supplied in process/DLL load events are closed after use. Child-process addresses are recorded only as numeric diagnostics and are explicitly marked invalid after process exit.

## Evidence and acceptance

The closed evidence schema records:

- exact source/workflow head and C2B.1 parent;
- final PE SHA-256, HandlerRVA, import identity and IAT RVA;
- no-raise control process result;
- child PID, application exception thread ID, native worker thread ID, first-chance and last-chance records;
- exact 24-byte native leaf tail-call adapter length and pinned SHA-256;
- argument values and the envelope bytes read from the child;
- actual loaded module base/path and `SizeOfImage`; `PersonalityHandlerOwner` export RVA/address and invocation request; resolved IAT target; parent/child process IDs;
- per-event continuation status and success;
- child exit status and pointer-lifetime disposition;
- explicit disabled boundaries for handler-entry, dispatcher invocation, native dispatch enablement, catch transfer, cleanup, CPUID and XGETBV.

Both push and pull-request Windows Server 2025 AMD64 runs must pass on the identical exact source/workflow SHA, with no skipped required gate. The workflow repeats C2B.1, C2A, C1, B1–B4.4, NC.3B.3F, NC.3A, R2.6, R2.7, and Stage 7A predecessor checks on that same head. The independent Python validator checks the closed schema, exact-head binding, first/last event order, forwarding disposition, pointer arithmetic and disabled boundaries.

## Explicit exclusions

C2B.2 does **not** report the C1 personality entry as observed; the debugger receives the first-chance event before the OS proceeds through frame-based exception search. Seeing a later last-chance event proves the exception was passed on and remained unhandled, but it does not identify which frame handlers were entered. Only C2C may claim handler entry, using the loaded module base plus the independently parsed HandlerRVA and a test-only breakpoint at that exact leaf.

No catch selection, OS-mediated unwind transfer, catch transfer, UHANDLER cleanup, exception-object lifetime/rethrow, cross-module propagation, merge, release, CPUID, or XGETBV is implemented or authorized by this milestone.

## Windows API references

- `CreateProcessW` with `DEBUG_ONLY_THIS_PROCESS`: Microsoft Learn, Process Creation Flags.
- `DEBUG_EVENT`, `EXCEPTION_DEBUG_INFO`, `EXCEPTION_RECORD`, `CREATE_PROCESS_DEBUG_INFO`, and `LOAD_DLL_DEBUG_INFO`: Microsoft Learn SDK structure definitions. In particular, the `EXCEPTION_RECORD.ExceptionFlags` member may contain both `EXCEPTION_NONCONTINUABLE` and the system-reserved `EXCEPTION_SOFTWARE_ORIGINATE` bit.
  - [Microsoft Learn: EXCEPTION_RECORD](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-exception_record).
- `WaitForDebugEvent`, `ContinueDebugEvent`, and `ReadProcessMemory`: documented Windows debugging APIs.
- Debugger first-chance/last-chance ordering and `DBG_EXCEPTION_NOT_HANDLED` forwarding: Microsoft Learn, Debugger Exception Handling and Exception Dispatching.
