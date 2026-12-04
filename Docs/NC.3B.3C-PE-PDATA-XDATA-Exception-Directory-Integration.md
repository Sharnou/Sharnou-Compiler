# NC.3B.3C — PE32+ .pdata/.xdata and Exception Directory Integration

**Status:** IMPLEMENTED / EXACT-HEAD WINDOWS LINKER QUALIFICATION PASS / NC.3B.3D AND OS UNWIND GATES PENDING  
**Parent:** NC.3B.3B Sharnou-native version-1 UNWIND_INFO encoder  
**Qualified encoder baseline:** `e0b2de783e07d09fd65467ae4ec99ff211ec1532` (NC.3B.3B exact-head Windows qualification PASS)  
**Original specification draft baseline:** `9234ed064d46852f464bb5efb9c4f73a81066c21`  
**Target:** AMD64 PE32+ EXE and restricted no-import DLL profile.

## 1. Objective

Integrate accepted function-range records and encoded version-1 unwind data into actual Sharnou-generated PE32+ images. Emit sorted 12-byte AMD64 RUNTIME_FUNCTION records in .pdata, their referenced aligned UNWIND_INFO records in .xdata, and populate Optional Header DataDirectory index 3 (Exception Directory).

The linker must assign all final RVAs after the final code/section layout. The encoder from NC.3B.3B must remain relocation-independent and must not guess final PE RVAs.


## 1A. Predecessor acceptance record

NC.3B.3B is no longer a specification-only dependency. The deterministic flags-zero encoder and compiler-sidecar integration passed the final docs-bearing exact-head Windows workflow:

- Exact source head: `e0b2de783e07d09fd65467ae4ec99ff211ec1532`.
- Workflow run: [47433915083](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47433915083), success; 20/20 workflow steps completed.
- Encoder suite: 54 passed, 0 failed.
- NC.3B.3A ownership verifier and all inherited frozen regressions passed on that exact head.
- Encoder artifact: ID `15895670604`, SHA-256 `8a07e0e3739f4c5d64642f434d1cd2f3dbbe4f11cbe5b8e8e402c30e04d3060c`.

The predecessor emits relocation-independent `.unwindinfo.bin` / `.unwindinfo.json` sidecars only. This contract is the next linker stage; it remains **NOT IMPLEMENTED** until the PE writer, linker map, and PE-level qualification below are complete.

## 2. Exact PE layout requirements

### 2.1 AMD64 RUNTIME_FUNCTION

Each record is exactly 12 bytes:

| Offset | Width | Field | Meaning |
|---:|---:|---|---|
| 0 | 4 | BeginAddress | Image-relative RVA of first byte of function range |
| 4 | 4 | EndAddress | Image-relative RVA immediately after function range |
| 8 | 4 | UnwindData | Image-relative RVA of DWORD-aligned UNWIND_INFO in .xdata |

All three values are unsigned 32-bit image-relative values. No absolute VA or base relocation is used for these three fields.

Records must be sorted in ascending BeginAddress order. Ranges must be nonempty and nonoverlapping. Each range must lie wholly within executable .text bytes and match one accepted function/phase range from NC.3B.3A.

### 2.2 Exception Directory

For PE32+ Optional Header:
- NumberOfRvaAndSizes is at least 4 (existing profile requires 16).
- DataDirectory index 3 begins at OptionalHeader + 112 + (3 * 8), which is OptionalHeader + 136.
- Exception VirtualAddress is the .pdata RVA.
- Exception Size is exactly runtimeFunctionCount * 12.
- Size must be divisible by 12.
- A PE with no nonleaf functions uses RVA=0, Size=0 and emits no empty fake function record.

The linker must not confuse the Exception Directory with the Base Relocation directory (index 5).

### 2.3 .pdata and .xdata sections

Append the two sections after all existing legacy sections to preserve existing section RVAs and fixed IAT target RVAs for the same code-size input:

- Executable legacy order: .text, .rdata, .idata, .reloc; append .pdata, .xdata.
- DynamicLibrary legacy order: .text, .rdata, .idata, .reloc, .edata; append .pdata, .xdata.

This yields six sections for the current EXE profile and seven for the current DynamicLibrary profile. If a different order becomes necessary, prove that every pre-existing section RVA, old IAT RVA, import descriptor, export RVA, relocation RVA, and emitted call target remains unchanged; do not rely on an untested section reorder.

.pdata and .xdata section requirements:
- DWORD alignment for every UNWIND_INFO record.
- FileAlignment padding for raw section size.
- SectionAlignment for virtual section addresses.
- Read-only initialized-data characteristics; no execute and no write bits.
- No empty section records to satisfy a superficial section-count check.
- .pdata raw bytes contain only the exact runtime-function array and deterministic zero padding.
- .xdata contains only accepted unwind records and deterministic zero padding.
- SizeOfImage, SizeOfInitializedData, section raw pointers, virtual sizes, and SizeOfHeaders/section table bounds must be updated consistently.

### 2.4 Leaf functions

A genuine leaf function that does not adjust RSP, call another function, or modify a nonvolatile register does not require a RUNTIME_FUNCTION entry. Initial expected leaf controls are the side-effect-free DllMain stub and the thread callback only after byte-level verification confirms their exact behavior.

