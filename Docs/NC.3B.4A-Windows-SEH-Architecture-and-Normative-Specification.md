# NC.3B.4A — Windows x64 SEH Architecture and Normative Specification

**Status:** ARCHITECTURE CONTRACT DRAFTED / STATIC CONTRACT QUALIFICATION PENDING  
**Parent:** NC.3B.3F exact-head unwind integration qualification  
**Parent evidence head:** `0fdd5cebba09e03d7a756139cb217ea30ca7b69b`  
**Target:** Windows user-mode AMD64 / PE32+  
**Existing qualified foundation:** static `.pdata` / `.xdata`, Version-1 Flags-0 unwind records, independent PE verification, real `RtlLookupFunctionEntry` and `RtlVirtualUnwind` qualification  
**This milestone does not implement or claim native SEH dispatch.**

## 1. Purpose and acceptance boundary

NC.3B.4A establishes the architecture and normative contracts required to add language-specific exception handling to Sharnou-generated Windows x64 PE32+ images.

The existing NC.3B.3E/3F acceptance proves that Windows can discover the admitted static function-table entries and correctly virtually unwind the tested Flags-0 functions. That proof is the prerequisite for exception dispatch; it is not evidence that Windows can yet call a Sharnou language handler, select a catch clause, execute termination handlers, or transfer control into a catch body.

NC.3B.4A therefore does four things:

1. Fixes the Windows ABI boundary between the OS dispatcher and a Sharnou language-specific personality routine.
2. Defines a versioned, bounded Sharnou-owned handler-data representation.
3. Defines search, unwind, cleanup, exception-object and module-lifetime invariants.
4. Establishes the implementation and real-Windows qualification sequence for 4B–4G.

It does **not** modify the existing unwind encoder, emit nonzero handler flags, generate a personality routine, change the PE linker, or authorize a compiler baseline promotion. Those actions require subsequent milestones and fresh exact-head evidence.

## 2. Normative authority and terminology

The normative platform reference is Microsoft's AMD64/x64 exception-handling contract. In this document, **MUST**, **MUST NOT**, **SHOULD**, and **MAY** are requirement terms.

Microsoft defines AMD64 function-table entries as three 32-bit image-relative values in a DWORD-aligned `RUNTIME_FUNCTION`; the table is stored in `.pdata` and points to Version-1 `UNWIND_INFO` in `.xdata`. The unwind-code array is padded to an even number of 2-byte slots before the handler/chain union. The handler RVA is image-relative, and language-specific handler data is opaque to the OS and defined by the handler that consumes it.

The Windows x64 contract distinguishes:
- `UNW_FLAG_EHANDLER` (0x01): language-specific exception-search handler.
- `UNW_FLAG_UHANDLER` (0x02): termination handler used while unwinding.
- `UNW_FLAG_CHAININFO` (0x04): chained unwind information; it MUST NOT be combined with either handler flag.

The OS language-handler callback prototype is:

```c
EXCEPTION_DISPOSITION Handler(
    PEXCEPTION_RECORD ExceptionRecord,
    ULONG64 EstablisherFrame,
    PCONTEXT ContextRecord,
    PDISPATCHER_CONTEXT DispatcherContext
);
```

Under the Windows x64 calling convention these four arguments arrive in RCX, RDX, R8 and R9, respectively. The handler runs under the Windows x64 ABI, including stack alignment, shadow-space and nonvolatile-register obligations. A non-leaf generated handler MUST itself have valid unwind metadata.

**Important distinction:** the values returned by a language-specific `PEXCEPTION_ROUTINE` (`EXCEPTION_DISPOSITION`) are not the same enum as the C `__except` filter-expression values (`EXCEPTION_CONTINUE_EXECUTION`, `EXCEPTION_CONTINUE_SEARCH`, and `EXCEPTION_EXECUTE_HANDLER`). Sharnou MUST keep these two contracts separate. A Sharnou filter callback uses the private `SHARNOU_FILTER_RESULT` defined below; it MUST NOT return a filter-expression constant as an `EXCEPTION_DISPOSITION`.

`RtlVirtualUnwind` is a context-unwinding/metadata-query primitive. It can return a language-handler pointer and handler-data pointer for the requested handler type. It is not a substitute for causing a real exception and observing Windows exception dispatch. The eventual dispatch proof MUST raise a real user-mode exception through the documented Windows exception mechanism and observe the OS invoking the generated handler.

## 3. Supported architecture profile

### 3.1 Initial profile

The initial Sharnou SEH ABI is:

