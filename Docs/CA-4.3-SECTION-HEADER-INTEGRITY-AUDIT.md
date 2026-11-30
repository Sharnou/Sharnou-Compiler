# CA-4.3 — PE section-header extent and permission integrity audit

**Status: PRE-FIX WINDOWS AUDIT COMPLETE — 3/3 malformed mutations accepted by the unchanged verifier. Audit-only; no verifier repair is included.**

## Objective

Probe three independent Stage0 PE section-header invariants using a freshly compiler-generated and independently accepted AMD64 PE32+ baseline. Each mutant is a byte-for-byte copy of the same baseline with exactly one DWORD field changed. The audit retains the baseline, every mutated PE, the pre-fix verifier result, source hashes and a machine-readable report.

## Mutations

1. **SizeOfHeaders under-reports the section table.** Set OptionalHeader.SizeOfHeaders to the greatest FileAlignment multiple strictly below the end of the complete section-header table. The mutation is only valid if every section PointerToRawData remains at or after the reduced header extent. The declared header extent therefore ends before all section headers, while raw sections still begin outside it.
2. **Executable .idata.** Add IMAGE_SCN_MEM_EXECUTE to the existing .idata Characteristics without changing its read/write properties, section extents or import contents.
3. **Writable .reloc.** Add IMAGE_SCN_MEM_WRITE to the existing .reloc Characteristics while preserving its current initialized-data/read/Discardable flags and all relocation bytes.

These are separate compiler-contract probes. The audit does not assume a finding: a mutation counts as a reproduced gap only if the unchanged verifier accepts the malformed image. If a mutation is rejected, the report records the observed diagnostic and that invariant is not reported as a verifier gap.

## Scope and preservation

- The audit only mutates copies of a clean generated PE; Stage0 compiler and Tools/SharnouPEVerify.ps1 are read-only inputs.
- CA-4.2 entrypoint/unwind enforcement remains in the parent branch and is rerun as an inherited negative test.
- CA-2.2 bounded frontend regression, H.4.0-B/C/D ABI and OS-unwind checks, and the unchanged E.3.2 frozen five-suite reference run in the same Windows workflow.
- The frozen E.3.2 reference remains exactly 83 executed, 83 passed, 0 failed, 0 skipped. Original archive, sidecar, verifier and five test-driver hashes remain pinned. The original historical compiler replay remains separately preserved at 79 executed / 36 passed / 43 failed / 0 skipped.
- No default-branch update, baseline promotion, PR merge or release is authorized.

## Separate repair contract

If Windows reproduces accepted malformed images, repair them in a new CA-4.4 PR, not in this audit. The repair must enforce the complete PE header/section-table extent and the reviewed Stage0 section permission contract, then convert each pre-fix mutation into a specific negative test while retaining a clean compiler-generated positive control. Require exact-head Windows qualification and the unchanged E.3.2 83/83 frozen reference before marking a repair qualified.

## Exact-head Windows result and raw evidence inspection

Exact-head Windows workflow [46428342466](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466) completed SUCCESS on tested audit head `0be3d0af3d566df7a8117cf8aa1407bc3423137b`. CA-4.3's mutation step passed and all three one-DWORD mutants were accepted by the unchanged verifier.

Artifact [15383715990](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466/artifacts/15383715990) is 6,872 bytes, SHA-256 `e0bceba17275279c2557f75ed965836274a5e63b0f228322775754100792c138`. Its report `ca4-3-section-header-audit.v1.json` SHA-256 is `7eca0d55b7f489c3d10c9a0a6c07a74af71f89b8e37a879296db3ce76c7d93c0`. The ZIP contains the baseline and all three mutated PE images; each image's actual bytes and SHA-256 were independently verified against the report. Disposition: `THREE_SECTION_HEADER_GAPS_CONFIRMED`, 3 accepted, 0 rejected.

The same complete Windows workflow reran the E.3.2 frozen reference at **83/83** in artifact [15384026825](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466/artifacts/15384026825). The unmodified historical M1-M6 replay remains separately preserved at 79 executed / 36 passed / 43 failed / 0 skipped in artifact [15384566782](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466/artifacts/15384566782).

## Current disposition

- CA-4.3 pre-fix audit: COMPLETE; three verifier contract gaps confirmed on Windows.
- CA-4.4 isolated repair: separate draft PR #94; it must reject all three exact mutants while preserving acceptance of the clean compiler-generated PE.
- The E.3.2 83/83 frozen reference is unchanged; the historical 79/36/43/0 replay is preserved.
- PR #93 remains OPEN / DRAFT / UNMERGED. No verifier repair is included in this audit PR; no baseline promotion, default-branch change, merge or release is authorized.
