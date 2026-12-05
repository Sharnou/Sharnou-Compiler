# NC.3B.4C.3.1 — Deterministic active-frame catch-scope selection

**Status:** implementation/qualification candidate; not Windows-qualified until identical-head push and pull-request workflows pass and both artifacts are independently inspected.  
**Qualified C3.0 parent:** db0732c287f7739007eaa447ae27bef44b52fe9f  
**Qualified C2C parent:** 2035d416bc5997175ad9a6f126fd1832d0db5dd9  
**Branch:** nc/nc-3b-4c-3-1-catch-scope-selection

## 1. Entry gate and hard boundary

C3.0 proves the Windows API/import surface. Its identical-head Windows Server 2025 AMD64 push and PR runs passed 40/40 steps, and the final DLL contains exactly KERNEL32.dll!RaiseException and KERNEL32.dll!RtlUnwindEx with live IAT/export identity. C3.1 carries those predecessor hashes and independently rechecks the imports and live IAT of its own final image.

C3.1 answers only: **which compiler-owned catch entry is eligible in the currently executing frame for the observed ControlPc?** It never consumes the exception. Even when a candidate is selected, the native personality returns ExceptionContinueSearch so Windows retains ownership of the original exception search.

C3.1 does not call RtlUnwindEx or RtlUnwind, rewrite CONTEXT, write HandlerData, patch the target image, enter a catch body, transfer control, run cleanup, allocate/release exception objects, or enable production dispatch. CPUID/XGETBV remain NO-GO.

## 2. SDK-derived active-frame input

The Windows Server 2025 AMD64 job uses the pinned Windows SDK 10.0.26100.0 and the exact um/winnt.h captured by C3.0. The harness parses the actual _DISPATCHER_CONTEXT declaration and records each field's SDK type, offset and width. The independent validator recomputes the normalized declaration, occurrence count, 80-byte AMD64 layout and signature SHA-256 from that header.

At the observation point, the debugger reads the real callback argument registers:
- RCX — borrowed EXCEPTION_RECORD pointer;
- RDX — active EstablisherFrame;
- R8 — borrowed CONTEXT pointer;
- R9 — SDK DISPATCHER_CONTEXT pointer.

The observer reads ControlPc, ImageBase, FunctionEntry, EstablisherFrame, TargetIp, ContextRecord, LanguageHandler, HandlerData, HistoryTable, ScopeIndex and Fill0 from the actual Windows structure. It requires the loaded image base, .pdata row, HandlerRVA and HandlerData pointer to agree with the independently parsed final PE. It also proves that the live HandlerData bytes equal the exact .xdata bytes in the image.

## 3. Selector contract

Tests/NC3B4C31CatchScopeSelector.psm1 provides the bounded parser and pure selection operation over the fixed v1 SHAR_EH_DATA_V1 payload. It preserves the existing 32-byte header and 32-byte scope-entry wire format.

Before selecting, the parser checks:
- SHEH magic, version 1, 32-byte header/entry sizes, exact total size, reserved/flags zero and maximum 4096 records;
- equality between HandlerData owner RVAs and the active .pdata RUNTIME_FUNCTION;
- nonempty half-open protected intervals contained in the owner function;
- same-image .text handler intervals and zero FilterRva (filters are unsupported in C3.1);
- known CATCH/CLEANUP kinds, zero flags, valid parent-before-child graph, strict parent containment, depth consistency and unique sibling order.

For the current frame, selection considers only CATCH scopes satisfying ProtectedBeginRva <= ControlPcRva < ProtectedEndRva. CLEANUP scopes are never catch candidates. The deterministic key is maximum lexical depth, then minimum sibling Order. If same-depth candidates do not share one lexical parent, the selector rejects the ambiguity rather than inventing an order across different parents.

The selected [HandlerBeginRva, HandlerEndRva) must match exactly one compiler ownership-ledger function and exactly one .pdata runtime-function range. The candidate target instruction is the owned function entry, ImageBase + HandlerBeginRva. The candidate target frame is not derived from RSP: it is copied directly from the active callback's EstablisherFrame.

If no local catch is eligible, the selector returns NO_CANDIDATE; the personality still returns ExceptionContinueSearch. Windows naturally calls outer-frame personalities. Sharnou does not scan the stack or infer an outer frame.

## 4. Native observation profile

