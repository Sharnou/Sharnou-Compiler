# CA-4.3 — PE section-header extent and permission integrity audit

**Status at source creation: PRE-FIX WINDOWS MUTATION AUDIT PENDING. Audit-only; no verifier repair is included.**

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

## Current disposition

CA-4.3 is an audit-only candidate. No defect is confirmed until the exact-head Windows mutation report and its raw executable bytes are inspected.