| Property | Normative value |
|---|---|
| ISA / ABI | AMD64 / Windows x64 |
| Image | PE32+ |
| Pointer width | 64 bits |
| Byte order | Little-endian |
| Function-table model | Static image `.pdata` |
| Unwind information | Version 1 |
| Handler-data format | Sharnou `SHAR_EH_DATA_V1` |
| Exception transport | Kernel32 `RaiseException` for the first software-exception qualification |
| Personality routine | Image-resident Sharnou routine referenced by handler RVA |
| Metadata address model | Image-relative 32-bit RVAs |
| Runtime handler data | Read-only initialized image data |

The already-qualified Flags-0 profile remains the baseline and MUST remain regression-tested. The new profile adds language handlers through the existing `UNWIND_INFO` handler extension; it does not replace or reinterpret the existing function ownership, prologue, epilogue, or unwind-operation ledgers.

### 3.2 Explicit non-goals for v1

The initial profile does not promise compatibility with MSVC C++ exception metadata, `__C_specific_handler`, MSVC CRT personalities, x86 SEH, ARM64 EH, kernel-mode exception handling, vectored exception handling, dynamic function tables, CHAININFO, split runtime-function ranges, asynchronous cancellation, hardware-fault translation, or cross-process exceptions.

Cross-DLL propagation is not enabled until every participating image advertises the same Sharnou EH ABI version and the runtime proves the shared exception-object lifetime contract. No DLL may be unloaded while a live stack frame or registered callback can still reference its handler code or data.

The documented `__C_specific_handler` page is a WDM/kernel API surface (Ntoskrnl); it is **not** an import target for this user-mode compiler. Sharnou will implement its own user-mode language personality using the public Windows x64 callback ABI.

## 4. PE and UNWIND_INFO handler extension

A Version-1 `UNWIND_INFO` has a 4-byte header followed by `CountOfCodes` 2-byte slots. The code array is rounded up to an even slot count:

```text
PaddedCodeSlots = (CountOfCodes + 1) & ~1
HandlerRvaOffset = 4 + PaddedCodeSlots * 2
HandlerRva       = ReadU32(ImageBase + UnwindInfoRva + HandlerRvaOffset)
HandlerData      = ImageBase + UnwindInfoRva + HandlerRvaOffset + 4
```

Requirements:

1. The `UNWIND_INFO` address remains DWORD-aligned, and the `RUNTIME_FUNCTION` remains a 12-byte, DWORD-aligned record.
2. `HandlerRva` is an image-relative unsigned 32-bit RVA, not an absolute pointer and not a file offset.
3. `HandlerRva` MUST resolve within the same loaded PE image to an executable section.
4. `HandlerData` MUST resolve to a bounded read-only initialized-data range in the same image. All addition/multiplication must be checked before pointer formation.
5. `UNW_FLAG_CHAININFO` MUST remain exclusive. It cannot share the handler-RVA union with EH/UH flags.
6. Unknown flag bits, unknown unwind-info versions, truncated padding, truncated handler RVAs, overflow, out-of-image RVAs, non-executable handler RVAs, and writable/executable handler-data sections MUST fail closed.
7. The linker MUST emit no implicit absolute relocation into language-specific metadata. The metadata ABI is image-relative and deterministic.

### 4.1 Handler flag policy

Structural v1 policy accepts masks 0, 1, 2, 3 and 4. Mask 3 represents a function whose single language personality is used for both search and unwind phases. Whether a given function needs both phases is a compiler decision, not a reason to duplicate handler-data formats. Mask 4 remains recognized only so the independent verifier can reject/route it according to the separately qualified CHAININFO gate; CHAININFO is not enabled by NC.3B.4A.

The combinations 5, 6 and 7 are invalid because CHAININFO is mutually exclusive with EH/UH. Any bit outside 0x07 is invalid. Acceptance of mask 3 at the structural-contract layer is not by itself proof of OS dispatch behavior; 4B/4C MUST test it on Windows before production emission.

## 5. Windows language-handler ABI

### 5.1 Callback prototype

The personality routine is an image-resident function with the Windows x64 callback ABI:

```c
EXCEPTION_DISPOSITION SharnouSehPersonality(
    PEXCEPTION_RECORD ExceptionRecord,   // RCX
    ULONG64 EstablisherFrame,             // RDX
    PCONTEXT ContextRecord,               // R8
    PDISPATCHER_CONTEXT DispatcherContext // R9
);
```

