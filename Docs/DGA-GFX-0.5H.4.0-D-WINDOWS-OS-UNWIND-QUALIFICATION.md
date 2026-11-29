# DGA-GFX-0.5H.4.0-D - Windows OS Unwind Qualification

**Parent milestone:** H.4.0-C, draft PR #62  
**Parent exact head:** `185caf4c0d73e7caae93bdea1e688aa40baebb67`  
**Parent exact-head Windows PR run:** [46239233934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46239233934) - SUCCESS  
**Tracking issue:** [#64](https://github.com/Sharnou/Sharnou-Compiler/issues/64)  
**Branch:** `devagent-gfx-h4-0d-windows-os-unwind-20261129`  
**Status:** D.0 DESIGN COMPLETE / D.1 WINDOWS_TEST_PASSED (36/36) / D.2 WINDOWS_TEST_PASSED (11/11) / D.3 WINDOWS_TEST_PASSED (18/18) AND MERGED / D.4 CONTROL-PC MATRIX IMPLEMENTATION CANDIDATE / D.5 PENDING / H.4.0-D NOT YET ACCEPTED

## 1. Objective

Qualify the operating system's actual AMD64 unwind engine against Sharnou-generated PE32+ code. H.4.0-B and H.4.0-C establish that Sharnou emits and independently verifies PE unwind structures, stack probing and the current Win64 call-lowering subset. They do **not** prove that Windows can locate the generated functions in its runtime function table or recover a caller context from those records.

H.4.0-D closes that evidence gap using the real Windows APIs `RtlCaptureContext`, `RtlLookupFunctionEntry` and `RtlVirtualUnwind`, called from a native executable emitted by Stage0. A static parse of .pdata/.xdata is supporting evidence only; it is not an OS-unwind qualification.

## 2. Entry gate: H.4.0-C exact-head qualification

H.4.0-C's final documentation head is:

`185caf4c0d73e7caae93bdea1e688aa40baebb67`

Its exact-head Windows PR event completed successfully:

- PR workflow run: [46239233934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46239233934) - **SUCCESS**.
- H.4.0-B stack-probe/unwind suite: **6 passed, 0 failed**.
- H.4.0-B native runtime ABI suite: **PASS**.
- H.4.0-C typed Win64 ABI planner: **59 passed, 0 failed**.
- Generated direct-call arity/evaluation matrix: **PASS**.
- Manifest-backed native import runtime and PE-verification matrix: **PASS**.
- 12-argument D3D11 import: compile-only PE and independent verifier **PASS**; no GPU/device runtime execution is claimed.
- Model-readiness blocked gate: **PASS**.

H.4.0-C's implementation scope is the declared source-language signed-i32 generated-call subset and the current explicitly typed native IAT surface. H.4.0-D must preserve those exact-head regressions. H.4.0-E baseline provenance and H.4.0-F final ABI acceptance remain separate.

## 3. Authoritative Windows API contract

Use the following documented x64 APIs from KERNEL32.dll. The callable imports must use H.4.0-C's typed signature and native-IAT lowering path.

### 3.1 RtlCaptureContext

```c
VOID RtlCaptureContext(PCONTEXT ContextRecord);
```

The function records the execution context of its caller into the supplied context record. The captured record is the test input for OS function lookup and virtual unwind.

### 3.2 RtlLookupFunctionEntry

```c
PRUNTIME_FUNCTION RtlLookupFunctionEntry(
    DWORD64 ControlPc,
    PDWORD64 ImageBase,
    PUNWIND_HISTORY_TABLE HistoryTable
);
```

Use the captured instruction pointer as ControlPc and a writable 64-bit slot for ImageBase. A null HistoryTable is used in the initial bounded test. The function must return a valid runtime-function entry for a PC in a generated non-leaf function. A null result for a true leaf function with no .pdata row is a distinct expected case.

### 3.3 RtlVirtualUnwind - selected Windows SDK AMD64 ABI

The first D.2 runtime investigation exposed a signature mismatch that must be recorded explicitly. The previous design treated the x64 call as seven arguments. The actual selected Windows SDK on the GitHub Actions Windows Server 2025 x64 runner declares **eight formal parameters** in:

`C:\Program Files (x86)\Windows Kits\10\Include\10.0.26100.0\um\winnt.h`

The D.2 test reads that installed header on the runner and records the declaration. Its observed parameter list is:

```c
PEXCEPTION_ROUTINE RtlVirtualUnwind(
    DWORD HandlerType,
    DWORD64 ImageBase,
    DWORD64 ControlPc,
    PRUNTIME_FUNCTION FunctionEntry,
    PCONTEXT ContextRecord,
    PVOID *HandlerData,
    PDWORD64 EstablisherFrame,
    PKNONVOLATILE_CONTEXT_POINTERS ContextPointers
);
```

The ABI planner must preserve all eight positional arguments:

| Ordinal | SDK parameter | Sharnou type | AMD64 placement |
|---:|---|---|---|
| 1 | HandlerType | DWORD | RCX |
| 2 | ImageBase | DWORD64 | RDX |
| 3 | ControlPc | DWORD64 | R8 |
| 4 | FunctionEntry | PRUNTIME_FUNCTION | R9 |
| 5 | ContextRecord | PCONTEXT | `[RSP+0x20]` |
| 6 | HandlerData | PVOID_PTR (`PVOID*`) | `[RSP+0x28]` |
| 7 | EstablisherFrame | PDWORD64 | `[RSP+0x30]` |
| 8 | ContextPointers | PKNONVOLATILE_CONTEXT_POINTERS | `[RSP+0x38]` |

The outgoing call area is `0x40` bytes: the 32-byte home area plus four 8-byte stack arguments. The `HandlerData` argument is represented explicitly as a pointer-to-pointer output slot. D.2 and D.3 supply bounded writable storage for it; with `UNW_FLAG_NHANDLER`, the slot is initialized to null and its contents are not interpreted as an exception handler.

**Documentation reconciliation:** Microsoft's Learn page states in its parameter prose that HandlerData is not present on x64, while the selected SDK's public AMD64 `winnt.h` declaration contains the `PVOID* HandlerData` parameter. This repository's previous seven-argument plan followed the prose note and was contradicted by the SDK declaration and runtime diagnostics. The exact Windows SDK declaration is now the ABI source of truth for emitted call placement; do not silently drop or shift the formal argument. The D.2 test also preserves the page reference so this documentation inconsistency remains visible.

The D.2 failure pattern corroborated the shifted-call diagnosis: with the seven-argument call, Windows returned from RtlVirtualUnwind, but the dedicated EstablisherFrame canary retained its original value. The seventh supplied pointer was therefore not being treated as the seventh SDK parameter. The corrected eight-argument call places HandlerData before EstablisherFrame and ContextPointers. A passing compile or PE verification is not sufficient; the next exact-head Windows run must prove the caller oracle and output slot are actually updated.

For the generated tests:
- HandlerType is `UNW_FLAG_NHANDLER = 0`.
- ImageBase and FunctionEntry are the values returned by RtlLookupFunctionEntry.
- ControlPc is a controlled body instruction address associated with that function entry.
- ContextRecord is the bounded AMD64 CONTEXT record, updated in place.
- HandlerData is a bounded, writable pointer-output slot, initialized to null.
- EstablisherFrame is a separate writable 64-bit output slot.
- ContextPointers is a separately bounded writable AMD64 context-pointer record.

The API returns a PEXCEPTION_ROUTINE. With the no-handler flag, validate the expected null return and caller-context recovery; never infer the presence of an exception handler from an unrelated pointer value.

## 4. AMD64 context layout and bounds

The test fixture must pin the Windows x64 CONTEXT record it allocates and inspects. The expected AMD64 layout for the initial subset is:

- Size: `0x4D0` bytes.
- Required alignment: 16 bytes.
- `ContextFlags`: offset `0x30`.
- `Rbx`: offset `0x90`.
- `Rsp`: offset `0x98`.
- `Rbp`: offset `0xA0`.
- `Rsi`: offset `0xA8`.
- `Rdi`: offset `0xB0`.
- `R12`: offset `0xD8`.
- `R13`: offset `0xE0`.
- `R14`: offset `0xE8`.
- `R15`: offset `0xF0`.
- `Rip`: offset `0xF8`.

These values are pinned as a test contract, not guessed ad hoc in code-generation sites. Add explicit bounds checks for every field read/write and ensure the entire context buffer is inside the owning test frame before passing it to Windows. The test must refuse to run if architecture, alignment or expected layout validation fails.

The ABI descriptions and field offsets must be traceable to the Windows x64 CONTEXT definition. Do not use a 32-bit CONTEXT, WOW64_CONTEXT, ARM64 context, or undocumented handler-data offset.

## 5. OS-unwind test architecture

### 5.1 Real loaded-PE registration

The target is a normal loaded Sharnou-generated PE32+ image containing its own .pdata/.xdata sections. The test proves that the Windows loader/runtime makes the image's static function table discoverable through RtlLookupFunctionEntry.

Do not add dynamic/JIT function-table registration as a shortcut. Do not call RtlAddFunctionTable or RtlInstallFunctionTableCallback to mask a broken PE exception directory. Dynamic function-table registration is a different runtime contract and is outside this milestone.

For each returned FunctionEntry, validate:
- BeginAddress < EndAddress.
- The tested ControlPc lies in the selected range.
- The image base returned by Windows matches the loaded image.
- The RUNTIME_FUNCTION record resides in the expected .pdata range.
- The UnwindData RVA resolves into the expected .xdata range.
- The referenced UNWIND_INFO version, flags, frame register and unwind-code bounds match the already-qualified emitted subset.

This independent structural check supports the runtime result; it cannot replace it.

### 5.2 One-frame generated-function unwind

Create a non-leaf Sharnou function with a known caller and a controlled capture point in its body. RtlCaptureContext records the context when execution returns from that API call into the generated body.

Use captured RIP as ControlPc, resolve the entry with RtlLookupFunctionEntry, then call RtlVirtualUnwind. Verify that the updated context reconstructs the caller frame:

- RIP equals the actual return address saved for the generated callee.
- RSP equals the caller's pre-call RSP.
- RBP equals the caller's original frame pointer.
- RBX, RSI, RDI and R12-R15 equal the caller's expected nonvolatile values.
- EstablisherFrame is within the expected callee frame bounds.
- The test's own active RSP is unchanged by inspecting the CONTEXT record; RtlVirtualUnwind must not mutate the live process stack.

The expected addresses must be captured from independently known frame slots or controlled test sentinels, not computed from the same untrusted unwind result being checked.

### 5.3 Nested unwind

Build a two-level call chain, for example `__entry -> unwind_outer -> unwind_inner`. Capture in the innermost generated function and unwind one frame at a time:

1. Resolve/unwind `unwind_inner` to `unwind_outer`.
2. Use the recovered outer RIP as the next ControlPc.
3. Resolve/unwind `unwind_outer` to `__entry`.
4. Verify both frame transitions and final RIP/RSP/RBP/nonvolatile sentinels.

The test must not reuse stale ImageBase or FunctionEntry values after the recovered ControlPc changes; each frame is looked up independently.

### 5.4 Leaf behavior

A true leaf routine without a RUNTIME_FUNCTION row must be tested separately. RtlLookupFunctionEntry returning NULL for that PC is not itself a failure. Validate the x64 leaf unwind fallback semantics using a controlled leaf return slot and ensure the test does not incorrectly require .pdata entries for the existing leaf helpers.

### 5.5 Large frames and stack probing

Combine OS unwind execution with a generated function that allocates more than one page and therefore uses the existing stack-probe path. Verify:
- The stack probe completed and the generated function ran.
- The OS lookup returns its non-leaf function row.
- RtlVirtualUnwind restores the same caller frame and nonvolatile sentinels.
- The existing stack-probe/unwind test suite continues to pass.

### 5.6 Prologue and epilogue boundaries

Only test a ControlPc in a partial prologue/epilogue region if the fixture can provide a trustworthy CONTEXT snapshot for that exact instruction state. If such a snapshot is constructed manually, pin the machine state and PC to the exact emitted instruction boundary and independently validate both before invoking RtlVirtualUnwind. Do not synthesize approximate register/stack values and call the result OS evidence.

The mandatory initial runtime gate covers stable body/control points and nested calls. Partial-prologue/epilogue coverage is a separate required sub-gate before full D acceptance if the current emitter produces such boundary states.

## 6. Failure and adversarial matrix

The Windows test matrix must include:
- Valid non-leaf lookup and one-frame unwind.
- Nested two-frame unwind.
- Nonvolatile GPR restoration, including RBX/RBP/RSI/RDI/R12-R15.
- Leaf lookup returning NULL and the explicitly checked leaf fallback.
- More-than-one-page frame with stack probing followed by OS unwind.
- Out-of-image ControlPc.
- Null FunctionEntry passed to the wrapper (must be rejected before the OS call).
- Malformed begin/end range and out-of-range UnwindData RVA.
- Truncated/invalid UNWIND_INFO and unsupported flags/version, rejected before unsafe reads.
- Mismatched ImageBase/FunctionEntry/ControlPc identity, rejected.
- CONTEXT misalignment, wrong layout/size, or out-of-bounds storage, rejected before API invocation.
- No unbounded pointer dereference and no test that intentionally triggers an unhandled hardware exception as a shortcut.

The tests must fail closed. A bad pointer or malformed runtime-function row must never be followed speculatively.

## 7. Implementation stages

| Stage | Deliverable | Exit condition |
|---|---|---|
| D.0 | Freeze imports, CONTEXT layout, caller-frame oracle and negative-test design | Reviewable API/offset contract |
| D.1 | Add typed KERNEL32 imports and bounded CONTEXT/UNWIND storage | Imports, planner and independent PE verifier pass |
| D.2 | Native one-frame OS lookup + virtual unwind | Real Windows APIs recover exact caller RIP/RSP/RBP |
| D.3 | Nested-frame and nonvolatile-register restoration | Two consecutive real OS unwinds pass |
| D.4 | Leaf behavior, large-frame integration and adversarial rejection | Complete required positive/negative matrix passes |
| D.5 | Exact-head Windows matrix and evidence record | All inherited gates plus OS-unwind suite pass on one commit |

## 7.1 D.1 implementation increment

D.1 adds a closed diagnostic import contract in `Tools/SharnouWin64OsUnwind.psm1`. The compiler registers exactly three KERNEL32 imports through the existing H.4.0-C signature planner and native descriptor emitter:

| Import | Typed AMD64 parameters | Return |
|---|---|---|
| `RtlCaptureContext` | `PCONTEXT` | `VOID` |
| `RtlLookupFunctionEntry` | `DWORD64, PDWORD64, PUNWIND_HISTORY_TABLE` | `PRUNTIME_FUNCTION` |
| `RtlVirtualUnwind` | `DWORD, DWORD64, DWORD64, PRUNTIME_FUNCTION, PCONTEXT, PVOID_PTR, PDWORD64, PKNONVOLATILE_CONTEXT_POINTERS` | `PEXCEPTION_ROUTINE` |

The selected Windows SDK's AMD64 declaration is eight parameters, including the pointer-to-pointer HandlerData position. The manifest, native descriptor call and planner all preserve that positional slot. The three imports remain on the compiler-owned KERNEL32 IAT surface; no generic DLL/import escape hatch or change to the networking/TLS production allow-list is added.

`sh_win64_capture_context_d1()` is a compiler-owned diagnostic intrinsic, not a general user API. It allocates a fixed `0x4D0`-byte AMD64 CONTEXT record in its owning generated stack frame, with 16-byte guard regions on both sides. The generated code verifies the actual buffer address is 16-byte aligned, invokes `RtlCaptureContext` through `Emit-Win64NativeDescriptorCall`, then checks `ContextFlags`, `Rsp`, `Rip`, and both guard regions. The bounded layout helper pins the SDK field offsets and rejects negative offsets, truncated records, misaligned addresses, and ranges outside the owner buffer.

D.1 does not yet call `RtlLookupFunctionEntry` or `RtlVirtualUnwind` and does not claim caller-frame recovery. Those imports are typed and present in the PE import table for D.2/D.3. No function-table registration API is added. Existing H.4.0-C call lowering, stack probing, `.pdata`/`.xdata` emission, and imported-call planner remain unchanged.

### D.1 exit evidence

The Windows regression is `Tests/Test-Win64OsUnwindD1.ps1` with `Tests/RuntimeABI/Win64OsUnwindD1.sharnou`. It checks the three typed call plans, the seven-argument x64 virtual-unwind contract, CONTEXT size/alignment/field bounds, adversarial storage rejection, independent PE import verification, and an actual Windows `RtlCaptureContext` call with intact canaries.

D.1's Windows exit gate was met on the exact head recorded below. D.2 one-frame OS lookup/unwind, D.3 nested/nonvolatile unwind, D.4 leaf/large-frame/adversarial qualification, and D.5 final exact-head evidence remain separate work. H.4.0-E baseline provenance and H.4.0-F final ABI reconciliation/acceptance remain mandatory.

### D.1 exact-head Windows result

D.1 completed its dedicated Windows regression and every inherited gate on the same exact commit:

- Exact tested head: `184408e4c3edd7d7338c71fb843abfe720d6af0e`.
- Windows workflow run [#46242301063](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46242301063): **SUCCESS**.
- D.1 suite: **36 passed, 0 failed**.
- Actual Windows execution: `RtlCaptureContext` returned into the generated executable; the bounded, 16-byte-aligned AMD64 CONTEXT record passed the captured-field checks and all four guard qwords remained unchanged.
- Independent PE verifier: **PASS** - AMD64 PE32+, six sections, five DLLs, 33 imported APIs, x64 unwind and stack-probing metadata verified.
- H.4.0-B stack-probe/unwind: **6 passed, 0 failed**; H.4.0-B runtime ABI: **PASS**.
- H.4.0-C typed Win64 ABI planner: **59 passed, 0 failed**; signature-driven generated-call matrix: **PASS**; manifest-backed native import runtime/compile matrix: **PASS**.
- ASCII/no-BOM, H.1/H.2/H.3, DGA-GFX 0.5A-G, DGA-GFX 0.3/0.4 and model-readiness-blocked gates: **PASS**.

This result qualifies D.1's diagnostic import, planner, bounded-storage and real CaptureContext path. It does **not** claim that Windows has looked up or virtually unwound a generated caller frame: D.2-D.5 remain pending, so H.4.0-D is not accepted and the ABI is not accepted.


## 8. Workflow requirements

Retain all H.1, H.2, H.3, H.4.0-B and H.4.0-C tests. D.1 adds `Tests/Test-Win64OsUnwindD1.ps1` and `Tests/RuntimeABI/Win64OsUnwindD1.sharnou`; subsequent D increments extend the native OS-unwind matrix. The Windows workflow must run every increment on the exact PR head.

Evidence must include:
- Exact tested commit SHA and workflow run URL.
- Each OS API call path and returned status.
- RuntimeFunction begin/end/unwind RVA for each tested frame.
- Captured and unwound RIP/RSP/RBP values.
- Expected caller values and equality checks.
- Nonvolatile sentinel values before and after unwind.
- Leaf behavior result.
- Large-frame result.
- Positive/negative case counts and all failure diagnostics.
- Independent PE verifier result.

No final ABI acceptance claim may rely only on a passing static verifier.

## 9. Scope and security boundaries

H.4.0-D is an OS unwind correctness milestone only. It must not enable DNS, socket startup/creation/connect/send/receive, TLS/Schannel, certificate verification, HTTP/crawling, external search, model inference, process execution, process-broker authority, credentials, model readiness or new network permissions.

H.4.0-E frozen baseline provenance and H.4.0-F final foundation reconciliation remain mandatory after D. A successful H.4.0-D run is not final ABI acceptance.

## 10. Acceptance criteria

H.4.0-D is accepted only when:
1. Real Windows RtlLookupFunctionEntry resolves Sharnou-generated non-leaf function rows from the loaded PE's own .pdata/.xdata.
2. Real x64 RtlVirtualUnwind recovers caller RIP/RSP/RBP and required nonvolatile GPR values.
3. Nested unwind, leaf behavior and >1-page stack-probe integration pass.
4. Every mandatory malformed-input and bounds case rejects safely.
5. Independent PE verification passes.
6. H.1/H.2/H.3/H.4.0-B/H.4.0-C inherited and native tests pass on the same exact head.
7. Model readiness and all process/network authority boundaries remain unchanged.

**Current milestone state as of exact head `f78125f4ebfd0f6af5873e2735c296fcb7b68da6`: D.0 DESIGN COMPLETE. D.1 WINDOWS_TEST_PASSED (36/36). D.2 WINDOWS_TEST_PASSED (11/11). D.3 WINDOWS_TEST_FAILED (8 passed, 1 failed). D.4-D.5 PENDING. H.4.0-D NOT ACCEPTED. ABI NOT ACCEPTED.**

## 11. Authoritative Windows API and structure references

The prototype and architecture-specific rules must be checked against the Windows SDK and Microsoft's API documentation before any machine-code emitter or native import registry is changed:

- [RtlCaptureContext](https://learn.microsoft.com/windows/win32/api/winnt/nf-winnt-rtlcapturecontext) - captures the calling thread's processor context into the supplied CONTEXT record.
- [RtlLookupFunctionEntry](https://learn.microsoft.com/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry) - resolves the runtime-function entry for a control PC; a missing entry is the leaf-function case, not automatic proof of corruption.
- [RtlVirtualUnwind](https://learn.microsoft.com/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind) - its parameter prose says HandlerData is not present on x64; this conflicts with the selected SDK header declaration captured by the D.2 Windows test. The implementation follows the selected SDK's eight-parameter declaration and tests the actual runtime call layout.
- [CONTEXT (x86 64-bit)](https://learn.microsoft.com/windows/win32/api/winnt/ns-winnt-context) - authoritative AMD64 field order and register names.

The documented CONTEXT field sequence is the basis for the fixed offsets in Section 4. The 0x4D0 size and 16-byte alignment are hard test invariants that must also be reconciled against the selected Windows SDK's AMD64 `CONTEXT` declaration and checked by the native fixture; they are not to be inferred from a 32-bit or ARM64 layout. The test must verify the full allocation and the actual offsets it reads/writes before calling the OS APIs.

**API signature guard:** do not regress to the former seven-argument assumption. The selected Windows SDK AMD64 declaration and the D.2 runtime evidence require the eight positional arguments listed in Section 3.3, including the bounded HandlerData slot between ContextRecord and EstablisherFrame.

## 12. D.2 exact-head Windows runtime qualification - 2026-11-29

**D.2 has now passed its one-frame runtime contract on exact source head** `f78125f4ebfd0f6af5873e2735c296fcb7b68da6`.

- Pull-request workflow [46253310150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46253310150): D.2 step **11 passed, 0 failed**.
- Push workflow [46253304468](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46253304468): D.2 step **11 passed, 0 failed** on the same exact SHA.
- H.4.0-B stack-probe/unwind: **6/6 PASS**; H.4.0-B runtime ABI: **PASS**.
- H.4.0-C typed planner, generated-call marshalling and manifest-backed native-import marshalling: **PASS**.
- D.1: **36/36 PASS**.
- Independent PE verifier: **PASS**, AMD64 PE32+, six sections, five DLLs, 33 imported APIs, unwind and stack-probe metadata verified.
- D.2's emitted PE reported two bounded RUNTIME_FUNCTION entries. Its runtime diagnostic markers showed successful CONTEXT capture/sanity, controlled body-state normalization, real `RtlLookupFunctionEntry`, image-base identity validation, RUNTIME_FUNCTION/UNWIND_INFO validation, successful `RtlVirtualUnwind` return, unchanged live RSP, EstablisherFrame matching the current RBP, caller RIP/RSP/RBP oracle checks and intact guards. The fixture returned `1`; D.2 reported **11 passed, 0 failed**.

### D.2 failure isolation and correction

The earlier native access violation was narrowed to the `RtlVirtualUnwind` call boundary. The earlier call-site plan used seven arguments, while the Windows Server 2025 x64 runner's selected SDK header at `Include\\10.0.26100.0\\um\\winnt.h` was read by the test as an eight-parameter declaration, with `PVOID* HandlerData` between `PCONTEXT` and `PDWORD64 EstablisherFrame`. The discovery run [46252402647](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46252402647) demonstrated that the old output-slot oracle did not observe EstablisherFrame being written.

The corrected diagnostic contract supplies separate bounded HandlerData, EstablisherFrame and ContextPointers storage and lowers all eight SDK-declared positions through the existing typed descriptor emitter. It also normalizes the captured context to a controlled body instruction and the live body RSP before lookup/unwind; this prevents the OS test from depending on a context captured while the capture API's own outgoing call frame is active. The runtime test now independently verifies the recovered caller state rather than accepting a successful API return alone.

**Documentation discrepancy retained:** Microsoft's Learn page says in its parameter prose that HandlerData is not present on x64, while the selected installed SDK header and successful exact-head runtime call evidence above use the eight-position declaration. The implementation records this discrepancy rather than silently discarding either source. The SDK/header parser is a text declaration check; final ABI acceptance still requires the native runtime evidence and later independent SDK layout reconciliation.

## 13. D.3 exact-head Windows qualification and merge - 2026-11-29

D.3 was repaired and qualified on exact head `a001cbd1f73ef88400ab2d1a1fe70e82104c02bf`.

- Windows workflow [46274254479](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46274254479): **SUCCESS**.
- D.1: **36 passed, 0 failed**.
- D.2: **11 passed, 0 failed**.
- D.3: **18 passed, 0 failed**.
- H.4.0-B stack-probe/unwind and runtime ABI: **PASS**.
- H.4.0-C typed planner, generated-call marshalling and native import marshalling: **PASS**.
- D.3 runtime reached breadcrumb 326 and restored RBX, RSI, RDI, R12, R13, R14 and R15 through the two real Windows virtual-unwind transitions.
- The second-frame lookup and image-handle results are stored before diagnostic calls, preventing volatile RAX clobbering.
- PR [#65](https://github.com/Sharnou/Sharnou-Compiler/pull/65) was merged into `devagent-gfx-h4-0d-windows-os-unwind-20261129`.
- Merge commit: `cdb29e72976a79a73792258ba636e004cfa0b8ec`.

**D.3: WINDOWS_TEST_PASSED AND MERGED.** This does not by itself accept the full H.4.0-D track; D.4 and D.5, then H.4.0-E/F, remain mandatory.

## 14. D.4 control-PC conformance matrix - implementation candidate

The next increment adds real Windows ControlPc coverage for:
- 14 partial-prologue instruction boundaries, from function entry through the end of the 73-byte seven-save prologue;
- one controlled function-body PC;
- seven locations before the nonvolatile MOV restore prefix;
- the canonical epilogue boundaries before ADD RSP, POP RBP and RET.

The intended runtime contains 25 cases. Each case constructs a bounded AMD64 CONTEXT with matching RIP/RSP/RBP and nonvolatile state, resolves the function via `RtlLookupFunctionEntry`, validates that the PC lies within the returned image/runtime-function range, and calls the existing eight-argument SDK-contract `RtlVirtualUnwind` path. Caller RIP/RSP/RBP and all seven nonvolatile GPRs are checked against physical-frame and sentinel oracles independent of the OS-mutated CONTEXT.

The candidate branch is `devagent-h4-d4-control-pc-conformance-20261129`. Exact-head Windows results are pending; no D.4 pass is claimed until the 25 markers appear in order, the result is `1`, the independent PE verifier passes, and every inherited D.1-D.3 / H.4.0-B/C gate passes on the same commit.

**H.4.0-D: NOT YET ACCEPTED. D.5: PENDING. H.4.0-E/F remain mandatory.**
