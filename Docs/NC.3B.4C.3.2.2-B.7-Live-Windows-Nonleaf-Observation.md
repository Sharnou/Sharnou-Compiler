# NC.3B.4C.3.2.2-B.7 — Live Windows Nonleaf Callback/Helper Observation

## Status

**Implementation candidate — Windows qualification and acceptance pending.**

B.7 is stacked on the accepted B.6 exact source commit:

`b63e320572f010856dd3a1c865fbaaad8dfaedb6`

B.7 does not reopen B.5 or B.6. It consumes the B.6 independently verified final PE, the B.4 staging sidecar, ownership ledger, unwind link map, and B.6 second-validator evidence rebuilt on the exact B.7 source head.

## Objective

Prove that a real Windows x64 exception dispatch, initiated by the existing disposable `RaiseException` observer, enters the nonleaf `SharnouSehPersonalityNonleaf` EHANDLER callback and that the callback's ordinary direct call enters the distinct compiler-owned `SharnouSehCallbackHelper`.

The proof must capture and reconcile:

1. Exactly one callback entry and one callback post-prologue observation.
2. Exactly one helper entry and one helper post-prologue observation.
3. Exactly one helper return and one callback return.
4. The actual four callback pointer arguments from the suspended dispatcher thread: RCX ExceptionRecord, RDX EstablisherFrame, R8 ContextRecord, and R9 DispatcherContext.
5. The helper's actual incoming RCX/RDX/R8/R9 values, which must be bit-identical and in the same declaration order.
6. All four full-width qword stack homes in both function frames.
7. Live Win64 RSP alignment at function entry, after each prologue, and at both returns.
8. The live DISPATCHER_CONTEXT fields, including ImageBase, FunctionEntry, EstablisherFrame, ContextRecord, LanguageHandler and HandlerData, cross-bound to the raw PE `.pdata/.xdata` owner entry.
9. The B.4 six-argument staging contract from B.6's independent raw-PE proof, cross-bound to the four real dispatcher pointers.
10. Before/after byte hashes for the borrowed EXCEPTION_RECORD, CONTEXT and DISPATCHER_CONTEXT objects.
11. Exactly one first-chance and one final unhandled notification for the original noncontinuable RaiseException, and a clean disposable-child exit.
12. The B.4 helper-owned RtlUnwindEx island remains unreachable and its debugger breakpoint remains unhit.

## Runtime observation design

The parent also recognizes the CLR's reserved `CLRDBG_NOTIFICATION_EXCEPTION_CODE` (`0x04242420`) when it is emitted by the PowerShell/.NET host. It accepts this debugger-protocol event only when its first exception parameter matches the CLR debugger notification checksum `0x31415927`, records the full bounded parameter list, and consumes the notification as a debugger-handled event. This is distinct from the application RaiseException and is never passed into the native SEH callback observation path. Any event with this code but a missing/wrong checksum is a hard protocol failure.

The observer separately recognizes the CLR's managed `EXCEPTION_COMPLUS` code (`0xE0434352`). For a **first-chance** occurrence only, it records the bounded exception parameter vector (zero through 15 entries) and, when parameter zero exists, its low 32-bit HRESULT. A zero-parameter event records no HRESULT rather than fabricating one. It then forwards the event with `DBG_EXCEPTION_NOT_HANDLED` so the CLR's own exception-search logic can run. This does not consume or suppress the exception. A second-chance `0xE0434352` event is treated as an unhandled child failure and aborts B.7; it is never counted as an expected notification. The bounded pass-through therefore prevents the debugger harness from mistaking a managed first-chance event for the target's application exception while preserving fail-closed behavior for an unhandled CLR exception.


The parent starts the existing RaiseException child in a disposable debugged process. The child loads the exact B.4/B.6 target DLL, verifies the expected RaiseException IAT binding, creates the native worker thread and calls the exported owner using the existing native observer path. No callback is directly called, and there is no synthetic callback-argument injection.

The parent observes the real Windows debug/exception event stream. After the target DLL is loaded, it installs temporary one-byte INT3 breakpoints in child memory at the raw-PE-verified callback/helper entry and post-prologue sites, at every raw C3 RET in the helper, at the callback return, plus the quarantined B.4 RtlUnwindEx callsite. The observer does not guess which helper epilogue a branch target denotes: it records exactly one actual helper RET site from the closed B.6 raw instruction map. Every breakpoint must be restored before the child exits. The on-disk DLL must remain byte-identical.

At callback entry, the debugger captures the x64 register context and reads the dispatcher-provided records from the child process. It verifies the callback pointer register mapping and ties the real DISPATCHER_CONTEXT fields to the loaded image and the owner's raw .pdata/.xdata HandlerRVA and HandlerData. At the callback body breakpoint, it reads the four 64-bit home slots from the actual stack frame.

At helper entry, the debugger records the helper's live RCX/RDX/R8/R9, its stack return address, and the borrowed records again. At helper body, it reads the four 64-bit helper homes and rechecks the borrowed records. The helper return and callback return are each observed independently.

