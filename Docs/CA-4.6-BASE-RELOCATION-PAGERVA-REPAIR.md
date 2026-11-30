# CA-4.6 - Base-relocation PageRVA alignment repair

**Status: EXACT-HEAD WINDOWS QUALIFICATION PASS — ISOLATED CANDIDATE ONLY. PR #96 remains OPEN / DRAFT / UNMERGED.**

## Confirmed pre-fix evidence

CA-4.5 Windows audit run [46432757154](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154) passed on exact head `867da8c6878e97a7f871eb788c5a9ec872896787`. It found one malformed relocation block accepted by the CA-4.4 verifier: PageRVA changed from `0x2000` to `0x1FF8` while the DIR64 entry changed from `0xA000` to `0xA008`, preserving the effective target at `.rdata` RVA `0x2000`.

Pre-fix audit artifact [15386065682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154/artifacts/15386065682), 8,567 bytes, ZIP SHA-256 `b875d104344a8b7d7f9f1ada66d3b1340b31362b56ad0dda94275d860eaaeb40`; embedded JSON SHA-256 `c7ddb6230badd24fc962377489e7bc9c3ecb872d0c5bf2781d6304fa54fb45be`. It retains the clean baseline and four individual mutants. One accepted mutation, three guard controls rejected, zero expectation mismatches.

## Narrow repair

`Tools/SharnouPEVerify.ps1` now requires each Stage0 base-relocation block's `IMAGE_BASE_RELOCATION.VirtualAddress` (PageRVA) to be aligned to the PE relocation page size of 4 KiB. The failure diagnostic is:

`PE verification failed: Base relocation block PageRVA is not 4-KiB aligned.`

The check is applied after the existing bounded relocation directory and fixed block-size validation, before decoding the relocation entry/target. It does not change Stage0 output, the relocation entry or target, the import layout, the stack-probe/unwind structures or the frozen M1-M6 suite.

## Post-fix mutation qualification

`Tests/PEVerifier/Test-RelocationBlockIntegrityAudit.ps1 -RequirePageAlignment` uses the same compiler-generated clean baseline and recreates the same four mutations from independent baseline copies:

1. Unaligned PageRVA `0x1FF8` / DIR64 entry `0xA008` with effective target preserved at `0x2000` - must reject with the new PageRVA diagnostic.
2. SizeOfBlock = 8 - must reject with the existing exact 12-byte block diagnostic.
3. SizeOfBlock = 11 - must reject with the existing exact 12-byte block diagnostic.
4. HIGHLOW type instead of DIR64 - must reject with the existing DIR64-anchor diagnostic.

The clean generated PE must be accepted. The test records separate expected/observed dispositions, exact rejection diagnostics, compiler/verifier/fixture hashes before and after, and a machine-readable CA-4.6 report. It fails if any mutation is accepted, if the wrong diagnostic occurs, or if a source input changes.

## Windows and frozen-reference gate

The repair is wired into the full exact-head Windows workflow, reusing CA-4.2, CA-4.4, CA-2.2 and H.4.0-B/C/D qualification. The frozen E.3.2 reference must still pass exactly 83 executed, 83 passed, zero failed, zero skipped, with 44 generated-PE inventory entries and 64 evidence inventory entries matching actual artifact hashes. The unmodified historical M1-M6 replay must remain separately preserved at 79 executed, 36 passed, 43 failed, zero skipped.

Do not mark CA-4.6 qualified until the exact-head Windows run completes SUCCESS and the post-fix mutation artifact, frozen Fix1 artifact and historical replay artifact are inspected.

## Scope and promotion controls

CA-4.5 remains an immutable pre-fix audit record in PR #95. CA-4.6 is a separate verifier-only repair candidate stacked on that audit. No compiler source, archive, sidecar, frozen suite driver, default branch, baseline authorization or release is changed by the candidate. PR #96 remains draft/open/unmerged unless the owner separately authorizes promotion.

## Additional exact-head Windows qualification — 2026-11-30

The CA-4.6 repair was rerun as an inherited post-fix gate on the CA-4.8 candidate stack at exact code head `a92516f52a6313be5405bf78fc41ceb323642de7`, Windows push workflow [46445275264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264). The CA-4.6 test and artifact-upload steps both completed SUCCESS.

Artifact [15391182336](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391182336) is 8,562 bytes; SHA-256 `3586f3e36b20469a7b3de1bc5a1730bc09d61306f168531661c913b86be328b3`. It records the clean compiler-generated PE accepted and all four relocation mutations rejected: unaligned PageRVA with preserved effective DIR64 target, SizeOfBlock 8, SizeOfBlock 11, and HIGHLOW instead of DIR64. The new PageRVA diagnostic was observed for the unaligned mutant; the existing exact-size and DIR64-anchor diagnostics remained effective. Result: zero accepted mutants, zero expectation mismatches, zero diagnostic mismatches. The same exact-head workflow passed E.3.2 at 83/83 and preserved the original replay at 79/36/43/0.

The candidate's broader exact-head PR and push workflows [46445287776](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445287776) and [46445275264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264) both completed SUCCESS. CA-4.6 remains a narrow, isolated verifier qualification; CA-4.9–CA-4.12 and CA-6 remain open. No merge, default-branch update, baseline promotion or release is authorized.
