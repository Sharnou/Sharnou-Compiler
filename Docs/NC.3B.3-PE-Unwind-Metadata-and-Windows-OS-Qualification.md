# NC.3B.3 — Sharnou-Native PE Unwind Metadata and Windows OS Qualification

**Status:** IMPLEMENTATION TARGET / NOT IMPLEMENTED / NOT QUALIFIED  
**Parent candidate:** NC.3B.2 exact candidate `2e303b5f27ca2da9a527b2a68dd23fbf015bebc1`  
**Architecture:** AMD64 PE32+ / Windows x64  
**Authorization boundary:** This milestone does not authorize CPUID/XGETBV emission or execution, hardware observation, merge, baseline promotion, or release.

## 1. Objective

Implement unwind metadata as a first-class output of the Sharnou-native PE emitter, then prove that Windows can locate and interpret the metadata for real Sharnou-generated functions. The deliverable is not satisfied by a hand-authored PE, a metadata-only mock, a third-party linker, or a test that merely parses bytes in PowerShell.

The compiler must derive unwind records from the same finalized machine-code/prologue model used to emit the function. It must not infer prologue operations by scanning arbitrary instruction bytes after code generation.

## 2. Normative PE32+ contract

For AMD64 PE32+:

- Optional Header DataDirectory index **3** is the Exception Directory.
- The directory references a sorted array of 12-byte `RUNTIME_FUNCTION` records in `.pdata`.
- Each record contains 32-bit image-relative RVAs: `BeginAddress`, `EndAddress` (exclusive), and `UnwindInfoAddress`.
- Each referenced `UNWIND_INFO` record resides in `.xdata`, is DWORD aligned, and uses version 1 for this milestone.
- The function table is sorted by `BeginAddress`; ranges must be nonempty, nonoverlapping, in-image, and resolve to executable function bytes. Every unwind RVA must resolve to a complete, correctly aligned record in the image.
- `UNWIND_INFO` unwind-code slots are in descending prologue-code-offset order. Multi-slot operations and even-slot padding must be encoded and bounded correctly.
- Exception Directory size must be a multiple of 12; an empty directory is represented consistently as RVA=0 and Size=0.

Initial supported operation set must be driven by emitted code and include every operation actually emitted by the admitted NC.3B fixtures, including stack allocation and nonvolatile-register saves/restores. For the current NC.3B stack-probe and RBX-preservation code, represent the final stack allocation using the correct `UWOP_ALLOC_LARGE` form when required, and represent an RBX save only when the actual prologue saves it in an unwindable location. Do not claim that page probing itself is a distinct unwind opcode: the unwind record describes the resulting stack/register state at each prologue offset.

Unsupported prologue forms must fail closed before PE output is committed. Do not emit guessed or incomplete unwind metadata.

## 3. Sharnou implementation work

1. Extend the compiler's internal function-emission record with finalized function RVA/range, prologue byte length, stack-allocation amount, saved nonvolatile-register locations, and instruction-boundary/code-offset mapping.
2. Add a Sharnou-owned AMD64 unwind encoder. Use checked arithmetic for all RVA, section, slot-count, alignment, and image-size calculations.
3. Emit `.xdata` records with deterministic layout and padding.
4. Emit sorted `.pdata` records after function layout is final; patch Exception Directory index 3 and section metadata atomically.
5. Extend the independent PE verifier to parse the Exception Directory, every function entry, and every referenced unwind record. Reject unsorted/duplicate/overlapping ranges, out-of-image RVAs, invalid opcodes/OpInfo, invalid code offsets, truncated multi-slot operands, bad padding/alignment, unsupported flags/versions, and inconsistent directory size.
6. Preserve the existing import-table layout and frozen Stage 7A / NC.3A / NC.3B.1 / NC.3B.2 tests. Do not modify historical frozen baselines to make this milestone pass.

## 4. Windows OS qualification

Run only on the existing GitHub-hosted Windows x64 runner and use its pre-provisioned OS APIs. No toolchain installation or user-PC installation is permitted.

For each actual Sharnou-generated fixture:

- Load the generated image as an executable test image using the existing native test harness path; record exact PE SHA-256 and image base.
- Query a PC in the body of each non-leaf function with `RtlLookupFunctionEntry`; require a non-null matching entry, expected image base, and exact `BeginAddress`/`EndAddress`/`UnwindInfoAddress`.
- Exercise `RtlVirtualUnwind` with a controlled x64 `CONTEXT` at representative body PCs and verify recovered caller RIP/RSP and nonvolatile RBX against independently established sentinels.
- Cover prologue and epilogue boundaries, including each emitted unwind-code offset. Where the OS API's documented contract treats an instruction as an epilogue/prologue boundary, test the corresponding legal PC positions rather than asserting an invalid mid-instruction state.
- Include leaf-function control (no table entry when it is genuinely a leaf with no stack/register state to unwind).
- Require a Windows-native negative control with a deliberately malformed metadata image to be rejected by the Sharnou verifier before it is mapped or executed. Never execute mutated malformed images.
- Retain raw test inputs, generated PE bytes, independent verifier report, OS observations, process exit status, and SHA-256 inventory in the artifact.

