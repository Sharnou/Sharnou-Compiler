# NC.3B.4B.4 — Windows RtlVirtualUnwind Handler/HandlerData Qualification

**Status:** implementation candidate; exact-head Windows qualification required  
**Parent:** qualified NC.3B.4B.3 exact head `b50ca4b8202838e0207bc98609af579d7974e9df`  
**Base branch:** `nc/nc-3b-4b-3-independent-seh-data-verifier`  
**Target:** real Windows AMD64 `RtlLookupFunctionEntry` and `RtlVirtualUnwind` behavior for EHANDLER/UHANDLER metadata.

## Objective

B4.4 verifies that Windows' own x64 unwinder recognizes the compiler-emitted HandlerRVA and returns the correct HandlerRoutine and HandlerData addresses for the EHANDLER and UHANDLER flags.

This is an OS unwind-metadata qualification milestone. It does **not** invoke an exception dispatcher, raise an exception, call a returned handler, run a filter or cleanup routine, transfer to a catch, or enable runtime exception dispatch.

## Native Windows API calls

The Windows test loads the exact B2-generated PE32+ AMD64 DLL using `LoadLibraryW`. It invokes:

- `RtlLookupFunctionEntry` to locate the OS-registered `RUNTIME_FUNCTION` for the test ControlPc and obtain the loaded module ImageBase.
- `RtlVirtualUnwind` directly from the Windows Kernel32 API to unwind an ABI-consistent AMD64 context through the actual mapped PE image.

The test passes HandlerType `UNW_FLAG_EHANDLER=1` or `UNW_FLAG_UHANDLER=2` as applicable. For a successful handler-bearing record, it asserts:

1. returned HandlerRoutine equals `ImageBase + HandlerRVA`;
2. returned HandlerData equals `ImageBase + UnwindDataRva + HandlerDataOffset`;
3. `RtlLookupFunctionEntry` returns the exact .pdata BeginAddress/EndAddress/UnwindData triple;
4. `EstablisherFrame` matches the already-qualified AMD64 frame-register calculation;
5. caller RSP/RIP and all saved nonvolatile registers are restored from the constructed stack frame;
6. a mismatched HandlerType returns no HandlerRoutine / HandlerData for EH-only and UH-only records.

For EH|UH records, both HandlerType values are tested independently. Flags-0 functions are tested with HandlerType 0 and must return no handler.

## Context and stack construction

The probe constructs a controlled, 16-byte-aligned AMD64 CONTEXT and backing stack buffer using the exact compiled unwind operations (stack allocation, push order, RBP frame register, and scaled frame offset). The synthetic context places ControlPc at the first instruction after the recorded prologue. Saved nonvolatile register slots and the caller return address are populated in the backing buffer.

This synthetic, ABI-consistent frame lets the test probe the native OS unwinder against a real loaded image and genuine registered runtime-function metadata without actually executing any HandlerRoutine. It does not claim to be an exception-dispatch test, a live fault, or an OS-mediated catch/unwind transfer.

The test does not substitute a hand-written unwind decoder for the API call: HandlerRoutine, HandlerData, EstablisherFrame and the restored caller context come from the actual Windows `RtlVirtualUnwind` invocation. Static PE parsing is used only to provide independent expected RVAs and function metadata for comparison.

## Acceptance gates

- Exact source and workflow commit SHA equality.
- Native AMD64 Windows process; the B2 DLL must successfully load into the process.
- `RtlLookupFunctionEntry` resolves every test function to the correct loaded-module runtime-function entry.
- `RtlVirtualUnwind` returns exact HandlerRoutine and HandlerData pointers for EH-only, UH-only and combined records.
- Wrong HandlerType combinations and Flags-0 records return no handler.
- EstablisherFrame, caller RSP/RIP, and saved nonvolatile register restoration all match the constructed AMD64 frame.
- B2 serialization, B3 independent raw-PE verification, B1 compatibility, NC.3B.3F aggregate acceptance and all frozen regression gates remain green.
- Zero failures and zero skipped tests; the report binds source/workflow SHAs and keeps native exception dispatch disabled.

## Strict boundary

B4.4 calls the real Windows unwinder, not the exception dispatcher. It never invokes the returned function pointer and never enables exception dispatch. The emitted handler destinations continue to be ordinary owned code-entry fixtures for pointer-validation purposes. The B4.4 result does not authorize 4C.1 or any dispatch/catch/cleanup implementation until B4.4 itself passes and is reviewed.

No merge, release, default-branch promotion, compiler-baseline promotion, CPUID, or XGETBV is authorized.