The routine MUST:
- obey the Windows x64 ABI, including 16-byte stack alignment at call boundaries and 32-byte shadow space when it calls another function;
- preserve all required nonvolatile registers;
- validate the handler-data pointer, header, total size, scope count, scope ranges and all callback RVAs before using them;
- read only the documented `EXCEPTION_RECORD`, `CONTEXT`, and Windows SDK `DISPATCHER_CONTEXT` contract;
- treat `DispatcherContext` and the supplied `ContextRecord` as borrowed OS-owned state and MUST NOT retain their pointers after returning;
- avoid unbounded allocation, blocking locks, I/O, or arbitrary user callbacks while executing in the OS handler path;
- return only a valid `EXCEPTION_DISPOSITION`.

The implementation MUST use the Windows SDK declaration for `DISPATCHER_CONTEXT`. It MUST NOT synthesize a private C/PowerShell structure from a documentation excerpt, persist the dispatcher-context pointer, assume undocumented private fields, or depend on a fixed undocumented structure size.

### 5.2 Disposition values

The ABI manifest pins the callback disposition values:

| Value | Disposition | Meaning in the Sharnou personality |
|---:|---|---|
| 0 | `ExceptionContinueExecution` | Request continuation using the context state accepted by the OS; allowed only when the exception is continuable and the language handler has a valid recovery state. |
| 1 | `ExceptionContinueSearch` | This frame does not claim the exception; let the OS continue its frame search/unwind algorithm. |
| 2 | `ExceptionNestedException` | Reserved for a correctly implemented nested-exception path; forbidden in the first dispatch implementation. |
| 3 | `ExceptionCollidedUnwind` | Reserved for a correctly implemented collided-unwind path; forbidden in the first dispatch implementation. |

In the first Sharnou dispatch release, the personality MUST return only ContinueSearch or a fully proven disposition for the selected catch path. NestedException and CollidedUnwind MUST be rejected as unsupported until their own qualification milestone. Returning an invalid value is a correctness failure.

### 5.3 Phase identification

The OS distinguishes handler invocation during exception search from invocation while unwinding/terminating frames. Sharnou's personality MUST identify the phase from the documented exception/unwind state and validated callback context. It MUST NOT infer phase from the value of `ControlPc` alone.

- **Search:** inspect eligible catch scopes whose protected region contains the frame's `ControlPc`; evaluate filters in the deterministic order below. A non-matching frame returns ContinueSearch.
- **Unwind:** execute only the cleanup scopes that are exited by the selected transfer. Cleanup must be exactly once, ordered from inner scope to outer scope and reverse construction order for siblings.
- **Normal exit:** ordinary compiler-generated control flow performs normal destruction/cleanup. A UHANDLER is not a substitute for normal-return cleanup.
- **Prologue/epilogue:** the x64 unwinder has special prologue/epilogue processing. The language personality MUST NOT claim a catch scope for a ControlPc that Windows classifies as prologue/epilogue state.

The exact target-transfer mechanism and the ownership of unwind initiation are explicitly reserved for NC.3B.4C. The implementation must use a documented OS mechanism and pass real dispatcher tests; it must not patch `CONTEXT.Rip` and skip frames as a shortcut around required termination handlers.

## 6. Sharnou language-specific handler data: SHAR_EH_DATA_V1

Windows treats language-specific handler data as opaque. NC.3B.4A defines the first Sharnou-owned version as a fixed-width, little-endian byte format. It is not a native C struct serialization and contains no process pointers.

### 6.1 Header — 32 bytes

| Offset | Size | Field | Rule |
|---:|---:|---|---|
| 0 | 4 | Magic | ASCII `SHEH`, little-endian u32 `0x48454853` |
| 4 | 2 | Version | 1 |
| 6 | 2 | HeaderSize | 32 |
| 8 | 4 | TotalSize | Exactly `32 + ScopeCount * 32` |
| 12 | 4 | ScopeCount | 0–4096 |
| 16 | 2 | ScopeEntrySize | 32 |
| 18 | 2 | Flags | 0 in v1 |
| 20 | 4 | FunctionBeginRva | Must equal owning `RUNTIME_FUNCTION.BeginAddress` |
| 24 | 4 | FunctionEndRva | Must equal owning `RUNTIME_FUNCTION.EndAddress` |
| 28 | 4 | Reserved | 0 |

The complete record is at most 1 MiB. The parser MUST reject a total size larger than the mapped read-only data extent, integer overflow, a mismatched scope count/entry size, or trailing data not permitted by the exact version.

