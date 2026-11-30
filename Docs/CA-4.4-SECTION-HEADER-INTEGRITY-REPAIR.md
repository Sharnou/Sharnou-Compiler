# CA-4.4 — PE header extent and section permission repair

**Status at source creation: isolated verifier candidate implemented; exact-head Windows qualification pending.**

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

## Current disposition

CA-4.3 confirmed three verifier gaps. CA-4.4 is implemented as an isolated verifier candidate; exact-head Windows qualification and artifact inspection are pending.