# NC.3B.3 — Windows x64 Unwind Metadata Readiness and Implementation Design

**Review date:** 2026-12-04  
**Review baseline:** 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e  
**Status:** DESIGN REVIEW COMPLETE / IMPLEMENTATION NOT STARTED / NOT WINDOWS-QUALIFIED  
**Tracking:** [NC.3B issue #151](https://github.com/Sharnou/Sharnou-Compiler/issues/151)

## 1. Decision

The Sharnou PE writer currently emits no PE32+ Exception Directory, .pdata section, or .xdata section. The compiler emits stack frames and calls, so generated functions are nonleaf functions and cannot be treated as leaf routines by the Windows x64 unwinder. Microsoft specifies that table-based exception handling requires a RUNTIME_FUNCTION entry for functions that allocate stack or call another function. A missing entry causes unreliable exception handling/debugging. citeturn514491view0

**NC.3B.3 is the next blocking engineering target. CPUID remains unauthorized.**

This review finds that the current RBP-based frame can be described by normal UNWIND_INFO; the fixed frame size being greater than 240 bytes is not, by itself, a blocker. The frame-register offset is the offset at the point RBP is established. Sharnou sets RBP equal to RSP after PUSH RBP and before the fixed allocation, so the corresponding frame offset is zero. The later allocation is represented separately by UWOP_ALLOC_LARGE. This follows the documented prologue model and must still be proven by the Sharnou implementation and OS unwind tests. citeturn514491view0turn342653search0

## 2. Existing source facts

### 2.1 Prologue and epilogue

Current Stage0/SharnouCompiler.ps1 emits this prologue:

1. PUSH RBP.
2. MOV RBP,RSP.
3. Sharnou-owned page probing (for fixed frames >= 0x1000), using volatile RAX/R10 and touching the intervening pages before changing RSP.
4. SUB RSP,FrameSize.
5. Spill incoming arguments into RBP-relative frame slots.

Current epilogue is MOV RSP,RBP; POP RBP; RET. The final epilogue form must be validated against Microsoft's documented x64 epilog grammar; prefer a recognized LEA RSP,constant[frame-register] form if that is the valid equivalent for the selected frame layout. The emitter must preserve exact stack alignment and saved-register order.

### 2.2 Current PE layout

The current linker emits:
- EXE: .text, .rdata, .idata, .reloc (4 sections).
- DynamicLibrary: .text, .rdata, .idata, .reloc, .edata (5 sections).

The PE optional header declares 16 data directories. The Exception Directory is data-directory index 3 at optional-header offsets +136/+140 and is currently left zero. The current PE verifier enforces the existing 4/5-section layout and does not parse a populated Exception Directory or validate runtime-function tables.

### 2.3 Function boundaries and failure paths

The compiler currently marks a start label for each declared function, but does not record a corresponding end label or per-function unwind record. DynamicLibrary runtime failures jump to one shared __runtime_fail tail, which uses the current function's RBP frame to return zero. A single table entry cannot safely describe that one shared address for multiple functions with potentially different frame layouts. This code-layout problem must be fixed before function-table coverage can be claimed.

## 3. Canonical PE unwind representation

### 3.1 RUNTIME_FUNCTION and section layout

For each generated nonleaf function, emit one DWORD-aligned 12-byte RUNTIME_FUNCTION record:
- BeginAddress: function-start RVA relative to image base.
- EndAddress: first byte after function range, image-relative.
- UnwindData: RVA of its UNWIND_INFO record, image-relative.

Records must be sorted by BeginAddress and have valid, non-overlapping function ranges. RUNTIME_FUNCTION entries are placed in read-only, non-executable .pdata. UNWIND_INFO records are 4-byte aligned in read-only, non-executable .xdata. The PE Exception Directory (data-directory index 3) points to the .pdata range and byte size. These are PE image-relative offsets, not absolute virtual addresses. citeturn514491view0

Proposed section order:
- EXE: .text, .rdata, .idata, .reloc, .pdata, .xdata.
- DLL: .text, .rdata, .idata, .reloc, .pdata, .xdata, .edata.

The linker must calculate final RVAs and raw offsets before writing the directory or any function-table entry. It must update NumberOfSections, SizeOfImage, SizeOfInitializedData, section table positions, raw pointers, and the Exception Directory as one coordinated operation. DLL .idata remains all-zero / no OS imports.

### 3.2 UNWIND_INFO for the current fixed-frame prologue

The normal current prologue has the following unwindable effects:
- PUSH RBP: UWOP_PUSH_NONVOL, operation info RBP register number 5, code offset 1.
- MOV RBP,RSP: UWOP_SET_FPREG, code offset 4, frame register RBP (5), frame offset zero.
- SUB RSP,FrameSize: UWOP_ALLOC_LARGE. Use operation info 0 with allocation/8 in one following 16-bit slot for 136 through 512K-8 bytes; use operation info 1 with the unscaled allocation in two following slots for allocations from 512K through 4GB-8 bytes.
- Any nonvolatile register saved by MOV during the prologue (for example RBX) is represented by UWOP_SAVE_NONVOL or UWOP_SAVE_NONVOL_FAR, using the register number and stack offset. If this save is required for the CPUID function, make it part of that function's declared prologue so the OS can recover it at any instruction in the body.

Unwind operation entries are sorted by descending prologue code offset. Multi-slot operations contribute their additional slots to CountOfCodes, and the code array is padded to an even number of slots before any following optional data. Prologue size must fit the one-byte SizeOfProlog field (maximum 255 bytes). The current page probe only uses volatile RAX/R10 before SUB RSP and does not change RSP while probing; those volatile operations do not require saved-register unwind operations. The page-probe SUB RSP itself must be represented as the allocation operation at its exact instruction-end offset. citeturn514491view0turn342653search1

### 3.3 Nonvolatile RBX save placement

The current B.2 test intrinsic saves RBX in its function body, not in the prologue. That test proves normal return preservation but does not produce a complete unwind description for a fault/exception that occurs while the test function has RBX clobbered.

For the actual CPUID adapter, reserve the RBX save slot in the frame and emit the RBX save at the end of the prologue before the CPUID instruction can run. Record it with UWOP_SAVE_NONVOL or its FAR form. The CPUID sequence must then:
1. preserve original RBX in that declared frame slot;
2. execute CPUID with exact leaf/subleaf inputs;
3. copy the four output registers to temporary result staging before changing any of them;
4. write the EAX/EBX/ECX/EDX record to the validated output buffer;
5. restore caller RBX;
6. return only after output staging and restoration are complete.

This is a future B.5/B.6 ordering requirement, not current implementation.

### 3.4 Function-range and shared-failure-tail correction

The linker needs explicit function records containing code start, code end, prologue end, frame size, frame-register information, nonvolatile saves and unwind-code records.

For DynamicLibrary output, replace the shared __runtime_fail epilogue with per-function failure epilogues inside each function's own code range, or implement formally split function ranges with valid chained unwind info. The simpler first implementation is a function-local failure tail:
- each function's arithmetic/builtin error branches resolve to its own fail label;
- the fail label emits EAX=0 and the same function's recognized epilogue;
- EndAddress includes both the normal return and local failure tail;
- next function begins after that end.

Do not emit overlapping RUNTIME_FUNCTION ranges, and do not claim the shared tail is a leaf. The current shared tail relies on caller-specific RBP and therefore cannot be described by one fixed unwind record for all generated function frames.

### 3.5 Leaf entry points

The restricted DLL DllMain stub and the worker callback appear to be leaf routines (no frame allocation and no calls). They may remain without individual table entries only if byte-level tests and verifier checks prove that each uses only volatile registers, does not change RSP except for normal return, and does not overwrite a nonvolatile register. All user-exported functions and the executable entry point that allocate stack or call must have table entries. Microsoft's unwinder assumes an address without a function-table entry is a leaf and uses [RSP] as the return address. citeturn514491view0

## 4. PE verifier requirements

Extend Tools/SharnouPEVerify.ps1 to validate both Executable and DynamicLibrary profiles:
1. Exact section names/counts, alignment, sizes, flags, raw-pointer ranges and non-overlap for .pdata/.xdata.
2. Exception Directory data-directory index 3 must be nonzero and must map exactly within .pdata; directory size must be a multiple of 12.
3. RUNTIME_FUNCTION entries are sorted, each BeginAddress < EndAddress, each function range lies within .text, entries do not overlap, and every nonleaf function/exported function start is covered.
4. Every UnwindData RVA points to a DWORD-aligned UNWIND_INFO within .xdata.
5. UNWIND_INFO version/flags are valid, SizeOfProlog <= 255, CountOfCodes fits the .xdata record, the code slots are padded correctly, code offsets are descending and within the prologue, frame register/offset is valid, and all supported operation codes have the correct number of trailing slots.
6. UWOP_ALLOC_LARGE size equals the actual compiler FrameSize and is encoded using the correct short/long form.
7. UWOP_PUSH_NONVOL / UWOP_SAVE_NONVOL records match actual prologue bytes, including RBP and any RBX save; saved offsets are aligned and inside the allocated frame.
8. DLL profile still has no import/IAT directories and no nonzero .idata payload; the new unwind sections must not add OS imports.
9. Hostile-image tests mutate the Exception Directory RVA/size, .pdata sorting/entry ranges, .xdata pointers, code counts, opcodes, offsets, and function coverage; verifier must reject each malformed image.

## 5. Windows OS qualification

A successful static PE parse is necessary but not sufficient. Add a dedicated Windows x64 test:
- compile a Sharnou-generated DLL with at least two nonleaf functions having different frame sizes and a function that saves RBX in its prologue;
- LoadLibraryW the DLL and call RtlLookupFunctionEntry for code addresses in each function body, prologue, normal epilogue and function-local failure tail;
- use RtlVirtualUnwind with synthetic CONTEXT records at selected instruction offsets to recover caller RIP/RSP/RBP/RBX and compare with sentinel/expected values;
- exercise unwind while the CPUID-like test intrinsic deliberately has RBX clobbered after its prologue save (still no CPUID instruction);
- use a guarded exception/unwind fixture to prove the OS can walk past a Sharnou nonleaf function into the host caller; do not rely solely on the test thunk's own function table;
- unregister any host dynamic function tables and free allocated memory in finally/cleanup paths.

A passing test must demonstrate that the Sharnou module's own .pdata/.xdata is discovered by the OS and that the documented prologue state is unwound correctly.

## 6. Acceptance matrix

| Gate | Current disposition | Required evidence |
|---|---|---|
| PE Exception Directory | NOT IMPLEMENTED | Directory 3 points to .pdata; verifier validates exact boundaries |
| .pdata runtime-function table | NOT IMPLEMENTED | Sorted, complete function ranges for generated nonleaf functions |
| .xdata records | NOT IMPLEMENTED | Version 1 records with correct unwind opcodes/slots |
| Current prologue encoding | DESIGN CANDIDATE | PUSH RBP / MOV RBP,RSP / page probe / SUB RSP maps to valid unwind operations |
| RBX body save in B.2 test | NOT UNWIND-DESCRIBED | CPUID function must save RBX in prologue or use a validated chained range |
| Shared DLL failure tail | NOT QUALIFIED | Move to per-function tails or formally split/chained ranges |
| Leaf DllMain/worker | STATIC CANDIDATE ONLY | Prove exact leaf bytes and no nonvolatile modification |
| PE mutation tests | NOT IMPLEMENTED | Adversarial malformed unwind-directory/table/record cases |
| OS lookup/unwind | NOT RUN | RtlLookupFunctionEntry + RtlVirtualUnwind + real walk/exception test |

## 7. NC.3B.3 exit gates

1. Freeze the unwind metadata schema and per-function linker data model.
2. Implement non-overlapping code ranges and per-function DynamicLibrary error epilogues.
3. Emit .pdata/.xdata and PE Exception Directory for every generated nonleaf entry point.
4. Extend the PE verifier and hostile-image mutation tests.
5. Keep the R2.6 170, R2.7.1–R2.7.10 158 and Stage 7A 23 frozen baselines unchanged.
6. Run NC.3A 62/62, NC.3B.1 stack probe, NC.3B.2 RBX caller sentinel, all existing PE/DLL/ABI tests, plus new unwind tests on the exact candidate head.
7. Confirm no third-party toolchain, compiler, assembler, linker, C++ wrapper, CMake, external runtime or new DLL import was introduced.
8. Keep CPUID/XGETBV execution disabled; this milestone qualifies only OS unwind behavior.

**NC.3B.3 is a mandatory blocker before actual CPUID.** NC.3B.4 wire-ABI design may proceed in parallel as a static contract, but CPUID instruction emission or execution remains unauthorized.

## 8. Sources and provenance

Microsoft Learn, x64 exception handling:
- RUNTIME_FUNCTION table entries, .pdata/.xdata layout, image-relative RVAs, UNWIND_INFO fields, unwind operation codes, stack allocation encodings, chained unwind records and the OS unwind procedure: [official documentation](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64?view=msvc-170). citeturn514491view0

No Microsoft source code was copied into Sharnou. This review uses public technical documentation for ABI requirements; REA remains mandatory for any copied/adapted/redistributed source, data or documentation.

No CPUID or XGETBV instruction was emitted or executed. E.3.6.5 admission remains blocked; E.3.6.6 blocked; E.3.6.7 remains 0 / NOT_FROZEN; Decoder A/B unauthorized; DPRB not run; E.3.6.11 incomplete.