### 6.2 Scope entry — 32 bytes

| Offset | Size | Field | Rule |
|---:|---:|---|---|
| 0 | 4 | ProtectedBeginRva | Inclusive start RVA |
| 4 | 4 | ProtectedEndRva | Exclusive end RVA |
| 8 | 4 | HandlerBeginRva | Inclusive executable handler-entry RVA |
| 12 | 4 | HandlerEndRva | Exclusive handler end RVA |
| 16 | 4 | FilterRva | 0 means catch-all; otherwise executable filter RVA |
| 20 | 4 | ParentScopeIndex | 0xFFFFFFFF means root |
| 24 | 2 | Kind | 1 = CATCH; 2 = CLEANUP |
| 26 | 2 | Flags | 0 in v1 |
| 28 | 2 | LexicalDepth | Root = 0; child = parent + 1 |
| 30 | 2 | Order | Unique among siblings |

All region intervals are half-open `[begin,end)`. Protected regions MUST be contained in the owning function. Handler and nonzero filter RVAs MUST resolve to executable sections inside the same image. A filter RVA MUST be zero for CLEANUP entries. A zero filter RVA on CATCH is a catch-all.

Parent indices MUST be either 0xFFFFFFFF or less than the current entry index. A non-root parent MUST strictly contain the child region, and the child's lexical depth MUST equal parent depth plus one. This index rule makes the parent graph acyclic and makes a forward reference impossible.

### 6.3 Deterministic clause order

- Search chooses eligible scopes containing `ControlPc`, ordered by descending lexical depth (innermost first), then ascending `Order`.
- Cleanup processes scopes actually exited by the selected transfer, ordered by descending lexical depth, then descending `Order` (reverse construction order).
- A cleanup handler MUST execute at most once for a given scope activation.
- A catch scope is not a cleanup scope. A cleanup scope cannot claim an exception.
- A scope is not eligible merely because the function has EHANDLER/UHANDLER metadata; its half-open protected interval must contain the relevant ControlPc / unwind activation.
- The v1 contract has exact-match/catch-all policy only. Language inheritance, user-defined filters with side effects, asynchronous cancellation and cross-runtime exception translation are deferred.

### 6.4 Filter callback

A nonzero FilterRva points to a Sharnou executable callback using this Windows x64 ABI:

```c
SHARNOU_FILTER_RESULT SharnouSehFilter(
    PEXCEPTION_RECORD ExceptionRecord, // RCX
    ULONG64 EstablisherFrame,            // RDX
    PCONTEXT ContextRecord,              // R8
    ULONG32 ScopeIndex                  // R9D
);
```

`SHARNOU_FILTER_RESULT` is a Sharnou-private 32-bit enum: `SHARNOU_FILTER_REJECT = 0`, `SHARNOU_FILTER_MATCH = 1`. Any other value is an invalid filter result and MUST fail the dispatch qualification. Filters MUST be deterministic, bounded, nonblocking and side-effect-free with respect to program-visible state. Filters MUST NOT throw another exception in v1. A zero FilterRva means catch-all and bypasses filter invocation.

## 7. Exception-record and object-lifetime contract

The first real dispatch test uses documented Kernel32 `RaiseException` with application-defined code `0xE0530001`, `EXCEPTION_NONCONTINUABLE`, and exactly three `ULONG_PTR` information arguments: a fixed Sharnou ABI tag (`0x534841524E4F5531`), a pointer to a runtime-owned exception envelope, and a generation cookie. Bit 28 of the exception code remains clear. This envelope transport is same-process only; its allocation/reference lifetime is finalized in 4D. The system stores exception description in `EXCEPTION_RECORD` and machine state separately in `CONTEXT`. Nested exception records may be linked by the OS; Sharnou must not overwrite or detach that chain.

NC.3B.4A defines these lifetime invariants; the exact object implementation is NC.3B.4D:
1. `ExceptionInformation[0]` MUST equal the v1 Sharnou ABI tag; `[1]` MUST be a process-local pointer to a runtime-owned, aligned, versioned exception envelope; `[2]` MUST match that envelope's generation cookie. The handler validates the tag, pointer range, envelope header and generation before dereference.
2. The dispatch path borrows the object; a selected catch must acquire its own live reference before control transfers to user code.
3. The active catch frame owns the acquired reference until normal catch completion or rethrow transfer. The raising stub holds the initial reference while the OS performs search/unwind.
4. Rethrow transfers/retains the same logical exception object; it does not reinterpret the raw `EXCEPTION_RECORD` as an object. The object generation cookie prevents stale/reused envelope pointers from being accepted.
5. Every successful allocation has exactly one final release path, including unhandled-exception termination.
6. A filter/personality/cleanup callback MUST NOT free an object still visible to an outer handler or the OS exception record.
7. Cross-thread exception-object transport is not part of v1.

