# NC.3B.3 — Sharnou-Native PE Unwind Metadata and Windows OS Qualification

**Status: TARGET SPECIFICATION ONLY — NOT IMPLEMENTED / NOT QUALIFIED.**  
**Parent readiness track:** NC.3B.2 (RBX preservation 12/12) following NC.3B.1 (stack probe 4/4).  
**Target:** AMD64 PE32+ on Windows x64.

## 1. Objective and hard boundary

Implement compiler-owned unwind metadata derived from finalized Sharnou-emitted prologues, independently verify it, and qualify the result with Windows OS unwind APIs. This document defines the work and acceptance contract; it does not claim code implementation, a passing test, or OS qualification.

NC.3B.3 does not authorize CPUID/XGETBV emission or execution, hardware observation, compiler promotion, merge, or release. Preserve the historical NC.3B.1 4/4 and NC.3B.2 12/12 evidence and all frozen suites unchanged.

## 2. PE32+ AMD64 format contract

- Optional Header DataDirectory index 3 is the Exception Directory.
- The Exception Directory references a sorted array of 12-byte `RUNTIME_FUNCTION` records in `.pdata`.
- Each record contains image-relative 32-bit RVAs: `BeginAddress`, exclusive `EndAddress`, and `UnwindInfoAddress`.
- Referenced `UNWIND_INFO` records are DWORD-aligned in `.xdata`; this milestone emits version 1 only.
- Function ranges must be sorted, nonempty, nonoverlapping, executable, and entirely inside the image. All RVAs and complete records must resolve inside valid image sections.
- Exception Directory size must be a multiple of 12. An absent directory must use the PE-consistent zero RVA/zero size representation.
- Unwind-code slots are ordered by descending prologue code offset. Multi-slot operands, even-slot padding, flags, operation-specific OpInfo, and code-offset bounds must be validated.
- Initially support only operations that the admitted compiler actually emits. Derive records from the finalized internal prologue/function model, never from an unreliable post-hoc byte scan. For large frames, encode the correct `UWOP_ALLOC_LARGE` form; encode RBX preservation only if the actual prologue saves RBX at a defined unwindable location. Page touching is not itself a separate unwind opcode.
- Unsupported prologue forms must fail closed before executable output is committed. Never emit guessed metadata.

## 3. Compiler and verifier implementation

1. Extend the internal function-emission record with final function RVA/range, prologue length, stack allocation, nonvolatile-register save locations, and instruction-boundary/code-offset mapping.
2. Implement a Sharnou-owned AMD64 version-1 unwind encoder with checked arithmetic, deterministic layout, and explicit alignment/padding.
3. Emit `.xdata`; after final code layout, emit sorted `.pdata`; patch Exception Directory index 3 and section metadata atomically.
4. Extend the independent PE verifier to parse every directory entry, function record, and unwind record.
5. Reject unsorted/duplicate/overlapping ranges; out-of-image or wrong-section RVAs; invalid opcode/OpInfo/flags/version; invalid prologue offsets; truncated multi-slot operands; bad alignment/padding; inconsistent directory size; and records that do not describe the emitted function.
6. Preserve import-table layout and all existing frozen baselines/regression suites.

## 4. Windows OS qualification

Use only the existing GitHub-hosted Windows x64 runner and pre-provisioned OS facilities. No toolchain installation and no user-PC installation.

For actual Sharnou-generated images:
- Record source/workflow commit identities, PE SHA-256, image base, section map, and decoded Exception Directory.
- Call `RtlLookupFunctionEntry` for representative PCs in every non-leaf function. Assert a non-null matching entry, expected image base, and exact begin/end/unwind RVAs. Include negative PC controls.
- Call `RtlVirtualUnwind` with controlled x64 `CONTEXT` values at legal representative body/prologue/epilogue positions. Verify recovered caller RIP/RSP and nonvolatile RBX against independent sentinels.
- Include a genuine leaf-function control.
- Keep malformed mutation fixtures verifier-only: reject before mapping/execution.
- Retain generated PE bytes, test inputs, raw OS observations, verifier reports, process exit codes, and per-file SHA-256 inventory.
- A static PE parse PASS is not an OS unwind PASS. Both OS API lookup and virtual-unwind assertions are mandatory. Missing or skipped OS tests fail the target.

## 5. Minimum test matrix

| Area | Minimum |
|---|---:|
| Encoder golden vectors: headers, flags, ordering, alignment, multi-slot operands | 12 |
| PE verifier positives: leaf, stack allocation, RBX save, page-probed frame | 4 |
| Adversarial metadata mutations | 20 |
| Windows lookup positive/negative PC probes | 8 |
| Windows virtual-unwind caller RIP/RSP/nonvolatile assertions | 8 |
| NC.3B.1 and NC.3B.2 historical suites | unchanged 4/4 and 12/12 |
| Stage 7A, NC.3A and inherited suites | unchanged, all pass |

Each case must have a unique ID and result. These are required minimums, not claims that any tests have run.

## 6. REA and Windows DLL policy

This target creates PE metadata; it does not need Windows DLL binaries copied into the repository or runtime package.

- Do not acquire, copy, bundle, rename, patch, or redistribute `ntdll.dll` or `Kernel32.dll`.
- Do not create lookalike/replacement DLLs or disguise binary provenance to claim anonymity. Recreating an OS DLL is not an anonymity technique and is out of scope.
- Use the Windows runner's OS-provided APIs. Microsoft API documentation identifies `RtlLookupFunctionEntry` and `RtlVirtualUnwind` with a documented `Kernel32.dll` requirement. Windows may internally load `ntdll.dll`; that is an OS implementation detail, not a Sharnou-distributed file.
- Intended Sharnou-distributed Windows DLL payload for this target: **0 files**. Do not report a final imported or process-loaded DLL count until the generated PE import table and actual Windows process module inventory have been inspected.
- REA applies to any external code/data/documentation copied, adapted, or redistributed. Use official public PE/API documentation as normative reference; implement the encoder and verifier independently. Record source identity, access date, exact use, transformation, and distribution/rights disposition. No DLL binary acquisition or copying is authorized or needed.

## 7. Evidence artifact

A deterministic ZIP must contain exact source/workflow SHAs; source hashes; generated PE fixtures and hashes; section and Exception Directory reports; decoded `.pdata`/`.xdata` inventories; positive/mutation results; Windows API observations; process exit codes and runner OS/build/architecture; complete PE import-table and process-module inventories distinguishing OS modules from shipped files; and a per-file size/SHA-256 manifest. Workflow must fail on missing evidence and must not silently skip OS qualification.

## 8. Stop conditions and dependency order

Stop as BLOCKED if prologue operations cannot be associated with exact function ranges, verifier parsing is not independent, Windows unwind results disagree with expected caller state, any frozen suite regresses, or exact-head evidence is incomplete.

Next dependencies remain NC.3B.4 bounded request/result wire ABI, NC.3B.5 CPUID emitter fixture with execution disabled, and NC.3B.6 final evidence-bound GO/NO-GO checkpoint. CPUID execution remains NO-GO until all prerequisites are separately accepted.

## 9. Normative references

- Microsoft x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- Microsoft PE format: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft `RtlLookupFunctionEntry`: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry
- Microsoft `RtlVirtualUnwind`: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind

**Disposition:** specification created only. No compiler implementation, DLL use, Windows qualification, test pass, or completion is claimed.