A verifier PASS is not an OS PASS. OS API lookup and virtual-unwind results are mandatory, and all evidence must bind to the exact tested commit SHA.

## 5. Test matrix and minimum acceptance

| Suite | Minimum required cases |
|---|---:|
| Encoder golden vectors (header, flags, slot ordering, alignment, multi-slot operands) | 12 |
| PE verifier positive fixtures (leaf, stack allocation, saved RBX, page-probed frame) | 4 |
| PE verifier mutations (directory index/size, sort/range, RVAs, opcode/OpInfo, code offsets, truncation, alignment, flags/version) | 20 |
| Windows RtlLookupFunctionEntry positive/negative PC probes | 8 |
| Windows RtlVirtualUnwind caller RIP/RSP/nonvolatile-register assertions | 8 |
| Regression: NC.3B.1 stack-probe 4/4 and NC.3B.2 RBX preservation 12/12 | unchanged, all pass |
| Existing Stage 7A, NC.3A, and inherited qualification suites | unchanged, all pass |

These are minimum case counts, not a claim that any tests have run. Each case must be independently named and reported; no aggregate-only green result.

## 6. DLL and REA policy

This milestone emits PE metadata; it does **not** require copying, bundling, renaming, patching, or redistributing Windows system DLLs.

- Do not copy `ntdll.dll` or `Kernel32.dll` into the repository, artifact, generated executable directory, or Sharnou runtime package.
- Do not create lookalike/replacement DLLs, alter Microsoft binaries, or disguise binary provenance to appear anonymous. Reimplementing or renaming an OS DLL is not an anonymity mechanism and is outside this target.
- Use the Windows OS-provided APIs from the Windows runner. The Microsoft API references identify `RtlLookupFunctionEntry` and `RtlVirtualUnwind` as Windows APIs with a documented `Kernel32.dll` requirement. The OS may internally load `ntdll.dll`; that is an OS implementation detail, not a Sharnou-distributed dependency.
- The target's intended repository/runtime DLL payload is **zero Windows DLL files**. The actual generated executable import table and process module inventory must be inspected before stating the final imported/loaded DLL count. Do not assume the generated PE imports either DLL without examining its import table.
- REA is required for any external code, binary, data, or documentation copied, adapted, or redistributed. For this milestone, use official public format/API documentation as normative references and implement the encoder/verifier independently. Record source URL, access date, exact portions used, transformation, and rights/distribution disposition. No Microsoft DLL binary acquisition or copying is authorized or needed.

## 7. Required evidence artifact

Produce a deterministic ZIP containing:

- exact source commit and workflow commit identities;
- compiler/test/workflow source hashes;
- every generated PE fixture and SHA-256;
- PE section and Exception Directory parse report;
- `.pdata` and `.xdata` decoded record inventory;
- verifier positive and mutation results;
- Windows OS API observations for lookup and virtual unwind;
- process exit codes, runner OS/build/architecture;
- complete DLL import-table inventory and module inventory, with system modules clearly distinguished from files shipped by Sharnou;
- artifact manifest with per-file size and SHA-256.

The workflow must fail if a required report, fixture, OS observation, or artifact is absent. It must not silently skip OS qualification.

## 8. Stop conditions and downstream dependencies

Stop and report BLOCKED if the compiler cannot associate exact prologue operations with emitted function ranges; if the verifier cannot independently parse the records; if Windows lookup/unwind disagrees with expected caller state; if any existing frozen suite regresses; or if exact-head evidence cannot be retained and independently checked.

NC.3B.3 completion does not authorize CPUID. Continue only in dependency order:

- NC.3B.4 — bounded request/result wire ABI and buffer ownership;
- NC.3B.5 — CPUID emitter fixture with execution disabled;
- NC.3B.6 — final evidence-bound GO/NO-GO checkpoint.

CPUID execution remains NO-GO until every prerequisite is separately accepted.

## 9. Public technical references

- Microsoft, x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- Microsoft, PE format: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft, RtlLookupFunctionEntry: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry
- Microsoft, RtlVirtualUnwind: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind

**Current disposition:** NC.3B.3 has been specified as the next executable engineering target. No compiler implementation, DLL use, Windows OS qualification, test pass, or completion is claimed by this document.