Do not omit records for the normal Sharnou generated functions: they push RBP, allocate a frame, and are nonleaf. The executable entry is also a nonleaf range and must be described even though it terminates through ExitProcess.

## 3. Linker pipeline

1. Consume the final NC.3B.3A function/phase map and the NC.3B.3B encoded UNWIND_INFO record list.
2. Verify all code-range references point into finalized .text bytes and all function ranges are exclusive-end, non-overlapping, and correctly owned.
3. Compute .pdata record count with checked arithmetic; reject zero/overflow/record count mismatch.
4. Place .xdata records in deterministic function-ID order or another explicitly frozen stable order, DWORD aligning each record.
5. Assign each .xdata record final RVA.
6. Create a RUNTIME_FUNCTION record for each nonleaf code range, set the final xdata RVA, and sort the full table by BeginAddress.
7. Reject duplicate, overlapping, reversed or out-of-image records.
8. Build .pdata, .xdata, and section headers using checked alignment/size arithmetic.
9. Patch Exception Directory index 3, update image sizes, and serialize the full PE atomically.
10. Run the writer's internal PE structural validation against the staged candidate, then atomically publish only the staged test artifact from this milestone. Do not make the NC.3B.3C compiler path depend on the not-yet-implemented NC.3B.3D verifier. NC.3B.3D independently parses the staged serialized PE in the subsequent milestone; final NC.3B.3C acceptance/merge remains blocked until that independent verifier passes. On any writer or internal-validation failure, delete the temporary candidate and retain source bytes unchanged.
11. Emit a link-map report binding each function ID, code RVA range, runtime-function record index, unwind RVA, unwind record digest, and PE SHA-256.

The linker must produce deterministic section ordering, record ordering, raw padding, and file bytes for the same source/compiler input.

## 4. Preserve legacy PE contracts

The import table is not part of this milestone. Specifically:
- Keep the four existing EXE DLL names and the existing 25 named API imports unchanged.
- Keep every existing import descriptor, lookup thunk, IAT RVA, import-by-name record, and call target unchanged.
- Keep the restricted DynamicLibrary import directory and IAT all-zero.
- Keep the DLL export profile and every existing export name/ordinal/function RVA stable for the same source input.
- Keep Base Relocation Directory index 5 and its current semantics unchanged.
- Do not add ntdll.dll, any new API import, or any runtime DLL payload.

The existing verifier's hard-coded 4/5 section counts must be updated only as part of the accepted PE layout change. The updated verifier's full independent checks are NC.3B.3D, not a self-certification by the writer.

## 5. Required outputs and deterministic map

The linker produces:
- PE image.
- Function-to-RUNTIME_FUNCTION link map.
- .pdata byte inventory.
- .xdata byte inventory and per-record decoder output.
- Section layout report.
- DataDirectory[3] and DataDirectory[5] report.
- Full import/export inventory proving legacy bindings are unchanged.
- Per-file SHA-256 and size manifest.

Every report must bind the source compiler SHA, test harness SHA, and exact commit SHA.

## 6. Tests

### Positive PE matrix
1. EXE with only entrypoint nonleaf record.
2. DLL with one exported nonleaf function and leaf DllMain.
3. DLL with multiple exported functions with different frame sizes.
4. Multiple nonleaf functions plus a genuine leaf callback.
5. No-split v1 control: each nonleaf function has one complete function range and one flags-zero unwind record; reject any proposed CHAININFO or overlapping fragment.
6. Large-frame (>4 KiB) stack-probed function, with matching stack allocation and unwind record.
7. No-nonleaf control with Exception Directory RVA=0, Size=0.

### Linker/layout mutation controls
- Exception directory RVA/size mispatch.
- .pdata not 12-byte multiple.
- .xdata record unaligned.
- UnwindData RVA outside .xdata.
- Begin/End RVAs outside .text.
- Unsorted or overlapping function records.
- Duplicate function entry.
- FileAlignment/SectionAlignment arithmetic overflow.
- Section count/header overflow.
- IAT/reloc/export RVA drift from baseline.
- Import descriptor count or API inventory drift.
- Nonzero DLL .idata import content.

Minimum: 20 named tests, zero skipped, with independent expected/actual maps.

## 7. Hard gates

- NC.3B.3A must be accepted: function-specific failure paths, legal Windows x64 epilogues, and body nonvolatile-register state intervals are resolved.
- NC.3B.3B encoder golden tests must pass.
- No code is declared OS-unwindable merely because the linker generated records.
- NC.3B.3C's writer must produce a staged candidate and perform self-contained structural checks without a circular dependency on the later verifier.
- NC.3B.3D must independently validate the staged serialized image before NC.3B.3C is accepted or merged.
- NC.3B.3E must prove Windows recognizes and executes the corresponding unwind operations.
- No CPUID/XGETBV instruction emitted or executed.
- No added import or DLL dependency; no original DLL copied or bundled.
- All prior frozen baselines and evidence must remain unchanged.

## 8. Normative references