## Six-argument staging — strict distinction

The B.4 six-argument RtlUnwindEx callsite is statically quarantined and must not execute. Accordingly, B.7 does **not** claim that the six outgoing arguments were physically written to a live call stack or passed to RtlUnwindEx.

Instead, it proves each of the six source mappings by combining the B.6 independent raw-PE instruction/CFG proof with the actual dispatcher arguments observed live:

| Slot | B.4 staged source | B.7 live cross-binding |
|---|---|---|
| RCX | Original EstablisherFrame | Callback RDX |
| RDX | Owner-local landing RVA | Exact owner-local RVA in the raw PE; loaded-image target address derived from ImageBase |
| R8 | Original ExceptionRecord | Callback RCX |
| R9 | Fixed test sentinel | Exact fixed 64-bit sentinel |
| [RSP+0x20] | Original ContextRecord | Callback R8 |
| [RSP+0x28] | NULL HistoryTable | Exact zero value |

The 48-byte outgoing area and pre-call alignment are inherited from the B.6 raw instruction/unwind proof. Evidence must explicitly state `runtime_staged_arguments_materialized=false` and `callsite_execution_allowed=false`.

## Safe continuation of the observer

The existing helper is a pointer-ABI test helper; the real dispatcher supplies real record pointers rather than the synthetic sentinel pointers used by its direct ABI test. The observer records the helper's actual return register value at its RET breakpoint. For the disposable test only, the debugger changes the debugger-owned execution-thread RAX to `1` before resuming that RET, so the callback returns `ExceptionContinueSearch` to Windows and the original noncontinuable exception can finish unhandled.

This is an explicit debugger-owned thread-context intervention used only to continue the observation safely. It is not a write to the borrowed ContextRecord pointer supplied by Windows. The evidence must retain the helper's pre-override RAX value, the override value, the explicit test-only flag, and an immediate GetThreadContext readback proving that the debugger-owned RAX was set to 1 before the child resumes. The observer must never represent the helper's pre-override return as `ExceptionContinueSearch` unless the live snapshot proves it.

## Borrowed-record immutability

The observer reads, hashes and compares the 152-byte x64 EXCEPTION_RECORD, the 1,232-byte x64 CONTEXT passed as the callback's third argument (R8), and the 80-byte x64 DISPATCHER_CONTEXT. It separately reads and hashes the 1,232-byte CONTEXT referenced by the DISPATCHER_CONTEXT.ContextRecord member. These are distinct Windows ABI pointer locations; B.7 does not assume they alias. It repeats all reads at helper entry, helper body, helper return and callback return. Both CONTEXT pointers, the EXCEPTION_RECORD, the DISPATCHER_CONTEXT pointer, key fields, exception parameters, and every full-record SHA-256 must remain unchanged.

The debugger-owned execution thread CONTEXT used to rewind an INT3 instruction is a separate buffer obtained with GetThreadContext. It is not the borrowed CONTEXT pointer in the callback arguments. The evidence reports that debugger instrumentation separately and never labels it as borrowed-record mutation.

## Hard safety boundary

B.7 must not:

- invoke or execute RtlUnwindEx;
- reach the B.4 quarantined RtlUnwindEx call instruction;
- modify the borrowed EXCEPTION_RECORD, CONTEXT or DISPATCHER_CONTEXT;
- perform catch transfer, landing execution or cleanup;
- enable exception-object lifetime handling;
- execute CPUID or XGETBV.

The original RaiseException debug event and Windows search dispatch are used only to observe the actual handler entry. A debugger-only helper return override to ExceptionContinueSearch is permitted solely in the disposable observer child as described above. It does not enable a transfer to a catch landing.

## Independent validation and acceptance

`Tests/Test-NC3B4C323B7LiveWindowsNonleafObserver.ps1` performs the Windows observation and emits:

`Build/NC3B/SEH4C323B7/b7-live-windows-observation-evidence.json`

`Tests/Validate-NC3B4C323B7Evidence.py` is a separate validator. It does not import the PowerShell harness. It validates the closed evidence schema, current exact source SHA, accepted B.6 ancestry, raw PE hash and size, B.4/B.6 sidecar and report provenance, raw owner .pdata/.xdata HandlerData, callback/helper pointer identity, stack alignment, six source mappings, borrowed-record hashes, debug-event counts and all prohibited-operation flags.

Acceptance requires Windows Server 2025 AMD64 push and pull-request runs on the same final source SHA. Both must pass every inherited B.1–B.6 gate and the B.7 runtime observer and independent evidence validator, with zero skipped required steps. Both evidence archives must be downloaded, SHA-256 checked against GitHub's published digests, and independently inspected. The final PE hashes and B.7 source SHA must match across both artifacts.

B.8 remains blocked until B.7 is accepted. The PR must remain draft until exact-head qualification and artifact inspection are complete.
