# CA-4.8 — PE32+ ImageBase 64-KiB alignment repair

**Status: EXACT-HEAD WINDOWS QUALIFICATION PASS — ISOLATED CANDIDATE ONLY.**  
Repair PR: [#101](https://github.com/Sharnou/Sharnou-Compiler/pull/101), OPEN / DRAFT / UNMERGED.  
Tracking issue: [#100](https://github.com/Sharnou/Sharnou-Compiler/issues/100).  
Tested branch: `devagent-ca4-imagebase-fix-20261130`; exact tested code head: `a92516f52a6313be5405bf78fc41ceb323642de7`.

## Confirmed pre-fix defect

CA-4.7 audit run [46437733569](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46437733569) demonstrated that the unchanged verifier accepted an AMD64 PE32+ image with an unaligned preferred ImageBase when the relocation-backed .rdata anchor was updated consistently. The clean image used ImageBase `0x140000000`, entry RVA `0x1000`, anchor `0x140001000`. The accepted malformed mutation used ImageBase `0x140001000` (remainder `0x1000` modulo `0x10000`) and anchor `0x140002000`.

Pre-fix audit artifact [15388311448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46437733569/artifacts/15388311448), 6,951 bytes, SHA-256 `a8214eb5b422854158ebe91480c9deb8dd2b352c6e2f14e7eec5bae17d3255b6`.

## Narrow verifier repair

The isolated verifier now enforces `ImageBase % 0x10000 == 0`; misaligned images fail closed with `PE verification failed: ImageBase is not 64-KiB aligned.` No Stage0 emission, import/relocation payload, ABI/unwind implementation, historical M1-M6 archive, sidecar, or frozen E.3.2 source is changed.

## Post-fix mutation matrix

The exact-head test `Tests/PEVerifier/Test-ImageBaseAlignmentFix.ps1` checks a clean PE, an aligned +64-KiB image with a matching anchor, an unaligned +0x1000 image with matching anchor, and an aligned image with stale anchor. The first two must be accepted; the latter two must be rejected with the intended alignment and anchor diagnostics. The byte-diff guard confines mutations to ImageBase and, where requested, the .rdata anchor. Compiler, verifier, fixture and test-source immutability checks remain enabled.

The report was hardened after a serialization-accounting discrepancy: it now includes the JSON readback assertion and validates the serialized disposition, mutation count, accepted/rejected totals and mismatch count against observed results. Console and JSON both report 25 assertions on the tested head.

## Exact-head Windows qualification

PR workflow [46445287776](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445287776) and push workflow [46445275264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264) both completed SUCCESS on exact code head `a92516f52a6313be5405bf78fc41ceb323642de7`. CA-4.8 artifact [15391880559](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391880559) is 6,971 bytes, SHA-256 `416090a3ddf68fffa0cd770585d763c52eff1ee811a73852c9933ebf69181f84`. Result: clean and aligned positive controls accepted; unaligned and stale-anchor controls rejected; 25 assertions; zero expectation mismatches.

Inherited CA-4.2, CA-4.4, CA-4.6, H.4.0-B/C/D, E.1/E.2/E.3.1, original replay wrapper, isolated Fix1 replay, and final E.3.2 evidence gate also passed.

## Frozen E.3.2 and historical replay

- Fix1 artifact [15391936135](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391936135), 120,753 bytes, SHA-256 `d70ac0825c78aa875284cb0ade9f6740200ef65d45c7a694b84f0a6c7d6422d3`: 83 executed / 83 passed / 0 failed / 0 skipped. Its manifest binds the tested commit and run; inventory counts are 44 generated-PE entries and 64 evidence-file entries.
- Original M1-M6 replay artifact [15392535113](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15392535113), 59,240 bytes, SHA-256 `4962f73988f313fb1403e1b3cb79a0c6f14299630be1d28f726ed3e36a26fa47`: 79 executed / 36 passed / 43 failed / 0 skipped. This historical result remains unchanged and separate from Fix1.

## Next engineering sequence

- CA-4.9 — all optional-header/data-directory checks: issue [#102](https://github.com/Sharnou/Sharnou-Compiler/issues/102).
- CA-4.10 — section-table ordering and image/file extent arithmetic: issue [#103](https://github.com/Sharnou/Sharnou-Compiler/issues/103).
- CA-4.11 — .pdata/.xdata topology and UNWIND_INFO conformance: issue [#104](https://github.com/Sharnou/Sharnou-Compiler/issues/104).
- CA-4.12 — integrated PE verifier differential matrix: issue [#105](https://github.com/Sharnou/Sharnou-Compiler/issues/105).
- CA-6 — cross-component compiler/PE/test/evidence provenance, after CA-4.12: issue [#106](https://github.com/Sharnou/Sharnou-Compiler/issues/106).

Each audit starts with fresh generated PEs, disposable mutations and the unchanged verifier. No source repair is made until malformed acceptance is demonstrated. Confirmed defects receive separate narrow PRs and exact-head Windows qualification.

PR #101 remains OPEN / DRAFT / UNMERGED. No default-branch update, merge, baseline promotion or release is authorized.