- Microsoft PE Format / .pdata: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- Microsoft x64 prolog and epilog: https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog



## 9. Source implementation and exact-head Windows qualification

**Implementation status:** the Sharnou compiler now integrates NC.3B.3B UNWIND_INFO sidecars into actual generated AMD64 PE32+ DLL and EXE images. This implementation assigns final image RVAs only after legacy sections and final .text ranges are known.

### 9.1 Implemented source and validation components

- `Stage0/NC3B3CPeExceptionIntegrate.ps1` — checks the exact ownership ledger and encoder sidecars; assigns final RVAs; builds sorted 12-byte `RUNTIME_FUNCTION` records; appends `.pdata` and `.xdata`; patches Exception Directory index 3; emits a function link map; and rejects mismatched source/text/sidecar digests.
- `Stage0/SharnouCompiler.ps1` — invokes the linker integration after NC.3B.3A ownership verification and NC.3B.3B encoding. Partial images and all sidecars are deleted on integration failure.
- `Tools/SharnouPEVerify.ps1` — validates both legacy-only intermediate images and final six-/seven-section images, including PE directory fields, section ordering, RUNTIME_FUNCTION bounds/order, UNWIND_INFO headers/opcodes/CodeOffsets, and section permissions.
- `Tests/Test-NC3B3C-PeExceptionDirectory.ps1` — verifies actual linked DLL/EXE metadata and performs malformed-image parser tests. Mutated images are never executed.
- `Tests/Test-NC3B3BUnwindEncoder.ps1` — carries forward encoder byte oracles and actual end-to-end compiler fixtures through final PE integration.
- `Schemas/NC3B/PE-Runtime-Function-Link-Map-v1.schema.json` — describes function mappings, section layout, directories and SHA-256 provenance.
- `.github/workflows/nc3b3b-unwind-encoder.yml` — exact-head Windows workflow for the complete NC.3B.3C chain and frozen regressions.

### 9.2 Exact-head Windows evidence

**Canonical pull-request workflow:** [Run #31 — 47437206606](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47437206606)  
**Exact source head:** `581bcabb98e4b7f61ceb6e24465e1da6f0686c5a`  
**Event:** `pull_request`  
**Conclusion:** `success`; all 21 workflow and post-job steps completed. There were zero failed steps and zero skipped steps.

The encoder-plus-linker fixture suite recorded **64 passed, 0 failed**:
- DLL fixture: four runtime-function entries; final PE verifier PASS.
- EXE fixture: one runtime-function entry; final PE verifier PASS.
- The sidecar records were converted into final image-relative RVA fields only after final code/section layout.
- Both final images contain .pdata/.xdata and a populated Exception Directory index 3.

The dedicated NC.3B.3C structural and malformed-metadata test suite recorded **42 passed, 0 failed**. It checked positive EXE/DLL section layout and directory consistency, read-only section attributes, alignment, runtime-function ordering/ranges, unwind pointers, legacy relocation and import invariants, and rejected the adversarial directory/section/range/opcode mutations. The mutation fixtures were used only as verifier inputs and were not executed.

### 9.3 Inherited frozen regression matrix on the same exact head

| Suite | Result |
|---|---:|
| NC.3B.3A ownership/prologue/epilogue | 57 passed / 0 failed / 0 skipped |
| NC.3A contract | 62 / 62 |
| R2.6 | 170 / 170 |
| R2.7.1–R2.7.10 | 158 / 158 |
| Stage 7A | 23 / 23 |
| NC.3B.1 stack probe | 4 / 4 |
| NC.3B.2 RBX ABI + caller sentinel | 12 / 12 |
| PE32+ DLL export profile | 26 / 26 |
| Native DLL host invocation | 33 / 33 |
| Win64 string pointer/length ABI | 11 / 11 |

**Exact-head evidence artifact:** `nc3b3b-unwind-encoder-47437195261-attempt-1`  
Artifact ID: `15894548795` · Size: `146,673` bytes · SHA-256: `d37179ee6b9fd49a3ce59027f2c7e48f48955c2bca47abecda017a3184cef2a3`.

The canonical pull-request event re-ran that same exact source head in run #31. Its artifact is `nc3b3b-unwind-encoder-47437206606-attempt-1`, artifact ID `15895033620`, size `146,695` bytes, SHA-256 `16d2000d86da647829c6867bf83c8fab101b9e4b10593aad4e71a699a1abd10a`.

### 9.4 Acceptance boundary

**NC.3B.3C writer implementation and exact-head Windows linker qualification: PASS** at `581bcabb98e4b7f61ceb6e24465e1da6f0686c5a`.

This is not the final unwind acceptance decision:
- The NC.3B.3D verifier must independently parse the final serialized PE, not reuse the writer's code or trust its link-map.
- NC.3B.3E must use Windows `RtlLookupFunctionEntry` and `RtlVirtualUnwind` to prove actual OS lookup and virtual-unwind behavior on the generated static image records.
- No language-specific SEH interoperability is claimed.
- No CPUID/XGETBV or import-table changes are authorized.
- PR #161 remains OPEN / DRAFT / UNMERGED pending the independent NC.3B.3D gate and formal review.

