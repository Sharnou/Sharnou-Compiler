# CA-4.4 — PE header extent and section permission repair

**Status: EXACT-HEAD WINDOWS QUALIFICATION PASS. Three pre-fix malformed section-header/permission mutations are rejected; clean baseline accepted.**

## Confirmed pre-fix evidence

CA-4.3 pre-fix Windows mutation run [46428342466](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466) retained a compiler-generated clean AMD64 PE32+ baseline and three one-field mutants accepted by the old verifier. The baseline is 7,680 bytes, SHA-256 `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`; section table ends at file offset `0x278`; FileAlignment is `0x200`; SizeOfHeaders is `0x400`.

Pre-fix artifact [15383715990](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466/artifacts/15383715990), 6,872 bytes, SHA-256 `e0bceba17275279c2557f75ed965836274a5e63b0f228322775754100792c138`, contains all three malformed images and a parser/verifier observation report. Its disposition is `THREE_SECTION_HEADER_GAPS_CONFIRMED`: 3 mutations accepted, 0 rejected.

Findings:
- SizeOfHeaders changed from `0x400` to `0x200`, below the complete section-header-table end `0x278`, while every section raw pointer remained at or after `0x200`. Verifier accepted SHA-256 `8dc988c3af7a8d57ba068ada9bf793ae8c8e3d4158bdebf3b60bc8b3b1d88c25`.
- .idata Characteristics changed from `0xC0000040` to `0xE0000040` by adding execute permission. Verifier accepted SHA-256 `94a69d53502717f664af2853f5e1b6affa42a5536a6d070efedb3dab8b397578`.
- .reloc Characteristics changed from `0x42000040` to `0xC2000040` by adding write permission while retaining discardable. Verifier accepted SHA-256 `b7a1c4ade47a42096e24296b2fc4d555542dba85838d77ed4eccdb406c12c172`.

## Repair

`Tools/SharnouPEVerify.ps1` now applies three Stage0 image-contract checks:

1. It calculates the exclusive end of the complete section-header table, requires it to be file-backed, computes the required FileAlignment-rounded header extent, and requires OptionalHeader.SizeOfHeaders to equal that extent, be FileAlignment-aligned, and remain within the file.
2. `.idata` must have both read and write characteristics and must not have IMAGE_SCN_MEM_EXECUTE.
3. `.reloc` must be initialized read-only data, carry IMAGE_SCN_MEM_DISCARDABLE, and must not carry write or execute characteristics.

The candidate changes no Stage0 emitter, PE layout, import arrays, relocation contents, stack-probe code, or runtime ABI. It changes only the verifier contract and the audit test runner's post-fix mode.

## Regression strategy

`Tests/PEVerifier/Test-SectionHeaderIntegrityAudit.ps1` preserves the same three byte mutations and can operate in two modes:
- Default pre-fix audit mode requires the unchanged verifier to accept all three mutations; this is the immutable CA-4.3 observation.
- `-RequireRejection` mode requires the clean baseline to pass and every malformed mutation to fail with its specific expected diagnostic. CA-4.4 uses this mode.

The exact-head Windows workflow also reruns CA-2.2, CA-4.2 entrypoint/unwind mutations, H.4.0-B/C/D, CA-1 and the frozen E.3.2 candidate replay, plus the unmodified historical replay. Acceptance requires all three CA-4.3 mutations to be rejected, E.3.2 exactly 83/83, and the original replay still 79 executed / 36 passed / 43 failed / 0 skipped.

## Scope controls

The original pre-fix audit artifact remains immutable. The frozen E.3.2 archive, sidecar, archived verifier, original test drivers and accepted evidence are not rewritten. This is a separate repair candidate stacked on the CA-4.3 audit branch. It does not authorize baseline promotion, default-branch modification, merge or release.

## Exact-head Windows qualification — PASS

Exact-head Windows workflow [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) completed SUCCESS on tested code head `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`. CA-4.4's post-fix mutation step, CA-4.2, CA-2.2, H.4.0-B/C/D, E.1/E.2, E.3.1 capture, the historical replay, the E.3.2 Fix1 replay and the final E.3.2 evidence gate all succeeded.

Post-fix artifact [15384751649](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15384751649): 6,990 bytes; ZIP SHA-256 `660225a0ef0de2b8b15f91ba77d1898753586d3368f30fa2043dbe9c24a07271`. Embedded JSON report `ca4-4-section-header-fix.v1.json` SHA-256 `88506817932d7e6b5ce188a0b5b0c3d71364ab3b38a0b0bead9bbcb0009633df`. The clean 7,680-byte compiler-generated baseline was accepted. All three exact pre-fix mutation images were rejected with their specific diagnostics; zero accepted, three rejected, seven assertions.

The post-fix verifier source SHA-256 in the report is `283ac681456a63c277a81a73348efd606a5646711170d3dd77a622950c5d540a`. The compiler, verifier and frozen E.3.2 reference were not modified by the test harness.

The same full workflow reran the frozen E.3.2 reference: artifact [15382838709](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15382838709), 120,737 bytes, SHA-256 `4dc1e88a9f7939e70c6f6412d650cee30e9c96a378104b74fc9116f8d52b3f69`, exactly 83 executed, 83 passed, 0 failed, 0 skipped. All 44 generated-PE inventory records and 64 evidence-file inventory records independently matched ZIP member sizes and hashes. Original archive and sidecar verification passed; archived verifier and five original suite-driver hashes remained unchanged.

The same run preserved the original unmodified M1-M6 failure in artifact [15383013425](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15383013425), 59,233 bytes, SHA-256 `7dda6e103dbf1867d5c4a9b88c313ac7de05519295704dd57e3675d0e531828d`: 79 executed, 36 passed, 43 failed, 0 skipped.

## Current disposition

- CA-4.3 pre-fix audit: COMPLETE; three verifier gaps confirmed.
- CA-4.4 section-header/permission repair: WINDOWS-QUALIFIED on isolated candidate PR #94.
- CA-4.4 mutation suite: clean positive control accepted; all three negative mutations rejected with exact diagnostics.
- E.3.2 frozen reference: 83/83 retained and rerun; original historical replay 79/36/43/0 retained.
- PR #94 remains OPEN / DRAFT / UNMERGED. No default-branch update, baseline promotion, merge or release is authorized. CA-4 remains a broader audit family; relocation, data-directory, .pdata/.xdata and unwind metadata mutation families remain open.
