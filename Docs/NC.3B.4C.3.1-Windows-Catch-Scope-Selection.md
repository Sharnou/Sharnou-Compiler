# NC.3B.4C.3.1 — Windows active-frame catch-scope selection

## Objective

C3.1 qualifies only deterministic selection of a catch candidate from the active Windows x64 EHANDLER frame. It builds on the exact-head C3.0 API/import admission and C2C Windows HandlerRVA entry proofs. C3.1 does not implement or authorize OS-mediated catch transfer.

## Compiler test profile

The -EnableNativeSehCatchScopeSelectionTest option is restricted to the native personality plus the existing two-import test profile. It admits a bounded SHAR_EH_DATA_V1 scope map containing only filter-free CATCH and CLEANUP metadata with zero flags. The legacy one-import C2B.1 profile and C3.0 zero-scope admission profile remain unchanged.

The C3.1 compiler test profile substitutes a seven-byte observer leaf, B8 01 00 00 00 CC C3 (MOV EAX,1; INT3; RET). The INT3 is part of the compiler-emitted test image. The debugger does not patch the loaded PE, call SetThreadContext, or write the target process. The unmodified RET then returns ExceptionContinueSearch to Windows.

## Selection contract

1. Read the active DISPATCHER_CONTEXT layout from the pinned Windows SDK 10.0.26100.0 winnt.h and bind its file SHA-256.
2. Bind ControlPc, ImageBase, FunctionEntry, EstablisherFrame, LanguageHandler, and HandlerData to the real callback registers, the loaded image base, the active .pdata row, and the exact raw .xdata payload. Treat the callback third-argument ContextRecord (R8) and DispatcherContext.ContextRecord as two independently supplied PCONTEXT references. The Win64 contract describes both references but does not require pointer identity; never reject a valid callback solely because the addresses differ. Read and hash each bounded 1,232-byte AMD64 CONTEXT independently, require each pointer to be non-null/readable/16-byte aligned, and prove both buffers unchanged across selection.
3. Parse SHAR_EH_DATA_V1 fail-closed: exact size and version, bounded count, owner-range equality, half-open protected ranges, in-image executable handler intervals, zero filter/flags, valid parent ordering and strict lexical containment, depth consistency, and unique sibling order.
4. Consider only CATCH entries whose protected interval contains ControlPc (begin <= ControlPc < end). Ignore CLEANUP entries. Select greatest lexical depth; when multiple eligible siblings share that depth and parent, select the lowest sibling Order. Reject ambiguous metadata.
5. Prove the selected HandlerBegin/End identify exactly one compiler ownership-ledger function and one .pdata RUNTIME_FUNCTION. Record the actual EstablisherFrame as the TargetFrame candidate; record the same-image owned function entry as a diagnostic TargetIp candidate. Neither candidate is applied to the operating-system context.

## Windows qualification

Tests/Test-NC3B4C31CatchScopeSelection.ps1 compiles an isolated fixture with a root catch, two overlapping same-parent sibling catches, and root cleanup metadata. It starts a child under the Windows debugger, forwards the original noncontinuable RaiseException, observes the actual EHANDLER callback at the compiler-emitted INT3, snapshots the callback R8 CONTEXT and the separate DispatcherContext.ContextRecord read-only, and reads the live DISPATCHER_CONTEXT and HandlerData. The two CONTEXT pointers are validated independently; aliasing is recorded only as diagnostic evidence. The expected selection is CatchSiblingLow (scope index 2, sibling Order 2). The debugger consumes only the intentional observer breakpoint; it does not rewrite RIP, EFLAGS, other registers, stack memory, HandlerData, or image bytes.

The test also checks inclusive begin/exclusive end boundaries, cleanup exclusion, the no-candidate result, exact raw PE imports/callsites, live relocated IAT equality with Kernel32 exports, module/process/thread identity, and an adversarial malformed HandlerData corpus. Tests/Validate-NC3B4C31CatchScopeSelection.py independently validates the closed evidence schema, exact-head C3.0 predecessor, PE sections/imports/.pdata/.xdata, sidecar bindings, SDK layout, selected scope, ownership, callback pointers, mutation cases, and disabled-feature flags.

## Hard stop: C3.2 remains unauthorized

The following remain false and disabled in the compiler profile, test harness, and evidence:

- RtlUnwindEx invocation or execution;
- CONTEXT modification or SetThreadContext;
- catch transfer or catch-body execution;
- cleanup execution;
- exception-object construction, destruction, or lifecycle management;
- CPUID and XGETBV.

A C3.1 pass requires both the Windows exact-head workflow and independent Python/JSON-Schema/PE validation to pass for the same commit. Only after that evidence is reviewed may a separate C3.2 change be proposed. The C3.1 workflow does not run C3.2 work.


## C3.1 callback-context pointer correction — 2026-12-05

The first exact-head C3.1 run reached the genuine Windows EHANDLER callback after every inherited predecessor and C3.0 gate passed. It failed because the harness incorrectly required the callback third argument (R8) to be pointer-identical to the ContextRecord field inside DISPATCHER_CONTEXT. The observed addresses were both non-null and 16-byte aligned but different. This is not a valid equality requirement: the Microsoft x64 contract separately describes the callback ContextRecord as the exception-time context and the DispatcherContext.ContextRecord as the context used by system exception dispatch/unwind code. It does not specify that the pointers must alias. Historical Windows Research Kernel AMD64 dispatcher source also demonstrates a copied ContextRecord1 stored in DispatcherContext while the original ContextRecord is passed as the callback third argument; this is corroborating implementation evidence, not a normative contract for current Windows.

The correction validates both pointers independently for non-nullness, AMD64 16-byte alignment, non-overflowing 1,232-byte extent and exact successful ReadProcessMemory reads. It captures separate before/after SHA-256 hashes and requires both buffers to remain unchanged. It records both addresses and a derived alias diagnostic, then verifies these facts in the closed evidence schema and independent Python validator. It does not relax PE ownership, HandlerData parsing, selector rules, or any disabled runtime boundary. The actual SHAR_EH_DATA_V1 selector still has to execute and pass on Windows.

References: Microsoft x64 exception-handling callback and DISPATCHER_CONTEXT contract: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64. Corroborating historical source: https://github.com/mic101/windows/blob/master/WRK-v1.2/base/ntos/rtl/amd64/exdsptch.c.