C3.1 uses a test-only native personality leaf encoded by the compiler as:

    B8 01 00 00 00 CC C3

That is MOV EAX,1; INT3; RET. The explicit -EnableNativeSehCatchScopeSelectionTest opt-in writes catch_scope_selection_test_enabled=true into the native personality manifest. The closed native-personality schema permits the seven-byte leaf only when that flag is true; default/C1/C2A/C3.0 profiles retain the original six-byte MOV EAX,1; RET leaf.

The parent Windows debugger observes the real first-chance EHANDLER invocation while the callback is suspended at the embedded INT3. It takes a read-only GetThreadContext snapshot, reads the SDK DispatcherContext and HandlerData using ReadProcessMemory, runs the pure selector over those live values, and verifies the borrowed ContextRecord hash before and after. It then consumes the intentional INT3 using ContinueDebugEvent(DBG_CONTINUE). No SetThreadContext, WriteProcessMemory or VirtualProtectEx import is present. The callback resumes at RET, returns ExceptionContinueSearch, and the original noncontinuable application exception proceeds to Windows' last-chance unhandled path.

**Interpretation:** the selector in this gate is a test-only diagnostic evaluator running in the debugger observer while the actual native EHANDLER callback is suspended. This proves that the selected decision is derived from the real current-frame Windows callback data without altering the OS-owned context or changing exception search. It is not a claim that production native dispatch or catch transfer has been enabled.

## 5. Test fixture and rejection corpus

The C3.1 test DLL is built by the current compiler on Windows Server 2025 AMD64. The owner has four HandlerData records: a root catch, two overlapping same-parent catch siblings with orders 7 and 2, and root cleanup metadata. The live ControlPc lies in both sibling ranges; the required winner is the deeper catch with order 2 (CatchSiblingLow). A cleanup-only pure-selector variant must return no catch.

The harness independently re-parses the complete PE32+ import directory, descriptor, ILT, IAT, import-by-name records, .pdata, UNWIND_INFO, HandlerRVA and HandlerData. It rechecks the exact two-symbol import profile in the C3.1 image, loads the image with the Windows loader, and compares both relocated IAT slots with the corresponding Kernel32 export addresses.

The malformed HandlerData corpus changes the magic, version, header/entry sizes, total size, count, owner RVAs, reserved bits, protected intervals, handler bounds, filter, parent, kind, flags, depth, sibling order, cleanup filter and payload truncation/trailing extent. A valid-but-unowned handler range is also rejected. Every mutation has a distinct name and recorded rejection reason; at least 20 independently malformed cases must fail closed.

## 6. Evidence and exact-head acceptance

Build/NC3B/SEH4C31/c3-1-catch-scope-selection-evidence.json is closed by Schemas/NC3B/NC3B4C31-CatchScopeSelection-Evidence-v1.schema.json. The independent Python validator recomputes:
- exact source/workflow SHA, C3.0/C2C parent bindings and C3.0 report/final-PE hashes;
- SDK header hash and normalized DispatcherContext structure;
- final PE SHA, actual import table, IAT, callsite RVAs, .pdata row, HandlerRVA and .xdata HandlerData bytes;
- HandlerData owner/scope graph, candidate eligibility, lexical-depth/order selection, function ownership, active EstablisherFrame and target-IP arithmetic;
- live IAT/export address equality, unchanged CONTEXT hash, all disabled-boundary flags and the unique mutation corpus.

Acceptance requires separate Windows Server 2025 AMD64 push and pull_request workflows on the same exact source head. All inherited C1/C2/B1–B4.4/NC.3B.3F and C3.0 predecessor gates must pass with zero failures and zero required skips. Both evidence ZIPs must be downloaded, schema-validated, independently inspected and SHA-256-bound. Keep the C3.1 PR draft/unmerged.

## 7. Successors

Only after C3.1 passes exact-head qualification may C3.2 begin. C3.2 may then wire the already-frozen selector result to the C3.0-admitted API, using only the verified active EstablisherFrame and owned same-image catch entry. C3.2 must independently qualify its real OS-mediated transfer. C3.3 remains the separate end-to-end Windows catch-transfer acceptance gate.

C4 cleanup, 4D exception-object lifetime/rethrow, 4E typed catches, 4F cross-module propagation, 4G security/stress, CPUID and XGETBV remain out of scope.