The runtime must use checked object headers, a reference/lifetime model and fail-closed type validation. The design must not depend on stack-local exception objects surviving a nonlocal OS unwind.

## 8. Search/unwind execution model

The architectural model is:

1. **Raise:** generated code or the runtime requests a documented user-mode exception. The first software test uses Kernel32 `RaiseException`; hardware-fault mapping is not in v1.
2. **OS capture:** Windows supplies the exception record and machine context. Debugger notification follows Windows policy; it is outside Sharnou's personality.
3. **Frame search:** Windows walks the current frame and preceding frames using the registered static function table. Leaf, prologue and epilogue handling follows the Windows x64 contract. A frame with EHANDLER can provide the Sharnou personality and opaque handler data.
4. **Scope match:** the personality validates the data and considers only scopes whose protected interval contains ControlPc. Filters run in the defined order. No match means ContinueSearch.
5. **Target selection:** a selected catch identifies a target frame and handler entry. The target-transfer mechanism must be the documented Windows unwind path and is specified/tested in 4C; all exited frames must receive their required termination processing.
6. **Frame unwind:** UHANDLER-enabled frames execute Sharnou cleanup logic for the scopes being exited. Every cleanup must execute exactly once. The personality must not run a catch handler during unwind.
7. **Catch entry:** after the OS has completed the required unwind, execution enters the catch handler with the documented Sharnou exception-view ABI. The caught object reference is now owned by the active catch activation.
8. **Completion/rethrow:** the runtime releases or transfers the exception reference according to the 4D ownership specification.

The system's exception dispatcher owns the frame walk. Sharnou MUST NOT implement a competing stack walker that guesses saved return addresses or attempts to reconstruct OS dispatcher state from raw stack memory.

## 9. OS/runtime API boundary

Allowed initial user-mode API surface:
- Kernel32 `RaiseException` for controlled software exceptions in 4C test fixtures.
- Kernel32 `RtlLookupFunctionEntry` / `RtlVirtualUnwind` only for explicit metadata lookup, unwind inspection and validation tests.
- Existing documented Kernel32 module/memory APIs used by the test harness.

Not allowed in the initial architecture:
- Direct ntdll imports or undocumented dispatcher exports.
- Replacing Windows frame-based dispatch with a vectored handler or a process-wide unhandled exception filter.
- Building a private implementation of `DISPATCHER_CONTEXT`.
- Dynamically registering function tables to avoid producing correct PE `.pdata`.
- Depending on MSVC CRT internal helpers or an unqualified compiler's C++ EH ABI.
- Mutating the OS exception record, exception-chain pointer or dispatcher-private fields.

The eventual real-dispatch acceptance must use generated handler metadata in loaded PE fixtures and a genuine software exception. Calling `RtlVirtualUnwind` manually and then invoking the personality from the test is a metadata callback test, not proof of OS dispatch.

## 10. Security, integrity and failure policy

All handler metadata is untrusted until validated, even though it is emitted by Sharnou. The independent verifier MUST check:
- PE image bounds, sections, RVA arithmetic and 32-bit overflow;
- exact handler RVA placement after padded unwind-code slots;
- handler RVA points to executable image memory;
- handler-data header and every scope entry are completely inside a read-only, non-executable initialized-data section;
- magic, version, sizes, reserved bits and exact total-size formula;
- owning function RVAs equal the containing runtime-function record;
- all protected, filter and handler ranges are valid and non-overlapping where prohibited;
- valid parent topology, lexical depth, unique sibling order, kind/flag constraints;
- no unknown flags, invalid kind, invalid disposition or invalid filter result.

Every malformed case MUST be rejected before any handler or filter call. Parser arithmetic must use checked 64-bit intermediates before narrowing to RVA/offset fields. No pointer may be dereferenced until the entire enclosing range has been bounds-checked.

A malformed personality record, unsupported nested/collided disposition, invalid object token, unexpected exception escaping a filter/cleanup callback, duplicate cleanup, or failed cleanup transitions to a fail-closed runtime termination path. The runtime MUST NOT continue with a partially unwound stack.

## 11. Exact qualification requirements

