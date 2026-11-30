# CA-4.5 - Base-relocation block PageRVA integrity audit

**Status: PRE-FIX WINDOWS AUDIT PASS - one PageRVA alignment gap confirmed; three block-size/type controls rejected. Audit-only; no verifier repair is included.**

## Exact-head Windows evidence

Workflow [46432757154](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154) completed SUCCESS on exact tested head `867da8c6878e97a7f871eb788c5a9ec872896787`. The CA-4.5 pre-fix mutation audit passed, the inherited CA-2.2 / CA-4.2 / CA-4.4 tests passed, H.4.0-B/C/D passed, and the E.3.2 final evidence gate succeeded.

Audit artifact [15386065682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154/artifacts/15386065682): 8,567 bytes; ZIP SHA-256 `b875d104344a8b7d7f9f1ada66d3b1340b31362b56ad0dda94275d860eaaeb40`. The embedded `ca4-5-relocation-block-audit.v1.json` SHA-256 is `c7ddb6230badd24fc962377489e7bc9c3ecb872d0c5bf2781d6304fa54fb45be`.

The artifact contains the 7,680-byte compiler-generated baseline and four independent 7,680-byte mutations. The ZIP members were independently hashed; the observed hashes match the report:
- Baseline: `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`.
- Unaligned PageRVA / target preserved: `cc95c1673b0d4d59f6b935973284d4a2630181b1a3c9135737c6a34a228bc051`.
- SizeOfBlock too small: `16a5b10585cb0bb00ae7f3ece1ecce2ba5ca42d5c8c0c8368057d378fb0e13b9`.
- Odd SizeOfBlock: `482946ed367511979a57d0871de02118fac4bbb0d44bcd5db79ea54f633393a8`.
- Unsupported relocation type: `2f686747f1b2f89a7b95a029796f031230507408f9143c16678a87af72699ba3`.

## Confirmed pre-fix gap: PageRVA alignment

The clean image's base-relocation directory is RVA `0x4000`, size 12, raw file offset `0x1800`. It contains one block:

| Field | Clean value |
|---|---:|
| PageRVA | `0x00002000` |
| SizeOfBlock | `0x0000000C` |
| Relocation entry | `0xA000` |
| Type | `10` (DIR64) |
| Effective target | `0x00002000` |
| Target section | `.rdata` at RVA `0x2000` |

The primary mutation changed two related fields so the relocated address stayed exactly the same:
- PageRVA: `0x2000 -> 0x1FF8` (now not 4-KiB page-aligned).
- Type/offset word: `0xA000 -> 0xA008` (still DIR64; low 12-bit offset becomes eight).
- Effective target: `0x1FF8 + 8 = 0x2000`, still exactly the same `.rdata` anchor.

The unchanged verifier accepted this malformed block. The raw PE differs from the clean baseline only in the two changed fields (three byte values at file offsets `0x1800`, `0x1801` and `0x1808`). This isolates the omitted PageRVA/page-base invariant rather than tripping the separate target-equality check.

Microsoft's PE format documentation defines the base-relocation table as blocks, each representing the relocations for a 4-KiB page, with Page RVA as the block's page RVA. The accepted mutation supplies an address inside that page rather than the page base: [Microsoft PE Format - The .reloc Section](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format).

## Guard controls: existing checks are effective

The same pre-fix run confirmed three related checks already reject malformed fields:

1. SizeOfBlock = 8: rejected with `PE verification failed: Expected one 12-byte base-relocation block.`
2. SizeOfBlock = 11 (odd): rejected with the same exact-size diagnostic.
3. Relocation type changed from DIR64 (10) to HIGHLOW (3) while preserving the offset: rejected with `PE verification failed: Base relocation does not contain one DIR64 relocation for the .rdata anchor.`

Report disposition: `UNALIGNED_PAGERVA_ACCEPTED; OTHER_BLOCK_GUARDS_REJECTED`; 4 mutations, 1 accepted, 3 rejected, 0 expectation mismatches, 5 assertions.

## Source and reference preservation

Source hashes were identical before and after the audit:
- Stage0 compiler: `029976fe8be1022855de2f2fed0cdb9fd1bbae84584fa4e8825017aa0512a906`.
- CA-4.4 verifier: `283ac681456a63c277a81a73348efd606a5646711170d3dd77a622950c5d540a`.
- PE fixture: `6867fae0f86a028fa020488515c716c531247b103c2322e89e16dfb2b781651e`.

The same Windows run preserved E.3.2 Fix1 at exactly 83/83 in artifact [15385511837](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154/artifacts/15385511837), 120,750 bytes, SHA-256 `1d63391a74e5d5034f6e588c7701bac4fab4d18fb34a0b369161d0c25b65c564`. All 44 generated-PE entries and all 64 evidence inventory entries matched actual ZIP member hashes and sizes. The original unmodified compiler replay remains 79 executed, 36 passed, 43 failed, 0 skipped in artifact [15385921381](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46432757154/artifacts/15385921381), 59,228 bytes, SHA-256 `20ea21d915309425a317240f9088b5c2dbca067aafcf5cc483888de479fccee9`.

## Next repair gate

CA-4.6 should be a separate verifier-only repair that requires every base-relocation block PageRVA to be 4-KiB page-aligned and remains consistent with the existing block-size, directory-bounds, DIR64-target and padding checks. Convert the accepted `0x1FF8 / 0xA008` mutant into a post-fix negative test, retain the clean baseline as a positive control, and rerun the size/type negative controls plus the full inherited Windows matrix and frozen E.3.2 83/83 reference.

CA-4.5 remains audit-only. No Stage0 compiler source, CA-4.4 verifier source, archive, sidecar, original suite driver or default branch has been changed by this audit. No baseline promotion, merge or release is authorized.