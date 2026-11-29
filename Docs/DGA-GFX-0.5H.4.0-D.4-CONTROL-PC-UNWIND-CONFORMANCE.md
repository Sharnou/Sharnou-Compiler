# H.4.0-D.4 — Windows x64 Control-PC Unwind Conformance

**Status:** IMPLEMENTATION CANDIDATE COMMITTED; EXACT-HEAD WINDOWS QUALIFICATION PENDING  
**Track:** H.4.0-D Windows OS unwind  
**Base:** `devagent-gfx-h4-0d-windows-os-unwind-20261129`  
**Branch:** `devagent-h4-d4-control-pc-conformance-20261129`

## 1. Objective

Extend the real Windows OS unwind qualification beyond the fully constructed function-body case. Exercise Sharnou-generated AMD64 unwind metadata with `RtlLookupFunctionEntry` and `RtlVirtualUnwind` at instruction boundaries in a partially executed prologue, in the function body, and through the recognized epilogue.

This is a native runtime conformance test, not a replacement unwinder and not a synthetic reimplementation of Windows unwind semantics.

## 2. Scope

The D.4 fixture uses a generated `d4_inner` frame with the already-qualified D.3 frame shape: a 73-byte prologue, a 21-byte stack allocation operation boundary, post-allocation RBP establishment at offset 24, and seven `UWOP_SAVE_NONVOL` operations at offsets 31, 38, 45, 52, 59, 66 and 73.

The runtime matrix contains 25 independently constructed control-PC states:

| Region | Control-PC locations | Count |
|---|---|---:|
| Prologue | Function start and boundaries after offsets 1, 4, 9, 14, 21, 24, 31, 38, 45, 52, 59, 66 and 73 | 14 |
| Body | A controlled NOP after the complete prologue | 1 |
| Epilogue restore prefix | Before each of the seven nonvolatile restore MOV instructions | 7 |
| Canonical epilogue | Before ADD RSP, before POP RBP, and before RET | 3 |
| **Total** | | **25** |

For every case, the probe builds a bounded AMD64 CONTEXT with a PC, RSP, RBP and nonvolatile-register values matching the selected instruction boundary. The expected caller RIP/RSP/RBP and original GPR values come from the live physical frame and known sentinel values, independently of the context returned by Windows.

The actual runtime-function entry must be returned by `RtlLookupFunctionEntry`, belong to the current image, and contain the supplied ControlPc. The eight-parameter SDK call shape for `RtlVirtualUnwind` remains unchanged. Its optional output storage is bounded and guarded.

The epilogue prefix deliberately separates ordinary body instructions (the seven MOV restores) from the canonical Windows epilogue beginning with `ADD RSP, imm32`, followed by `POP RBP` and `RET`. The test calls the real OS unwinder at each relevant boundary, including the suffix-recognition cases.

## 3. Non-goals and invariants

- No change to D.2's one-frame runtime implementation or D.3's nested-frame algorithm.
- No weakening or replacement of H.4.0-B stack-probe/unwind, H.4.0-B runtime ABI, or H.4.0-C typed-call gates.
- No dynamic function-table registration to mask missing PE metadata.
- No custom unwind implementation or acceptance based only on a static PE parser.
- No network, TLS, HTTP, inference, process-launch, credential, broker, or model-readiness authority changes.

## 4. Files

- `Stage0/SharnouCompiler.ps1`: adds a D.4 probe builtin and D.4-only labels at the existing generated epilogue instruction boundaries.
- `Tests/RuntimeABI/Win64OsUnwindD4.sharnou`: generated outer/inner frame fixture with independent nonvolatile sentinels.
- `Tests/Test-Win64OsUnwindD4.ps1`: static contract checks, final-PE verification, and 25-marker native runtime assertion.
- `.github/workflows/devagent-gfx-ip-pinned-https.yml`: runs D.4 on the D.4 branch and as a pull-request gate for the D.3 target branch.

## 5. Acceptance

D.4 is accepted only when an exact-head Windows x64 workflow demonstrates:

1. All 25 expected control-PC markers, in order, and final runtime result `1`.
2. Caller RIP, RSP and RBP restored to the independent physical-frame oracle for every case.
3. RBX, RSI, RDI, R12, R13, R14 and R15 restored to the independent outer sentinels for every case.
4. Successful OS lookup and runtime-function range validation for all 25 PCs.
5. All context guard values remain intact.
6. The independent PE verifier passes.
7. D.1 (36/36), D.2 (11/11), D.3 (18/18), H.4.0-B, H.4.0-C, H.1/H.2/H.3 and the inherited DGA-GFX regressions pass on the same exact commit.

A failing case must report the last completed marker and its phase; it must not be silently skipped or converted into a pass.

## 6. References

- Microsoft Learn, [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64): partial-prologue unwind selection, epilogue recognition, and unwind-code semantics.
- Microsoft Learn, [x64 prolog and epilog](https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog): legal canonical epilogue instruction forms and stack-frame teardown.
- Microsoft Learn, [RtlVirtualUnwind](https://learn.microsoft.com/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind): OS virtual-unwind API and optional context-pointer output.

The selected Windows SDK declaration and exact-head runtime execution remain the authoritative ABI qualification evidence for the eight-parameter call used by this repository.