NC.3B.4A is accepted when:
- the ABI descriptor and report schema are closed, valid JSON contracts;
- the PowerShell contract test passes at the exact candidate head;
- all normative data offsets, sizes, flag masks, callback registers and scope ordering rules pass;
- negative tests reject invalid flags, handler RVA arithmetic, truncated headers, excessive sizes/counts, invalid parent graphs, malformed half-open ranges, invalid kind/flags and invalid filter results;
- the workflow report binds source and workflow SHA to the exact candidate commit;
- no production encoder/dispatch capability is accidentally marked enabled;
- the complete report and source inventory are retained as a CI artifact.

This milestone does not use a test double to claim OS dispatch. The real native dispatch acceptance belongs to 4C.

## 12. Implementation roadmap after 4A

| Milestone | Deliverable | Exit evidence |
|---|---|---|
| **NC.3B.4B.1** | Extend PE unwind encoder for EHANDLER/UHANDLER header flags and image-relative handler RVA placement | Encoder tests, independent raw-byte verifier, mutation suite |
| **NC.3B.4B.2** | Serialize SHAR_EH_DATA_V1 and emit deterministic scope/handler records | Binary golden vectors, schema validation, bounds and overflow mutations |
| **NC.3B.4B.3** | Independently parse handler RVA/data, executable/read-only section permissions and scope graph | Independent verifier PASS, negative mutation corpus |
| **NC.3B.4B.4** | Qualify Windows `RtlVirtualUnwind` handler selection for EH/UH flags | Exact-head Windows handler pointer/HandlerData/EstablisherFrame tests |
| **NC.3B.4C.1** | Generate a minimal leaf Sharnou personality with the Windows x64 callback ABI | Register/stack/return-value native ABI tests |
| **NC.3B.4C.2** | Raise an application-defined exception through Kernel32 and prove OS calls the generated EHANDLER | Real Windows dispatch trace and exact handler invocation counts |
| **NC.3B.4C.3** | Prove target-frame selection and OS-mediated unwind transfer | Caller-state, target-IP and frame-boundary tests |
| **NC.3B.4C.4** | Prove UHANDLER termination processing across exited frames | Ordered, exactly-once cleanup traces |
| **NC.3B.4D** | Exception-object ownership, catch lifetime, rethrow and unhandled termination | Reference/lifetime model, leak/double-free and nested-exception tests |
| **NC.3B.4E** | Typed catch matching and nested lexical scopes | Deterministic search/filter ordering, parent-scope and shadowing tests |
| **NC.3B.4F** | Cross-module same-runtime-version exception propagation | Loaded-module identity, ABI version and unload-lifetime tests |
| **NC.3B.4G** | Security/mutation/stress qualification and frozen regression integration | Exact-head Windows qualification, fuzz/mutation coverage and zero regression drift |

Each milestone MUST be a separate exact-head evidence gate. Passing the architecture test must not authorize the handler emitter or native dispatch path.

## 13. Deferred work and prohibited claims

The following remain NOT IMPLEMENTED / NOT QUALIFIED after 4A:
- nonzero EH/UH handler emission;
- generated Sharnou personality and filter machine code;
- real OS invocation of a Sharnou language handler;
- catch target transfer and cleanup execution;
- exception-object allocation, ownership and rethrow;
- nested exceptions, collided unwinds and catch inheritance;
- CHAININFO, split ranges, XMM save/restore and hardware-exception translation;
- MSVC C++ ABI interoperability and full Windows SEH compatibility.

No CPUID or XGETBV instruction is emitted or executed by this milestone. No compiler baseline promotion, merge, release or default-branch update is authorized by this document.

## 14. Normative references

1. Microsoft, [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64) — function tables, UNWIND_INFO, flags, language handler ABI and search/unwind procedure.
2. Microsoft, [RtlVirtualUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind) — handler type, image base, ControlPc, HandlerData, EstablisherFrame and return handler pointer.
3. Microsoft, [Exception Dispatching](https://learn.microsoft.com/en-us/windows/win32/debug/exception-dispatching) — EXCEPTION_RECORD/CONTEXT distinction and user-mode frame-search flow.
4. Microsoft, [RaiseException](https://learn.microsoft.com/en-us/windows/win32/api/errhandlingapi/nf-errhandlingapi-raiseexception) — application-defined software exceptions, noncontinuable flag and bounded exception-information arguments.

The Windows SDK headers and the applicable Windows platform contract take precedence over any inferred private structure layout. Any conflict discovered by exact-head Windows qualification must be recorded as a blocker and corrected in the specification before code emission continues.
