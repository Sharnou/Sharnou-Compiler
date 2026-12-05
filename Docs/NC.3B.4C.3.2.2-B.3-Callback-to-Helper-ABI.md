# NC.3B.4C.3.2.2-B.3 — Callback-to-Helper ABI

**Status:** implementation candidate committed; Windows qualification and independent artifact audit are pending. This document does not record B.3 acceptance.

**Issue:** [#206](https://github.com/Sharnou/Sharnou-Compiler/issues/206)  
**Predecessor:** B.2 / [#205](https://github.com/Sharnou/Sharnou-Compiler/issues/205), accepted on `d34bfd9ee72ed87a35cf91a05e428ec13b61fe19).  
**Candidate branch:** `nc/nc-3b-4c-3-2-2b3-callback-helper-abi`.  
**Stacked PR base:** `nc/nc-3b-4c-3-2-2b-nonleaf-callback-helper-abi` (the accepted B.2 source branch).

## 1. Scope

B.3 adds exactly one compiler-owned internal ordinary nonleaf helper and a direct call from the existing exported `SharnouSehPersonalityNonleaf` callback. It proves preservation of the four original 64-bit callback parameter values, their Windows x64 argument-register order, caller stack discipline, callee-saved GPR behavior, and helper ownership in the generated PE.

The helper is not exported. The public callback export remains the established four-`Pointer` signature:

| Source parameter | Incoming Win64 register | Helper parameter | Helper argument register |
|---|---|---|---|
| `ExceptionRecord` | RCX | `HelperExceptionRecord` | RCX |
| `EstablisherFrame` | RDX | `HelperEstablisherFrame` | RDX |
| `ContextRecord` | R8 | `HelperContextRecord` | R8 |
| `DispatcherContext` | R9 | `HelperDispatcherContext` | R9 |

Every value is treated as an opaque qword. The callback's own stack homes are authoritative after its prologue; the emitted caller reloads those homes and marshals the original values in the declaration order immediately before calling the helper.

## 2. Compiler-owned profile

The candidate introduces the explicit opt-in switch:

```powershell
-EnableNativeSehCallbackHelperAbiTest
```

It is accepted only with the B.2 nonleaf callback profile, DynamicLibrary output, and the existing internal ABI-test intrinsic switch. It cannot be combined with the C3.2.1 static transfer-precondition probe.

The B.3 profile validates, before image emission, that:

1. The existing callback remains exported and retains its exact four ordered `Pointer` parameters.
2. The callback body has no statement-side work and its return expression is exactly one direct call to `SharnouSehCallbackHelper` with those four original parameter variables in exact order.
3. The helper exists once, is non-exported, has four `Pointer` parameters, and has no statement-side work.
4. Its only observer expression consists of four ordered `sh_pointer_equal` checks against distinct constant-address sentinels and one explicit nonvolatile-register test.
5. The helper returns an Integer observer disposition; no Pointer-to-Integer or String pointer/length conversion is introduced.

The compiler's ordinary call emitter evaluates and homes each full-width pointer value, marshals RCX/RDX/R8/R9, reserves the required 32-byte caller shadow area, emits a direct rel32 call to the compiler-owned helper, and restores the caller stack allocation.

## 3. Observer-only runtime proof

The Windows qualification fixture maps the generated DLL and obtains four distinct high-half sentinel addresses from its own read-only constant section. It directly invokes the exported callback with those addresses through a Windows x64 delegate.

The helper compares pointer identity only. It does not dereference the supplied addresses, inspect DispatcherContext fields, write borrowed Windows records, change CONTEXT, or alter any callback argument. The correct order returns the test success disposition; swapped and substituted arguments return failure.

This is a synthetic ABI probe. It is **not** evidence of entry through the Windows exception dispatcher and must never be described as such. Real dispatcher-entry qualification remains a later independent gate.

## 4. Stack and nonvolatile proof

The test independently decodes the actual callback/helper code and the PE's runtime-function/unwind records. It verifies:

- the callback-to-helper edge is a five-byte direct `CALL rel32` whose decoded destination is the exact helper entry;
- all four callback parameter qwords are homed and reloaded, then transferred to RCX/RDX/R8/R9 in order;
- exactly 32 bytes of shadow space are allocated and restored, with no stack-passed helper arguments;
- the callback body and helper body have 16-byte RSP alignment, and pre-CALL RSP is 16-byte aligned;
- callback and helper have unique compiler IDs and non-overlapping owned ranges;
- the helper's prologue and epilogue preserve RBP, RBX, RSI, RDI, and R12–R15;
- raw `.pdata` and `.xdata` independently describe the callback and helper as ordinary nonleaf functions;
- the inherited C1 observer personality bytes remain identical and C1 does not gain a `.pdata` row.

The helper's internal ABI-test intrinsic deliberately clobbers all seven Windows nonvolatile GPRs. Compiler-wide clobber analysis must save them in the formal prologue and restore them in the normal epilogue. This test-only intrinsic is gated behind the internal ABI-test switch.

## 5. Negative corpus

The Windows fixture requires a compiler diagnostic and absence of a generated DLL for each malformed input:

1. missing helper declaration;
2. duplicate helper declaration;
3. undefined helper symbol;
4. wrong callback-to-helper argument count;
5. Integer substituted for a Pointer;
6. String substituted for a Pointer;
7. Pointer supplied to an Integer helper slot;
8. EstablisherFrame and ContextRecord arguments permuted;
9. incompatible non-Integer helper return;
10. malformed B.3 profile prerequisites.

A PowerShell process error, missing executable, or other harness failure is never counted as a compiler rejection.

## 6. Predecessor and regression gates

The B.3 Windows workflow reruns the accepted B.2 predecessor, B.1 pointer ABI, C3.2.2-A live-frame/landing checks, C3.1 catch-selection checks, and the existing compiler/PE/ABI regression gates. All predecessor evidence must bind to the candidate's exact source SHA and workflow run.

The B.3 evidence records the exact source SHA, event SHA, branch, run ID, generated PE hash, link-map and ownership-ledger hashes, and the helper observer results.

## 7. Hard stops

B.3 does not stage, marshal, or invoke a new `RtlUnwindEx` call. The inherited C3.0 import-admission probe remains confined to its accepted predecessor owner and remains disabled/not executed in this callback/helper path.

The following remain disabled and unperformed:

- `RtlUnwindEx` invocation;
- dispatcher invocation or native dispatch;
- CONTEXT modification;
- control transfer or catch landing execution;
- cleanup execution;
- exception-object lifecycle;
- CPUID and XGETBV execution.

B.3 does not authorize B.4 or any later successor.

## 8. Exact-head acceptance gate

B.3 may be accepted only after all of the following occur on one final, identical source SHA:

1. Windows Server 2025 AMD64 push qualification succeeds.
2. The stacked pull-request qualification succeeds on that same SHA.
3. Every required predecessor and B.3 test step succeeds, with no skipped or failed steps.
4. Both workflow evidence artifacts are downloaded and inspected.
5. Both ZIP hashes and every member SHA-256 are recomputed and verified.
6. Source/event/run provenance, the actual PE, raw instructions, `.pdata`, `.xdata`, link-map, ownership ledger, observer results, and safety flags are independently audited.

Until that audit is complete, issue #206 remains open, B.3 remains **pending qualification**, and B.4 (#207) remains blocked.
